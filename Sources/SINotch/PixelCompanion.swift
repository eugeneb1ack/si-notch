import Foundation
import SINotchCore

/// Paws cycle twice per tail sweep. A greeting lifts the whole silhouette once
/// and settles on its own clock, independent of the current typing pose.
struct PixelMotion: Hashable {
    static let settleAfter = 0.36
    let phase: Int
    let greeting: Bool
    let sparkle: Bool
    let jump: Int
    let blink: Bool
    var wave: Bool { (2...5).contains(phase) }
    var sway: Int { [0, 0, 1, 1, 0, 0, -1, -1][phase] }

    init(status: AgentStatus, time: TimeInterval, stateAge: TimeInterval,
         greetingAge: TimeInterval?, reduceMotion: Bool) {
        let time = time.isFinite ? max(0, time) : 0
        phase = reduceMotion ? 0 : Int(time.truncatingRemainder(dividingBy: 8.0 / 6) * 6) % 8
        greeting = greetingAge.map { (0..<0.8).contains($0) } ?? false
        let celebrating = status == .completed && (0..<0.7).contains(stateAge)
        sparkle = !reduceMotion && (greeting || celebrating)
        let lifting = greetingAge.map { (0..<Self.settleAfter).contains($0) } ?? false
        jump = !reduceMotion && (lifting || (celebrating && stateAge < Self.settleAfter)) ? -1 : 0
        blink = !reduceMotion && CompanionTimelineSchedule.blinks(status)
            && time.truncatingRemainder(dividingBy: 5.6) > 5.43
    }
}

/// ASCII-authored sprites. Each character is one pixel; animation changes cells
/// without scaling or rotating the artwork.
struct PixelCompanion: Hashable {
    static let side = 20
    let dimension: Int
    let style: CompanionStyle?
    private(set) var cells: [Character]

    init(dimension: Int = Self.side, style: CompanionStyle? = nil) {
        self.style = style
        self.dimension = dimension
        cells = Array(repeating: Character("."), count: dimension * dimension)
    }

    subscript(x: Int, y: Int) -> Character {
        get { cells[y * dimension + x] }
        set { cells[y * dimension + x] = newValue }
    }

