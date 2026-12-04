//
//  SettingsOtherFilesView.swift
//  Pageless
//
//  Settings → Downloaded audio → Other files: one row per entry no book claims, with what it is,
//  why it can't go yet, and a way to delete it or put it back (docs/ios/system-surfaces.md).
//

import SwiftData
import SwiftUI

struct SettingsOtherFilesView: View {
    var onDismissSheet: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var items: [OtherFileItem]?
    /// The records or job manifests couldn't be read: no rows are shown and nothing can be deleted.
    @State private var loadFailed = false
    /// Bumped to rescan; `.task(id:)` cancels a scan still running.
    @State private var reloadToken = 0
    @State private var openRowID: String?
    @State private var pendingDelete: PendingDelete?
    @State private var pendingRestore: OtherFileItem?
    @State private var isWorking = false
    @State private var failure: String?
    /// Read so the page rescans when the gate opens.
    private var importStatus: CloudKitImportStatus { .shared }

    @ScaledMetric(relativeTo: .subheadline) private var scaledIconSide: CGFloat = 42

    private struct PendingDelete: Identifiable {
        let items: [OtherFileItem]
        let isAll: Bool
        var id: [String] { items.map(\.id) }
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsSheetHeader(
                title: "Other files",
                titleStyle: .subview,
                backLabel: "Downloaded audio",
                onBack: { dismiss() },
                onDone: onDismissSheet
            )
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if loadFailed {
                        loadFailure
                            .transition(.opacity)
                    } else if let items {
                        content(items)
                            .transition(.opacity)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 48)
                            .accessibilityLabel("Counting")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .background(Color.cream.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .settingsInteractiveBackGesture()
        .task(id: reloadToken) { await load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadToken += 1 }
        }
        .onChange(of: importStatus.importSucceededThisLaunch) { _, _ in reloadToken += 1 }
        .onChange(of: importStatus.isAccountAvailable) { _, _ in reloadToken += 1 }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { pending in
            Button(pending.isAll ? "Delete All (\(size(pending.bytes)))" : "Delete (\(size(pending.bytes)))", role: .destructive) {
                delete(pending.items)
            }
            .accessibilityIdentifier("otherFiles.confirmDelete")
            Button("Cancel", role: .cancel) { openRowID = nil }
        } message: { _ in
            Text("This frees space on this iPhone and can't be undone. Books in your library aren't affected.")
        }
        .confirmationDialog(
            restoreTitle,
            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
            titleVisibility: .visible,
            presenting: pendingRestore
        ) { item in
            Button("Restore") { restore(item) }
                .accessibilityIdentifier("otherFiles.confirmRestore")
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Moves \(size(item.bytes)) of audio back into the book, so it plays from this iPhone again.")
        }
        .alert(
            "Couldn't Finish",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var deleteTitle: String {
        guard let pendingDelete else { return "" }
        if pendingDelete.isAll {
            return pendingDelete.items.count == 1 ? "Delete 1 Item?" : "Delete \(pendingDelete.items.count) Items?"
        }
        return "Delete “\(pendingDelete.items.first?.displayName ?? "")”?"
    }

    private var restoreTitle: String {
        guard case .belongsTo(let restore)? = pendingRestore?.status else { return "" }
        return "Restore to “\(restore.title)”?"
    }

    private func size(_ bytes: Int64) -> String { DownloadedAudioStorage.displayString(bytes: bytes) }

    // MARK: - Content

    @ViewBuilder
    private func content(_ items: [OtherFileItem]) -> some View {
        summary(items)
            .padding(.bottom, 14)

        Text("Audio here isn't part of any book in your library, usually from books removed on another device or an unfinished import. Deleting it only frees space on this iPhone.")
            .font(.footnote)
            .foregroundStyle(SettingsDesign.secondaryLabel)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.bottom, 18)
            // Explanatory copy, capped like the total so the rows stay in reach.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityIdentifier("otherFiles.header")

        if items.contains(where: { $0.status == .waitingForICloud }) {
            notice(
                symbol: "icloud",
                text: "Waiting for iCloud… Deleting stays off until your library finishes loading from iCloud, so no book's audio is mistaken for a leftover.",
                identifier: "otherFiles.waitingForICloud"
            )
            .padding(.bottom, 14)
        }

        if !items.isEmpty {
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        VStack(spacing: 0) {
                            if index > 0 {
                                SettingsHairline()
                                    .padding(.leading, DownloadedAudioRow<EmptyView>.textInset(coverSide: iconSide))
                            }
                            row(item)
                        }
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }
                }
                // One opaque layer, so the card's shadow outlines the card, not each row's fill.
                .background { Rectangle().fill(Color.cardWhite) }
                .clipShape(RoundedRectangle(cornerRadius: SettingsDesign.cardCornerRadius, style: .continuous))
                .compositingGroup()
            }

