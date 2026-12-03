import Foundation
import DirStatCore
import CMacScan
import CoreGraphics
let fm = FileManager.default

// Focused regression fixtures for type-aware treemap aggregation.
func verifyAggregateTreemap() {
 let smallFiles = [
  Node(parentPath: "/root", name: "large.bin", directory: false, logical: 975, allocated: 975, typeKey: "bin"),
  Node(parentPath: "/root", name: "first.jpg", directory: false, logical: 10, allocated: 10, typeKey: "jpeg"),
  Node(parentPath: "/root", name: "second.jpg", directory: false, logical: 10, allocated: 10, typeKey: "jpeg"),
  Node(parentPath: "/root", name: "notes.pdf", directory: false, logical: 5, allocated: 5, typeKey: "pdf")
 ]
 let root = Node(parentPath: "/", name: "root", directory: true, logical: 1000, allocated: 1000, children: smallFiles)
 let tiles = treemap(root, mode: .logical, bounds: CGRect(x: 0, y: 0, width: 10, height: 10))
 guard let aggregate = tiles.compactMap(\.aggregate).first else { fatalError("small-entry aggregate missing") }
 precondition(aggregate.reason == .smallEntries && aggregate.fileCount == 3 && aggregate.bytes == 25)
 precondition(aggregate.dominantTypeKey == "jpeg" && aggregate.types.map(\.typeKey) == ["jpeg", "pdf"])
 precondition(aggregate.types.map(\.bytes) == [20, 5])

 let nestedFiles = [
  Node(parentPath: "/root/tiny", name: "one.png", directory: false, logical: 40, allocated: 40, typeKey: "png"),
  Node(parentPath: "/root/tiny", name: "two.png", directory: false, logical: 60, allocated: 60, typeKey: "png"),
  Node(parentPath: "/root/tiny", name: "readme.txt", directory: false, logical: 20, allocated: 20, typeKey: "txt")
 ]
 let tiny = Node(parentPath: "/root", name: "tiny", directory: true, logical: 120, allocated: 120, children: nestedFiles)
 let tinyRoot = Node(parentPath: "/", name: "root", directory: true, logical: 120, allocated: 120, children: [tiny])
 let compact = treemap(tinyRoot, mode: .logical, bounds: CGRect(x: 0, y: 0, width: 2, height: 100))
 guard let compactSummary = compact.first?.aggregate else { fatalError("compact-folder aggregate missing") }
 precondition(compactSummary.reason == .compactFolder && compactSummary.fileCount == 3 && compactSummary.dominantTypeKey == "png")
 print("type-aware aggregate fixtures passed: dominant type, bytes, file counts, and compact-folder summaries")

 // Exercise the same path with a high-fan-out directory without materialising
 // a second full array of grouped Node values inside the treemap algorithm.
 let bulkFiles = (0..<30_000).map { index in
  Node(parentPath: "/bulk", name: "item-\(index).\(index % 3 == 0 ? "pdf" : "jpg")", directory: false, logical: 1, allocated: 1, typeKey: index % 3 == 0 ? "pdf" : "jpeg")
 }
 let bulk = Node(parentPath: "/", name: "bulk", directory: true, logical: 100_000, allocated: 100_000, children: bulkFiles + [
  Node(parentPath: "/bulk", name: "large.bin", directory: false, logical: 70_000, allocated: 70_000, typeKey: "bin")
 ])
 let bulkCache = TreemapLayoutCache()
 let bulkBounds = CGRect(x: 0, y: 0, width: 1200, height: 600)
 let bulkTiles = treemap(bulk, mode: .logical, bounds: bulkBounds, cache: bulkCache)
 let bulkAggregates = bulkTiles.compactMap(\.aggregate)
 let groupedFiles = bulkAggregates.reduce(0) { $0 + $1.fileCount }
 let groupedBytes = bulkAggregates.reduce(Int64(0)) { $0 + $1.bytes }
 var groupedTypes: [String: Int] = [:]
 for aggregate in bulkAggregates {
  for type in aggregate.types { groupedTypes[type.typeKey, default: 0] += type.fileCount }
 }
 precondition(groupedFiles == 30_000 && groupedBytes == 30_000)
 precondition(groupedTypes["jpeg"] == 20_000 && groupedTypes["pdf"] == 10_000)
 let bulkArea = bulkTiles.reduce(0.0) { $0 + $1.rect.width * $1.rect.height }
 precondition(abs(bulkArea - 1200 * 600) < 0.01, "bulk treemap area mismatch")
 let viewport = bulkBounds
 let zoomedBulk = treemap(bulk, mode: .logical, bounds: bulkBounds, visibleBounds: viewport, detailScale: 4, cache: bulkCache)
 precondition(zoomedBulk.allSatisfy { $0.rect.intersects(viewport) }, "zoomed layout emitted off-screen tiles")
 precondition(zoomedBulk.count > bulkTiles.count, "zoom should expose more file detail")
 print("30,000-file virtual grouping regression passed: \(bulkAggregates.count) overview groups; \(zoomedBulk.count) visible detail tiles")
}

