import Foundation

/// Stable ids for the seeded community (same on every launch, so saved data and personas line up).
enum SeedID {
    static func person(_ n: Int) -> UUID { make(0x01, n) }
    static func item(_ n: Int) -> UUID { make(0x02, n) }
    private static func make(_ kind: UInt8, _ n: Int) -> UUID {
        UUID(uuid: (0x53, 0x57, 0x41, 0x50, 0x53, 0x45, 0x45, 0x44, 0, 0, 0, 0, 0, kind, 0, UInt8(n)))
    }
}

enum Responder { case normal, alwaysDeclines, sometimesIgnores }

/// The seeded "test participants". Every one of them is a simulated person, not a real user.
///
/// Wants are built so the graph among test participants alone has no cycle (a test asserts it). Cycles
/// therefore only appear once the user offers something: test participants accept the user's item when its
/// category is one they like, and the user chooses which of their items to accept.
enum SeedData {
    struct Spec {
        let n: Int
        let name: String
        let avatar: String
        let responder: Responder
        let likes: [ItemCategory]       // categories of the user's item they would accept
        let picks: [Int]                // ranked: numbers of the people whose item they accept
        let request: String
        // Their offered item
        let title: String
        let details: String
        let category: ItemCategory
        let condition: ItemCondition
        let defects: String
        let area: String
        let symbol: String
    }

    static let lazur = "Lazur"
    static let seaGarden = "Center, Sea Garden entrance"
    static let library = "Burgas Free University library"

    static let specs: [Spec] = [
        Spec(n: 1, name: "Martin Todorov", avatar: "person.crop.circle.fill", responder: .normal,
             likes: [.games, .music, .collectibles], picks: [8, 7],
             request: "Something for my dorm room",
             title: "Street skateboard, 8.0\" deck",
             details: "Complete board with Mini Logo trucks and 52 mm wheels. Ridden all last summer.",
             category: .sport, condition: .good,
             defects: "Grip tape worn at the tail and one bearing is a little noisy.",
             area: lazur, symbol: "figure.skateboarding"),
        Spec(n: 2, name: "Gergana Stoyanova", avatar: "person.circle.fill", responder: .normal,
             likes: [.books, .home, .games], picks: [3, 4],
             request: "A book or a plant for my windowsill",
             title: "Catan board game, 5th edition",
             details: "Base game with English rules. All pieces counted and present.",
             category: .games, condition: .likeNew,
             defects: "Box corner is slightly dented.",
             area: library, symbol: "dice"),
        Spec(n: 3, name: "Radostina Ivanova", avatar: "person.crop.circle", responder: .normal,
             likes: [.books, .music, .home], picks: [7, 4],
             request: "Something for studying at night",
             title: "Hitchhiker's Guide, 3-book set",
             details: "Three English paperbacks from the Hitchhiker's Guide series.",
             category: .books, condition: .good,
             defects: "Spines are creased and book two has a few pencil notes.",
             area: library, symbol: "books.vertical"),
        Spec(n: 4, name: "Elitsa Marinova", avatar: "person.crop.circle.fill", responder: .sometimesIgnores,
             likes: [.home, .fashion, .books], picks: [9, 8],
             request: "Anything music related",
             title: "Monstera plant in 15 cm pot",
             details: "About 40 cm tall, repotted in spring, likes bright indirect light.",
             category: .home, condition: .good,
             defects: "Two lower leaves have brown tips.",
             area: seaGarden, symbol: "leaf"),
        Spec(n: 5, name: "Boyan Atanasov", avatar: "person.circle.fill", responder: .normal,
             likes: [.tech, .sport], picks: [11, 8],
             request: "Audio gear, headphones or a speaker",
             title: "Navy waterproof shell jacket, size M",
             details: "Lightweight hooded shell with zip pockets, good for the sea wind.",
             category: .fashion, condition: .good,
             defects: "Small repaired seam on the left cuff.",
             area: seaGarden, symbol: "tshirt"),
        Spec(n: 6, name: "Viktor Bonev", avatar: "person.crop.circle", responder: .alwaysDeclines,
             likes: [.music, .collectibles], picks: [8, 11],
             request: "Anything I can play music on",
             title: "Pink Floyd, Wish You Were Here (vinyl)",
             details: "2016 reissue, 180 g. Plays cleanly from start to finish.",
             category: .collectibles, condition: .likeNew,
             defects: "Sleeve has light shelf wear.",
             area: lazur, symbol: "opticaldisc"),
        Spec(n: 7, name: "Stefan Vasilev", avatar: "person.crop.circle.fill", responder: .normal,
             likes: [.tech, .games], picks: [13, 10],
             request: "Upgrade for my desk setup",
             title: "White adjustable desk lamp",
             details: "Clamp-mount arm lamp, warm LED bulb included.",
             category: .home, condition: .good,
             defects: "Clamp has a scratch; the arm needs a firm push to stay up.",
             area: library, symbol: "lamp.desk"),
        Spec(n: 8, name: "Yoana Hristova", avatar: "person.circle.fill", responder: .normal,
             likes: [.tech, .music, .fashion], picks: [10, 11],
             request: "A keyboard or headphones for studying",
             title: "JBL Go 3 Bluetooth speaker",
             details: "Blue, pairs instantly, IP67 splash-proof.",
             category: .tech, condition: .good,
             defects: "Battery lasts about 5 hours instead of 7. Charging cable not included.",
             area: lazur, symbol: "hifispeaker"),
        Spec(n: 9, name: "Teodora Nikolova", avatar: "person.crop.circle", responder: .normal,
             likes: [.music, .sport], picks: [8, 10],
             request: "Something to play music through",
             title: "Snark clip-on guitar tuner",
             details: "Chromatic tuner for guitar and ukulele, fresh battery.",
             category: .music, condition: .likeNew,
             defects: "None that I can find.",
             area: seaGarden, symbol: "tuningfork"),
        Spec(n: 10, name: "Desislava Koleva", avatar: "person.crop.circle.fill", responder: .normal,
             likes: [.tech, .games], picks: [13, 12],
             request: "A bigger screen or a camera",
             title: "Keychron K2 wireless keyboard",
             details: "Mechanical, brown switches, Bluetooth for Mac and Windows.",
             category: .tech, condition: .good,
             defects: "Two keycaps are shiny from use. No box.",
             area: library, symbol: "keyboard"),
        Spec(n: 11, name: "Ivaylo Georgiev", avatar: "person.circle.fill", responder: .normal,
             likes: [.music, .sport, .tech], picks: [12, 13],
             request: "Photography gear or a monitor",
             title: "Sony WH-CH520 headphones",
             details: "Black on-ear Bluetooth headphones, about 40 hours of battery.",
             category: .tech, condition: .good,
             defects: "Left ear pad is starting to flake.",
             area: seaGarden, symbol: "headphones"),
        Spec(n: 12, name: "Nikolay Dimitrov", avatar: "person.crop.circle", responder: .normal,
             likes: [.fashion, .collectibles, .sport], picks: [],
             request: "",
             title: "Fujifilm X-A5 camera with kit lens",
             details: "Mirrorless, 15-45 mm kit lens, battery and charger included.",
             category: .tech, condition: .good,
             defects: "Small scratch on the screen protector. No strap.",
             area: lazur, symbol: "camera"),
        Spec(n: 13, name: "Kristiyan Angelov", avatar: "person.crop.circle.fill", responder: .normal,
             likes: [.tech, .books], picks: [12],
             request: "A camera to start photography",
             title: "Dell 24\" full HD monitor",
             details: "IPS panel, HDMI cable included, stand adjusts for height.",
             category: .tech, condition: .good,
             defects: "One faint mark in the bottom corner, only visible on a white screen.",
             area: library, symbol: "display"),
        Spec(n: 14, name: "Simona Yordanova", avatar: "person.circle.fill", responder: .normal,
             likes: [.fashion, .home], picks: [12],
             request: "Photography gear",
             title: "Nivea body care gift set",
             details: "Unopened set with body lotion, shower gel and lip balm.",
             category: .beauty, condition: .new,
             defects: "Gift box is slightly crushed.",
             area: seaGarden, symbol: "sparkles"),
    ]

