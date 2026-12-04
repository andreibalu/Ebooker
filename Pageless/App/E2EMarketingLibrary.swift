#if DEBUG
import Foundation
import SwiftData

/// `-e2e-fixture -e2e-reset-fixture -e2e-marketing` seeds a public-domain demo library for App Store
/// screenshots (`screenshots/README.md`): classics with chapters, moments with real quotes, a series,
/// a list and two weeks of listening. Audio files are sparse silent WAVs, so they take no disk space
/// but report realistic sizes and durations (8 kHz 16-bit mono, 57.6 MB an hour).
@MainActor
enum E2EMarketingLibrary {
    private struct MomentSeed {
        let chapter: Int
        let time: Double
        let label: String
        let quote: String
        let transcript: String
        let categories: [MomentCategory]
        let characters: [String]
        let mood: MomentMood
    }

    static func seed(_ context: ModelContext) throws {
        let now = Date.now
        let hour: Double = 3_600
        let day: Double = 86_400

        @discardableResult
        func book(_ title: String, author: String, hours: Double, chapters: Int,
                  addedDaysAgo: Double, setUp: (Audiobook) -> Void = { _ in }) throws -> Audiobook {
            let folder = title.replacingOccurrences(of: " ", with: "-")
                .filter { $0.isLetter || $0.isNumber || $0 == "-" }
            let total = hours * hour
            let book = Audiobook(title: title, author: author, folderName: folder,
                                 createdAt: now.addingTimeInterval(-addedDaysAgo * day), totalDuration: total)
            context.insert(book)
            let directory = LibraryMutationTransaction.defaultAudiobooksRoot()
                .appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let seconds = total / Double(chapters)
            for index in 0..<chapters {
                let name = String(format: "chapter-%02d.wav", index + 1)
                let megabytes = max(1, Int(seconds * 16_000 / 1_048_576))
                try E2EFixtures.writeSparseWAV(megabytes: megabytes, to: directory.appendingPathComponent(name))
                let track = AudioTrack(title: "Chapter \(index + 1)", originalFileName: name,
                                       storedFileName: name, orderIndex: index,
                                       duration: Double(megabytes * 1_048_576) / 16_000, audiobook: book)
                context.insert(track)
                book.tracks.append(track)
            }
            setUp(book)
            return book
        }

        func position(_ book: Audiobook, chapter: Int, time: Double, daysAgo: Double) {
            book.currentTrackIndex = chapter
            book.currentTime = time
            book.progressTrackIndex = chapter
            book.progressTime = time
            book.lastPlayedAt = now.addingTimeInterval(-daysAgo * day)
            book.progressUpdatedAt = book.lastPlayedAt
        }

        let pride = try book("Pride and Prejudice", author: "Jane Austen", hours: 11.2, chapters: 61,
                             addedDaysAgo: 20) {
            $0.isFavorite = true
            position($0, chapter: 11, time: 182, daysAgo: 0.01)
        }
        let moby = try book("Moby-Dick", author: "Herman Melville", hours: 21.4, chapters: 135,
                            addedDaysAgo: 30) {
            position($0, chapter: 41, time: 640, daysAgo: 1)
        }
        let meditations = try book("Meditations", author: "Marcus Aurelius", hours: 5.2, chapters: 12,
                                   addedDaysAgo: 40) {
            $0.isFavorite = true
            position($0, chapter: 3, time: 410, daysAgo: 3)
        }
        try book("The Odyssey", author: "Homer", hours: 11.1, chapters: 24, addedDaysAgo: 60) {
            $0.isFinished = true
            position($0, chapter: 23, time: 0, daysAgo: 9)
        }
        try book("A Study in Scarlet", author: "Arthur Conan Doyle", hours: 4.6, chapters: 14,
                 addedDaysAgo: 14) {
            $0.seriesName = "Sherlock Holmes"
            $0.seriesSequence = "1"
            position($0, chapter: 13, time: 900, daysAgo: 6)
            $0.isFinished = true
        }
        try book("The Sign of the Four", author: "Arthur Conan Doyle", hours: 4.4, chapters: 12,
                 addedDaysAgo: 13) {
            $0.seriesName = "Sherlock Holmes"
            $0.seriesSequence = "2"
            $0.listNames = ["Up Next"]
        }
        try book("Frankenstein", author: "Mary Shelley", hours: 8.6, chapters: 28, addedDaysAgo: 5) {
            $0.listNames = ["Up Next"]
        }
        try book("Little Women", author: "Louisa May Alcott", hours: 18.9, chapters: 47, addedDaysAgo: 8) {
            position($0, chapter: 2, time: 300, daysAgo: 5)
        }

        let prideMoments = [
            MomentSeed(chapter: 0, time: 12, label: "A Truth Universally Acknowledged",
                       quote: "It is a truth universally acknowledged, that a single man in possession of a good fortune, must be in want of a wife.",
                       transcript: "It is a truth universally acknowledged, that a single man in possession of a good fortune, must be in want of a wife. However little known the feelings or views of such a man may be on his first entering a neighbourhood, this truth is so well fixed in the minds of the surrounding families.",
                       categories: [.quote, .humor], characters: [], mood: .funny),
            MomentSeed(chapter: 4, time: 260, label: "Pride, Mortified",
                       quote: "I could easily forgive his pride, if he had not mortified mine.",
                       transcript: "That is very true, replied Elizabeth, and I could easily forgive his pride, if he had not mortified mine.",
                       categories: [.dialogue, .characterIntro], characters: ["Elizabeth", "Mr. Darcy"], mood: .dramatic),
            MomentSeed(chapter: 33, time: 95, label: "In Vain I Have Struggled",
                       quote: "You must allow me to tell you how ardently I admire and love you.",
                       transcript: "In vain I have struggled. It will not do. My feelings will not be repressed. You must allow me to tell you how ardently I admire and love you.",
                       categories: [.romance, .plotTwist], characters: ["Mr. Darcy", "Elizabeth"], mood: .romantic),
            MomentSeed(chapter: 55, time: 410, label: "Standing Her Ground",
                       quote: "I am only resolved to act in that manner, which will constitute my happiness.",
                       transcript: "I am only resolved to act in that manner, which will, in my own opinion, constitute my happiness, without reference to you, or to any person so wholly unconnected with me.",
                       categories: [.dialogue, .tension], characters: ["Elizabeth", "Lady Catherine"], mood: .tense),
        ]
        for seed in prideMoments { addMoment(seed, to: pride, context: context) }
        addMoment(MomentSeed(chapter: 0, time: 5, label: "Call Me Ishmael",
                             quote: "Whenever it is a damp, drizzly November in my soul, I account it high time to get to sea.",
                             transcript: "Call me Ishmael. Whenever I find myself growing grim about the mouth; whenever it is a damp, drizzly November in my soul, then, I account it high time to get to sea as soon as I can.",
                             categories: [.quote, .reflection], characters: ["Ishmael"], mood: .mysterious),
                  to: moby, context: context)
        addMoment(MomentSeed(chapter: 1, time: 220, label: "Be One",
                             quote: "Waste no more time arguing what a good man should be. Be one.",
                             transcript: "Waste no more time arguing what a good man should be. Be one.",
                             categories: [.quote, .reflection], characters: [], mood: .inspirational),
                  to: meditations, context: context)

        // Two weeks of listening, a streak through today, evenings with a few mornings.
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let minutesByDay = [38, 52, 24, 61, 45, 0, 33, 72, 41, 28, 0, 55, 47, 36]
        let books = [pride, moby, meditations]
        for (daysAgo, minutes) in minutesByDay.enumerated() where minutes > 0 {
            guard let date = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { continue }
            let book = books[daysAgo % books.count]
            let startHour = daysAgo == 0 ? 7 : (daysAgo % 4 == 1 ? 8 : 21)
            let start = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: date) ?? date
            context.insert(ReadingSession(
                date: date, dayKey: ReadingSession.makeDayKey(date: date, calendar: calendar),
                hour: startHour, minutes: minutes, bookID: book.id, bookTitle: book.title,
                bookAuthor: book.author, isFreeBook: false,
                createdAt: start.addingTimeInterval(Double(minutes) * 60)))
        }
    }

    private static func addMoment(_ seed: MomentSeed, to book: Audiobook, context: ModelContext) {
        let moment = Moment(trackIndex: seed.chapter, time: seed.time, label: seed.label, audiobook: book,
                            transcript: seed.transcript, aiGeneratedName: true,
                            categories: seed.categories, quoteLine: seed.quote,
                            characters: seed.characters, mood: seed.mood)
        context.insert(moment)
        book.moments.append(moment)
    }
}
#endif
