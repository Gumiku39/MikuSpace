import SwiftUI
import WidgetKit

private struct DashboardEntry: TimelineEntry {
    let date: Date
    let summary: WidgetDashboard?
}

private struct DashboardProvider: TimelineProvider {
    func placeholder(in context: Context) -> DashboardEntry {
        let date = Date.now
        let demo = WidgetDashboard(day: date, taskCount: 2,
                                   deadline: .init(title: "提交实验报告", date: date, destination: .tasks),
                                   budgetBalance: 3_250)
        return DashboardEntry(date: date, summary: demo)
    }

    func getSnapshot(in context: Context, completion: @escaping (DashboardEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        let date = Date.now
        completion(DashboardEntry(date: date, summary: today(in: DashboardFile.read(), now: date)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DashboardEntry>) -> Void) {
        let now = Date.now
        let days = DashboardFile.read()
        let calendar = Calendar.current
        var entries = [DashboardEntry(date: now, summary: today(in: days, now: now))]
        entries += days.filter { $0.day > now }.map { DashboardEntry(date: $0.day, summary: $0) }
        let refresh = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: entries.last?.date ?? now))
            ?? now.addingTimeInterval(86_400)
        entries.append(DashboardEntry(date: refresh, summary: nil))
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    private func today(in days: [WidgetDashboard], now: Date) -> WidgetDashboard? {
        days.first { Calendar.current.isDate($0.day, inSameDayAs: now) }
    }
}

@main
struct MikuSpaceTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DashboardFile.kind, provider: DashboardProvider()) { entry in
            DashboardView(summary: entry.summary)
        }
        .configurationDisplayName("Miku Space · 今天")
        .description("看看还有哪些待办、最近的截止事项和今天的预算。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct DashboardView: View {
    @Environment(\.widgetFamily) private var family
    let summary: WidgetDashboard?
    private let accent = Color(red: 0.33, green: 0.92, blue: 0.65)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Miku Space", systemImage: "circle.hexagongrid.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
            if let summary {
                if family == .systemMedium {
                    HStack(alignment: .top, spacing: 16) {
                        Link(destination: DashboardDestination.tasks.url) { taskCount(summary) }
                        Spacer(minLength: 0)
                        Link(destination: DashboardDestination.spending.url) { budget(summary) }
                    }
                    Link(destination: summary.deadline?.destination.url ?? DashboardDestination.countdowns.url) {
                        deadline(summary)
                    }
                } else {
                    taskCount(summary)
                    deadline(summary)
                    budget(summary)
                }
            } else {
                Spacer(minLength: 0)
                Text("打开 Miku Space").font(.subheadline.weight(.medium))
                Text("读取待办、截止事项和预算").font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white)
        .containerBackground(for: .widget) { Color(red: 0.06, green: 0.08, blue: 0.09) }
        .widgetURL(summary?.deadline?.destination.url ?? DashboardDestination.tasks.url)
    }

    private func taskCount(_ summary: WidgetDashboard) -> some View {
        Label("今日待办 \(summary.taskCount) 项", systemImage: "checkmark.circle")
            .font(.caption.weight(.medium))
            .lineLimit(1)
    }

    private func deadline(_ summary: WidgetDashboard) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let due = summary.deadline {
                Text(due.title).font(.caption.weight(.semibold)).lineLimit(1).privacySensitive()
                Text(due.date.formatted(.dateTime.month().day()))
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("暂无截止事项").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func budget(_ summary: WidgetDashboard) -> some View {
        Group {
            if let balance = summary.budgetBalance {
                let amount = (Decimal(abs(balance)) / 100)
                    .formatted(.currency(code: "CNY").locale(Locale(identifier: "zh_CN")))
                Text(balance < 0 ? "今日超支 \(amount)" : "今天可花 \(amount)")
                    .foregroundStyle(balance < 0 ? .orange : accent)
                    .privacySensitive()
            } else {
                Text("设置预算").foregroundStyle(.secondary)
            }
        }
        .font(.caption2)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}
