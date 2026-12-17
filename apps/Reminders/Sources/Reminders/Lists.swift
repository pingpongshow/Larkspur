import Foundation
import LarkspurBooks
@_spi(Shell) import LarkspurKit
import LarkspurSystem

/// How a list is shown. It is kept on this computer, as the server of a list knows nothing of it.
struct ListLook: Codable, Equatable {
    enum Sort: String, Codable, CaseIterable { case manual, due, created, priority, title }
    var symbol: String? = nil
    var isPinned = false
    var sort = Sort.manual, isReversed = false
    /// Its sections side by side.
    var isColumns = false
    /// What is added goes into the section of its kind: fruit, bread, milk and so on.
    var isGroceries = false
    var sections: [Section] = []
    var group: String? = nil
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        symbol = c.get(.symbol, nil); isPinned = c.get(.isPinned, false); sort = c.get(.sort, .manual); isReversed = c.get(.isReversed, false)
        isColumns = c.get(.isColumns, false); isGroceries = c.get(.isGroceries, false); sections = c.get(.sections, []); group = c.get(.group, nil)
    }
}
struct Section: Codable, Equatable, Hashable {
    var id = UUID().uuidString
    var name: String
}
/// Lists put together under a name in the sidebar.
struct ListGroup: Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var isOpen = true
}

/// A list that gathers from all others what fits.
struct SmartList: Codable, Equatable {
    enum When: String, Codable, CaseIterable { case today, overdue, week, hasDay, noDay }
    enum Daytime: String, Codable, CaseIterable { case morning, afternoon, tonight }
    var id = UUID().uuidString
    var name: String
    var color = "#3B82F6", symbol: String? = nil
    var matchesAll = true
    var tags: [String] = [], allTags = false
    var when: When? = nil, daytime: Daytime? = nil
    var isFlagged = false
    /// At least this priority, 1 to 3.
    var priority = 0
    var lists: [String] = []
    init(name: String) { self.name = name }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, UUID().uuidString); name = c.get(.name, ""); color = c.get(.color, "#3B82F6"); symbol = c.get(.symbol, nil)
        matchesAll = c.get(.matchesAll, true); tags = c.get(.tags, []); allTags = c.get(.allTags, false); when = c.get(.when, nil); daytime = c.get(.daytime, nil)
        isFlagged = c.get(.isFlagged, false); priority = c.get(.priority, 0); lists = c.get(.lists, [])
    }
    var hasRules: Bool { !tags.isEmpty || when != nil || daytime != nil || isFlagged || priority > 0 || !lists.isEmpty }

    func matches(_ t: Task, now: Date = Date()) -> Bool {
        guard hasRules else { return false }
        let calendar = Task.calendar, today = calendar.startOfDay(for: now)
        var tests: [Bool] = []
        if !tags.isEmpty {
            let mine = Set(t.tags.map { $0.lowercased() }), wanted = tags.map { $0.lowercased() }
            tests.append(allTags ? wanted.allSatisfy(mine.contains) : wanted.contains(where: mine.contains))
        }
        if let when {
            let day = t.due.map(calendar.startOfDay(for:))
            switch when {
            case .today: tests.append(day == today)
            case .overdue: tests.append(t.isLate(now))
            case .week: tests.append(day.map { $0 >= today && $0 < calendar.date(byAdding: .day, value: 7, to: today)! } ?? false)
            case .hasDay: tests.append(day != nil)
            case .noDay: tests.append(day == nil)
            }
        }
        if let daytime { tests.append(t.daytime == daytime) }
        if isFlagged { tests.append(t.isFlagged) }
        if priority > 0 { tests.append(t.importance >= priority) }
        if !lists.isEmpty { tests.append(lists.contains(t.book)) }
        return matchesAll ? tests.allSatisfy { $0 } : tests.contains(true)
    }
}

