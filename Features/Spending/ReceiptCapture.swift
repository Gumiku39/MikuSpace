import AppIntents
import CryptoKit
import ImageIO
import PhotosUI
import SwiftUI
import Vision

struct CapturedReceipt: Identifiable {
    let id = UUID()
    let receipt: Receipt
    let key: String
    let canAutoSave: Bool

    init(text: String, canAutoSave: Bool) {
        receipt = Receipt(text: text)
        self.canAutoSave = canAutoSave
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
    static let shared = ReceiptInbox()
    var pending: [CapturedReceipt] = []

    func enqueue(_ text: String, trusted: Bool) {
        guard !text.isEmpty, text.utf8.count <= 65536 else { return }
        let item = CapturedReceipt(text: text, canAutoSave: trusted)
        if !pending.contains(where: { $0.key == item.key }) { pending.append(item) }
    }
}

enum ReceiptOCR {
    static func text(in bytes: Data) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 3200,
                                            kCGImageSourceCreateThumbnailWithTransform: true]
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw CaptureError.image
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            guard !text.isEmpty, text.utf8.count <= 65536 else { throw CaptureError.text }
            return text
        }.value
    }

    enum CaptureError: LocalizedError {
        case image, text
        var errorDescription: String? {
            self == .image ? "图片无法读取，请选择支付截图。" : "未识别到可用文字，请选择单笔支付详情截图。"
        }
    }
}

struct CapturePaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "识别支付截图"
    static var openAppWhenRun = true
    @Parameter(title: "支付截图", supportedTypeIdentifiers: ["public.image"])
    var screenshot: IntentFile

    @MainActor func perform() async throws -> some IntentResult {
        let text = try await ReceiptOCR.text(in: screenshot.data)
        ReceiptInbox.shared.enqueue(text, trusted: true)
        return .result()
    }
}

struct ReceiptPhotoButton: View {
    @Environment(SpaceStore.self) private var store
    @State private var photo: PhotosPickerItem?
    @State private var loading = false

    var body: some View {
        PhotosPicker(selection: $photo, matching: .images) {
            Label(loading ? "识别中" : "识别截图", systemImage: "text.viewfinder")
                .font(.subheadline).frame(minHeight: 44)
        }
        .disabled(loading)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            loading = true
            Task {
                defer { photo = nil; loading = false }
                do {
                    guard let bytes = try await item.loadTransferable(type: Data.self) else {
                        throw ReceiptOCR.CaptureError.image
                    }
                    let text = try await ReceiptOCR.text(in: bytes)
                    ReceiptInbox.shared.enqueue(text, trusted: true)
                } catch { store.report(error) }
            }
        }
    }
}
