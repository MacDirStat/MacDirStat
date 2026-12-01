import Foundation
import CoreGraphics
import DirStatCore

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted[sorted.count / 2]
}

let count = max(1, Int(CommandLine.arguments.dropFirst().first ?? "30000") ?? 30000)
let smallFiles = (0..<count).map { index in
    Node(
        parentPath: "/benchmark",
        name: "item-\(index).\(index.isMultiple(of: 3) ? "pdf" : "jpg")",
        directory: false,
        logical: 1,
        allocated: 1,
        typeKey: index.isMultiple(of: 3) ? "pdf" : "jpeg"
    )
}
let root = Node(
    parentPath: "/",
    name: "benchmark",
    directory: true,
    logical: Int64(count + 70_000),
    allocated: Int64(count + 70_000),
    children: smallFiles + [
        Node(parentPath: "/benchmark", name: "large.bin", directory: false,
             logical: 70_000, allocated: 70_000, typeKey: "bin")
    ]
)
let bounds = CGRect(x: 0, y: 0, width: 1200, height: 600)
var overviewTimes: [Double] = []
var zoomTimes: [Double] = []
var overviewCount = 0
var zoomCount = 0

for _ in 0..<7 {
    let cache = TreemapLayoutCache()
    let start = ProcessInfo.processInfo.systemUptime
    let overview = treemap(root, mode: .logical, bounds: bounds, cache: cache)
    let overviewElapsed = ProcessInfo.processInfo.systemUptime - start

    let aggregates = overview.compactMap(\.aggregate)
    let groupedFiles = aggregates.reduce(0) { $0 + $1.fileCount }
    precondition(groupedFiles == count, "Overview grouping lost or duplicated files")
    let area = overview.reduce(0.0) { $0 + $1.rect.width * $1.rect.height }
    precondition(abs(area - bounds.width * bounds.height) < 0.01, "Treemap area mismatch")

    let zoomStart = ProcessInfo.processInfo.systemUptime
    let zoomed = treemap(root, mode: .logical, bounds: bounds,
                         visibleBounds: bounds, detailScale: 4, cache: cache)
    let zoomElapsed = ProcessInfo.processInfo.systemUptime - zoomStart
    precondition(zoomed.allSatisfy { $0.rect.intersects(bounds) }, "Zoom emitted off-screen tiles")
    precondition(zoomed.count > overview.count, "Zoom did not reveal additional detail")

    overviewTimes.append(overviewElapsed)
    zoomTimes.append(zoomElapsed)
    overviewCount = overview.count
    zoomCount = zoomed.count
}

print("MacDirStat treemap benchmark")
print("Synthetic files: \(count)")
print("Runs: \(overviewTimes.count) (median reported)")
print("Overview tiles: \(overviewCount); median layout: \(String(format: "%.3f", median(overviewTimes) * 1000)) ms")
print("Zoom tiles: \(zoomCount); median layout: \(String(format: "%.3f", median(zoomTimes) * 1000)) ms")
