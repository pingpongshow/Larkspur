/// What plays, what was played, and what comes next.
struct Queue: Equatable {
    enum Repeat: String, Codable { case off, all, one }
    struct Item: Equatable { var id: Int, song: Song }
    private(set) var items: [Item] = [], position: Int?
    private(set) var shuffles = false
    var repeats = Repeat.off
    private var last = 0
    /// How they stood before shuffling.
    private var order: [Int] = []

    var current: Song? { position.map { items[$0].song } }
    var coming: ArraySlice<Item> { position.map { items[($0 + 1)...] } ?? items[...] }
    private mutating func make(_ songs: [Song]) -> [Item] { songs.map { last += 1; return Item(id: last, song: $0) } }

    /// Without a place a shuffled list begins anywhere.
    mutating func start<G: RandomNumberGenerator>(_ songs: [Song], at index: Int?, shuffled: Bool, _ random: inout G) {
        items = make(songs)
        (order, shuffles, position) = (items.map(\.id), shuffled, songs.isEmpty ? nil : min(max(index ?? 0, 0), songs.count - 1))
        guard shuffled, let at = position else { return }
        if index == nil { items.shuffle(using: &random); position = 0; return }
        let first = items.remove(at: at)
        items.shuffle(using: &random)
        items.insert(first, at: 0)
        position = 0
    }
    mutating func start(_ songs: [Song], at index: Int? = nil, shuffled: Bool = false) { var r = SystemRandomNumberGenerator(); start(songs, at: index, shuffled: shuffled, &r) }

    /// What is heard goes on; only what comes after it changes its place.
    mutating func shuffle<G: RandomNumberGenerator>(_ on: Bool, _ random: inout G) {
        guard on != shuffles else { return }
        shuffles = on
        guard let at = position else { return }
        let now = items[at].id
        if on {
            let first = items.remove(at: at)
            items.shuffle(using: &random)
            items.insert(first, at: 0)
        } else {
            let places = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
            items.sort { places[$0.id] ?? 0 < places[$1.id] ?? 0 }
        }
        position = items.firstIndex { $0.id == now }
    }
    mutating func shuffle(_ on: Bool) { var r = SystemRandomNumberGenerator(); shuffle(on, &r) }

    /// Where it goes on by itself, without doing it. Nil at the end.
    func next(byItself: Bool) -> Int? {
        guard let at = position else { return nil }
        if byItself, repeats == .one { return at }
        return at + 1 < items.count ? at + 1 : repeats == .off && byItself ? nil : repeats == .off ? nil : 0
    }
    var previous: Int? { position.flatMap { $0 > 0 ? $0 - 1 : repeats == .all ? items.count - 1 : nil } }
    mutating func go(to index: Int?) { position = index.flatMap { items.indices.contains($0) ? $0 : nil } }

    mutating func playNext(_ songs: [Song]) { insert(songs, at: position.map { $0 + 1 } ?? 0) }
    mutating func append(_ songs: [Song]) { insert(songs, at: items.count) }
    private mutating func insert(_ songs: [Song], at index: Int) {
        let new = make(songs), before = index > 0 ? items[index - 1].id : nil
        items.insert(contentsOf: new, at: index)
        order.insert(contentsOf: new.map(\.id), at: before.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
    }
    /// What is heard stays.
    mutating func remove(_ ids: Set<Int>) {
        let now = position.map { items[$0].id }
        items.removeAll { ids.contains($0.id) && $0.id != now }
        order.removeAll { ids.contains($0) && $0 != now }
        position = now.flatMap { n in items.firstIndex { $0.id == n } }
    }
    mutating func clearComing() { remove(Set(coming.map(\.id))) }
    /// Moves some of what comes to before another place, both counted among what comes.
    mutating func move(_ rows: [Int], before: Int) {
        let start = position.map { $0 + 1 } ?? 0, all = Array(items[start...]), chosen = rows.filter(all.indices.contains)
        guard !chosen.isEmpty else { return }
        let set = Set(chosen), moved = chosen.sorted().map { all[$0] }
        let head = all.indices.filter { $0 < before && !set.contains($0) }.map { all[$0] }, tail = all.indices.filter { $0 >= before && !set.contains($0) }.map { all[$0] }
        items.replaceSubrange(start..., with: head + moved + tail)
        if !shuffles { order = items.map(\.id) }
    }
    /// The same songs may have a new place or new names.
    mutating func update(_ change: (Song) -> Song) { for i in items.indices { items[i].song = change(items[i].song) } }
}
