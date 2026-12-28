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
            return "No open notebook.google.com or notebooklm.google.com tab was found in Google Chrome or Safari. Open it via Step 1 first."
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
        tell application "System Events"
            if not (exists process "Google Chrome") then return "__NOT_RUNNING__"
        end tell
        tell application "Google Chrome"
            repeat with w in windows
                repeat with t in tabs of w
                    set tabURL to URL of t
                    if tabURL contains "notebooklm.google.com" or tabURL contains "notebook.google.com" then
                        return execute t javascript "\(escapedJS)"
                    end if
                end repeat
            end repeat
            return "__NO_TAB__"
        end tell
        """
    }

    public static func safariAppleScript(jsSource: String = GoogleNotebookSyncParser.domExtractionScript) -> String {
        let escapedJS = escapeForAppleScript(jsSource)
        return """
        tell application "System Events"
            if not (exists process "Safari") then return "__NOT_RUNNING__"
        end tell
        tell application "Safari"
            repeat with w in windows
                repeat with t in tabs of w
                    set tabURL to URL of t
                    if tabURL contains "notebooklm.google.com" or tabURL contains "notebook.google.com" then
                        return do JavaScript "\(escapedJS)" in t
                    end if
                end repeat
            end repeat
            return "__NO_TAB__"
        end tell
        """
    }

    public static func pullVisibleNotebooks() -> Result<[NotebookItem], BrowserSyncError> {
        let candidates: [(name: String, source: String)] = [
            ("Google Chrome", chromeAppleScript()),
            ("Safari", safariAppleScript())
        ]

        var sawNotFound = false
        for candidate in candidates {
            var errorDict: NSDictionary?
            guard let script = NSAppleScript(source: candidate.source) else { continue }
            let descriptor = script.executeAndReturnError(&errorDict)

            if let err = errorDict {
                let errNum = (err[NSAppleScript.errorNumber] as? Int) ?? 0
                let errMsg = (err[NSAppleScript.errorMessage] as? String) ?? "Unknown AppleScript error"
                if errNum == -1743 {
                    return .failure(.automationPermissionDenied)
                }
                if errMsg.localizedCaseInsensitiveContains("Allow JavaScript from Apple Events")
                    || errMsg.localizedCaseInsensitiveContains("JavaScript through AppleScript is turned off") {
                    return .failure(.appleEventsJavaScriptDisabled(browser: candidate.name))
                }
                // If browser not running or another browser might have it, keep checking next
                continue
            }

            let raw = descriptor.stringValue ?? ""
            if raw == "__NOT_RUNNING__" || raw == "__NO_TAB__" || raw.isEmpty {
                sawNotFound = true
                continue
            }

            do {
                let parsed = try GoogleNotebookSyncParser.parse(jsonString: raw)
                if parsed.isEmpty {
                    return .failure(.emptyExtraction)
                }
                return .success(parsed)
            } catch {
                return .failure(.scriptFailure(error.localizedDescription))
            }
        }

        return .failure(sawNotFound ? .noMatchingTabFound : .noMatchingTabFound)
    }
}