func verifyZoomAndViewport() {
 let files = [Node(parentPath: "/root", name: "large.bin", directory: false, logical: 900, allocated: 900, typeKey: "bin")] + (0..<100).map { index in
  Node(parentPath: "/root", name: "small-\(index).\(index.isMultiple(of: 2) ? "jpg" : "pdf")", directory: false, logical: 1, allocated: 1, typeKey: index.isMultiple(of: 2) ? "jpeg" : "pdf")
 }
 let root = Node(parentPath: "/", name: "root", directory: true, logical: 1000, allocated: 1000, children: files)
 let cache = TreemapLayoutCache()
 let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
 let overview = treemap(root, mode: .logical, bounds: bounds, detailScale: 1, cache: cache)
 guard let grouped = overview.compactMap(\.aggregate).first else { fatalError("overview should group small files") }
 precondition(grouped.fileCount == 100 && grouped.bytes == 100)
 let detail = treemap(root, mode: .logical, bounds: bounds, detailScale: 10, cache: cache)
 precondition(detail.count == 101 && detail.allSatisfy { $0.aggregate == nil }, "zoom should reveal the grouped files")
 let area = detail.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
 precondition(abs(area - 100) < 0.001, "zoomed layout area mismatch")

 let leftFiles = [
  Node(parentPath: "/root/left", name: "a.jpg", directory: false, logical: 250, allocated: 250, typeKey: "jpeg"),
  Node(parentPath: "/root/left", name: "b.pdf", directory: false, logical: 250, allocated: 250, typeKey: "pdf")
 ]
 let rightFiles = [
  Node(parentPath: "/root/right", name: "c.png", directory: false, logical: 250, allocated: 250, typeKey: "png"),
  Node(parentPath: "/root/right", name: "d.txt", directory: false, logical: 250, allocated: 250, typeKey: "txt")
 ]
 let left = Node(parentPath: "/root", name: "left", directory: true, logical: 500, allocated: 500, children: leftFiles)
 let right = Node(parentPath: "/root", name: "right", directory: true, logical: 500, allocated: 500, children: rightFiles)
 let splitRoot = Node(parentPath: "/", name: "root", directory: true, logical: 1000, allocated: 1000, children: [left, right])
 let full = treemap(splitRoot, mode: .logical, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
 let viewport = CGRect(x: 0, y: 0, width: 49, height: 100)
 let clipped = treemap(splitRoot, mode: .logical, bounds: CGRect(x: 0, y: 0, width: 100, height: 100), visibleBounds: viewport)
 precondition(clipped.count < full.count && clipped.allSatisfy { $0.rect.intersects(viewport) }, "viewport culling failed")
 print("mouse-zoom LOD and viewport-culling fixtures passed")
}

verifyAggregateTreemap()
verifyZoomAndViewport()
let root = fm.temporaryDirectory.appendingPathComponent("MacDirStat-fixture-" + UUID().uuidString)
try fm.createDirectory(at:root,withIntermediateDirectories:true)
defer { try? fm.removeItem(at:root) }
let sub = root.appendingPathComponent("nested")
try fm.createDirectory(at:sub,withIntermediateDirectories:true)
let a = root.appendingPathComponent("a.txt"), b = sub.appendingPathComponent("linked.txt")
try Data(repeating:7,count:8192).write(to:a)
try fm.linkItem(at:a,to:b)
let sparse = sub.appendingPathComponent("sparse")
fm.createFile(atPath:sparse.path,contents:nil)
let h = try FileHandle(forWritingTo:sparse); try h.truncate(atOffset:1<<24);try h.close()
try Data().write(to:root.appendingPathComponent("empty"))
try fm.createSymbolicLink(at:sub.appendingPathComponent("loop"),withDestinationURL:root)
try Data(repeating:1,count:300).write(to:root.appendingPathComponent("unicode-é-💡.txt"))
func signature(_ r:ScanResult)->String { "\(r.fileCount)|\(r.root.logical)|\(r.root.allocated)|\(r.issues.count)|\(r.skippedMounts)" }
let reference = try LegacyScanner.scan(root)
let idx = FileIndex(root:reference.root)
precondition(idx.search("ext:txt",ext:nil,mode:.logical).count == 3)
precondition(idx.search("size:>1MB",ext:nil,mode:.logical).count == 1)
precondition(idx.search("unicode-é",ext:nil,mode:.logical).count == 1)
precondition(idx.search("ext:txt size:>1KB",ext:nil,mode:.logical).count == 2)
precondition(idx.search("",ext:nil,mode:.logical,limit:1).first?.name == "sparse")
precondition(idx.search("missing",ext:nil,mode:.logical).isEmpty)
let bounds = CGRect(x:0,y:0,width:1000,height:600)
for mode in SizeMode.allCases {
 let tiles=treemap(reference.root,mode:mode,bounds:bounds)
 let area=tiles.reduce(0.0){$0+$1.rect.width*$1.rect.height}
 precondition(abs(area-bounds.width*bounds.height)<0.01,"treemap area mismatch")
 for i in tiles.indices {for j in 0..<i { let r=tiles[i].rect.intersection(tiles[j].rect);precondition(r.isEmpty || r.width*r.height<0.001)}}
}
print("search and treemap fixtures passed")
for n in [1,2,4,8] {
 let r = try Scanner.scan(root,workers:n)
 precondition(signature(r)==signature(reference),"fixture mismatch \(signature(r)) vs \(signature(reference))")
}
precondition(signature(try! Scanner.scan(root,forcePOSIX:true))==signature(reference))
do { _ = try Scanner.scan(root,cancelled:{true}); fatalError("cancel failed") } catch is CancellationError {}
var sample = root.path.withCString { ms_list($0, ms_device($0),0) }
print("fixture passed: \(signature(reference)); root fallback=\(sample.fallback)")
ms_free(&sample)
let page = idx.queryPage("",ext:nil,mode:.logical,offset:1,limit:2)
precondition(page.total==5 && page.nodes.count==2)
let clean = root.appendingPathComponent("clean")
let d1=clean.appendingPathComponent("one"), d2=clean.appendingPathComponent("two")
try fm.createDirectory(at:d1,withIntermediateDirectories:true)
try fm.createDirectory(at:d2,withIntermediateDirectories:true)
let changed=d1.appendingPathComponent("changed.txt")
try Data(repeating:1,count:4096).write(to:changed)
try Data(repeating:1,count:2048).write(to:d2.appendingPathComponent("unchanged"))
let oldClean=try Scanner.scan(clean)
try Data(repeating:2,count:16384).write(to:changed)
try Data(repeating:3,count:4096).write(to:d1.appendingPathComponent("new"))
let inc=try Reconciliation.update(oldClean,changed:[changed.path])
let full=try Scanner.scan(clean)
if clean.path.withCString({ms_is_apfs($0) != 0}) {
    precondition(inc == nil, "APFS must refresh clone reference counts globally")
} else {
    precondition(inc != nil && signature(inc!)==signature(full),"incremental mismatch")
    precondition(inc!.root.children.first(where:{$0.name=="two"})?.allocated == oldClean.root.children.first(where:{$0.name=="two"})?.allocated)
}
let rootChange=try Reconciliation.update(oldClean,changed:[clean.path]);precondition(rootChange==nil)
let hardlinkFallback=try Reconciliation.update(reference,changed:[a.path]);precondition(hardlinkFallback==nil)
var cList=clean.path.withCString {ms_list_cancel($0,ms_device($0),0,{_ in 1},nil)}
precondition(cList.error==ECANCELED && cList.count==0);ms_free(&cList)
print("pagination, incremental reconciliation, full fallback, and native cancellation passed")
let ordinary=full.root.children.first(where:{$0.name=="one"})!.children.first(where:{$0.name=="changed.txt"})!
let privateBytes=StorageAccounting.exclusiveBytes(for:ordinary)
let linked=reference.root.children.first(where:{$0.name==a.lastPathComponent})!
precondition(StorageAccounting.exclusiveBytes(for:linked)==0)
print("exclusive storage attribute: \(privateBytes.map(String.init) ?? "unsupported") bytes; hardlink retained allocation passed")
let mapped=try Scanner.scan(clean,forceMapping:true)
precondition(mapped.root.usesDiskBackedMetadata)
precondition(signature(mapped)==signature(full))
precondition(FileIndex(root:mapped.root).search("changed",ext:nil,mode:.logical).first?.id==changed.path)
print("disk-backed metadata mapping and search passed")
// Verify that real APFS full clones are apportioned across references.
let cloneRoot = root.appendingPathComponent("clone-fixture")
try fm.createDirectory(at:cloneRoot,withIntermediateDirectories:true)
if cloneRoot.path.withCString({ms_is_apfs($0) != 0}) {
    let source = cloneRoot.appendingPathComponent("source.bin")
    try Data(repeating:0x42,count:8*1024*1024).write(to:source)
    let before = try Scanner.scan(cloneRoot)
    let raw = before.root.allocated
    precondition(raw > 0)
    for n in 1...2 {
        let target = cloneRoot.appendingPathComponent("copy-\(n).bin")
        let cp = Process()
        cp.executableURL=URL(fileURLWithPath:"/bin/cp")
        cp.arguments=["-c",source.path,target.path]
        try cp.run();cp.waitUntilExit()
        precondition(cp.terminationStatus==0)
    }
    let bulk=try Scanner.scan(cloneRoot)
    let posix=try Scanner.scan(cloneRoot,forcePOSIX:true)
    let legacy=try LegacyScanner.scan(cloneRoot)
    precondition(bulk.fileCount==3 && bulk.root.logical==3*before.root.logical)
    precondition(abs(bulk.root.allocated-raw)<=3,"Full clones must count approximately once")
    precondition(signature(bulk)==signature(posix) && signature(bulk)==signature(legacy),"Clone accounting parity")
    let single=try Scanner.scan(source)
    precondition(abs(single.root.allocated-raw/3)<=1,"Cross-folder reference attribution")
    print("APFS clone fixture passed: three full clones, raw \(raw*3), attributed \(bulk.root.allocated) bytes; bulk/POSIX/legacy parity")
}
// Distinguish an unreadable selected root from normal descendant exclusions.
precondition(ScanIssuePolicy.routine(EACCES) && ScanIssuePolicy.routine(EPERM))
precondition(ScanIssuePolicy.routine(ENOENT) && !ScanIssuePolicy.routine(EIO))
precondition(ScanIssuePolicy.routine(EDEADLK,noMaterialization:true))
precondition(!ScanIssuePolicy.routine(EDEADLK,noMaterialization:false))
precondition(!ScanIssuePolicy.routine(EIO,noMaterialization:true))
precondition(ScanIssuePolicy.reason(EDEADLK,noMaterialization:true)=="Cloud-only data not downloaded")

let permissionRoot = root.appendingPathComponent("permission-fixture")
let denied = permissionRoot.appendingPathComponent("denied")
try fm.createDirectory(at:denied,withIntermediateDirectories:true)
try Data([1]).write(to:permissionRoot.appendingPathComponent("readable"))
try Data([2]).write(to:denied.appendingPathComponent("protected"))
try fm.setAttributes([.posixPermissions:0],ofItemAtPath:denied.path)
do {
    defer { try? fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:denied.path) }
    if geteuid() != 0 {
        let report=try Scanner.scan(permissionRoot)
        precondition(report.fileCount==1 && report.routineExclusions==1 && report.permissionExclusions==1 && report.unexpectedIssueCount==0 && report.unexpectedIssues.isEmpty,"Permission exclusion classification")
        precondition(report.issueCounts["Permission denied"]==1)
        do {
            _=try Scanner.scan(denied)
            fatalError("Unreadable root must fail")
        } catch {
            precondition((error as NSError).domain==NSPOSIXErrorDomain)
        }
        print("Permission classification passed: descendant exclusion quiet; unreadable root fails")
    }
}
let multiBase=root.appendingPathComponent("multi-select-fixture")
let multiA=multiBase.appendingPathComponent("Alpha",isDirectory:true)
let multiB=multiBase.appendingPathComponent("Beta",isDirectory:true)
try fm.createDirectory(at:multiA,withIntermediateDirectories:true)
try fm.createDirectory(at:multiB,withIntermediateDirectories:true)
try Data([1]).write(to:multiA.appendingPathComponent("a.txt"))
try Data([2]).write(to:multiB.appendingPathComponent("b.txt"))
var multiFractions:[Double]=[]
let multiReport=try Scanner.scan([multiA,multiB],fractionProgress:{multiFractions.append($0)})
precondition(multiReport.fileCount==2 && multiReport.root.childCount==2)
precondition(multiReport.root.id==multiBase.path)
precondition(Set(multiReport.root.children.map(\.name))==Set(["Alpha","Beta"]))
precondition(multiFractions.last==1 && zip(multiFractions,multiFractions.dropFirst()).allSatisfy{$0.0 <= $0.1})
let nestedSelection=Scanner.normalizedRoots([multiBase,multiA])
precondition(nestedSelection.count==1 && nestedSelection[0].path==multiBase.path)
print("Multi-folder scan passed: two roots, nested selection de-duplicated, monotonic progress")

