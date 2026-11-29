//
//  SeriesSequence.swift
//  Pageless
//

import Foundation

/// How two books order inside a series. Audiobookshelf group pages (`ABSBookGroup.readingOrder`)
/// and the library's Author sort both use it, so the two orders agree.
nonisolated enum SeriesSequence {
    /// Books with a sequence come before books without one; numbers (fractions included) order
    /// numerically, other text with `.numeric, .caseInsensitive`. `.orderedSame` for two missing
    /// or identical sequences, so the caller breaks the tie.
    static func compare(_ a: String?, _ b: String?) -> ComparisonResult {
        let first = a?.trimmingCharacters(in: .whitespacesAndNewlines)
        let second = b?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasFirst = !(first ?? "").isEmpty
        let hasSecond = !(second ?? "").isEmpty
        if hasFirst != hasSecond { return hasFirst ? .orderedAscending : .orderedDescending }
        guard hasFirst, let first, let second, first != second else { return .orderedSame }
        let posix = Locale(identifier: "en_US_POSIX")
        if let numberFirst = Decimal(string: first, locale: posix),
           let numberSecond = Decimal(string: second, locale: posix), numberFirst != numberSecond {
            return numberFirst < numberSecond ? .orderedAscending : .orderedDescending
        }
        return first.compare(second, options: [.numeric, .caseInsensitive])
    }
}
