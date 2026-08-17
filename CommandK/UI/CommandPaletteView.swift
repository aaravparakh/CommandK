import SwiftUI

/// Marked @MainActor so every `Task { ... }` created inside this view's
/// methods inherits main-actor isolation. The `await` calls inside those
/// tasks (network requests, EventKit, AppleScript) still run off the main
/// thread as normal — only the isolation of the *closure itself* changes,
/// which is what guarantees `stage = ...` assignments always happen back
/// on the main actor instead of triggering "Publishing changes from
/// background threads" warnings/crashes.
@MainActor
struct CommandPaletteView: View {
    @Binding var query: String
    /// Context captured the moment the panel opened (Phase 2).
    let context: CapturedContext?

    @FocusState private var isFocused: Bool
    @State private var stage: Stage = .idle
    @State private var task: Task<Void, Never>?
    /// Threaded across submits within this one palette session so follow-ups
    /// like "actually make it 4pm" have context. Naturally resets each time
    /// the palette opens, since CommandPaletteController creates a fresh
    /// CommandPaletteView (and therefore fresh @State) on every show().
    @State private var conversationHistory: GeminiClient.ConversationState = .empty

    fileprivate enum Stage {
        case idle
        case loading(String)
        case answer(String)
        case eventProposal(GeminiClient.CalendarEventProposal)
        case reminderProposal(GeminiClient.ReminderProposal)
        case noteProposal(GeminiClient.NoteProposal)
        case messageProposal(GeminiClient.MessageProposal)
        case urlProposal(GeminiClient.OpenURLProposal)
        case finderProposal(GeminiClient.RevealInFinderProposal)
        case updateEventProposal(GeminiClient.UpdateEventProposal)
        case deleteEventProposal(GeminiClient.DeleteEventProposal)
        case completeReminderProposal(GeminiClient.CompleteReminderProposal)
        case deleteReminderProposal(GeminiClient.DeleteReminderProposal)
        case creatingEvent
        case creatingReminder
        case creatingNote
        case sendingMessage
        case openingURL
        case revealingInFinder
        case updatingEvent
        case deletingEvent
        case completingReminder
        case deletingReminder
        case actionSucceeded(String)
        case error(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            inputRow

            switch stage {
            case .idle:
                EmptyView()
            case .loading(let statusText):
                statusCard(text: statusText, isBusy: true)
            case .creatingEvent:
                statusCard(text: "Creating event…", isBusy: true)
            case .creatingReminder:
                statusCard(text: "Creating reminder…", isBusy: true)
            case .creatingNote:
                statusCard(text: "Creating note…", isBusy: true)
            case .sendingMessage:
                statusCard(text: "Sending message…", isBusy: true)
            case .openingURL:
                statusCard(text: "Opening link…", isBusy: true)
            case .revealingInFinder:
                statusCard(text: "Revealing in Finder…", isBusy: true)
            case .updatingEvent:
                statusCard(text: "Updating event…", isBusy: true)
            case .deletingEvent:
                statusCard(text: "Deleting event…", isBusy: true)
            case .completingReminder:
                statusCard(text: "Completing reminder…", isBusy: true)
            case .deletingReminder:
                statusCard(text: "Deleting reminder…", isBusy: true)
            case .answer(let text):
                textCard(text)
            case .eventProposal(let proposal):
                eventConfirmationCard(proposal)
            case .reminderProposal(let proposal):
                reminderConfirmationCard(proposal)
            case .noteProposal(let proposal):
                noteConfirmationCard(proposal)
            case .messageProposal(let proposal):
                messageConfirmationCard(proposal)
            case .urlProposal(let proposal):
                urlConfirmationCard(proposal)
            case .finderProposal(let proposal):
                finderConfirmationCard(proposal)
            case .updateEventProposal(let proposal):
                updateEventConfirmationCard(proposal)
            case .deleteEventProposal(let proposal):
                deleteEventConfirmationCard(proposal)
            case .completeReminderProposal(let proposal):
                completeReminderConfirmationCard(proposal)
            case .deleteReminderProposal(let proposal):
                deleteReminderConfirmationCard(proposal)
            case .actionSucceeded(let text):
                statusCard(text: text, isBusy: false, tint: .green, icon: "checkmark.circle.fill")
            case .error(let message):
                statusCard(text: message, isBusy: false, tint: .red, icon: "exclamationmark.triangle.fill")
            }

            Spacer(minLength: 0)
        }
        .onAppear { isFocused = true }
        .onDisappear { task?.cancel() }
    }

