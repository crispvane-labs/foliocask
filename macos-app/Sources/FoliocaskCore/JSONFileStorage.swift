import Foundation

/// Shared on-disk behaviour for the local JSON stores: owner-only files, and damaged
/// files are set aside rather than silently overwritten.
enum JSONFileStorage {
    /// Returns nil when the file is missing or damaged. A damaged file is renamed to
    /// `<name>.corrupt-<unique>.json` so the next save cannot destroy it.
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let decoded = try? JSONDecoder().decode(type, from: data) { return decoded }
        let backup = url.deletingPathExtension()
            .appendingPathExtension("corrupt-\(UUID().uuidString.prefix(8)).json")
        try? FileManager.default.moveItem(at: url, to: backup)
        return nil
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
