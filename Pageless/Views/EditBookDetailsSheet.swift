//
//  EditBookDetailsSheet.swift
//  Pageless
//

import SwiftData
import SwiftUI

/// Title, author, series and book number for one book. The library's context menu and the detail
/// screen both open it. A failed save puts all four fields back.
struct EditBookDetailsSheet: View {
    let audiobook: Audiobook

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var title: String
    @State private var author: String
    @State private var series: String
    @State private var number: String
    @State private var errorMessage: String?

    init(audiobook: Audiobook) {
        self.audiobook = audiobook
        _title = State(initialValue: audiobook.title)
        _author = State(initialValue: audiobook.author)
        _series = State(initialValue: audiobook.seriesName ?? "")
        _number = State(initialValue: audiobook.seriesSequence ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Title and Author") {
                    TextField("Book title", text: $title)
                        .accessibilityIdentifier("editDetails.title")
                    TextField("Author", text: $author)
                        .accessibilityIdentifier("editDetails.author")
                }
                Section {
                    TextField("Series", text: $series)
                        .accessibilityIdentifier("editDetails.series")
                    TextField("Book #", text: $number)
                        .accessibilityIdentifier("editDetails.number")
                } header: {
                    Text("Series and Book Number")
                } footer: {
                    Text("Books in a series sort by number under their author, like 1, 2, 2.5.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle("Edit Book Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("editDetails.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("editDetails.save")
                }
            }
            .alert("Could Not Save Details", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let edit = BookDetailsEdit(title: title, author: author, seriesName: series, seriesSequence: number)
        let snapshot = edit.apply(to: audiobook)
        do {
            try modelContext.save()
            player.refreshMetadataIfCurrent(audiobook)
            ContinueListeningSnapshotWriter.shared.refresh(context: modelContext)
            dismiss()
        } catch {
            snapshot.restore(to: audiobook)
            errorMessage = error.localizedDescription
        }
    }
}
