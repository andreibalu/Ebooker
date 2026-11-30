//
//  ImportPreparingBanner.swift
//  Pageless
//

import SwiftUI

/// Sits above the mini player while picked files or a folder are read for the import sheet
/// ("Preparing 3 of 120…"). A big folder can take a while, so it says how far along it is and
/// lets the listener stop it.
struct ImportPreparingBanner: View {
    let completed: Int
    let total: Int
    let onCancel: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            // At accessibility sizes the text gets the full width and Cancel moves under it.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        progress
                        label
                    }
                    cancelButton
                }
            } else {
                HStack(spacing: 12) {
                    progress
                    label
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    cancelButton
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("importPreparingBanner")
    }

    @ViewBuilder
    private var progress: some View {
        if total > 0 {
            ProgressView(value: Double(min(completed, total)), total: Double(total))
                .progressViewStyle(.circular)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        } else {
            ProgressView()
                .accessibilityHidden(true)
        }
    }

    private var label: some View {
        Text(total > 0 ? "Preparing \(min(completed + 1, total)) of \(total)…" : "Preparing…")
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(2)
    }

    private var cancelButton: some View {
        Button("Cancel", action: onCancel)
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.medium))
            .accessibilityIdentifier("importPreparingCancel")
    }
}
