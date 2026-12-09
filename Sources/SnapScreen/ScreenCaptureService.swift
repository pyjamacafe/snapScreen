import AppKit
import CoreGraphics
import Foundation
@preconcurrency import ScreenCaptureKit
import SnapScreenCore

enum ScreenCaptureError: Error, LocalizedError {
    case permissionDenied
    case noIntersectingDisplay
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "SnapScreen needs Screen Recording permission in System Settings → Privacy & Security → Screen & System Audio Recording."
        case .noIntersectingDisplay:
            return "The selected area did not intersect any active display."
        case .captureFailed(let reason):
            return "Could not capture the selected screen region: \(reason)"
        }
    }
}

struct FrozenDisplaySnapshot: @unchecked Sendable {
    let displayID: CGDirectDisplayID
    let frameCG: CGRect
    let frameAppKit: CGRect
    let scale: CGFloat
    let image: CGImage
}

struct FrozenCaptureSession: Sendable {
    let snapshots: [FrozenDisplaySnapshot]
    let windows: [WindowInfo]
}

struct CapturedRegionResult: @unchecked Sendable {
    let cgImage: CGImage
    let logicalSize: CGSize
    let scale: CGFloat
}

/// Reuses pre-built `SCContentFilter` and `SCStreamConfiguration` objects for fast
/// live scrolling frame captures (~8–10 fps) without re-enumerating shareable content each tick.
final class LiveRegionCapturer: @unchecked Sendable {
    private struct DisplayTarget {
        let frameCG: CGRect
        let intersectionCG: CGRect
        let scale: CGFloat
        let filter: SCContentFilter
        let config: SCStreamConfiguration
    }

    private let selectionCG: CGRect
    private let targets: [DisplayTarget]
    let primaryScale: CGFloat

    private init(selectionCG: CGRect, targets: [DisplayTarget]) {
        self.selectionCG = selectionCG
        self.targets = targets
        self.primaryScale = targets.map(\.scale).max() ?? 1.0
    }

    static func prepare(appKitRect: CGRect) async throws -> LiveRegionCapturer {
        let primaryDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        let selectionCG = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: appKitRect,
            primaryDisplayHeight: primaryDisplayHeight
        )

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if ScreenCaptureService.isPermissionError(error) {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == currentPID }

        var targets: [DisplayTarget] = []
        for display in content.displays {
            let intersection = display.frame.intersection(selectionCG)
            guard !intersection.isNull, !intersection.isEmpty else { continue }

            let filter = SCContentFilter(
                display: display,
                excludingApplications: ownApps,
                exceptingWindows: []
            )
            let filterInfo = SCShareableContent.info(for: filter)
            let scale = max(1.0, CGFloat(filterInfo.pointPixelScale))

            let config = SCStreamConfiguration()
            config.width = max(1, Int((display.frame.width * scale).rounded()))
            config.height = max(1, Int((display.frame.height * scale).rounded()))
            config.showsCursor = false
            config.capturesAudio = false
            config.scalesToFit = false
            config.captureResolution = .best
            config.pixelFormat = kCVPixelFormatType_32BGRA

            targets.append(
                DisplayTarget(
                    frameCG: display.frame,
                    intersectionCG: intersection,
                    scale: scale,
                    filter: filter,
                    config: config
                )
            )
        }

        guard !targets.isEmpty else {
            throw ScreenCaptureError.noIntersectingDisplay
        }