/// A list kept to make new ones like it.
struct Template: Codable, Equatable {
    struct Item: Codable, Equatable {
        var title: String
        var notes = "", section: String? = nil, importance = 0, isFlagged = false, page = "", tags: [String] = [], parts: [Item] = []
        init(title: String) { self.title = title }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            title = c.get(.title, ""); notes = c.get(.notes, ""); section = c.get(.section, nil); importance = c.get(.importance, 0)
            isFlagged = c.get(.isFlagged, false); page = c.get(.page, ""); tags = c.get(.tags, []); parts = c.get(.parts, [])
        }
    }
    var id = UUID().uuidString
    var name: String
    var color = "#3B82F6", symbol: String? = nil, isGroceries = false, sections: [String] = [], items: [Item] = []
    init(name: String) { self.name = name }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, UUID().uuidString); name = c.get(.name, ""); color = c.get(.color, "#3B82F6"); symbol = c.get(.symbol, nil)
        isGroceries = c.get(.isGroceries, false); sections = c.get(.sections, []); items = c.get(.items, [])
    }
}

/// All of these, in a file of their own beside the settings.
struct ListsData: Codable, Equatable {
    var looks: [String: ListLook] = [:]
    var groups: [ListGroup] = []
    var smart: [SmartList] = []
    var templates: [Template] = []
    /// The overviews that are not shown, such as Flagged.
    var hiddenTiles: [String] = []
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        looks = c.get(.looks, [:]); groups = c.get(.groups, []); smart = c.get(.smart, []); templates = c.get(.templates, []); hiddenTiles = c.get(.hiddenTiles, [])
    }
    static let store = SettingsStore<ListsData>("reminders-lists", initial: .init())
    static var now: ListsData { store.settings }
    static func look(_ id: String) -> ListLook { now.looks[id] ?? ListLook() }
    static func change(_ id: String, _ edit: (inout ListLook) -> Void) { store.change { var l = $0.looks[id] ?? ListLook(); edit(&l); $0.looks[id] = l } }
}

extension KeyedDecodingContainer {
    /// What is there, or else what it was before: settings of an older or newer version are read as far as they go.
    func get<T: Decodable>(_ key: Key, _ fallback: T) -> T { (try? decodeIfPresent(T.self, forKey: key)).flatMap { $0 } ?? fallback }
}

// MARK: Icons

