import Foundation

/// Capacity describes a filesystem, not the contents of a folder.
public struct VolumeScanCapacity: Equatable {
    public let total: Int64
    public let available: Int64

    public static func read(for roots: [URL]) -> VolumeScanCapacity? {
        let normalized = Scanner.normalizedRoots(roots)
        guard normalized.count == 1, let root = normalized.first else { return nil }
        // Fail closed: only an actual volume root qualifies. Do not infer scope
        // from a folder name, its common ancestor, or the capacity it reports.
        guard let values = try? root.resourceValues(forKeys: [
            .isVolumeKey, .volumeURLKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey
        ]),
        values.isVolume == true,
        let volumeURL = values.volume,
        root.resolvingSymlinksInPath().standardizedFileURL.path ==
            volumeURL.resolvingSymlinksInPath().standardizedFileURL.path,
        let total = values.volumeTotalCapacity, total > 0,
        let available = values.volumeAvailableCapacity, available >= 0, available <= total
        else { return nil }
        return VolumeScanCapacity(total: Int64(total), available: Int64(available))
    }
}
