import CoreGraphics
import Foundation

public struct WindowInfo: Sendable, Equatable {
    public let windowID: UInt32
    public let ownerPID: Int32
    public let ownerName: String
    public let title: String
    public let layer: Int
    public let alpha: Double
    public let frameAppKit: CGRect

    public init(
        windowID: UInt32,
        ownerPID: Int32,
        ownerName: String,
        title: String,
        layer: Int,
        alpha: Double,
        frameAppKit: CGRect
    ) {
        self.windowID = windowID
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.title = title
        self.layer = layer
        self.alpha = alpha
        self.frameAppKit = frameAppKit
    }

    public var displayLabel: String {
        let trimmedOwner = ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedOwner.isEmpty {
            return trimmedOwner
        }
        if !trimmedTitle.isEmpty {
            return trimmedTitle
        }
        return "Window"
    }
}

public enum WindowDetector {
    public static let minimumWindowDimension: CGFloat = 24.0
    private static let excludedOwnerNames: Set<String> = [
        "Dock",
        "Window Server",
        "WindowManager"
    ]

    /// Filters a front-to-back Z-ordered list of raw on-screen windows down to selectable user windows
    /// and clips each window's frame to the visible display area.
    public static func filterSelectableWindows(
        _ rawWindows: [WindowInfo],
        excludingPID: Int32,
        displayFramesAppKit: [CGRect]
    ) -> [WindowInfo] {
        var result: [WindowInfo] = []
        result.reserveCapacity(rawWindows.count)

        for window in rawWindows {
            guard window.ownerPID != excludingPID else { continue }
            guard window.alpha > 0.01 else { continue }
            guard window.layer >= 0 && window.layer < 20 else { continue }
            guard !excludedOwnerNames.contains(window.ownerName) else { continue }

            let standardized = window.frameAppKit.standardized
            guard standardized.width >= minimumWindowDimension,
                  standardized.height >= minimumWindowDimension else {
                continue
            }

            let visibleFrame: CGRect
            if displayFramesAppKit.isEmpty {
                visibleFrame = standardized
            } else {
                var clipped = CGRect.null
                for displayFrame in displayFramesAppKit {
                    let intersection = standardized.intersection(displayFrame)
                    if !intersection.isNull && !intersection.isEmpty {
                        clipped = clipped.isNull ? intersection : clipped.union(intersection)
                    }
                }
                guard !clipped.isNull,
                      clipped.width >= minimumWindowDimension,
                      clipped.height >= minimumWindowDimension else {
                    continue
                }
                visibleFrame = clipped
            }

            result.append(
                WindowInfo(
                    windowID: window.windowID,
                    ownerPID: window.ownerPID,
                    ownerName: window.ownerName,
                    title: window.title,
                    layer: window.layer,
                    alpha: window.alpha,
                    frameAppKit: visibleFrame
                )
            )
        }

        return result
    }

    /// Returns the frontmost window whose frame contains `point` (in AppKit global coordinates).
    /// Expects `windows` to be sorted in front-to-back Z-order.
    public static func topmostWindow(
        at point: CGPoint,
        in windows: [WindowInfo]
    ) -> WindowInfo? {
        windows.first { $0.frameAppKit.contains(point) }
    }
}
