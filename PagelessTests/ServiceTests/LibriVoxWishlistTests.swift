import Foundation
import Testing
@testable import Pageless

@MainActor
struct LibriVoxWishlistTests {
    // Catches: newest-first ordering regression or duplicate entries when adding an existing ID.
    @Test func addPreservesNewestFirstOrderAndDeduplicates() {
        let defaults = makeDefaults()
        let wishlist = LibriVoxWishlist(defaults: defaults)

        wishlist.add("100")
        wishlist.add("200")
        wishlist.add("300")
        #expect(wishlist.ids == ["300", "200", "100"])

        // Re-adding moves the existing ID to the front without duplicating it.
        wishlist.add("100")
        #expect(wishlist.ids == ["100", "300", "200"])

        // Blank IDs are ignored.
        wishlist.add("   ")
        #expect(wishlist.ids == ["100", "300", "200"])
    }

    // Catches: unbounded UserDefaults growth past the 200-item cap or dropping newest instead of oldest.
    @Test func capAt200DropsOldestEntries() {
        let defaults = makeDefaults()
        let wishlist = LibriVoxWishlist(defaults: defaults, maxCount: 200)

        for i in 1...205 {
            wishlist.add("\(i)")
        }

        #expect(wishlist.ids.count == 200)
        #expect(wishlist.ids.first == "205")
        #expect(wishlist.ids.last == "6")
        #expect(!wishlist.contains("1"))
        #expect(!wishlist.contains("5"))
        #expect(wishlist.contains("6"))
    }

    // Catches: toggle failing to add/remove or failing to persist across app relaunches.
    @Test func toggleAndPersistenceAcrossInstances() {
        let defaults = makeDefaults()
        let first = LibriVoxWishlist(defaults: defaults)

        first.toggle("253")
        first.toggle("314")
        #expect(first.contains("253"))
        #expect(first.contains("314"))
        #expect(first.ids == ["314", "253"])

        // New instance backed by the same UserDefaults reads the persisted order.
        let relaunched = LibriVoxWishlist(defaults: defaults)
        #expect(relaunched.ids == ["314", "253"])

        relaunched.toggle("314")
        #expect(!relaunched.contains("314"))
        #expect(relaunched.ids == ["253"])

        let afterRemoval = LibriVoxWishlist(defaults: defaults)
        #expect(afterRemoval.ids == ["253"])
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "LibriVoxWishlistTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}
