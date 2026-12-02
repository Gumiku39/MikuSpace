import SwiftUI

struct TransactionEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LedgerEntry
    @State private var amount: String
    @State private var deletes = false
    let original: LedgerEntry?
    let originalCategoryEntry: LedgerEntry?
    let receiptWarning: String?

    init(transaction: LedgerEntry? = nil) {
        original = transaction
        originalCategoryEntry = transaction
        receiptWarning = nil
        _draft = State(initialValue: transaction ?? LedgerEntry())
        _amount = State(initialValue: transaction.map { Money.input($0.cents) } ?? "")
    }

    init(receipt: LedgerEntry, receiptWarning: String? = nil) {
        original = nil
        originalCategoryEntry = receipt
        self.receiptWarning = receiptWarning
        _draft = State(initialValue: receipt)
        _amount = State(initialValue: receipt.cents > 0 ? Money.input(receipt.cents) : "")
    }

    var body: some View {
        Form {
            if let receiptWarning {
                Text(receiptWarning).font(.footnote).foregroundStyle(.orange)
            }
            TransactionFields(draft: $draft, amount: $amount, includesTime: draft.receiptKey != nil)
            if original != nil {
                Section {
                    Button("删除账单", role: .destructive) { deletes = true }
                        .disabled(store.isWriting)
                }
            }
        }
        .navigationTitle(original != nil ? "编辑账单" : (draft.receiptKey == nil ? "记一笔" : "核对支付明细"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: Money.parse(amount) != nil && draft.note.count <= 2_000 && !store.isWriting) {
                Task { await save() }
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(ConfirmDelete(isPresented: $deletes, title: "删除这笔账单？") {
            Task {
                if await store.change({ $0.transactions.removeAll { $0.id == draft.id } }) { dismiss() }
            }
        })
        .modifier(EditFeedback())
    }

    private func save() async {
        guard let cents = Money.parse(amount) else { return }
        var transaction = draft
        transaction.cents = cents
        transaction.note = transaction.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNewReceipt = original == nil && transaction.receiptKey != nil
        if await store.change({ data in
            if isNewReceipt {
                try data.importReceiptEntries([transaction])
            } else {
                data.transactions.upsert(transaction)
            }
            if let originalCategoryEntry {
                data.rememberMerchantCategory(for: transaction, replacing: originalCategoryEntry)
            }
        }) { dismiss() }
    }
}

struct TransactionFields: View {
    @Environment(SpaceStore.self) private var store
    @Binding var draft: LedgerEntry
    @Binding var amount: String
    var includesTime: Bool

    var body: some View {
        Section("金额") {
            Picker("类型", selection: $draft.kind) {
                ForEach(TransactionKind.allCases) { kind in Text(kind.title).tag(kind) }
            }
            .pickerStyle(.segmented)
            .onChange(of: draft.kind) { _, _ in draft.categoryID = nil }
            TextField("金额（元）", text: $amount)
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("transaction-amount")
            if !amount.isEmpty, Money.parse(amount) == nil {
                Text("请输入大于 0、最多两位小数的金额。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        Section("明细") {
            Picker("消费分类", selection: $draft.categoryID) {
                Text("未分类").tag(UUID?.none)
                ForEach(store.data.categories.filter { $0.kind == draft.kind }) { category in
                    Text(category.name).tag(Optional(category.id))
                }
            }
            Picker("支付渠道", selection: $draft.channel) {
                ForEach(PaymentChannel.allCases) { channel in Text(channel.title).tag(channel) }
            }
            DatePicker("日期", selection: $draft.date, in: ...Date.now,
                       displayedComponents: includesTime ? [.date, .hourAndMinute] : .date)
            TextField("备注", text: $draft.note, axis: .vertical).lineLimit(2...5)
        }
    }
}

struct BudgetEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""

    var body: some View {
        Form {
            Section {
                TextField("预算（元）", text: $amount).keyboardType(.decimalPad)
            } footer: {
                Text("每月使用同一预算金额。留空可取消预算。")
            }
        }
        .navigationTitle("月预算")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { amount = store.data.monthlyBudgetCents.map { Money.input($0) } ?? "" }
        .toolbar {
            EditActions(canSave: !store.isWriting && (amount.isEmpty || Money.parse(amount) != nil)) {
                Task {
                    if await store.change({ $0.monthlyBudgetCents = Money.parse(amount) }) { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(EditFeedback())
    }
}

struct OpeningBalanceEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var amount = ""

    private var cents: Int64? {
        amount.isEmpty ? 0 : Money.parse(amount, allowsZero: true)
    }

    var body: some View {
        Form {
            Section {
                TextField("期初余额（元）", text: $amount)
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("opening-balance-amount")
            } footer: {
                Text("填写第一笔流水之前账户里已有的金额。账本余额等于期初余额加收入减支出。留空按 0 元计算。")
            }
        }
        .navigationTitle("期初余额")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { amount = store.data.openingBalanceCents.map { Money.input($0) } ?? "" }
        .toolbar {
            EditActions(canSave: cents != nil && !store.isWriting) {
                guard let cents else { return }
                Task {
                    if await store.change({ $0.openingBalanceCents = cents == 0 ? nil : cents }) { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(store.isWriting)
        .modifier(EditFeedback())
    }
}
