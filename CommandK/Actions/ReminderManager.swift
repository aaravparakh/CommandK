import EventKit
import AppKit

/// Wraps EventKit's Reminders side, mirroring `CalendarManager`. Only
/// creates reminders — no reading, editing, or deleting existing ones.
final class ReminderManager {
    static let shared = ReminderManager()

    private let store = EKEventStore()

    private init() {}

    enum ReminderError: Error, LocalizedError {
        case accessDenied
        case saveFailed(underlying: Error)
        case reminderNotFound(id: String)

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                return "Command-K doesn't have Reminders access. Open System Settings > Privacy & Security > Reminders to grant it."
            case .saveFailed(let error):
                return "Couldn't save the reminder: \(error.localizedDescription)"
            case .reminderNotFound(let id):
                return "Couldn't find a reminder with id '\(id)' — it may have already been deleted."
            }
        }
    }

    var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .reminder)
    }

    @discardableResult
    func requestAccessIfNeeded() async -> Bool {
        switch authorizationStatus {
        case .fullAccess:
            return true
        case .notDetermined:
            return (try? await store.requestFullAccessToReminders()) ?? false
        default:
            return false
        }
    }

    static func openRemindersPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    struct ReminderSummary {
        let id: String
        let title: String
        let dueDate: Date?
        let isCompleted: Bool
        let notes: String?
    }

    /// Read-only. EventKit's reminder fetch is callback-based (no sync
    /// equivalent, unlike events), so this wraps it in a continuation.
    /// `includeCompleted: false` is the common case — "what's still on my
    /// list" almost always means outstanding items only.
    func listReminders(includeCompleted: Bool) async throws -> [ReminderSummary] {
        guard authorizationStatus == .fullAccess else {
            throw ReminderError.accessDenied
        }

        let predicate = includeCompleted
            ? store.predicateForReminders(in: nil)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)

        let reminders: [EKReminder] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { fetched in
                continuation.resume(returning: fetched ?? [])
            }
        }

        return reminders
            .sorted { dueDate(from: $0) ?? .distantFuture < dueDate(from: $1) ?? .distantFuture }
            .map {
                ReminderSummary(
                    id: $0.calendarItemIdentifier,
                    title: $0.title ?? "(untitled)",
                    dueDate: dueDate(from: $0),
                    isCompleted: $0.isCompleted,
                    notes: $0.notes
                )
            }
    }

    /// `EKReminder.dueDateComponents` usually has no `.calendar` set, so its
    /// own `.date` property returns nil — resolve it against the current
    /// calendar explicitly instead.
    private func dueDate(from reminder: EKReminder) -> Date? {
        guard let components = reminder.dueDateComponents else { return nil }
        return Calendar.current.date(from: components)
    }

    /// Read-only. Fetches a single reminder by its exact identifier.
    /// `EKEventStore.calendarItem(withIdentifier:)` works synchronously for
    /// both events and reminders — no completion handler needed here,
    /// unlike the bulk `fetchReminders` search.
    func reminderSummary(id: String) throws -> ReminderSummary? {
        guard authorizationStatus == .fullAccess else {
            throw ReminderError.accessDenied
        }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            return nil
        }
        return ReminderSummary(
            id: reminder.calendarItemIdentifier,
            title: reminder.title ?? "(untitled)",
            dueDate: dueDate(from: reminder),
            isCompleted: reminder.isCompleted,
            notes: reminder.notes
        )
    }

    /// Marks the reminder completed. Caller is responsible for having
    /// already shown a confirmation UI and received explicit approval.
    @discardableResult
    func completeReminder(id: String) throws -> ReminderSummary {
        try setCompleted(id: id, completed: true)
    }

    /// Sets completion state either direction — `completed: false` is used
    /// by undo, to reverse a completeReminder action.
    @discardableResult
    func setCompleted(id: String, completed: Bool) throws -> ReminderSummary {
        guard authorizationStatus == .fullAccess else {
            throw ReminderError.accessDenied
        }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw ReminderError.reminderNotFound(id: id)
        }
        reminder.isCompleted = completed

        do {
            try store.save(reminder, commit: true)
            return ReminderSummary(
                id: reminder.calendarItemIdentifier,
                title: reminder.title ?? "(untitled)",
                dueDate: dueDate(from: reminder),
                isCompleted: completed,
                notes: reminder.notes
            )
        } catch {
            throw ReminderError.saveFailed(underlying: error)
        }
    }

    /// Deletes the reminder. Caller is responsible for having already shown
    /// a confirmation UI and received explicit approval.
    func deleteReminder(id: String) throws {
        guard authorizationStatus == .fullAccess else {
            throw ReminderError.accessDenied
        }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw ReminderError.reminderNotFound(id: id)
        }
        do {
            try store.remove(reminder, commit: true)
        } catch {
            throw ReminderError.saveFailed(underlying: error)
        }
    }

    /// Creates the reminder. `dueDate` is optional — many reminders are
    /// just "remember to do X" with no specific time.
    func createReminder(title: String, dueDate: Date?, notes: String?) throws -> String {
        guard authorizationStatus == .fullAccess else {
            throw ReminderError.accessDenied
        }

        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.notes = notes
        reminder.calendar = store.defaultCalendarForNewReminders()

        if let dueDate {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: dueDate
            )
            // Also add an alarm at the due time, otherwise EventKit sets
            // the due date without ever actually notifying the user.
            reminder.addAlarm(EKAlarm(absoluteDate: dueDate))
        }

        do {
            try store.save(reminder, commit: true)
            return reminder.calendarItemIdentifier
        } catch {
            throw ReminderError.saveFailed(underlying: error)
        }
    }
}
