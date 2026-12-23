import XCTest
@testable import Zoji

/// Alerts for pets shared by family. Fictional data only.
@MainActor
final class FamilyNoticesTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testNothingRingsBeforePeopleAreTold() {
        let notices = make(.allowed)
        let editor = pet(.editor), viewer = pet(.viewer)
        XCTAssertFalse(notices.alerts(for: editor))
        XCTAssertTrue(notices.isOn(editor))
        XCTAssertFalse(notices.isOn(viewer))
        XCTAssertEqual(notices.unannounced(among: [editor, viewer]).map(\.id), [editor.id])

        notices.markShown([editor])
        XCTAssertTrue(notices.alerts(for: editor))
        XCTAssertFalse(notices.alerts(for: viewer))
        // Still on screen until it is closed, then gone for good.
        XCTAssertEqual(notices.unannounced(among: [editor]).count, 1)
        notices.close([editor])
        XCTAssertTrue(notices.unannounced(among: [editor]).isEmpty)
        let relaunched = make(.allowed)
        XCTAssertTrue(relaunched.alerts(for: editor))
        XCTAssertTrue(relaunched.unannounced(among: [editor]).isEmpty)
        // A pet shared later is announced on its own.
        XCTAssertEqual(relaunched.unannounced(among: [editor, pet(.editor)]).count, 1)
    }

    func testDecliningTurnsItOffAndIsRemembered() {
        let editor = pet(.editor)
        make(.undecided).decline([editor])
        let notices = make(.undecided)
        XCTAssertFalse(notices.isOn(editor))
        XCTAssertFalse(notices.alerts(for: editor))
        XCTAssertTrue(notices.unannounced(among: [editor]).isEmpty)
    }

    func testAllowingAsksTheSystemOnce() async {
        for answer in [true, false] {
            let editor = pet(.editor)
            let notices = make(.undecided, answer: answer)
            await notices.allow([editor])
            XCTAssertEqual(notices.alerts(for: editor), answer)
            XCTAssertTrue(notices.unannounced(among: [editor]).isEmpty)
        }
    }

    func testAViewerCanTurnItOnAndTheSwitchFallsBackWhenRefused() async {
        let viewer = pet(.viewer)
        let refused = make(.undecided, answer: false)
        let turnedOn = await refused.set(true, for: viewer)
        XCTAssertFalse(turnedOn)
        XCTAssertFalse(refused.isOn(viewer))
        let allowed = make(.allowed)
        await allowed.set(true, for: viewer)
        XCTAssertTrue(allowed.alerts(for: viewer))
        await allowed.set(false, for: viewer)
        XCTAssertFalse(allowed.alerts(for: viewer))
    }

    func testMemorialPetsStaySilent() {
        var memorial = pet(.editor)
        memorial.payload.pet.profileStatus = .memorial
        let notices = make(.allowed)
        notices.markShown([memorial])
        XCTAssertFalse(notices.alerts(for: memorial))
        XCTAssertTrue(notices.unannounced(among: [memorial]).isEmpty)
    }

    func testNames() {
        XCTAssertEqual(FamilyNoticeCard.names(["豆包"]), "豆包")
        XCTAssertTrue(FamilyNoticeCard.names(["豆包", "啾啾"]).contains("啾啾"))
        XCTAssertTrue(FamilyNoticeCard.names(["a", "b", "c"]).contains("3"))
    }

    // MARK: Helpers

    private func make(_ permission: FamilyNotices.Permission, answer: Bool = true) -> FamilyNotices {
        FamilyNotices(defaults: defaults, readPermission: { permission }, askPermission: { answer })
    }

    private func pet(_ role: FamilyAccessRole) -> FamilySharedPet {
        FamilySharedPet(
            location: FamilyShareLocation(zoneName: UUID().uuidString, zoneOwnerName: "o", databaseScope: .shared),
            ownerName: "o", role: role,
            payload: FamilyPetSharePayload(pet: Pet(id: UUID(), name: "豆包", species: .dog), records: [], reminders: [])
        )
    }
}