/// The pictures a list can have, by name.
enum ListSymbols {
    static let all: [(String, Symbol)] = [
        ("list", .list), ("bookmark", .bookmark), ("flag", .flag), ("bell", .bell), ("calendar", .calendar), ("tag", .tag),
        ("cart", .cart), ("gift", .gift), ("heart", .heart), ("star", .star), ("home", .home), ("work", .briefcase),
        ("book", .book), ("school", .school), ("plane", .plane), ("car", .car), ("food", .food), ("leaf", .leaf),
        ("pill", .pill), ("sport", .dumbbell), ("paw", .paw), ("music", .note), ("game", .game), ("money", .money),
        ("people", .people), ("person", .person), ("globe", .globe), ("sun", .sun), ("moon", .moon), ("bolt", .bolt),
        ("gear", .gear), ("camera", .camera), ("phone", .phone), ("cloud", .cloud), ("idea", .idea), ("tools", .tools),
    ]
    static func symbol(_ name: String?) -> Symbol { name.flatMap { n in all.first { $0.0 == n }?.1 } ?? .list }
}
extension Symbol {
    static let cart = Symbol(path: "M2.8 4 H5 L6.8 12.6 H15 L16.6 6.4 H5.6 M8 15.6 A1 1 0 1 1 8 15.5 M13.8 15.6 A1 1 0 1 1 13.8 15.5")
    static let gift = Symbol(path: "M3.5 7 H16.5 V10 H3.5 Z M4.5 10 V16.5 H15.5 V10 M10 7 V16.5 M10 7 C8.5 3 5 3.5 6 6 C6.5 7 9 7 10 7 C11 7 13.5 7 14 6 C15 3.5 11.5 3 10 7")
    static let heart = Symbol(path: "M10 16.2 C4.5 12.4 2.8 9.6 3.4 7 C4 4.4 7.6 3.4 10 6.4 C12.4 3.4 16 4.4 16.6 7 C17.2 9.6 15.5 12.4 10 16.2 Z")
    static let star = Symbol(path: "M10 3 L12.1 7.6 L17 8.1 L13.3 11.4 L14.4 16.3 L10 13.8 L5.6 16.3 L6.7 11.4 L3 8.1 L7.9 7.6 Z")
    static let briefcase = Symbol(path: "M3.5 6.5 H16.5 V15.5 H3.5 Z M7.5 6.5 V4.8 A0.8 0.8 0 0 1 8.3 4 H11.7 A0.8 0.8 0 0 1 12.5 4.8 V6.5 M3.5 10.5 H16.5")
    static let book = Symbol(path: "M10 5.5 C8 4.2 5.5 4 3.5 4.5 V15 C5.5 14.5 8 14.7 10 16 C12 14.7 14.5 14.5 16.5 15 V4.5 C14.5 4 12 4.2 10 5.5 Z M10 5.5 V16")
    static let school = Symbol(path: "M10 4 L17.5 7.5 L10 11 L2.5 7.5 Z M5.5 9 V13 C7.5 15 12.5 15 14.5 13 V9 M17.5 7.5 V12")
    static let plane = Symbol(path: "M10 3 C10.8 3 11 4 11 5 V8.3 L17 11.5 V13 L11 11 V14.5 L13 16 V17 L10 16.2 L7 17 V16 L9 14.5 V11 L3 13 V11.5 L9 8.3 V5 C9 4 9.2 3 10 3 Z")
    static let car = Symbol(path: "M4 11 L5.5 6.5 A1.5 1.5 0 0 1 7 5.5 H13 A1.5 1.5 0 0 1 14.5 6.5 L16 11 V14.5 H4 Z M4 11 H16 M6.5 14.5 V16 M13.5 14.5 V16 M6.5 12.8 H6.6 M13.4 12.8 H13.5")
    static let food = Symbol(path: "M6 3 V8 A1.5 1.5 0 0 0 9 8 V3 M7.5 3 V17 M13.5 17 V3 C11.5 4 11.5 9 13.5 10")
    static let leaf = Symbol(path: "M4 16 C4 9 8 4 16 4 C16 12 11 16 4 16 Z M4 16 L11 9")
    static let pill = Symbol(path: "M7.2 15.8 A3.4 3.4 0 0 1 4.2 12.8 L12.8 4.2 A3.4 3.4 0 0 1 15.8 7.2 L7.2 15.8 Z M8.5 8.5 L11.5 11.5")
    static let dumbbell = Symbol(path: "M3 8 V12 M5.5 6 V14 M14.5 6 V14 M17 8 V12 M5.5 10 H14.5")
    static let paw = Symbol(path: "M10 10.5 C7 10.5 5.5 13.5 6.5 15 C7.5 16.5 12.5 16.5 13.5 15 C14.5 13.5 13 10.5 10 10.5 Z M5 9 A1.3 1.6 0 1 1 5 8.9 M8.3 6 A1.3 1.6 0 1 1 8.3 5.9 M11.7 6 A1.3 1.6 0 1 1 11.7 5.9 M15 9 A1.3 1.6 0 1 1 15 8.9")
    static let money = Symbol(path: "M3 6 H17 V14 H3 Z M10 8 A2 2 0 1 1 10 12 A2 2 0 1 1 10 8 M5.5 10 H5.6 M14.4 10 H14.5")
    static let idea = Symbol(path: "M7.8 13.5 C7.8 11.5 5.5 10.6 5.5 7.8 A4.5 4.5 0 0 1 14.5 7.8 C14.5 10.6 12.2 11.5 12.2 13.5 Z M8.2 15.5 H11.8 M8.8 17.3 H11.2")
    static let tools = Symbol(path: "M12.5 3.5 A3.2 3.2 0 0 0 9.4 7.6 L3.8 13.2 A1.4 1.4 0 0 0 5.8 15.2 L11.4 9.6 A3.2 3.2 0 0 0 15.5 6.5 L13.6 8 L12 7 L11.8 5.2 Z")
    /// Squares side by side, as the columns of a list.
    static let columns3 = Symbol(path: "M3.5 4.5 H7 V15.5 H3.5 Z M8.3 4.5 H11.7 V12.5 H8.3 Z M13 4.5 H16.5 V14 H13 Z")
    static let sections = Symbol(path: "M3.5 4.5 H16.5 M3.5 8 H12 M3.5 11.5 H16.5 M3.5 15 H12")
    static let folderStack = Symbol(path: "M3 6 A1.5 1.5 0 0 1 4.5 4.5 H8 L9.8 6.5 H15.5 A1.5 1.5 0 0 1 17 8 V14 A1.5 1.5 0 0 1 15.5 15.5 H4.5 A1.5 1.5 0 0 1 3 14 Z")
    static let smartList = Symbol(path: "M4 6 H11 M4 10 H9 M4 14 H11 M13.5 8.5 L16.5 11.5 M13.5 11.5 L16.5 8.5")
    static let hashtag = Symbol(path: "M8 3.5 L6.5 16.5 M13.5 3.5 L12 16.5 M4 7.5 H16.5 M3.5 12.5 H16")
    static let template = Symbol(path: "M5 3.5 H12 L15 6.5 V16.5 H5 Z M12 3.5 V6.5 H15 M7.5 10 H12.5 M7.5 13 H12.5")
}

