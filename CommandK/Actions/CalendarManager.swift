import EventKit
import AppKit

/// Wraps EventKit for the one action Phase 4 supports: creating a calendar
/// event. Deliberately narrow — no reading, editing, or deleting existing
/// events yet.
final class CalendarManager {
    static let shared = CalendarManager()

    private let store = EKEventStore()

    private init() {}

    enum CalendarError: Error, LocalizedError {
        case accessDenied
        case saveFailed(underlying: Error)
        case eventNotFound(id: String)

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                return "Command-K doesn't have Calendar access. Open System Settings > Privacy & Security > Calendars to grant it."
            case .saveFailed(let error):
                return "Couldn't save the event: \(error.localizedDescription)"
            case .eventNotFound(let id):
                return "Couldn't find a calendar event with id '\(id)' — it may have already been deleted."
            }
        }
    }

    var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    /// Requests full Calendar access if not already determined. Returns
    /// whether Command-K is authorized to create events after the call.
    @discardableResult
    func requestAccessIfNeeded() async -> Bool {
        switch authorizationStatus {
        case .fullAccess:
            return true
        case .notDetermined:
            return (try? await store.requestFullAccessToEvents()) ?? false
        default:
            // .denied, .restricted, .writeOnly (legacy), etc. — can't
            // silently re-prompt; the user must flip this in Settings.
            return false
        }
    }

    static func openCalendarPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    struct EventSummary {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let calendarName: String
        let notes: String?
    }

    /// Read-only. Returns events in [start, end), sorted by start time.
    /// Caller is responsible for access having already been granted (or
    /// granting it) — this does not prompt on its own.
    func listEvents(from start: Date, to end: Date) throws -> [EventSummary] {
        guard authorizationStatus == .fullAccess else {
            throw CalendarError.accessDenied
        }

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate)

        return events
            .sorted { $0.startDate < $1.startDate }
            .map {
                EventSummary(
                    id: $0.eventIdentifier ?? "(no identifier)",
                    title: $0.title ?? "(untitled)",
                    start: $0.startDate,
                    end: $0.endDate,
                    calendarName: $0.calendar?.title ?? "(unknown calendar)",
                    notes: $0.notes
                )
            }
    }

    /// Read-only. Fetches a single event by its exact identifier — used to
    /// resolve list_calendar_events results into a specific target for
    /// update/delete, and to build "before" state for confirmation UI.
    func eventSummary(id: String) throws -> EventSummary? {
        guard authorizationStatus == .fullAccess else {
            throw CalendarError.accessDenied
        }
        guard let event = store.event(withIdentifier: id) else {
            return nil
        }
        return EventSummary(
            id: event.eventIdentifier ?? id,
            title: event.title ?? "(untitled)",
            start: event.startDate,
            end: event.endDate,
            calendarName: event.calendar?.title ?? "(unknown calendar)",
            notes: event.notes
        )
    }

    /// Applies the given new values to an existing event. Caller is
    /// responsible for having already shown a confirmation UI (with the
    /// before/after diff) and received explicit approval.
    @discardableResult
    func updateEvent(id: String, title: String, start: Date, end: Date, notes: String?) throws -> EventSummary {
        guard authorizationStatus == .fullAccess else {
            throw CalendarError.accessDenied
        }
        guard let event = store.event(withIdentifier: id) else {
            throw CalendarError.eventNotFound(id: id)
        }

        event.title = title
        event.startDate = start
        event.endDate = end
        event.notes = notes

        do {
            try store.save(event, span: .thisEvent)
            return EventSummary(
                id: event.eventIdentifier ?? id,
                title: title,
                start: start,
                end: end,
                calendarName: event.calendar?.title ?? "(unknown calendar)",
                notes: notes
            )
        } catch {
            throw CalendarError.saveFailed(underlying: error)
        }
    }

    /// Deletes the event. Caller is responsible for having already shown a
    /// confirmation UI and received explicit approval.
    func deleteEvent(id: String) throws {
        guard authorizationStatus == .fullAccess else {
            throw CalendarError.accessDenied
        }
        guard let event = store.event(withIdentifier: id) else {
            throw CalendarError.eventNotFound(id: id)
        }
        do {
            try store.remove(event, span: .thisEvent)
        } catch {
            throw CalendarError.saveFailed(underlying: error)
        }
    }

    /// Creates the event. Caller is responsible for having already shown a
    /// confirmation UI and received explicit approval — this method does
    /// not ask again.
    func createEvent(title: String, start: Date, end: Date, notes: String?) throws -> String {
        guard authorizationStatus == .fullAccess else {
            throw CalendarError.accessDenied
        }

        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = end
        event.notes = notes
        event.calendar = store.defaultCalendarForNewEvents

        do {
            try store.save(event, span: .thisEvent)
            return event.eventIdentifier ?? "(no identifier)"
        } catch {
            throw CalendarError.saveFailed(underlying: error)
        }
    }
}
