import Foundation
import SINotchCore

/// Native 40-cell silhouettes. Only the left half is stored, with asymmetrical
/// accessories, expressions and animated limbs layered on top.
enum PixelPets {
    private static let halves: [CompanionStyle: String] = [
        .fox: """
        ....................
        ...AA...............
        ...AAA..............
        ...AAAAA............
        ...ABJJJAA..........
        ...ARJTTJJA.........
        ...ARJTMPJJAAAA.....
        ...ARJTMPPJJJJJAAAAA
        ...ARJTMPPPJJJJJJJJJ
        ...ARJMTMPPJJJJJJJJJ
        ...ARJJMTMJJJJJJJJJJ
        ...ARJJJJJJJJJJJJJJJ
        ...ARJJJJJYYJJJJJJJJ
        ...AJJJJJJYMJJJJJJJJ
        ..ARJJJJJJJJJJJJJJJJ
        ..AJJJJJJJJJJJJJJJJJ
        .AAJJJJJJJJJJJJJJJJT
        ..ATTTTJJJJJJJJJJJTT
        .ATTTTTTTJJJJJJJJTTT
        .ATTTTTTTTTJJJJTTTTT
        ..AMMTTTTTTTJJTTTTTT
        ...AAMMTTTTTTTTTTTTT
        ......AAMMMTTTTTTTTT
        ........AAMMMTTTTTTT
        ..........AAMMMTTTTT
        ..........ARRAAAAAAA
        .........ARJJTTTTTTT
        ..........ARJTTTTTTT
        .........ARJJJMTTTTT
        .........ARJJJMMTTTT
        .........ARJJJMMTTTT
        ..........ARJJJMMTTT
        ..........ARRAJJMMMM
        ..........AABBBBAAAA
        ..........ABBBBBA...
        ..........AMMMTMA...
        ...........AAAAA....
        """,
        .octopus: """
        ....................
        ...............AAAAA
        ............AAAPPPPP
        ..........AAPPPPPPPP
        .........AAPPCCHH###
        ........APPCTTTHH###
        .......APPTTTHHH####
        .......APTTTHH######
        ......APTTTHH#######
        ......APHHHH########
        .....APHHH##########
        .....APHH###########
        .....APHH###########
        .....APH############
        .....AP#############
        .....AO#############
        .....AO#############
        .....AZO############
        ......AO##OOO#######
        ......AZ##PPP#######
        .......AO#PPP#######
        .......AZO##########
        ........AZOO########
        .........AZOOO######
        ..AAA....AO##OOOOOO#
        .APH#A..AO##########
        .A##OAAAO###########
        .AOZAOO#####O#######
        .AOO#####A##O##O####
        ..AZ###AA##A##OA###A
        ...AAAAO##AA##AAO##A
        ..AAAAO#OA.A##A.A##A
        ..APO##OA.A##OA.A##A
        ..AOOOOA..A##A.AO##A
        ...AAAA.AAH#OA.A##OA
        ........AP#OA.AH##A.
        ........AAAA..APOA..
        .............AAA....
        """,
        .penguin: """
        ....................
        ...............AAAAA
        ............AAAIIIII
        ..........AAII######
        .........AIHHIII####
        ........AIHHI#######
        .......AIHHI########
        .......AII####UUUUUU
        ......AI###UUUMMMMUU
        ......AI##UUMTTTTTMU
        .....AI##UMTTTTTTTTM
        .....A##UMTTTTTTTTTT
        .....A##UMTTTTTTTTTT
        .....A##MTTTTTTTTTTT
        .....A#UMTTTTTTTTTTT
        .....A#UMTTTTTTTTTTT
        .....A#UMTTTTTTTTTTT
        .....AUUMTTTTTTTTTTT
        .....AUUMTTTTTTTTTAA
        .....AUUMTTTTTTTAAYY
        .....AUUMMTPPPTTAYYY
        .....AUUUMTPPPTTTAJJ
        ....A#UUUUMMTTTTTTAA
        ...AI#UUUUUUMMMTTTTT
        ..AI##UAMTTTTMMMMMMM
        .AI##UAMTTTTTTTTTTTT
        .AI#UUAMTTTTTTTTTTTT
        .A##UUAMTTTTTTTTTTTT
        .A#UUAAMTTTTTTTTTTTT
        .AUUAAAMMTTTTTTTTTTT
        ..AA..AUMMTTTTTTTTTT
        .......AUMMMTTTTTTTT
        .......AAUMMMMMMMMMM
        ........AAAUAUUUUUUU
        .......AAAYYYAAAAAAA
        ......AYYYYYJJA.....
        ......AJJJJJJJA.....
        .......AAAAAAA......
        """,
        .frog: """
        ....................
        ......AAAAAA........
        .....AHHHHHHA.......
        ....AHH####HHA......
        ...AHH#######HA.....
        ...AH#MMMMMM##AAAAAA
        ..AH#MTTTTTTM#######
        ..AHMTTTTTTTTM######
        ..AHMTTTTTTTTM######
        ..AHMTTTTTTTTM######
        ..A#MTTTTTTTTM######
        ..A##MTTTTTTM#######
        ..A###MMMMMM########
        .AH#################
        .A######PPP######D##
        .AS####PPPP#########
        .AS####PPPP#########
        .ASS###########A####
        ..AS###########AAAAA
        ...AASS#############
        .....AAASS##########
        .......AAASS########
        ......AH##AASSSSSSSS
        ....AAH###ASMMMMMMMM
        ...AH#####AMTTTTTTTT
        ..AHH####ASMTTTTTTTT
        ..AH#####A#MTTTTTTTT
        ..A#####A##MTTTTTTTT
        ..AS###A###SMTTTTTTT
        ...ASSSAH##S#MMTTTTT
        ....AAA#H######MMMMM
        .....AH####HH#ASSSSS
        ....AH#AH##A##AAAAAA
        .....AA.AAA.AA......
        """,
        .owl: """
        ....................
        ...AA...............
        ...ABA..............
        ...ABFAA............
        ...ABMFFAAA..AAAAAAA
        ...ABMMFFBBAABBFFFFF
        ....ABMFFFBBBBFFFFFF
        ....ABFFBBBBFFFMMMFF
        ....ABBBMMTTTBFFMMMF
        ...ABBBMTTTTTTBFFMMF
        ...ABBMYYYYYYMMBFFMM
        ...ABMYYTTTTYYMMBFFM
        ...ABMYTTTTTTTYMBFFM
        ...ABMTTTTTTTTTMBFFB
        ...ABMTTTTTTTTTMBFBA
        ...ABMTTTTTTTTTMBFAY
        ...ABMTTTTTTTTTMBAJY
        ...ABMYTTTTTTYMMBAJJ
        ...ABMYYTTTTYYMMBFAJ
        ...ABBMMYYYYMMMBFFBJ
        ....ABBMMMMMMBBFFFBA
        .....ABBBBBBBFFFFFFF
        .....ABFFFMFFFFFMMFF
        ....ABBFMMMMMMMMMMMM
        ...ABFFBMMTTMMMTTMMM
        ...ABMFBBMMMMFMMMMMF
        ...ABMFFBMMMMMMMMMMM
        ...ABBFFBBMTTMMMTTMM
        ....ABMFFBMMMFMMMMMF
        ....ABBFFBBMMMMMMMMM
        .....ABMFFBMMTTMMMTT
        ......ABBBFBMMMFMMMM
        .......AABBFFMMMMMMM
        .........AABBBBBBBBB
        ........AAYYAYYAAAAA
        ........AJJJJJJA....
        .........AAAAAA.....
        """,
        .dragon: """
        ....................
        ........AA..........
        .......AYA..........
        .......AYJA........A
        ......AYYJA.......AY
        ......AYJJA.....AAYY
        ..AA.AYJJJA.AAAAJJYY
        ..A#AAJJJAAAHHHHJJJJ
        ..AH#AAA#HHHHHHH####
        ..AHHHHHHHH#########
        ...A##########S#####
        ....A########S######
        ....A##H#####S######
        ....A##H############
        ...AH###############
        ...AH###############
        ...AH###############
        ...A#########HHHHHHH
        ...A########HCCCCCCC
        ...AS######HCCTTCCTT
        ....AS#PPP#CCCVCCCCC
        ....AS#PPP#CCCCCCCCC
        .....AS###HCCACCCCCC
        ......AS##HCCCACCCCC
        .......ASS#HCCCTAAAA
        ...AA....AA#HCCCCCCC
        ..A#SA...AS##HHHHHHH
        .AH#SAA.AS###AAMMMMA
        .A#AOOAAS###AMMMMMMM
        .AAOOOAS####AMYYMMYY
        .AOPAAS####AMMMMMMMM
        .AAA.AS####AMMMMMMMM
        .....AS####SAAMMMMYY
        ......AASSSS##AAAAAA
        .......AAHH###SSSSSS
        .......AHH#####AAAAA
        .......ATT#TT#TTA...
        ........AA.AA.AA....
        """,
    ]

