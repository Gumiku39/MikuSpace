import SwiftUI

struct SpendingHomeSection: View {
    @Environment(SpaceStore.self) private var store
    let now: Date
    @State private var editsBudget = false
    @State private var editsEntry: LedgerEntry?
    let details: () -> Void

    var body: some View {
        let report = store.data.monthlyReport(for: now)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("本月消费").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                ReceiptPhotoButton()
            }
            BudgetSummary(report: report)
            if let daily = report.dailyBudget(on: now) {
                HStack {
                    Text("今日余额")
                    Spacer()
                    Text(Money.display(daily.remaining)).font(.title2.bold()).monospacedDigit()
                        .foregroundStyle(daily.overage > 0 ? Color.orange : SpaceStyle.accent)
                }
                Text("每日参考 \(Money.display(daily.target)) · 今日已花 \(Money.display(daily.spent))")
                    .font(.footnote).foregroundStyle(.secondary)
                if daily.overage > 0 {
                    Text("今日已超出 \(Money.display(daily.overage))").font(.footnote).foregroundStyle(.orange)
                }
            } else {
                Button("设置月预算") { editsBudget = true }
            }
            ForEach(report.records.filter { $0.kind == .expense }.prefix(3)) { entry in
                Button { editsEntry = entry } label: {
                    LabeledContent(entry.note.isEmpty ? "支出" : entry.note, value: "−" + Money.display(entry.cents))
                        .frame(minHeight: 44)
                }.buttonStyle(.plain)
            }
            SectionRule()
            SectionLink(title: "分类明细", action: details)
        }
        .sheet(isPresented: $editsBudget) { NavigationStack { BudgetEditor() } }
        .sheet(item: $editsEntry) { entry in NavigationStack { TransactionEditor(transaction: entry) } }
    }
}

struct BudgetSummary: View {
    let report: MonthlyReport

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    spending
                    Spacer(minLength: 12)
                    budget
                }
                VStack(alignment: .leading, spacing: 6) {
                    spending
                    budget
                }
            }
            if let progress = report.budgetFraction {
                ProgressView(value: progress)
                    .tint((report.remainingCents ?? 0) < 0 ? .orange : SpaceStyle.accent)
                    .accessibilityLabel("本月预算使用比例")
            }
        }
    }

    private var spending: some View {
        Text("已花 \(Money.display(report.expenseCents))").monospacedDigit().fixedSize()
    }

    private var budget: some View {
        Group {
            if let remaining = report.remainingCents {
                if remaining >= 0 {
                    Text("剩余 \(Money.display(remaining))")
                } else {
                    Text("超支 \(Money.display(-remaining))").foregroundStyle(.orange)
                }
            } else {
                Text("未设置预算").foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .fixedSize()
    }
}

struct SpendingView: View {
    @Environment(SpaceStore.self) private var store
    @State private var month = Calendar.current.startOfDay(for: .now)
    @State private var action: Route?
    @State private var selected: LedgerEntry?

    private enum Route: String, Identifiable {
        case transaction, budget, categories
        var id: Self { self }
    }

    var body: some View {
        let report = store.data.monthlyReport(for: month)
        List {
            Section {
                monthSelector
                BudgetSummary(report: report)
                LabeledContent("收入", value: Money.display(report.incomeCents))
            }
            Section("支出分类") {
                if report.categoryTotals.isEmpty {
                    Text("这个月暂无支出").foregroundStyle(.secondary)
                }
                ForEach(report.categoryTotals) { category in
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent(category.title, value: Money.display(category.cents))
                        ProgressView(value: Double(category.cents), total: Double(report.expenseCents))
                            .tint(SpaceStyle.accent)
                            .accessibilityLabel("\(category.title)占本月支出的比例")
                    }
                }
            }
            Section("账单") {
                if report.records.isEmpty {
                    Text("这个月还没有记账").foregroundStyle(.secondary)
                }
                let names = Dictionary(uniqueKeysWithValues: store.data.categories.map { ($0.id, $0.name) })
                ForEach(report.records) { transaction in
                    Button {
                        selected = transaction
                    } label: {
                        transactionRow(transaction, category: transaction.categoryID.flatMap { names[$0] })
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("消费明细")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("记一笔", systemImage: "plus") { action = .transaction }
                    Button("月预算", systemImage: "chart.bar") { action = .budget }
                    Button("管理分类", systemImage: "tag") { action = .categories }
                } label: {
                    Label("消费操作", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(item: $action) { route in
            NavigationStack {
                switch route {
                case .transaction: TransactionEditor()
                case .budget: BudgetEditor()
                case .categories: CategoryList()
                }
            }
        }
        .sheet(item: $selected) { transaction in
            NavigationStack { TransactionEditor(transaction: transaction) }
        }
        .modifier(SpaceSheet())
    }

    private var monthSelector: some View {
        HStack {
            Button {
                changeMonth(-1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("上个月")
            Spacer(minLength: 0)
            Text(month.formatted(.dateTime.year().month().locale(Locale(identifier: "zh_CN"))))
                .font(.headline)
            Spacer(minLength: 0)
            Button {
                changeMonth(1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("下个月")
            .disabled(Calendar.current.isDate(month, equalTo: .now, toGranularity: .month))
        }
        .buttonStyle(.borderless)
    }

    private func changeMonth(_ offset: Int) {
        let calendar = Calendar.current
        let currentMonthStart = calendar.dateInterval(of: .month, for: month)?.start ?? month
        if let next = calendar.date(byAdding: .month, value: offset, to: currentMonthStart) {
            month = next
        }
    }

    private func transactionRow(_ transaction: LedgerEntry, category: String?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(transaction.note.isEmpty ? (category ?? "未分类") : transaction.note)
                Text("\(transaction.date.formatted(.dateTime.month().day())) · \(transaction.channel.title) · \(category ?? "未分类")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text((transaction.kind == .expense ? "−" : "+") + Money.display(transaction.cents))
                .monospacedDigit()
                .foregroundStyle(transaction.kind == .income ? SpaceStyle.accent : .primary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
