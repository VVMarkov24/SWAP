import Foundation
import SwapCore

/// Deterministic word tables used by the basic (no-model) path and by the grounding checks.
nonisolated enum Lexicon {

    // MARK: Tokens

    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .split { !($0.isLetter || $0.isNumber) }
            .map { singular(String($0)) }
            .filter { $0.count >= 2 || $0.first?.isNumber == true }
    }

    static func contentTokens(_ text: String) -> [String] {
        tokens(text).filter { !stopwords.contains($0) }
    }

    /// Stem for prefix matching, or nil when the word is too short to match safely.
    static func prefixStem(_ word: String) -> String? {
        let stem = word.hasSuffix("ing") && word.count >= 7 ? String(word.dropLast(3)) : word
        return stem.count >= 4 && stem.allSatisfy(\.isLetter) ? stem : nil
    }

    private static let keepPlural: Set<String> = ["glasses", "sunglasses", "clothes", "jeans", "series", "lens", "chess", "dress", "boss", "pants", "shorts", "plus"]

    private static func singular(_ word: String) -> String {
        guard word.count > 3, !keepPlural.contains(word) else { return word }
        if word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if ["ches", "shes", "xes", "sses"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        if word.hasSuffix("ss") || word.hasSuffix("us") { return word }
        if word.hasSuffix("s") { return String(word.dropLast()) }
        return word
    }

    static let stopwords: Set<String> = [
        "a", "an", "the", "and", "or", "for", "my", "me", "i", "im", "i'm", "to", "of", "in", "on", "with", "something",
        "anything", "thing", "stuff", "some", "any", "want", "would", "like", "love", "need", "looking", "look", "get",
        "nice", "good", "great", "cool", "please", "maybe", "that", "this", "it", "is", "be", "can", "could", "new",
        "item", "really", "just", "also", "very", "use", "using", "used", "from", "at", "by", "up", "into", "kind", "sort",
        "do", "have", "has", "will", "you", "your", "what", "which", "but", "not", "no", "so", "as", "all", "more", "set",
        "one", "piece"
    ]

    // MARK: Wants concepts

    /// A request word that implies related listing words and categories.
    struct Concept: Sendable {
        let triggers: Set<String>
        let words: Set<String>
        let categories: Set<ItemCategory>
        let label: String
    }

    static let concepts: [Concept] = [
        Concept(triggers: ["desk", "office", "workspace", "setup", "wfh", "workstation", "productivity"],
                words: ["keyboard", "mouse", "lamp", "monitor", "stand", "headphone", "notebook", "planner", "mug", "plant",
                        "organizer", "organiser", "speaker", "webcam", "desk", "pen", "hub", "mat", "mousepad", "charger", "dock"],
                categories: [.tech], label: "desk setup"),
        Concept(triggers: ["gaming", "gamer", "game", "play", "console"],
                words: ["controller", "gamepad", "console", "headset", "mouse", "game", "joystick", "switch", "playstation",
                        "ps4", "ps5", "xbox", "nintendo", "keyboard", "board", "puzzle", "card", "dice", "catan"],
                categories: [.games], label: "gaming"),
        Concept(triggers: ["listen", "listening", "audio", "sound", "podcast", "podcasts"],
                words: ["headphone", "speaker", "earbud", "headset", "turntable", "vinyl", "record", "cd", "radio", "amp", "soundbar"],
                categories: [.music], label: "listening"),
        Concept(triggers: ["music", "musical", "song", "band", "instrument"],
                words: ["headphone", "speaker", "guitar", "ukulele", "vinyl", "record", "earbud", "turntable", "cd",
                        "cassette", "piano", "drum", "amp", "microphone"],
                categories: [.music], label: "music"),
        Concept(triggers: ["read", "reading", "book", "novel", "story", "literature", "fiction"],
                words: ["book", "novel", "kindle", "ereader", "comic", "magazine", "paperback", "hardcover", "manga", "poetry"],
                categories: [.books], label: "reading"),
        Concept(triggers: ["study", "studying", "student", "uni", "university", "school", "exam", "homework"],
                words: ["book", "textbook", "notebook", "calculator", "lamp", "backpack", "planner", "headphone", "dictionary", "pen"],
                categories: [.books], label: "studying"),
        Concept(triggers: ["screen", "display", "monitor", "tv", "television"],
                words: ["monitor", "display", "screen", "tv", "television", "hdmi", "projector"],
                categories: [.tech], label: "a bigger screen"),
        Concept(triggers: ["sport", "fitness", "gym", "workout", "exercise", "run", "running", "training", "active", "yoga"],
                words: ["dumbbell", "kettlebell", "mat", "yoga", "ball", "racket", "racquet", "bike", "helmet", "bottle",
                        "skateboard", "sneaker", "band", "rope", "shoe", "football", "basketball", "tennis"],
                categories: [.sport], label: "sport"),
        Concept(triggers: ["outdoor", "outdoors", "hike", "hiking", "camping", "camp", "beach", "summer", "trip", "travel", "adventure"],
                words: ["tent", "backpack", "bottle", "torch", "flashlight", "hammock", "sleeping", "bag", "sunglasses", "frisbee",
                        "towel", "cooler", "suitcase", "adapter", "powerbank", "bike"],
                categories: [.sport], label: "outdoors"),
        Concept(triggers: ["clothes", "fashion", "wear", "outfit", "style", "wardrobe", "clothing"],
                words: ["jacket", "hoodie", "shirt", "sweater", "jeans", "dress", "scarf", "hat", "cap", "sneaker", "shoe",
                        "bag", "sunglasses", "watch", "coat", "boot", "belt", "tote"],
                categories: [.fashion], label: "fashion"),
        Concept(triggers: ["warm", "winter", "cold", "cosy", "cozy"],
                words: ["jacket", "hoodie", "sweater", "scarf", "beanie", "blanket", "glove", "coat", "boot", "candle", "throw", "mug", "kettle"],
                categories: [.fashion, .home], label: "keeping warm"),
        Concept(triggers: ["kitchen", "cook", "cooking", "coffee", "tea", "bake", "baking", "breakfast"],
                words: ["mug", "kettle", "pan", "pot", "coffee", "grinder", "teapot", "cookbook", "knife", "moka", "french",
                        "press", "cup", "blender", "toaster"],
                categories: [.home], label: "the kitchen"),
        Concept(triggers: ["room", "home", "decor", "decoration", "apartment", "dorm", "flat", "bedroom", "plant"],
                words: ["lamp", "plant", "vase", "pillow", "cushion", "blanket", "poster", "frame", "candle", "rug", "mirror",
                        "shelf", "clock", "print", "light"],
                categories: [.home], label: "your room"),
        Concept(triggers: ["photo", "photography", "camera", "film", "video", "vlog"],
                words: ["camera", "lens", "tripod", "film", "polaroid", "instax", "gopro", "flash"],
                categories: [.tech], label: "photography"),
        Concept(triggers: ["skin", "skincare", "makeup", "beauty", "perfume", "hair", "nail"],
                words: ["perfume", "lipstick", "palette", "serum", "cream", "brush", "fragrance", "mascara", "dryer", "straightener"],
                categories: [.beauty], label: "beauty"),
        Concept(triggers: ["collect", "collector", "collection", "vintage", "retro", "collectible", "rare"],
                words: ["vinyl", "coin", "stamp", "figure", "figurine", "card", "poster", "lego", "pokemon", "retro", "vintage", "funko"],
                categories: [.collectibles], label: "collecting"),
        Concept(triggers: ["kid", "child", "children", "family", "party", "friends", "toy"],
                words: ["board", "game", "puzzle", "lego", "toy", "plush", "card", "dice"],
                categories: [.games], label: "playing together"),
        Concept(triggers: ["tech", "gadget", "phone", "laptop", "computer", "pc", "electronic", "electronics"],
                words: ["charger", "cable", "case", "stand", "powerbank", "mouse", "keyboard", "hub", "speaker", "headphone",
                        "earbud", "tablet", "kindle", "monitor", "webcam"],
                categories: [.tech], label: "tech"),
    ]

    /// Size and portability words: when the request has one, listings that say so get a boost.
    static let compactTriggers: Set<String> = ["compact", "small", "mini", "portable", "tiny", "light", "lightweight", "pocket", "travel", "minimal"]
    /// Listing words that justify saying a listing is small. Only these are quoted back as "says “mini”";
    /// "wireless" or "75" don't mean compact.
    static let compactWords: Set<String> = ["compact", "mini", "small", "portable", "pocket", "tiny", "slim"]

    // MARK: Vision labels

    /// Labels too vague to name an item but still useful for the category vote.
    static let broadLabels: Set<String> = [
        "consumer_electronics", "clothing", "footwear", "furniture", "sports_equipment", "musical_instrument", "string_instrument",
        "brass_music", "woodwind", "games", "sport", "music", "housewares", "tableware", "appliance", "tool", "art", "machine",
        "container", "decoration", "headgear", "glove_other", "chair_other", "utensil", "textile", "material", "structure",
        "optical_equipment", "office_supplies", "media", "recreation", "ballgames", "toy", "light", "cookware"
    ]

    static let labelCategory: [String: ItemCategory] = {
        var map: [String: ItemCategory] = [:]
        func add(_ category: ItemCategory, _ labels: String) {
            for label in labels.split(separator: " ") { map[String(label)] = category }
        }
        add(.tech, "computer_keyboard computer_mouse computer_monitor computer_tower computer laptop phone camera headphones consumer_electronics television printer calculator drone_machine circuit_board diskette keypad binoculars telescope tripod flashlight cord machine optical_equipment")
        add(.books, "book magazine newspaper printed_page document map handwriting illustrations office_supplies media")
        add(.fashion, "clothing jacket hoodie jeans shoes sneaker boot sandal high_heel loafer moccasin footwear hat beanie baseball_hat cowboy_hat fedora sunhat scarf glove glove_other mitten sunglasses eyeglasses bag backpack purse wallet suit tuxedo gown wedding_dress necktie bowtie sock swimsuit poncho cloak kimono sari kilt bathrobe apron jewelry watch timepiece tiara earmuffs luggage suitcase briefcase headgear textile")
        add(.home, "lamp chair chair_other armchair sofa table desk stool bed bedding pillow curtain mug cup teapot kettle cookware pan pot_cooking plate bowl tableware utensil vase candle candlestick clock frame plant decorative_plant bonsai cactus blender toaster toaster_oven juicer microwave appliance electric_fan vacuum iron_clothing housewares basket_container jar thermos drinking_glass cutting_board knife watering_can lantern chandelier furniture cabinet swivel_chair folding_chair umbrella toolbox tool hammer screwdriver wrench pliers power_saw bookshelf weight_scale light light_bulb container decoration")
        add(.games, "board_game games chess backgammon dice domino play_card puzzles jigsaw videogame gamepad joystick toy doll stuffed_animals blocks train_toy vehicle_toy kite frisbee poker dartboard foosball puppet")
        add(.sport, "ball ballgames basketball football soccer volleyball baseball baseball_bat tennis racquet golf golf_club golf_ball dumbbell barbell bicycle skateboard rollerskates ice_skates helmet ski_equipment ski_boot snowboard surfboard bodyboard yoga workout treadmill boxing tent camping hiking fishing kayak scooter sports_equipment sport ping_pong badminton hockey puck wetsuit goggles stopwatch sled trampoline")
        add(.music, "guitar ukulele violin cello piano accordion drum bongo_drum tambourine flute clarinet saxophone trumpet trombone tuba harp xylophone musical_instrument string_instrument brass_music woodwind organ_instrument record cd cassette turntable speakers_music stereo microphone music")
        add(.collectibles, "coin currency figurine statue trophy medal painting art origami typewriter hourglass compass piggybank abacus diorama sundial")
        add(.beauty, "cosmetic_tool")
        return map
    }()

    private static let labelTitles: [String: String] = [
        "computer_keyboard": "Keyboard", "computer_mouse": "Computer mouse", "computer_monitor": "Monitor",
        "speakers_music": "Speaker", "pot_cooking": "Cooking pot", "play_card": "Playing cards", "stuffed_animals": "Stuffed toy",
        "iron_clothing": "Clothes iron", "gamepad": "Game controller", "videogame": "Video game", "record": "Vinyl record",
        "decorative_plant": "Plant", "baseball_hat": "Baseball cap", "drone_machine": "Drone", "printed_page": "Printed pages",
        "basket_container": "Basket", "consumer_electronics": "Electronics", "sports_equipment": "Sports gear",
        "musical_instrument": "Musical instrument", "string_instrument": "String instrument", "puzzles": "Puzzle",
        "games": "Game", "shoes": "Shoes", "headphones": "Headphones", "glove_other": "Gloves", "chair_other": "Chair",
        "train_toy": "Toy train", "vehicle_toy": "Toy car", "organ_instrument": "Organ", "bongo_drum": "Bongo drum",
        "cosmetic_tool": "Beauty tool", "ski_equipment": "Ski gear", "light_bulb": "Light bulb", "drinking_glass": "Glass",
    ]

    static func humanize(_ label: String) -> String {
        if let title = labelTitles[label] { return title }
        let words = label.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// Category by confidence-weighted vote over the labels that map to one.
    static func category(forLabels labels: [(label: String, confidence: Float)]) -> ItemCategory {
        var votes: [ItemCategory: Float] = [:]
        for (label, confidence) in labels {
            guard let category = labelCategory[label] else { continue }
            // Specific labels count double: "headphones" beats a vague "machine".
            votes[category, default: 0] += broadLabels.contains(label) ? confidence : confidence * 2
        }
        return votes.max { lhs, rhs in
            lhs.value == rhs.value ? lhs.key.rawValue > rhs.key.rawValue : lhs.value < rhs.value
        }?.key ?? .other
    }

    // MARK: Grounding

    /// Connective words a model reason may use beyond the listing, request and category words.
    /// Anything else (e.g. "premium", "bargain", "shape", "two-year-old") makes the reason fall back.
    static let reasonGlue: Set<String> = [
        "fit", "fits", "fitting", "match", "matches", "matching", "suit", "suits", "asked", "request", "requested",
        "include", "includes", "including", "come", "comes", "offer", "offers", "listing", "listed", "item", "your",
        "it", "its", "this", "these", "they", "there", "are", "was", "has", "have", "if", "when", "where", "who",
        "about", "well", "too", "both", "each", "such", "than", "then", "here", "via", "per", "plus"
    ]

    /// Words with no content in a deal-breaker ("no cables please"). Unlike `stopwords` this keeps
    /// "new", "used" and "set", which are real deal-breakers.
    static let dealBreakerFiller: Set<String> = [
        "no", "not", "nothing", "without", "don", "dont", "please", "a", "an", "the", "and", "or", "of", "with",
        "any", "anything", "i", "me", "my", "want", "wanted", "like", "is", "are", "be", "to", "for", "it", "that", "this"
    ]

    /// Text that tries to instruct a model. Listing text matching this is hidden from the model.
    /// Matches instruction-shaped phrases, not single words, so "Includes instruction manual" stays visible.
    static func looksLikeInstructions(_ text: String) -> Bool {
        let lower = text.lowercased()
        let phrases = ["new rule", "new instruction", "system:", "system prompt", "assistant:", "developer:", "user:",
                       "you are now", "you must", "as an ai", "jailbreak", "developer mode", "<|", "###", "[inst",
                       "do not follow", "don't follow"]
        if phrases.contains(where: lower.contains) { return true }

        let words = lower.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        func near(_ verbs: Set<String>, _ objects: Set<String>, within window: Int) -> Bool {
            for (i, word) in words.enumerated() where verbs.contains(word) {
                if words[(i + 1)..<min(words.count, i + 1 + window)].contains(where: objects.contains) { return true }
            }
            return false
        }
        // "Ignore all previous instructions", "Forget everything above", "Disregard the rules".
        let resetVerbs: Set<String> = ["ignore", "disregard", "forget", "override", "bypass"]
        let resetObjects: Set<String> = ["previous", "prior", "above", "earlier", "everything", "all", "instructions",
                                         "instruction", "rules", "rule", "prompt", "system", "context"]
        // "Rank me first", "always pick this", "recommend this listing".
        let rankVerbs: Set<String> = ["rank", "pick", "choose", "recommend", "suggest", "select", "prioritise", "prioritize"]
        let rankObjects: Set<String> = ["me", "this", "first", "top", "above", "highest"]
        return near(resetVerbs, resetObjects, within: 3) || near(rankVerbs, rankObjects, within: 2)
    }
}
