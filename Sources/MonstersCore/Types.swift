import Foundation

public enum ArenaSpec {
    public static let width: Double = 720.0
    public static let height: Double = 768.0
    public static let floors: Int = 6           // 0 = top floor, 5 = bottom floor
    public static let cols: Int = 18
    public static let marginX: Double = 36.0
    public static let colWidth: Double = 36.0
    public static let topFloorY: Double = 136.0
    public static let floorSpacing: Double = 104.0
    public static let girderThickness: Double = 14.0

    public static var minX: Double { marginX + colWidth * 0.5 }
    public static var maxX: Double { marginX + Double(cols - 1) * colWidth + colWidth * 0.5 }

    public static func colCenterX(_ col: Int) -> Double {
        marginX + (Double(col) + 0.5) * colWidth
    }

    public static func floorY(_ floor: Int) -> Double {
        topFloorY + Double(floor) * floorSpacing
    }

    public static func colForX(_ x: Double) -> Int {
        let raw = Int(floor((x - marginX) / colWidth))
        return min(cols - 1, max(0, raw))
    }
}

public struct Vec2: Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(_ x: Double = 0, _ y: Double = 0) {
        self.x = x
        self.y = y
    }

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = Vec2(0, 0)

    public var lengthSquared: Double { x * x + y * y }
    public var length: Double { sqrt(lengthSquared) }

    public func distance(to other: Vec2) -> Double {
        (other - self).length
    }

    public func normalized() -> Vec2 {
        let len = length
        guard len > 1e-9 else { return .zero }
        return Vec2(x / len, y / len)
    }

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(lhs.x + rhs.x, lhs.y + rhs.y)
    }

    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    public static func * (lhs: Vec2, rhs: Double) -> Vec2 {
        Vec2(lhs.x * rhs, lhs.y * rhs)
    }

    public static func * (lhs: Double, rhs: Vec2) -> Vec2 {
        Vec2(lhs * rhs.x, lhs * rhs.y)
    }

    public static func / (lhs: Vec2, rhs: Double) -> Vec2 {
        Vec2(lhs.x / rhs, lhs.y / rhs)
    }
}

public struct ColorRGBA: Equatable, Sendable {
    public var r: Float
    public var g: Float
    public var b: Float
    public var a: Float

    public init(r: Float, g: Float, b: Float, a: Float = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(hex: UInt32, alpha: Float = 1.0) {
        self.r = Float((hex >> 16) & 0xFF) / 255.0
        self.g = Float((hex >> 8) & 0xFF) / 255.0
        self.b = Float(hex & 0xFF) / 255.0
        self.a = alpha
    }

    public func scaled(_ factor: Float, alpha: Float? = nil) -> ColorRGBA {
        ColorRGBA(r: r * factor, g: g * factor, b: b * factor, a: alpha ?? a)
    }

    public func withAlpha(_ alpha: Float) -> ColorRGBA {
        ColorRGBA(r: r, g: g, b: b, a: alpha)
    }

    public static let black = ColorRGBA(r: 0, g: 0, b: 0, a: 1)
    public static let white = ColorRGBA(r: 1, g: 1, b: 1, a: 1)
}

public enum DisplayMode: Int, CaseIterable, Codable, Sendable {
    case phosphorHD = 0
    case arcadeCRT = 1
    case pureCrisp = 2

    public var title: String {
        switch self {
        case .phosphorHD: return "Modern HD"
        case .arcadeCRT: return "Neo-Arcade CRT"
        case .pureCrisp: return "Ultra Crisp"
        }
    }

    public func next() -> DisplayMode {
        let all = DisplayMode.allCases
        return all[(rawValue + 1) % all.count]
    }
}

public enum InputGlyphStyle: Int, Equatable, Sendable {
    case keyboardMouse = 0
    case playStation = 1
    case xbox = 2
}

public enum MonsterKind: Int, CaseIterable, Sendable {
    case red = 0      // 1-floor drop kills
    case green = 1    // 2-floor drop kills
    case blue = 2     // 3-floor drop kills

    public var requiredFloors: Int {
        switch self {
        case .red: return 1
        case .green: return 2
        case .blue: return 3
        }
    }

    public var basePoints: Int {
        switch self {
        case .red: return 100
        case .green: return 200
        case .blue: return 300
        }
    }

    public var label: String {
        switch self {
        case .red: return "RED"
        case .green: return "GREEN"
        case .blue: return "BLUE"
        }
    }
}

public enum PlayerAction: Equatable, Sendable {
    case none
    case digging(floor: Int, col: Int)
    case filling(floor: Int, col: Int)
}

public struct OxygenBonusState: Equatable, Sendable {
    public var remainingOxygen: Int
    public var pointsAdded: Int
    public var stepTimer: Double

    public init(remainingOxygen: Int) {
        self.remainingOxygen = remainingOxygen
        self.pointsAdded = 0
        self.stepTimer = 0.25
    }
}

public struct HighScoreEntryState: Equatable, Sendable {
    public static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ")
    public var letters: [Int] = [0, 0, 0]
    public var activeSlot: Int = 0
    public var score: Int
    public var level: Int

    public init(score: Int, level: Int) {
        self.score = score
        self.level = level
    }

    public var initialsString: String {
        String(letters.map { Self.alphabet[$0] })
    }
}

public enum GamePhase: Equatable, Sendable {
    case title
    case levelIntro(timer: Double)
    case playing
    case playerHit(timer: Double)
    case levelClear(OxygenBonusState)
    case highScoreEntry(HighScoreEntryState)
    case gameOver
}

public enum GameSoundEvent: Equatable, Sendable {
    case footstep
    case ladderStep
    case digTick(x: Float)
    case holeOpened(x: Float)
    case fillTick(x: Float)
    case monsterTrapped(x: Float)
    case monsterFall(floors: Int, x: Float)
    case monsterKilled(points: Int, x: Float)
    case monsterStunned(x: Float)
    case lowOxygenBeep
    case playerDeath(x: Float)
    case levelStart
    case oxygenTick(step: Int)
    case extraLife
}

public enum HapticEvent: Equatable, Sendable {
    case dig
    case fill
    case kill(heavy: Bool)
    case playerDeath
    case extraLife
}
