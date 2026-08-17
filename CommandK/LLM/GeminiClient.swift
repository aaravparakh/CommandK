import Foundation

/// Gemini client with six tools:
///   - create_calendar_event, create_reminder, create_note, send_message,
///     open_url — all "action" tools. Never executed here; each returns a
///     proposal the UI must confirm before anything actually happens.
///   - lookup_contact — the one "read-only" tool. Executed automatically,
///     with no confirmation, because it has no side effects; its result is
///     fed back to the model so it can resolve a name into an actual phone
///     number/email before proposing send_message.
///
/// This requires a real multi-turn loop now: user message -> model may
/// call lookup_contact -> we execute it and send a functionResponse back
/// -> model tries again, either asking a clarifying question, answering,
/// or proposing an action.
enum GeminiClient {

    enum GeminiClientError: Error, LocalizedError {
        case missingAPIKey
        case invalidResponse
        case httpError(status: Int, body: String)
        case malformedArguments(String)
        case tooManyToolRoundTrips

        var errorDescription: String? {
            switch self {
            case .missingAPIKey:
                return "No Gemini API key saved. Open Command-K Settings to add one."
            case .invalidResponse:
                return "Gemini returned an unreadable response."
            case .httpError(let status, let body):
                return "Gemini API error (\(status)): \(body)"
            case .malformedArguments(let detail):
                return "Gemini's proposed action couldn't be parsed: \(detail)"
            case .tooManyToolRoundTrips:
                return "Gemini couldn't settle on a response after several tool calls. Try rephrasing your request."
            }
        }
    }

    enum ActionResult {
        case answer(String)
        case proposedEvent(CalendarEventProposal)
        case proposedReminder(ReminderProposal)
        case proposedNote(NoteProposal)
        case proposedMessage(MessageProposal)
        case proposedOpenURL(OpenURLProposal)
        case proposedRevealInFinder(RevealInFinderProposal)
        case proposedUpdateEvent(UpdateEventProposal)
        case proposedDeleteEvent(DeleteEventProposal)
        case proposedCompleteReminder(CompleteReminderProposal)
        case proposedDeleteReminder(DeleteReminderProposal)
    }

    struct CalendarEventProposal {
        let title: String
        let start: Date
        let end: Date
        let notes: String?
    }

    struct ReminderProposal {
        let title: String
        let due: Date?
        let notes: String?
    }

    struct NoteProposal {
        let title: String
        let body: String
    }

    struct MessageProposal {
        let recipient: String
        let message: String
    }

    struct OpenURLProposal {
        let url: URL
    }

    struct RevealInFinderProposal {
        let path: String
    }

    /// Before/after values so the confirm card can show an explicit diff,
    /// not just the new state.
    struct UpdateEventProposal {
        let id: String
        let oldTitle: String
        let oldStart: Date
        let oldEnd: Date
        let oldNotes: String?
        let newTitle: String
        let newStart: Date
        let newEnd: Date
        let newNotes: String?
    }

    struct DeleteEventProposal {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let notes: String?
    }

    struct CompleteReminderProposal {
        let id: String
        let title: String
    }

    struct DeleteReminderProposal {
        let id: String
        let title: String
        let dueDate: Date?
        let notes: String?
    }

    private static let model = "gemini-flash-latest"
    private static let maxToolRoundTrips = 4

    /// Tools with no side effects. Executed automatically inside the
    /// conversation loop, never surfaced as a confirm/cancel proposal.
    private static let readOnlyToolNames: Set<String> = [
        "lookup_contact", "list_calendar_events", "list_reminders"
    ]

    /// Friendly in-flight status text shown while a read-only tool call is
    /// running, instead of a generic "Thinking…" the whole time.
    private static func statusText(forToolName name: String) -> String {
        switch name {
        case "lookup_contact": return "Looking up contact…"
        case "list_calendar_events": return "Checking your calendar…"
        case "list_reminders": return "Checking your reminders…"
        default: return "Working…"
        }
    }

    /// Opaque conversation state threaded between turns within one palette
    /// session, so a follow-up like "actually make it 4pm instead" has the
    /// context of what was just proposed. Callers hold this and pass it
    /// back into the next call — they never need to inspect its contents.
    struct ConversationState {
        fileprivate var contents: [Content]
        static let empty = ConversationState(contents: [])

        /// Appends a plain contextual note — e.g. "the above was confirmed
        /// and completed" or "the user cancelled that" — so the next turn
        /// has that grounding. Not a real user utterance, just context
        /// inserted ahead of whatever the user actually types next.
        func appendingNote(_ note: String) -> ConversationState {
            ConversationState(contents: contents + [Content(role: "user", parts: [Part(text: "[\(note)]")])])
        }
    }