// MARK: Tags

extension Component {
    /// The tags, in CATEGORIES as the standard says, which others read too.
    var tags: [String] {
        all("CATEGORIES").flatMap { Self.splitList($0.value) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.uniqued
    }
    mutating func setTags(_ tags: [String]) {
        properties.removeAll { $0.name == "CATEGORIES" }
        let clean = tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.uniqued
        if !clean.isEmpty { properties.append(Property("CATEGORIES", clean.map { $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: ";", with: "\\;") }.joined(separator: ","))) }
    }
    /// A list with commas, of which some may be escaped.
    static func splitList(_ value: String) -> [String] {
        var out: [String] = [], now = "", escaped = false
        for c in value {
            if escaped { now.append(c == "n" || c == "N" ? "\n" : c); escaped = false }
            else if c == "\\" { escaped = true }
            else if c == "," { out.append(now); now = "" }
            else { now.append(c) }
        }
        out.append(now)
        return out
    }
    var section: String? { let s = text("X-LARKSPUR-SECTION"); return s.isEmpty ? nil : s }
    mutating func setSection(_ id: String?) { self["X-LARKSPUR-SECTION"] = id.map { Property("X-LARKSPUR-SECTION", $0) } }
}
extension Array where Element == String {
    /// Each once, the first time it comes, whatever its case.
    var uniqued: [String] { var seen = Set<String>(); return filter { seen.insert($0.lowercased()).inserted } }
}

enum Hashtags {
    /// A tag as it is kept: without its #, and without spaces.
    static func clean(_ name: String) -> String { String(name.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }).replacingOccurrences(of: " ", with: "-") }
    /// The tags written into words, as “#home”, and the words without them.
    static func take(_ text: String) -> (text: String, tags: [String]) {
        var tags: [String] = [], words: [Substring] = []
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            if word.count > 1, word.first == "#", let rest = Optional(word.dropFirst()), rest.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), rest.contains(where: \.isLetter) {
                tags.append(String(rest))
            } else { words.append(word) }
        }
        let rest = words.joined(separator: " ").replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
        return (tags.isEmpty ? text : rest, tags.uniqued)
    }
}

// MARK: Groceries

