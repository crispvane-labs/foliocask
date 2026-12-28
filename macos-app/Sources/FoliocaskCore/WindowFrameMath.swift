import Foundation

public struct RectBox: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }

    func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px < maxX && py >= y && py < maxY
    }
}

public struct DisplayDescriptor: Codable, Equatable, Sendable {
    public var displayID: String
    public var visibleFrame: RectBox

    public init(displayID: String, visibleFrame: RectBox) {
        self.displayID = displayID
        self.visibleFrame = visibleFrame
    }
}

public struct SavedWindowLayout: Codable, Equatable, Sendable {
    public var windowID: String
    public var displayID: String
    public var frame: RectBox

    public init(windowID: String, displayID: String, frame: RectBox) {
        self.windowID = windowID
        self.displayID = displayID
        self.frame = frame
    }
}

/// Pure multi-monitor window restoration & safe fallback clamping logic.
/// Preserves exact coordinates on the saved monitor when connected; safely clamps
/// onto the primary visible display when a previously used external monitor is disconnected.
public enum WindowFrameMath {
    public static func resolveRestoredFrame(
        saved: SavedWindowLayout,
        activeDisplays: [DisplayDescriptor],
        minWidth: Double = 360,
        minHeight: Double = 280
    ) -> RectBox {
        guard !activeDisplays.isEmpty else {
            return saved.frame
        }

        let targetDisplay = activeDisplays.first(where: { $0.displayID == saved.displayID })
            // macOS can renumber displays after a reboot: prefer the one the window was actually on.
            ?? activeDisplays.first(where: { $0.visibleFrame.contains(x: saved.frame.midX, y: saved.frame.midY) })
            ?? activeDisplays[0]

        return clamp(
            frame: saved.frame,
            inside: targetDisplay.visibleFrame,
            minWidth: minWidth,
            minHeight: minHeight
        )
    }

    public static func clamp(
        frame: RectBox,
        inside container: RectBox,
        minWidth: Double = 360,
        minHeight: Double = 280
    ) -> RectBox {
        let clampedW = min(max(frame.width, minWidth), container.width)
        let clampedH = min(max(frame.height, minHeight), container.height)

        let clampedX = min(max(frame.x, container.x), container.maxX - clampedW)
        let clampedY = min(max(frame.y, container.y), container.maxY - clampedH)

        return RectBox(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }
}
