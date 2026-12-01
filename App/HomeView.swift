import SwiftUI

struct HomeView: View {
    @Environment(SpaceStore.self) private var store
    @State private var destination: Destination?

    private enum Destination: String, Identifiable {
        case tasks, countdowns, spending, settings, newTask, newCountdown, newTransaction
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if store.loadFailed {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("数据暂时无法打开").font(.title2.bold())
                        Button("打开备份设置") { destination = .settings }
                    }
                } else if store.hasLoaded {
                    let modules = (store.data.homeLayout ?? HomeLayout()).visible
                    TimelineView(.periodic(from: .now, by: 60)) { time in
                        VStack(alignment: .leading, spacing: 28) {
                            ForEach(modules) { module in
                                if module != modules.first { SectionRule() }
                                switch module {
                                case .todos: TodaySection(now: time.date) { destination = .tasks }
                                case .countdowns:
                                    CountdownHomeSection(now: time.date) { destination = .countdowns }
                                case .spending: SpendingHomeSection(now: time.date) { destination = .spending }
                                }
                            }
                            if modules.isEmpty {
                                Button("在设置中显示首页模块") { destination = .settings }
                            }
                        }
                    }
                } else {
                    ProgressView().accessibilityLabel("正在读取记录")
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .frame(maxWidth: SpaceStyle.contentWidth)
            .frame(maxWidth: .infinity)
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $destination) { item in
            NavigationStack {
                switch item {
                case .tasks: TodoList()
                case .countdowns: CountdownList()
                case .spending: SpendingView()
                case .settings: SettingsView()
                case .newTask: TodoEditor()
                case .newCountdown: CountdownEditor()
                case .newTransaction: TransactionEditor()
                }
            }
            .preferredColorScheme(.dark)
            .tint(SpaceStyle.accent)
        }
        .alert("Miku Space", isPresented: Binding(
            get: { store.message != nil && destination == nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Miku Space")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                destination = .settings
            } label: {
                Image(systemName: "gearshape")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("设置")
            Menu {
                Button("新建待办", systemImage: "checkmark.circle") { destination = .newTask }
                Button("新建倒计时", systemImage: "calendar") { destination = .newCountdown }
                Button("记一笔", systemImage: "yensign.circle") { destination = .newTransaction }
            } label: {
                Image(systemName: "plus")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("新增")
            .disabled(!store.hasLoaded || store.loadFailed)
        }
        .font(.title3)
        .foregroundStyle(.primary)
        .tint(.white)
        .buttonStyle(.plain)
    }
}

struct SpaceSheet: ViewModifier {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert("Miku Space", isPresented: Binding(
                get: { store.message != nil },
                set: { if !$0 { store.message = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(store.message ?? "")
            }
    }
}

struct EditFeedback: ViewModifier {
    @Environment(SpaceStore.self) private var store

    func body(content: Content) -> some View {
        content.alert("Miku Space", isPresented: Binding(
            get: { store.message != nil },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }
}
