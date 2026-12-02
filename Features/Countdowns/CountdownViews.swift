import SwiftUI

struct CountdownHomeSection: View {
    @Environment(SpaceStore.self) private var store
    @State private var expanded = false
    @State private var selected: Countdown?
    let now: Date
    let showAll: () -> Void

    var body: some View {
        let events = store.data.upcomingCountdowns(at: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("重要倒计时").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if events.count > 1 {
                    Button(expanded ? "收起" : "共 \(events.count) 项 ⌄") { expanded.toggle() }
                }
                Button("全部", action: showAll)
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
            ForEach(events.prefix(expanded ? events.count : 1)) { event in
                Button {
                    selected = event
                } label: {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text(event.title).font(.title3).fixedSize()
                            Spacer()
                            CountdownDays(event: event, now: now, prominent: true)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text(event.title).font(.title3)
                            CountdownDays(event: event, now: now, prominent: true)
                        }
                    }
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
            if events.isEmpty {
                Text("暂无临近事项").foregroundStyle(.secondary).frame(minHeight: 44)
            }
        }
        .sheet(item: $selected) { event in
            NavigationStack { CountdownDetail(id: event.id) }
        }
    }
}

struct CountdownDays: View {
    let event: Countdown
    let now: Date
    var prominent = false

    var body: some View {
        let days = event.daysRemaining(at: now)
        if days == 0 {
            Text("今天").font(prominent ? .title2.bold() : .headline).foregroundStyle(SpaceStyle.accent)
        } else if days < 0 {
            Text("已过 \(abs(days)) 天").foregroundStyle(.secondary)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(days.formatted())
                    .font(prominent ? .largeTitle.bold() : .headline)
                    .monospacedDigit()
                    .foregroundStyle(SpaceStyle.accent)
                Text("天").font(.subheadline)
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
