import BBCHighScores
import Foundation

public struct HighScoreEntry: BBCHighScoreRecord {
    public let initials: String
    public let score: Int
    public let level: Int

    public init(initials: String, score: Int, level: Int) {
        let cleaned = initials
            .uppercased()
            .filter { $0.isLetter || $0.isNumber || $0 == " " }
            .prefix(3)
        self.initials = String(cleaned).padding(toLength: 3, withPad: " ", startingAt: 0)
        self.score = max(0, score)
        self.level = max(1, level)
    }
}

public final class HighScoreStore {
    public static let maxEntries = 8

    public static let defaultEntries: [HighScoreEntry] = [
        HighScoreEntry(initials: "NRN", score: 16_400, level: 7),
        HighScoreEntry(initials: "ACO", score: 13_200, level: 6),
        HighScoreEntry(initials: "UNI", score: 10_800, level: 5),
        HighScoreEntry(initials: "PAN", score: 8_400, level: 4),
        HighScoreEntry(initials: "DIG", score: 6_200, level: 3),
        HighScoreEntry(initials: "OXY", score: 4_500, level: 3),
        HighScoreEntry(initials: "RED", score: 3_100, level: 2),
        HighScoreEntry(initials: "BBC", score: 1_800, level: 1)
    ]

    public let fileURL: URL
    private let store: BBCHighScoreStore<HighScoreEntry>

    public var entries: [HighScoreEntry] { store.entries }
    public var topScore: Int { store.highest }

    public init(fileURL: URL? = nil) {
        let resolvedURL = fileURL ?? BBCHighScoreStore<HighScoreEntry>.defaultURL(appFolder: "Monsters")
        self.fileURL = resolvedURL
        self.store = BBCHighScoreStore(
            fileURL: resolvedURL,
            maxEntries: Self.maxEntries,
            defaultHighest: 0,
            seed: Self.defaultEntries,
            prettyPrint: true,
            sort: { $0.score != $1.score ? $0.score > $1.score : $0.level > $1.level }
        )
    }

    public func qualifies(score: Int) -> Bool {
        store.qualifies(score)
    }

    @discardableResult
    public func record(initials: String, score: Int, level: Int) -> [HighScoreEntry] {
        store.insert(HighScoreEntry(initials: initials, score: score, level: level))
        return store.entries
    }

    public func load() { store.reload() }
    public func save() { store.save() }
}
