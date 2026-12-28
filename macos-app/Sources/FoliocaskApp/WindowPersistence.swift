import AppKit
import FoliocaskCore

/// Persists exact window size, coordinates, and display ID across launches and Mac reboots.
@MainActor
public final class WindowPersistenceManager: NSObject, NSWindowDelegate {
    private let defaults: UserDefaults
    private let storageKey = "foliocask.savedWindowLayouts.v1"
    private var layouts: [String: SavedWindowLayout] = [:]
    public var onWindowClosed: ((String) -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        loadAll()
    }

    private func loadAll() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: SavedWindowLayout].self, from: data) else {
            return
        }
        layouts = decoded
    }

    private func saveAll() {
        if let data = try? JSONEncoder().encode(layouts) {
            defaults.set(data, forKey: storageKey)
        }
    }

    public func hasSavedLayout(for windowID: String) -> Bool {
        layouts[windowID] != nil
    }

    public func activeDisplays() -> [DisplayDescriptor] {
        NSScreen.screens.map { screen in
            let num = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "primary"
            let vf = screen.visibleFrame
            return DisplayDescriptor(
                displayID: num,
                visibleFrame: RectBox(x: vf.origin.x, y: vf.origin.y, width: vf.size.width, height: vf.size.height)
            )
        }
    }

    public func restore(
        window: NSWindow,
        windowID: String,
        defaultSize: NSSize,
        minSize: NSSize = NSSize(width: 360, height: 280)
    ) {
        window.identifier = NSUserInterfaceItemIdentifier(windowID)
        window.delegate = self

        if let saved = layouts[windowID] {
            let resolved = WindowFrameMath.resolveRestoredFrame(
                saved: saved,
                activeDisplays: activeDisplays(),
                minWidth: Double(minSize.width),
                minHeight: Double(minSize.height)
            )
            window.setFrame(
                NSRect(x: resolved.x, y: resolved.y, width: resolved.width, height: resolved.height),
                display: true
            )
        } else {
            window.setContentSize(defaultSize)
            window.center()
        }
    }

    public func record(window: NSWindow) {
        guard let windowID = window.identifier?.rawValue, !windowID.isEmpty else { return }
        let screen = window.screen ?? NSScreen.main
        let displayID = (screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "primary"
        let f = window.frame
        layouts[windowID] = SavedWindowLayout(
            windowID: windowID,
            displayID: displayID,
            frame: RectBox(x: f.origin.x, y: f.origin.y, width: f.size.width, height: f.size.height)
        )
        saveAll()
    }

    public func windowDidResize(_ notification: Notification) {
        if let win = notification.object as? NSWindow {
            record(window: win)
        }
    }

    public func windowDidMove(_ notification: Notification) {
        if let win = notification.object as? NSWindow {
            record(window: win)
        }
    }

    public func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow {
            record(window: win)
            if let id = win.identifier?.rawValue {
                onWindowClosed?(id)
            }
        }
    }
}