// Automatic file-type identification runs only after the first scan, on
// extensionless unknowns, with a persistent identity/size/mtime cache.
let typeRoot = fm.temporaryDirectory.appendingPathComponent("automatic-type-fixture-\(UUID().uuidString)",isDirectory:true)
try fm.createDirectory(at:typeRoot,withIntermediateDirectories:true)
defer { try? fm.removeItem(at:typeRoot) }
let pdfFile = typeRoot.appendingPathComponent("pdf-document")
let elfFile = typeRoot.appendingPathComponent("native-binary")
let textFile = typeRoot.appendingPathComponent("plain-text")
let opaqueFile = typeRoot.appendingPathComponent("opaque-data")
try Data("%PDF-1.7\nminimal fixture".utf8).write(to:pdfFile)
try Data([0x7f,0x45,0x4c,0x46,0x02,0x01,0x01,0,0,0,0,0,0,0,0,0,1,0,0,0]).write(to:elfFile)
try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:elfFile.path)
try Data("This is plain text without a filename suffix.\n".utf8).write(to:textFile)
try Data([0,255,0,1,2,0,254,3,0,7,8,0,9,10,0,11,12,0,13,14]).write(to:opaqueFile)
try Data("Documentation".utf8).write(to:typeRoot.appendingPathComponent("README"))
try Data("already typed".utf8).write(to:typeRoot.appendingPathComponent("already.txt"))
let initialTypeScan = try Scanner.scan(typeRoot)
let initialTypeIndex = FileIndex(root:initialTypeScan.root)
precondition(initialTypeScan.root.files().first(where:{$0.name=="pdf-document"})?.typeKey == FileType.unknown)
let typeCacheURL = fm.temporaryDirectory.appendingPathComponent("macdirstat-type-cache-\(UUID().uuidString).json")
let typeCache = TypeIdentificationCache(fileURL:typeCacheURL)
defer { try? fm.removeItem(at:typeCacheURL) }
var typeProgress:[(Int,Int,Int)] = []
let typeProgressLock = NSLock()
let newlyIdentified = initialTypeIndex.identifyUnknownTypes(in:[typeRoot],workers:2,cache:typeCache,
    progress:{typeProgressLock.lock();typeProgress.append(($0,$1,$2));typeProgressLock.unlock()})
