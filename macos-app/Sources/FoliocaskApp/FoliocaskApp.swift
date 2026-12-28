import AppKit
import SwiftUI
import FoliocaskCore

struct MainPlaceholderView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onToggleSettings: () -> Void
    let isSettingsVisible: Bool

    var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)

        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Foliocask for macOS")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("100% Offline, Private & Own-Use Matryoshka Notebook Bundler")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.foreground)
                }
                Spacer()
                Button(isSettingsVisible ? "Hide Settings" : "Settings") {
                    onToggleSettings()
                }
                .buttonStyle(MonochromeButtonStyle(isSelected: isSettingsVisible))
            }
            .padding(.bottom, 8)
            .overlay(Rectangle().frame(height: 2).foregroundStyle(palette.foreground), alignment: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                Text("Feature M1 Foundation Active")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Text("• Pure monochrome accessible Light / Dark / Auto modes\n• Alphabetized Menu Bar (Edit, File, Help, Settings, View, Window)\n• About Foliocask under the Foliocask app menu\n• Titlebar sidebar button toggles Settings cleanly\n• Persistent multi-monitor window size & position across reboots\n\nNext: Feature M2 wires the MIT Boolean search bar, local notebook library, left-row checkboxes (Select All / uncheck), and 8-item pagination.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.foreground)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))

            Spacer()
        }
        .padding(20)
        .background(palette.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AboutFoliocaskView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)
        ScrollView {
            VStack(spacing: 14) {
                Text("Foliocask")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(palette.foreground)
                Text("Version 0.1.0 (100% Offline macOS Edition)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.foreground)
                Text("Private, own-use Matryoshka notebook bundler with a built-in 127.0.0.1 loopback server and offline .md / .html export. Zero cloud servers, zero user accounts, and zero telemetry.")
                    .multilineTextAlignment(.center)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(palette.background)
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 300, maxHeight: .infinity)
    }
}

@MainActor
public final class AppUIState: ObservableObject {
    @Published public var isSettingsVisible: Bool = false
    public init() {}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSToolbarDelegate {
    private let prefs = AppPreferences()
    private let uiState = AppUIState()
    private let windowPersistence = WindowPersistenceManager()
    private let libraryVM = LibraryViewModel()
    private let linkStore = LocalLinkStore()
    private lazy var loopbackServer = LoopbackServer(store: linkStore)

    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var helpWindows: [String: NSWindow] = [:]
    private var aboutWindow: NSWindow?
    private var shareWindow: NSWindow?
    private var linksManagerWindow: NSWindow?
    private var googleLoginWindow: NSWindow?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var appearanceMenuItems: [AppearanceMode: NSMenuItem] = [:]

    private let sidebarToolbarItemID = NSToolbarItem.Identifier("fc.toggleSettingsSidebar")

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs.applyAppearance()
        prefs.onLaunchAtLoginChanged = { [weak self] enabled in
            self?.launchAtLoginMenuItem?.state = enabled ? .on : .off
        }
        prefs.onAppearanceChanged = { [weak self] mode in
            self?.syncAppearanceMenuStates(active: mode)
        }
        windowPersistence.onWindowClosed = { [weak self] windowID in
            if windowID == "settings" {
                self?.uiState.isSettingsVisible = false
            }
        }
        loopbackServer.onNotebooksSynced = { [weak self] synced in
            Task { @MainActor in
                self?.libraryVM.mergeSyncedNotebooks(synced)
            }
        }
        try? loopbackServer.start(preferredPort: 48291)
        buildAlphabetizedMenuBar()
        showMainWindow()
    }

    private func syncAppearanceMenuStates(active: AppearanceMode) {
        for (mode, item) in appearanceMenuItems {
            item.state = (mode == active) ? .on : .off
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        loopbackServer.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    // MARK: - Alphabetized Menu Bar (Foliocask, Edit, File, Help, Settings, View, Window)
    private func buildAlphabetizedMenuBar() {
        let mainMenu = NSMenu()

        // 1. OS-mandatory App Menu: Foliocask (includes About Foliocask)
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Foliocask")
        let aboutItem = appMenu.addItem(withTitle: "About Foliocask", action: #selector(openAboutWindow), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Foliocask", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // 2. Edit
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // 3. File
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // 4. Help (Search Help fixed at top; alphabetically sorted topics below; NO About; NO Search Operators)
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        let searchHelpItem = NSMenuItem(title: "Search Help", action: #selector(openHelpSearch), keyEquivalent: "")
        searchHelpItem.target = self
        helpMenu.addItem(searchHelpItem)
        helpMenu.addItem(.separator())
        for topic in HelpTopic.standardMacTopics {
            let item = NSMenuItem(title: topic.title, action: #selector(openHelpTopic(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = topic.id
            helpMenu.addItem(item)
        }
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)

        // 5. Settings (Single instance on same menu bar row as Help)
        let settingsMenuItem = NSMenuItem()
        let settingsMenu = NSMenu(title: "Settings")
        let toggleSettingsItem = settingsMenu.addItem(withTitle: "Open / Toggle Settings", action: #selector(toggleSettingsWindow), keyEquivalent: "")
        toggleSettingsItem.target = self
        settingsMenu.addItem(.separator())

        let appearanceSubItem = NSMenuItem(title: "Switch Light/Dark modes", action: nil, keyEquivalent: "")
        let appearanceSubMenu = NSMenu(title: "Switch Light/Dark modes")
        appearanceMenuItems.removeAll()
        for mode in AppearanceMode.allCases {
            let mItem = NSMenuItem(title: mode.label, action: #selector(selectAppearanceMode(_:)), keyEquivalent: "")
            mItem.target = self
            mItem.representedObject = mode.rawValue
            mItem.state = (mode == prefs.appearanceMode) ? .on : .off
            appearanceMenuItems[mode] = mItem
            appearanceSubMenu.addItem(mItem)
        }
        appearanceSubItem.submenu = appearanceSubMenu
        settingsMenu.addItem(appearanceSubItem)

        let loginItem = settingsMenu.addItem(withTitle: "Launch app at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = prefs.launchAtLogin ? .on : .off
        launchAtLoginMenuItem = loginItem

        let shortcutItem = settingsMenu.addItem(withTitle: "Shortcut Mapping", action: #selector(openSettingsWindow), keyEquivalent: "")
        shortcutItem.target = self
        settingsMenuItem.submenu = settingsMenu
        mainMenu.addItem(settingsMenuItem)

        // 6. View
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let viewToggleItem = viewMenu.addItem(withTitle: "Toggle Settings Sidebar", action: #selector(toggleSettingsWindow), keyEquivalent: "")
        viewToggleItem.target = self
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // 7. Window
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        let showMainItem = windowMenu.addItem(withTitle: "Show Main Window", action: #selector(showMainWindowAction), keyEquivalent: "")
        showMainItem.target = self
        let showLinksItem = windowMenu.addItem(withTitle: "Local Links Manager", action: #selector(openLinksManagerWindow), keyEquivalent: "")
        showLinksItem.target = self
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - Titlebar sidebar.left button
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [sidebarToolbarItemID, .flexibleSpace]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [sidebarToolbarItemID, .flexibleSpace]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard itemIdentifier == sidebarToolbarItemID else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Settings"
        item.paletteLabel = "Toggle Settings Window"
        item.toolTip = "Hide or Unhide Settings Window"
        item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle Settings Window")
        item.target = self
        item.action = #selector(toggleSettingsWindow)
        return item
    }

    // MARK: - Window Management
    @objc private func openGoogleLoginWindow() {
        let baseURL = loopbackServer.baseURL
        let view = GoogleNotebookLoginView(
            loopbackBaseURL: baseURL,
            syncToken: loopbackServer.syncToken
        ) { [weak self] synced in
            self?.libraryVM.mergeSyncedNotebooks(synced)
        }

        let defaultSize = NSSize(width: 820, height: 620)
        let minSize = NSSize(width: 740, height: 560)

        if let existing = googleLoginWindow {
            let savedFrame = existing.frame
            existing.minSize = minSize
            existing.contentViewController = NSHostingController(rootView: view)
            let safeW = max(savedFrame.width, minSize.width)
            let safeH = max(savedFrame.height, minSize.height)
            existing.setFrame(NSRect(x: savedFrame.origin.x, y: savedFrame.origin.y, width: safeW, height: safeH), display: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask — Google Notebook Browser Sign-In & Sync"
        win.minSize = minSize
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: view)
        windowPersistence.restore(window: win, windowID: "googleLogin", defaultSize: defaultSize, minSize: minSize)
        googleLoginWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    private func openShareWindow(notebooks: [NotebookItem]) {
        let baseURL = loopbackServer.baseURL
        let view = ShareSheetView(
            notebooks: notebooks,
            linkStore: linkStore,
            loopbackBaseURL: baseURL,
            onClose: { [weak self] in self?.shareWindow?.orderOut(nil) },
            onOpenLinksManager: { [weak self] in self?.openLinksManagerWindow() }
        )

        let defaultSize = NSSize(width: 760, height: 660)
        let minSize = NSSize(width: 700, height: 600)

        if let existing = shareWindow {
            let savedFrame = existing.frame
            existing.minSize = minSize
            existing.contentViewController = NSHostingController(rootView: view)
            let safeW = max(savedFrame.width, minSize.width)
            let safeH = max(savedFrame.height, minSize.height)
            existing.setFrame(NSRect(x: savedFrame.origin.x, y: savedFrame.origin.y, width: safeW, height: safeH), display: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask — Share Offline Bundle"
        win.minSize = minSize
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: view)
        windowPersistence.restore(window: win, windowID: "share", defaultSize: defaultSize, minSize: minSize)
        shareWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc private func openLinksManagerWindow() {
        let baseURL = loopbackServer.baseURL
        let view = LinksManagerView(linkStore: linkStore, loopbackBaseURL: baseURL)

        let defaultSize = NSSize(width: 960, height: 640)
        let minSize = NSSize(width: 880, height: 580)

        if let existing = linksManagerWindow {
            let savedFrame = existing.frame
            existing.minSize = minSize
            existing.contentViewController = NSHostingController(rootView: view)
            let safeW = max(savedFrame.width, minSize.width)
            let safeH = max(savedFrame.height, minSize.height)
            existing.setFrame(NSRect(x: savedFrame.origin.x, y: savedFrame.origin.y, width: safeW, height: safeH), display: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask — Local Links Manager (127.0.0.1)"
        win.minSize = minSize
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: view)
        windowPersistence.restore(window: win, windowID: "linksManager", defaultSize: defaultSize, minSize: minSize)
        linksManagerWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc private func showMainWindowAction() {
        showMainWindow()
    }

    private func showMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let defaultMainSize = NSSize(width: 1040, height: 700)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultMainSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask"
        win.minSize = NSSize(width: 940, height: 640)
        win.isReleasedWhenClosed = false

        let toolbar = NSToolbar(identifier: "FoliocaskMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        win.toolbar = toolbar

        win.contentViewController = NSHostingController(
            rootView: MainView(
                viewModel: libraryVM,
                uiState: uiState,
                onToggleSettings: { [weak self] in self?.toggleSettingsWindow() },
                onOpenGoogleLogin: { [weak self] in self?.openGoogleLoginWindow() },
                onOpenLinksManager: { [weak self] in self?.openLinksManagerWindow() },
                onOpenShare: { [weak self] selected in
                    self?.openShareWindow(notebooks: selected)
                }
            )
        )
        mainWindow = win
        windowPersistence.restore(window: win, windowID: "main", defaultSize: defaultMainSize, minSize: NSSize(width: 920, height: 640))
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            uiState.isSettingsVisible = true
            return
        }

        // First-open Settings window dimensions must match the exact width & height of main window
        let mainSize = mainWindow?.frame.size ?? NSSize(width: 960, height: 680)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: mainSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask — Settings"
        win.minSize = NSSize(width: 720, height: 520)
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: SettingsView(prefs: prefs))

        if windowPersistence.hasSavedLayout(for: "settings") {
            windowPersistence.restore(window: win, windowID: "settings", defaultSize: mainSize, minSize: NSSize(width: 720, height: 520))
        } else {
            win.identifier = NSUserInterfaceItemIdentifier("settings")
            win.delegate = windowPersistence
            win.setFrame(NSRect(origin: .zero, size: mainSize), display: true)
            win.center()
        }

        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        uiState.isSettingsVisible = true
    }

    @objc private func toggleSettingsWindow() {
        if let existing = settingsWindow, existing.isVisible {
            windowPersistence.record(window: existing)
            existing.orderOut(nil)
            uiState.isSettingsVisible = false
        } else {
            openSettingsWindow()
        }
    }

    @objc private func openHelpSearch() {
        let key = "help_search"
        let defaultSize = NSSize(width: 760, height: 560)
        let minSize = NSSize(width: 660, height: 480)

        if let existing = helpWindows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask — Search Help"
        win.minSize = minSize
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: SearchHelpWindowView())
        windowPersistence.restore(window: win, windowID: key, defaultSize: defaultSize, minSize: minSize)
        helpWindows[key] = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc private func openHelpTopic(_ sender: NSMenuItem) {
        let topicID = (sender.representedObject as? String) ?? "features-and-usage"
        guard let topic = HelpTopic.standardMacTopics.first(where: { $0.id == topicID }) else { return }
        openDedicatedHelpTopicWindow(topic: topic)
    }

    private func openDedicatedHelpTopicWindow(topic: HelpTopic) {
        let key = "help_\(topic.id)"
        let defaultSize = NSSize(width: 760, height: 560)
        let minSize = NSSize(width: 660, height: 480)

        if let existing = helpWindows[key] {
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Foliocask — \(topic.title)"
        win.minSize = minSize
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: HelpTopicWindowView(topic: topic))
        windowPersistence.restore(window: win, windowID: key, defaultSize: defaultSize, minSize: minSize)
        helpWindows[key] = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc private func openAboutWindow() {
        let defaultSize = NSSize(width: 560, height: 320)
        let minSize = NSSize(width: 520, height: 300)

        if let existing = aboutWindow {
            existing.minSize = minSize
            if existing.frame.width < minSize.width || existing.frame.height < minSize.height {
                existing.setFrame(NSRect(origin: existing.frame.origin, size: defaultSize), display: true)
            }
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "About Foliocask"
        win.minSize = minSize
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: AboutFoliocaskView())
        windowPersistence.restore(window: win, windowID: "about", defaultSize: defaultSize, minSize: minSize)
        aboutWindow = win
        win.makeKeyAndOrderFront(nil)
    }

    @objc private func selectAppearanceMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = AppearanceMode(rawValue: raw) {
            prefs.appearanceMode = mode
        }
    }

    @objc private func toggleLaunchAtLogin() {
        prefs.launchAtLogin.toggle()
    }
}

@main
struct FoliocaskEntrypoint {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
