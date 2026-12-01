import Foundation
import CMacScan
#if canImport(Darwin)
import Darwin
#endif

private final class NativeCancellation { let check: () -> Bool; init(_ check:@escaping ()->Bool){self.check=check} }
private struct Job { let index: UInt32; let url: URL; let weight:Double }
private struct LocalItem { let name:String; let directory:Bool; let logical:Int64; let allocated:Int64; let inode:UInt64?; let ext:String }
private final class ScanState: @unchecked Sendable {
    let condition = NSCondition()
    var jobs: [Job] = []
    let builder:ArenaBuilder
    var pending = 0, count = 0, skipped = 0, issueCount = 0
    var issues: [String] = []
    var routineExclusions = 0
    var permissionExclusions = 0
    var unexpectedIssues:[String]=[]
    var issueCounts:[String:Int]=[:]
    var completedWeight=0.0
    var rootError: Int32?
    var seen = Set<UInt64>()
    var stopped = false
    var lastProgress = 0.0
    init(_ root: URL) { jobs = [Job(index: 0, url: root, weight:1)]; builder=ArenaBuilder(root:root); pending = 1 }
}
public enum Scanner {
    private static func containsPath(_ parent: String, _ child: String) -> Bool {
        child == parent || child.hasPrefix(parent == "/" ? "/" : parent + "/")
    }

    public static func normalizedRoots(_ urls: [URL]) -> [URL] {
        let sorted = urls.map { $0.standardizedFileURL }.sorted {
            let a = $0.pathComponents.count, b = $1.pathComponents.count
            return a == b ? $0.path < $1.path : a < b
        }
        var result: [URL] = []
        for url in sorted {
            if result.contains(where: { containsPath($0.path, url.path) }) { continue }
            result.append(url)
        }
        return result
    }