    private static let portraits: [CompanionStyle: PixelCompanion] = halves.mapValues { half in
        var body = PixelCompanion(dimension: 40)
        let art = half.split(separator: "\n").map { String($0) + String($0.reversed()) }
        body.stamp(art.joined(separator: "\n"), x: 0, y: 1)
        return body
    }

    static func frame(style: CompanionStyle, status: AgentStatus, motion: PixelMotion, detailed: Bool) -> PixelCompanion {
        let working = status == .working
        let happy = motion.greeting || status == .completed
        let lift = motion.jump + (style == .frog ? 3 : 0)
        var sprite = PixelCompanion(dimension: 40, style: style)
        if style == .fox {
            // The white tip sweeps around the hip without moving the ear above it.
            let dx = working ? min(0, motion.sway) : 0
            sprite.stamp("""
            ..........AAA
            ........AATTA
            .......ATTTTA
            ......ATTTTMA
            .....ATTTMMMA
            ....ATMTMJYJA
            ...AJMJYJJJRA
            ..AJYJJJJJJRA
            .AJJJJJJJJRA.
            AJJJJJJJJRA..
            JJJJJJJJRA...
            JJJJJJRRA....
            RRRRRRAA.....
            AAAAAA.......
            """, x: 26 + dx, y: 22 + lift)
        }
        if let body = portraits[style] {
            for index in body.cells.indices {
                let pixel = body.cells[index]
                guard pixel != "." else { continue }
                let x = index % 40, y = index / 40
                if working && style == .penguin && y >= 23 && y <= 31 && (x < 6 || x > 33) { continue }
                if working && y + lift >= 34 { continue }
                if working && style == .octopus && y >= 30 && (11...28).contains(x) { continue }
                var dy = lift
                if working && style == .octopus && (x < 6 || x >= 34) && y >= 25 {
                    dy += x < 6 ? motion.sway : -motion.sway
                }
                sprite[x, y + dy] = pixel
            }
        }
        var eyeX = 10, eyeY = 14
        switch style {
        case .fox:
            sprite.stamp("..AAR\n..ARR\n...R.", x: 2, y: 4 + lift)
            sprite.stamp("RAA..\nRRA..\n.R...", x: 33, y: 4 + lift)
            sprite.stamp("..AAAA..\n..AAAA..\n...AA...\n.AA..AA.", x: 16, y: 21 + lift)
            sprite.stamp("PPPP\n.PP.", x: 6, y: 19 + lift)
            sprite.stamp("PPPP\n.PP.", x: 30, y: 19 + lift)
            sprite.stamp("...YY...\n..YJJY..\n...JJ...", x: 16, y: 9 + lift)
            sprite.stamp("...TTT\n..TTTM\n.TTMTM", x: 31 + (working ? min(0, motion.sway) : 0), y: 23 + lift)
            sprite.stamp("ALLLLLLLLLLLLA\n.AASLLLSSLLAA.\n....AYYYA.....\n.....AJA......", x: 13, y: 25 + lift)
            eyeY = 15
        case .octopus:
            sprite.stamp(".ZZZZ.\nZPPPPZ\nZPAAPZ\nZPAAPZ\n.ZPPZ.", x: 17, y: 20 + lift)
            sprite.stamp("TTT\nTT.\nT..", x: 10, y: 8 + lift)
            sprite.stamp(".TT.\nTTTT\n.TT.", x: 14, y: 5 + lift)
            sprite.stamp("..TT.\n.TYYT\n..JJ.", x: 26, y: 9 + lift)
            if working {
                sprite.stamp("AO##A..A##OA\nAO#OA..AO#OA\n.APPA..APPA.\n..AA....AA..", x: 14, y: 29 + lift)
            }
        case .penguin:
            sprite.stamp("..AA...\n..AIAA.\n...AIIA", x: 16, y: 2 + lift)
            sprite.stamp("AZZZZZZZZZZZZZZZZZZA\nAOOLLOOOOLLOOOOLLOOA\n.AZZZZZZZZZZZZZZZZA.", x: 10, y: 24 + lift)
            if !working { sprite.stamp("ALLOA\nALLOA\nAOOOA\nALLLA\n.AAA.", x: 24, y: 27 + lift) }
            eyeX = 11
        case .owl:
            eyeX = 9
            eyeY = 13
        case .frog:
            sprite.stamp("...AA.\n..AH#A\n.AH#SA\n..ASSA\n...AA.", x: 14, y: 3 + lift)
            eyeX = 6
            eyeY = 7
            sprite.stamp("..AA..\n.AYYA.\n.AJJA.\n..AA..", x: 17, y: 25 + lift)
        case .dragon:
            eyeX = 8
            eyeY = 13
            sprite.stamp("..TT......TT\n...T......T.", x: 13, y: 24 + lift)
            if happy { sprite.stamp("..Y.\n.YJY\nYJJR\n.JR.", x: 34, y: 19 + lift) }
        default: break
        }
        let eyes: String
        if happy { eyes = ".AAA.\nA...A" }
        else if motion.blink || status == .ended { eyes = "AAAAA" }
        else if status == .failed { eyes = "A...A\n.A.A.\n..A..\n.A.A.\nA...A" }
        else if style == .owl { eyes = ".AAA.\nATTEE\nATTEE\nAEEEA\n.AAA." }
        else { eyes = ".AAA.\nATTEE\nATEEE\nAEEEA\n.AAA." }
        let offset = happy ? 1 : motion.blink || status == .ended ? 2 : 0
        if detailed {
            for x in [eyeX, 35 - eyeX] { sprite.stamp(eyes, x: x, y: eyeY + offset + lift) }
        }
        if working {
            sprite.stampKeyboard()
            sprite.stampTypingHands(style: style, phase: motion.phase, jump: motion.jump)
        }
        if motion.sparkle { sprite.stamp(".Y.\nYTY\n.Y.", x: 35, y: 2) }
        if status == .waiting || status == .approval {
            sprite.stamp(status == .approval ? "YY\nYY\nYY\n..\nYY" : "YYY\n..Y\n.Y.\n...\n.Y.", x: 36, y: 2)
        }
        if detailed { return sprite }
        // Sample symmetrically towards the center. At 1x the keyboard needs its own key spacing.
        var compact = PixelCompanion(style: style)
        for y in 1...18 {
            for x in 1...18 {
                let pixel = sprite[x * 2 + (x < 10 ? 1 : 0), y * 2 + (y < 10 ? 1 : 0)]
                compact[x, y] = pixel
            }
        }
        let smallEyes: String
        if happy { smallEyes = ".E.\nE.E" }
        else if motion.blink || status == .ended { smallEyes = "EE" }
        else if status == .failed { smallEyes = "E.E\n.E.\nE.E" }
        else { smallEyes = "TE\nEE" }
        let left = (eyeX + 1) / 2
        let size = smallEyes.split(separator: "\n")[0].count
        for x in [left, 20 - size - left] {
            let top = (eyeY + lift) / 2
            compact.stamp(smallEyes, x: x, y: top)
        }
        switch style {
        case .fox: compact.stamp("TTTT\nTAAT\nTTTT", x: 8, y: 9)
        case .penguin: compact.stamp("TYYT\nTJJT", x: 8, y: 9)
        case .octopus: compact.stamp("ZPPZ\nZAAZ\n.ZZ.", x: 8, y: 10)
        default: break
        }
        if working { compact.stamp("KKKKKKKKKKKK\nKWWKWWKWWKWK", x: 4, y: 17) }
        return compact
    }
}
