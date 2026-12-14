import XCTest
@testable import KwotabarCore

final class AccountTests: XCTestCase {
    func testTwoOrganizationsPicksTheOneWithDuetAndLimits() throws {
        let orgs = try XCTUnwrap(OrganizationParser.parse(try Fixture.data("organizations")))
        XCTAssertEqual(orgs.count, 2)
        XCTAssertEqual(orgs.map(\.name), ["API Organization", "Personal"])

        // The API org's /usage has none of the plan objects.
        let apiUsage = UsageParser.parse(["extra_usage": ["is_enabled": false]])
        let personal = try Fixture.usage("usage-2026-12-13")
        let candidates = [OrganizationCandidate(organization: orgs[0], usage: apiUsage),
                          OrganizationCandidate(organization: orgs[1], usage: personal)]
        XCTAssertFalse(candidates[0].qualifies)
        XCTAssertTrue(candidates[1].qualifies)
        XCTAssertEqual(OrganizationChooser.choose(candidates, remembered: nil), orgs[1].id)
    }

    func testFirstQualifyingWinsAndRememberedChoiceIsKept() throws {
        let orgs = try XCTUnwrap(OrganizationParser.parse(try Fixture.data("organizations")))
        let a = try Fixture.usage("usage-2026-12-12")
        let b = try Fixture.usage("usage-2026-12-13")
        let both = [OrganizationCandidate(organization: orgs[0], usage: a),
                    OrganizationCandidate(organization: orgs[1], usage: b)]
        XCTAssertEqual(OrganizationChooser.choose(both, remembered: nil), orgs[0].id)
        XCTAssertEqual(OrganizationChooser.choose(both, remembered: orgs[1].id), orgs[1].id)
        // A remembered org that's gone falls back to the first that qualifies.
        XCTAssertEqual(OrganizationChooser.choose(both, remembered: "gone"), orgs[0].id)
        // A remembered org whose /usage failed isn't kept.
        let failed = [OrganizationCandidate(organization: orgs[0], usage: a),
                      OrganizationCandidate(organization: orgs[1], usage: nil)]
        XCTAssertEqual(OrganizationChooser.choose(failed, remembered: orgs[1].id), orgs[0].id)
        XCTAssertNil(OrganizationChooser.choose([], remembered: nil))
    }

    func testOrganizationsWrappedInAnObject() {
        let data = Data(#"{"organizations":[{"id":"abc","name":"X"}]}"#.utf8)
        XCTAssertEqual(OrganizationParser.parse(data), [Organization(id: "abc", name: "X")])
        XCTAssertNil(OrganizationParser.parse(Data("<html></html>".utf8)))
    }

    func testSignedOutResponses() {
        let json = Data(#"{"type":"error","error":{"type":"permission_error","message":"Invalid authorization"}}"#.utf8)
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 401, url: "https://claude.ai/api/organizations",
                                                            contentType: "application/json", body: json)), .signedOut)
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 403, url: "https://claude.ai/api/organizations",
                                                            contentType: "application/json", body: json)), .signedOut)
        // Redirected to the login page.
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 200, url: "https://claude.ai/login?returnTo=%2Fapi",
                                                            redirected: true, contentType: "text/html",
                                                            body: Data("<html>Log in</html>".utf8))), .signedOut)
    }

    func testOtherResponses() {
        let ok = Data(#"{"five_hour":{"utilization":3}}"#.utf8)
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 200, url: "https://claude.ai/api/x", contentType: "application/json", body: ok)), .ok(ok))
        let cf = Data("<!DOCTYPE html><title>Just a moment...</title><script src=/cdn-cgi/challenge-platform/x></script>".utf8)
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 403, url: "https://claude.ai/api/x", contentType: "text/html", body: cf)), .challenge)
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 429, url: "https://claude.ai/api/x", body: Data("{}".utf8))), .httpError(429))
        XCTAssertEqual(FetchClassifier.classify(RawResponse(status: 200, url: "https://claude.ai/api/x", contentType: "text/html", body: Data("<html></html>".utf8))), .notJSON)
    }
}
