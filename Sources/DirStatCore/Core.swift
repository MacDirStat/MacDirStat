#if canImport(CoreGraphics)
import CoreGraphics
#endif

import Foundation
import CMacScan
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum SizeMode: String, CaseIterable, Hashable, Sendable { case logical = "Logical", allocated = "Allocated" }
public enum ScanIssuePolicy {
    // Routine descendant exclusions are not root-scan failures.
    public static func routine(_ code: Int32, noMaterialization:Bool=false) -> Bool {
        permission(code) || code == ENOENT || code == ENOTDIR || (noMaterialization && code == EDEADLK)
    }
    public static func permission(_ code:Int32)->Bool { code == EACCES || code == EPERM }
    public static func reason(_ code:Int32,noMaterialization:Bool=false)->String {
        if code == EDEADLK && noMaterialization { return "Cloud-only data not downloaded" }
        switch code {
        case EACCES, EPERM: return "Permission denied"
        case ENOENT, ENOTDIR: return "Item moved or removed"
        default: return String(cString:strerror(code))
        }
    }
}
public struct ScanResult: Sendable { public let root: Node; public let issues: [String]; public let fileCount: Int; public let skippedMounts: Int; public let hasHardLinks: Bool
    public let routineExclusions: Int
    public let unexpectedIssueCount: Int
    public let permissionExclusions: Int
    public let unexpectedIssues: [String]
    public let issueCounts: [String:Int]
    public init(root:Node,issues:[String],fileCount:Int,skippedMounts:Int,hasHardLinks:Bool = false,routineExclusions:Int = 0,unexpectedIssueCount:Int? = nil,permissionExclusions:Int = 0,unexpectedIssues:[String]? = nil,issueCounts:[String:Int] = [:]){
        self.root=root;self.issues=issues;self.fileCount=fileCount;self.skippedMounts=skippedMounts;self.hasHardLinks=hasHardLinks
        self.routineExclusions=routineExclusions;self.unexpectedIssueCount=unexpectedIssueCount ?? issues.count
        self.permissionExclusions=permissionExclusions;self.unexpectedIssues=unexpectedIssues ?? issues;self.issueCounts=issueCounts
    }
}
public enum LegacyScanner {
    public static func scan(_ url: URL, cancelled: () -> Bool = { false }, progress: (Int) -> Void = { _ in }) throws -> ScanResult {
        var errors: [String] = [], count = 0, skipped = 0
        var seen = Set<String>()
        var initial = stat()
        guard lstat(url.path, &initial) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        let device = initial.st_dev
        let apfs = url.path.withCString { ms_is_apfs($0) != 0 }
        func read(_ u: URL) throws -> Node? {
            if cancelled() { throw CancellationError() }
            var s = stat()
            guard lstat(u.path, &s) == 0 else { errors.append(u.path); return nil }
            if s.st_dev != device { skipped += 1; return nil }
            let kind = s.st_mode & mode_t(S_IFMT)
            if kind == mode_t(S_IFLNK) { return nil }
            if kind == mode_t(S_IFDIR) {
                let urls: [URL]
                do { urls = try FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil) }
                catch { errors.append(u.path); return Node(url: u, directory: true, logical: 0, allocated: 0) }
                var children: [Node] = []
                for child in urls.sorted(by: { $0.path < $1.path }) { if let n = try read(child) { children.append(n) } }
                return Node(url: u, directory: true, logical: children.reduce(0) { $0 + $1.logical }, allocated: children.reduce(0) { $0 + $1.allocated }, children: children)
            }
            guard kind == mode_t(S_IFREG) else { return nil }
            count += 1; if count % 512 == 0 { progress(count) }
            let key = "\(s.st_dev):\(s.st_ino)"
            let unique = s.st_nlink <= 1 || seen.insert(key).inserted
            return Node(url: u, directory: false, logical: max(0, Int64(s.st_size)), allocated: unique ? (apfs ? u.path.withCString { ms_accounted_size($0, max(0, Int64(s.st_blocks) * 512)) } : max(0, Int64(s.st_blocks) * 512)) : 0)
        }
        guard let root = try read(url) else { throw CocoaError(.fileReadUnsupportedScheme) }
        progress(count)
        return ScanResult(root: root, issues: errors, fileCount: count, skippedMounts: skipped,hasHardLinks: !seen.isEmpty)
    }
}
public struct ExtensionStat: Identifiable, Sendable { public let ext: String; public let bytes: Int64; public let count: Int; public var id: String { ext } }
public func extensionStats(_ files: [Node], mode: SizeMode) -> [ExtensionStat] {
    var groups: [String: (Int64, Int)] = [:]
    for f in files { let old = groups[f.typeKey, default: (0,0)]; groups[f.typeKey] = (old.0 + f.bytes(mode), old.1 + 1) }
    return groups.map { ExtensionStat(ext: $0.key, bytes: $0.value.0, count: $0.value.1) }.sorted { $0.bytes == $1.bytes ? $0.ext < $1.ext : $0.bytes > $1.bytes }
}
public struct TileTypeBreakdown: Sendable {
    public let typeKey: String
    public let bytes: Int64
    public let fileCount: Int
}
public enum TileAggregateReason: Sendable, Equatable {
    case smallEntries
    case compactFolder
}
public struct TileAggregate: Sendable {
    public let reason: TileAggregateReason
    public let fileCount: Int
    public let bytes: Int64
    /// Descending by represented bytes. The first entry determines the tile colour.
    public let types: [TileTypeBreakdown]
    public var dominantTypeKey: String { types.first?.typeKey ?? FileType.unknown }
}
public struct Tile: Sendable {
    public let node: Node
    public let rect: CGRect
    /// Non-nil when several files are represented by one treemap rectangle.
    public let aggregate: TileAggregate?
}

