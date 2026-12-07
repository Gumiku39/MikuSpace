import Foundation

struct Footprint: Codable, Equatable, Identifiable, Sendable {
    static let maximumPhotoCount = 4

    var id = UUID()
    var latitude: Double
    var longitude: Double
    var savedAt: Date = .now
    var note = ""
    var photoID: UUID?
    var additionalPhotoIDs: [UUID]?
    var color: FootprintColor?

    var photoIDs: [UUID] {
        get {
            (photoID.map { [$0] } ?? []) + (additionalPhotoIDs ?? [])
        }
        set {
            photoID = newValue.first
            additionalPhotoIDs = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
        }
    }

    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude)
            && savedAt.timeIntervalSince1970.isFinite && note.count <= 2_000
            && photoIDs.count <= Self.maximumPhotoCount && Set(photoIDs).count == photoIDs.count
    }

    static func markerDiameter(metersPerPoint: Double) -> Double {
        let zoom = min(1, max(0, log10(max(8, metersPerPoint) / 8) / 2.5))
        return 12 + zoom * 4
    }
}

struct FootprintColor: Codable, Equatable, Sendable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    static let mint = Self(red: 158, green: 227, blue: 212)
}

struct FootprintPhoto: Sendable {
    static let maximumBytes = 768 * 1024
    let id = UUID()
    let data: Data

    static func isValid(_ data: Data) -> Bool {
        (4...maximumBytes).contains(data.count) && data.starts(with: [0xFF, 0xD8, 0xFF])
    }
}

extension SpaceData {
    var footprintPhotoIDs: Set<UUID> {
        Set((footprints ?? []).flatMap(\.photoIDs))
    }

    mutating func addFootprint(_ point: Footprint) {
        if footprints == nil { footprints = [] }
        footprints?.append(point)
    }

    mutating func moveFootprint(_ id: UUID, latitude: Double, longitude: Double) throws {
        try editFootprint(id) {
            $0.latitude = latitude
            $0.longitude = longitude
        }
    }

    mutating func editFootprint(_ id: UUID, _ edit: (inout Footprint) -> Void) throws {
        guard let index = footprints?.firstIndex(where: { $0.id == id }) else {
            throw SpaceError.invalidRecords
        }
        var points = footprints ?? []
        edit(&points[index])
        footprints = points
    }
}