precondition(newlyIdentified==3,"PDF, ELF and text signatures should be identified")
precondition(initialTypeScan.root.files().first(where:{$0.name=="pdf-document"})?.typeKey == "/pdf")
precondition(initialTypeScan.root.files().first(where:{$0.name=="native-binary"})?.typeKey == "/elf")
precondition(initialTypeScan.root.files().first(where:{$0.name=="plain-text"})?.typeKey == "/text")
precondition(initialTypeScan.root.files().first(where:{$0.name=="opaque-data"})?.typeKey == FileType.unknown)
precondition(initialTypeIndex.stats(.logical).first(where:{$0.ext=="/pdf"})?.count == 1)
precondition(typeProgress.last?.0 == 4 && typeProgress.last?.1 == 4 && typeProgress.last?.2 == 3)
precondition(fm.fileExists(atPath:typeCacheURL.path),"type cache should persist")
let cacheObject = try JSONSerialization.jsonObject(with:Data(contentsOf:typeCacheURL)) as! [String:Any]
let cacheEntries = cacheObject["entries"] as! [String:String]
precondition(cacheEntries.count == 4 && cacheEntries.values.contains(""),"positive and negative results should both be cached")
let secondTypeIndex = FileIndex(root:try Scanner.scan(typeRoot).root)
let cachedIdentified = secondTypeIndex.identifyUnknownTypes(in:[typeRoot],workers:2,cache:typeCache)
precondition(cachedIdentified==3,"cached positive classifications should be reused")
try Data("%PDF-2.0\nnow a recognised format with changed size".utf8).write(to:opaqueFile,options:.atomic)
let changedTypeIndex = FileIndex(root:try Scanner.scan(typeRoot).root)
let changedTypeCount = changedTypeIndex.identifyUnknownTypes(in:[typeRoot],workers:2,cache:typeCache)
precondition(changedTypeCount==4,"a changed file must bypass its previous negative cache entry")
precondition(changedTypeIndex.search("opaque-data",ext:nil,mode:.logical).first?.typeKey == "/pdf")
print("Automatic type identification passed: bounded candidates, positive/negative cache reuse, and changed-file invalidation")