        return LiveRegionCapturer(selectionCG: selectionCG, targets: targets)
    }

    func captureFrame() async throws -> CapturedRegionResult {
        var tiles: [DisplayCaptureTile] = []
        var scales: [CGFloat] = []

        for target in targets {
            let fullImage: CGImage
            do {
                fullImage = try await SCScreenshotManager.captureImage(
                    contentFilter: target.filter,
                    configuration: target.config
                )
            } catch {
                if ScreenCaptureService.isPermissionError(error) {
                    throw ScreenCaptureError.permissionDenied
                }
                throw ScreenCaptureError.captureFailed(error.localizedDescription)
            }

            guard let cropped = ImageEncoder.cropDisplayImage(
                fullImage,
                displayFrameCG: target.frameCG,
                selectionCG: selectionCG
            ) else {
                continue
            }

            let actualScale = target.frameCG.width > 0
                ? max(1.0, CGFloat(fullImage.width) / target.frameCG.width)
                : target.scale
            tiles.append(DisplayCaptureTile(image: cropped, frameCG: target.intersectionCG))
            scales.append(actualScale)
        }

        guard !tiles.isEmpty else {
            throw ScreenCaptureError.captureFailed("Could not crop live scroll frame.")
        }

        if tiles.count == 1 {
            return CapturedRegionResult(
                cgImage: tiles[0].image,
                logicalSize: tiles[0].frameCG.size,
                scale: scales[0]
            )
        }

        let maxScale = scales.max() ?? 1.0
        guard let composited = ImageEncoder.compositeTiles(
            tiles,
            selectionCG: selectionCG,
            targetScale: maxScale
        ) else {
            throw ScreenCaptureError.captureFailed("Could not composite multi-display scroll frame.")
        }

        return CapturedRegionResult(
            cgImage: composited,
            logicalSize: selectionCG.size,
            scale: maxScale
        )
    }
}

enum ScreenCaptureService {
    static var hasScreenRecordingPermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    @MainActor
    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Captures crisp Retina snapshots of all active displays simultaneously alongside
    /// the Z-ordered list of on-screen windows for click-to-capture window detection.
    static func captureSession() async throws -> FrozenCaptureSession {
        let primaryDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        let rawWindows = collectOnScreenWindows(primaryDisplayHeight: primaryDisplayHeight)
        let snapshots = try await captureAllDisplays()
        let selectableWindows = WindowDetector.filterSelectableWindows(
            rawWindows,
            excludingPID: ProcessInfo.processInfo.processIdentifier,
            displayFramesAppKit: snapshots.map(\.frameAppKit)
        )
        return FrozenCaptureSession(snapshots: snapshots, windows: selectableWindows)
    }

    private static func collectOnScreenWindows(primaryDisplayHeight: CGFloat) -> [WindowInfo] {
        guard let rawList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return []
        }

        var windows: [WindowInfo] = []
        windows.reserveCapacity(rawList.count)

