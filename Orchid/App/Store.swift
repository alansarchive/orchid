import Foundation

/// Orchid's own data. It lives under the app's bundle id, so Beta and the final app never share a file.
struct OrchidData: Codable {
    var areas: [Area] = OrchidData.starterAreas
    var routine: [RoutineBlock] = []
    var sleep: [SleepTimes] = []
    var tasks: [OrchidTask] = []
    /// Which area the tasks in a Craft document belong to, by the document's id, and by words in its name or the task's.
    var craftAreas: [String: String]?
    var craftWords: [Words]?
    struct Words: Codable, Hashable { var words: String, area: String }

    static let starterAreas = [
        Area(key: "work", name: "Work", color: "#8fd3ff", task: true),
        Area(key: "school", name: "School", color: "#ffd479", task: true),
        Area(key: "personal", name: "Personal", color: "#d9c6ff", task: true),
        Area(key: "misc", name: "Miscellaneous", color: "#a9c3da", task: true),
    ]
}

final class Store {
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Bundle.main.bundleIdentifier ?? "orchid", isDirectory: true)
    private func file(_ name: String) -> URL { Self.folder.appendingPathComponent(name + ".json") }
    private let queue = DispatchQueue(label: "orchid.store")
    /// Files that couldn't be read. Nothing is saved to them, so a file we don't understand is never overwritten.
    private var unread: Set<String> = []
    private(set) var problem: String?

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
    }

    func load() -> OrchidData { load("orchid", or: OrchidData()) }
    func save(_ data: OrchidData) { save(data, "orchid") }

    func load<T: Decodable>(_ name: String, or empty: T) -> T {
        guard FileManager.default.fileExists(atPath: file(name).path) else { return empty }
        do {
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: file(name)))
        } catch {
            unread.insert(name)
            problem = "Orchid couldn't read its saved data, so changes aren't being saved. The file is untouched."
            return empty
        }
    }

    func save<T: Encodable>(_ data: T, _ name: String) {
        guard !unread.contains(name) else { return }
        let file = file(name)
        queue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let bytes = try? encoder.encode(data) { try? bytes.write(to: file, options: .atomic) }
        }
    }

    func flush() { queue.sync {} }
}