    static func requestAction(
        context: CapturedContext,
        userQuery: String,
        history: ConversationState = .empty,
        onStatus: ((String) -> Void)? = nil
    ) async throws -> (result: ActionResult, history: ConversationState) {
        guard let apiKey = GeminiAPIKeyStore.current, !apiKey.isEmpty else {
            throw GeminiClientError.missingAPIKey
        }

        var contents: [Content] = history.contents + [
            Content(role: "user", parts: [Part(text: userPrompt(context: context, query: userQuery))])
        ]

        for _ in 0..<maxToolRoundTrips {
            try Task.checkCancellation()
            let modelContent = try await callGemini(apiKey: apiKey, contents: contents)
            let parts = modelContent.parts

            if let call = parts.first(where: { $0.functionCall != nil })?.functionCall {
                if readOnlyToolNames.contains(call.name) {
                    onStatus?(statusText(forToolName: call.name))
                    // Read-only — execute automatically, no confirmation,
                    // and continue the conversation with the result.
                    //
                    // Echo back the model's FULL turn exactly as received
                    // (every part, in order) rather than reconstructing just
                    // the functionCall part ourselves — Gemini 3 models can
                    // return additional parts (e.g. a leading "thought" part)
                    // that carry their own signatures, and the API expects
                    // the entire turn preserved verbatim, not a rebuilt one.
                    let responseValue = await executeReadOnlyTool(call)
                    contents.append(Content(role: "model", parts: modelContent.parts))
                    contents.append(Content(
                        role: "user",
                        parts: [Part(functionResponse: FunctionResponse(name: call.name, response: responseValue))]
                    ))
                    continue
                }

                // Action tools stop the loop and surface a proposal — but
                // we still persist this turn (the proposal itself) into the
                // returned history, so if the user follows up with a
                // correction instead of confirming ("actually make it
                // 4pm"), the model sees what it just proposed.
                let updatedHistory = ConversationState(contents: contents + [Content(role: "model", parts: modelContent.parts)])

                switch call.name {
                case "create_calendar_event":
                    return (try .proposedEvent(makeEventProposal(from: call)), updatedHistory)
                case "create_reminder":
                    return (try .proposedReminder(makeReminderProposal(from: call)), updatedHistory)
                case "create_note":
                    return (try .proposedNote(makeNoteProposal(from: call)), updatedHistory)
                case "send_message":
                    return (try .proposedMessage(makeMessageProposal(from: call)), updatedHistory)
                case "open_url":
                    return (try .proposedOpenURL(makeOpenURLProposal(from: call)), updatedHistory)
                case "reveal_in_finder":
                    return (try .proposedRevealInFinder(makeRevealInFinderProposal(from: call)), updatedHistory)
                case "update_calendar_event":
                    return (try await .proposedUpdateEvent(makeUpdateEventProposal(from: call)), updatedHistory)
                case "delete_calendar_event":
                    return (try await .proposedDeleteEvent(makeDeleteEventProposal(from: call)), updatedHistory)
                case "complete_reminder":
                    return (try await .proposedCompleteReminder(makeCompleteReminderProposal(from: call)), updatedHistory)
                case "delete_reminder":
                    return (try await .proposedDeleteReminder(makeDeleteReminderProposal(from: call)), updatedHistory)
                default:
                    break
                }
            }

            let text = parts.compactMap(\.text).joined()
            if !text.isEmpty {
                let updatedHistory = ConversationState(contents: contents + [Content(role: "model", parts: modelContent.parts)])
                return (.answer(text), updatedHistory)
            }
        }

        throw GeminiClientError.tooManyToolRoundTrips
    }

    // MARK: - HTTP

    /// Transient failures worth retrying: rate limiting, server hiccups,
    /// and common transient network errors. Everything else (bad key,
    /// malformed request, etc.) fails immediately — retrying those would
    /// just waste time repeating the same mistake.
    private static let maxNetworkRetries = 2
    private static let requestTimeoutSeconds: TimeInterval = 20

