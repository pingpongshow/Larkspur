/// Those who want to know of changes. Each is told for as long as it keeps
/// what it got.
public final class Observation {
    fileprivate let change: () -> Void
    fileprivate init(_ change: @escaping () -> Void) { self.change = change }
}

public final class Observers {
    private struct Weak { weak var value: Observation? }
    private var all: [Weak] = []
    public init() {}
    public func add(_ change: @escaping () -> Void) -> Observation {
        let new = Observation(change)
        all.removeAll { $0.value == nil }
        all.append(Weak(value: new))
        return new
    }
    public func tell() { for one in all { one.value?.change() } }
    var isEmpty: Bool { all.allSatisfy { $0.value == nil } }
}
