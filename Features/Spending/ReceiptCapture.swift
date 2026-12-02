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