// Verify dedicated colour assignment by storage, not file count or name.
var paletteFixture:[Node]=[]
for i in 0..<32 {
    let size=Int64(1000-i)
    let name="item-"+String(i)
    let key="type"+String(i)
    paletteFixture.append(Node(parentPath:"/palette",name:name,directory:false,logical:size,allocated:size,typeKey:key))
}
let paletteStats=extensionStats(paletteFixture,mode:.allocated)
let palette=TypeColors(stats:paletteStats)
precondition(Set((0..<24).map{palette.index(for:"type"+String($0))}).count==24)
precondition((0..<24).allSatisfy{palette.index(for:"type"+String($0))==$0})
precondition(palette.index(for:FileType.unknown)==TypeColors.hex.count-2)
precondition(palette.index(for:"type31")>=24 && palette.index(for:"type31")<48)
precondition(Set(TypeColors.hex).count==50)
print("Ranked palette passed: 24 dedicated colours, 24 secondary colours, two neutral greys")

let newFormats=typeRoot.appendingPathComponent("new-formats",isDirectory:true)
try fm.createDirectory(at:newFormats,withIntermediateDirectories:true)
let utf8File=newFormats.appendingPathComponent("unicode")
try Data("Unicode tekst: café, naïef, 日本語, Ελληνικά.".utf8).write(to:utf8File)
let walFile=newFormats.appendingPathComponent("database-wal")
try Data([0x37,0x7f,0x06,0x82,0,0,0,0,0,0,0,0,0,0,0,0]).write(to:walFile)
let wasmFile=newFormats.appendingPathComponent("module")
try Data([0,0x61,0x73,0x6d,1,0,0,0]).write(to:wasmFile)
let cacheDir=newFormats.appendingPathComponent("WebKitCache/Version 16/Records",isDirectory:true)
try fm.createDirectory(at:cacheDir,withIntermediateDirectories:true)
try Data([0,255,0,1,2,0,254,3,0,7,8,0,9,10,0,11,12,0,13,14]).write(to:cacheDir.appendingPathComponent("ABC-blob"))
let formatScan=try Scanner.scan(newFormats)
let formatIndex=FileIndex(root:formatScan.root)
_ = formatIndex.identifyUnknownTypes(in:[newFormats],cache:typeCache)
precondition(formatScan.root.files().first(where:{$0.name=="unicode"})?.typeKey=="/text")
precondition(formatScan.root.files().first(where:{$0.name=="database-wal"})?.typeKey=="/sqlite-wal")
precondition(formatScan.root.files().first(where:{$0.name=="module"})?.typeKey=="/wasm")
let blobType=formatScan.root.files().first(where:{$0.name=="ABC-blob"})?.typeKey
precondition(blobType=="/browser-blob")
print("Additional formats passed: UTF-8, WAL, WebAssembly and labelled browser-blob context")


