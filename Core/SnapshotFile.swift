import Foundation

struct SnapshotFile: Sendable {
    let directory: URL

    var dataURL: URL { directory.appendingPathComponent("space.json") }
    var recoveryURL: URL { directory.appendingPathComponent("before-restore.json") }

    func load() throws -> Snapshot? {
        guard FileManager.default.fileExists(atPath: dataURL.path) else { return nil }
        return try Self.read(dataURL)
    }

    func recoveryPoint() throws -> Snapshot? {
        guard FileManager.default.fileExists(atPath: recoveryURL.path) else { return nil }
        return try Self.read(recoveryURL)
    }

    func save(_ data: SpaceData) throws {
        try write(Snapshot(data: data).encoded(), to: dataURL)
    }

    func restore(_ incoming: Snapshot, replacing current: SpaceData?) throws {
        let bytes = try incoming.encoded()
        if let current {
            try write(Snapshot(data: current).encoded(), to: recoveryURL)
        } else if FileManager.default.fileExists(atPath: dataURL.path) {
            // Keep the unreadable original for recovery before replacing it.
            let original = try Self.readBytes(dataURL)
            try write(original, to: recoveryURL)
        }
        try write(bytes, to: dataURL)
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

    private func write(_ bytes: Data, to target: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try bytes.write(to: target, options: .atomic)
    }
}
