//
//  ListPickerSheet.swift
//  Pageless
//

import SwiftData
import SwiftUI

extension Notification.Name {
    /// Posted after a list rename saved. `userInfo`: `"old"` and `"new"` list names. The Library
    /// tab moves its List filter to the new name; the picker opens from several screens, so a
    /// notification reaches the tab without threading a callback through each of them.
    static let libraryListRenamed = Notification.Name("libraryListRenamed")
}

/// Puts one book on and off the user's lists. Up Next comes first, then the lists that exist (a
/// list exists while a book the Library tab shows carries it) A to Z. Each row toggles the book;
/// its menu renames or deletes the list across every book. Up Next can't be renamed or deleted.
struct ListPickerSheet: View {
    let audiobook: Audiobook

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(LibriVoxDownloadManager.self) private var downloadManager
    @Query private var audiobooks: [Audiobook]

    @State private var newListName = ""
    @State private var renameTarget: String?
    @State private var renameInput = ""
    @State private var deleteTarget: String?
    @State private var errorMessage: String?

    private var visibleBooks: [Audiobook] {
        LibraryBookVisibility.visibleBooks(in: audiobooks) { book in
            book.catalogId.flatMap(downloadManager.entry(for:))
        }
    }

    /// Up Next, then the other lists A to Z, plus any this book carries that no visible book does.
    private var listNames: [String] {
        let existing = LibraryLists.existingNames(in: visibleBooks)
        let keys = Set(existing.map(MomentSearch.fold))
        let extra = audiobook.listNames.filter { !keys.contains(MomentSearch.fold($0)) }
        return existing + extra
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(listNames, id: \.self) { name in
                        row(name)
                    }
                }
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Color.amber)
                            .accessibilityHidden(true)
                        TextField("New List", text: $newListName)
                            .submitLabel(.done)
                            .onSubmit(addNewList)
                            .accessibilityIdentifier("listPicker.newField")
                        if !trimmedNewName.isEmpty {
                            Button("Add", action: addNewList)
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("listPicker.add")
                        }
                    }
                } footer: {
                    Text("A new list holds this book. Lists sync with iCloud like the rest of your library.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle("Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("listPicker.done")
                }
            }
            .alert("Rename List", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
                TextField("List name", text: $renameInput)
                    .accessibilityIdentifier("listPicker.renameField")
                Button("Rename") { commitRename() }
                    .disabled(renameInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("listPicker.renameSave")
                Button("Cancel", role: .cancel) { renameTarget = nil }
            }
            .confirmationDialog(
                "Delete “\(deleteTarget ?? "")”?",
                isPresented: Binding(
                    get: { deleteTarget != nil },
                    set: { if !$0 { deleteTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete List", role: .destructive) { commitDelete() }
                    .accessibilityIdentifier("listPicker.deleteConfirm")
                Button("Cancel", role: .cancel) { deleteTarget = nil }
            } message: {
                Text(deleteMessage)
            }
            .alert("Could Not Update Lists", isPresented: Binding(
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

    @ViewBuilder
    private func row(_ name: String) -> some View {
        let isOn = LibraryLists.contains(name, in: audiobook)
        let isUpNext = LibraryLists.isUpNext(name)
        HStack(spacing: 10) {
            Button {
                toggle(name)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isUpNext ? "text.line.first.and.arrowtriangle.forward" : "list.bullet")
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    Text(name)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    if isOn {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color.amber)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("listPicker.row.\(name)")

            if !isUpNext {
                Menu {
                    Button("Rename…", systemImage: "pencil") {
                        renameInput = name
                        renameTarget = name
                    }
                    .accessibilityIdentifier("listPicker.rename")
                    Button("Delete List…", systemImage: "trash", role: .destructive) {
                        deleteTarget = name
                    }
                    .accessibilityIdentifier("listPicker.delete")
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(name) options")
                .accessibilityIdentifier("listPicker.menu.\(name)")
            }
        }
    }

    private var trimmedNewName: String {
        newListName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var deleteMessage: String {
        guard let deleteTarget else { return "" }
        let count = LibraryLists.count(of: deleteTarget, in: visibleBooks)
        let books = count == 1 ? "1 book" : "\(count) books"
        return "Removes the list from \(books). The books stay in your library."
    }

    private func toggle(_ name: String) {
        let previous = audiobook.listNames
        LibraryLists.toggle(name, in: audiobook)
        saveOrRevert { audiobook.listNames = previous }
    }

    private func addNewList() {
        let name = trimmedNewName
        guard !name.isEmpty else { return }
        let previous = audiobook.listNames
        LibraryLists.add(name, to: audiobook)
        newListName = ""
        saveOrRevert { audiobook.listNames = previous }
    }

    private func commitRename() {
        guard let target = renameTarget else { return }
        renameTarget = nil
        do {
            try LibraryLists.rename(target, to: renameInput, context: modelContext)
            if let renamed = LibraryLists.normalized([renameInput]).first {
                NotificationCenter.default.post(
                    name: .libraryListRenamed, object: nil, userInfo: ["old": target, "new": renamed]
                )
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func commitDelete() {
        guard let target = deleteTarget else { return }
        deleteTarget = nil
        do {
            try LibraryLists.delete(target, context: modelContext)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveOrRevert(_ revert: () -> Void) {
        do {
            try modelContext.save()
        } catch {
            revert()
            errorMessage = error.localizedDescription
        }
    }
}
