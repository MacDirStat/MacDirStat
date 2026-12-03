import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
public struct SearchPage: Sendable { public let nodes:[Node]; public let total:Int }
public final class FileIndex: @unchecked Sendable {
    private let files: [Node]
    private let normalizedNames: [String]
    private let parentIDs: [UInt32]
    private let normalizedParents: [String]
    private let logicalOrder: [UInt32]
    private let allocatedOrder: [UInt32]
    private let typeLock = NSLock()
    private var logicalStats: [ExtensionStat]
    private var allocatedStats: [ExtensionStat]
    public let grouping: TypeGrouping
    private var groupedLogicalStats: [ExtensionStat]
    private var groupedAllocatedStats: [ExtensionStat]
    private var logicalBuckets: [String: (bytes: Int64, count: Int)]
    private var allocatedBuckets: [String: (bytes: Int64, count: Int)]
    public init(root: Node) {
        var files: [Node] = [], names: [String] = [], parentIDs: [UInt32] = [], parents: [String] = []
        func walk(_ n: Node, _ parent: Int) {
            if n.directory {
                let id = parents.count
                parents.append(Self.normalize(n.id))
                for i in 0..<n.childCount {walk(n.child(at:i),id)}
            } else {
                files.append(n); names.append(Self.normalize(n.name)); parentIDs.append(UInt32(parent))
            }
        }
        parents.append(Self.normalize(root.url.deletingLastPathComponent().path))
        walk(root,0)
        self.files = files; self.normalizedNames = names; self.parentIDs = parentIDs; self.normalizedParents = parents
        logicalOrder = files.indices.map(UInt32.init).sorted { files[Int($0)].logical > files[Int($1)].logical }
        allocatedOrder = files.indices.map(UInt32.init).sorted { files[Int($0)].allocated > files[Int($1)].allocated }
        logicalBuckets = Self.makeBuckets(files, mode: .logical)
        allocatedBuckets = Self.makeBuckets(files, mode: .allocated)
        logicalStats = Self.makeStats(logicalBuckets)
        allocatedStats = Self.makeStats(allocatedBuckets)
        grouping = TypeGrouping(logical:logicalStats,allocated:allocatedStats)
        groupedLogicalStats = grouping.grouped(logicalStats)
        groupedAllocatedStats = grouping.grouped(allocatedStats)
    }
    public func stats(_ mode: SizeMode) -> [ExtensionStat] {
        typeLock.lock(); defer { typeLock.unlock() }
        return mode == .logical ? logicalStats : allocatedStats
    }

    public func groupedStats(_ mode:SizeMode)->[ExtensionStat] {
        typeLock.lock(); defer {typeLock.unlock()}
        return mode == .logical ? groupedLogicalStats : groupedAllocatedStats
    }
    public func rawKeys(for selected:Set<String>,mode:SizeMode)->Set<String> {
        guard !selected.isEmpty else {return []}
        let keys=grouping.rawKeys(selected,in:stats(mode))
        return keys.isEmpty ? ["/no-selected-types"] : keys
    }
    public func rareMembers(_ mode:SizeMode)->[ExtensionStat] { grouping.members(stats(mode)) }

    private static func makeBuckets(_ files:[Node], mode:SizeMode)->[String:(bytes:Int64,count:Int)] {
        var buckets:[String:(bytes:Int64,count:Int)] = [:]
        for file in files {
            let key=file.typeKey
            let old = buckets[key] ?? (bytes:0,count:0)
            buckets[key] = (old.bytes + file.bytes(mode), old.count + 1)
        }
        return buckets
    }

    private static func makeStats(_ buckets:[String:(bytes:Int64,count:Int)])->[ExtensionStat] {
        buckets.map { ExtensionStat(ext:$0.key,bytes:$0.value.bytes,count:$0.value.count) }
            .sorted { $0.bytes == $1.bytes ? $0.ext < $1.ext : $0.bytes > $1.bytes }
    }

    private static func adjust(_ buckets:inout [String:(bytes:Int64,count:Int)],
                               key:String, bytes:Int64, count:Int) {
        let old = buckets[key] ?? (bytes:0,count:0)
        let next = (bytes:old.bytes + bytes,count:old.count + count)
        if next.count <= 0 { buckets.removeValue(forKey:key) }
        else { buckets[key] = next }
    }

    private func applyTypeUpdates(_ updates:[(Node,String)]) {
        guard !updates.isEmpty else { return }
        typeLock.lock()
        defer { typeLock.unlock() }
        for (node,newKey) in updates {
            let oldKey = node.typeKey
            guard oldKey != newKey else { continue }
            node.setTypeKeyOverride(newKey)
            Self.adjust(&logicalBuckets,key:oldKey,bytes:-node.logical,count:-1)
            Self.adjust(&logicalBuckets,key:newKey,bytes:node.logical,count:1)
            Self.adjust(&allocatedBuckets,key:oldKey,bytes:-node.allocated,count:-1)
            Self.adjust(&allocatedBuckets,key:newKey,bytes:node.allocated,count:1)
        }
        logicalStats = Self.makeStats(logicalBuckets)
        allocatedStats = Self.makeStats(allocatedBuckets)
        groupedLogicalStats = grouping.grouped(logicalStats)
        groupedAllocatedStats = grouping.grouped(allocatedStats)
    }

