import Foundation

/// Tracks confirmed actions for the lifetime of the app (in-memory only —
/// resets on relaunch, never written to disk). Powers the "Recent Actions"
/// window and its per-action Undo button.
///
/// Undo is only offered for actions Command-K itself performed and that
/// have a clean reversal — sending a message or opening a URL can't be
/// meaningfully "undone", so those are recorded for visibility but with
/// no undo option.
@MainActor
final class SessionActionHistory: ObservableObject {
    static let shared = SessionActionHistory()

    private init() {}

    @Published private(set) var entries: [Entry] = []

    private let maxEntries = 10

    struct Entry: Identifiable {
        let id = UUID()
        let timestamp = Date()
        let summary: String
        let undo: Undo?
    }

    enum Undo {
        case deleteEvent(id: String)
        case deleteReminder(id: String)
        case revertEventUpdate(id: String, oldTitle: String, oldStart: Date, oldEnd: Date, oldNotes: String?)
        case uncompleteReminder(id: String)
        case recreateEvent(title: String, start: Date, end: Date, notes: String?)
        case recreateReminder(title: String, due: Date?, notes: String?)

        /// Performs the reversal. Thrown errors are surfaced in the Recent
        /// Actions window rather than silently swallowed.
        func perform() throws {
            switch self {
            case .deleteEvent(let id):
                try CalendarManager.shared.deleteEvent(id: id)
            case .deleteReminder(let id):
                try ReminderManager.shared.deleteReminder(id: id)
            case .revertEventUpdate(let id, let oldTitle, let oldStart, let oldEnd, let oldNotes):
                try CalendarManager.shared.updateEvent(id: id, title: oldTitle, start: oldStart, end: oldEnd, notes: oldNotes)
            case .uncompleteReminder(let id):
                try ReminderManager.shared.setCompleted(id: id, completed: false)
            case .recreateEvent(let title, let start, let end, let notes):
                _ = try CalendarManager.shared.createEvent(title: title, start: start, end: end, notes: notes)
            case .recreateReminder(let title, let due, let notes):
                _ = try ReminderManager.shared.createReminder(title: title, dueDate: due, notes: notes)
            }
        }
    }

    func record(summary: String, undo: Undo?) {
        entries.insert(Entry(summary: summary, undo: undo), at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.id == entry.id }
    }
}