    private static func callGemini(apiKey: String, contents: [Content]) async throws -> Content {
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent"
        guard let url = URL(string: urlString) else {
            throw GeminiClientError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = requestTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        let body = RequestBody(
            systemInstruction: SystemInstruction(parts: [Part(text: systemPrompt)]),
            contents: contents,
            tools: [Tool(functionDeclarations: allFunctionDeclarations)]
        )
        request.httpBody = try JSONEncoder().encode(body)

        var lastError: Error?

        for attempt in 0...maxNetworkRetries {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)

                guard let httpResponse = response as? HTTPURLResponse else {
                    throw GeminiClientError.invalidResponse
                }

                if (200..<300).contains(httpResponse.statusCode) {
                    let decoded = try JSONDecoder().decode(GenerateContentResponse.self, from: data)
                    guard let content = decoded.candidates?.first?.content else {
                        throw GeminiClientError.invalidResponse
                    }
                    return content
                }

                let bodyString = String(data: data, encoding: .utf8) ?? "(unreadable body)"
                let httpError = GeminiClientError.httpError(status: httpResponse.statusCode, body: bodyString)

                // 429 (rate limited) and 5xx (server-side) are worth
                // retrying with backoff; anything else (400, 401, 403...)
                // is a request problem that retrying won't fix.
                let isRetryableStatus = httpResponse.statusCode == 429 || (500..<600).contains(httpResponse.statusCode)
                guard isRetryableStatus, attempt < maxNetworkRetries else {
                    throw httpError
                }
                lastError = httpError

            } catch let urlError as URLError where isRetryableURLError(urlError) {
                guard attempt < maxNetworkRetries else { throw urlError }
                lastError = urlError
            }

            // Exponential backoff: ~0.5s, then ~1.5s before the final attempt.
            let delaySeconds = 0.5 * pow(3.0, Double(attempt))
            try await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
        }

