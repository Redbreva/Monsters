import Foundation

public struct GirderTile: Equatable, Sendable {
    public var digProgress: Double // 0.0 = intact, 1.0 = fully open hole

    /// A hole is dug one shovelful at a time: each one takes it a stage deeper, and filling takes it back a stage.
    public static let depthStages = 4

    public var isOpen: Bool { digProgress >= 1.0 }
    public var isPartiallyDug: Bool { digProgress > 0.05 && digProgress < 1.0 }
    /// How many shovelfuls deep the hole is (0 = intact, depthStages = a full hole a monster can fall into).
    public var depth: Int { Int((digProgress * Double(Self.depthStages)).rounded()) }

    public init(digProgress: Double = 0.0) {
        self.digProgress = min(1.0, max(0.0, digProgress))
    }
}

public struct Player: Equatable, Sendable {
    public var pos: Vec2
    public var floor: Int
    public var onLadder: Bool
    public var ladderCol: Int
    public var facing: Int // -1 left, +1 right
    public var action: PlayerAction
    public var animPhase: Double
    public var invulnTimer: Double

    public init(pos: Vec2, floor: Int = 5) {
        self.pos = pos
        self.floor = floor
        self.onLadder = false
        self.ladderCol = 0
        self.facing = 1
        self.action = .none
        self.animPhase = 0
        self.invulnTimer = 0
    }
}

public enum MonsterState: Equatable, Sendable {
    case patrolling
    case climbing(targetFloor: Int, ladderCol: Int)
    case trapped(floor: Int, col: Int, timer: Double)
    case falling(startFloor: Int, col: Int, floorsFallen: Int, vy: Double)
    case stunned(timer: Double)
}

public struct Monster: Equatable, Sendable {
    public let id: Int
    public let kind: MonsterKind
    public var state: MonsterState
    public var pos: Vec2
    public var floor: Int
    public var dirX: Int // -1 or +1
    public var speed: Double
    public var animPhase: Double
    public var decisionCooldown: Double

    public init(
        id: Int,
        kind: MonsterKind,
        pos: Vec2,
        floor: Int,
        dirX: Int = 1,
        speed: Double = 72.0
    ) {
        self.id = id
        self.kind = kind
        self.state = .patrolling
        self.pos = pos
        self.floor = floor
        self.dirX = dirX >= 0 ? 1 : -1
        self.speed = speed
        self.animPhase = Double(id) * 0.7
        self.decisionCooldown = Double.random(in: 0.4...1.5)
    }
}

public struct FloatingScore: Equatable, Sendable {
    public var pos: Vec2
    public let text: String
    public let color: ColorRGBA
    public var age: Double
    public let lifetime: Double

    public var isFinished: Bool { age >= lifetime }

    public init(pos: Vec2, text: String, color: ColorRGBA, lifetime: Double = 1.05) {
        self.pos = pos
        self.text = text
        self.color = color
        self.age = 0
        self.lifetime = lifetime
    }
}

public struct SparkParticle: Equatable, Sendable {
    public var pos: Vec2
    public var vel: Vec2
    public var age: Double
    public let lifetime: Double
    public let color: ColorRGBA
    public let size: Double

    public var isFinished: Bool { age >= lifetime }

    public init(pos: Vec2, vel: Vec2, lifetime: Double, color: ColorRGBA, size: Double = 2.6) {
        self.pos = pos
        self.vel = vel
        self.age = 0
        self.lifetime = lifetime
        self.color = color
        self.size = size
    }
}