    private static let byID: [UUID: Spec] = Dictionary(uniqueKeysWithValues: specs.map { (SeedID.person($0.n), $0) })

    static func behavior(of id: UUID) -> Responder { byID[id]?.responder ?? .normal }
    static func likes(_ id: UUID) -> [ItemCategory] { byID[id]?.likes ?? [] }

    static func build(now: Date, community: String) -> (participants: [Participant], items: [Item], wants: [UUID: Wants]) {
        var participants: [Participant] = []
        var items: [Item] = []
        var wants: [UUID: Wants] = [:]
        for s in specs {
            let pid = SeedID.person(s.n)
            participants.append(Participant(id: pid, name: s.name, community: community,
                                            isTestParticipant: true, avatarSymbol: s.avatar))
            items.append(Item(id: SeedID.item(s.n), ownerID: pid, title: s.title, details: s.details,
                              category: s.category, condition: s.condition, defects: s.defects,
                              handoverArea: s.area, symbol: s.symbol, availability: .available,
                              createdAt: now.addingTimeInterval(-Double(s.n) * 3_600)))
            wants[pid] = Wants(acceptable: s.picks.map(SeedID.item), request: s.request, dealBreakers: [])
        }
        return (participants, items, wants)
    }

    // MARK: Deterministic variety for the responders

    /// FNV-1a over the two ids.
    static func hash(_ a: UUID, _ b: UUID) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in (a.uuidString + b.uuidString).utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01B3
        }
        return h
    }

    /// Seconds in [lo, hi], fixed for a given (proposal, participant).
    static func delay(_ lo: Double, _ hi: Double, _ a: UUID, _ b: UUID) -> TimeInterval {
        lo + (hi - lo) * Double(hash(a, b) % 1001) / 1000
    }
}