        // Unreachable in practice (the loop always returns or throws), but
        // keeps the compiler happy and gives a sane fallback just in case.
        throw lastError ?? GeminiClientError.invalidResponse
    }

    /// Network-level errors worth a quiet retry — transient connectivity
    /// blips, not a fundamentally broken request.
    private static func isRetryableURLError(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .notConnectedToInternet,
             .cannotConnectToHost, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    // MARK: - Read-only tool execution

    private static func executeReadOnlyTool(_ call: FunctionCall) async -> [String: JSONValue] {
        switch call.name {
        case "lookup_contact":
            return await executeLookupContact(call)
        case "list_calendar_events":
            return await executeListCalendarEvents(call)
        case "list_reminders":
            return await executeListReminders(call)
        default:
            return ["error": .string("Unknown read-only tool '\(call.name)'.")]
        }
    }

    private static func executeLookupContact(_ call: FunctionCall) async -> [String: JSONValue] {
        guard let name = call.string("name"), !name.isEmpty else {
            return ["error": .string("No name was provided to look up.")]
        }

        let authorized = await ContactsManager.shared.requestAccessIfNeeded()
        guard authorized else {
            return ["error": .string("Contacts access isn't available. Ask the user directly for a phone number or email instead.")]
        }

        do {
            let matches = try ContactsManager.shared.lookup(name: name)
            guard !matches.isEmpty else {
                return ["matchCount": .number(0), "note": .string("No contacts found matching '\(name)'.")]
            }
            let matchValues: [JSONValue] = matches.map { match in
                .object([
                    "name": .string(match.name),
                    "phoneNumbers": .array(match.phoneNumbers.map(JSONValue.string)),
                    "emails": .array(match.emails.map(JSONValue.string))
                ])
            }
            return ["matchCount": .number(Double(matches.count)), "matches": .array(matchValues)]
        } catch {
            return ["error": .string(error.localizedDescription)]
        }
    }

    private static func executeListCalendarEvents(_ call: FunctionCall) async -> [String: JSONValue] {
        guard let startString = call.string("start_date"), let start = parseLocalDateTime(startString) else {
            return ["error": .string("Missing or unparseable start_date.")]
        }
        guard let endString = call.string("end_date"), let end = parseLocalDateTime(endString) else {
            return ["error": .string("Missing or unparseable end_date.")]
        }

        let authorized = await CalendarManager.shared.requestAccessIfNeeded()
        guard authorized else {
            return ["error": .string("Calendar access isn't available. Tell the user to grant it in System Settings > Privacy & Security > Calendars.")]
        }

        do {
            let events = try CalendarManager.shared.listEvents(from: start, to: end)
            guard !events.isEmpty else {
                return ["count": .number(0), "note": .string("No events found in that range.")]
            }
            let eventValues: [JSONValue] = events.map { event in
                .object([
                    "id": .string(event.id),
                    "title": .string(event.title),
                    "start": .string(isoString(event.start)),
                    "end": .string(isoString(event.end)),
                    "calendar": .string(event.calendarName),
                    "notes": event.notes.map(JSONValue.string) ?? .null
                ])
            }
            return ["count": .number(Double(events.count)), "events": .array(eventValues)]
        } catch {
            return ["error": .string(error.localizedDescription)]
        }
    }

    private static func executeListReminders(_ call: FunctionCall) async -> [String: JSONValue] {
        let includeCompleted = call.bool("include_completed") ?? false

        let authorized = await ReminderManager.shared.requestAccessIfNeeded()
        guard authorized else {
            return ["error": .string("Reminders access isn't available. Tell the user to grant it in System Settings > Privacy & Security > Reminders.")]
        }

        do {
            let reminders = try await ReminderManager.shared.listReminders(includeCompleted: includeCompleted)
            guard !reminders.isEmpty else {
                return ["count": .number(0), "note": .string("No reminders found.")]
            }
            let reminderValues: [JSONValue] = reminders.map { reminder in
                .object([
                    "id": .string(reminder.id),
                    "title": .string(reminder.title),
                    "dueDate": reminder.dueDate.map { .string(isoString($0)) } ?? .null,
                    "isCompleted": .bool(reminder.isCompleted),
                    "notes": reminder.notes.map(JSONValue.string) ?? .null
                ])
            }
            return ["count": .number(Double(reminders.count)), "reminders": .array(reminderValues)]
        } catch {
            return ["error": .string(error.localizedDescription)]
        }
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    // MARK: - Function declarations

    private static let allFunctionDeclarations: [FunctionDeclaration] = [
        createEventFunctionDeclaration,
        createReminderFunctionDeclaration,
        createNoteFunctionDeclaration,
        sendMessageFunctionDeclaration,
        openURLFunctionDeclaration,
        revealInFinderFunctionDeclaration,
        lookupContactFunctionDeclaration,
        listCalendarEventsFunctionDeclaration,
        listRemindersFunctionDeclaration,
        updateCalendarEventFunctionDeclaration,
        deleteCalendarEventFunctionDeclaration,
        completeReminderFunctionDeclaration,
        deleteReminderFunctionDeclaration
    ]

    private static let createEventFunctionDeclaration = FunctionDeclaration(
        name: "create_calendar_event",
        description: """
        Create a new event on the user's calendar. Only call this when the \
        user clearly wants to schedule something at a specific time AND you \
        can confidently determine at least a title and a start date/time. \
        If anything required is missing or ambiguous, ask a clarifying \
        question in plain text instead. Use create_reminder instead for a \
        plain to-do with no scheduled time block.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "title": PropertySchema(type: "STRING", description: "Short event title."),
                "start": PropertySchema(type: "STRING", description: "Start date-time as YYYY-MM-DDTHH:MM:SS, local time, no timezone suffix."),
                "end": PropertySchema(type: "STRING", description: "End date-time, same format. Default to 30 minutes after start if no duration given."),
                "notes": PropertySchema(type: "STRING", description: "Optional notes/description for the event.")
            ],
            required: ["title", "start", "end"]
        )
    )

    private static let createReminderFunctionDeclaration = FunctionDeclaration(
        name: "create_reminder",
        description: """
        Create a to-do/reminder item. Use instead of create_calendar_event \
        when there's no specific scheduled time block. A title is always \
        required; ask a clarifying question in plain text if the request is \
        too vague to produce a clear title.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "title": PropertySchema(type: "STRING", description: "Short reminder title, e.g. 'Buy milk'."),
                "due": PropertySchema(type: "STRING", description: "Optional due date-time, YYYY-MM-DDTHH:MM:SS local time. Omit if no timing given."),
                "notes": PropertySchema(type: "STRING", description: "Optional extra detail.")
            ],
            required: ["title"]
        )
    )

    private static let createNoteFunctionDeclaration = FunctionDeclaration(
        name: "create_note",
        description: """
        Create a new note in Notes.app. Only call this when the user clearly \
        wants to save/write down information as a note. Ask a clarifying \
        question in plain text if the content to save is unclear.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "title": PropertySchema(type: "STRING", description: "Short note title."),
                "body": PropertySchema(type: "STRING", description: "The note's full body text.")
            ],
            required: ["title", "body"]
        )
    )

    private static let sendMessageFunctionDeclaration = FunctionDeclaration(
        name: "send_message",
        description: """
        Send an iMessage via Messages.app. Requires a concrete recipient — a \
        phone number or email address, never just a name. If the user only \
        gives a name, call lookup_contact first to resolve it. If \
        lookup_contact returns exactly one match with a phone number or \
        email, use that. If it returns multiple matches, ask the user which \
        one they mean (plain text) rather than guessing. If it returns no \
        matches or an error, ask the user directly for the phone number or \
        email. Never call send_message with a bare name as the recipient.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "recipient": PropertySchema(type: "STRING", description: "Recipient's phone number or email/Apple ID handle."),
                "message": PropertySchema(type: "STRING", description: "The message text to send.")
            ],
            required: ["recipient", "message"]
        )
    )

    private static let openURLFunctionDeclaration = FunctionDeclaration(
        name: "open_url",
        description: """
        Open a URL in the user's default browser. Only call this when the \
        user clearly names a specific website or link to open. The url must \
        be a complete, well-formed address; add https:// if no scheme is \
        given. Ask a clarifying question in plain text if it's unclear \
        which site they mean.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "url": PropertySchema(type: "STRING", description: "The URL to open, e.g. 'https://example.com'.")
            ],
            required: ["url"]
        )
    )

    private static let revealInFinderFunctionDeclaration = FunctionDeclaration(
        name: "reveal_in_finder",
        description: """
        Reveal and select a file or folder in a Finder window. Only call \
        this when you have (or can confidently infer from context, e.g. a \
        copied/selected file path) an absolute path to a real file or \
        folder. If you only have a vague description ("that PDF from \
        earlier") with no actual path available, ask a clarifying question \
        in plain text instead of guessing a path.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "path": PropertySchema(type: "STRING", description: "Absolute path, e.g. /Users/yourname/Documents/report.pdf")
            ],
            required: ["path"]
        )
    )

    private static let lookupContactFunctionDeclaration = FunctionDeclaration(
        name: "lookup_contact",
        description: """
        Search the user's Contacts by name and return any matching phone \
        numbers/emails. This is read-only and has no side effects — call it \
        freely whenever you need to resolve a name into a real handle \
        (e.g. before send_message). Do not ask the user's permission before \
        calling this.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "name": PropertySchema(type: "STRING", description: "The contact name to search for.")
            ],
            required: ["name"]
        )
    )

    private static let listCalendarEventsFunctionDeclaration = FunctionDeclaration(
        name: "list_calendar_events",
        description: """
        Look up the user's existing calendar events in a date/time range. \
        Read-only, no side effects — call it freely whenever the user asks \
        what's on their calendar, whether they're free/busy at a time, or \
        before proposing a new event to check for conflicts. Both bounds \
        are required; if the user gave a vague range ("this week"), resolve \
        it to concrete start/end date-times yourself using the current \
        date/time given below rather than asking the user to be precise.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "start_date": PropertySchema(type: "STRING", description: "Range start, YYYY-MM-DDTHH:MM:SS local time."),
                "end_date": PropertySchema(type: "STRING", description: "Range end, YYYY-MM-DDTHH:MM:SS local time.")
            ],
            required: ["start_date", "end_date"]
        )
    )

    private static let listRemindersFunctionDeclaration = FunctionDeclaration(
        name: "list_reminders",
        description: """
        Look up the user's existing reminders/to-dos. Read-only, no side \
        effects — call it freely whenever the user asks what's on their \
        to-do list or whether something specific is already on it. Defaults \
        to outstanding (incomplete) reminders only, which is what "what's \
        still on my list" almost always means; only set include_completed \
        to true if the user explicitly asks about finished/completed items.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "include_completed": PropertySchema(type: "BOOLEAN", description: "Include already-completed reminders. Defaults to false.")
            ],
            required: []
        )
    )

    private static let updateCalendarEventFunctionDeclaration = FunctionDeclaration(
        name: "update_calendar_event",
        description: """
        Change an existing calendar event's title, time, or notes. You MUST \
        first call list_calendar_events to find the exact id of the event \
        — never guess or fabricate an id. Only call this once you have an \
        exact, unambiguous match; if more than one event could be what the \
        user means, ask which one instead of guessing. Only include the \
        fields that should actually change — omit any field that should \
        stay the same.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "id": PropertySchema(type: "STRING", description: "Exact event id from a prior list_calendar_events call."),
                "title": PropertySchema(type: "STRING", description: "New title, only if it should change."),
                "start": PropertySchema(type: "STRING", description: "New start, YYYY-MM-DDTHH:MM:SS local time, only if it should change."),
                "end": PropertySchema(type: "STRING", description: "New end, same format, only if it should change."),
                "notes": PropertySchema(type: "STRING", description: "New notes, only if they should change.")
            ],
            required: ["id"]
        )
    )

    private static let deleteCalendarEventFunctionDeclaration = FunctionDeclaration(
        name: "delete_calendar_event",
        description: """
        Delete an existing calendar event. You MUST first call \
        list_calendar_events to find the exact id — never guess or \
        fabricate one. Only call this with an exact, unambiguous match; ask \
        the user to clarify if more than one event could match what they mean.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "id": PropertySchema(type: "STRING", description: "Exact event id from a prior list_calendar_events call.")
            ],
            required: ["id"]
        )
    )

    private static let completeReminderFunctionDeclaration = FunctionDeclaration(
        name: "complete_reminder",
        description: """
        Mark an existing reminder as completed/done. You MUST first call \
        list_reminders to find the exact id — never guess or fabricate one. \
        Only call this with an exact, unambiguous match; ask the user to \
        clarify if more than one reminder could match what they mean.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "id": PropertySchema(type: "STRING", description: "Exact reminder id from a prior list_reminders call.")
            ],
            required: ["id"]
        )
    )

    private static let deleteReminderFunctionDeclaration = FunctionDeclaration(
        name: "delete_reminder",
        description: """
        Permanently delete an existing reminder. You MUST first call \
        list_reminders to find the exact id — never guess or fabricate one. \
        Only call this with an exact, unambiguous match; ask the user to \
        clarify if more than one reminder could match what they mean. If \
        the user just wants to mark something done rather than remove it \
        entirely, use complete_reminder instead.
        """,
        parameters: JSONSchema(
            type: "OBJECT",
            properties: [
                "id": PropertySchema(type: "STRING", description: "Exact reminder id from a prior list_reminders call.")
            ],
            required: ["id"]
        )
    )

    private static let systemPrompt = """
    You are Command-K, a macOS assistant. Available tools:
    - create_calendar_event: scheduled events with a start/end time.
    - create_reminder: to-dos, which may or may not have a due time.
    - create_note: saving free-form text to Notes.app.
    - send_message: sending an iMessage. Requires a real phone number or \
    email as the recipient — if the user names a person, call \
    lookup_contact first to resolve it.
    - open_url: opening a specific website/link in the browser.
    - reveal_in_finder: revealing/selecting a file or folder in Finder \
    (only with a real, absolute path).
    - update_calendar_event / delete_calendar_event: change or remove an \
    EXISTING event. Both require an exact id from a prior \
    list_calendar_events call — you can never call these from a title or \
    description alone.
    - complete_reminder / delete_reminder: mark done, or permanently \
    remove, an EXISTING reminder. Both require an exact id from a prior \
    list_reminders call — same rule, never guess an id.
    - lookup_contact: read-only Contacts search — use freely, no need to \
    ask permission, since it doesn't change anything.
    - list_calendar_events: read-only lookup of existing calendar events in \
    a date range — use freely, e.g. to answer "what's on my calendar", to \
    check for conflicts before proposing a new event, or to find the id of \
    an event the user wants to change/delete.
    - list_reminders: read-only lookup of existing reminders/to-dos — use \
    freely, e.g. to answer "what's still on my list", or to find the id of \
    a reminder the user wants to complete/delete.

    CRITICAL RULE for update_calendar_event, delete_calendar_event, \
    complete_reminder, and delete_reminder: you must ALWAYS call the \
    matching list tool first to find the real id. If the list results show \
    exactly one item clearly matching what the user described, use its id. \
    If zero items match, or two or more items could plausibly match (e.g. \
    two events with similar titles), do NOT call the mutation tool — ask \
    the user a short clarifying question naming the ambiguous options \
    instead of picking one yourself. Getting this wrong deletes or changes \
    the wrong thing, so err on the side of asking.

    Only call an action tool (create_calendar_event, create_reminder, \
    create_note, send_message, open_url, reveal_in_finder, \
    update_calendar_event, delete_calendar_event, complete_reminder, \
    delete_reminder) when the request clearly matches it AND you have \
    enough information to fill its required fields confidently. The \
    read-only tools (lookup_contact, list_calendar_events, list_reminders) \
    have no side effects, so call them freely whenever they'd help answer \
    the request or fill in details for another tool — never ask permission \
    before using them. If a request is ambiguous or missing details for an \
    ACTION tool, do NOT call it — ask a short, specific clarifying question \
    in plain text instead. If the request doesn't match any tool, just \
    answer or summarize as helpfully and concisely as you can; you cannot \
    take any other action right now.

    This conversation may include earlier turns from the same session. If \
    your most recent turn proposed an action tool call and the user's new \
    message is a correction or refinement of it (e.g. "actually make it \
    4pm", "no, for tomorrow instead") rather than a new request, call the \
    SAME tool again with adjusted arguments — do not call an update_* tool \
    for something that was only proposed and not yet confirmed as done. \
    Any message wrapped in square brackets, like "[confirmed and \
    completed: ...]" or "[the user cancelled that]", is a system-inserted \
    note about what happened to your last proposal, not something the user \
    typed — use it as ground truth context, never respond to it directly.
    """

    private static func userPrompt(context: CapturedContext, query: String) -> String {
        let now = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE, yyyy-MM-dd HH:mm"
        formatter.timeZone = .current

        return """
        Current date/time: \(formatter.string(from: now)) (\(TimeZone.current.identifier))

        Context:
        - Frontmost app: \(context.appName ?? "unknown") (\(context.bundleIdentifier ?? "unknown bundle id"))
        - Focused element role: \(context.focusedRole ?? "unknown")
        - Selected/copied text (source: \(context.source.rawValue)):
        \"\"\"
        \(context.selectedText ?? "(none)")
        \"\"\"

        User's request: \(query)
        """
    }

    // MARK: - Parsing proposals

    private static func makeEventProposal(from call: FunctionCall) throws -> CalendarEventProposal {
        guard let title = call.string("title"), let startString = call.string("start") else {
            throw GeminiClientError.malformedArguments("event missing title or start")
        }
        guard let start = parseLocalDateTime(startString) else {
            throw GeminiClientError.malformedArguments("unparseable start date '\(startString)'")
        }
        let end: Date
        if let endString = call.string("end"), let parsedEnd = parseLocalDateTime(endString) {
            end = parsedEnd
        } else {
            end = start.addingTimeInterval(30 * 60)
        }
        return CalendarEventProposal(title: title, start: start, end: end, notes: call.string("notes"))
    }

    private static func makeReminderProposal(from call: FunctionCall) throws -> ReminderProposal {
        guard let title = call.string("title") else {
            throw GeminiClientError.malformedArguments("reminder missing title")
        }
        var due: Date?
        if let dueString = call.string("due"), !dueString.isEmpty {
            guard let parsedDue = parseLocalDateTime(dueString) else {
                throw GeminiClientError.malformedArguments("unparseable due date '\(dueString)'")
            }
            due = parsedDue
        }
        return ReminderProposal(title: title, due: due, notes: call.string("notes"))
    }

    private static func makeNoteProposal(from call: FunctionCall) throws -> NoteProposal {
        guard let title = call.string("title"), let noteBody = call.string("body") else {
            throw GeminiClientError.malformedArguments("note missing title or body")
        }
        return NoteProposal(title: title, body: noteBody)
    }

    private static func makeMessageProposal(from call: FunctionCall) throws -> MessageProposal {
        guard let recipient = call.string("recipient"), let message = call.string("message") else {
            throw GeminiClientError.malformedArguments("message missing recipient or message text")
        }
        return MessageProposal(recipient: recipient, message: message)
    }

    private static func makeOpenURLProposal(from call: FunctionCall) throws -> OpenURLProposal {
        guard let urlString = call.string("url") else {
            throw GeminiClientError.malformedArguments("open_url missing url")
        }
        var candidate = urlString
        if !candidate.lowercased().hasPrefix("http://") && !candidate.lowercased().hasPrefix("https://") {
            candidate = "https://" + candidate
        }
        guard let url = URL(string: candidate) else {
            throw GeminiClientError.malformedArguments("unparseable url '\(urlString)'")
        }
        return OpenURLProposal(url: url)
    }

    private static func makeRevealInFinderProposal(from call: FunctionCall) throws -> RevealInFinderProposal {
        guard let path = call.string("path"), !path.isEmpty else {
            throw GeminiClientError.malformedArguments("reveal_in_finder missing path")
        }
        return RevealInFinderProposal(path: path)
    }

    private static func makeUpdateEventProposal(from call: FunctionCall) async throws -> UpdateEventProposal {
        guard let id = call.string("id"), !id.isEmpty else {
            throw GeminiClientError.malformedArguments("update_calendar_event missing id")
        }

        let authorized = await CalendarManager.shared.requestAccessIfNeeded()
        guard authorized else {
            throw GeminiClientError.malformedArguments("Calendar access isn't available.")
        }
        guard let existing = try CalendarManager.shared.eventSummary(id: id) else {
            throw GeminiClientError.malformedArguments("No calendar event found with id '\(id)'.")
        }

        // Only fields the model actually provided change; everything else
        // keeps its current value — this is what lets the confirm card
        // show a real "only the time changed" style diff.
        let newTitle = call.string("title") ?? existing.title
        let newStart = call.string("start").flatMap(parseLocalDateTime) ?? existing.start
        let newEnd = call.string("end").flatMap(parseLocalDateTime) ?? existing.end
        let newNotes = call.string("notes") ?? existing.notes

        return UpdateEventProposal(
            id: id,
            oldTitle: existing.title, oldStart: existing.start, oldEnd: existing.end, oldNotes: existing.notes,
            newTitle: newTitle, newStart: newStart, newEnd: newEnd, newNotes: newNotes
        )
    }

    private static func makeDeleteEventProposal(from call: FunctionCall) async throws -> DeleteEventProposal {
        guard let id = call.string("id"), !id.isEmpty else {
            throw GeminiClientError.malformedArguments("delete_calendar_event missing id")
        }

        let authorized = await CalendarManager.shared.requestAccessIfNeeded()
        guard authorized else {
            throw GeminiClientError.malformedArguments("Calendar access isn't available.")
        }
        guard let existing = try CalendarManager.shared.eventSummary(id: id) else {
            throw GeminiClientError.malformedArguments("No calendar event found with id '\(id)'.")
        }

        return DeleteEventProposal(id: id, title: existing.title, start: existing.start, end: existing.end, notes: existing.notes)
    }

    private static func makeCompleteReminderProposal(from call: FunctionCall) async throws -> CompleteReminderProposal {
        guard let id = call.string("id"), !id.isEmpty else {
            throw GeminiClientError.malformedArguments("complete_reminder missing id")
        }

        let authorized = await ReminderManager.shared.requestAccessIfNeeded()
        guard authorized else {
            throw GeminiClientError.malformedArguments("Reminders access isn't available.")
        }
        guard let existing = try ReminderManager.shared.reminderSummary(id: id) else {
            throw GeminiClientError.malformedArguments("No reminder found with id '\(id)'.")
        }

        return CompleteReminderProposal(id: id, title: existing.title)
    }

    private static func makeDeleteReminderProposal(from call: FunctionCall) async throws -> DeleteReminderProposal {
        guard let id = call.string("id"), !id.isEmpty else {
            throw GeminiClientError.malformedArguments("delete_reminder missing id")
        }

        let authorized = await ReminderManager.shared.requestAccessIfNeeded()
        guard authorized else {
            throw GeminiClientError.malformedArguments("Reminders access isn't available.")
        }
        guard let existing = try ReminderManager.shared.reminderSummary(id: id) else {
            throw GeminiClientError.malformedArguments("No reminder found with id '\(id)'.")
        }

        return DeleteReminderProposal(id: id, title: existing.title, dueDate: existing.dueDate, notes: existing.notes)
    }

    /// Parses "YYYY-MM-DDTHH:MM:SS" (no timezone) as a local wall-clock time.
    /// Falls back to strict ISO8601 (with timezone) in case the model
    /// includes one anyway.
    private static func parseLocalDateTime(_ string: String) -> Date? {
        let localFormatter = DateFormatter()
        localFormatter.locale = Locale(identifier: "en_US_POSIX")
        localFormatter.timeZone = .current
        localFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        if let date = localFormatter.date(from: string) {
            return date
        }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFormatter.date(from: string) {
            return date
        }
        isoFormatter.formatOptions = [.withInternetDateTime]
        return isoFormatter.date(from: string)
    }
}

