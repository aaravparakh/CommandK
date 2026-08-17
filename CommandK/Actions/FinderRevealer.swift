import AppKit

enum FinderRevealer {
    enum FinderRevealerError: Error, LocalizedError {
        case pathNotFound(String)

        var errorDescription: String? {
            switch self {
            case .pathNotFound(let path):
                return "Command-K couldn't find anything at '\(path)'."
            }
        }
    }

    /// Selects `path` in a Finder window. Only reveals — never moves,
    /// renames, or deletes anything.
    static func reveal(path: String) throws {
        let expanded = (path as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: expanded) else {
            throw FinderRevealerError.pathNotFound(path)
        }
        NSWorkspace.shared.selectFile(expanded, inFileViewerRootedAtPath: "")
    }
}
