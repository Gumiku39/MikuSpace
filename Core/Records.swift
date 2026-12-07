import Foundation

struct Todo: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var notes = ""
    var dueDate: Date? = nil
    var reminderAt: Date? = nil
    var eventID: UUID? = nil
    var completedAt: Date? = nil
    var createdAt = Date()
}

struct Countdown: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title = ""
    var notes = ""
    var targetDate = Date()
    var reminderAt: Date? = nil
}

enum HomeModule: String, Codable, Identifiable, CaseIterable, Sendable {
    case todos, countdowns, footprints

    var id: Self { self }

    var title: String {
        switch self {
        case .todos: "今日待办"
        case .countdowns: "重要倒计时"
        case .footprints: "足迹地图"
        }
    }
}

struct HomeLayout: Codable, Equatable, Sendable {
    var order = HomeModule.allCases
    var hidden: Set<HomeModule> = []

    private enum CodingKeys: String, CodingKey { case order, hidden }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let storedOrder = try values.decode([String].self, forKey: .order)
        let storedHidden = try values.decode(Set<String>.self, forKey: .hidden)

        func module(_ raw: String, key: CodingKeys) throws -> HomeModule {
            guard let result = HomeModule(rawValue: raw) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: values,
                                                       debugDescription: "Unknown home module: \(raw)")
            }
            return result
        }

        order = try storedOrder.map { try module($0 == "spending" ? "footprints" : $0, key: .order) }
        // The new map starts visible even if the old spending card was hidden.
        hidden = try Set(storedHidden.subtracting(["spending"]).map { try module($0, key: .hidden) })
    }

    var visible: [HomeModule] { order.filter { !hidden.contains($0) } }
}

struct SpaceData: Codable, Equatable, Sendable {
    var homeLayout: HomeLayout? = nil
    var todos: [Todo] = []
    var countdowns: [Countdown] = []
    var subscriptions: [Subscription]? = nil
    var footprints: [Footprint]? = nil

}

extension Array where Element: Identifiable {
    mutating func upsert(_ element: Element) {
        if let index = firstIndex(where: { $0.id == element.id }) {
            self[index] = element
        } else {
            append(element)
        }
    }
}
