import SwiftUI

struct TodoEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Todo
    @State private var deletes = false
    @State private var saving = false
    let original: Todo?

    init(todo: Todo? = nil, eventID: UUID? = nil) {
        original = todo
        _draft = State(initialValue: todo ?? Todo(dueDate: .now, eventID: eventID))
    }

    var body: some View {
        Form {
            Section("事项") {
                TextField("待办名称", text: $draft.title)
                    .accessibilityIdentifier("todo-title")
                TextField("备注", text: $draft.notes, axis: .vertical).lineLimit(2...5)
            }
            Section("时间") {
                Toggle("截止日期", isOn: Binding(
                    get: { draft.dueDate != nil },
                    set: { draft.dueDate = $0 ? .now : nil }
                ))
                if draft.dueDate != nil {
                    DatePicker("日期", selection: Binding(
                        get: { draft.dueDate ?? .now },
                        set: { draft.dueDate = $0 }
                    ), displayedComponents: .date)
                }
                ReminderFields(date: $draft.reminderAt, suggested: draft.dueDate ?? .now)
            }
            if !store.data.countdowns.isEmpty {
                Section("关联") {
                    Picker("倒计时", selection: $draft.eventID) {
                        Text("无").tag(UUID?.none)
                        ForEach(store.data.countdowns.sorted { $0.targetDate < $1.targetDate }) { event in
                            Text(event.title).tag(Optional(event.id))
                        }
                    }
                }
            }
            if original != nil {
                Section {
                    Button("删除待办", role: .destructive) { deletes = true }
                        .disabled(store.isWriting)
                }
            }
        }
        .spaceList()
        .navigationTitle(original == nil ? "新建待办" : "编辑待办")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: canSave && !store.isWriting && !saving) {
                Task { await save() }
            }
        }
        .interactiveDismissDisabled(saving || store.isWriting)
        .modifier(ConfirmDelete(isPresented: $deletes, title: "删除这条待办？") {
            Task {
                if await store.change({ $0.todos.removeAll { $0.id == draft.id } }) { dismiss() }
            }
        })
        .modifier(EditFeedback())
    }

    private var canSave: Bool {
        SpaceData.validTitle(draft.title) && draft.notes.count <= 2_000
            && (draft.reminderAt == original?.reminderAt || draft.reminderAt.map { $0 > .now } ?? true)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var todo = draft
        todo.title = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let wantsReminder = todo.completedAt == nil && (todo.reminderAt.map { $0 > .now } ?? false)
        let allowed = wantsReminder ? await store.notifications.requestIfNeeded() : true
        if await store.change({ $0.todos.upsert(todo) }) {
            dismiss()
            if !allowed { store.message = "已保存待办。请在设置中开启系统通知以接收提醒。" }
        }
    }
}
