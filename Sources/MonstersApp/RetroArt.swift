import CoreGraphics

/// Authentic 1980 Space Panic / Acornsoft BBC Micro 8-bit pixel-art sprites.
/// Rendered onto nearest-neighbor atlas slots using the crisp Mode 2 / Arcade primary palette.
enum RetroArt {
    private static let palette: [Character: (UInt8, UInt8, UInt8, UInt8)] = [
        ".": (0, 0, 0, 0),
        "K": (12, 12, 16, 255),
        "W": (255, 255, 255, 255),
        "R": (255, 42, 42, 255),
        "r": (175, 24, 24, 255),
        "G": (40, 255, 76, 255),
        "g": (18, 168, 44, 255),
        "Y": (255, 232, 44, 255),
        "y": (195, 148, 22, 255),
        "B": (42, 128, 255, 255),
        "b": (24, 72, 196, 255),
        "C": (44, 246, 255, 255),
        "c": (20, 164, 200, 255),
        "M": (255, 68, 242, 255),
        "m": (178, 32, 178, 255),
        "O": (255, 146, 36, 255),
    ]

    private static func drawPixels(_ ctx: CGContext, rows: [String], canvasW: Int, canvasH: Int) {
        ctx.setAllowsAntialiasing(false)
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none
        let h = rows.count
        let w = rows.first?.count ?? 0
        guard w > 0, h > 0 else { return }
        let cw = CGFloat(canvasW) / CGFloat(w)
        let ch = CGFloat(canvasH) / CGFloat(h)
        for (ry, row) in rows.enumerated() {
            let y = CGFloat(h - 1 - ry) * ch
            for (rx, chCode) in row.enumerated() {
                guard let px = palette[chCode], px.3 > 0 else { continue }
                ctx.setFillColor(CGColor(
                    srgbRed: CGFloat(px.0) / 255.0,
                    green: CGFloat(px.1) / 255.0,
                    blue: CGFloat(px.2) / 255.0,
                    alpha: CGFloat(px.3) / 255.0
                ))
                ctx.fill(CGRect(x: CGFloat(rx) * cw, y: y, width: cw + 0.02, height: ch + 0.02))
            }
        }
    }

