import AppIntents
import CryptoKit
import PhotosUI
import SwiftUI

struct CapturedReceipt: Identifiable {
    let id = UUID()
    let receipt: Receipt
    let key: String

    init(text: String) {
        receipt = Receipt(text: text)
        if let reference = receipt.transactionID {
            key = receipt.channel.rawValue + ":" + reference
        } else {
            let normalized = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            key = SHA256.hash(data: Data(normalized.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    func draft(in data: SpaceData) -> LedgerEntry {
        let kind: TransactionKind = receipt.refund ? .income : .expense
        let prior = data.transactions.reversed().first {
            !receipt.merchant.isEmpty && $0.sourceMerchant == receipt.merchant && $0.kind == kind
                && $0.categoryID != nil
        }
        let rules = [("餐饮", ["食堂", "餐厅", "咖啡", "奶茶", "面馆"]),
                     ("交通", ["地铁", "公交", "铁路", "滴滴"]),
                     ("网购", ["淘宝", "京东", "拼多多"]),
                     ("学习", ["书店", "书城", "打印"])]
        let name = rules.first { rule in rule.1.contains(where: receipt.merchant.contains) }?.0
        let guess = data.categories.first { $0.kind == kind && $0.name == name }?.id
        return LedgerEntry(kind: kind, cents: receipt.cents ?? 0, categoryID: prior?.categoryID ?? guess,
                           channel: receipt.channel, date: min(receipt.paidAt ?? .now, .now), note: receipt.merchant, receiptKey: key,
                           sourceMerchant: receipt.merchant.isEmpty ? nil : receipt.merchant)
    }
}

@MainActor @Observable
final class ReceiptInbox {
    struct Request: Identifiable {
        enum Input {
            case image(Data)
            case legacy(CapturedReceipt)
        }

        let id = UUID()
        let input: Input
    }

    static let shared = ReceiptInbox()
    var pending: [Request] = []

    func enqueue(image: Data) {
        guard !image.isEmpty else { return }
        pending.append(Request(input: .image(image)))
    }

    func enqueue(legacyText: String) {
        guard !legacyText.isEmpty, legacyText.utf8.count <= 65_536 else { return }
        pending.append(Request(input: .legacy(CapturedReceipt(text: legacyText))))
    }

    func remove(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }
}

struct CapturePaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "识别支付截图"
    static var openAppWhenRun = true
    @Parameter(title: "支付截图", supportedTypeIdentifiers: ["public.image"])
    var screenshot: IntentFile

    @MainActor func perform() async throws -> some IntentResult {
        let image = screenshot.data
        guard !image.isEmpty else { throw DeepSeekScanError.image }
        ReceiptInbox.shared.enqueue(image: image)
        return .result()
    }
}

struct ReceiptPhotoButton: View {
    @Environment(SpaceStore.self) private var store
    @State private var photo: PhotosPickerItem?
    @State private var loading = false

    var body: some View {
        PhotosPicker(selection: $photo, matching: .images, preferredItemEncoding: .current) {
            Label(loading ? "读取截图" : "扫账单", systemImage: "viewfinder")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(SpaceStyle.homeAccent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(loading)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            loading = true
            Task {
                defer { photo = nil; loading = false }
                do {
                    guard let bytes = try await item.loadTransferable(type: Data.self), !bytes.isEmpty else {
                        throw DeepSeekScanError.image
                    }
                    ReceiptInbox.shared.enqueue(image: bytes)
                } catch { store.report(error) }
            }
        }
    }
}

struct ReceiptReviewView: View {
    private struct Row: Identifiable {
        var entry: LedgerEntry
        var amount: String
        var included = true
        let warning: String?
        let original: LedgerEntry

        var id: UUID { entry.id }
        var title: String { entry.note.isEmpty ? "交易明细" : entry.note }

        var verifiedEntry: LedgerEntry? {
            guard let cents = Money.parse(amount), entry.note.count <= 2_000 else { return nil }
            var verified = entry
            verified.cents = cents
            verified.note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            return verified
        }
    }

    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row]
    private let review: ReceiptReview
    private let duplicates: Int

    init(review: ReceiptReview, drafts: [ReceiptDraft]) {
        self.review = review
        duplicates = review.drafts.count - drafts.count
        _rows = State(initialValue: drafts.map { draft in
            Row(entry: draft.entry, amount: draft.entry.cents > 0 ? Money.input(draft.entry.cents) : "",
                warning: draft.warning, original: draft.entry)
        })
    }

    var body: some View {
        let selected = rows.filter(\.included)
        let entries = selected.compactMap(\.verifiedEntry)
        Form {
            Section("已选 \(selected.count) 笔") {
                if let reported = review.reportedExpenseCents {
                    LabeledContent("截图支出合计", value: Money.display(reported))
                    if reported != review.recognizedExpenseCents {
                        Text("识别明细的支出为 \(Money.display(review.recognizedExpenseCents))，请与截图核对。")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
                if duplicates > 0 {
                    Text("已跳过 \(duplicates) 笔重复账单。").font(.footnote).foregroundStyle(.secondary)
                }
                if review.skippedCount > 0 {
                    Text("有 \(review.skippedCount) 条明细无法导入，请对照截图。")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Section {
                ForEach($rows) { $row in
                    HStack(spacing: 12) {
                        Toggle(isOn: $row.included) {
                            Text("导入 \(row.title)")
                        }
                        .labelsHidden()
                        .fixedSize()
                        NavigationLink {
                            Form {
                                TransactionFields(draft: $row.entry, amount: $row.amount, includesTime: true)
                            }
                            .navigationTitle("编辑明细")
                            .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.title).lineLimit(2)
                                    Text(row.entry.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                    if let warning = row.warning {
                                        Text(warning).font(.caption).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                Text(row.verifiedEntry.map { Money.display($0.cents) } ?? "待填写")
                                    .monospacedDigit()
                            }
                        }
                    }
                }
            } header: {
                Text("交易明细")
            } footer: {
                Text("点一笔修改明细。取消勾选可跳过该笔。")
            }
        }
        .navigationTitle("核对账单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditActions(canSave: !selected.isEmpty && entries.count == selected.count && !store.isWriting) {
                Task {
                    if await store.change({ data in
                        try data.importReceiptEntries(entries)
                        for (row, entry) in zip(selected, entries) {
                            data.rememberMerchantCategory(for: entry, replacing: row.original)
                        }
                    }) { dismiss() }
                }
            }
        }
        .disabled(store.isWriting)
        .interactiveDismissDisabled(store.isWriting)
        .modifier(EditFeedback())
    }
}

struct ReceiptAPISettings: View {
    @Environment(SpaceStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var configured = false
    var onSaved: (() -> Void)? = nil

    var body: some View {
        Form {
            Section {
                if configured { LabeledContent("API Key", value: "已设置") }
                SecureField(configured ? "输入新的 API Key" : "DeepSeek API Key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                Text("识别截图时会将原图发送给 DeepSeek。API 按量计费，密钥保存在本机钥匙串。")
            }
            if configured {
                Section {
                    Button("移除 API Key", role: .destructive) {
                        do {
                            try DeepSeekKey.remove()
                            configured = false
                            key = ""
                        } catch { store.report(error) }
                    }
                }
            }
        }
        .navigationTitle("DeepSeek 扫账单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if onSaved != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") {
                    do {
                        try DeepSeekKey.save(trimmedKey)
                        onSaved?()
                        dismiss()
                    } catch { store.report(error) }
                }
                .disabled(trimmedKey.isEmpty || trimmedKey.contains(where: \.isWhitespace))
            }
        }
        .task {
            do { configured = try DeepSeekKey.read() != nil }
            catch { store.report(error) }
        }
        .modifier(EditFeedback())
    }

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
}