    public static func commonAncestor(of urls: [URL]) -> URL {
        let roots = normalizedRoots(urls)
        guard let first = roots.first else { return URL(fileURLWithPath: "/", isDirectory: true) }
        var prefix = first.pathComponents
        for url in roots.dropFirst() {
            let components = url.pathComponents
            var shared = 0
            while shared < min(prefix.count, components.count) && prefix[shared] == components[shared] { shared += 1 }
            prefix = Array(prefix.prefix(shared))
        }
        var path = "/"
        for component in prefix.dropFirst() { path = path == "/" ? "/" + component : path + "/" + component }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Build a virtual tree containing only the selected roots.
    public static func scan(_ urls: [URL], workers requested: Int? = nil, cancelled: @escaping () -> Bool = { false }, progress: @escaping (Int) -> Void = { _ in }, fractionProgress: @escaping (Double) -> Void = { _ in }) throws -> ScanResult {
        let roots = normalizedRoots(urls)
        guard !roots.isEmpty else { throw CocoaError(.fileReadNoSuchFile) }
        if roots.count == 1 {
            return try scan(roots[0], workers: requested, cancelled: cancelled, progress: progress, fractionProgress: fractionProgress)
        }
        var reports: [ScanResult] = []
        reports.reserveCapacity(roots.count)
        var completedFiles = 0
        for (index, url) in roots.enumerated() {
            if cancelled() { throw CancellationError() }
            let report = try scan(url, workers: requested, cancelled: cancelled,
                progress: { progress(completedFiles + $0) },
                fractionProgress: { fractionProgress((Double(index) + $0) / Double(roots.count)) })
            completedFiles += report.fileCount
            reports.append(report)
            progress(completedFiles)
            fractionProgress(Double(index + 1) / Double(roots.count))
        }
        let logical = reports.reduce(Int64(0)) { $0 + $1.root.logical }
        let allocated = reports.reduce(Int64(0)) { $0 + $1.root.allocated }
        let virtualRoot = Node(url: commonAncestor(of: roots), directory: true, logical: logical, allocated: allocated, children: reports.map(\.root))
        let unexpected = Array(reports.flatMap(\.unexpectedIssues).prefix(1000))
        fractionProgress(1)
        return ScanResult(
            root: virtualRoot,
            issues: reports.flatMap(\.issues),
            fileCount: reports.reduce(0) { $0 + $1.fileCount },
            skippedMounts: reports.reduce(0) { $0 + $1.skippedMounts },
            hasHardLinks: true,
            routineExclusions: reports.reduce(0) { $0 + $1.routineExclusions },
            unexpectedIssueCount: reports.reduce(0) { $0 + $1.unexpectedIssueCount },
            permissionExclusions: reports.reduce(0) { $0 + $1.permissionExclusions },
            unexpectedIssues: unexpected,
            issueCounts:reports.reduce(into:[:]) { counts,report in
                for (reason,count) in report.issueCounts { counts[reason,default:0]+=count }
            })
    }

    public static func scan(_ url: URL, workers requested: Int? = nil, forcePOSIX: Bool = false, forceMapping: Bool = false, cancelled: @escaping () -> Bool = { false }, progress: @escaping (Int) -> Void = { _ in }, fractionProgress: @escaping (Double) -> Void = { _ in }) throws -> ScanResult {
        let device = url.path.withCString { ms_device($0) }
        guard device != UInt64.max else { throw CocoaError(.fileReadNoSuchFile) }
        let root = url.standardizedFileURL
        var rootStat = stat()
        guard lstat(root.path, &rootStat) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        if (rootStat.st_mode & mode_t(S_IFMT)) != mode_t(S_IFDIR) { let r=try LegacyScanner.scan(root, cancelled: cancelled, progress: progress);fractionProgress(1);return r }
        let volume = try? root.resourceValues(forKeys:[.volumeIsLocalKey,.volumeIsInternalKey,.volumeIsRemovableKey])
        let cpus = ProcessInfo.processInfo.activeProcessorCount
        var performanceCores: Int32 = 0
        #if canImport(Darwin)
        var length = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &performanceCores, &length, nil, 0) != 0 { performanceCores = 0 }
        #endif
        let internalWorkers = min(8,max(1,performanceCores > 0 ? Int(performanceCores) : max(1,cpus/2)))
        let automatic = (volume?.volumeIsLocal == false || volume?.volumeIsInternal == false || volume?.volumeIsRemovable == true) ? min(2,internalWorkers) : internalWorkers
        let workers = max(1, min(16, requested ?? automatic))
        let state = ScanState(root)
        let nativeCancel = NativeCancellation(cancelled)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "macdirstat.scan", qos: .userInitiated, attributes: .concurrent)
        for _ in 0..<workers {
            queue.async(group: group) {
                #if canImport(Darwin)
                let previousPolicy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
                let noMaterialization = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)==0
                defer { if previousPolicy >= 0 { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, previousPolicy) } }
                #else
                let noMaterialization = false
                #endif
                while true {
                    let keepGoing = autoreleasepool { () -> Bool in
                    state.condition.lock()
                    while state.jobs.isEmpty && state.pending > 0 && !state.stopped { state.condition.wait() }
                    if state.stopped || state.pending == 0 || cancelled() {
                        if cancelled() { state.stopped = true; state.condition.broadcast() }
                        state.condition.unlock(); return false
                    }
                    let job = state.jobs.removeLast()
                    state.condition.unlock()
                    let parentPath = job.url.path
                    var list = parentPath.withCString { ms_list_cancel($0, device, forcePOSIX ? 1 : 0, { ctx in
                        guard let ctx else { return 0 }; return Unmanaged<NativeCancellation>.fromOpaque(ctx).takeUnretainedValue().check() ? 1 : 0
                    }, Unmanaged.passUnretained(nativeCancel).toOpaque()) }
                    var entries:[LocalItem]=[], localIssues:[String]=[]
                    var dirs=0,files=0
                    var skipped = 0, routine = 0, permission = 0
                    var localUnexpected:[String]=[]
                    var localCounts:[String:Int]=[:]
                    func record(_ path:String,_ code:Int32){
                        let reason=ScanIssuePolicy.reason(code,noMaterialization:noMaterialization)
                        let message=path+" — "+reason
                        localIssues.append(message)
                        localCounts[reason,default:0]+=1
                        if ScanIssuePolicy.routine(code,noMaterialization:noMaterialization){routine+=1;if ScanIssuePolicy.permission(code){permission+=1}}else{localUnexpected.append(message)}
                    }
                    let rootError: Int32? = job.index == 0 && list.error != 0 ? list.error : nil
                    if list.error != 0 {
                        record(job.url.path,list.error)
                    }
                    if let items = list.items {
                        for i in 0..<list.count {
                            if i % 256 == 0 && cancelled() { break }
                            let item = items[i]
                            guard let raw = item.name, let name = String(validatingUTF8: raw) else { let message=job.url.path+" — Invalid filename encoding";localIssues.append(message);localUnexpected.append(message);localCounts["Invalid filename encoding",default:0]+=1;continue }
                            if item.error != 0 { record(parentPath+"/"+name,item.error);continue }
                            switch item.kind {
                            case 1:
                                files+=1;entries.append(LocalItem(name:name,directory:false,logical:max(0,item.logical),allocated:max(0,item.allocated),inode:item.links>1 ? item.inode:nil,ext:FileType.classify(name:name,parent:parentPath,mode:item.mode,logical:item.logical)))
                            case 2: dirs+=1;entries.append(LocalItem(name:name,directory:true,logical:0,allocated:0,inode:nil,ext:""))
                            case 3: skipped += 1
                            default: break
                            }
                        }
                    }
                    ms_free(&list)
                    state.condition.lock()
                    if cancelled() { state.stopped = true; state.condition.broadcast(); state.condition.unlock(); return false }
                    if let rootError {
                        state.rootError=rootError;state.stopped=true;state.condition.broadcast();state.condition.unlock();return false
                    }
                    // Divide a directory's estimated work among discovered children.
                    // No second filesystem walk; completed work is monotonic.
                    let localWeight=dirs==0 ? job.weight : job.weight*0.05
                    let childWeight=dirs==0 ? 0 : (job.weight-localWeight)/Double(dirs)
                    state.completedWeight=min(1,state.completedWeight+localWeight)
                    let start=state.builder.records.count
                    for entry in entries {
                        let allocated=entry.inode.map{state.seen.insert($0).inserted ? entry.allocated:0} ?? entry.allocated
                        guard let id=state.builder.append(parent:job.index,name:entry.name,directory:entry.directory,logical:entry.logical,allocated:allocated,ext:entry.ext) else{state.stopped=true;state.condition.broadcast();state.condition.unlock();return false}
                        if entry.directory{state.jobs.append(Job(index:id,url:job.url.appendingPathComponent(entry.name,isDirectory:true),weight:childWeight))}
                    }
                    state.builder.setChildren(job.index,start:start,count:entries.count)
                    state.pending += dirs - 1
                    state.count += files
                    state.skipped += skipped
                    state.issueCount += localIssues.count
                    state.routineExclusions += routine
                    state.permissionExclusions += permission
                    for (reason,count) in localCounts {state.issueCounts[reason,default:0]+=count}
                    if state.unexpectedIssues.count<1000 {state.unexpectedIssues.append(contentsOf:localUnexpected.prefix(1000-state.unexpectedIssues.count))}
                    if state.issues.count < 10000 { state.issues.append(contentsOf: localIssues.prefix(10000-state.issues.count)) }
                    let now = ProcessInfo.processInfo.systemUptime
                    if now-state.lastProgress >= 0.15 { state.lastProgress=now; progress(state.count);fractionProgress(state.completedWeight) }
                    state.condition.broadcast()
                    state.condition.unlock()
                    return true
                    }
                    if !keepGoing { return }
                }
            }
        }
        group.wait()
        if let code=state.rootError { throw NSError(domain:NSPOSIXErrorDomain,code:Int(code),userInfo:[NSFilePathErrorKey:root.path]) }
        if state.builder.failed {throw CocoaError(.fileReadTooLarge)}
        if state.stopped || cancelled() { throw CancellationError() }
        progress(state.count);fractionProgress(1)
        let built=try state.builder.finalize(cancelled:cancelled,forceMapping:forceMapping)
        if state.issueCount > state.issues.count { state.issues.append("Additional inaccessible entries: " + String(state.issueCount-state.issues.count)) }
        progress(state.count)
        return ScanResult(root:built,issues:state.issues,fileCount:state.count,skippedMounts:state.skipped,hasHardLinks:!state.seen.isEmpty,routineExclusions:state.routineExclusions,unexpectedIssueCount:state.issueCount-state.routineExclusions,permissionExclusions:state.permissionExclusions,unexpectedIssues:state.unexpectedIssues,issueCounts:state.issueCounts)
    }
}
