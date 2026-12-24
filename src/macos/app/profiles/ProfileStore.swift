import Foundation

/// Local persistence is deliberately independent of the portable JSON schema.
struct ProfileStore {
    private let defaults: UserDefaults
    private let key = "connections"

    init(defaults: UserDefaults) { self.defaults = defaults }

    func load() -> [Profile] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Profile].self, from: data)) ?? []
    }

    func save(_ profiles: [Profile]) throws {
        let data = try JSONEncoder().encode(profiles)
        defaults.set(data, forKey: key)
    }
}
