import Foundation

/// A single payment-detail page. Ambiguous amounts always require human review.
struct Receipt {
    let merchant: String
    let cents: Int64?
    let channel: PaymentChannel
    let transactionID: String?
    let paidAt: Date?
    let eligible: Bool
    let refund: Bool

    init(text: String, calendar: Calendar = .current) {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let compact = lines.joined(separator: "\n")
        let fields = ["收款方全称", "商户全称", "商户名称", "收款方", "收款商户", "商家名称"]
        func field(_ labels: [String]) -> String? {
            for label in labels {
                for (i, line) in lines.enumerated() where line.hasPrefix(label) {
                    let rest = String(line.dropFirst(label.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ：:\t"))
                    if !rest.isEmpty { return rest }
                    if i + 1 < lines.count { return lines[i + 1] }
                }
            }
            return nil
        }
        merchant = String((field(fields) ?? "").prefix(120))
        channel = compact.contains("微信") ? .wechat : compact.contains("支付宝") ? .alipay : .other
        let pattern = #"(?:[¥￥]\s*|(?:实付金额|支付金额|付款金额)\s*[:：]?\s*|(?m:^)\s*[-−]\s*)([0-9]+(?:\.[0-9]{1,2})?)(?![0-9.,])"#
        let regex = try! NSRegularExpression(pattern: pattern)
        let ns = compact as NSString
        let amounts = Set(regex.matches(in: compact, range: NSRange(location: 0, length: ns.length)).compactMap {
            Money.parse(ns.substring(with: $0.range(at: 1)))
        })
        cents = amounts.count == 1 ? amounts.first : nil
        let datePattern = #"(?<![0-9])(20[0-9]{2})[-/.年]([0-9]{1,2})[-/.月]([0-9]{1,2})(?:日)?(?![0-9])"#
        let dateRegex = try! NSRegularExpression(pattern: datePattern)
        let dates = Set(dateRegex.matches(in: compact, range: NSRange(location: 0, length: ns.length)).compactMap { match -> Date? in
            let values = (1...3).compactMap { Int(ns.substring(with: match.range(at: $0))) }
            guard values.count == 3 else { return nil }
            let components = DateComponents(year: values[0], month: values[1], day: values[2])
            guard components.isValidDate(in: calendar) else { return nil }
            return calendar.date(from: components)
        })
        paidAt = dates.count == 1 ? dates.first : nil
        let reference = field(["交易单号", "交易订单号", "支付宝交易号", "商户单号"])
        transactionID = reference.flatMap {
            $0.range(of: #"^[A-Za-z0-9_-]{10,64}$"#, options: .regularExpression) == nil ? nil : $0
        }
        refund = compact.contains("退款成功") || compact.contains("已退款") || compact.contains("退款金额")
        eligible = ["支付成功", "付款成功", "交易成功"].contains(where: compact.contains)
            && !["退款", "待支付", "已关闭", "转账", "已取消", "收入"].contains(where: compact.contains)
    }
}

/// One completed transaction read from an image by DeepSeek.
struct DeepSeekReceipt: Decodable {
    enum Result: String, Decodable {
        case expense, income, refund, multiple, unsupported
    }

    let result: Result
    let amount: String?
    let currency: String?
    let merchant: String?
    let item: String?
    let categoryID: UUID?
    let channel: PaymentChannel?
    let paidAt: String?
    let transactionID: String?

    var reference: String? {
        guard result != .refund,
              let channel, channel == .wechat || channel == .alipay,
              let transactionID,
              transactionID.range(of: #"^[A-Za-z0-9_-]{10,64}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return channel.rawValue + ":" + transactionID
    }

    func draft(
        categories: [SpendingCategory],
        key: String,
        now: Date = .now,
        timeZone: TimeZone = .current
    ) -> (entry: LedgerEntry, warning: String?)? {
        guard result == .expense || result == .income || result == .refund,
              currency == nil || currency == "CNY" else { return nil }
        let kind: TransactionKind = result == .expense ? .expense : .income
        let cents = currency == "CNY" ? amount.flatMap { Money.parse($0) } : nil
        let date = transactionDate(in: timeZone).flatMap { $0 <= now ? $0 : nil }
        let category = categories.first { $0.id == categoryID && $0.kind == kind }
        let merchant = String((self.merchant ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let item = (self.item ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let note = [result == .refund ? "退款" : "", merchant, item == merchant ? "" : item]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let entry = LedgerEntry(
            kind: kind, cents: cents ?? 0, categoryID: category?.id, channel: channel ?? .other,
            date: date ?? now, note: String(note.prefix(500)), receiptKey: key,
            sourceMerchant: merchant.isEmpty ? nil : merchant
        )
        var missing: [String] = []
        if cents == nil { missing.append("实付金额") }
        if date == nil { missing.append("交易日期（暂显示今天）") }
        let warning = missing.isEmpty ? nil : "请核对：" + missing.joined(separator: "、")
        return (entry, warning)
    }

    private func transactionDate(in timeZone: TimeZone) -> Date? {
        guard let paidAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.isLenient = false
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: paidAt), formatter.string(from: date) == paidAt { return date }
        }
        return nil
    }
}
