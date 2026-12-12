import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw SpaceError.invalidBackup }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct SettingsView: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var allowsAlerts = false
    @State private var imports = false
    @State private var exports = false
    @State private var isPreparing = false
    @State private var confirmsRestore = false
    @State private var document: BackupDocument?
    @State private var pending: Snapshot?

    var body: some View {
        List {
            Section("首页") {
                NavigationLink { HomeLayoutEditor() } label: { Label("模块排序与显示", systemImage: "square.3.layers.3d") }
                    .disabled(store.loadFailed || busy)
                NavigationLink { HomeBackgroundSettings() } label: { Label("首页背景", systemImage: "photo") }
                NavigationLink { CountdownList() } label: { Label("倒计时记录", systemImage: "calendar") }.disabled(store.loadFailed || busy)
                LabeledContent {
                    Text(DashboardFile.url != nil ? "可共享数据" : "未获得共享权限")
                } label: {
                    Label("桌面小组件", systemImage: "square.grid.2x2")
                }
            }
            .listRowBackground(SpaceStyle.homeSurface)
            Section("数据") {
                Button("导出备份", systemImage: "square.and.arrow.up") {
                    Task { await prepareExport() }
                }
                .disabled(store.loadFailed || busy)
                Button("导入备份", systemImage: "square.and.arrow.down") { imports = true }
                    .disabled(busy)
                Button("打开最近的恢复点", systemImage: "arrow.uturn.backward") {
                    Task { await openRecoveryPoint() }
                }
                .disabled(busy)
            }
            .listRowBackground(SpaceStyle.homeSurface)
            Section("提醒") {
                NavigationLink { SubscriptionList() } label: { Label("订阅续费", systemImage: "arrow.triangle.2.circlepath") }.disabled(store.loadFailed || busy)
                LabeledContent {
                    Text(allowsAlerts ? "已开启" : "未开启")
                } label: {
                    Label("本地通知", systemImage: "bell")
                }
                if !allowsAlerts {
                    Button("开启通知", systemImage: "bell") {
                        Task { await requestAlerts() }
                    }
                }
            }
            .listRowBackground(SpaceStyle.homeSurface)
            Section("关于") {
                LabeledContent {
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                } label: {
                    Label("版本", systemImage: "info.circle")
                }
            }
            .listRowBackground(SpaceStyle.homeSurface)
        }
        .spaceList()
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .task { allowsAlerts = await store.notifications.allowsAlerts() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { allowsAlerts = await store.notifications.allowsAlerts() } }
        }
        .fileExporter(
            isPresented: $exports,
            document: document,
            contentType: .json,
            defaultFilename: "MikuSpace-\(Date.now.formatted(.iso8601.year().month().day()))"
        ) {
            if case .failure(let error) = $0 { store.report(error) }
            document = nil
        }
        .fileImporter(isPresented: $imports, allowedContentTypes: [.json]) { result in
            Task { await prepareImport(result) }
        }
        .confirmationDialog(
            "从备份恢复？",
            isPresented: $confirmsRestore,
            titleVisibility: .visible,
            presenting: pending
        ) { snapshot in
            Button("替换本机数据", role: .destructive) {
                Task {
                    if await store.restore(snapshot) { store.message = "备份已恢复。" }
                    pending = nil
                }
            }
            Button("取消", role: .cancel) { pending = nil }
        } message: { snapshot in
            let data = snapshot.data
            Text("""
                \(snapshot.savedAt.formatted(date: .abbreviated, time: .shortened))
                \(data.todos.count) 条待办、\(data.countdowns.count) 个倒计时、\(data.subscriptions?.count ?? 0) 项订阅、\(data.footprints?.count ?? 0) 条足迹。替换前会保留本机数据的恢复点。
                """)
        }
        .interactiveDismissDisabled(busy)
        .modifier(SpaceSheet())
    }

    private var busy: Bool { !store.hasLoaded || store.isWriting || isPreparing }

    private func prepareExport() async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            let data = try await store.exportBackup()
            document = BackupDocument(bytes: data)
            exports = true
        } catch {
            store.report(error)
        }
    }

    private func prepareImport(_ result: Result<URL, Error>) async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            let url = try result.get()
            let snapshot = try await Task.detached {
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                return try SnapshotFile.readBackup(url)
            }.value
            confirm(snapshot)
        } catch {
            store.report(error)
        }
    }

    private func openRecoveryPoint() async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            if let snapshot = try await store.recoveryPoint() {
                confirm(snapshot)
            } else {
                store.message = "还没有恢复点。每次导入替换前会保存一份。"
            }
        } catch {
            store.report(error)
        }
    }

    private func confirm(_ snapshot: Snapshot) {
        pending = snapshot
        confirmsRestore = true
    }

    private func requestAlerts() async {
        allowsAlerts = await store.notifications.requestIfNeeded()
        if allowsAlerts {
            store.notifications.update(from: store.data)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            await UIApplication.shared.open(url)
        }
    }
}

private struct HomeLayoutEditor: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var layout = HomeLayout()

    private func symbol(for module: HomeModule) -> String {
        switch module {
        case .countdowns: "timer"
        case .todos: "checkmark.square"
        case .footprints: "map"
        }
    }

    var body: some View {
        List {
            ForEach(layout.order) { module in
                Toggle(isOn: Binding(
                    get: { !layout.hidden.contains(module) },
                    set: { visible in
                        if visible { layout.hidden.remove(module) }
                        else { layout.hidden.insert(module) }
                    }
                )) {
                    Label(module.title, systemImage: symbol(for: module))
                }
                .listRowBackground(SpaceStyle.homeSurface)
            }
            .onMove { offsets, destination in
                layout.order.move(fromOffsets: offsets, toOffset: destination)
            }
        }
        .environment(\.editMode, .constant(.active))
        .spaceList()
        .navigationTitle("首页模块")
        .navigationBarTitleDisplayMode(.large)
        .onAppear { layout = store.data.homeLayout ?? HomeLayout() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    Task {
                        if await store.change({ $0.homeLayout = layout }) { dismiss() }
                    }
                }
                .disabled(store.isWriting)
            }
        }
        .modifier(EditFeedback())
    }
}
