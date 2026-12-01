import Foundation
import DirStatCore

@main struct TrashSafetyFixtures {
    static func main() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("MacDirStat-trash-fixture-" + UUID().uuidString, isDirectory: true)
        let root = base.appendingPathComponent("scan", isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let outside = base.appendingPathComponent("outside.txt")
        let file = nested.appendingPathComponent("file.txt")
        try Data("fixture".utf8).write(to: file)
        try Data("outside".utf8).write(to: outside)
        func rejected(_ label: String, _ operation: () throws -> Void) {
            do { try operation(); fatalError("Unexpected acceptance: \(label)") }
            catch { print("PASS: \(label)") }
        }
        rejected("scan root protected") { _ = try TrashRequest(url: root, root: root, directory: true) }
        rejected("outside scan protected") { _ = try TrashRequest(url: outside, root: root, directory: false) }
        rejected("wrong file type protected") { _ = try TrashRequest(url: file, root: root, directory: true) }
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: base)
        rejected("symlink traversal outside scan protected") { _ = try TrashRequest(url: link.appendingPathComponent("outside.txt"), root: root, directory: false) }
        rejected("symlink itself protected") { _ = try TrashRequest(url: link, root: root, directory: false) }
        let request = try TrashRequest(url: file, root: root, directory: false)
        try request.validate()
        let replacement = nested.appendingPathComponent("replacement.txt")
        try Data("different inode".utf8).write(to: replacement)
        try fm.moveItem(at: file, to: nested.appendingPathComponent("original.txt"))
        try fm.moveItem(at: replacement, to: file)
        rejected("replaced inode protected") { try request.validate() }
        let directory = Node(url: nested, directory: true, logical: 0, allocated: 0)
        let child = Node(url: file, directory: false, logical: 0, allocated: 0)
        let batch = try TrashBatch(nodes: [child, directory, child], root: root)
        precondition(batch.requests.count == 1, "Descendants must be deduplicated")
        print("PASS: nested selection deduplicated")
        let sibling = root.appendingPathComponent("sibling.txt")
        try Data("sibling".utf8).write(to: sibling)
        let siblingNode = Node(url: sibling, directory: false, logical: 0, allocated: 0)
        let staleBatch = try TrashBatch(nodes: [child, siblingNode], root: root)
        try fm.moveItem(at: file, to: nested.appendingPathComponent("moved.txt"))
        let outcome = staleBatch.moveToTrash()
        precondition(outcome.moved == 0 && !outcome.failures.isEmpty && fm.fileExists(atPath: sibling.path))
        print("PASS: stale batch refuses all moves before touching valid siblings")
        if CommandLine.arguments.contains("--actual-trash") {
            let disposable = root.appendingPathComponent("MacDirStat-test-" + UUID().uuidString + ".txt")
            try Data("Disposable MacDirStat release test fixture only".utf8).write(to: disposable)
            let move = try TrashRequest(url: disposable, root: root, directory: false)
            try move.moveToTrash()
            precondition(!fm.fileExists(atPath: disposable.path))
            print("PASS: disposable fixture moved using native macOS Trash API")
        }
        print("Trash safety fixtures passed")
    }
}
