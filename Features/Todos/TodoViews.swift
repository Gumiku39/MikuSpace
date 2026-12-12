import SwiftUI

struct TodaySection: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: Todo?
    var now: Date
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HomeSectionHeader(title: "今日待办") {
                Button(action: showAll) {
                    HomeActionLabel(title: "全部", symbol: "chevron.right")
                }
                .buttonStyle(HomeActionButtonStyle())
                .accessibilityLabel("全部待办")
            }
            let todos = store.data.todayTodos(at: now).prefix(5)
            if todos.isEmpty {
                Text("今天没有待办").foregroundStyle(.secondary).frame(minHeight: 44)
            }
            ForEach(todos) { todo in
                TodoRow(todo: todo, now: now, onHome: true) { selection = todo }
                if todos.last?.id != todo.id { SectionRule().padding(.leading, 31) }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: store.data.todayTodos(at: now).prefix(5).map(\.id))
        .sheet(item: $selection) { todo in
            NavigationStack { TodoEditor(todo: todo) }
        }
    }
}

struct TodoList: View {
    @Environment(SpaceStore.self) private var store
    @State private var selection: Todo?
    @State private var addsTodo = false
    @State private var query = ""

    private var matchingTodos: [Todo] {
        store.data.orderedTodos.filter {
            query.isEmpty || $0.title.localizedStandardContains(query) || $0.notes.localizedStandardContains(query)
        }
    }

    private enum Bucket: Int, CaseIterable {
        case overdue, today, tomorrow, future, undated, completed

        var title: String {
            switch self {
            case .overdue: "已逾期"
            case .today: "今天"
            case .tomorrow: "明天"
            case .future: "之后"
            case .undated: "未设日期"
            case .completed: "已完成"
            }
        }

        static func group(_ todo: Todo, at now: Date) -> Bucket {
            if todo.completedAt != nil { return .completed }
            guard let due = todo.dueDate else { return .undated }
            let calendar = Calendar.current
            if calendar.isDate(due, inSameDayAs: now) { return .today }
            if due < now { return .overdue }
            return calendar.isDateInTomorrow(due) ? .tomorrow : .future
        }
    }

    var body: some View {
        let now = Date.now
        let groups = Dictionary(grouping: matchingTodos) { Bucket.group($0, at: now) }
        List {
            if groups.isEmpty {
                Text(query.isEmpty ? "还没有待办" : "没有符合条件的待办")
                    .foregroundStyle(.secondary)
            }
            ForEach(Bucket.allCases, id: \.rawValue) { bucket in
                if let items = groups[bucket] {
                    Section {
                        ForEach(items) { todo in
                            TodoRow(todo: todo, now: now) { selection = todo }
                        }
                    } header: {
                        Text(bucket.title).font(.headline).foregroundStyle(.primary)
                    }
                    .listRowBackground(SpaceStyle.homeSurface)
                }
            }
        }
        .listStyle(.insetGrouped)
        .spaceList()
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索待办")
        .navigationTitle("全部待办")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("新增待办", systemImage: "plus") { addsTodo = true }
            }
        }
        .sheet(item: $selection) { todo in
            NavigationStack { TodoEditor(todo: todo) }
        }
        .sheet(isPresented: $addsTodo) {
            NavigationStack { TodoEditor() }
        }
        .modifier(SpaceSheet())
    }
}

struct TodoRow: View {
    @Environment(SpaceStore.self) private var store
    let todo: Todo
    let now: Date
    var onHome = false
    let edit: () -> Void

    var body: some View {
        HStack(spacing: onHome ? 0 : 8) {
            Button {
                Task { await store.toggle(todo) }
            } label: {
                Image(systemName: todo.completedAt == nil ? "circle" : "checkmark.circle.fill")
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(todo.completedAt == nil ? .secondary : SpaceStyle.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .sensoryFeedback(.selection, trigger: todo.completedAt)
            .disabled(store.isWriting)
            .accessibilityLabel(todo.completedAt == nil ? "完成 \(todo.title)" : "重新打开 \(todo.title)")
            .accessibilityIdentifier("todo-toggle-\(todo.title)")
            Button(action: edit) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(todo.title)
                            .strikethrough(todo.completedAt != nil)
                            .foregroundStyle(todo.completedAt == nil ? .primary : .secondary)
                            .fontWeight(onHome ? .medium : .regular)
                        if let detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(isOverdue ? Color.orange : SpaceStyle.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: onHome ? (detail == nil ? 44 : 50) : 46)
                .contentShape(Rectangle())
            }
            .contextMenu {
                if todo.completedAt == nil {
                    Button("延期到明天", systemImage: "calendar.badge.clock") {
                        Task { await store.postpone(todo) }
                    }
                    .disabled(store.isWriting)
                }
                Button("编辑", systemImage: "pencil", action: edit)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, onHome ? -13 : 0)
    }

    private var detail: String? {
        let calendar = Calendar.current
        if let due = todo.dueDate, !calendar.isDate(due, inSameDayAs: now) {
            return due.formatted(.dateTime.month().day())
        }
        if let reminder = todo.reminderAt, calendar.isDate(reminder, inSameDayAs: now) {
            let time = reminder.formatted(.dateTime.hour().minute().locale(Locale(identifier: "zh_CN")))
            return time + " 提醒"
        }
        return nil
    }

    private var isOverdue: Bool {
        guard let due = todo.dueDate, todo.completedAt == nil else { return false }
        return due < Calendar.current.startOfDay(for: now)
    }
}