var filterNodes:[Node]=[]
for i in 0..<100_000 {
    let key:String = i % 10 == 0 ? FileType.unknown : "txt"
    let size=Int64(i)+1
    filterNodes.append(Node(parentPath:"/test",name:"item-"+String(i),directory:false,logical:size,allocated:size,typeKey:key))
}
let filterRoot=Node(parentPath:"/",name:"test",directory:true,logical:5_000_050_000,allocated:5_000_050_000,children:filterNodes)
let filterIndex=FileIndex(root:filterRoot)
let fastPage=filterIndex.queryPage("",ext:nil,mode:.allocated,offset:500,limit:500,selectedTypeKeys:[FileType.unknown])
let fullPage=filterIndex.queryPage("size:>0B",ext:nil,mode:.allocated,offset:500,limit:500,selectedTypeKeys:[FileType.unknown])
precondition(fastPage.total==10_000)
precondition(fastPage.nodes.map{$0.id}==fullPage.nodes.map{$0.id})
precondition(fullPage.total==fastPage.total)
print("100,000-file type-filter regression passed: optimized and full-query results match")


precondition(ScanIssuePolicy.reason(EPERM)=="Permission denied")
var fractions:[Double]=[]
let estimated=try Scanner.scan(root,fractionProgress:{fractions.append($0)})
precondition(!fractions.isEmpty && fractions.last==1 && fractions.allSatisfy{$0>=0 && $0<=1})
precondition(zip(fractions,fractions.dropFirst()).allSatisfy{$0.0 <= $0.1})
print("Estimated progress fixtures passed: monotonic, bounded, complete")


