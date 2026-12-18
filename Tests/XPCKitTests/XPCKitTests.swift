import XCTest
@testable import XPCKit

final class HelperClientRequirementTests: XCTestCase {
    func testTeamRequirementPinsTeamAndIdentifiers() throws {
        let requirement = try XCTUnwrap(HelperClientRequirement.teamRequirement(teamID: "ABCDE12345"))
        XCTAssertTrue(requirement.hasPrefix("anchor apple generic"))
        XCTAssertTrue(requirement.contains("certificate leaf[subject.OU] = \"ABCDE12345\""))
        XCTAssertTrue(requirement.contains("identifier \"com.macbreeze.main\""))
        XCTAssertTrue(requirement.contains("identifier \"com.macbreeze.agent\""))
    }

    func testTeamRequirementRejectsMalformedTeamIDs() {
        XCTAssertNil(HelperClientRequirement.teamRequirement(teamID: ""))
        XCTAssertNil(HelperClientRequirement.teamRequirement(teamID: "abcde12345"))
        XCTAssertNil(HelperClientRequirement.teamRequirement(teamID: "ABCDE\" or true"))
    }

    func testCDHashRequirementUsesOnlyValidHashes() throws {
        let main = String(repeating: "a1", count: 20)
        let requirement = try XCTUnwrap(HelperClientRequirement.cdhashRequirement([
            XPCConstants.mainAppBundleID: main,
            XPCConstants.agentBundleID: "not-a-hash",
            "com.example.other": main,
        ]))
        XCTAssertEqual(requirement, "(identifier \"com.macbreeze.main\" and cdhash H\"\(main)\")")
    }

    func testNoValidHashesMeansNoRequirement() {
        // The helper refuses every client when this is nil, including unsigned ones.
        XCTAssertNil(HelperClientRequirement.cdhashRequirement([:]))
        XCTAssertNil(HelperClientRequirement.cdhashRequirement([XPCConstants.mainAppBundleID: ""]))
    }
}
