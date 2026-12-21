import XCTest
@testable import PagePilot

final class FeedbackSupportTests: XCTestCase {
    private let builder = FeedbackPayloadBuilder(appVersion: "1.0.23", osVersion: "iOS 27")

    func testTrimsMessageAndIncludesDiagnostics() throws {
        let payload = try builder.build(message: " \n建议\n ")
        XCTAssertEqual(payload.message, "建议")
        XCTAssertEqual(payload.appVersion, "1.0.23")
        XCTAssertEqual(payload.osVersion, "iOS 27")
    }

    func testRejectsWhitespaceOnlyMessage() {
        XCTAssertThrowsError(try builder.build(message: " \n\t ")) {
            XCTAssertEqual($0 as? FeedbackValidationError, .emptyMessage)
        }
    }

    func testCountsUnicodeScalarsLikeServer() throws {
        XCTAssertEqual(FeedbackPayloadBuilder.messageLength("👨‍👩‍👧‍👦"), 7)
        XCTAssertNoThrow(try builder.build(message: String(repeating: "😀", count: 2000)))
        XCTAssertThrowsError(try builder.build(message: String(repeating: "😀", count: 2001))) {
            XCTAssertEqual($0 as? FeedbackValidationError, .messageTooLong)
        }
        XCTAssertThrowsError(try builder.build(message: String(repeating: " ", count: 2000) + "a"))
    }

    func testFeedbackRoutesByRegionNotLanguage() {
        let direct = FeedbackSubmissionService(regionCode: "CN").endpoint
        XCTAssertEqual(direct.host, "beforeshow-d2g0gv0zz4cc249dc-1312569550.ap-shanghai.app.tcloudbase.com")
        for region in ["US", "DE", "HK", "TW", "JP", nil] {
            let service = FeedbackSubmissionService(regionCode: region)
            XCTAssertEqual(service.endpoint.host, "pagepilot-feedback.panyang20020203.workers.dev")
            XCTAssertEqual(service.endpoint.path, direct.path)
        }
    }

    func testFeedbackEmailBuildsValidMailtoURLWithMessageAndDeviceInfo() throws {
        let url = try XCTUnwrap(FeedbackEmail.mailtoURL(message: "  Attachment test  "))
        XCTAssertEqual(url.scheme, "mailto")
        XCTAssertTrue(url.absoluteString.contains(FeedbackEmail.address))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let body = components.queryItems?.first(where: { $0.name == "body" })?.value ?? ""
        XCTAssertTrue(body.contains("Attachment test"))
        XCTAssertTrue(body.contains("PagePilot"))
    }
}