// Keep this regression executable usable with standalone macOS Command Line Tools.
func verifyCompilerIndexGrouping() throws {
    let dir = fm.temporaryDirectory.appendingPathComponent("index-types-\(UUID().uuidString)")
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:dir) }
    let names = [
        ".build/arm64/release/index/store/v5/records/3K/AXError.h-27CHS5IM2TO3K",
        ".build/arm64/release/index/store/v5/units/Module.pcm-1ABCD23456EFG",
        "App.app/Contents/Resources/Index/DataStore/v5/records/5R/Source.m-10W51M2IQK1PD",
        "DerivedData/Index.noindex/DataStore/v6/units/UnitWithoutSuffix",
        "ordinary/records/AXError.h-27CHS5IM2TO3K",
        "ordinary/source.h",
        "ordinary/document.pdf",
        "ordinary/Index/store/v5/records-backup/Backup.h-27CHS5IM2TO3K",
        "ordinary/Index/store/not-a-version/records/Backup.h-27CHS5IM2TO3K"
    ]
    for name in names {
        let url = dir.appendingPathComponent(name)
        try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data(repeating:1,count:100).write(to:url)
    }
    for result in [try Scanner.scan(dir),try LegacyScanner.scan(dir)] {
        let index = FileIndex(root:result.root)
        let stats = index.stats(.logical)
        precondition(result.fileCount == names.count && result.root.logical == 900)
        precondition(stats.first{$0.ext == FileType.compilerIndex}?.count == 4)
        precondition(stats.first{$0.ext == FileType.compilerIndex}?.bytes == 400)
        precondition(stats.reduce(0){$0+$1.count} == names.count)
        precondition(stats.reduce(Int64(0)){$0+$1.bytes} == result.root.logical)
        precondition(index.search("ext:h-27chs5im2to3k",ext:nil,mode:.logical).count == 4)
        precondition(index.search("ext:h",ext:nil,mode:.logical).count == 1)
        precondition(index.queryPage("",ext:nil,mode:.logical,selectedTypeKeys:[FileType.compilerIndex]).total == 4)
    }
    let generated = (0..<8000).map { i in
        Node(parentPath:"/build/index/store/v5/records/AB",name:"Header.h-\(String(i,radix:36))ABCDEF1234",directory:false,logical:2,allocated:2)
    }
    let stats = extensionStats(generated,mode:.logical)
    precondition(stats.count == 1 && stats[0].ext == FileType.compilerIndex)
    precondition(stats[0].count == 8000 && stats[0].bytes == 16000)
    print("Compiler index regression passed: 8,000 unique generated suffixes -> 1 category; both scanners, exact suffix searches and totals preserved")
}
try verifyCompilerIndexGrouping()


// The descriptor must refer to the original regular file, not just a path
// whose name was checked earlier. Never read a directory, symlink or FIFO.
func verifyTypeReadSafety() throws {
    let dir = fm.temporaryDirectory.appendingPathComponent("type-safety-\(UUID().uuidString)")
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    defer { try? fm.removeItem(at:dir) }
    let file = dir.appendingPathComponent("document")
    let replacement = dir.appendingPathComponent("replacement")
    let link = dir.appendingPathComponent("link")
    let fifo = dir.appendingPathComponent("fifo")
    try Data("%PDF-1.7\nbounded fixture".utf8).write(to:file)
    var expected = stat()
    precondition(file.path.withCString{lstat($0,&expected)} == 0)
    precondition(file.path.withCString{ms_detect_type_checked($0,&expected)} == 3)
    try fm.createSymbolicLink(at:link,withDestinationURL:file)
    precondition(link.path.withCString{ms_detect_type($0)} == -1)
    precondition(dir.path.withCString{ms_detect_type($0)} == -1)
    precondition(fifo.path.withCString{mkfifo($0,0o600)} == 0)
    precondition(fifo.path.withCString{ms_detect_type($0)} == -1)
    try Data("%PDF-1.7\nbounded fixture".utf8).write(to:replacement)
    try fm.removeItem(at:file)
    try fm.moveItem(at:replacement,to:file)
    precondition(file.path.withCString{ms_detect_type_checked($0,&expected)} == -1)
    precondition(file.path.withCString{ms_detect_type($0)} == 3)
    var updated = stat()
    precondition(file.path.withCString{lstat($0,&updated)} == 0)
    try fm.setAttributes([.posixPermissions:0o400],ofItemAtPath:file.path)
    precondition(file.path.withCString{ms_detect_type_checked($0,&updated)} == -1)
    print("Type-read security fixtures passed: regular file, stale identity, metadata change, symlink, directory and FIFO")
}
try verifyTypeReadSafety()