    // MARK: - Input row

    private var inputRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "command")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Ask Command-K…", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 20))
                .focused($isFocused)
                .onSubmit(submit)

            if stage.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(cardBackground)
    }

    // MARK: - Cards

    private func textCard(_ text: String) -> some View {
        ScrollView {
            Text(text)
                .font(.system(size: 15))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .frame(maxHeight: 320)
        .background(cardBackground)
    }

    private func statusCard(
        text: String,
        isBusy: Bool,
        tint: Color = .secondary,
        icon: String? = nil
    ) -> some View {
        HStack(spacing: 10) {
            if isBusy {
                ProgressView().controlSize(.small)
            } else if let icon {
                Image(systemName: icon).foregroundStyle(tint)
            }
            Text(text)
                .font(.callout)
                .foregroundStyle(isBusy ? .secondary : tint)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(cardBackground)
    }

    private func eventConfirmationCard(_ proposal: GeminiClient.CalendarEventProposal) -> some View {
        confirmationCard(
            icon: "calendar.badge.plus",
            title: "Create Calendar Event",
            heading: proposal.title,
            detail: dateRangeDescription(start: proposal.start, end: proposal.end),
            extra: proposal.notes
        ) {
            confirmEvent(proposal)
        }
    }

    private func reminderConfirmationCard(_ proposal: GeminiClient.ReminderProposal) -> some View {
        confirmationCard(
            icon: "checklist",
            title: "Create Reminder",
            heading: proposal.title,
            detail: proposal.due.map(dueDescription) ?? "No due date",
            extra: proposal.notes
        ) {
            confirmReminder(proposal)
        }
    }

    private func noteConfirmationCard(_ proposal: GeminiClient.NoteProposal) -> some View {
        confirmationCard(
            icon: "note.text.badge.plus",
            title: "Create Note",
            heading: proposal.title,
            detail: nil,
            extra: proposal.body
        ) {
            confirmNote(proposal)
        }
    }

    private func messageConfirmationCard(_ proposal: GeminiClient.MessageProposal) -> some View {
        confirmationCard(
            icon: "message.badge.filled.fill",
            title: "Send iMessage",
            heading: "To: \(proposal.recipient)",
            detail: nil,
            extra: proposal.message
        ) {
            confirmMessage(proposal)
        }
    }

    private func urlConfirmationCard(_ proposal: GeminiClient.OpenURLProposal) -> some View {
        confirmationCard(
            icon: "link",
            title: "Open Link",
            heading: proposal.url.absoluteString,
            detail: nil,
            extra: nil
        ) {
            confirmOpenURL(proposal)
        }
    }

    private func finderConfirmationCard(_ proposal: GeminiClient.RevealInFinderProposal) -> some View {
        confirmationCard(
            icon: "folder",
            title: "Reveal in Finder",
            heading: proposal.path,
            detail: nil,
            extra: nil
        ) {
            confirmRevealInFinder(proposal)
        }
    }

    /// Bespoke layout (not the shared `confirmationCard`) since this needs
    /// an explicit before → after diff, not just a single heading/detail.
    private func updateEventConfirmationCard(_ proposal: GeminiClient.UpdateEventProposal) -> some View {
        let titleChanged = proposal.oldTitle != proposal.newTitle
        let timeChanged = proposal.oldStart != proposal.newStart || proposal.oldEnd != proposal.newEnd

        return VStack(alignment: .leading, spacing: 12) {
            Label("Update Calendar Event", systemImage: "calendar.badge.clock")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                if titleChanged {
                    diffRow(label: "Title", old: proposal.oldTitle, new: proposal.newTitle)
                } else {
                    Text(proposal.newTitle)
                        .font(.system(size: 16, weight: .semibold))
                }

                if timeChanged {
                    diffRow(
                        label: "When",
                        old: dateRangeDescription(start: proposal.oldStart, end: proposal.oldEnd),
                        new: dateRangeDescription(start: proposal.newStart, end: proposal.newEnd)
                    )
                } else {
                    Text(dateRangeDescription(start: proposal.newStart, end: proposal.newEnd))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if !titleChanged && !timeChanged {
                    Text("Only notes are changing.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { cancelProposal() }
                Button("Confirm") { confirmUpdateEvent(proposal) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    private func diffRow(label: String, old: String, new: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.tertiary)
            HStack(spacing: 6) {
                Text(old)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .strikethrough()
                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text(new)
                    .font(.system(size: 15, weight: .semibold))
            }
        }
    }

    private func deleteEventConfirmationCard(_ proposal: GeminiClient.DeleteEventProposal) -> some View {
        confirmationCard(
            icon: "calendar.badge.minus",
            title: "Delete Calendar Event",
            heading: proposal.title,
            detail: dateRangeDescription(start: proposal.start, end: proposal.end),
            extra: nil
        ) {
            confirmDeleteEvent(proposal)
        }
    }

    private func completeReminderConfirmationCard(_ proposal: GeminiClient.CompleteReminderProposal) -> some View {
        confirmationCard(
            icon: "checkmark.circle",
            title: "Complete Reminder",
            heading: proposal.title,
            detail: nil,
            extra: nil
        ) {
            confirmCompleteReminder(proposal)
        }
    }

    private func deleteReminderConfirmationCard(_ proposal: GeminiClient.DeleteReminderProposal) -> some View {
        confirmationCard(
            icon: "trash",
            title: "Delete Reminder",
            heading: proposal.title,
            detail: proposal.dueDate.map(dueDescription),
            extra: nil
        ) {
            confirmDeleteReminder(proposal)
        }
    }

    /// Shared layout for all four proposal cards: icon+title, a heading
    /// line, an optional detail line, optional extra text (notes/body/
    /// message content), and Confirm/Cancel.
    private func confirmationCard(
        icon: String,
        title: String,
        heading: String,
        detail: String?,
        extra: String?,
        onConfirm: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text(heading)
                    .font(.system(size: 16, weight: .semibold))
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if let extra, !extra.isEmpty {
                    Text(extra)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .padding(.top, 2)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { cancelProposal() }
                Button("Confirm", action: onConfirm)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .background(cardBackground)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(.regularMaterial)
            .shadow(color: .black.opacity(0.2), radius: 20, y: 6)
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.quaternary, lineWidth: 1)
            }
    }

    private func dateRangeDescription(start: Date, end: Date) -> String {
        let dayFormatter = DateFormatter()
        dayFormatter.dateStyle = .full
        dayFormatter.timeStyle = .none

        let timeFormatter = DateFormatter()
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short

        return "\(dayFormatter.string(from: start)) · \(timeFormatter.string(from: start)) – \(timeFormatter.string(from: end))"
    }

    private func dueDescription(_ due: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        return "Due \(formatter.string(from: due))"
    }

    // MARK: - Submit

    private func submit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let context else {
            stage = .error("No context available for this request.")
            return
        }

        task?.cancel()
        stage = .loading("Thinking…")
        query = "" // clear the input so a follow-up can be typed right away

        task = Task { @MainActor in
            do {
                let (result, updatedHistory) = try await GeminiClient.requestAction(
                    context: context,
                    userQuery: trimmed,
                    history: conversationHistory,
                    onStatus: { [self] statusText in
                        Task { @MainActor in
                            // Only overwrite if we're still in the loading
                            // stage — a stray late status update shouldn't
                            // clobber a stage that already moved on.
                            if case .loading = stage {
                                stage = .loading(statusText)
                            }
                        }
                    }
                )
                guard !Task.isCancelled else { return }
                conversationHistory = updatedHistory
                switch result {
                case .answer(let text):
                    stage = .answer(text)
                case .proposedEvent(let proposal):
                    stage = .eventProposal(proposal)
                case .proposedReminder(let proposal):
                    stage = .reminderProposal(proposal)
                case .proposedNote(let proposal):
                    stage = .noteProposal(proposal)
                case .proposedMessage(let proposal):
                    stage = .messageProposal(proposal)
                case .proposedOpenURL(let proposal):
                    stage = .urlProposal(proposal)
                case .proposedRevealInFinder(let proposal):
                    stage = .finderProposal(proposal)
                case .proposedUpdateEvent(let proposal):
                    stage = .updateEventProposal(proposal)
                case .proposedDeleteEvent(let proposal):
                    stage = .deleteEventProposal(proposal)
                case .proposedCompleteReminder(let proposal):
                    stage = .completeReminderProposal(proposal)
                case .proposedDeleteReminder(let proposal):
                    stage = .deleteReminderProposal(proposal)
                }
            } catch is CancellationError {
                // Expected on dismiss; not a user-facing error.
            } catch {
                guard !Task.isCancelled else { return }
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    // MARK: - Cancel

    private func cancelProposal() {
        conversationHistory = conversationHistory.appendingNote("the user cancelled that — did not proceed")
        stage = .idle
    }

    // MARK: - Confirm actions

    private func confirmEvent(_ proposal: GeminiClient.CalendarEventProposal) {
        stage = .creatingEvent
        task = Task { @MainActor in
            let authorized = await CalendarManager.shared.requestAccessIfNeeded()
            guard authorized else {
                stage = .error("Command-K doesn't have Calendar access. Open System Settings > Privacy & Security > Calendars.")
                return
            }
            do {
                let identifier = try CalendarManager.shared.createEvent(
                    title: proposal.title, start: proposal.start, end: proposal.end, notes: proposal.notes
                )
                ActionLogger.log(
                    "Created calendar event '\(proposal.title)' " +
                    "(\(proposal.start) – \(proposal.end)), id=\(identifier), confirmed by user."
                )
                SessionActionHistory.shared.record(
                    summary: "Created event \"\(proposal.title)\"",
                    undo: .deleteEvent(id: identifier)
                )
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: created the calendar event")
                stage = .actionSucceeded("Created \"\(proposal.title)\" on your calendar.")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmReminder(_ proposal: GeminiClient.ReminderProposal) {
        stage = .creatingReminder
        task = Task { @MainActor in
            let authorized = await ReminderManager.shared.requestAccessIfNeeded()
            guard authorized else {
                stage = .error("Command-K doesn't have Reminders access. Open System Settings > Privacy & Security > Reminders.")
                return
            }
            do {
                let identifier = try ReminderManager.shared.createReminder(
                    title: proposal.title, dueDate: proposal.due, notes: proposal.notes
                )
                let dueDescription = proposal.due.map { "due \($0)" } ?? "no due date"
                ActionLogger.log(
                    "Created reminder '\(proposal.title)' (\(dueDescription)), id=\(identifier), confirmed by user."
                )
                SessionActionHistory.shared.record(
                    summary: "Created reminder \"\(proposal.title)\"",
                    undo: .deleteReminder(id: identifier)
                )
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: created the reminder")
                stage = .actionSucceeded("Created reminder \"\(proposal.title)\".")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmNote(_ proposal: GeminiClient.NoteProposal) {
        stage = .creatingNote
        task = Task { @MainActor in
            do {
                try NotesManager.shared.createNote(title: proposal.title, body: proposal.body)
                ActionLogger.log("Created note '\(proposal.title)', confirmed by user.")
                // No reliable id back from AppleScript's `make new note`
                // without more plumbing, so this isn't undo-able yet.
                SessionActionHistory.shared.record(summary: "Created note \"\(proposal.title)\"", undo: nil)
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: created the note")
                stage = .actionSucceeded("Created note \"\(proposal.title)\".")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmMessage(_ proposal: GeminiClient.MessageProposal) {
        stage = .sendingMessage
        task = Task { @MainActor in
            do {
                try MessagesManager.shared.sendMessage(to: proposal.recipient, body: proposal.message)
                ActionLogger.log("Sent iMessage to '\(proposal.recipient)', confirmed by user.")
                // Sending a message can't be undone.
                SessionActionHistory.shared.record(summary: "Sent iMessage to \(proposal.recipient)", undo: nil)
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: sent the message")
                stage = .actionSucceeded("Sent to \(proposal.recipient).")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmOpenURL(_ proposal: GeminiClient.OpenURLProposal) {
        stage = .openingURL
        task = Task { @MainActor in
            do {
                try OpenURLManager.open(proposal.url)
                ActionLogger.log("Opened URL '\(proposal.url.absoluteString)', confirmed by user.")
                SessionActionHistory.shared.record(summary: "Opened \(proposal.url.absoluteString)", undo: nil)
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: opened the link")
                stage = .actionSucceeded("Opened \(proposal.url.absoluteString).")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmRevealInFinder(_ proposal: GeminiClient.RevealInFinderProposal) {
        stage = .revealingInFinder
        task = Task { @MainActor in
            do {
                try FinderRevealer.reveal(path: proposal.path)
                ActionLogger.log("Revealed '\(proposal.path)' in Finder, confirmed by user.")
                SessionActionHistory.shared.record(summary: "Revealed \(proposal.path) in Finder", undo: nil)
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: revealed it in Finder")
                stage = .actionSucceeded("Revealed in Finder.")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmUpdateEvent(_ proposal: GeminiClient.UpdateEventProposal) {
        stage = .updatingEvent
        task = Task { @MainActor in
            do {
                try CalendarManager.shared.updateEvent(
                    id: proposal.id,
                    title: proposal.newTitle,
                    start: proposal.newStart,
                    end: proposal.newEnd,
                    notes: proposal.newNotes
                )
                // Log both before and after — required for update/delete
                // actions specifically, so the audit trail shows what
                // changed, not just that "something" changed.
                ActionLogger.log(
                    "Updated calendar event id=\(proposal.id): " +
                    "title '\(proposal.oldTitle)' -> '\(proposal.newTitle)', " +
                    "time (\(proposal.oldStart) – \(proposal.oldEnd)) -> (\(proposal.newStart) – \(proposal.newEnd)), " +
                    "confirmed by user."
                )
                SessionActionHistory.shared.record(
                    summary: "Updated \"\(proposal.oldTitle)\" → \"\(proposal.newTitle)\"",
                    undo: .revertEventUpdate(
                        id: proposal.id,
                        oldTitle: proposal.oldTitle, oldStart: proposal.oldStart, oldEnd: proposal.oldEnd, oldNotes: proposal.oldNotes
                    )
                )
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: updated the calendar event")
                stage = .actionSucceeded("Updated \"\(proposal.newTitle)\".")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmDeleteEvent(_ proposal: GeminiClient.DeleteEventProposal) {
        stage = .deletingEvent
        task = Task { @MainActor in
            do {
                try CalendarManager.shared.deleteEvent(id: proposal.id)
                ActionLogger.log(
                    "Deleted calendar event id=\(proposal.id) '\(proposal.title)' " +
                    "(\(proposal.start) – \(proposal.end)), confirmed by user."
                )
                SessionActionHistory.shared.record(
                    summary: "Deleted event \"\(proposal.title)\"",
                    undo: .recreateEvent(title: proposal.title, start: proposal.start, end: proposal.end, notes: proposal.notes)
                )
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: deleted the calendar event")
                stage = .actionSucceeded("Deleted \"\(proposal.title)\".")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmCompleteReminder(_ proposal: GeminiClient.CompleteReminderProposal) {
        stage = .completingReminder
        task = Task { @MainActor in
            do {
                try ReminderManager.shared.completeReminder(id: proposal.id)
                ActionLogger.log("Completed reminder id=\(proposal.id) '\(proposal.title)', confirmed by user.")
                SessionActionHistory.shared.record(
                    summary: "Completed reminder \"\(proposal.title)\"",
                    undo: .uncompleteReminder(id: proposal.id)
                )
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: marked the reminder done")
                stage = .actionSucceeded("Marked \"\(proposal.title)\" as done.")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func confirmDeleteReminder(_ proposal: GeminiClient.DeleteReminderProposal) {
        stage = .deletingReminder
        task = Task { @MainActor in
            do {
                try ReminderManager.shared.deleteReminder(id: proposal.id)
                let dueDescription = proposal.dueDate.map { "due \($0)" } ?? "no due date"
                ActionLogger.log(
                    "Deleted reminder id=\(proposal.id) '\(proposal.title)' (\(dueDescription)), confirmed by user."
                )
                SessionActionHistory.shared.record(
                    summary: "Deleted reminder \"\(proposal.title)\"",
                    undo: .recreateReminder(title: proposal.title, due: proposal.dueDate, notes: proposal.notes)
                )
                conversationHistory = conversationHistory.appendingNote("confirmed and completed: deleted the reminder")
                stage = .actionSucceeded("Deleted \"\(proposal.title)\".")
            } catch {
                stage = .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}

fileprivate extension CommandPaletteView.Stage {
    var isBusy: Bool {
        switch self {
        case .loading, .creatingEvent, .creatingReminder, .creatingNote, .sendingMessage, .openingURL, .revealingInFinder,
             .updatingEvent, .deletingEvent, .completingReminder, .deletingReminder:
            return true
        default:
            return false
        }
    }
}
