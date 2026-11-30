//
//  ImportNoticeAlert.swift
//  Pageless
//

import SwiftUI

extension View {
    /// Shows `LibraryViewModel.sheetNotice` from inside an import sheet. The root alert on `ContentView`
    /// can't present while a sheet is up, so each import sheet carries its own.
    func importNoticeAlert(_ notice: Binding<ImportNotice?>) -> some View {
        alert(
            notice.wrappedValue?.title ?? "",
            isPresented: Binding(
                get: { notice.wrappedValue != nil },
                set: { if !$0 { notice.wrappedValue = nil } }
            ),
            presenting: notice.wrappedValue
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
    }
}