/// Incrementally summarises positive-byte files represented by an aggregate tile.
private final class TileAggregateBuilder {
    private var byType: [String: (bytes: Int64, count: Int)] = [:]
    private(set) var fileCount = 0
    private(set) var totalBytes: Int64 = 0
    private var visited = 0

    func add(_ node: Node, mode: SizeMode, cancelled: () -> Bool) -> Bool {
        visited += 1
        if visited & 0xFF == 0 && cancelled() { return false }
        if node.directory {
            for index in 0..<node.childCount {
                if !add(node.child(at: index), mode: mode, cancelled: cancelled) { return false }
            }
        } else {
            let bytes = node.bytes(mode)
            if bytes > 0 {
                let key = node.typeKey.isEmpty ? FileType.unknown : node.typeKey
                let previous = byType[key] ?? (bytes: 0, count: 0)
                byType[key] = (bytes: previous.bytes + bytes, count: previous.count + 1)
                fileCount += 1
                totalBytes += bytes
            }
        }
        return true
    }

    func merge(_ aggregate: TileAggregate) {
        fileCount += aggregate.fileCount
        totalBytes += aggregate.bytes
        for item in aggregate.types {
            let previous = byType[item.typeKey] ?? (bytes: 0, count: 0)
            byType[item.typeKey] = (bytes: previous.bytes + item.bytes, count: previous.count + item.fileCount)
        }
    }

    func subtract(_ aggregate: TileAggregate) {
        fileCount = max(0, fileCount - aggregate.fileCount)
        totalBytes = max(0, totalBytes - aggregate.bytes)
        for item in aggregate.types {
            guard let previous = byType[item.typeKey] else { continue }
            let bytes = previous.bytes - item.bytes
            let count = previous.count - item.fileCount
            if bytes <= 0 || count <= 0 { byType.removeValue(forKey: item.typeKey) }
            else { byType[item.typeKey] = (bytes: bytes, count: count) }
        }
    }

    func subtract(_ node: Node, mode: SizeMode) {
        let bytes = node.bytes(mode)
        guard bytes > 0, !node.directory else { return }
        let key = node.typeKey.isEmpty ? FileType.unknown : node.typeKey
        guard let previous = byType[key] else { return }
        let remainingBytes = previous.bytes - bytes
        let remainingCount = previous.count - 1
        if remainingBytes <= 0 || remainingCount <= 0 { byType.removeValue(forKey: key) }
        else { byType[key] = (bytes: remainingBytes, count: remainingCount) }
        fileCount = max(0, fileCount - 1)
        totalBytes = max(0, totalBytes - bytes)
    }

