import Foundation

final class MessagesManager {
    static let shared = MessagesManager()
    private init() {}

    /// `recipient` must be a phone number or email/Apple ID handle —
    /// AppleScript's `buddy` lookup doesn't resolve arbitrary contact
    /// names, so the caller (Gemini prompt) is instructed to only produce
    /// this proposal when it has an actual handle, not just a name.
    func sendMessage(to recipient: String, body: String) throws {
        let recipientExpr = AppleScriptRunner.stringExpression(from: recipient)
        let bodyExpr = AppleScriptRunner.stringExpression(from: body)

        let script = """
        tell application "Messages"
            set targetService to 1st service whose service type = iMessage
            set targetBuddy to buddy \(recipientExpr) of targetService
            send \(bodyExpr) to targetBuddy
        end tell
        """

        try AppleScriptRunner.run(script, appName: "Messages")
    }
}
