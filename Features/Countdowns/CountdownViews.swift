import SwiftUI

struct CountdownHomeSection: View {
    @Environment(SpaceStore.self) private var store
    @State private var expanded = false
    @State private var selected: Countdown?
    let now: Date
    let showAll: () -> Void

    var body: some View {
        let events = store.data.upcomingCountdowns(at: now)
        let visibleEvents = events.prefix(expanded ? events.count : 1)
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionHeader(title: "重要倒计时") {
                if events.count > 1 {
                    Button {
                        expanded.toggle()
                    } label: {
                        HomeActionLabel(
                            title: expanded ? "收起" : "共 \(events.count) 项",
                            symbol: expanded ? "chevron.up" : "chevron.down"
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "收起倒计时" : "展开 \(events.count) 项倒计时")
                    .accessibilityIdentifier("home-countdown-expand")
                } else {
                    allButton
                }
            }
            if events.isEmpty {
                Text("暂无临近事项").foregroundStyle(.secondary).frame(minHeight: 44)
            }
            ForEach(visibleEvents) { event in
                Button {
                    selected = event
                } label: {
                    HomeCountdownRow(event: event, now: now)
                }
                .buttonStyle(.plain)
                if event.id != visibleEvents.last?.id { SectionRule() }
            }
            if expanded && events.count > 1 {
                allButton.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .sheet(item: $selected) { event in
            NavigationStack { CountdownDetail(id: event.id) }
        }
    }

    private var allButton: some View {
        Button(action: showAll) {
            HomeActionLabel(title: "全部", symbol: "chevron.right")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全部倒计时")
    }
}

private struct HomeCountdownRow: View {
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var tileHeight: CGFloat = 51
    let event: Countdown
    let now: Date

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                eventDescription.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                CountdownDays(event: event, now: now, prominent: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                eventDescription
                CountdownDays(event: event, now: now, prominent: true)
            }
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var eventDescription: some View {
        let date = event.targetDate
        let locale = Locale(identifier: "zh_CN")
        let day = Calendar.current.component(.day, from: date)
        return HStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(date.formatted(.dateTime.month().locale(locale)))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(day.formatted(.number.precision(.integerLength(2))))
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
            }
            .frame(width: tileWidth, height: tileHeight)
            .background(SpaceStyle.homeSurface, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(date.formatted(.dateTime.month().day().locale(locale)))
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).font(.body.weight(.medium))
                Text(date.formatted(.dateTime.weekday(.wide).locale(locale)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct CountdownDays: View {
    @ScaledMetric(relativeTo: .largeTitle) private var figureSize: CGFloat = 49
    let event: Countdown
    let now: Date
    var prominent = false

    var body: some View {
        let days = event.daysRemaining(at: now)
        if days == 0 {
            Text("今天").font(prominent ? .title2.bold() : .headline)
                .foregroundStyle(prominent ? SpaceStyle.homeAccent : SpaceStyle.accent)
        } else if days < 0 {
            Text("已过 \(abs(days)) 天").foregroundStyle(.secondary)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(days.formatted())
                    .font(prominent ? .system(size: figureSize, weight: .semibold) : .headline)
                    .monospacedDigit()
                    .foregroundStyle(prominent ? SpaceStyle.homeAccent : SpaceStyle.accent)
                Text("天").font(.subheadline).foregroundStyle(.secondary)
            }
            .fixedSize()
            .accessibilityLabel("还有 \(days) 天")
        }
    }
}

struct CountdownList: View {
    @Environment(SpaceStore.self) private var store
    @State private var addsCountdown = false

    var body: some View {
        List {
            if store.data.countdowns.isEmpty {
                Text("还没有倒计时").foregroundStyle(.secondary)
            }
            let now = Date.now
            let upcoming = store.data.upcomingCountdowns(at: now)
            let past = store.data.countdowns
                .filter { $0.targetDate < Calendar.current.startOfDay(for: now) }
                .sorted { $0.targetDate > $1.targetDate }
            if !upcoming.isEmpty {
                Section("即将到来") { rows(upcoming, now: now) }
            }
            if !past.isEmpty {
                Section("已过去") { rows(past, now: now) }
            }
        }
        .navigationTitle("全部倒计时")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新增倒计时", systemImage: "plus") { addsCountdown = true }
            }
        }
        .sheet(isPresented: $addsCountdown) {
            NavigationStack { CountdownEditor() }
        }
        .modifier(SpaceSheet())
    }

    private func rows(_ events: [Countdown], now: Date) -> some View {
        ForEach(events) { event in
            NavigationLink {
                CountdownDetail(id: event.id, showsClose: false)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(event.title)
                        Text(event.targetDate.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    CountdownDays(event: event, now: now)
                }
            }
        }
    }
}

struct CountdownDetail: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var newTodo = false
    @State private var selectedTodo: Todo?
    let id: UUID
    var showsClose = true

    var body: some View {
        Group {
            if let event = store.data.countdowns.first(where: { $0.id == id }) {
                List {
                    Section {
                        LabeledContent("目标日期", value: event.targetDate.formatted(date: .long, time: .omitted))
                        if let reminder = event.reminderAt {
                            LabeledContent("提醒时间", value: reminder.formatted(date: .abbreviated, time: .shortened))
                        }
                        if !event.notes.isEmpty { Text(event.notes) }
                    }
                    Section("关联待办") {
                        ForEach(store.data.orderedTodos.filter { $0.eventID == id }) { todo in
                            TodoRow(todo: todo, now: .now) { selectedTodo = todo }
                        }
                        Button("添加待办", systemImage: "plus") { newTodo = true }
                    }
                }
                .navigationTitle(event.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if showsClose {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { dismiss() }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("编辑") { editing = true }
                    }
                }
                .sheet(isPresented: $editing, onDismiss: {
                    if !store.data.countdowns.contains(where: { $0.id == id }) { dismiss() }
                }) {
                    NavigationStack { CountdownEditor(event: event) }
                }
                .sheet(isPresented: $newTodo) {
                    NavigationStack { TodoEditor(todo: nil, eventID: id) }
                }
                .sheet(item: $selectedTodo) { todo in
                    NavigationStack { TodoEditor(todo: todo) }
                }
            } else {
                ContentUnavailableView("倒计时已删除", systemImage: "calendar")
            }
        }
        .modifier(EditFeedback())
    }
}
