import Foundation

struct SnapshotFile: Sendable {
    let directory: URL

    var dataURL: URL { directory.appendingPathComponent("space.json") }
    var recoveryURL: URL { directory.appendingPathComponent("before-restore.json") }

    func load() throws -> Snapshot? {
        guard FileManager.default.fileExists(atPath: dataURL.path) else { return nil }
        let current = try upgrade(try Self.read(dataURL), at: dataURL)
        if let recovery = try? Self.read(recoveryURL) {
            _ = try upgrade(recovery, at: recoveryURL)
        }
        return current
    }

    func recoveryPoint() throws -> Snapshot? {
        guard FileManager.default.fileExists(atPath: recoveryURL.path) else { return nil }
        let recovery = try Self.read(recoveryURL)
        return try backup(data: recovery.data, savedAt: recovery.savedAt)
    }

    func backup(data: SpaceData, savedAt: Date = .now) throws -> Snapshot {
        var photos: [UUID: Data] = [:]
        var photoBytes = 0
        for id in data.footprintPhotoIDs {
            let image = try readPhoto(id)
            photoBytes += image.count
            guard photoBytes <= Snapshot.maximumBytes * 3 / 4 else { throw SpaceError.tooLarge }
            photos[id] = image
        }
        return Snapshot(data: data, savedAt: savedAt, footprintPhotos: photos.isEmpty ? nil : photos)
    }

    func save(_ data: SpaceData, photos: [FootprintPhoto] = []) throws {
        let bytes = try Snapshot(data: data).encoded()
        if !photos.isEmpty {
            let ids = Set(photos.map(\.id))
            guard ids.count == photos.count, ids.isSubset(of: data.footprintPhotoIDs),
                  photos.allSatisfy({ FootprintPhoto.isValid($0.data) }) else {
                throw SpaceError.invalidRecords
            }
        }
        try withStagedPhotos(photos) {
            try write(bytes, to: dataURL)
        }
    }

    @discardableResult
    func restore(_ incoming: Snapshot, replacing current: SpaceData?) throws -> SpaceData {
        var restored = incoming.data
        let originals = incoming.footprintPhotos ?? [:]
        guard Set(originals.keys) == restored.footprintPhotoIDs,
              originals.values.allSatisfy(FootprintPhoto.isValid) else { throw SpaceError.invalidBackup }
        let replacements = originals.mapValues { FootprintPhoto(data: $0) }
        if var points = restored.footprints {
            for index in points.indices {
                points[index].photoIDs = points[index].photoIDs.compactMap { replacements[$0]?.id }
            }
            restored.footprints = points
        }
        let bytes = try Snapshot(data: restored).encoded()
        try withStagedPhotos(Array(replacements.values)) {
            try replace(with: bytes, current: current)
        }
        pruneFootprintPhotos(keeping: restored)
        return restored
    }

    func readPhoto(_ id: UUID) throws -> Data {
        let url = photoURL(id)
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (4...FootprintPhoto.maximumBytes).contains(size) else { throw SpaceError.invalidRecords }
        let bytes = try Data(contentsOf: url)
        guard FootprintPhoto.isValid(bytes) else { throw SpaceError.invalidRecords }
        return bytes
    }

    func pruneFootprintPhotos(keeping current: SpaceData) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(at: photoDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        var keep = current.footprintPhotoIDs
        if manager.fileExists(atPath: recoveryURL.path) {
            guard let recovery = try? Self.read(recoveryURL) else { return }
            keep.formUnion(recovery.data.footprintPhotoIDs)
        }
        for file in files where file.pathExtension == "jpg" {
            if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !keep.contains(id) {
                try? manager.removeItem(at: file)
            }
        }
    }

    private var photoDirectory: URL { directory.appendingPathComponent("FootprintPhotos", isDirectory: true) }

    private func photoURL(_ id: UUID) -> URL { photoDirectory.appendingPathComponent(id.uuidString + ".jpg") }

    private func withStagedPhotos(_ photos: [FootprintPhoto], commit: () throws -> Void) throws {
        var staged: [UUID] = []
        do {
            for photo in photos {
                try writePhoto(photo)
                staged.append(photo.id)
            }
            try commit()
        } catch {
            for id in staged { try? FileManager.default.removeItem(at: photoURL(id)) }
            throw error
        }
    }

    private func writePhoto(_ photo: FootprintPhoto) throws {
        try FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: true)
        try photo.data.write(to: photoURL(photo.id), options: .atomic)
    }

    private func replace(with bytes: Data, current: SpaceData?) throws {
        if let current {
            try write(Snapshot(data: current).encoded(), to: recoveryURL)
        } else if FileManager.default.fileExists(atPath: dataURL.path) {
            // Keep the unreadable original for recovery before replacing it.
            let original = try Self.readBytes(dataURL)
            try write(original, to: recoveryURL)
        }
        try write(bytes, to: dataURL)
    }

    static func readBackup(_ url: URL) throws -> Snapshot {
        let snapshot = try read(url)
        guard snapshot.data.footprintPhotoIDs.isEmpty || snapshot.footprintPhotos != nil else {
            throw SpaceError.invalidBackup
        }
        return snapshot
    }

    static func read(_ url: URL) throws -> Snapshot {
        try Snapshot.decode(readBytes(url))
    }

    private static func readBytes(_ url: URL) throws -> Data {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard size.map({ $0 <= Snapshot.maximumBytes }) ?? false else {
            throw SpaceError.tooLarge
        }
        return try Data(contentsOf: url)
    }

    private func upgrade(_ snapshot: Snapshot, at target: URL) throws -> Snapshot {
        guard snapshot.version < Snapshot.currentVersion else { return snapshot }
        let upgraded = Snapshot(data: snapshot.data, savedAt: snapshot.savedAt,
                                footprintPhotos: snapshot.footprintPhotos)
        try write(upgraded.encoded(), to: target)
        return upgraded
    }

    private func write(_ bytes: Data, to target: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: target, options: .atomic)
    }
}