    func finish(reason: TileAggregateReason) -> TileAggregate {
        var types: [TileTypeBreakdown] = []
        types.reserveCapacity(byType.count)
        for (key, value) in byType {
            types.append(TileTypeBreakdown(typeKey: key, bytes: value.bytes, fileCount: value.count))
        }
        types.sort {
            if $0.bytes == $1.bytes { return $0.typeKey < $1.typeKey }
            return $0.bytes > $1.bytes
        }
        return TileAggregate(reason: reason, fileCount: fileCount, bytes: totalBytes, types: types)
    }
}

private struct TreemapCacheKey: Hashable {
    let identity: NodeIdentity
    let mode: SizeMode
}

private struct TreemapChunkKey: Hashable {
    let identity: NodeIdentity
    let mode: SizeMode
    let index: Int
}

/// Per-scan cache. Sorting and descendant file-type summaries are reused while
/// the user zooms and pans; the cache is discarded when the scanned tree changes.
public final class TreemapLayoutCache: @unchecked Sendable {
    private let lock = NSLock()
    private var sorted: [TreemapCacheKey: [Node]] = [:]
    private var summaries: [TreemapCacheKey: TileAggregate] = [:]
    private var chunks: [TreemapChunkKey: TileAggregate] = [:]
    private var chunkSizes: [TreemapCacheKey: [Double]] = [:]

    public init() {}

    public func reset() {
        lock.lock(); defer { lock.unlock() }
        sorted.removeAll(keepingCapacity: false)
        summaries.removeAll(keepingCapacity: false)
        chunks.removeAll(keepingCapacity: false)
        chunkSizes.removeAll(keepingCapacity: false)
    }

    fileprivate func groupWeights(of node: Node, children: [Node], mode: SizeMode, chunkSize: Int, cancelled: ()->Bool)->[Double]? {
        let key=TreemapCacheKey(identity:node.identity,mode:mode)
        lock.lock();defer{lock.unlock()}
        if let cached=chunkSizes[key]{return cached}
        var weights:[Double]=[]
        for start in stride(from:0,to:children.count,by:chunkSize) {
            if cancelled(){return nil}
            let end=min(children.count,start+chunkSize)
            weights.append(Double(children[start..<end].reduce(Int64(0)){$0+$1.bytes(mode)}))
        }
        chunkSizes[key]=weights
        return weights
    }

    fileprivate func sortedChildren(of node: Node, mode: SizeMode, cancelled: () -> Bool) -> [Node]? {
        let key = TreemapCacheKey(identity: node.identity, mode: mode)
        // Keep the lock through construction and sorting so rapid wheel events
        // cannot launch several simultaneous sorts of the same huge directory.
        lock.lock(); defer { lock.unlock() }
        if let value = sorted[key] { return value }

        var value: [Node] = []
        value.reserveCapacity(node.childCount)
        for index in 0..<node.childCount {
            if index & 0xFFF == 0 && cancelled() { return nil }
            let child = node.child(at: index)
            if child.bytes(mode) > 0 { value.append(child) }
        }
        guard !cancelled() else { return nil }
        value.sort { $0.bytes(mode) > $1.bytes(mode) }
        guard !cancelled() else { return nil }
        sorted[key] = value
        return value
    }

    fileprivate func summary(of node: Node, mode: SizeMode, cancelled: () -> Bool) -> TileAggregate? {
        let key = TreemapCacheKey(identity: node.identity, mode: mode)
        lock.lock(); defer { lock.unlock() }
        if let value = summaries[key] { return value }

        let builder = TileAggregateBuilder()
        guard builder.add(node, mode: mode, cancelled: cancelled), !cancelled() else { return nil }
        let value = builder.finish(reason: .compactFolder)
        summaries[key] = value
        return value
    }

