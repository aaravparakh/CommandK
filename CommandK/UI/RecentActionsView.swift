import SwiftUI

struct RecentActionsView: View {
    @ObservedObject private var history = SessionActionHistory.shared
    @State private var undoingID: UUID?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent Actions")
                .font(.title2.bold())

            Text("This session only — resets when Command-K quits.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if history.entries.isEmpty {
                Spacer()
                Text("No actions yet this session.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(history.entries) { entry in
                            row(for: entry)
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
    }

    private func row(for entry: SessionActionHistory.Entry) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.summary)
                    .font(.callout)
                Text(entry.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if entry.undo != nil {
                Button(undoingID == entry.id ? "Undoing…" : "Undo") {
                    undo(entry)
                }
                .disabled(undoingID != nil)
            }
        }
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.3))
        }
    }

    private func undo(_ entry: SessionActionHistory.Entry) {
        guard let undo = entry.undo else { return }
        undoingID = entry.id
        errorMessage = nil

        Task { @MainActor in
            do {
                try undo.perform()
                ActionLogger.log("Undid action: \(entry.summary)")
                SessionActionHistory.shared.remove(entry)
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            undoingID = nil
        }
    }
}
