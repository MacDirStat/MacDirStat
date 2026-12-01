import Foundation
import DirStatCore

func signature(_ result: ScanResult) -> String {
    "\(result.fileCount)|\(result.root.logical)|\(result.root.allocated)|\(result.issues.count)|\(result.skippedMounts)"
}

let fileManager = FileManager.default
let path = CommandLine.arguments.dropFirst().first ?? "/Library/Developer/CommandLineTools"
let directory = URL(fileURLWithPath: path, isDirectory: true)
guard fileManager.fileExists(atPath: directory.path) else {
    fatalError("Scan path does not exist: \(directory.path)")
}

let modes = CommandLine.arguments.dropFirst(2).compactMap(Int.init)
let runs = modes.isEmpty ? [0, 1, 2, 4, 8, 4, 2, 1] : modes

print("MacDirStat scan benchmark")
print("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
print("Logical processors: \(ProcessInfo.processInfo.activeProcessorCount)")
print("Path: \(directory.path)")
print("Mode 0 uses the reference scanner; positive values select worker counts; negative values force the POSIX scanner.")

var expected: String?
for mode in runs {
    let start = ProcessInfo.processInfo.systemUptime
    let result = try mode == 0
        ? LegacyScanner.scan(directory)
        : Scanner.scan(directory, workers: abs(mode), forcePOSIX: mode < 0)
    let elapsed = ProcessInfo.processInfo.systemUptime - start
    let current = signature(result)

    if let expected {
        precondition(current == expected, "Scanner result mismatch: \(expected) vs \(current)")
    } else {
        expected = current
    }

    print("mode=\(mode) seconds=\(String(format: "%.3f", elapsed)) \(current)")
    if let bytes = result.root.compactMetadataBytes {
        print("  metadata_bytes=\(bytes) disk_backed=\(result.root.usesDiskBackedMetadata)")
    }
}
