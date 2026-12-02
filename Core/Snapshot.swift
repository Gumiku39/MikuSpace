import Foundation

enum SpaceError: LocalizedError, Equatable {
    case invalidBackup, unsupportedVersion(Int), tooLarge, invalidRecords
    case categoryInUse, duplicateCategory, renewalAlreadyRecorded

    var errorDescription: String? {
        switch self {
        case .invalidBackup: "这个文件不是可读取的 Miku Space 备份。"
        case .unsupportedVersion(let version): "备份版本 \(version) 暂不受支持。"
        case .tooLarge: "数据超过当前版本支持的大小。"
        case .invalidRecords: "数据包含无效记录，未保存更改。"
        case .categoryInUse: "这个分类仍被账单使用。请先调整对应账单的分类。"
        case .renewalAlreadyRecorded: "本期扣费已经记录，或已进入下一个账期。"
        case .duplicateCategory: "同类型里已经有这个分类。"
        }
    }
}

struct Snapshot: Codable, Equatable, Sendable {
    static let currentVersion = 1
    static let maximumBytes = 32 * 1024 * 1024

    let version: Int
    let savedAt: Date
    let data: SpaceData
    let footprintPhotos: [UUID: Data]?

    init(data: SpaceData, savedAt: Date = Date(), footprintPhotos: [UUID: Data]? = nil) {
        version = Self.currentVersion
        self.savedAt = savedAt
        self.data = data
        self.footprintPhotos = footprintPhotos
    }

    func encoded() throws -> Data {
        try data.validate()
        try validatePhotos()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let bytes = try encoder.encode(self)
        guard bytes.count <= Self.maximumBytes else { throw SpaceError.tooLarge }
        return bytes
    }

    static func decode(_ bytes: Data) throws -> Self {
        struct Header: Decodable { let version: Int }

        guard bytes.count <= maximumBytes else { throw SpaceError.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: bytes) else {
            throw SpaceError.invalidBackup
        }
        guard header.version == currentVersion else {
            throw SpaceError.unsupportedVersion(header.version)
        }
        guard let snapshot = try? decoder.decode(Self.self, from: bytes) else {
            throw SpaceError.invalidBackup
        }
        try snapshot.data.validate()
        try snapshot.validatePhotos()
        return snapshot
    }

    private func validatePhotos() throws {
        guard let photos = footprintPhotos else { return }
        guard Set(photos.keys) == data.footprintPhotoIDs,
              photos.values.allSatisfy(FootprintPhoto.isValid) else { throw SpaceError.invalidRecords }
    }
}

extension SpaceData {
    func validate() throws {
        guard todos.count <= 20_000, countdowns.count <= 10_000,
              transactions.count <= 100_000, categories.count <= 500,
              (subscriptions?.count ?? 0) <= 1_000, (merchantCategories?.count ?? 0) <= 20_000,
              (footprints?.count ?? 0) <= 20_000 else {
            throw SpaceError.tooLarge
        }
        if let layout = homeLayout {
            guard layout.order.count == HomeModule.allCases.count,
                  Set(layout.order) == Set(HomeModule.allCases) else { throw SpaceError.invalidRecords }
        }
        let points = footprints ?? []
        guard Set(points.map(\.id)).count == points.count,
              points.allSatisfy(\.isValid) else { throw SpaceError.invalidRecords }
        let events = Set(countdowns.map(\.id))
        guard events.count == countdowns.count, Set(todos.map(\.id)).count == todos.count,
              Set(transactions.map(\.id)).count == transactions.count,
              Set(categories.map(\.id)).count == categories.count,
              countdowns.allSatisfy({ Self.validTitle($0.title) && $0.notes.count <= 2_000 }),
              todos.allSatisfy({ todo in
                  Self.validTitle(todo.title) && todo.notes.count <= 2_000
                      && (todo.eventID.map(events.contains) ?? true)
              }),
              monthlyBudgetCents.map({ (1...Money.maximumCents).contains($0) }) ?? true,
              openingBalanceCents.map({ (0...Money.maximumCents).contains($0) }) ?? true else {
            throw SpaceError.invalidRecords
        }
        let renewals = subscriptions ?? []
        guard Set(renewals.map(\.id)).count == renewals.count,
              renewals.allSatisfy({
                  Self.validTitle($0.name) && (1...Money.maximumCents).contains($0.cents)
                      && (0...30).contains($0.noticeDays)
                      && abs($0.firstRenewal.timeIntervalSince1970) < 254_000_000_000
                      && ($0.lastRecordedRenewal.map { abs($0.timeIntervalSince1970) < 254_000_000_000 } ?? true)
              }) else { throw SpaceError.invalidRecords }
        var namesByKind: [TransactionKind: Set<String>] = [:]
        for category in categories {
            guard Self.validTitle(category.name) else { throw SpaceError.invalidRecords }
            guard namesByKind[category.kind, default: []]
                .insert(Self.categoryKey(category.name)).inserted else {
                throw SpaceError.duplicateCategory
            }
        }
        let kindsByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        guard transactions.allSatisfy({ item in
            (1...Money.maximumCents).contains(item.cents) && item.note.count <= 2_000
                && (item.categoryID.map { kindsByID[$0] == item.kind } ?? true)
        }) else { throw SpaceError.invalidRecords }
    }

    static func categoryKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func validTitle(_ title: String) -> Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 120
    }

    mutating func removeCountdown(_ id: UUID) {
        countdowns.removeAll { $0.id == id }
        for index in todos.indices where todos[index].eventID == id {
            todos[index].eventID = nil
        }
    }

    mutating func removeCategory(_ id: UUID) throws {
        guard !transactions.contains(where: { $0.categoryID == id }) else {
            throw SpaceError.categoryInUse
        }
        categories.removeAll { $0.id == id }
        merchantCategories = merchantCategories?.filter { $0.value.categoryID != id }
    }
}
