import AppKit

enum OpenURLManager {
    enum OpenURLError: Error, LocalizedError {
        case failedToOpen(URL)

        var errorDescription: String? {
            switch self {
            case .failedToOpen(let url):
                return "Command-K couldn't open \(url.absoluteString)."
            }
        }
    }

    @discardableResult
    static func open(_ url: URL) throws -> Bool {
        guard NSWorkspace.shared.open(url) else {
            throw OpenURLError.failedToOpen(url)
        }
        return true
    }
}
