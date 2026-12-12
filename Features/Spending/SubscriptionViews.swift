import SwiftUI

struct SubscriptionList: View {
    @Environment(SpaceStore.self) private var store
    @State private var route: Route?
    @State private var allowsAlerts = false

    private enum Route: Identifiable {
        case edit(Subscription?)
        case renew(Subscription, Date)
        var id: String {
            switch self {
            case .edit(let value): "edit." + (value?.id.uuidString ?? "new")
            case .renew(let value, _): "renew." + value.id.uuidString
            }
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { time in
            let items = (store.data.subscriptions ?? []).sorted { lhs, rhs in
                lhs.upcoming(on: time.date) < rhs.upcoming(on: time.date)
            }
            List {
                if items.isEmpty {
                    ContentUnavailableView("还没有订阅", systemImage: "repeat",
                                           description: Text("添加一个订阅，设置续费日和提醒。"))
                }
                if !items.isEmpty {
                    Section("即将续费") {
                        ForEach(items) { item in
                            row(for: item, now: time.date)
                        }
                    }
                    .listRowBackground(SpaceStyle.homeSurface)
                }
                if !items.isEmpty && !allowsAlerts {
                    Section {
                        Button("开启续费通知", systemImage: "bell") {
                            Task { await enableAlerts() }
                        }
                    }
                }
            }
        }
        .spaceList()
        .navigationTitle("订阅续费")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("添加订阅", systemImage: "plus") { route = .edit(nil) }
                    .disabled(!store.hasLoaded || store.loadFailed || store.isWriting)
            }
        }
        .sheet(item: $route, onDismiss: checkAlerts) { destination in
            NavigationStack {
                switch destination {
                case .edit(let subscription): SubscriptionEditor(subscription: subscription)
                case .renew(let subscription, let due): SubscriptionRenewalEditor(subscription: subscription, due: due)
                }
            }
        }
        .task { allowsAlerts = await store.notifications.allowsAlerts() }
        .modifier(SpaceSheet())
    }

    private func row(for item: Subscription, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                route = .edit(item)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(SpaceStyle.accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.headline)
                        Text("下次 \(item.upcoming(on: now).formatted(date: .abbreviated, time: .omitted)) · \(item.cycle.title)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    Text(Money.display(item.cents)).monospacedDigit()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let due = item.unrecordedRenewal(on: now) {
                Button("确认续费", systemImage: "checkmark.circle") { route = .renew(item, due) }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }
        }
    }

    private func checkAlerts() {
        Task { allowsAlerts = await store.notifications.allowsAlerts() }
    }

    private func enableAlerts() async {
        allowsAlerts = await store.notifications.requestIfNeeded()
        if allowsAlerts {
            store.notifications.update(from: store.data)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            await UIApplication.shared.open(url)
        }
    }
}

private struct SubscriptionEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Subscription
    @State private var amount: String
    @State private var confirmsDelete = false
    let original: Subscription?

    init(subscription: Subscription?) {
        original = subscription
        _draft = State(initialValue: subscription ?? Subscription())
        _amount = State(initialValue: subscription.map { Money.input($0.cents) } ?? "")
    }

    var body: some View {
        Form {
            Section("订阅") {
                TextField("名称", text: $draft.name)
                    .accessibilityIdentifier("subscription-name")
                TextField("每期费用（元）", text: $amount)
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("subscription-amount")
                Picker("账期", selection: $draft.cycle) {
                    ForEach(BillingCycle.allCases) { Text($0.title).tag($0) }
                }
                DatePicker("起始续费日", selection: $draft.firstRenewal, displayedComponents: .date)
            }
            Section("提醒") {
                Picker("续费前提醒", selection: $draft.noticeDays) {
                    Text("关闭").tag(0)
                    ForEach(1...30, id: \.self) { Text("提前 \($0) 天").tag($0) }
                }
            }
            if original != nil {
                Button("删除订阅", role: .destructive) { confirmsDelete = true }
                    .disabled(store.isWriting)
            }
        }
        .spaceList()
        .navigationTitle(original == nil ? "添加订阅" : "编辑订阅")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: SpaceData.validTitle(draft.name) && Money.parse(amount) != nil && !store.isWriting) {
                Task { await save() }
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(ConfirmDelete(isPresented: $confirmsDelete, title: "删除这个订阅？") {
            Task {
                if await store.change({ $0.subscriptions?.removeAll { $0.id == draft.id } }) { dismiss() }
            }
        })
        .modifier(EditFeedback())
    }

    private func save() async {
        guard let cents = Money.parse(amount) else { return }
        var updated = draft
        updated.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.cents = cents
        updated.firstRenewal = Calendar.current.startOfDay(for: draft.firstRenewal)
        guard await store.change({ $0.saveSubscription(updated) }) else { return }
        if updated.noticeDays > 0, await store.notifications.requestIfNeeded() {
            store.notifications.update(from: store.data)
        }
        dismiss()
    }
}

private struct SubscriptionRenewalEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let subscription: Subscription
    let due: Date

    var body: some View {
        Form {
            LabeledContent("订阅", value: subscription.name)
            LabeledContent("本期续费日", value: due.formatted(date: .abbreviated, time: .omitted))
        }
        .spaceList()
        .navigationTitle("确认续费")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: !store.isWriting) {
                Task {
                    if await store.change({ try $0.recordRenewal(for: subscription.id, due: due) }) {
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(EditFeedback())
    }
}
