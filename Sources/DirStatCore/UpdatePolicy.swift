import Foundation

public struct UpdateVersion: Comparable, Equatable {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public init?(_ raw: String) {
        let value = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let ints = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  part.count == 1 || part.first != "0" else { return nil }
            return Int(part)
        }
        guard ints.count == 3 else { return nil }
        (major, minor, patch) = (ints[0], ints[1], ints[2])
    }
    public var text: String { "\(major).\(minor).\(patch)" }
    public static func < (a: Self, b: Self) -> Bool {
        if a.major != b.major { return a.major < b.major }
        if a.minor != b.minor { return a.minor < b.minor }
        return a.patch < b.patch
    }
}

public struct UpdateRelease: Decodable {
    public struct Asset: Decodable { public let name: String; public let size: Int }
    public let tag_name: String
    public let draft: Bool
    public let prerelease: Bool
    public let body: String?
    public let assets: [Asset]
    public var version: UpdateVersion? {
        guard !draft, !prerelease, let v = UpdateVersion(tag_name),
              assets.contains(where: { $0.name == "MacDirStat-\(v.text)-universal.dmg" && $0.size > 0 }),
              assets.contains(where: { $0.name == "MacDirStat-\(v.text)-source.zip" && $0.size > 0 }),
              assets.contains(where: { $0.name == "SHA256SUMS.txt" && $0.size > 0 }) else { return nil }
        return v
    }
}
public enum UpdatePolicy {
    public static let interval: TimeInterval = 86400
    public static func shouldCheck(enabled: Bool, lastAttempt: Date?, now: Date) -> Bool {
        enabled && (lastAttempt.map { now.timeIntervalSince($0) >= interval || now < $0 } ?? true)
    }
}
