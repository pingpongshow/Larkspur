import Foundation
import LarkspurSystem

struct PlayerSettings: Codable, Equatable {
    var recent: [String] = []
    var volume = 1.0, countsDown = true, resumes = true
    /// Where one stopped in long films, the newest last.
    var places: [Place] = []
    struct Place: Codable, Equatable { var path: String, time: Double }
    /// The languages that were chosen last, for the next film.
    var soundLanguage = "", textLanguage = "", showsTexts = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ value: inout T) { if let new = try? c.decode(T.self, forKey: key) { value = new } }
        get(.recent, &recent); get(.volume, &volume); get(.countsDown, &countsDown); get(.resumes, &resumes); get(.places, &places)
        get(.soundLanguage, &soundLanguage); get(.textLanguage, &textLanguage); get(.showsTexts, &showsTexts)
        volume = volume.isFinite ? min(max(volume, 0), 1) : 1
    }
    static let store = SettingsStore("player", initial: PlayerSettings())
    static var now: PlayerSettings { store.settings }
    static func change(_ edit: (inout PlayerSettings) -> Void) { store.change(edit) }
    mutating func opened(_ path: String) { recent = Array(([path] + recent.filter { $0 != path }).prefix(15)) }
    /// Only where it is worth it: not in short films, nor at their beginning or end.
    mutating func left(_ path: String, at time: Double, of duration: Double) {
        places.removeAll { $0.path == path }
        if duration >= 300, time >= 20, time < duration * 0.96 { places = Array((places + [Place(path: path, time: time)]).suffix(200)) }
    }
    func place(of path: String) -> Double { resumes ? places.last { $0.path == path }?.time ?? 0 : 0 }
}