/// The sections of a shop, and what is found in them.
enum Groceries {
    enum Aisle: String, CaseIterable {
        case produce, bakery, meat, seafood, dairy, deli, frozen, pantry, spices, drinks, snacks, household, care, baby, pets
        var title: String {
            switch self {
            case .produce: tr("Produce"); case .bakery: tr("Bread & Bakery"); case .meat: tr("Meat"); case .seafood: tr("Fish & Seafood")
            case .dairy: tr("Dairy, Eggs & Cheese"); case .deli: tr("Deli"); case .frozen: tr("Frozen Foods"); case .pantry: tr("Pantry")
            case .spices: tr("Spices & Baking"); case .drinks: tr("Drinks"); case .snacks: tr("Snacks & Sweets"); case .household: tr("Household")
            case .care: tr("Personal Care"); case .baby: tr("Baby"); case .pets: tr("Pets")
            }
        }
    }
    /// Words in English, German, French and Spanish, as they begin.
    private static let words: [Aisle: [String]] = [
        .produce: ["apple", "banana", "orange", "lemon", "lime", "grape", "berr", "strawberr", "blueberr", "raspberr", "cherr", "peach", "pear", "plum", "melon", "watermelon", "mango", "pineapple", "kiwi", "avocado", "tomato", "potato", "onion", "garlic", "carrot", "lettuce", "salad", "spinach", "kale", "cabbage", "broccoli", "cauliflower", "cucumber", "zucchini", "courgette", "pepper", "chili", "mushroom", "celery", "leek", "corn", "pea", "bean sprout", "herb", "parsley", "basil", "cilantro", "coriander", "mint", "ginger", "fruit", "vegetable", "veggie", "radish", "beet", "squash", "pumpkin", "asparagus", "artichoke", "fennel", "rhubarb", "apfel", "äpfel", "birne", "zitrone", "traube", "erdbeer", "kirsche", "tomate", "kartoffel", "zwiebel", "knoblauch", "karotte", "möhre", "salat", "gurke", "paprika", "pilz", "obst", "gemüse", "kräuter", "pomme", "poire", "citron", "raisin", "fraise", "cerise", "tomate", "pomme de terre", "oignon", "ail", "carotte", "laitue", "concombre", "poivron", "champignon", "fruit", "légume", "manzana", "plátano", "naranja", "limón", "uva", "fresa", "cereza", "tomate", "patata", "cebolla", "ajo", "zanahoria", "lechuga", "pepino", "pimiento", "champiñón", "fruta", "verdura"],  // the same in every language: words to look for
        .bakery: ["bread", "baguette", "bagel", "bun", "roll", "croissant", "muffin", "cake", "pie", "toast", "tortilla", "pita", "brioche", "donut", "doughnut", "brot", "brötchen", "semmel", "kuchen", "brezel", "pain", "gâteau", "tarte", "pan", "bollo", "pastel", "tarta"],  // the same in every language: words to look for
        .meat: ["chicken", "beef", "steak", "pork", "bacon", "ham", "sausage", "lamb", "turkey", "mince", "ground beef", "meat", "hähnchen", "huhn", "rind", "schwein", "speck", "schinken", "wurst", "würstchen", "hackfleisch", "fleisch", "poulet", "bœuf", "boeuf", "porc", "jambon", "saucisse", "viande", "pollo", "ternera", "cerdo", "jamón", "salchicha", "carne"],  // the same in every language: words to look for
        .seafood: ["fish", "salmon", "tuna", "cod", "shrimp", "prawn", "crab", "lobster", "mussel", "oyster", "sardine", "trout", "fisch", "lachs", "thunfisch", "garnele", "poisson", "saumon", "thon", "crevette", "pescado", "salmón", "atún", "gamba", "camarón"],  // the same in every language: words to look for
        .dairy: ["milk", "cheese", "butter", "yogurt", "yoghurt", "cream", "egg", "cottage", "mozzarella", "parmesan", "cheddar", "feta", "quark", "milch", "käse", "joghurt", "sahne", "eier", "ei ", "lait", "fromage", "beurre", "yaourt", "crème", "œuf", "oeuf", "leche", "queso", "mantequilla", "yogur", "nata", "huevo"],  // the same in every language: words to look for
        .deli: ["salami", "hummus", "olive", "pâté", "pate", "prosciutto", "aufschnitt", "oliven", "olive", "aceituna", "embutido", "fiambre"],  // the same in every language: words to look for
        .frozen: ["frozen", "ice cream", "pizza", "fries", "ice", "tiefkühl", "eis", "pommes", "surgelé", "glace", "congelad", "helado"],  // the same in every language: words to look for
        .pantry: ["rice", "pasta", "spaghetti", "noodle", "flour", "sugar", "oil", "vinegar", "sauce", "ketchup", "mustard", "mayo", "cereal", "oat", "muesli", "granola", "honey", "jam", "peanut butter", "bean", "lentil", "chickpea", "soup", "can", "stock", "broth", "coffee", "tea", "nut", "almond", "reis", "nudel", "mehl", "zucker", "öl", "essig", "soße", "senf", "müsli", "haferflocken", "honig", "marmelade", "bohne", "linse", "kaffee", "tee", "nuss", "riz", "pâtes", "farine", "sucre", "huile", "vinaigre", "moutarde", "céréale", "miel", "confiture", "haricot", "lentille", "café", "thé", "arroz", "pasta", "fideo", "harina", "azúcar", "aceite", "vinagre", "salsa", "mostaza", "cereal", "miel", "mermelada", "judía", "lenteja", "garbanzo", "café", "té"],  // the same in every language: words to look for
        .spices: ["salt", "pepper", "cinnamon", "paprika", "cumin", "curry", "oregano", "thyme", "vanilla", "baking", "yeast", "spice", "salz", "pfeffer", "zimt", "hefe", "backpulver", "gewürz", "sel", "poivre", "cannelle", "levure", "épice", "sal", "pimienta", "canela", "levadura", "especia"],  // the same in every language: words to look for
        .drinks: ["water", "juice", "soda", "cola", "beer", "wine", "lemonade", "sparkling", "drink", "wasser", "saft", "bier", "wein", "limonade", "eau", "jus", "bière", "vin", "agua", "zumo", "jugo", "cerveza", "vino", "refresco"],  // the same in every language: words to look for
        .snacks: ["chips", "crisps", "chocolate", "cookie", "biscuit", "candy", "sweets", "popcorn", "cracker", "pretzel", "gum", "schokolade", "keks", "plätzchen", "süßigkeit", "chocolat", "biscuit", "bonbon", "chocolate", "galleta", "caramelo", "patatas fritas"],  // the same in every language: words to look for
        .household: ["paper towel", "toilet paper", "tissue", "detergent", "dish soap", "soap", "sponge", "trash bag", "bin bag", "foil", "battery", "batteries", "light bulb", "cleaner", "bleach", "laundry", "napkin", "candle", "toilettenpapier", "küchenrolle", "spülmittel", "waschmittel", "müllbeutel", "batterie", "papier toilette", "essuie-tout", "lessive", "liquide vaisselle", "papel higiénico", "detergente", "lavavajillas", "bolsa de basura", "pila"],  // the same in every language: words to look for
        .care: ["shampoo", "conditioner", "toothpaste", "toothbrush", "deodorant", "razor", "lotion", "sunscreen", "tampon", "pad", "floss", "makeup", "zahnpasta", "zahnbürste", "duschgel", "sonnencreme", "dentifrice", "brosse à dents", "déodorant", "crème solaire", "champú", "pasta de dientes", "cepillo de dientes", "desodorante", "protector solar"],  // the same in every language: words to look for
        .baby: ["diaper", "nappy", "nappies", "wipes", "baby", "formula", "windel", "feuchttücher", "couche", "lingette", "pañal", "toallitas"],  // the same in every language: words to look for
        .pets: ["dog food", "cat food", "litter", "pet", "kibble", "hundefutter", "katzenfutter", "katzenstreu", "croquette", "litière", "comida para perro", "comida para gato", "arena"],  // the same in every language: words to look for
    ]
    /// Where it is found, or nil if nobody knows.
    static func aisle(of title: String) -> Aisle? {
        let t = " " + title.lowercased().folding(options: [.widthInsensitive], locale: nil) + " "
        var best: (Aisle, Int)?
        for aisle in Aisle.allCases {
            for word in words[aisle] ?? [] where t.contains(" " + word) {
                // The longest word that fits says most: “peanut butter” is not butter.
                if best == nil || word.count > best!.1 { best = (aisle, word.count) }
            }
        }
        return best?.0
    }
}