            deleteAllButton(items)
                .padding(.top, 18)

            Text("Rows marked In use changed in the last day or belong to something still running, so they stay. Swipe left on a row to delete it.")
                .font(.caption2)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 10)
        }
    }

    private var iconSide: CGFloat { min(scaledIconSide, 64) }

    /// Shown instead of rows when the library can't be read: with nothing to check the files
    /// against, no entry may be offered for delete.
    private var loadFailure: some View {
        VStack(alignment: .leading, spacing: 14) {
            notice(
                symbol: "exclamationmark.triangle",
                text: "Couldn't check what your library still uses, so these files aren't listed and nothing can be deleted. Try again.",
                identifier: "otherFiles.loadFailure"
            )
            Button {
                reloadToken += 1
            } label: {
                Text("Try Again")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .padding(.vertical, 12)
                    .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(SettingsPressButtonStyle())
            .accessibilityIdentifier("otherFiles.retry")
        }
        .padding(.top, 6)
        .accessibilityIdentifier("otherFiles.loadFailed")
    }

    private func summary(_ items: [OtherFileItem]) -> some View {
        let total = items.reduce(0) { $0 + $1.bytes }
        let caption = items.isEmpty
            ? "Nothing here. Every file on this iPhone belongs to a book."
            : (items.count == 1 ? "1 item" : "\(items.count) items")
        return VStack(alignment: .leading, spacing: 4) {
            Text(size(total))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.6)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.primary)
            Text(caption)
                .font(.footnote)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Other files. \(caption)")
        .accessibilityValue(size(total))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("otherFiles.total")
    }

    private func notice(symbol: String, text: String, identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(SettingsDesign.chipFill, in: RoundedRectangle(cornerRadius: SettingsDesign.innerCardCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func row(_ item: OtherFileItem) -> some View {
        let deletable = item.status == .deletable && !isWorking
        SwipeToDeleteRow(
            id: item.id,
            openRowID: $openRowID,
            isEnabled: deletable,
            actionName: "Delete",
            deleteIdentifier: "otherFiles.delete.\(item.displayName)",
            onDelete: { pendingDelete = PendingDelete(items: [item], isAll: false) }
        ) {
            VStack(alignment: .leading, spacing: 0) {
                DownloadedAudioRow(
                    title: item.displayName,
                    detail: item.detail,
                    bytes: item.bytes,
                    identifier: "otherFiles.row.\(item.displayName)",
                    coverSide: iconSide,
                    status: statusText(item.status)
                ) {
                    ZStack {
                        SettingsDesign.chipFill
                        Image(systemName: symbol(for: item))
                            .font(.body.weight(.medium))
                            .foregroundStyle(SettingsDesign.secondaryLabel)
                    }
                }
                .accessibilityActions {
                    if deletable {
                        Button("Delete") { pendingDelete = PendingDelete(items: [item], isAll: false) }
                    }
                    if case .belongsTo = item.status, !isWorking {
                        Button("Restore") { pendingRestore = item }
                    }
                }
                if case .belongsTo = item.status {
                    restoreButton(item)
                        .padding(.leading, DownloadedAudioRow<EmptyView>.textInset(coverSide: iconSide))
                        .padding(.trailing, 14)
                        .padding(.bottom, 12)
                }
            }
        }
    }

    private func restoreButton(_ item: OtherFileItem) -> some View {
        Button {
            pendingRestore = item
        } label: {
            Label("Restore", systemImage: "arrow.uturn.backward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(SettingsDesign.pillFill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(SettingsPressButtonStyle())
        .disabled(isWorking)
        .accessibilityIdentifier("otherFiles.restore.\(item.displayName)")
    }

    private func deleteAllButton(_ items: [OtherFileItem]) -> some View {
        let deletable = items.filter { $0.status == .deletable }
        let bytes = deletable.reduce(0) { $0 + $1.bytes }
        return Button {
            pendingDelete = PendingDelete(items: deletable, isAll: true)
        } label: {
            ZStack {
                Text(deletable.isEmpty ? "Delete All" : "Delete All (\(size(bytes)))")
                    .font(.callout.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .opacity(isWorking ? 0 : 1)
                if isWorking { ProgressView() }
            }
            .foregroundStyle(Color(UIColor.systemRed))
            .frame(maxWidth: .infinity, minHeight: 22)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(deletable.isEmpty ? 0.45 : 1)
        }
        .buttonStyle(SettingsPressButtonStyle())
        .disabled(deletable.isEmpty || isWorking)
        .accessibilityHint(deletable.count < items.count ? "Skips rows that are in use or waiting." : "")
        .accessibilityIdentifier("otherFiles.deleteAll")
    }

    private func statusText(_ status: OtherFileStatus) -> String? {
        switch status {
        case .deletable: nil
        case .inUse: "In use"
        case .waitingForICloud: "Waiting for iCloud"
        case .belongsTo(let restore): "Belongs to \(restore.title)"
        }
    }

    private func symbol(for item: OtherFileItem) -> String {
        switch item.kind {
        case .leftoverBook: "waveform"
        case .transaction: "arrow.triangle.2.circlepath"
        case .audiobookshelfStaging, .freeBookStaging: "arrow.down.circle"
        case .looseFile: "doc"
        }
    }

    // MARK: - Actions

    private func delete(_ items: [OtherFileItem]) {
        pendingDelete = nil
        openRowID = nil
        isWorking = true
        Task {
            do {
                try await OtherFilesActions.delete(
                    items.map(\.entry), modelContext: modelContext, currentBook: { player.currentAudiobook }
                )
            } catch {
                failure = error.localizedDescription
            }
            isWorking = false
            reloadToken += 1
        }
    }

    private func restore(_ item: OtherFileItem) {
        pendingRestore = nil
        isWorking = true
        Task {
            do {
                try await OtherFilesActions.restore(
                    item.entry, modelContext: modelContext, currentBook: { player.currentAudiobook }
                )
            } catch {
                failure = error.localizedDescription
            }
            isWorking = false
            reloadToken += 1
        }
    }

    // MARK: - Loading

    /// The same scan and attribution as Downloaded audio, so the two pages always agree; then
    /// names off the main actor and statuses with claims read now.
    private func load() async {
        let usage = await DownloadedAudioStorage.scan()
        guard !Task.isCancelled else { return }
        // An empty trash folder (a crash after a restore emptied a transaction into it) has no
        // bytes, so no row shows it: remove it here.
        await OtherFilesActions.purgeEmptyTrash(in: usage)
        guard !Task.isCancelled else { return }
        let all: [Audiobook]
        do { all = try OtherFilesActions.liveFetch(modelContext) } catch {
            showLoadFailure()
            return
        }
        let refs = all.map {
            DownloadedAudioBreakdown.BookRef(id: $0.id, folderName: $0.folderName, isInActiveLibrary: $0.isInActiveLibrary)
        }
        let entries = DownloadedAudioBreakdown.attribute(usage, books: refs).otherEntries
        let described = await Self.describe(entries, now: .now)
        guard !Task.isCancelled else { return }
        let statuses: [String: OtherFileStatus]
        do {
            statuses = try await OtherFilesActions.statuses(
                for: entries, modelContext: modelContext, currentBook: { player.currentAudiobook }
            )
        } catch {
            guard !Task.isCancelled else { return }
            showLoadFailure()
            return
        }
        guard !Task.isCancelled else { return }
        let result = described.map { item in
            var item = item
            item.status = statuses[item.id] ?? .inUse
            return item
        }
        .sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.id < rhs.id
        }
        withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
            loadFailed = false
            items = result
        }
    }

    private func showLoadFailure() {
        withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
            items = nil
            loadFailed = true
        }
    }

    /// Reads each entry's first audio file's tags off the main actor and names it.
    @concurrent
    private static func describe(_ entries: [DownloadedAudioUsage.Entry], now: Date) async -> [OtherFileItem] {
        var result: [OtherFileItem] = []
        for entry in entries {
            let kind = OtherFilesRules.kind(of: entry)
            var tags: OtherFilesRules.Tags?
            if kind != .looseFile, let first = entry.audioFiles.first {
                let base = DownloadedAudioStorage.directory(for: entry.root).appendingPathComponent(entry.name)
                let url = entry.isDirectory ? base.appendingPathComponent(first) : base
                tags = await OtherFilesRules.readTags(url)
            }
            let name = OtherFilesRules.displayName(entry: entry, kind: kind, tags: tags)
            result.append(OtherFileItem(
                entry: entry,
                kind: kind,
                displayName: name,
                detail: OtherFilesRules.detail(entry: entry, kind: kind, name: name, tags: tags, now: now),
                status: .inUse
            ))
        }
        return result
    }
}
