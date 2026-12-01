import Foundation

/// Keep meaningful parts of a filename, including its extension.
/// The caller supplies real rendered text measurements.
enum TreemapLabelPolicy {
    static func middleTruncated(_ value: String, preserveExtension: Bool = true, fits: (String) -> Bool) -> String? {
        if fits(value) { return value }
        let characters = Array(value)
        guard characters.count >= 4 else { return nil }
        // For a narrow tile, prefer a meaningful prefix plus the complete
        // extension over an arbitrary suffix that hides the file type.
        let suffix = preserveExtension ? (value as NSString).pathExtension : ""
        let extensionLength = suffix.isEmpty ? 0 : suffix.count + 1
        let requiredTail = extensionLength > 0 && extensionLength <= 12 ? extensionLength : 1
        var low = max(3, requiredTail + 1), high = characters.count - 1
        var best: String?
        while low <= high {
            let count = (low + high) / 2
            let tail = min(count - 1, max(requiredTail, count / 2))
            let candidate = String(characters.prefix(count - tail)) + "…" + String(characters.suffix(tail))
            if fits(candidate) { best = candidate; low = count + 1 }
            else { high = count - 1 }
        }
        return best
    }
}
