import Foundation
import Darwin
import DirStatCore

struct ProbeFailure: Error, CustomStringConvertible {
    let description: String
}

func run() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.count == 1 else {
        throw ProbeFailure(description: "Usage: RuntimeProbe <fixture-directory>")
    }

    let fixture = URL(fileURLWithPath: arguments[0], isDirectory: true)
    let result = try Scanner.scan(fixture, workers: 2)
    let files = result.root.files()
    let names = Set(files.map(\.name))
    let expected: Set<String> = [
        "readme.txt", "nested.md", "sample.zip", "sample.png", "extensionless"
    ]

    guard result.fileCount == 5, files.count == 5 else {
        throw ProbeFailure(description: "Expected five scanned files; scanner reported \(result.fileCount) and tree contains \(files.count)")
    }
    guard names == expected else {
        throw ProbeFailure(description: "Scanned file names differ from the fixture: \(names.sorted())")
    }
    guard result.unexpectedIssueCount == 0, result.unexpectedIssues.isEmpty else {
        throw ProbeFailure(description: "Unexpected scanner issues: \(result.unexpectedIssues)")
    }
    guard result.permissionExclusions == 0 else {
        throw ProbeFailure(description: "Unexpected permission exclusions: \(result.permissionExclusions)")
    }
    guard result.skippedMounts == 0 else {
        throw ProbeFailure(description: "Unexpected mounted-volume exclusions: \(result.skippedMounts)")
    }
    guard result.root.logical > 0, result.root.allocated > 0 else {
        throw ProbeFailure(description: "Scanner returned empty logical or allocated storage totals")
    }

    print("Intel scanner runtime passed")
    print("files=\(result.fileCount)")
    print("logical_bytes=\(result.root.logical)")
    print("allocated_bytes=\(result.root.allocated)")
    print("unexpected_issues=\(result.unexpectedIssueCount)")
    print("permission_exclusions=\(result.permissionExclusions)")
    print("skipped_mounts=\(result.skippedMounts)")
}

do {
    try run()
} catch {
    fputs("Intel scanner runtime failed: \(error)\n", stderr)
    exit(EXIT_FAILURE)
}
