import SwiftUI

struct TodaySection: View {
    @Environment(SpaceStore.self) private var store
    @State private var selection: Todo?
    var now: Date
    let showAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("今日待办").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("查看全部", action: showAll)
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
            let todos = store.data.todayTodos(at: now).prefix(5)
            if todos.isEmpty {
                Text("今天没有待办").foregroundStyle(.secondary).frame(minHeight: 44)
            }
            ForEach(todos) { todo in
                TodoRow(todo: todo, now: now) { selection = todo }
                if todos.last?.id != todo.id { SectionRule().padding(.leading, 48) }
            }
        }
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

    var body: some View {
        List {
            if matchingTodos.isEmpty {
                Text(query.isEmpty ? "还没有待办" : "没有符合条件的待办")
                    .foregroundStyle(.secondary)
            }
            ForEach(matchingTodos) { todo in
                TodoRow(todo: todo, now: .now) { selection = todo }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "搜索待办")
        .navigationTitle("全部待办")
        .navigationBarTitleDisplayMode(.inline)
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
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                Task { await store.toggle(todo) }
            } label: {
                Image(systemName: todo.completedAt == nil ? "circle" : "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(todo.completedAt == nil ? .secondary : SpaceStyle.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(store.isWriting)
            .accessibilityLabel(todo.completedAt == nil ? "完成 \(todo.title)" : "重新打开 \(todo.title)")
            .accessibilityIdentifier("todo-toggle-\(todo.title)")
            Button(action: edit) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(todo.title)
                            .strikethrough(todo.completedAt != nil)
                            .foregroundStyle(todo.completedAt == nil ? .primary : .secondary)
                        if let due = todo.dueDate, !Calendar.current.isDate(due, inSameDayAs: now) {
                            Text(due.formatted(.dateTime.month().day()))
                                .font(.caption)
                                .foregroundStyle(due < now && todo.completedAt == nil ? Color.orange : SpaceStyle.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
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
    }
}
