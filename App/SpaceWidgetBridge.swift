import Foundation
import WidgetKit
import os

enum SpaceWidgetBridge {
    private static let logger = Logger(subsystem: "com.gugumiku.mikuspace", category: "widget")

    static func publish(_ data: SpaceData) {
        guard let url = DashboardFile.url else { return }
        let days = data.widgetDashboards(starting: .now)
        guard DashboardFile.read() != days else { return }
        do {
            try JSONEncoder().encode(days).write(to: url, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: DashboardFile.kind)
        } catch {
            logger.error("Could not update widget: \(error.localizedDescription, privacy: .public)")
        }
    }
}
