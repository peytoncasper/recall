import Foundation
import XCTest
@testable import RecallCore

final class ConversationDateFormatterTests: XCTestCase {
    func testFormatsRelativeConversationAge() throws {
        let referenceDate = Date(timeIntervalSince1970: 2_000_000_000)
        let conversationDate = referenceDate.addingTimeInterval(-8 * 24 * 60 * 60)
        let rawDate = ISO8601DateFormatter().string(from: conversationDate)

        XCTAssertEqual(
            ConversationDateFormatter.relativeDescription(
                for: rawDate,
                relativeTo: referenceDate,
                locale: Locale(identifier: "en_US")
            ),
            "1 week ago"
        )
    }

    func testParsesFractionalISO8601Timestamp() {
        XCTAssertNotNil(ConversationDateFormatter.date(from: "2026-07-11T22:35:20.123Z"))
    }

    func testReturnsNilForMissingOrInvalidTimestamp() {
        XCTAssertNil(ConversationDateFormatter.relativeDescription(for: nil))
        XCTAssertNil(ConversationDateFormatter.relativeDescription(for: "not-a-date"))
    }
}
