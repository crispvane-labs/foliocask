import SwiftUI
import ServiceManagement
import FoliocaskCore

@MainActor
public final class AppPreferences: ObservableObject {
    @Published public var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "fc.appearanceMode")
            applyAppearance()
            onAppearanceChanged?(appearanceMode)
        }
    }

    @Published public var launchAtLogin: Bool {
        didSet {
            if !isRevertingLoginItem { updateLoginItem() }
            onLaunchAtLoginChanged?(launchAtLogin)
        }
    }
    private var isRevertingLoginItem = false

    public var onAppearanceChanged: ((AppearanceMode) -> Void)?
    public var onLaunchAtLoginChanged: ((Bool) -> Void)?

    @Published public var shortcutMapping: ShortcutMapping {
        didSet {
            if let data = try? JSONEncoder().encode(shortcutMapping) {
                UserDefaults.standard.set(data, forKey: "fc.shortcutMapping")
            }
        }
    }

    @Published public var loginStatusNote: String = ""

    public init() {
        let savedAppearance = UserDefaults.standard.string(forKey: "fc.appearanceMode")
            .flatMap(AppearanceMode.init(rawValue:)) ?? .auto
        self.appearanceMode = savedAppearance
        // macOS is the source of truth: the user can also change this in System Settings.
        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        if let data = UserDefaults.standard.data(forKey: "fc.shortcutMapping"),
           let decoded = try? JSONDecoder().decode(ShortcutMapping.self, from: data) {
            self.shortcutMapping = decoded
        } else {
            self.shortcutMapping = ShortcutMapping()
        }
    }

    public func applyAppearance() {
        switch appearanceMode {
        case .light:
            NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp?.appearance = NSAppearance(named: .darkAqua)
        case .auto:
            NSApp?.appearance = nil
        }
    }

    private func updateLoginItem() {
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
                loginStatusNote = SMAppService.mainApp.status == .requiresApproval
                    ? "Allow Foliocask in System Settings → General → Login Items to finish."
                    : "Registered to launch at macOS login."
            } else {
                try SMAppService.mainApp.unregister()
                loginStatusNote = "Launch at login disabled."
            }
        } catch {
            loginStatusNote = "Launch at login was not changed: \(error.localizedDescription)"
            isRevertingLoginItem = true
            launchAtLogin.toggle()
            isRevertingLoginItem = false
        }
    }
}

public struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject public var prefs: AppPreferences
    @State private var showShortcutEditor = false
    @State private var draftCombos: [ShortcutAction: String] = [:]

    public init(prefs: AppPreferences) {
        self.prefs = prefs
    }

    public var body: some View {
        let palette = MonochromePalette(colorScheme: colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Settings")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(palette.foreground)

                // Switch Light/Dark modes (Light, Dark, Auto)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Switch Light/Dark modes")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 10) {
                        ForEach(AppearanceMode.allCases, id: \.self) { mode in
                            Button(mode.label) {
                                prefs.appearanceMode = mode
                            }
                            .buttonStyle(MonochromeButtonStyle(isSelected: prefs.appearanceMode == mode))
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))

                // Launch app at Login
                VStack(alignment: .leading, spacing: 8) {
                    Text("Launch app at Login")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    HStack(spacing: 10) {
                        Button(prefs.launchAtLogin ? "Launch app at Login: Enabled" : "Launch app at Login: Disabled") {
                            prefs.launchAtLogin.toggle()
                        }
                        .buttonStyle(MonochromeButtonStyle(isSelected: prefs.launchAtLogin))
                    }
                    if !prefs.loginStatusNote.isEmpty {
                        Text(prefs.loginStatusNote)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.foreground)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))

                // Shortcut Mapping (all unassigned by default)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Shortcut Mapping")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.foreground)
                    Text("All shortcut keys are unassigned by default. Click Shortcut Mapping below to assign or clear custom shortcuts.")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.foreground)

                    Button("Shortcut Mapping") {
                        showShortcutEditor.toggle()
                        if showShortcutEditor {
                            for action in ShortcutAction.allCases {
                                draftCombos[action] = prefs.shortcutMapping.binding(for: action) ?? ""
                            }
                        }
                    }
                    .buttonStyle(MonochromeButtonStyle(isSelected: showShortcutEditor))

                    if showShortcutEditor {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(ShortcutAction.allCases) { action in
                                HStack {
                                    Text(action.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(palette.foreground)
                                        .frame(width: 200, alignment: .leading)
                                    MonochromeTextField("Unassigned", text: Binding(
                                        get: { draftCombos[action] ?? "" },
                                        set: { draftCombos[action] = $0 }
                                    ), padding: 6, cornerRadius: 6, borderWidth: 1.5)

                                    Button("Save") {
                                        prefs.shortcutMapping.setBinding(draftCombos[action], for: action)
                                    }
                                    .buttonStyle(MonochromeButtonStyle(isSelected: prefs.shortcutMapping.binding(for: action) != nil))
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.foreground, lineWidth: 2))
            }
            .padding(20)
        }
        .background(palette.background)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
