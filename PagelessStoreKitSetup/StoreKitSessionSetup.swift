//
//  StoreKitSessionSetup.swift
//  PagelessStoreKitSetup
//
//  Not a behavior test. The scheme runs this bundle before PagelessTests, in its own launch of
//  Pageless.app, so storekitd holds the local `Products.storekit` configuration before the
//  PagelessTests host process starts.
//
//  storekitd fixes a process's purchase environment when the process first connects to it. A
//  process that connects before the configuration exists purchases against the Sandbox: with no
//  sandbox account that waits on a sign-in sheet `disableDialogs` doesn't cover, which nobody
//  answers. An `SKTestSession` can't fix its own process, because creating one is that first
//  connection. `xcodebuild test` from the scheme syncs the configuration before launching the
//  host, but `test-without-building`, which Xcode Cloud runs, doesn't, so on a fresh simulator the
//  first purchase in StoreKitTransactionTests hung until the time limit.
//

import Foundation
import StoreKitTest
import Testing

@MainActor
struct StoreKitSessionSetup {
    @Test func loadLocalStoreKitConfiguration() throws {
        // The host app bundles the scheme's Products.storekit (see LocalStoreKitConfiguration).
        let configuration = try #require(Bundle.main.url(forResource: "Products", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        session.askToBuyEnabled = false
    }
}
