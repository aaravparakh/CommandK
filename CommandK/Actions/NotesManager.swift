import Foundation

final class NotesManager {
    static let shared = NotesManager()
    private init() {}

    func createNote(title: String, body: String) throws {
        let titleExpr = AppleScriptRunner.stringExpression(from: title)
        let bodyExpr = AppleScriptRunner.stringExpression(from: body)

        let script = """
        tell application "Notes"
            make new note with properties {name:\(titleExpr), body:\(bodyExpr)}
        end tell
        """

        try AppleScriptRunner.run(script, appName: "Notes")
    }
}