    fileprivate func summary(of parent: Node, children: [Node], range: Range<Int>, chunk: Int, mode: SizeMode, cancelled: () -> Bool) -> TileAggregate? {
        let key = TreemapChunkKey(identity: parent.identity, mode: mode, index: chunk)
        lock.lock(); defer { lock.unlock() }
        if let value = chunks[key] { return value }
        let builder = TileAggregateBuilder()
        for index in range {
            if index & 0xFF == 0 && cancelled() { return nil }
            if !builder.add(children[index], mode: mode, cancelled: cancelled) { return nil }
        }
        guard !cancelled() else { return nil }
        let value = builder.finish(reason: .smallEntries)
        chunks[key] = value
        return value
    }
}

// Squarified layout adapted from WinDirStat TreeMapLayout.cpp, GPL-3.0-or-later.
// Copyright © WinDirStat Team; Swift adaptation.
public func arrange(_ weights: [Double], in bounds: CGRect) -> [CGRect] {
    guard bounds.width > 0, bounds.height > 0 else { return Array(repeating: .zero, count: weights.count) }
    let total = weights.reduce(0,+); guard total > 0 else { return Array(repeating: .zero, count: weights.count) }
    let scale = bounds.width * bounds.height / total
    var remaining = bounds, remainingWeight = total, head = 0, out = Array(repeating: CGRect.zero, count: weights.count)
    while head < weights.count && weights[head] > 0 && remaining.width > 0 && remaining.height > 0 {
        let horizontal = remaining.width >= remaining.height
        let thickness = horizontal ? remaining.height : remaining.width
        let factor = thickness * thickness / scale
        var end = head, sum = 0.0, worst = Double.infinity
        while end < weights.count && weights[end] > 0 {
            let next = sum + weights[end], squared = next * next
            let candidate = max(factor * weights[head] / squared, squared / factor / weights[end])
            if candidate > worst { break }
            worst = candidate; sum = next; end += 1
        }
        guard end > head else { break }
        let extent = horizontal ? remaining.width : remaining.height
        let width = min(extent, sum / remainingWeight * extent)
        var offset = horizontal ? remaining.minY : remaining.minX
        for i in head..<end {
            let length = i == end - 1 ? (horizontal ? remaining.maxY : remaining.maxX) - offset : weights[i] / sum * thickness
            out[i] = horizontal ? CGRect(x: remaining.minX, y: offset, width: width, height: length) : CGRect(x: offset, y: remaining.minY, width: length, height: width)
            offset += length
        }
        if horizontal { remaining.origin.x += width; remaining.size.width -= width } else { remaining.origin.y += width; remaining.size.height -= width }
        remainingWeight -= sum; head = end
    }
    return out
}
public func treemap(
    _ root: Node,
    mode: SizeMode,
    bounds: CGRect,
    visibleBounds: CGRect? = nil,
    detailScale: CGFloat = 1,
    cache: TreemapLayoutCache? = nil,
    cancelled: () -> Bool = { false }
) -> [Tile] {
    var output: [Tile] = []
    let visible = visibleBounds ?? bounds
    let scale = max(1, detailScale)
    let chunkSize = 4096

    func aggregate(_ node: Node, reason: TileAggregateReason) -> TileAggregate? {
        if let cache {
            guard let summary = cache.summary(of: node, mode: mode, cancelled: cancelled) else { return nil }
            return TileAggregate(reason: reason, fileCount: summary.fileCount, bytes: summary.bytes, types: summary.types)
        }
        let builder = TileAggregateBuilder()
        guard builder.add(node, mode: mode, cancelled: cancelled), !cancelled() else { return nil }
        return builder.finish(reason: reason)
    }

    func addToSummary(_ node: Node, _ builder: TileAggregateBuilder) -> Bool {
        if node.directory, let cache {
            guard let summary = cache.summary(of: node, mode: mode, cancelled: cancelled) else { return false }
            builder.merge(summary)
            return true
        }
        return builder.add(node, mode: mode, cancelled: cancelled)
    }

    func subtractFromSummary(_ node: Node, _ builder: TileAggregateBuilder) -> Bool {
        if node.directory {
            let childBuilder = TileAggregateBuilder()
            if let cache {
                guard let summary = cache.summary(of: node, mode: mode, cancelled: cancelled) else { return false }
                builder.subtract(summary)
                return true
            }
            guard childBuilder.add(node, mode: mode, cancelled: cancelled) else { return false }
            builder.subtract(childBuilder.finish(reason: .smallEntries))
        } else {
            builder.subtract(node, mode: mode)
        }
        return true
    }

    func summaryForChildren(_ children: ArraySlice<Node>, parent: Node, wholeParent: Bool, chunk: Int?) -> TileAggregate? {
        if wholeParent, let summary = aggregate(parent, reason: .smallEntries) { return summary }
        let builder = TileAggregateBuilder()
        for child in children {
            if !addToSummary(child, builder) { return nil }
        }
        guard !cancelled() else { return nil }
        return builder.finish(reason: .smallEntries)
    }

    func visitGroup(_ parent: Node, _ children: ArraySlice<Node>, _ rect: CGRect, wholeParent: Bool, chunk: Int?) {
        guard !cancelled(), !children.isEmpty, rect.width > 0, rect.height > 0,
              rect.intersects(visible) else { return }

        if rect.width * scale < 4 || rect.height * scale < 4 {
            let summary: TileAggregate?
            if wholeParent {
                summary = aggregate(parent, reason: .compactFolder)
            } else if let cache, let chunk, let sorted = cache.sortedChildren(of: parent, mode: mode, cancelled: cancelled) {
                let start = chunk * chunkSize
                let end = min(sorted.count, start + chunkSize)
                summary = cache.summary(of: parent, children: sorted, range: start..<end, chunk: chunk, mode: mode, cancelled: cancelled)
            } else {
                summary = summaryForChildren(children, parent: parent, wholeParent: false, chunk: chunk)
            }
            if let summary { output.append(Tile(node: parent, rect: rect, aggregate: summary)) }
            return
        }

        let groupBytes: Int64 = wholeParent ? parent.bytes(mode) : children.reduce(0) { $0 + $1.bytes(mode) }
        let cutoff = max(1, Double(groupBytes) * 9 / (rect.width * rect.height * Double(scale * scale)))
        let start = children.startIndex
        var low = 0, high = children.count
        while low < high {
            let middle = (low + high) / 2
            let child = children[children.index(start, offsetBy: middle)]
            if Double(child.bytes(mode)) >= cutoff { low = middle + 1 }
            else { high = middle }
        }
        let largeCount = low
        let smallCount = children.count - largeCount
        let largeChildren = children.prefix(largeCount)
        let smallChildren = children.suffix(smallCount)

        var remainder: Int64 = 0
        if smallCount > 0 {
            if largeCount == 0 { remainder = groupBytes }
            else { remainder = max(0,groupBytes-largeChildren.reduce(0) { $0 + $1.bytes(mode) }) }
        }

        var weights = largeChildren.map { Double($0.bytes(mode)) }
        var remainderIndex: Int? = nil
        if remainder > 0 {
            var insertionLow = 0, insertionHigh = weights.count
            while insertionLow < insertionHigh {
                let middle = (insertionLow + insertionHigh) / 2
                if weights[middle] >= Double(remainder) { insertionLow = middle + 1 }
                else { insertionHigh = middle }
            }
            weights.insert(Double(remainder), at: insertionLow)
            remainderIndex = insertionLow
        }

        let rectangles = arrange(weights, in: rect)
        var childOffset = 0
        for index in rectangles.indices {
            if cancelled() { return }
            let childRect = rectangles[index]
            if index == remainderIndex {
                guard childRect.intersects(visible) else { continue }
                let summary: TileAggregate?
                if largeCount == 0 {
                    if wholeParent {
                        summary = aggregate(parent, reason: .smallEntries)
                    } else if let cache, let chunk, let sorted = cache.sortedChildren(of: parent, mode: mode, cancelled: cancelled) {
                        let chunkStart = chunk * chunkSize
                        let chunkEnd = min(sorted.count, chunkStart + chunkSize)
                        summary = cache.summary(of: parent, children: sorted, range: chunkStart..<chunkEnd, chunk: chunk, mode: mode, cancelled: cancelled)
                    } else {
                        summary = summaryForChildren(smallChildren, parent: parent, wholeParent: false, chunk: chunk)
                    }
                } else if smallCount > largeCount, let cache {
                    let full: TileAggregate?
                    if wholeParent {
                        full = cache.summary(of: parent, mode: mode, cancelled: cancelled)
                    } else if let chunk, let sorted = cache.sortedChildren(of: parent, mode: mode, cancelled: cancelled) {
                        let chunkStart = chunk * chunkSize
                        let chunkEnd = min(sorted.count, chunkStart + chunkSize)
                        full = cache.summary(of: parent, children: sorted, range: chunkStart..<chunkEnd, chunk: chunk, mode: mode, cancelled: cancelled)
                    } else { full = nil }

                    if let full {
                        let builder = TileAggregateBuilder()
                        builder.merge(full)
                        var complete = true
                        for child in largeChildren {
                            if !subtractFromSummary(child, builder) { complete = false; break }
                        }
                        summary = complete && !cancelled() ? builder.finish(reason: .smallEntries) : nil
                    } else {
                        summary = summaryForChildren(smallChildren, parent: parent, wholeParent: false, chunk: chunk)
                    }
                } else {
                    summary = summaryForChildren(smallChildren, parent: parent, wholeParent: false, chunk: chunk)
                }
                if let summary { output.append(Tile(node: parent, rect: childRect, aggregate: summary)) }
            } else {
                let child = children[children.index(start, offsetBy: childOffset)]
                visit(child, childRect)
                childOffset += 1
            }
        }
    }

    func visit(_ node: Node, _ rect: CGRect) {
        guard !cancelled(), node.bytes(mode) > 0, rect.width > 0, rect.height > 0,
              rect.intersects(visible) else { return }
        if !node.directory {
            output.append(Tile(node: node, rect: rect, aggregate: nil))
            return
        }
        if rect.width * scale < 4 || rect.height * scale < 4 || node.childCount == 0 {
            if let summary = aggregate(node, reason: .compactFolder) {
                output.append(Tile(node: node, rect: rect, aggregate: summary))
            }
            return
        }

        let children: [Node]
        if let cache {
            guard let cached = cache.sortedChildren(of: node, mode: mode, cancelled: cancelled) else { return }
            children = cached
        } else {
            var values: [Node] = []
            values.reserveCapacity(node.childCount)
            for index in 0..<node.childCount {
                if index & 0xFFF == 0 && cancelled() { return }
                let child = node.child(at: index)
                if child.bytes(mode) > 0 { values.append(child) }
            }
            values.sort { $0.bytes(mode) > $1.bytes(mode) }
            children = values
        }
        guard !children.isEmpty else { return }

        // Large directories are split into fixed-size virtual groups. Only the
        // groups intersecting the viewport are subdivided, so zooming into a
        // folder with hundreds of thousands of files doesn't lay out every file.
        if children.count > chunkSize {
            let chunkCount = (children.count + chunkSize - 1) / chunkSize
            let chunkWeights:[Double]
            if let cache {
                guard let weights=cache.groupWeights(of:node,children:children,mode:mode,chunkSize:chunkSize,cancelled:cancelled) else{return}
                chunkWeights=weights
            } else {
                var weights:[Double]=[]
                weights.reserveCapacity(chunkCount)
                for chunk in 0..<chunkCount {
                    if cancelled(){return}
                    let start=chunk*chunkSize,end=min(children.count,start+chunkSize)
                    weights.append(Double(children[start..<end].reduce(Int64(0)){$0+$1.bytes(mode)}))
                }
                chunkWeights=weights
            }
            let rectangles = arrange(chunkWeights, in: rect)
            for chunk in rectangles.indices {
                if cancelled() { return }
                let chunkRect = rectangles[chunk]
                guard chunkRect.intersects(visible) else { continue }
                let start = chunk * chunkSize
                let end = min(children.count, start + chunkSize)
                visitGroup(node, children[start..<end], chunkRect, wholeParent: false, chunk: chunk)
            }
        } else {
            visitGroup(node, children[0..<children.count], rect, wholeParent: true, chunk: nil)
        }
    }

    visit(root, bounds)
    return output
}
