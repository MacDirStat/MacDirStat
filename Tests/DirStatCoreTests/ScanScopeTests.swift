import XCTest
@testable import DirStatCore

final class ScanScopeTests: XCTestCase {
    func testFolderAndMultipleFolderScansDoNotReportVolumeCapacity() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first = parent.appendingPathComponent("Project")
        let second = parent.appendingPathComponent("Archive")
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        XCTAssertNil(VolumeScanCapacity.read(for: []))
        XCTAssertNil(VolumeScanCapacity.read(for: [parent]))
        XCTAssertNil(VolumeScanCapacity.read(for: [first, second]))
        XCTAssertNil(VolumeScanCapacity.read(for: [first, parent]))
        XCTAssertNil(VolumeScanCapacity.read(for: [parent.appendingPathComponent("missing")]))
    }

    func testVolumeRootMayReportCapacityButChildCannot() throws {
        let folder = FileManager.default.temporaryDirectory
        let root = try XCTUnwrap(folder.resourceValues(forKeys: [.volumeURLKey]).volume)
        let values = try root.resourceValues(forKeys: [.isVolumeKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        if values.isVolume == true, let total = values.volumeTotalCapacity,
           let available = values.volumeAvailableCapacity, total > 0, available >= 0, available <= total {
            let capacity = try XCTUnwrap(VolumeScanCapacity.read(for: [root]))
            XCTAssertEqual(capacity.total, Int64(total))
            XCTAssertGreaterThanOrEqual(capacity.available, 0)
            XCTAssertLessThanOrEqual(capacity.available, capacity.total)
        }
        XCTAssertNil(VolumeScanCapacity.read(for: [folder]))
    }
}
