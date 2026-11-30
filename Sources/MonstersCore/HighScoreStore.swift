import Foundation

public struct HighScoreEntry: Codable, Equatable, Sendable {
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
    public private(set) var entries: [HighScoreEntry]

    public var topScore: Int {
        entries.first?.score ?? 0
    }

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.fileURL = appSupport
                .appendingPathComponent("Monsters", isDirectory: true)
                .appendingPathComponent("highscores.json")
        }
        self.entries = Self.defaultEntries
        load()
    }

    public func qualifies(score: Int) -> Bool {
        guard score > 0 else { return false }
        if entries.count < Self.maxEntries {
            return true
        }
        return score > (entries.last?.score ?? 0)
    }

    @discardableResult
    public func record(initials: String, score: Int, level: Int) -> [HighScoreEntry] {
        let entry = HighScoreEntry(initials: initials, score: score, level: level)
        entries.append(entry)
        entries.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return lhs.level > rhs.level
        }
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        save()
        return entries
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            entries = Self.defaultEntries
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder().decode([HighScoreEntry].self, from: data)
            if !decoded.isEmpty {
                entries = Array(
                    decoded
                        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.level > $1.level }
                        .prefix(Self.maxEntries)
                )
            }
        } catch {
            entries = Self.defaultEntries
        }
    }

    public func save() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(entries)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Best-effort local persistence
        }
    }
}
