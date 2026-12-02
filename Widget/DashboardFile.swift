import Foundation

enum DashboardFile {
    static let group = "group.com.gugumiku.mikuspace.widget"
    static let kind = "MikuSpace.Today"

    static var url: URL? {
        let bundled = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let candidates = bundled + profileGroups() + [group]
        for id in candidates where id == group || id.hasPrefix(group + ".") {
            if let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
                return directory.appendingPathComponent("MikuDashboard.json")
            }
        }
        return nil
    }

    static func read() -> [WidgetDashboard] {
        guard let url, let bytes = try? Data(contentsOf: url),
              let dashboard = try? JSONDecoder().decode([WidgetDashboard].self, from: bytes) else { return [] }
        return dashboard
    }

    private static func profileGroups() -> [String] {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let bytes = try? Data(contentsOf: url),
              let head = bytes.range(of: Data("<?xml".utf8)),
              let tail = bytes.range(of: Data("</plist>".utf8), in: head.lowerBound..<bytes.endIndex),
              let profile = try? PropertyListSerialization.propertyList(
                  from: Data(bytes[head.lowerBound..<tail.upperBound]), format: nil
              ) as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any] else { return [] }
        return entitlements["com.apple.security.application-groups"] as? [String] ?? []
    }
}
