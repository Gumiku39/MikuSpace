import SwiftUI

struct HomeView: View {
    @Environment(SpaceStore.self) private var store
    @State private var destination: Destination?
    @State private var showsFootprints = false

    private enum Destination: String, Identifiable {
        case tasks, countdowns, settings, newTask, newCountdown
        var id: Self { self }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                SectionRule().padding(.top, 10)
                if store.loadFailed {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("数据暂时无法打开").font(.title2.bold())
                        Button("打开备份设置") { destination = .settings }
                    }
                    .padding(.vertical, 20)
                } else if store.hasLoaded {
                    let modules = (store.data.homeLayout ?? HomeLayout()).visible
                    TimelineView(.periodic(from: .now, by: 60)) { time in
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(modules) { module in
                                if module != modules.first { SectionRule() }
                                homeSection(module, now: time.date)
                                    .padding(.vertical, 14)
                            }
                            if modules.isEmpty {
                                Button("在设置中显示首页模块") { destination = .settings }
                                    .padding(.vertical, 20)
                            }
                        }
                    }
                } else {
                    ProgressView().accessibilityLabel("正在读取记录")
                        .padding(.vertical, 20)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .frame(maxWidth: SpaceStyle.contentWidth)
            .frame(maxWidth: .infinity)
        }
        .background { HomeBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .onOpenURL { url in
            guard url.scheme == "mikuspace", url.host == "widget", destination == nil, !showsFootprints,
                  store.message == nil, !store.isWriting else { return }
            switch url.path {
            case "/tasks": destination = .tasks
            case "/countdowns": destination = .countdowns
            default: break
            }
        }
        .fullScreenCover(isPresented: $showsFootprints) { FootprintMapScreen() }
        .sheet(item: $destination) { item in
            NavigationStack {
                switch item {
                case .tasks: TodoList()
                case .countdowns: CountdownList()
                case .settings: SettingsView()
                case .newTask: TodoEditor()
                case .newCountdown: CountdownEditor()
                }
            }
            .preferredColorScheme(.dark)
            .tint(SpaceStyle.accent)
        }
        .alert("Miku Space", isPresented: Binding(
            get: { store.message != nil && destination == nil && !showsFootprints },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }

    @ViewBuilder
    private func homeSection(_ module: HomeModule, now: Date) -> some View {
        switch module {
        case .todos: TodaySection(now: now) { destination = .tasks }
        case .countdowns: CountdownHomeSection(now: now)
        case .footprints: footprintCard
        }
    }

    private var footprintCard: some View {
        let count = store.data.footprints?.count ?? 0
        return Button {
            showsFootprints = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "map")
                    .font(.title2)
                    .foregroundStyle(SpaceStyle.homeAccent)
                    .frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 5) {
                    Text("足迹地图").font(.headline).foregroundStyle(.primary)
                    Text("\(count) 条足迹").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SpaceStyle.homeSurface, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.09))
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("足迹地图")
        .accessibilityValue("\(count) 条足迹")
        .accessibilityIdentifier("home-footprints")
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Miku Space")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                destination = .settings
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("设置")
            Menu {
                Button("新建待办", systemImage: "checkmark.circle") { destination = .newTask }
                Button("新建倒计时", systemImage: "calendar") { destination = .newCountdown }
            } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(8)
                    .background(SpaceStyle.homeAccent, in: Circle())
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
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