// Grouping is a presentation layer: it never changes physical bytes or exact suffix search.
do {
    let names = ["one.jpg","two.jpeg","board.kicad_mod","model.step","source.pyi","weights.safetensors","foo.zztestrare001","bar.zztestrare002","big.zztestlarge","app.log.2","part.zip.001"]
    let nodes=names.map { name -> Node in
        let size:Int64=name=="big.zztestlarge" ? 60_000_000 : (name=="model.step" ? 400_000_000 : 100)
        return Node(parentPath:"/test",name:name,directory:false,logical:size,allocated:size)
    }
    let bytes=nodes.reduce(Int64(0)){$0+$1.logical}
    let root=Node(parentPath:"/",name:"test",directory:true,logical:bytes,allocated:bytes,children:nodes)
    let ix=FileIndex(root:root)
    for mode in [SizeMode.logical,.allocated] {
        let raw=ix.stats(mode), grouped=ix.groupedStats(mode)
        precondition(grouped.reduce(0){$0+$1.count}==raw.reduce(0){$0+$1.count})
        precondition(grouped.reduce(Int64(0)){$0+$1.bytes}==bytes)
        precondition(grouped.first{$0.ext=="jpeg"}?.count==2)
        precondition(grouped.first{$0.ext=="step"}?.count==1)
        precondition(grouped.first{$0.ext=="kicad_mod"}?.count==1)
        precondition(grouped.first{$0.ext=="safetensors"}?.count==1)
        precondition(grouped.first{$0.ext=="zztestlarge"}?.count==1)
        precondition(grouped.first{$0.ext==TypeGrouping.other}?.count==2)
        precondition(ix.rareMembers(mode).count==2)
        let rawSelection=ix.rawKeys(for:["jpeg"],mode:mode)
        precondition(ix.queryPage("",ext:nil,mode:mode,selectedTypeKeys:rawSelection).total==2)
        let rare=ix.rawKeys(for:[TypeGrouping.other],mode:mode)
        precondition(ix.queryPage("",ext:nil,mode:mode,selectedTypeKeys:rare).total==2)
        let child=ix.rawKeys(for:["zztestrare001"],mode:mode)
        precondition(ix.queryPage("",ext:nil,mode:mode,selectedTypeKeys:child).total==1)
        precondition(ix.queryPage("ext:jpg",ext:nil,mode:mode).total==1)
        precondition(ix.queryPage("ext:001",ext:nil,mode:mode).total==1)
        precondition(ix.queryPage("ext:2",ext:nil,mode:mode).total==1)
        let palette=TypeColors(stats:grouped,grouping:ix.grouping)
        precondition(palette.index(for:"jpg")==palette.index(for:"jpeg"))
        precondition(palette.index(for:"zztestrare001")==palette.index(for:TypeGrouping.other))
        precondition(ix.queryPage("",ext:nil,mode:mode,selectedTypeKeys:ix.rawKeys(for:["absent"],mode:mode)).total==0)
    }
    let generated=Node(parentPath:"/test/Library/Caches/App",name:"asset.1234567890abcdef",directory:false,logical:100,allocated:100)
    let ordinary=Node(parentPath:"/test/Documents",name:"asset.1234567890abcdef",directory:false,logical:100,allocated:100)
    precondition(generated.typeKey=="/cache" && ordinary.typeKey=="1234567890abcdef")
    precondition(generated.ext==ordinary.ext)
    print("Automatic type grouping passed: aliases, protected engineering formats, rare-group expansion, context, totals, exact filters and palette")
}
do {
    let dir=fm.temporaryDirectory.appendingPathComponent("type-signatures-\(UUID().uuidString)")
    try fm.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:dir)}
    let fits=Array("SIMPLE  =                    T".utf8)+Array(repeating:UInt8(32),count:50)
    let samples:[(String,[UInt8],String)]=[
        ("model",Array("GGUF".utf8)+[3,0,0,0],"/gguf"),
        ("scientific",[67,68,70,2,0,0,0,0],"/netcdf"),
        ("image",fits,"/fits"),
        ("archive",Array("LZIP".utf8)+[1,16],"/lzip"),
        ("compressed",[4,34,77,24,64,64,0],"/lz4"),
        ("music",[77,84,104,100,0,0,0,6,0,1,0,1,0,96],"/midi"),
        ("scene",Array("BLENDER-v300".utf8),"/blender")
    ]
    for (name,data,_) in samples {try Data(data).write(to:dir.appendingPathComponent(name))}
    let scan=try Scanner.scan(dir)
    let ix=FileIndex(root:scan.root)
    _=ix.identifyUnknownTypes(in:[dir],cache:TypeIdentificationCache(fileURL:dir.appendingPathComponent("test-cache.json")))
    for (name,_,expected) in samples {precondition(scan.root.files().first{$0.name==name}?.typeKey==expected)}
    print("Seven new bounded signature fixtures passed")
}