    static func register(_ add: Art.Add) {
        // MARK: - 8-Bit Hero (14x16 grid on 56x64px canvas)
        let hIdle = [
            ".....KKKK.....",
            "....KCCCCK....",
            "...KWWYYYYK...",
            "...KWWYYYYK...",
            "....KKKKKK....",
            "..KKRRRRRRK...",
            ".KWWRRRRRRYK..",
            ".KWWRRRRRRYYK.",
            ".KWWBBBBBB..Y.",
            "..KKBBBBBB..Y.",
            "....KBBBBK..Y.",
            "....KBB.BK..Y.",
            "....KBB.BK..Y.",
            "....KYY.YK.YY.",
            "...KYYK.KYY...",
            "...KKKK.KKKK..",
        ]
        // Four-frame walk: contact (near leg forward), passing, contact (far leg forward), passing. The near leg is
        // drawn in the bright colours and the far leg in the dark ones, so the legs visibly swap; the shovel swings
        // against the legs and the body rises a row on the passing frames.
        let walkBody = [
            ".....KKKK.....",
            "....KCCCCK....",
            "...KWWYYYYK...",
            "...KWWYYYYK...",
            "....KKKKKK....",
            "..KKRRRRRRK...",
            ".KWWRRRRRRYK..",
            ".KWWRRRRRR.YY.",
        ]
        let shovelBack = [".KWWBBBBBB.Y..", "..KKBBBBBB.Y.."]
        let shovelMid = [".KWWBBBBBB..Y.", "..KKBBBBBB..Y."]
        let shovelFwd = [".KWWBBBBBB..Y.", "..KKBBBBBB...Y"]
        let contactNearFwd = [
            "....KbbKBBK...",
            "...KbbK.KBBK..",
            "..KbbK...KBBK.",
            ".KyyyK...KYYYK",
            ".KKKKK...KKKKK",
        ]
        let passingFarLifted = [
            "....KbbBBK....",
            "....KbbBBK....",
            "...KbbKBBK....",
            "..KyyyKBBK....",
            "..KKKKKYYYK...",
            "......KKKKK...",
        ]
        func swapNearFar(_ rows: [String]) -> [String] {
            rows.map { String($0.map { c -> Character in
                switch c { case "B": return "b"; case "b": return "B"; case "Y": return "y"; case "y": return "Y"; default: return c }
            }) }
        }
        let blankRow = String(repeating: ".", count: 14)
        let hWalk = [
            [blankRow] + walkBody + shovelBack + contactNearFwd,
            walkBody + shovelMid + passingFarLifted,
            [blankRow] + walkBody + shovelFwd + swapNearFar(contactNearFwd),
            walkBody + shovelMid + swapNearFar(passingFarLifted),
        ]
        let hClimb0 = [
            ".....KKKK.....",
            "....KWWWWK....",
            "...KWWCCWWK...",
            "....KKKKKK....",
            "..YKRRRRRRK...",
            ".KYYRRRRRRRK..",
            ".K.KRWWWWWRKY.",
            "....KRRRRRK...",
            "....KBBBBBK...",
            "...KBBK.KBBK..",
            "...KYYK..KYYK.",
            "...KKKK..KBBK.",
            ".........KYYK.",
            ".........KKKK.",
            "..............",
            "..............",
        ]
        let hClimb1 = [
            ".....KKKK.....",
            "....KWWWWK....",
            "...KWWCCWWK...",
            "....KKKKKK....",
            "...KRRRRRRKY..",
            "..KRRRRRRRYYK.",
            ".YKRWWWWWRK.K.",
            "...KRRRRRK....",
            "...KBBBBBK....",
            "..KBBK.KBBK...",
            "..KYYK..KYYK..",
            "..KBBK..KKKK..",
            "..KYYK........",
            "..KKKK........",
            "..............",
            "..............",
        ]
        let hHit = [
            ".Y..KKKK...Y..",
            "..YKWWWWKY....",
            "...KYYYYK.....",
            "...KRRRRRK....",
            "..KWRRRRRWK...",
            ".KYYKBBBBKYYK.",
            "....KBB.BBK...",
            "...KBB...BBK..",
            "..KYYK...KYYK.",
            "..KKKK...KKKK.",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
        ]
        // 18x16 dig/fill sprites reaching ahead on the right edge
        let hDig0 = [
            "......KKKK........",
            ".....KCCCCK.......",
            "....KWWYYYYK......",
            "....KWWYYYYK......",
            ".....KKKKKK.......",
            "..KKKRRRRRRK......",
            ".KWWWRRRRRRYY.....",
            ".KWWWRRRRRR..YY...",
            ".KWWWBBBBBB....Y..",
            "..KKKBBBBBB....OO.",
            ".....KBBBBK....OO.",
            "....KBB..BBK...OO.",
            "...KBB....BBK..OO.",
            "...KYY....KYY..YY.",
            "...KKK....KKK..OO.",
            "..............OOOO",
        ]
        let hDig1 = [
            "......KKKK........",
            ".....KCCCCK.......",
            "....KWWYYYYK......",
            "....KWWYYYYK......",
            ".....KKKKKK.......",
            "...KKRRRRRRK......",
            "..KWWRRRRRRY......",
            "..KWWRRRRRRYY.....",
            "..KWWBBBBBB..YY...",
            "...KKBBBBBB....Y..",
            ".....KBBBBK....OO.",
            "....KBB..BBK...OO.",
            "...KYY....KBB..OY.",
            "...KKK....KYY.OOOO",
            "..........KKK.YYYY",
            "..............OOOO",
        ]
        let hFill0 = hDig0.map { $0.replacingOccurrences(of: "O", with: "C") }
        let hFill1 = hDig1.map { $0.replacingOccurrences(of: "O", with: "C") }

        add("retroHeroIdle", 56, 64, nil) { ctx in drawPixels(ctx, rows: hIdle, canvasW: 56, canvasH: 64) }
        for (i, rows) in hWalk.enumerated() {
            add("retroHeroWalk\(i)", 56, 64, nil) { ctx in drawPixels(ctx, rows: rows, canvasW: 56, canvasH: 64) }
        }
        add("retroHeroClimb0", 56, 64, nil) { ctx in drawPixels(ctx, rows: hClimb0, canvasW: 56, canvasH: 64) }
        add("retroHeroClimb1", 56, 64, nil) { ctx in drawPixels(ctx, rows: hClimb1, canvasW: 56, canvasH: 64) }
        add("retroHeroHit", 56, 64, nil) { ctx in drawPixels(ctx, rows: hHit, canvasW: 56, canvasH: 64) }
        add("retroHeroDig0", 72, 64, nil) { ctx in drawPixels(ctx, rows: hDig0, canvasW: 72, canvasH: 64) }
        add("retroHeroDig1", 72, 64, nil) { ctx in drawPixels(ctx, rows: hDig1, canvasW: 72, canvasH: 64) }
        add("retroHeroFill0", 72, 64, nil) { ctx in drawPixels(ctx, rows: hFill0, canvasW: 72, canvasH: 64) }
        add("retroHeroFill1", 72, 64, nil) { ctx in drawPixels(ctx, rows: hFill1, canvasW: 72, canvasH: 64) }

        // MARK: - 8-Bit Alien Monsters (16x15 grid on 64x60px canvas)
        func monsterSheet(body: Character, shade: Character, horn: Character, eye: Character, tag: String) {
            let m0 = [
                "..H..........H..",
                "...H..KKKK..H...",
                "...HKKBBBBKKH...",
                "..KBBBBBBBBBBK..",
                ".KBBBBBBBBBBBBK.",
                ".KBBEEBBBBEEBBK.",
                ".KBBKYBBBBKYBBK.",
                ".KBBBBBBBBBBBBK.",
                ".KBBWWWWWWWWBBK.",
                ".KBBKWKWKWKWBBK.",
                "..KKBBBBBBBBKK..",
                "...KBBK..KBBK...",
                "..KBBK....KBBK..",
                "..KKK......KKK..",
                "................",
            ]
            let m1 = [
                "..H..........H..",
                "...H..KKKK..H...",
                "...HKKBBBBKKH...",
                "..KBBBBBBBBBBK..",
                ".KBBBBBBBBBBBBK.",
                ".KBBEEBBBBEEBBK.",
                ".KBBKYBBBBKYBBK.",
                ".KBBBBBBBBBBBBK.",
                ".KBBWWWWWWWWBBK.",
                ".KBBKWKWKWKWBBK.",
                "..KKBBBBBBBBKK..",
                "....KBBKKBBK....",
                "...KBBK..KBBK...",
                "...KKK....KKK...",
                "................",
            ]
            // Stuck in a hole: the legs kick in the gap.
            func trapped(_ legs: [String]) -> [String] {
                [
                    ".H...H....H...H.",
                    ".K...KKKKKK...K.",
                    ".KBKBBBBBBBBKBK.",
                    "..KKBBEEBBEEBKK.",
                    "...KBBKYBBKYBBK.",
                    "...KBBBBBBBBBBK.",
                    "...KBBWWWWWWBBK.",
                    "...KBBKWKWKWBBK.",
                    "....KKBBBBBBKK..",
                ] + legs
            }
            let trapped0 = trapped([
                ".....KKKKKKK....",
                "....KBBKKBBK....",
                "....KBBK.KBBK...",
                "...KBBK..KBBK...",
                "...KKK....KKK...",
                "................",
            ])
            let trapped1 = trapped([
                ".....KKKKKKK....",
                ".....KBBKKBBK...",
                "....KBBK.KBBK...",
                "....KBBK..KBBK..",
                "....KKK....KKK..",
                "................",
            ])
            let fall = [
                ".....KKKKKK.....",
                "...KKBBBBBBKK...",
                "..KBBKWKWKWBBK..",
                "..KBBWWWWWWBBK..",
                "..KBBBBBBBBBBK..",
                ".KBBEEBBBBEEBBK.",
                ".KBBKYBBBBKYBBK.",
                "..KBBBBBBBBBBK..",
                ".H.KKBBBBBBKK.H.",
                "H...KBB..BBK...H",
                "....KKK..KKK....",
                "................",
                "................",
                "................",
                "................",
            ]
            let stun = [
                "................",
                "..H..........H..",
                "...H..KKKK..H...",
                "...HKKBBBBKKH...",
                "..KBBEEBBBBEEBK.",
                ".KBBBKYBBBBKYBBK",
                ".KBBBBBBBBBBBBBK",
                ".KBBBWWWWWWWWBBK",
                ".KBBBSSSSSSSSBBK",
                "..KKKBBBBBBBBKK.",
                "...KBBK....KBBK.",
                "...KKK......KKK.",
                "................",
                "................",
                "................",
            ]
            func map(_ rows: [String]) -> [String] {
                rows.map { r in
                    String(r.map { ch -> Character in
                        switch ch {
                        case "B": return body
                        case "S": return shade
                        case "H": return horn
                        case "E": return eye
                        default: return ch
                        }
                    })
                }
            }
            add("\(tag)0", 64, 60, nil) { ctx in drawPixels(ctx, rows: map(m0), canvasW: 64, canvasH: 60) }
            add("\(tag)1", 64, 60, nil) { ctx in drawPixels(ctx, rows: map(m1), canvasW: 64, canvasH: 60) }
            add("\(tag)Trapped0", 64, 60, nil) { ctx in drawPixels(ctx, rows: map(trapped0), canvasW: 64, canvasH: 60) }
            add("\(tag)Trapped1", 64, 60, nil) { ctx in drawPixels(ctx, rows: map(trapped1), canvasW: 64, canvasH: 60) }
            add("\(tag)Fall", 64, 60, nil) { ctx in drawPixels(ctx, rows: map(fall), canvasW: 64, canvasH: 60) }
            add("\(tag)Stun", 64, 60, nil) { ctx in drawPixels(ctx, rows: map(stun), canvasW: 64, canvasH: 60) }
        }

        monsterSheet(body: "R", shade: "r", horn: "Y", eye: "Y", tag: "retroRed")
        monsterSheet(body: "G", shade: "g", horn: "M", eye: "Y", tag: "retroGreen")
        monsterSheet(body: "B", shade: "b", horn: "W", eye: "R", tag: "retroBlue")

        // MARK: - 8-Bit Girders, Bedrock & Ladders
        let girderRows = [
            "WWWWWWWWWWWWWWWWWW",
            "WW.WW...WW...WW.WW",
            "W...WW..WW..WW...W",
            "W....WW.WW.WW....W",
            "W.....WWWWWW.....W",
            "W....WW.WW.WW....W",
            "WWWWWWWWWWWWWWWWWW",
        ]
        add("retroGirderTile", 72, 28, nil) { ctx in drawPixels(ctx, rows: girderRows, canvasW: 72, canvasH: 28) }

        let cutL = [
            "WWWWWW............",
            "W..WW.............",
            "W...W.............",
            "W..WW.............",
            "W...W.............",
            "W..WW.............",
            "WWWWWW............",
        ]
        let cutR = [
            "............WWWWWW",
            ".............WW..W",
            ".............W...W",
            ".............WW..W",
            ".............W...W",
            ".............WW..W",
            "............WWWWWW",
        ]
        add("retroGirderCutL", 36, 28, nil) { ctx in
            let half = cutL.map { String($0.prefix(9)) }
            drawPixels(ctx, rows: half, canvasW: 36, canvasH: 28)
        }
        add("retroGirderCutR", 36, 28, nil) { ctx in
            let half = cutR.map { String($0.suffix(9)) }
            drawPixels(ctx, rows: half, canvasW: 36, canvasH: 28)
        }

        let bedrockRows = [
            "YYYYKKKYYYYKKKYYYY",
            "YYYKKKYYYYKKKYYYYK",
            "YYKKKYYYYKKKYYYYKK",
            "YKKKYYYYKKKYYYYKKK",
            "KKKYYYYKKKYYYYKKKY",
            "KKYYYYKKKYYYYKKKYY",
            "YYYYKKKYYYYKKKYYYY",
        ]
        add("retroBedrockTile", 72, 28, nil) { ctx in drawPixels(ctx, rows: bedrockRows, canvasW: 72, canvasH: 28) }

        let ladderRows = [
            "..W........W..",
            "..WWWWWWWWWW..",
            "..W........W..",
            "..W........W..",
            "..WWWWWWWWWW..",
            "..W........W..",
            "..W........W..",
            "..WWWWWWWWWW..",
            "..W........W..",
            "..W........W..",
            "..WWWWWWWWWW..",
            "..W........W..",
        ]
        add("retroLadderSeg", 56, 48, nil) { ctx in drawPixels(ctx, rows: ladderRows, canvasW: 56, canvasH: 48) }

        let stunStarRows = [
            ".Y....Y....Y.",
            "YYY..YYY..YYY",
            ".Y....Y....Y.",
        ]
        add("retroStunStars", 52, 12, nil) { ctx in drawPixels(ctx, rows: stunStarRows, canvasW: 52, canvasH: 12) }
    }
}
