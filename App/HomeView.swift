import CryptoKit
import SwiftUI

struct HomeView: View {
    @Environment(SpaceStore.self) private var store
    @State private var destination: Destination?
    @State private var showsFootprints = false
    @State private var receiptReview: ReceiptReview?
    @State private var routingReceipt = false
    @State private var receiptAwaitingKey: UUID?
    @State private var savedReceiptKey = false
    private let inbox = ReceiptInbox.shared

    private enum Destination: String, Identifiable {
        case tasks, countdowns, spending, subscriptions, settings, newTask, newCountdown, newTransaction, receipt, receiptSettings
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
        .disabled(routingReceipt)
        .safeAreaInset(edge: .bottom) {
            if routingReceipt {
                ProgressView("DeepSeek 正在识别账单")
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }
        .background { HomeBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .onOpenURL { url in
            guard url.scheme == "mikuspace" else { return }
            if url.host == "widget", destination == nil, !showsFootprints, store.message == nil, !store.isWriting {
                switch url.path {
                case "/tasks": destination = .tasks
                case "/countdowns": destination = .countdowns
                case "/spending": destination = .spending
                default: break
                }
                return
            }
            guard url.host == "receipt", let encoded = url.fragment,
                  encoded.utf8.count < 90000, let bytes = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
                  let text = String(data: bytes, encoding: .utf8) else { return }
            inbox.enqueue(legacyText: text)
        }
        .task(id: canRoute ? inbox.pending.first?.id : nil) {
            if canRoute { await routeReceipt() }
        }
        .fullScreenCover(isPresented: $showsFootprints) { FootprintMapScreen() }
        .sheet(item: $destination, onDismiss: finishReceiptSetup) { item in
            NavigationStack {
                switch item {
                case .receipt:
                    if let review = receiptReview {
                        let drafts = review.newDrafts(excluding: store.data.transactions)
                        if review.isBatch {
                            ReceiptReviewView(review: review, drafts: drafts)
                        } else if let draft = drafts.first {
                            TransactionEditor(receipt: draft.entry, receiptWarning: draft.warning)
                        }
                    }
                case .receiptSettings:
                    ReceiptAPISettings { savedReceiptKey = true }
                case .tasks: TodoList()
                case .countdowns: CountdownList()
                case .spending: SpendingView()
                case .subscriptions: SubscriptionList()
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
            get: { store.message != nil && destination == nil && !showsFootprints },
            set: { if !$0 { store.message = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }

    private var canRoute: Bool {
        store.hasLoaded && !store.loadFailed && !store.isWriting && store.message == nil
            && destination == nil && receiptAwaitingKey == nil && !showsFootprints
    }

    @MainActor private func routeReceipt() async {
        guard canRoute, let request = inbox.pending.first else { return }
        do {
            let review: ReceiptReview
            switch request.input {
            case .legacy(let capture):
                review = ReceiptReview(drafts: [ReceiptDraft(entry: capture.draft(in: store.data), warning: nil)],
                                       isBatch: false, reportedExpenseCents: nil, skippedCount: 0)
            case .image(let image):
                guard let key = try DeepSeekKey.read() else {
                    receiptAwaitingKey = request.id
                    savedReceiptKey = false
                    destination = .receiptSettings
                    return
                }
                routingReceipt = true
                defer { routingReceipt = false }
                let batch = try await DeepSeekReceiptClient.scan(image, key: key, categories: store.data.categories)
                try Task.checkCancellation()
                let imageKey = SHA256.hash(data: image)
                    .map { String(format: "%02x", $0) }.joined()
                review = batch.review(imageKey: imageKey, categories: store.data.categories)
            }
            let categorizedReview = review.applyingMerchantCategories(from: store.data)
            guard !categorizedReview.drafts.isEmpty else { throw DeepSeekScanError.unsupported }
            inbox.remove(request.id)
            if categorizedReview.newDrafts(excluding: store.data.transactions).isEmpty {
                store.message = "截图中的账单已经记录过。"
                return
            }
            receiptReview = categorizedReview
            destination = .receipt
        } catch {
            guard !Task.isCancelled else { return }
            inbox.remove(request.id)
            store.report(error)
        }
    }

    private func finishReceiptSetup() {
        guard let requestID = receiptAwaitingKey else { return }
        if !savedReceiptKey { inbox.remove(requestID) }
        receiptAwaitingKey = nil
    }

    @ViewBuilder
    private func homeSection(_ module: HomeModule, now: Date) -> some View {
        switch module {
        case .todos: TodaySection(now: now) { destination = .tasks }
        case .countdowns: CountdownHomeSection(now: now)
        case .spending:
            SpendingHomeSection(now: now, details: { destination = .spending },
                                subscriptions: { destination = .subscriptions })
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text("Miku Space")
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                showsFootprints = true
            } label: {
                Image(systemName: "map")
            }
            .buttonStyle(HomeActionButtonStyle())
            .disabled(!store.hasLoaded || store.loadFailed)
            .accessibilityLabel("足迹地图")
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
                Button("记一笔", systemImage: "yensign.circle") { destination = .newTransaction }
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
