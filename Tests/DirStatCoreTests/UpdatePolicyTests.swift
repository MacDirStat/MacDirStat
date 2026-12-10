import Foundation
import XCTest
@testable import DirStatCore

final class UpdatePolicyTests: XCTestCase {
    func testVersionOrderingAndValidation() {
        XCTAssertGreaterThan(UpdateVersion("v1.0.15")!, UpdateVersion("1.0.9")!)
        XCTAssertGreaterThan(UpdateVersion("1.10.0")!, UpdateVersion("1.9.99")!)
        XCTAssertNil(UpdateVersion("1.0.15-beta.1"))
        XCTAssertNil(UpdateVersion("01.0.15"))
        XCTAssertNil(UpdateVersion("1.0"))
        XCTAssertNil(UpdateVersion("1.0.15/unsafe"))
    }

    func testUpdateCheckCadence() {
        let now = Date(timeIntervalSince1970: 100_000)
        XCTAssertTrue(UpdatePolicy.shouldCheck(enabled: true, lastAttempt: nil, now: now))
        XCTAssertFalse(UpdatePolicy.shouldCheck(enabled: false, lastAttempt: nil, now: now))
        XCTAssertFalse(UpdatePolicy.shouldCheck(enabled: true, lastAttempt: now.addingTimeInterval(-86_399), now: now))
        XCTAssertTrue(UpdatePolicy.shouldCheck(enabled: true, lastAttempt: now.addingTimeInterval(-86_400), now: now))
    }

    func testCompleteNativeReleaseNotes() {
        XCTAssertEqual(UpdatePolicy.releaseNotesText(nil), "See the release page for details.")
        XCTAssertEqual(UpdatePolicy.releaseNotesText("  \n"), "See the release page for details.")
        let notes = "## Changes\n\n- Faster scanning\n* Better sorting\n\nCompatibility details."
        XCTAssertEqual(UpdatePolicy.releaseNotesText(notes), notes)
        let long = (1...100).map { "Change \($0): Complete release notes." }.joined(separator: "\n")
        XCTAssertGreaterThan(long.count, 950)
        XCTAssertEqual(UpdatePolicy.releaseNotesText(long), long)
    }

    func testOnlyCompleteStableReleasesAreEligible() throws {
        let valid = try release("v1.0.16")
        let draft = try release("v1.0.16", draft: true)
        let prerelease = try release("v1.0.16", prerelease: true)
        let incomplete = try release("v1.0.16", complete: false)
        let wrongAssets = try release("v1.0.17")

        XCTAssertEqual(valid.version, UpdateVersion("1.0.16"))
        XCTAssertNil(draft.version)
        XCTAssertNil(prerelease.version)
        XCTAssertNil(incomplete.version)
        XCTAssertNil(wrongAssets.version)
    }

    private func release(
        _ tag: String,
        draft: Bool = false,
        prerelease: Bool = false,
        complete: Bool = true
    ) throws -> UpdateRelease {
        let names = [
            "MacDirStat-1.0.16-universal.dmg",
            "MacDirStat-1.0.16-source.zip",
            "SHA256SUMS.txt"
        ]
        let assets = (complete ? names : Array(names.prefix(1))).map {
            ["name": $0, "size": 20] as [String: Any]
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "tag_name": tag,
            "draft": draft,
            "prerelease": prerelease,
            "body": "Release notes",
            "assets": assets
        ])
        return try JSONDecoder().decode(UpdateRelease.self, from: data)
    }
}
