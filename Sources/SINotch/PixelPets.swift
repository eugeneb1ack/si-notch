import SINotchCore
import Foundation

/// Left half of each 20-cell portrait, with a one-cell transparent border.
/// The Retina pass adds highlights, finer expressions and moving hands.
enum PixelPets {
    private static let portraits: [CompanionStyle: [String]] = [
        .fox: [
            ".DD......", ".DFD.....", ".DMPD.DDD", ".DMPFFHHH",
            ".DF#FFFFF", ".DFFFFFFF", "DFFFFFMMF", "DFFFFFMMM",
            "DMMMPMMMM", ".DMMMMMME", "..DMMMMMM", "...DDMMMM",
            "....DFFMM", "...DFFFMM", "...DSFFFF", "....DBBBD", "....DDD.."
        ],
        .frog: [
            ".........", "...DDD...", "..DH##D..", ".DH####DD",
            ".DH######", ".D#######", ".D#######", "DH#######",
            "D##PP####", "D#CCCCCCC", ".DCCCCCCC", "..DSS####",
            ".D##D#HCC", "DH###D#CC", "D##SS#DCC", ".DDSS##DD", "..DHHHD.."
        ],
        .penguin: [
            ".........", ".......DD", ".....DD##", "...DDHH##",
            "..DHH#SSS", "..D#SMMMS", ".D#SMMMMM", ".D#SMMMMM",
            ".D#MMPMMM", ".D#MMMMMF", ".DSMMMMMM", "D#DSMMMMM",
            "D#DSMMMMM", "DSDSMMMMM", ".DDSMMMMM", "...DDSSSS", "..DFFFFD."
        ],
        .owl: [
            ".D.......", ".DBD.....", ".DFFDDDDD", ".DBFFFHHF",
            "..DBBFFBB", ".DBMMMMMM", ".DMMMMMMM", ".DMMMMMMM",
            ".DBMMMMMM", ".DBFMMMBB", "..DBFFFMB", ".D#DBMMMM",
            ".D##DBMFM", ".DS#DBMMM", "..DSDBMFM", "...DDBBBB", "....FFF.."
        ],
        .octopus: [
            ".........", ".......DD", ".....DDHH", "...DDHH##",
            "..DHHT###", ".DHH#####", ".DH######", ".DH######",
            ".D#PP####", ".D#######", "..DS#####", ".DDSS####",
            "D##DSD###", "DH#D.D#SD", ".DD.DH#D.", "....D#SD.", ".....DD.."
        ],
        .dragon: [
            "...D.....", "..DMD....", "..DMD..DD", ".D#DMDD##",
            ".D##DHH##", "..D######", "..D######", ".DH######",
            ".D##P#HCC", ".D###CCCE", "..D#SCCCC", ".D.D#SCCC",
            "D#DD##DMM", "DPSD##DMM", "DSSDS#DMM", ".DDDSS###", "....DMMMD"
        ]
    ]

