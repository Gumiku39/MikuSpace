import SwiftUI

struct CountdownEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Countdown
    @State private var deletes = false
    @State private var saving = false
    let original: Countdown?

    init(event: Countdown? = nil) {
        original = event
        _draft = State(initialValue: event ?? Countdown(
            targetDate: Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
        ))
    }

    var body: some View {
        Form {
            Section("事项") {
                TextField("倒计时名称", text: $draft.title)
                    .accessibilityIdentifier("countdown-title")
                TextField("备注", text: $draft.notes, axis: .vertical).lineLimit(2...5)
            }
            Section("时间") {
                DatePicker("目标日期", selection: $draft.targetDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                ReminderFields(date: $draft.reminderAt, suggested: suggestedReminder)
            }
            if original != nil {
                Section {
                    Button("删除倒计时", role: .destructive) { deletes = true }
                        .disabled(store.isWriting)
                }
            }
        }
        .spaceList()
        .navigationTitle(original == nil ? "新建倒计时" : "编辑倒计时")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: canSave && !store.isWriting && !saving) {
                Task { await save() }
            }
        }
        .interactiveDismissDisabled(saving || store.isWriting)
        .modifier(ConfirmDelete(isPresented: $deletes, title: "删除这个倒计时？关联的待办会保留。") {
            Task {
                if await store.change({ $0.removeCountdown(draft.id) }) { dismiss() }
            }
        })
        .modifier(EditFeedback())
    }

    private var suggestedReminder: Date {
        Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: draft.targetDate) ?? draft.targetDate
    }

    private var canSave: Bool {
        SpaceData.validTitle(draft.title) && draft.notes.count <= 2_000
            && (draft.reminderAt == original?.reminderAt || draft.reminderAt.map { $0 > .now } ?? true)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var event = draft
        event.title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let wantsReminder = event.reminderAt.map { $0 > .now } ?? false
        let allowed = wantsReminder ? await store.notifications.requestIfNeeded() : true
        if await store.change({ $0.countdowns.upsert(event) }) {
            dismiss()
            if !allowed { store.message = "已保存倒计时。请在设置中开启系统通知以接收提醒。" }
        }
    }
}
