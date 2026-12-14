/// Where things go that take up the same days or hours.
enum Arranging {
    /// Bars over the days of a week, each on the first line that is free for all
    /// its days. With too many for the lines that there are, those days say how
    /// many more there are, on their last line.
    static func week(_ spans: [ClosedRange<Int>], days: Int = 7, lines: Int) -> (line: [Int?], more: [Int]) {
        var taken: [Set<Int>] = Array(repeating: [], count: days), out: [Int?] = []
        for span in spans {
            let line = (0...).first { n in span.allSatisfy { !taken[$0].contains(n) } }!
            for day in span { taken[day].insert(line) }
            out.append(line)
        }
        func hidden(_ day: Int) -> Int { zip(spans, out).filter { $1 == nil && $0.contains(day) }.count }
        for (i, line) in out.enumerated() where line! >= max(0, lines) { out[i] = nil }
        // Hiding one needs the last line of all its days, which may hide others.
        while true {
            let crowded = (0..<days).filter { hidden($0) > 0 }
            guard let i = out.indices.first(where: { i in out[i].map { $0 >= lines - 1 } == true && crowded.contains { spans[i].contains($0) } }) else { break }
            out[i] = nil
        }
        return (out, (0..<days).map(hidden))
    }

    struct Place: Equatable { var column: Int, columns: Int, width: Int }
    /// Events side by side where they overlap, each as wide as there is room.
    static func columns(_ times: [Range<Double>]) -> [Place] {
        var out = Array(repeating: Place(column: 0, columns: 1, width: 1), count: times.count)
        let order = times.indices.sorted { (times[$0].lowerBound, -times[$0].upperBound) < (times[$1].lowerBound, -times[$1].upperBound) }
        var group: [Int] = [], ends: [Double] = [], end = -Double.infinity
        func finish() {
            for i in group {
                out[i].columns = ends.count
                // Up to the next one that is in the way.
                let next = group.filter { out[$0].column > out[i].column && times[$0].overlaps(times[i]) }.map { out[$0].column }.min() ?? ends.count
                out[i].width = next - out[i].column
            }
            (group, ends) = ([], [])
        }
        for i in order {
            if times[i].lowerBound >= end { finish(); end = -.infinity }
            if let free = ends.firstIndex(where: { $0 <= times[i].lowerBound }) { out[i].column = free; ends[free] = times[i].upperBound } else { out[i].column = ends.count; ends.append(times[i].upperBound) }
            group.append(i)
            end = max(end, times[i].upperBound)
        }
        finish()
        return out
    }
}