        for entry in rawList {
            guard
                let windowID = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                let ownerPID = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let boundsCG = CGRect(dictionaryRepresentation: boundsDict)
            else {
                continue
            }

            let layer = (entry[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (entry[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            let ownerName = entry[kCGWindowOwnerName as String] as? String ?? ""
            let title = entry[kCGWindowName as String] as? String ?? ""
            let frameAppKit = DisplayCoordinateConverter.coreGraphicsToAppKit(
                rect: boundsCG,
                primaryDisplayHeight: primaryDisplayHeight
            )

            windows.append(
                WindowInfo(
                    windowID: windowID,
                    ownerPID: ownerPID,
                    ownerName: ownerName,
                    title: title,
                    layer: layer,
                    alpha: alpha,
                    frameAppKit: frameAppKit
                )
            )
        }

        return windows
    }

    /// Captures crisp Retina snapshots of all active displays simultaneously,
    /// freezing transient menus/hover states and excluding SnapScreen's own windows.
    static func captureAllDisplays() async throws -> [FrozenDisplaySnapshot] {
        let primaryDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: true
            )
        } catch {
            if isPermissionError(error) {
                throw ScreenCaptureError.permissionDenied
            }
            throw ScreenCaptureError.captureFailed(error.localizedDescription)
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let ownApps = content.applications.filter { $0.processID == currentPID }
        let displays = content.displays
        guard !displays.isEmpty else {
            throw ScreenCaptureError.noIntersectingDisplay
        }

        return try await withThrowingTaskGroup(of: FrozenDisplaySnapshot.self) { group in
            for display in displays {
                let displayID = display.displayID
                let frameCG = display.frame
                let frameAppKit = DisplayCoordinateConverter.coreGraphicsToAppKit(
                    rect: frameCG,
                    primaryDisplayHeight: primaryDisplayHeight
                )

                let filter = SCContentFilter(
                    display: display,
                    excludingApplications: ownApps,
                    exceptingWindows: []
                )
                let filterInfo = SCShareableContent.info(for: filter)
                let scale = max(1.0, CGFloat(filterInfo.pointPixelScale))

                let config = SCStreamConfiguration()
                config.width = max(1, Int((frameCG.width * scale).rounded()))
                config.height = max(1, Int((frameCG.height * scale).rounded()))
                config.showsCursor = false
                config.capturesAudio = false
                config.scalesToFit = false
                config.captureResolution = .best
                config.pixelFormat = kCVPixelFormatType_32BGRA

                group.addTask {
                    let image: CGImage
                    do {
                        image = try await SCScreenshotManager.captureImage(
                            contentFilter: filter,
                            configuration: config
                        )
                    } catch {
                        if isPermissionError(error) {
                            throw ScreenCaptureError.permissionDenied
                        }
                        throw ScreenCaptureError.captureFailed(error.localizedDescription)
                    }

                    let actualScale = frameCG.width > 0
                        ? max(1.0, CGFloat(image.width) / frameCG.width)
                        : scale

                    return FrozenDisplaySnapshot(
                        displayID: displayID,
                        frameCG: frameCG,
                        frameAppKit: frameAppKit,
                        scale: actualScale,
                        image: image
                    )
                }
            }

            var snapshots: [FrozenDisplaySnapshot] = []
            for try await snapshot in group {
                snapshots.append(snapshot)
            }
            return snapshots
        }
    }

    /// Crops/composites the selected AppKit region instantaneously from frozen display snapshots.
    static func extractRegion(
        appKitRect: CGRect,
        from snapshots: [FrozenDisplaySnapshot]
    ) throws -> CapturedRegionResult {
        let primaryDisplayHeight = CGDisplayBounds(CGMainDisplayID()).height
        let selectionCG = DisplayCoordinateConverter.appKitToCoreGraphics(
            rect: appKitRect,
            primaryDisplayHeight: primaryDisplayHeight
        )

        var tiles: [DisplayCaptureTile] = []
        var scales: [CGFloat] = []

        for snapshot in snapshots {
            let intersection = snapshot.frameCG.intersection(selectionCG)
            guard !intersection.isNull, !intersection.isEmpty else { continue }

            guard let cropped = ImageEncoder.cropDisplayImage(
                snapshot.image,
                displayFrameCG: snapshot.frameCG,
                selectionCG: selectionCG
            ) else {
                continue
            }

            tiles.append(DisplayCaptureTile(image: cropped, frameCG: intersection))
            scales.append(snapshot.scale)
        }

        guard !tiles.isEmpty else {
            throw ScreenCaptureError.noIntersectingDisplay
        }

        if tiles.count == 1 {
            // Preserve the exact wide-gamut color space (e.g. Display P3) with zero resampling.
            return CapturedRegionResult(
                cgImage: tiles[0].image,
                logicalSize: tiles[0].frameCG.size,
                scale: scales[0]
            )
        }

        let maxScale = scales.max() ?? 1.0
        guard let composited = ImageEncoder.compositeTiles(
            tiles,
            selectionCG: selectionCG,
            targetScale: maxScale
        ) else {
            throw ScreenCaptureError.captureFailed("Could not composite multi-display screenshot.")
        }

        return CapturedRegionResult(
            cgImage: composited,
            logicalSize: selectionCG.size,
            scale: maxScale
        )
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain,
           nsError.code == SCStreamError.userDeclined.rawValue {
            return true
        }
        return !CGPreflightScreenCaptureAccess()
    }
}
