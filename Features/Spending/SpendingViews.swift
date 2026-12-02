import SwiftUI

struct SpendingHomeSection: View {
    @Environment(SpaceStore.self) private var store
    @State private var editsBudget = false
    @State private var editsOpeningBalance = false
    @State private var editsEntry: LedgerEntry?
    let now: Date
    let details: () -> Void
    let subscriptions: () -> Void

    var body: some View {
        let report = store.data.monthlyReport(for: now)
        let categoryNames = Dictionary(uniqueKeysWithValues: store.data.categories.map { ($0.id, $0.name) })
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(title: "本月消费") {
                HStack(spacing: 8) {
                    Button("订阅", systemImage: "repeat", action: subscriptions)
                        .labelStyle(.titleAndIcon)
                        .buttonStyle(HomeActionButtonStyle())
                        .accessibilityLabel("订阅续费")
                    ReceiptPhotoButton()
                }
            }
            HomeBudgetOverview(report: report, daily: report.dailyBudget(on: now),
                               ledgerBalance: store.data.ledgerBalanceCents,
                               editBudget: { editsBudget = true },
                               editOpeningBalance: { editsOpeningBalance = true })
            ForEach(report.records.prefix(3)) { entry in
                Button {
                    editsEntry = entry
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(entry.note.isEmpty ? entry.kind.title : entry.note).font(.body.weight(.medium))
                            let category = entry.categoryID.flatMap { categoryNames[$0] } ?? "未分类"
                            Text("\(category) · \(entry.channel.title)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text((entry.kind == .income ? "+" : "−") + Money.display(entry.cents))
                            .font(.body.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(entry.kind == .income ? SpaceStyle.homeAccent : Color.primary)
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
            SectionRule()
            SectionLink(title: "收支明细", action: details)
        }
        .sheet(isPresented: $editsBudget) { NavigationStack { BudgetEditor() } }
        .sheet(isPresented: $editsOpeningBalance) { NavigationStack { OpeningBalanceEditor() } }
        .sheet(item: $editsEntry) { entry in NavigationStack { TransactionEditor(transaction: entry) } }
    }
}

private struct HomeBudgetOverview: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var spendingSize: CGFloat = 33
    @ScaledMetric(relativeTo: .title2) private var allowanceSize: CGFloat = 29
    let report: MonthlyReport
    let daily: DailyBudget?
    let ledgerBalance: Int64
    let editBudget: () -> Void
    let editOpeningBalance: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    monthSpending.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    todayAllowance.fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 130, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 12) {
                    monthSpending
                    todayAllowance
                }
            }
            SectionRule()
            LabeledContent("账本余额") {
                HStack(spacing: 6) {
                    Text(Money.display(ledgerBalance))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(ledgerBalance < 0 ? .orange : SpaceStyle.homeAccent)
                        .contentTransition(reduceMotion ? .identity : .numericText(value: Double(ledgerBalance)))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: ledgerBalance)
                        .accessibilityIdentifier("home-ledger-balance")
                    Button(action: editOpeningBalance) {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(HomeActionButtonStyle())
                    .accessibilityLabel("设置期初余额")
                }
            }
            .font(.subheadline)

            if let budget = report.budgetCents, let remaining = report.remainingCents {
                SectionRule()
                budgetProgress(budget: budget, remaining: remaining)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpaceStyle.homeSurface, in: RoundedRectangle(cornerRadius: 15))
        .overlay {
            RoundedRectangle(cornerRadius: 15).strokeBorder(Color.white.opacity(0.09))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityIdentifier("home-budget-overview")
    }

    private var monthSpending: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("本月已花").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(Money.display(report.expenseCents))
                .font(.system(size: spendingSize, weight: .semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var todayAllowance: some View {
        if let daily {
            VStack(alignment: .leading, spacing: 4) {
                Text(daily.overage == 0 ? "今天还能花" : "今日超支")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(Money.display(daily.overage == 0 ? daily.remaining : daily.overage))
                    .font(.system(size: allowanceSize, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(daily.overage == 0 ? SpaceStyle.homeAccent : .orange)
            }
            .accessibilityElement(children: .combine)
            .accessibilityHint("每日参考 \(Money.display(daily.target))，今日已花 \(Money.display(daily.spent))")
        } else {
            Button("设置月预算", action: editBudget)
                .buttonStyle(HomeActionButtonStyle())
        }
    }

    private func budgetProgress(budget: Int64, remaining: Int64) -> some View {
        let remainingLabel = remaining >= 0 ? "预算剩余" : "预算超支"
        let balance = "\(remainingLabel) \(Money.display(abs(remaining)))"
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text("月预算 \(Money.display(budget))")
                    Spacer(minLength: 0)
                    Text(balance)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("月预算 \(Money.display(budget))")
                    Text(balance)
                }
            }
            .font(.caption)
            .foregroundStyle(remaining >= 0 ? Color.secondary : .orange)
            .monospacedDigit()
            if let fraction = report.budgetFraction {
                ProgressView(value: fraction)
                    .tint(remaining >= 0 ? SpaceStyle.homeAccent : .orange)
                    .accessibilityLabel("本月预算使用比例")
            }
        }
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
                    Text("预算剩余 \(Money.display(remaining))")
                } else {
                    Text("预算超支 \(Money.display(-remaining))").foregroundStyle(.orange)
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
        case transaction, budget, categories, subscriptions
        var id: Self { self }
    }

    var body: some View {
        let report = store.data.monthlyReport(for: month)
        List {
            Section {
                monthSelector
                BudgetSummary(report: report)
                LabeledContent("当月收入", value: Money.display(report.incomeCents))
                LabeledContent("账本余额", value: Money.display(store.data.ledgerBalanceCents))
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
        .navigationTitle("收支明细")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("记一笔", systemImage: "plus") { action = .transaction }
                    Button("月预算", systemImage: "chart.bar") { action = .budget }
                    Button("管理分类", systemImage: "tag") { action = .categories }
                    Button("订阅续费", systemImage: "repeat") { action = .subscriptions }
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
                case .subscriptions: SubscriptionList()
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
