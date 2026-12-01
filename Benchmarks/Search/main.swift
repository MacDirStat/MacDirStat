import Foundation
import DirStatCore

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted[sorted.count / 2]
}

let count = max(1, Int(CommandLine.arguments.dropFirst().first ?? "100000") ?? 100000)
let nodes = (0..<count).map { index -> Node in
    let key = index.isMultiple(of: 10) ? FileType.unknown : "txt"
    let size = Int64(index) + 1
    return Node(parentPath: "/search-benchmark", name: "item-\(index)",
                directory: false, logical: size, allocated: size, typeKey: key)
}
let root = Node(parentPath: "/", name: "search-benchmark", directory: true,
                logical: Int64(count) * Int64(count + 1) / 2,
                allocated: Int64(count) * Int64(count + 1) / 2,
                children: nodes)

let buildStart = ProcessInfo.processInfo.systemUptime
let index = FileIndex(root: root)
let buildElapsed = ProcessInfo.processInfo.systemUptime - buildStart

var selectedTypeTimes: [Double] = []
var parsedQueryTimes: [Double] = []
for _ in 0..<9 {
    let selectedStart = ProcessInfo.processInfo.systemUptime
    let selected = index.queryPage("", ext: nil, mode: .allocated,
                                   offset: 500, limit: 500,
                                   selectedTypeKeys: [FileType.unknown])
    selectedTypeTimes.append(ProcessInfo.processInfo.systemUptime - selectedStart)

    let queryStart = ProcessInfo.processInfo.systemUptime
    let parsed = index.queryPage("size:>0B", ext: nil, mode: .allocated,
                                 offset: 500, limit: 500,
                                 selectedTypeKeys: [FileType.unknown])
    parsedQueryTimes.append(ProcessInfo.processInfo.systemUptime - queryStart)

    precondition(selected.total == parsed.total)
    precondition(selected.nodes.map(\.id) == parsed.nodes.map(\.id),
                 "Optimized type filtering changed the search results")
}

print("MacDirStat search benchmark")
print("Synthetic files: \(count)")
print("Index construction: \(String(format: "%.3f", buildElapsed * 1000)) ms")
print("Runs: \(selectedTypeTimes.count) (median reported)")
print("Selected-type page: \(String(format: "%.3f", median(selectedTypeTimes) * 1000)) ms")
print("Parsed-query page: \(String(format: "%.3f", median(parsedQueryTimes) * 1000)) ms")