// MARK: - Generic JSON value (for function call args / responses)

/// A minimal JSON value type so function-call arguments (decoded from
/// Gemini) and function responses (encoded back to Gemini) can both be
/// arbitrary JSON without hand-writing a struct per tool.
enum JSONValue: Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - Wire types (shared between request and response)

private struct RequestBody: Encodable {
    let systemInstruction: SystemInstruction
    let contents: [Content]
    let tools: [Tool]?
}

private struct SystemInstruction: Encodable {
    let parts: [Part]
}

private struct Content: Codable {
    var role: String? = nil
    let parts: [Part]
}

private struct Part: Codable {
    var text: String? = nil
    var functionCall: FunctionCall? = nil
    var functionResponse: FunctionResponse? = nil
    // Gemini 3-era requirements: parts can carry a "thought" flag and/or a
    // thoughtSignature, both of which must be preserved verbatim if this
    // part is echoed back in a later turn, or the API rejects the request.
    // We never inspect either value — pure pass-through plumbing.
    var thought: Bool? = nil
    var thoughtSignature: String? = nil
}

private struct FunctionCall: Codable {
    let name: String
    let args: [String: JSONValue]?

    func string(_ key: String) -> String? {
        if case .string(let value)? = args?[key] { return value }
        return nil
    }

    func bool(_ key: String) -> Bool? {
        if case .bool(let value)? = args?[key] { return value }
        return nil
    }
}

private struct FunctionResponse: Codable {
    let name: String
    let response: [String: JSONValue]
}

private struct Tool: Encodable {
    let functionDeclarations: [FunctionDeclaration]
}

private struct FunctionDeclaration: Encodable {
    let name: String
    let description: String
    let parameters: JSONSchema
}

private struct JSONSchema: Encodable {
    let type: String
    let properties: [String: PropertySchema]
    let required: [String]
}

private struct PropertySchema: Encodable {
    let type: String
    let description: String
}

private struct GenerateContentResponse: Decodable {
    let candidates: [ResponseCandidate]?
}

private struct ResponseCandidate: Decodable {
    let content: Content?
}
