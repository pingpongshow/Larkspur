import Foundation
@_spi(Shell) import LarkspurKit

/// The files on the desktop: which there are, and where each of them lies.
public struct DesktopSettings: Codable, Equatable {
    /// Where an icon is: from the side where reading ends and from the top, in
    /// points, so that it stays near its corner on a screen of another size.
    public struct Spot: Codable, Equatable {
        public var x, y: Double
        /// The name of another screen than the first one.
        public var screen: String?
        public init(x: Double, y: Double, screen: String? = nil) { (self.x, self.y, self.screen) = (x, y, screen) }
    }
    public var showsFiles = true, showsDisks = true
    public var iconSize = 64.0
    /// Nil while the user arranges them.
    public var sorting: FileOrder.Key?
    /// They line up where they are dropped.
    public var snaps = true
    /// Files are gathered into piles, which open in place.
    public var usesStacks = false
    public var stacksBy = DesktopStacks.Key.kind
    /// A click on the wallpaper moves the windows aside, and the next one brings them back.
    public var clickShowsDesktop = true
    /// By name.
    public var spots: [String: Spot] = [:]

    public static let store = SettingsStore("desktop", initial: DesktopSettings())
    public static let sizes = 32.0...128.0
    /// So many places of files that are gone are remembered, as they may come back.
    static let most = 1000

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.showsFiles, &showsFiles); get(.showsDisks, &showsDisks); get(.iconSize, &iconSize); get(.snaps, &snaps); get(.spots, &spots); get(.usesStacks, &usesStacks); get(.stacksBy, &stacksBy); get(.clickShowsDesktop, &clickShowsDesktop)
        sorting = try? c.decode(FileOrder.Key.self, forKey: .sorting)
        iconSize = iconSize.isFinite ? max(Self.sizes.lowerBound, min(Self.sizes.upperBound, iconSize)) : 64
        spots = spots.filter { $0.value.x.isFinite && $0.value.y.isFinite }
    }

    /// Remembers places. `names` are those of all files that are there.
    public mutating func keep(_ new: [String: Spot], among names: Set<String>) {
        spots.merge(new) { $1 }
        if spots.count > Self.most + names.count { spots = spots.filter { names.contains($0.key) } }
    }
}

/// Places in columns, beginning at the top where reading ends.
public struct DesktopGrid: Equatable {
    /// The part of the screen that is free, and one place.
    public var area: Rect, cell: Size
    public var isMirrored: Bool
    public init(area: Rect, cell: Size, isMirrored: Bool = false) { (self.area, self.cell, self.isMirrored) = (area, cell, isMirrored) }

    public var rows: Int { max(1, Int(area.height / cell.height)) }
    public var columns: Int { max(1, Int(area.width / cell.width)) }
    public var count: Int { rows * columns }

    /// The corner of a place. Those that no longer fit lie over the others, a
    /// little aside.
    public func point(_ index: Int) -> Point {
        let (round, place) = (index / count, index % count), aside = Double(round % 5) * 12
        let x = Double(place / rows) * cell.width + aside, y = area.y + Double(place % rows) * cell.height + aside
        return Point(isMirrored ? area.x + x : area.x + area.width - cell.width - x, y)
    }
    /// The place that is nearest to a corner and not taken.
    public func free(near p: Point, taken: [Point]) -> Point {
        let places = (0..<count).map(point)
        func distance(_ q: Point) -> Double { (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y) }
        return places.filter { !covers($0, taken) }.min { distance($0) < distance($1) } ?? clamp(p)
    }
    /// The first one that is not taken.
    public func firstFree(_ taken: [Point]) -> Point {
        (0..<count).lazy.map(point).first { !covers($0, taken) } ?? point(taken.count)
    }
    /// Something is there already, or nearly there.
    public func covers(_ p: Point, _ taken: [Point]) -> Bool { taken.contains { abs($0.x - p.x) < cell.width * 0.6 && abs($0.y - p.y) < cell.height * 0.6 } }
    /// Where all of it can be seen.
    public func clamp(_ p: Point) -> Point {
        Point(max(area.x, min(area.x + area.width - cell.width, p.x)), max(area.y, min(area.y + area.height - cell.height, p.y)))
    }

    public func spot(_ p: Point, screen: String?) -> DesktopSettings.Spot {
        DesktopSettings.Spot(x: isMirrored ? p.x - area.x : area.x + area.width - cell.width - p.x, y: p.y - area.y, screen: screen)
    }
    public func point(_ spot: DesktopSettings.Spot) -> Point {
        clamp(Point(isMirrored ? area.x + spot.x : area.x + area.width - cell.width - spot.x, area.y + spot.y))
    }

    /// Where files are that have no place yet, or have lost it to another one.
    public func arrange(_ names: [String], _ spots: [String: DesktopSettings.Spot], near start: Point? = nil) -> [String: Point] {
        var out: [String: Point] = [:]
        for name in names { if let spot = spots[name] { out[name] = point(spot) } }
        var taken = Array(out.values)
        for name in names where out[name] == nil {
            let place = start.map { free(near: $0, taken: taken) } ?? firstFree(taken)
            out[name] = place
            taken.append(place)
        }
        return out
    }
}
