import XCTest
@testable import Zoji

@MainActor
final class ReviewPromptTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func daysAgo(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    private func conditions(_ change: (inout ReviewPromptConditions) -> Void = { _ in }) -> ReviewPromptConditions {
        var value = ReviewPromptConditions(
            now: now, installedAt: daysAgo(7), recordCount: 5, currentVersion: "1.1.0",
            lastRequestedVersion: nil, lastRequestedAt: nil, hadError: false,
            isViewingEligiblePet: true
        )
        change(&value)
        return value
    }

    func testAllConditionsAtTheirLimitAllowARequest() {
        XCTAssertTrue(conditions().allowRequest)
        XCTAssertTrue(conditions {
            $0.lastRequestedVersion = "1.0.3"
            $0.lastRequestedAt = self.daysAgo(120)
        }.allowRequest)
    }

    func testEachConditionBlocksOnItsOwn() {
        XCTAssertFalse(conditions { $0.installedAt = self.daysAgo(6.99) }.allowRequest)
        XCTAssertFalse(conditions { $0.installedAt = self.now }.allowRequest)
        XCTAssertFalse(conditions { $0.recordCount = 4 }.allowRequest)
        XCTAssertFalse(conditions { $0.hadError = true }.allowRequest)
        XCTAssertFalse(conditions { $0.isViewingEligiblePet = false }.allowRequest)
        XCTAssertFalse(conditions {
            $0.lastRequestedVersion = "1.1.0"
            $0.lastRequestedAt = self.daysAgo(400)
        }.allowRequest)
        XCTAssertFalse(conditions {
            $0.lastRequestedVersion = "1.0.3"
            $0.lastRequestedAt = self.daysAgo(119.99)
        }.allowRequest)
    }

    func testARequestIsRememberedAndErrorsLastForTheSession() throws {
        let suite = "ReviewPromptTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = ReviewPromptCenter(defaults: defaults)
        let pet = Pet(id: UUID(), name: "测试", species: .cat)
        let memorial = Pet(id: UUID(), name: "测试", species: .cat, profileStatus: .memorial)
        XCTAssertNil(center.pendingID)
        center.noteSuccess(with: memorial)
        XCTAssertNil(center.pendingID)
        center.noteSuccess(with: nil)
        XCTAssertNil(center.pendingID)
        center.noteSuccess(with: pet)
        let first = center.pendingID
        center.noteSuccess(with: pet)
        XCTAssertNotNil(first)
        XCTAssertNotEqual(center.pendingID, first)

        center.recordRequest(now: now)
        XCTAssertNil(center.pendingID)
        let later = ReviewPromptCenter(defaults: defaults).conditions(recordCount: 10, isViewingEligiblePet: true, now: now)
        XCTAssertEqual(later.lastRequestedVersion, later.currentVersion)
        XCTAssertEqual(later.lastRequestedAt, now)
        XCTAssertFalse(later.allowRequest)

        center.noteSuccess(with: pet)
        center.noteError()
        XCTAssertNil(center.pendingID)
        XCTAssertTrue(center.conditions(recordCount: 10, isViewingEligiblePet: true).hadError)
        XCTAssertFalse(ReviewPromptCenter(defaults: defaults).hadError)
    }
}