    mutating func stamp(_ art: String, x: Int, y: Int) {
        for (dy, row) in art.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            for (dx, pixel) in row.enumerated() where pixel != "." {
                let px = x + dx, py = y + dy
                guard (0..<dimension).contains(px), (0..<dimension).contains(py) else { continue }
                cells[py * dimension + px] = pixel
            }
        }
    }

    mutating func stampKeyboard() {
        stamp("""
        DKKKKKKKKKKKKKKKKKKKKKKKKKKD
        DKWWKWWKWWKWWKWWKWWKWWKWWKKD
        DKKKKKKKKKKKKKKKKKKKKKKKKKKD
        DDDDDDDDDDDDDDDDDDDDDDDDDDDD
        """, x: 6, y: 34)
    }

    mutating func stampTypingHands(style: CompanionStyle, phase: Int, jump: Int) {
        // Shoulders stay attached while the wrists move in an arc over the key bed.
        let hand: String
        switch style {
        case .cat: hand = "..DDD....\n.DHH#D...\nDH###SD..\nDH##MMMD.\nD##MTMMMD\n.SDMMFMMD\n..DDDDDD."
        case .robot: hand = ".DDD.....\nDTTCD....\nDTC#SDD..\n.SDDTTTD.\n..DTCC#SD\n..DH#S#SD\n...DDDDD."
        case .sprout: hand = ".DD......\n.DHD.....\n.DH#D....\n..DH#D...\n..DHS#D..\n...D#S#D.\n....DDDD."
        case .ghost: hand = ".........\n..DD.....\n.DCCD....\nDCMMCD...\nDCCCCCD..\n.DCCCCCD.\n..DDDDD.."
        case .fox: hand = ".AAA.....\nAYJJA....\nAJJJJA...\n.ARJJAAA.\n.AAABBBBA\n..ABTMTMA\n...AAAAA."
        case .frog: hand = ".........\n..DD.....\n.DH#D....\n.DH##D...\n.D####DD.\nD##D##D#D\n.D..D..D."
        case .penguin: hand = "AA.......\nAIA......\nAI#AA....\n.AI##AA..\n..A###UA.\n...AUUUUA\n....AAAA."
        case .owl: hand = ".BBB.....\n.BMFB....\nBFFFFB...\n.BMFFFB..\n.BFFMFFB.\n..BFBFBFB\n...B.B.B."
        case .octopus: hand = "..AAA....\n.AHH#A...\nAH###A...\nA###AA...\nAO###AAA.\n.AOO#PP#A\n..AAAAAA."
        case .dragon: hand = "..DDD....\n.DH##D...\n.DH###D..\n.D#####D.\nD#######D\nD#MT#MTSD\n.DM.DM.D."
        }
        let right = hand.split(separator: "\n").map { String($0.reversed()) }.joined(separator: "\n")
        let offsets = [(0, 1), (1, 0), (1, -1), (0, 0)]
        let left = offsets[phase % 4], other = offsets[(phase + 2) % 4]
        let base = 27 + jump
        stamp(hand, x: 7 + left.0, y: base + left.1)
        stamp(right, x: 24 - other.0, y: base + other.1)
    }

    static func frame(style: CompanionStyle, status: AgentStatus, time: TimeInterval,
                      stateAge: TimeInterval = 1, greetingAge: TimeInterval? = nil,
                      reduceMotion: Bool = false, detailed: Bool = true) -> PixelCompanion {
        let motion = PixelMotion(status: status, time: time, stateAge: stateAge,
                                 greetingAge: greetingAge, reduceMotion: reduceMotion)
        return frame(style: style, status: status, motion: motion, detailed: detailed)
    }

    static func frame(style: CompanionStyle, status: AgentStatus, motion: PixelMotion, detailed: Bool) -> PixelCompanion {
        if detailed { return PixelFriends.frame(style: style, status: status, motion: motion) }

        let phase = motion.phase, jump = motion.jump, blink = motion.blink
        let working = status == .working, greeting = motion.greeting
        let leftDown = phase % 4 < 2
        var sprite = PixelCompanion(style: style)
        var eyeX = 6, eyeY = 8 + jump, eyeDistance = 6
        switch style {
        case .fox, .frog, .penguin, .owl, .octopus, .dragon:
            return PixelPets.frame(style: style, status: status, motion: motion, detailed: false)
        case .cat:
            sprite.stamp("""
            ##..........##
            #H#........#H#
            #HH########HH#
            .############.
            .#HH#########.
            ##############
            ##############
            ##############
            .S##########S.
            ..SS######SS..
            ...##HH##S#...
            ...##HH##S#...
            ...##SSSS##...
            """, x: 3, y: 3 + jump)
            let tails = [".##\n..#\n..#\n.##\n##.", "..#\n..#\n.##\n##.\n#..",
                         "##.\n.##\n..#\n..#\n###", ".##\n..#\n..#\n.##\n##."]
            sprite.stamp(tails[working ? phase / 2 : 0], x: 16, y: 10 + jump)
            if working {
                sprite.stamp("KKKKKKKKKKKK\nKWWKWWKWWKWK", x: 4, y: 17)
                sprite.stamp("HHH", x: 6, y: leftDown ? 16 : 15)
                sprite.stamp("HHH", x: 11, y: leftDown ? 15 : 16)
                sprite.stamp("H", x: leftDown ? 7 : 12, y: 17)
            } else {
                sprite.stamp("#SM..MS#\nSMMSSMMS\n#SS..SS#\n.MM..MM.", x: 6, y: 14 + jump)
            }
        case .robot:
            sprite.stamp(working && motion.wave ? "HH" : "##", x: 9, y: 2 + jump)
            sprite.stamp("SS\nSS", x: 9, y: 3 + jump)
            sprite.stamp("""
            ...TTTTTT...
            .TTTTTTTTTC.
            TTEEEEEEEEC#
            TEEEEEEEEEEC
            TEEEEEEEEEEC
            CEEEEEEEEEEC
            .CEEEEEEEEC.
            ..CCCCCCCC..
            ...D####D...
            ..TC#TT#CT..
            ..CC####CC..
            """, x: 4, y: 5 + jump)
            if !working { sprite.stamp("HHH..HHH", x: 6, y: 16 + jump) }
            eyeX = 7; eyeDistance = 4
            sprite.stamp("#\nH\nS", x: 3, y: eyeY)
            sprite.stamp("#\nH\nS", x: 16, y: eyeY)
        case .sprout:
            let sway = working && motion.wave ? 1 : 0
            sprite.stamp("""
            .HHH....HHH.
            H###H..H###H
            .S########S.
            ..SS####SS..
            .....##.....
            .....SS.....
            """, x: 4 + sway, y: 2 + jump)
            sprite.stamp("##", x: 9, y: 8 + jump)
            sprite.stamp("""
            HHHHHHHHHHHHHH
            ##############
            .#H#########S.
            .#H#########S.
            ..##########..
            ..##########..
            ...########...
            ...SSSSSSSS...
            """, x: 3, y: 9 + jump)
            eyeX = 7; eyeY = 11 + jump; eyeDistance = 4
            if working { sprite.stamp("H", x: motion.wave ? 2 : 17, y: leftDown ? 6 : 5) }
        case .ghost:
            sprite.stamp("""
            ....######....
            ..##HH######..
            .############.
            ##############
            ##############
            ##############
            ##############
            ##H###########
            ##H###########
            .############.
            .S##########S.
            """, x: 3, y: 4 + jump)
            sprite.stamp(working && motion.wave ? ".###..###.\n..#....#.." : "###.##.###\n.#......#.", x: 5, y: 15 + jump)
            eyeX = 6; eyeDistance = 6
        }
        // Robot eyes light up in its dark display; the other faces use dark ink.
        let ink = style == .robot ? "H" : "E"
        let happy = status == .completed || greeting
        let eyes: String
        if happy { eyes = ".\(ink).\n\(ink).\(ink)" }
        else if blink || status == .ended { eyes = "..\n\(ink)\(ink)" }
        else { eyes = "\(ink)\(ink)\n\(ink)\(ink)" }
        sprite.stamp(eyes, x: eyeX - (happy ? 1 : 0), y: eyeY)
        sprite.stamp(eyes, x: eyeX + eyeDistance, y: eyeY)
        // Every face is centered between columns 9 and 10. Even-width mouths
        // avoid the off-center expression of a three-pixel mouth on this grid.
        let mouthY = style == .robot ? eyeY + 2 : eyeY + 3
        if style == .robot {
            sprite.stamp(status == .failed ? "HHHH" : ".HH.", x: 8, y: mouthY)
        } else if style == .cat {
            sprite.stamp(".MMMMMM.\nMMMMMMMM\n.MMMMMM.", x: 6, y: eyeY + 2)
            sprite.stamp("PP", x: 9, y: eyeY + 2)
            sprite.stamp(status == .failed ? ".EE.\nE..E" : "E..E\n.EE.", x: 8, y: eyeY + 3)
        } else if status == .failed {
            sprite.stamp(".EE.\nE..E", x: 8, y: mouthY)
        } else if status == .waiting || status == .approval {
            sprite.stamp("EE\nEE", x: 9, y: mouthY)
        } else {
            sprite.stamp("E..E\n.EE.", x: 8, y: mouthY)
        }
        if style != .cat && working {
            sprite.stamp("KKKKKKKKKKKK\nKWWKWWKWWKWK", x: 4, y: 17)
            let hand: String
            switch style {
            case .robot: hand = "HHH\nHKH"
            case .sprout: hand = "H#S\n.#."
            case .ghost: hand = ".C.\nCCC"
            case .cat, .fox, .frog, .penguin, .owl, .octopus, .dragon: hand = "HHH"
            }
            sprite.stamp(hand, x: 5, y: 15 + jump - (leftDown ? 1 : 0))
            sprite.stamp(hand.split(separator: "\n").map { String($0.reversed()) }.joined(separator: "\n"),
                         x: 12, y: 15 + jump - (!leftDown ? 1 : 0))
        }
        if motion.sparkle {
            sprite.stamp(jump < 0 ? ".H.\nHHH\n.H." : "H.H\n.H.\nH.H", x: 16, y: 1)
        }
        if status == .approval { sprite.stamp("H\nH\n.\nH", x: 18, y: 2) }
        return sprite
    }
}

/// The same integer pixel grid on Retina, non-Retina, and fractional-sized previews.
struct PixelCompanionLayout {
    let cell: Double
    let originX: Double
    let originY: Double

    init(width: Double, height: Double, displayScale: Double, side: Int = PixelCompanion.side) {
        let scale = displayScale.isFinite && displayScale > 0 ? displayScale : 1
        let side = Double(side)
        cell = max(1, floor(min(width, height) * scale / side)) / scale
        originX = floor((width - side * cell) * scale / 2) / scale
        originY = floor((height - side * cell) * scale / 2) / scale
    }
}
