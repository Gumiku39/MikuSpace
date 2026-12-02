import Foundation

enum DashboardDestination: String, Codable, Sendable {
    case tasks, countdowns, spending

    var url: URL { URL(string: "mikuspace://widget/" + rawValue)! }
}

struct WidgetDashboard: Codable, Equatable, Sendable {
    struct Deadline: Codable, Equatable, Sendable {
        let title: String
        let date: Date
        let destination: DashboardDestination
    }

    let day: Date
    let taskCount: Int
    let deadline: Deadline?
    let budgetBalance: Int64?
}

