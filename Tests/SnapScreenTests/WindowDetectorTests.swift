import CoreGraphics
import Testing
@testable import SnapScreenCore

@Suite("WindowDetector")
struct WindowDetectorTests {
    @Test("Filters out own app, Dock/Menubar system layers, invisible and tiny windows")
    func filtersSystemAndInvalidWindows() {
        let displayFrames = [CGRect(x: 0, y: 0, width: 1710, height: 1112)]
        let ownPID: Int32 = 999

        let raw: [WindowInfo] = [
            // Window Server menubar (layer 24) -> excluded
            WindowInfo(windowID: 1, ownerPID: 100, ownerName: "Window Server", title: "Menubar", layer: 24, alpha: 1.0, frameAppKit: CGRect(x: 0, y: 1074, width: 1710, height: 38)),
            // Dock full-screen backdrop (layer 20) -> excluded
            WindowInfo(windowID: 2, ownerPID: 101, ownerName: "Dock", title: "", layer: 20, alpha: 1.0, frameAppKit: CGRect(x: 0, y: 0, width: 1710, height: 1112)),
            // Own app window -> excluded
            WindowInfo(windowID: 3, ownerPID: ownPID, ownerName: "SnapScreen", title: "", layer: 0, alpha: 1.0, frameAppKit: CGRect(x: 0, y: 0, width: 1710, height: 1112)),
            // Invisible window -> excluded
            WindowInfo(windowID: 4, ownerPID: 200, ownerName: "GhostApp", title: "", layer: 0, alpha: 0.0, frameAppKit: CGRect(x: 100, y: 100, width: 400, height: 300)),
            // Tiny status artifact -> excluded
            WindowInfo(windowID: 5, ownerPID: 201, ownerName: "TinyApp", title: "", layer: 0, alpha: 1.0, frameAppKit: CGRect(x: 100, y: 100, width: 16, height: 16)),
            // Frontmost real app window (iTerm2) -> kept
            WindowInfo(windowID: 6, ownerPID: 300, ownerName: "iTerm2", title: "zsh", layer: 0, alpha: 1.0, frameAppKit: CGRect(x: 200, y: 200, width: 600, height: 400)),
            // Background real app window (Safari) -> kept
            WindowInfo(windowID: 7, ownerPID: 301, ownerName: "Safari", title: "Apple", layer: 0, alpha: 1.0, frameAppKit: CGRect(x: 0, y: 74, width: 1710, height: 1000))
        ]

        let filtered = WindowDetector.filterSelectableWindows(
            raw,
            excludingPID: ownPID,
            displayFramesAppKit: displayFrames
        )

        #expect(filtered.map(\.windowID) == [6, 7])
        #expect(filtered[0].displayLabel == "iTerm2")
        #expect(filtered[1].displayLabel == "Safari")

        // Point inside overlap picks frontmost window (iTerm2)
        let frontHit = WindowDetector.topmostWindow(at: CGPoint(x: 300, y: 300), in: filtered)
        #expect(frontHit?.windowID == 6)

        // Point outside iTerm2 but inside Safari picks Safari
        let backHit = WindowDetector.topmostWindow(at: CGPoint(x: 50, y: 500), in: filtered)
        #expect(backHit?.windowID == 7)

        // Point in empty area below Safari returns nil
        let emptyHit = WindowDetector.topmostWindow(at: CGPoint(x: 50, y: 20), in: filtered)
        #expect(emptyHit == nil)
    }

    @Test("Clips partially off-screen windows to visible display bounds")
    func clipsOffScreenWindow() {
        let displayFrames = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
        let hangingWindow = WindowInfo(
            windowID: 42,
            ownerPID: 500,
            ownerName: "Notes",
            title: "Note",
            layer: 0,
            alpha: 1.0,
            frameAppKit: CGRect(x: 1200, y: 200, width: 500, height: 400)
        )

        let filtered = WindowDetector.filterSelectableWindows(
            [hangingWindow],
            excludingPID: 999,
            displayFramesAppKit: displayFrames
        )

        #expect(filtered.count == 1)
        #expect(filtered[0].frameAppKit == CGRect(x: 1200, y: 200, width: 240, height: 400))
    }
}
