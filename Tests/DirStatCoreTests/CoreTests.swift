#if canImport(CoreGraphics)
import CoreGraphics
#endif

import XCTest
@testable import DirStatCore
final class CoreTests: XCTestCase {
    func testScanAndHardlinks() throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true); defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        try Data(repeating: 1, count: 8192).write(to: a)
        try fm.linkItem(at: a, to: b)
        try fm.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        let r = try Scanner.scan(root)
        XCTAssertEqual(r.fileCount, 2); XCTAssertEqual(r.root.logical, 16384); XCTAssertEqual(r.root.allocated, r.root.children.first!.allocated)
        XCTAssertEqual(extensionStats(r.root.files(), mode: .logical).first?.count, 2)
        XCTAssertTrue(r.issues.isEmpty)
    }
    func testAreaAndOverlap() {
        let bounds = CGRect(x: 0, y: 0, width: 700, height: 380), weights = [40.0,30,20,10,0]
        let rs = arrange(weights, in: bounds)
        for i in 0..<4 { XCTAssertEqual(rs[i].width * rs[i].height, bounds.width * bounds.height * weights[i]/100, accuracy: 0.001); for j in 0..<i { let r = rs[i].intersection(rs[j]); XCTAssertTrue(r.isEmpty || r.width*r.height < 0.001) } }
        XCTAssertEqual(rs[4], .zero)
    }
    func testTreemapAggregatesSmallFilesByDominantType() throws {
        let files = [
            Node(parentPath: "/root", name: "large.bin", directory: false, logical: 975, allocated: 975, typeKey: "bin"),
            Node(parentPath: "/root", name: "first.jpg", directory: false, logical: 10, allocated: 10, typeKey: "jpeg"),
            Node(parentPath: "/root", name: "second.jpg", directory: false, logical: 10, allocated: 10, typeKey: "jpeg"),
            Node(parentPath: "/root", name: "notes.pdf", directory: false, logical: 5, allocated: 5, typeKey: "pdf")
        ]
        let root = Node(parentPath: "/", name: "root", directory: true, logical: 1000, allocated: 1000, children: files)
        let tiles = treemap(root, mode: .logical, bounds: CGRect(x: 0, y: 0, width: 10, height: 10))
        let aggregate = try XCTUnwrap(tiles.compactMap(\.aggregate).first)
        XCTAssertEqual(aggregate.reason, .smallEntries)
        XCTAssertEqual(aggregate.fileCount, 3)
        XCTAssertEqual(aggregate.bytes, 25)
        XCTAssertEqual(aggregate.dominantTypeKey, "jpeg")
        XCTAssertEqual(aggregate.types.map(\.typeKey), ["jpeg", "pdf"])
        XCTAssertEqual(aggregate.types.map(\.fileCount), [2, 1])
        XCTAssertEqual(aggregate.types.map(\.bytes), [20, 5])
    }

    func testTreemapTinyFolderUsesDescendantFileType() throws {
        let files = [
            Node(parentPath: "/root/tiny", name: "one.png", directory: false, logical: 40, allocated: 40, typeKey: "png"),
            Node(parentPath: "/root/tiny", name: "two.png", directory: false, logical: 60, allocated: 60, typeKey: "png"),
            Node(parentPath: "/root/tiny", name: "readme.txt", directory: false, logical: 20, allocated: 20, typeKey: "txt")
        ]
        let tiny = Node(parentPath: "/root", name: "tiny", directory: true, logical: 120, allocated: 120, children: files)
        let root = Node(parentPath: "/", name: "root", directory: true, logical: 120, allocated: 120, children: [tiny])
        let tiles = treemap(root, mode: .logical, bounds: CGRect(x: 0, y: 0, width: 2, height: 100))
        let tile = try XCTUnwrap(tiles.first)
        let aggregate = try XCTUnwrap(tile.aggregate)
        XCTAssertEqual(tile.node.id, root.id)
        XCTAssertEqual(aggregate.reason, .compactFolder)
        XCTAssertEqual(aggregate.fileCount, 3)
        XCTAssertEqual(aggregate.dominantTypeKey, "png")
        XCTAssertEqual(aggregate.bytes, 120)
    }

    func testTreemapAggregateExcludesZeroAllocatedHardlinks() throws {
        let files = [
            Node(parentPath: "/root", name: "first.dat", directory: false, logical: 100, allocated: 100, typeKey: "dat"),
            Node(parentPath: "/root", name: "duplicate.dat", directory: false, logical: 100, allocated: 0, typeKey: "dat"),
            Node(parentPath: "/root", name: "small.jpg", directory: false, logical: 10, allocated: 10, typeKey: "jpeg")
        ]
        let root = Node(parentPath: "/", name: "root", directory: true, logical: 210, allocated: 110, children: files)
        let tiles = treemap(root, mode: .allocated, bounds: CGRect(x: 0, y: 0, width: 5, height: 5))
        let aggregate = try XCTUnwrap(tiles.compactMap(\.aggregate).first)
        XCTAssertEqual(aggregate.fileCount, 1)
        XCTAssertEqual(aggregate.bytes, 10)
        XCTAssertEqual(aggregate.dominantTypeKey, "jpeg")
    }

    func testTreemapZoomRevealsGroupedFiles() throws {
        var files = [Node(parentPath: "/root", name: "large.bin", directory: false, logical: 900, allocated: 900, typeKey: "bin")]
        for index in 0..<100 {
            files.append(Node(parentPath: "/root", name: "small-\(index).\(index.isMultiple(of: 2) ? "jpg" : "pdf")", directory: false, logical: 1, allocated: 1, typeKey: index.isMultiple(of: 2) ? "jpeg" : "pdf"))
        }
        let root = Node(parentPath: "/", name: "root", directory: true, logical: 1000, allocated: 1000, children: files)
        let cache = TreemapLayoutCache()
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        let overview = treemap(root, mode: .logical, bounds: bounds, detailScale: 1, cache: cache)
        let overviewAggregate = try XCTUnwrap(overview.compactMap(\.aggregate).first)
        XCTAssertEqual(overviewAggregate.fileCount, 100)
        XCTAssertEqual(overviewAggregate.bytes, 100)

        let detail = treemap(root, mode: .logical, bounds: bounds, detailScale: 10, cache: cache)
        XCTAssertGreaterThan(detail.count, overview.count)
        XCTAssertTrue(detail.allSatisfy { $0.aggregate == nil })
        XCTAssertEqual(detail.count, 101)
        let area = detail.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        XCTAssertEqual(area, 100, accuracy: 0.001)
    }

    func testTreemapOnlyReturnsTilesInViewport() {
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
        let root = Node(parentPath: "/", name: "root", directory: true, logical: 1000, allocated: 1000, children: [left, right])
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let cache = TreemapLayoutCache()
        let all = treemap(root, mode: .logical, bounds: bounds, cache: cache)
        let visible = CGRect(x: 0, y: 0, width: 49, height: 100)
        let clipped = treemap(root, mode: .logical, bounds: bounds, visibleBounds: visible, cache: cache)
        XCTAssertLessThan(clipped.count, all.count)
        XCTAssertTrue(clipped.allSatisfy { $0.rect.intersects(visible) })
    }

    func testCancellation() throws { XCTAssertThrowsError(try Scanner.scan(FileManager.default.temporaryDirectory, cancelled: { true })) }

    func testCompilerIndexTypesAreGroupedWithoutChangingFileSuffixSearch() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let paths = [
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
        for path in paths {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 100).write(to: url)
        }
        for result in [try Scanner.scan(root), try LegacyScanner.scan(root)] {
            let files = result.root.files()
            XCTAssertEqual(result.fileCount, paths.count)
            XCTAssertEqual(result.root.logical, Int64(paths.count * 100))
            let grouped = files.filter { $0.typeKey == FileType.compilerIndex }
            XCTAssertEqual(grouped.count, 4)
            let index = FileIndex(root: result.root)
            let stats = index.stats(.logical)
            let bucket = try XCTUnwrap(stats.first { $0.ext == FileType.compilerIndex })
            XCTAssertEqual(bucket.count, 4)
            XCTAssertEqual(bucket.bytes, 400)
            XCTAssertEqual(stats.reduce(0) { $0 + $1.count }, paths.count)
            XCTAssertEqual(stats.reduce(Int64(0)) { $0 + $1.bytes }, result.root.logical)
            XCTAssertEqual(index.search("ext:h-27chs5im2to3k", ext: nil, mode: .logical).count, 4)
            XCTAssertEqual(index.search("ext:h", ext: nil, mode: .logical).count, 1)
            XCTAssertEqual(index.queryPage("", ext: nil, mode: .logical, selectedTypeKeys: [FileType.compilerIndex]).total, 4)
            XCTAssertTrue(grouped.allSatisfy { !FileType.needsIdentification($0.typeKey) })
        }
    }

    func testThousandsOfGeneratedIndexSuffixesProduceOneType() {
        let nodes = (0..<8000).map { i in
            Node(parentPath: "/build/index/store/v5/records/AB", name: "Header.h-\(String(i, radix: 36))ABCDEF1234", directory: false, logical: 2, allocated: 2)
        }
        let stats = extensionStats(nodes, mode: .logical)
        XCTAssertEqual(stats.count, 1)
        XCTAssertEqual(stats.first?.ext, FileType.compilerIndex)
        XCTAssertEqual(stats.first?.count, 8000)
        XCTAssertEqual(stats.first?.bytes, 16000)
    }
}
