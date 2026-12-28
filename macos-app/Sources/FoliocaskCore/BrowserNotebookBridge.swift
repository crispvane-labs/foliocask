import AppKit
import Foundation

public enum BrowserSyncError: LocalizedError, Equatable {
    case noMatchingTabFound
    case appleEventsJavaScriptDisabled(browser: String)
    case automationPermissionDenied
    case emptyExtraction
    case scriptFailure(String)

    public var errorDescription: String? {
        switch self {
        case .noMatchingTabFound:
            return "No open https://notebook.google.com/ tab was found in Google Chrome or Safari. Open it via Step 1 first."
        case .appleEventsJavaScriptDisabled(let browser):
            if browser == "Google Chrome" {
                return "In Google Chrome, enable View → Developer → Allow JavaScript from Apple Events once, then click Push all visible notebooks into Foliocask again."
            }
            return "In Safari, enable Develop → Allow JavaScript from Apple Events once, then click Push all visible notebooks into Foliocask again."
        case .automationPermissionDenied:
            return "macOS Automation permission was denied. Allow Foliocask under System Settings → Privacy & Security → Automation."
        case .emptyExtraction:
            return "Found your Google Notebook tab, but 0 visible notebooks were detected yet. Make sure you are signed in and viewing your notebooks list."
        case .scriptFailure(let msg):
            return "Browser sync failed: \(msg)"
        }
    }
}

/// Native macOS AppleScript bridge that pulls visible notebook titles/URLs/summaries
/// directly from the user's signed-in Google Chrome or Safari tab on explicit button click.
public enum BrowserNotebookBridge {
    /// Escapes a JavaScript source string safely for embedding inside an AppleScript double-quoted string literal.
    public static func escapeForAppleScript(_ js: String) -> String {
        js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }

    public static func chromeAppleScript(jsSource: String = GoogleNotebookSyncParser.domExtractionScript) -> String {
        let escapedJS = escapeForAppleScript(jsSource)
        return """
        with timeout of 30 seconds
        tell application "Google Chrome"
            repeat with w in windows
                repeat with t in tabs of w
                    set tabURL to URL of t
                    if tabURL is not missing value and tabURL starts with "https://notebook.google.com/" then
                        return execute t javascript "\(escapedJS)"
                    end if
                end repeat
            end repeat
            return "__NO_TAB__"
        end tell
        end timeout
        """
    }

    public static func safariAppleScript(jsSource: String = GoogleNotebookSyncParser.domExtractionScript) -> String {
        let escapedJS = escapeForAppleScript(jsSource)
        return """
        with timeout of 30 seconds
        tell application "Safari"
            repeat with w in windows
                repeat with t in tabs of w
                    set tabURL to URL of t
                    if tabURL is not missing value and tabURL starts with "https://notebook.google.com/" then
                        return do JavaScript "\(escapedJS)" in t
                    end if
                end repeat
            end repeat
            return "__NO_TAB__"
        end tell
        end timeout
        """
    }

    /// NSAppleScript may only be used on the main thread.
    @MainActor
    public static func pullVisibleNotebooks() -> Result<[NotebookItem], BrowserSyncError> {
        firstUsable([
            { pull(from: "Google Chrome", bundleID: "com.google.Chrome", source: chromeAppleScript()) },
            { pull(from: "Safari", bundleID: "com.apple.Safari", source: safariAppleScript()) }
        ])
    }

    /// Returns the first success. Otherwise reports the first problem that is more specific than "no tab found".
    @MainActor
    static func firstUsable(
        _ attempts: [@MainActor () -> Result<[NotebookItem], BrowserSyncError>]
    ) -> Result<[NotebookItem], BrowserSyncError> {
        var problem = BrowserSyncError.noMatchingTabFound
        for attempt in attempts {
            switch attempt() {
            case .success(let items):
                return .success(items)
            case .failure(let error):
                if problem == .noMatchingTabFound { problem = error }
            }
        }
        return .failure(problem)
    }

    @MainActor
    private static func pull(from browser: String, bundleID: String, source: String) -> Result<[NotebookItem], BrowserSyncError> {
        // Checked here because running the script would launch the browser, or ask where it is if not installed.
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else {
            return .failure(.noMatchingTabFound)
        }
        guard let script = NSAppleScript(source: source) else {
            return .failure(.scriptFailure("The \(browser) script could not be created."))
        }
        var errorDict: NSDictionary?
        let raw = script.executeAndReturnError(&errorDict).stringValue ?? ""

        if let err = errorDict {
            let message = (err[NSAppleScript.errorMessage] as? String) ?? "Unknown AppleScript error"
            if (err[NSAppleScript.errorNumber] as? Int) == -1743 {
                return .failure(.automationPermissionDenied)
            }
            if message.localizedCaseInsensitiveContains("Allow JavaScript from Apple Events")
                || message.localizedCaseInsensitiveContains("JavaScript through AppleScript is turned off") {
                return .failure(.appleEventsJavaScriptDisabled(browser: browser))
            }
            return .failure(.scriptFailure("\(browser): \(message)"))
        }
        guard raw != "__NO_TAB__" else { return .failure(.noMatchingTabFound) }
        guard !raw.isEmpty else { return .failure(.emptyExtraction) }
        do {
            let parsed = try GoogleNotebookSyncParser.parse(jsonString: raw)
            return parsed.isEmpty ? .failure(.emptyExtraction) : .success(parsed)
        } catch {
            return .failure(.scriptFailure(error.localizedDescription))
        }
    }
}
