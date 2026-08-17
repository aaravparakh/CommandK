import Foundation
import AppKit

/// Runs AppleScript against other apps (Notes, Messages, etc.) via
/// NSAppleScript, and translates the specific "not authorized" error into
/// a clear, actionable message — since each target app needs its own
/// Automation permission grant in System Settings.
enum AppleScriptRunner {

    enum AppleScriptRunnerError: Error, LocalizedError {
        case automationDenied(app: String)
        case scriptFailed(app: String, number: Int, message: String)
        case compilationFailed

        var errorDescription: String? {
            switch self {
            case .automationDenied(let app):
                return "Command-K isn't authorized to control \(app). Open System Settings > Privacy & Security > Automation, find Command-K in the list, and enable \(app)."
            case .scriptFailed(let app, let number, let message):
                return "\(app) reported an error (\(number)): \(message)"
            case .compilationFailed:
                return "Command-K couldn't compile the AppleScript for this action."
            }
        }
    }

    /// Runs `source`, targeting `appName` purely for error-message purposes
    /// (the actual target app is whatever the script's own `tell
    /// application` block names — this should match).
    @discardableResult
    static func run(_ source: String, appName: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else {
            throw AppleScriptRunnerError.compilationFailed
        }

        var errorDict: NSDictionary?
        let result = script.executeAndReturnError(&errorDict)

        if let errorDict {
            let number = (errorDict[NSAppleScript.errorNumber] as? Int) ?? 0
            let message = (errorDict[NSAppleScript.errorMessage] as? String) ?? "Unknown AppleScript error."

            // -1743 (errAEEventNotPermitted) is the standard code for
            // "user hasn't approved (or has denied) Automation access"
            // between this app and the target app.
            if number == -1743 {
                throw AppleScriptRunnerError.automationDenied(app: appName)
            }
            throw AppleScriptRunnerError.scriptFailed(app: appName, number: number, message: message)
        }

        return result
    }

    static func openAutomationPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Turns arbitrary text into a safe-ish AppleScript string *expression*
    /// (not just a literal): escapes quotes/backslashes, and rewrites
    /// embedded newlines as `"line1" & return & "line2"` since AppleScript
    /// string literals can't contain raw newlines. Use the returned
    /// expression directly in generated script source (don't wrap it in
    /// extra quotes).
    static func stringExpression(from text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let lines = escaped.components(separatedBy: "\n")
        return lines.map { "\"\($0)\"" }.joined(separator: " & return & ")
    }
}
