import Foundation

public struct LevelPalette: Equatable, Sendable {
    public let name: String
    public let sky: ColorRGBA
    public let girderMain: ColorRGBA
    public let girderHighlight: ColorRGBA
    public let ladderColor: ColorRGBA
    public let ladderRung: ColorRGBA
    public let hudPrimary: ColorRGBA
    public let hudAccent: ColorRGBA

    public static let all: [LevelPalette] = [
        LevelPalette(
            name: "Acorn Cyan Steel",
            sky: ColorRGBA(hex: 0x02030A),
            girderMain: ColorRGBA(hex: 0x1680FF),
            girderHighlight: ColorRGBA(hex: 0x4CE8FF),
            ladderColor: ColorRGBA(hex: 0xFFE033),
            ladderRung: ColorRGBA(hex: 0xFF9624),
            hudPrimary: ColorRGBA(hex: 0xFF384D),
            hudAccent: ColorRGBA(hex: 0x38F6FF)
        ),
        LevelPalette(
            name: "Emerald Foundry",
            sky: ColorRGBA(hex: 0x020806),
            girderMain: ColorRGBA(hex: 0x18B852),
            girderHighlight: ColorRGBA(hex: 0x5EFF98),
            ladderColor: ColorRGBA(hex: 0xFF47EB),
            ladderRung: ColorRGBA(hex: 0xFFE63B),
            hudPrimary: ColorRGBA(hex: 0x5EFF98),
            hudAccent: ColorRGBA(hex: 0xFF47EB)
        ),
        LevelPalette(
            name: "Crimson Reactor",
            sky: ColorRGBA(hex: 0x080206),
            girderMain: ColorRGBA(hex: 0xE02655),
            girderHighlight: ColorRGBA(hex: 0xFF7096),
            ladderColor: ColorRGBA(hex: 0x33EEFF),
            ladderRung: ColorRGBA(hex: 0xFFE63B),
            hudPrimary: ColorRGBA(hex: 0xFF5478),
            hudAccent: ColorRGBA(hex: 0x33EEFF)
        ),
        LevelPalette(
            name: "Amber Scaffolding",
            sky: ColorRGBA(hex: 0x070402),
            girderMain: ColorRGBA(hex: 0xE67E18),
            girderHighlight: ColorRGBA(hex: 0xFFC247),
            ladderColor: ColorRGBA(hex: 0x33D6FF),
            ladderRung: ColorRGBA(hex: 0xFFFFFF),
            hudPrimary: ColorRGBA(hex: 0xFFC247),
            hudAccent: ColorRGBA(hex: 0x33D6FF)
        ),
        LevelPalette(
            name: "Ultraviolet Deck",
            sky: ColorRGBA(hex: 0x05020A),
            girderMain: ColorRGBA(hex: 0x8F38FF),
            girderHighlight: ColorRGBA(hex: 0xCC99FF),
            ladderColor: ColorRGBA(hex: 0x42FF7A),
            ladderRung: ColorRGBA(hex: 0xFFE63B),
            hudPrimary: ColorRGBA(hex: 0xCC99FF),
            hudAccent: ColorRGBA(hex: 0x42FF7A)
        ),
        LevelPalette(
            name: "White-Hot Vault",
            sky: ColorRGBA(hex: 0x05050A),
            girderMain: ColorRGBA(hex: 0x8BA8D6),
            girderHighlight: ColorRGBA(hex: 0xFFFFFF),
            ladderColor: ColorRGBA(hex: 0xFFE033),
            ladderRung: ColorRGBA(hex: 0xFF384D),
            hudPrimary: ColorRGBA(hex: 0xFFFFFF),
            hudAccent: ColorRGBA(hex: 0xFFE033)
        )
    ]
}

public struct LevelConfig: Equatable, Sendable {
    public let level: Int
    public let ladders: [[Int]] // 5 arrays (gap 0..4 between floor f and f+1), columns in 0..<ArenaSpec.cols
    public let monsters: [MonsterKind]
    public let monsterSpeed: Double
    public let startingOxygen: Int
    public let palette: LevelPalette

    // Ladder columns for each gap between floors, on the 30-column field. Every gap has at least two ladders, so every
    // floor can be reached, and ladders in a gap are at least three columns apart.
    public static let ladderTemplates: [[[Int]]] = [
        // Layout 1: Staggered
        [
            [3, 13, 24],
            [8, 19, 27],
            [1, 11, 21],
            [6, 16, 26],
            [3, 12, 23]
        ],
        // Layout 2: Spines and flankers
        [
            [5, 14, 23],
            [2, 9, 19, 27],
            [6, 15, 24],
            [1, 11, 20, 28],
            [4, 14, 25]
        ],
        // Layout 3: Long zig-zag
        [
            [2, 17, 27],
            [8, 22],
            [4, 13, 25],
            [10, 19],
            [2, 15, 27]
        ],
        // Layout 4: Twin shafts
        [
            [7, 22],
            [3, 12, 17, 26],
            [7, 22],
            [1, 10, 19, 28],
            [5, 14, 24]
        ],
        // Layout 5: Gauntlet
        [
            [2, 9, 16, 23, 28],
            [5, 12, 20, 26],
            [1, 8, 15, 22, 28],
            [4, 11, 18, 25],
            [2, 10, 19, 27]
        ],
        // Layout 6: Mirrored wings
        [
            [4, 14, 25],
            [1, 9, 20, 28],
            [6, 15, 23],
            [2, 11, 18, 27],
            [1, 8, 21, 28]
        ]
    ]

    public static func config(forLevel level: Int) -> LevelConfig {
        let lv = max(1, level)
        let template = ladderTemplates[(lv - 1) % ladderTemplates.count]
        let palette = LevelPalette.all[(lv - 1) % LevelPalette.all.count]

        let roster: [MonsterKind]
        switch lv {
        case 1:
            roster = [.red, .red, .red, .red]
        case 2:
            roster = [.red, .red, .red, .red, .green]
        case 3:
            roster = [.red, .red, .red, .green, .green]
        case 4:
            roster = [.red, .red, .red, .green, .green, .blue]
        case 5:
            roster = [.red, .red, .green, .green, .blue, .blue]
        default:
            let extra = min(3, (lv - 5))
            roster = [.red, .red, .green, .green, .blue, .blue] + Array(repeating: MonsterKind.green, count: extra)
        }

        let speed = min(145.0, 68.0 + Double(lv - 1) * 9.5)
        let oxygen = max(1400, 2200 - (lv - 1) * 70)

        return LevelConfig(
            level: lv,
            ladders: template,
            monsters: roster,
            monsterSpeed: speed,
            startingOxygen: oxygen,
            palette: palette
        )
    }
}