    static func frame(style: CompanionStyle, status: AgentStatus, phase: Int, jump: Int,
                      blink: Bool, happy: Bool, sparkle: Bool, detailed: Bool) -> PixelCompanion {
        let scale = detailed ? 2 : 1
        var sprite = PixelCompanion(dimension: 20 * scale, style: style)
        let active = status == .working || sparkle
        let wave = (active && phase >= 2) || blink
        let lift = jump * (style == .frog ? scale : 1)
        for (i, row) in (portraits[style] ?? []).enumerated() {
            for (j, pixel) in row.enumerated() where pixel != "." {
                for x in [j + 1, 18 - j] {
                    let moves: Bool
                    switch style {
                    case .fox: moves = i < 4 && x > 10
                    case .frog: moves = i <= 3
                    case .penguin, .dragon: moves = i >= 11 && (x < 4 || x > 15)
                    case .octopus: moves = i >= 12 && (x < 5 || x > 14)
                    case .owl: moves = i < 3 && x < 6
                    default: moves = false
                    }
                    let y = (i + 1) * scale + lift + (moves && wave ? 1 : 0)
                    sprite.block(pixel, x: x * scale, y: y, scale: scale)
                }
            }
        }
        if style == .fox {
            let tail = wave ? "...MM\n..MMM\n..MFF\n..FFS\n.FFSS\nFFSS." : "..MMM\n..MMF\n..MFF\n..FFS\n.FFSS\nFFSS."
            for (i, row) in tail.split(separator: "\n").enumerated() {
                for (j, pixel) in row.enumerated() where pixel != "." {
                    sprite.block(pixel, x: (14 + j) * scale, y: (11 + i) * scale + lift, scale: scale)
                }
            }
        }
        for x in [6, 12] {
            let y = (style == .frog ? 5 : 7) * scale + lift
            let eye: String
            if happy { eye = detailed ? ".EE.\nE..E" : "EE\nEE" }
            else if blink || status == .ended { eye = detailed ? "EEEE" : "EE" }
            else if status == .failed { eye = detailed ? "E..E\n.EE.\n.EE.\nE..E" : "E.\n.E" }
            else { eye = detailed ? ".EE.\nETEE\nEEEE\n.EE." : "EE\nEE" }
            sprite.stamp(eye, x: x * scale, y: y + ((blink || status == .ended) && !happy ? 1 : 0))
        }
        if detailed {
            switch style {
            case .fox:
                sprite.stamp("FFF\n.FF\n..F", x: 6, y: 10 + lift)
                sprite.stamp("FFF\nFF.\nF..", x: 31, y: 10 + lift)
                sprite.stamp("LLLSSLLLLSSLLL\nSLLLLLLSSLLLLS\n..SSSSSSSSSS..", x: 13, y: 24 + lift)
                sprite.stamp("HHHH..HHHH\n.HH....HH.", x: 15, y: 10 + lift)
                sprite.stamp("EE..EE\n.EEEE.", x: 17, y: 18 + lift)
            case .penguin:
                sprite.stamp("LLS\nLLS\nHHS\nLLS\nSSS", x: 25 + (wave ? 1 : 0), y: 26 + lift)
                sprite.stamp("...HHH\n..HHHH\nHHHH..", x: 16, y: 3 + lift)
                sprite.stamp("LLSSLLSSLLSSLLSSLL\nSSLLSSLLSSLLSSLLSS", x: 11, y: 24 + lift)
            case .owl:
                for x in [9, 21] {
                    sprite.stamp("..BBBBBB..\n.BTTTTTTB.\nBT......TB\nB........B\nB........B\nB........B\nB........B\nBT......TB\n.BMMMMMMB.\n..BBBBBB..", x: x, y: 11 + lift)
                }
                sprite.stamp("HHH....HHH\n..HH..HH..", x: 15, y: 10 + lift)
                sprite.stamp("FFF\n.F.", x: 18, y: 21 + lift)
            case .frog:
                sprite.stamp("..DD..\n.DH#D.\nDHH##D\n.DS#D.\n..DD..", x: 25, y: 3 + lift + (wave ? 1 : 0))
                sprite.stamp("D..D", x: 18, y: 16 + lift)
                sprite.stamp("HHH..HH\n.H.....", x: 9, y: 7 + lift)
            case .octopus:
                sprite.stamp(".DDD...DDD.\nDHH#DDD##HD\nD##SLLLS##D\n.DDSDDDSDD.", x: 21, y: 6 + lift + (wave ? 1 : 0))
                sprite.stamp("T..TTT\n..TT..", x: 11, y: 9 + lift)
                sprite.stamp("PP..PP", x: 17, y: 27 + lift)
            case .dragon:
                sprite.stamp("F..F\n.FF.", x: 18, y: 8 + lift)
                sprite.stamp("FF..FF\n.FFFF.", x: 17, y: 27 + lift)
                sprite.stamp(".MM..MM..MM.\n..M..MM..M..", x: 14, y: 5 + lift)
                if happy { sprite.stamp(".M.\nMFM\n.F.", x: 32, y: 18 + lift) }
            default: break
            }
        }
        let mouth: String
        switch style {
        case .penguin, .owl: mouth = detailed ? "FFFFFF\n.FFFF.\n..BB.." : "FF"
        case .octopus: mouth = detailed ? ".EEEE.\nEEMMEE\n.EEEE." : "EE"
        case .dragon: mouth = detailed ? "E....E\n.EEEE.\n.T..T." : "EE"
        default: mouth = detailed ? "E....E\n.EEEE." : "EE"
        }
        let expression = status == .failed ? (detailed ? ".EEEE.\nE....E" : "EE") : mouth
        sprite.stamp(expression, x: detailed ? 17 : 9, y: 10 * scale + lift)
        if status == .working {
            if detailed {
                sprite.stampKeyboard()
                sprite.stampTypingHands(style: style, phase: phase, jump: 0)
            } else {
                sprite.stamp("KKKKKKKKKKKK\nKWWKWWKWWKWK", x: 4, y: 17)
                sprite.stamp("HHH\n###", x: 5, y: 14 + phase % 2)
                sprite.stamp("HHH\n###", x: 12, y: 15 - phase % 2)
            }
        }
        if sparkle {
            sprite.stamp(wave ? "H.H\n.H.\nH.H" : ".T.\nTTT\n.T.", x: 20 * scale - 4, y: 1)
        }
        if status == .waiting || status == .approval {
            sprite.stamp(status == .approval ? ".P.\n.P.\n.P.\n...\n.P." : "MMM\n..M\n.M.\n...\n.M.",
                         x: 20 * scale - 4, y: 1)
        }
        return sprite
    }
}
