import Foundation

public final class TypeIdentificationCache: @unchecked Sendable {
    public static let shared = TypeIdentificationCache()
    private struct Snapshot: Codable {
        let version: Int
        var entries: [String: String]
    }

    private let lock = NSLock()
    private let fileURL: URL
    private var loaded = false
    private var dirty = false
    private var entries: [String: String] = [:]
    private let maximumEntries = 500_000

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base.appendingPathComponent(Bundle.main.bundleIdentifier == "local.dirstat.mac.dev" ? "MacDirStat Dev" : "MacDirStat", isDirectory: true)
                .appendingPathComponent("type-identification-v3.json")
        }
    }

    /// nil means not cached; an empty string means inspected but no known signature.
    func result(for fingerprint: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        return entries[fingerprint]
    }

    func store(_ result: String, for fingerprint: String) {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        entries[fingerprint] = result
        if entries.count > maximumEntries {
            let excess = max(1, maximumEntries / 20)
            for key in Array(entries.keys.prefix(excess)) { entries.removeValue(forKey: key) }
        }
        dirty = true
    }

    func flush() {
        lock.lock()
        defer { lock.unlock() }
        loadIfNeeded()
        guard dirty else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(Snapshot(version: 2, entries: entries))
            try data.write(to: fileURL, options: .atomic)
            dirty = false
        } catch {
            // The cache is optional; failure must never fail a scan.
        }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.version == 2 else { return }
        entries = snapshot.entries
        if entries.count > maximumEntries {
            var trimmed:[String:String] = [:]
            for (key,value) in entries.prefix(maximumEntries) { trimmed[key] = value }
            entries = trimmed
        }
    }
}