    /// Identifies only extensionless files still classified as unknown or executable.
    /// Uses at most two background workers and publishes small batches without delaying the scan.
    @discardableResult
    public func identifyUnknownTypes(in roots:[URL], workers:Int=2,
                                     cache:TypeIdentificationCache = .shared,
                                     cancelled:()->Bool={false},
                                     progress:@escaping (_ processed:Int,_ total:Int,_ identified:Int)->Void={_,_,_ in}) -> Int {
        let localRoots = roots.compactMap { url -> String? in
            guard let values = try? url.resourceValues(forKeys:[.volumeIsLocalKey]),
                  values.volumeIsLocal == true else { return nil }
            return url.standardizedFileURL.path
        }
        guard !localRoots.isEmpty else { progress(0,0,0); return 0 }
        func belongs(_ path:String,_ root:String)->Bool {
            path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
        }
        var candidates:[Node]=[]
        for (i,raw) in allocatedOrder.enumerated() {
            if i & 4095 == 0 && cancelled(){return 0}
            let file=files[Int(raw)]
            if FileType.needsIdentification(file.typeKey) && localRoots.contains(where:{belongs(file.id,$0)}) { candidates.append(file) }
        }
        let total = candidates.count
        progress(0,total,0)
        guard total > 0 else { return 0 }

        let workerCount = min(2,max(1,workers))
        let stateLock = NSLock()
        var nextIndex = 0
        var processed = 0
        var identified = 0
        var pending:[(Node,String)] = []
        var lastPublish = ProcessInfo.processInfo.systemUptime
        var lastPublishedProcessed = 0

        DispatchQueue.concurrentPerform(iterations:workerCount) { _ in
            while !cancelled() {
                stateLock.lock()
                guard nextIndex < total else { stateLock.unlock(); break }
                let node = candidates[nextIndex]
                nextIndex += 1
                stateLock.unlock()

                var detectedKey:String?
                let path=node.id
                if let snapshot = FileType.snapshot(path:path) {
                    let fingerprint = snapshot.key
                    if let cached = cache.result(for:fingerprint) {
                        if FileType.snapshot(path:path)?.key == fingerprint {
                        if FileType.isDetectedType(cached) { detectedKey = cached }
                        else if cached.isEmpty { detectedKey=FileType.contextualUnknown(path:path) }
                        }
                    } else {
                        switch FileType.detect(path:path,expected:snapshot) {
                        case .identified(let key):
                            if FileType.snapshot(path:path)?.key == fingerprint {
                                cache.store(key,for:fingerprint)
                                detectedKey = key
                            }
                        case .noMatch:
                            if FileType.snapshot(path:path)?.key == fingerprint {
                                cache.store("",for:fingerprint)
                                detectedKey=FileType.contextualUnknown(path:path)
                            }
                        case .inaccessible:
                            break
                        }
                    }
                }

                var batch:[(Node,String)] = []
                var publishProgress = false
                var currentProcessed = 0
                var currentIdentified = 0
                stateLock.lock()
                processed += 1
                if let key = detectedKey, key != node.typeKey {
                    pending.append((node,key))
                    identified += 1
                }
                let now = ProcessInfo.processInfo.systemUptime
                if pending.count >= 1024 || now - lastPublish >= 0.75 || processed == total {
                    batch = pending
                    pending.removeAll(keepingCapacity:true)
                    currentProcessed = processed
                    currentIdentified = identified
                    lastPublish = now
                    lastPublishedProcessed = processed
                    publishProgress = true
                    applyTypeUpdates(batch)
                }
                if publishProgress { progress(currentProcessed,total,currentIdentified) }
                stateLock.unlock()
            }
        }

        stateLock.lock()
        let finalBatch = pending
        pending.removeAll()
        let finalProcessed = processed
        let finalIdentified = identified
        let shouldPublishFinal = finalProcessed != lastPublishedProcessed
        lastPublishedProcessed = finalProcessed
        applyTypeUpdates(finalBatch)
        stateLock.unlock()
        cache.flush()
        if shouldPublishFinal { progress(finalProcessed,total,finalIdentified) }
        return finalIdentified
    }
    public var count:Int { files.count }
    public func search(_ query: String, ext: String?, mode: SizeMode, limit: Int = 5000, cancelled: () -> Bool = {false}) -> [Node] {
        queryPage(query,ext:ext,mode:mode,offset:0,limit:limit,countAll:false,cancelled:cancelled).nodes
    }
    public func queryPage(_ query:String,ext:String?,mode:SizeMode,offset:Int=0,limit:Int=500,countAll:Bool=true,selectedExtensions:Set<String>=[],selectedTypeKeys:Set<String>=[],cancelled:()->Bool={false})->SearchPage {
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let terms = text.split(whereSeparator: { $0.isWhitespace }).prefix(32).map(String.init)
        var words: [String] = [], extensions: [String] = []
        var sizes: [(Bool,Int64)] = []
        for term in terms {
            if term.lowercased().hasPrefix("ext:") && term.count > 4 {
                extensions.append(String(term.dropFirst(4)).trimmingCharacters(in:CharacterSet(charactersIn:".")).lowercased())
            } else if term.lowercased().hasPrefix("size:") {
                let value = String(term.dropFirst(5))
                if let op = value.first, op == ">" || op == "<", let bytes = Self.parseBytes(String(value.dropFirst())) { sizes.append((op == ">",bytes)) }
                else { words.append(term) }
            } else { words.append(term) }
        }
        let plainWords = words.filter { !$0.contains("/") }.map(Self.normalize)
        let pathWords = words.filter { $0.contains("/") }.map(Self.normalize)
        // Each directory's normalized path is searched once per term, not once per file.
        var parentMatches: [[Bool]] = []
        for word in plainWords {
            if cancelled() { return SearchPage(nodes:[],total:0) }
            parentMatches.append(normalizedParents.map { Self.contains($0,word) })
        }
        let order = mode == .logical ? logicalOrder : allocatedOrder
        var output: [Node] = []; output.reserveCapacity(min(limit,files.count))
        guard limit > 0 else { return SearchPage(nodes:[],total:0) }
        var matchesCount = 0
        let offset = max(0,offset)
        if words.isEmpty && extensions.isEmpty && sizes.isEmpty && ext == nil && selectedExtensions.isEmpty && selectedTypeKeys.isEmpty {
            let lower=min(offset,order.count), upper=lower+min(limit,order.count-lower)
            return SearchPage(nodes:order[lower..<upper].map{files[Int($0)]},total:order.count)
        }
        let pureTypes = words.isEmpty && extensions.isEmpty && sizes.isEmpty && ext == nil && selectedExtensions.isEmpty && !selectedTypeKeys.isEmpty
        let knownTotal: Int? = pureTypes && countAll ? stats(mode).filter{selectedTypeKeys.contains($0.ext)}.reduce(0){$0+$1.count} : nil
        if let knownTotal,offset>=knownTotal {return SearchPage(nodes:[],total:knownTotal)}
        for (position,rawIndex) in order.enumerated() {
            let i = Int(rawIndex)
            if position % 256 == 0 && cancelled() { return SearchPage(nodes:[],total:0) }
            let f = files[i]
            if let ext, f.ext != ext { continue }
            if !selectedExtensions.isEmpty && !selectedExtensions.contains(f.ext) { continue }
            if !selectedTypeKeys.isEmpty && !selectedTypeKeys.contains(f.typeKey) { continue }
            if !extensions.isEmpty && !extensions.contains(f.ext) { continue }
            if !sizes.allSatisfy({ $0.0 ? f.bytes(mode) > $0.1 : f.bytes(mode) < $0.1 }) { continue }
            var matches = true
            for (j,word) in plainWords.enumerated() {
                if !parentMatches[j][Int(parentIDs[i])] && !Self.contains(normalizedNames[i],word) { matches = false; break }
            }
            if !matches { continue }
            if !pathWords.isEmpty {
                let path = Self.normalize(f.id)
                if !pathWords.allSatisfy({ Self.contains(path,$0) }) { continue }
            }
            if matchesCount >= offset && output.count < limit { output.append(f) }
            matchesCount += 1
            if (!countAll || knownTotal != nil) && output.count >= limit { break }
        }
        return SearchPage(nodes:output,total:knownTotal ?? matchesCount)
    }
    private static func normalize(_ s: String) -> String {
        if s.utf8.allSatisfy({ $0 < 128 }) { return s.lowercased() }
        return s.folding(options:[.caseInsensitive],locale:nil).precomposedStringWithCanonicalMapping
    }
    private static func contains(_ haystack: String, _ needle: String) -> Bool {
        haystack.withCString { h in needle.withCString { n in strstr(h,n) != nil } }
    }
    private static func parseBytes(_ s:String)->Int64? {
        let v=s.uppercased()
        for (suffix,multiplier) in [("TIB",1099511627776.0),("GIB",1073741824.0),("MIB",1048576.0),("KIB",1024.0),("TB",1e12),("GB",1e9),("MB",1e6),("KB",1e3),("B",1.0)] {
            if v.hasSuffix(suffix),let n=Double(v.dropLast(suffix.count)),n.isFinite,n>=0,n*multiplier < Double(Int64.max) { return Int64(n*multiplier) }
        }
        if let n=Int64(v),n>=0 {return n};return nil
    }
}
