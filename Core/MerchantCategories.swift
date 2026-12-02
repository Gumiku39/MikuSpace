import Foundation

struct MerchantCategoryPreference: Codable, Equatable, Sendable {
    let categoryID: UUID?
}

extension SpaceData {
    func applyingMerchantCategory(to entry: LedgerEntry) -> LedgerEntry {
        guard let key = merchantCategoryKey(for: entry),
              let preference = merchantCategories?[key] else { return entry }
        var result = entry
        result.categoryID = preference.categoryID.flatMap { id in
            categories.first { $0.id == id && $0.kind == entry.kind }?.id
        }
        return result
    }

    mutating func rememberMerchantCategory(for entry: LedgerEntry, replacing original: LedgerEntry) {
        guard entry.categoryID != original.categoryID || entry.kind != original.kind,
              let key = merchantCategoryKey(for: entry) else { return }
        var preferences = merchantCategories ?? [:]
        preferences[key] = MerchantCategoryPreference(categoryID: entry.categoryID)
        merchantCategories = preferences
    }

    private func merchantCategoryKey(for entry: LedgerEntry) -> String? {
        guard let merchant = entry.sourceMerchant,
              !merchant.contains("…"), !merchant.contains("...") else { return nil }
        let normalized = merchant.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        guard !normalized.isEmpty else { return nil }
        return entry.kind.rawValue + ":" + normalized
    }
}

extension ReceiptReview {
    func applyingMerchantCategories(from data: SpaceData) -> Self {
        Self(drafts: drafts.map { ReceiptDraft(entry: data.applyingMerchantCategory(to: $0.entry), warning: $0.warning) },
             isBatch: isBatch, reportedExpenseCents: reportedExpenseCents, skippedCount: skippedCount)
    }
}
