import CloudKit
import XCTest
import UIKit
import Vision
@testable import Zoji

final class ReminderCalculatorTests: XCTestCase {
    func testThirtyDayIntervalUsesActualCompletionDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let completedAt = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 11)))

        let nextDue = ReminderCalculator.nextDueDate(
            after: completedAt,
            scheduleType: .intervalDays,
            intervalValue: 30,
            calendar: calendar
        )

        XCTAssertEqual(nextDue, calendar.date(from: DateComponents(year: 2026, month: 9, day: 10)))
    }

    func testCalendarMonthHandlesMonthEnd() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let completedAt = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31)))

        let nextDue = ReminderCalculator.nextDueDate(
            after: completedAt,
            scheduleType: .calendarMonths,
            intervalValue: 1,
            calendar: calendar
        )

        XCTAssertEqual(nextDue, calendar.date(from: DateComponents(year: 2026, month: 2, day: 28)))
    }

    func testCarePlanCatalogFiltersBySpecies() {
        XCTAssertEqual(CarePlanTemplateCatalog.templates(for: .cat).count, 3)
        XCTAssertEqual(CarePlanTemplateCatalog.templates(for: .dog).count, 3)
        XCTAssertTrue(CarePlanTemplateCatalog.templates(for: .other).isEmpty)
    }

    func testBirdPlanUsesDailyCareWithoutCatDogMedicalPresets() throws {
        let templates = CarePlanTemplateCatalog.templates(for: .bird)
        XCTAssertFalse(templates.isEmpty)
        for step in templates.flatMap(\.steps) {
            XCTAssertTrue(step.kind.isBirdCare)
            XCTAssertEqual(step.advanceDays, [0])
            let now = Date(timeIntervalSince1970: 1_700_000_000)
            let next = try XCTUnwrap(ReminderCalculator.nextDueDate(
                after: now, scheduleType: step.scheduleType, intervalValue: step.intervalValue
            ))
            XCTAssertEqual(Calendar.current.dateComponents([.day], from: now, to: next).day, 1)
        }
    }

    func testYoungVaccinationTemplateUsesFourWeekIntervals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let startDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 12)))
        let template = try XCTUnwrap(CarePlanTemplateCatalog.templates.first { $0.id == "cat-kitten-core-v1" })

        XCTAssertEqual(template.steps[1].dueDate(from: startDate, calendar: calendar), calendar.date(from: DateComponents(year: 2026, month: 9, day: 9)))
        XCTAssertEqual(template.steps[2].dueDate(from: startDate, calendar: calendar), calendar.date(from: DateComponents(year: 2026, month: 10, day: 7)))
    }

    func testRecurringReminderLocksCompletionForTheRestOfTheDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let completedAt = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 11, hour: 10)))
        let nextDueAt = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 10)))
        let reminder = ReminderItem(
            id: UUID(),
            petID: UUID(),
            title: "体内驱虫",
            kind: .internalDeworming,
            dueAt: nextDueAt,
            scheduleType: .intervalDays,
            intervalValue: 30,
            lastCompletedAt: completedAt
        )

        XCTAssertTrue(reminder.isCompletionLocked(
            at: try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 11, hour: 23))),
            calendar: calendar
        ))
        XCTAssertFalse(reminder.isCompletionLocked(
            at: try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 10))),
            calendar: calendar
        ))
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) throws -> Date {
        try XCTUnwrap(utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
    }

    private func alertDays(dueAt: Date, now: Date) -> [Int] {
        let pet = UUID()
        let reminder = ReminderItem(
            id: UUID(), petID: pet, title: "复诊", kind: .medicalVisit, dueAt: dueAt, advanceDays: [0, 1, 3]
        )
        let plan = ReminderNotificationPlanner.plan(
            for: [reminder], petNames: [pet: "布布"], now: now, calendar: utc
        )
        for notification in plan.notifications {
            XCTAssertGreaterThan(notification.alertAt, now)
            XCTAssertEqual(
                notification.alertAt,
                utc.date(byAdding: .day, value: -notification.advanceDay, to: dueAt)
            )
        }
        return plan.notifications.map(\.advanceDay)
    }

    private func weekly(from day: Int, count: Int) -> [Int] {
        (0 ..< count).map { -(day + $0 * 7) }
    }

    func testReminderAlertsBeforeAndAfterItsDueDate() throws {
        let dueAt = try date(2026, 8, 20, 9)
        XCTAssertEqual(alertDays(dueAt: dueAt, now: try date(2026, 8, 12, 12)), [3, 1, 0, -1, -3] + weekly(from: 7, count: 8))
        XCTAssertEqual(alertDays(dueAt: dueAt, now: try date(2026, 8, 20, 12)), [-1, -3] + weekly(from: 7, count: 8))
        XCTAssertEqual(alertDays(dueAt: dueAt, now: try date(2026, 8, 21, 8)), [-1, -3] + weekly(from: 7, count: 8))
        XCTAssertEqual(alertDays(dueAt: dueAt, now: try date(2026, 8, 21, 10)), [-3] + weekly(from: 7, count: 9))
    }

    func testLongOverdueReminderKeepsAlertingOnceAWeek() throws {
        let dueAt = try date(2026, 8, 1, 9)
        XCTAssertEqual(alertDays(dueAt: dueAt, now: try date(2026, 8, 12, 12)), weekly(from: 14, count: 10))
        XCTAssertEqual(alertDays(dueAt: dueAt, now: try date(2027, 8, 1, 12)), weekly(from: 371, count: 10))
    }

    /// Two care plans of the first pet used to take every slot.
    func testRemindersThatAreDueFirstGetTheSlots() throws {
        let now = try date(2026, 12, 22, 12)
        let start = try date(2026, 12, 23, 9)
        let cat = UUID()
        let dog = UUID()
        let plans = CarePlanTemplateCatalog.templates.filter { $0.species == .cat }.flatMap(\.steps).map { step in
            ReminderItem(
                id: UUID(), petID: cat, title: step.title, kind: step.kind,
                dueAt: step.dueDate(from: start, calendar: utc),
                scheduleType: step.scheduleType, intervalValue: step.intervalValue, advanceDays: step.advanceDays
            )
        }
        let dueTomorrow = ReminderItem(
            id: UUID(), petID: dog, title: "体内驱虫", kind: .internalDeworming,
            dueAt: start.addingTimeInterval(3_600), advanceDays: [0]
        )
        let plan = ReminderNotificationPlanner.plan(
            for: plans + [dueTomorrow], petNames: [cat: "猫", dog: "狗"], now: now, calendar: utc
        ).notifications
        XCTAssertTrue(plan.contains { $0.reminderID == dueTomorrow.id && $0.advanceDay == 0 })
        XCTAssertLessThanOrEqual(plan.count, 60)
    }

    func testManyRemindersStayWithinTheLimitAndTheEarliestAlertsWin() throws {
        let now = try date(2026, 12, 22, 12)
        let pets = (0 ..< 10).map { _ in UUID() }
        let reminders = pets.enumerated().flatMap { petIndex, pet in
            (0 ..< 10).map { index in
                ReminderItem(
                    id: UUID(), petID: pet, title: "疫苗", kind: .vaccine,
                    dueAt: now.addingTimeInterval(Double(100 - petIndex * 10 - index) * 86_400), advanceDays: [0]
                )
            }
        }
        let names = Dictionary(uniqueKeysWithValues: pets.map { ($0, "a") })
        let result = ReminderNotificationPlanner.plan(for: reminders, petNames: names, now: now, calendar: utc)
        XCTAssertTrue(result.leavesOutAlerts)
        // Only repeats for overdue reminders are left out here.
        XCTAssertFalse(ReminderNotificationPlanner.plan(
            for: Array(reminders.suffix(10)), petNames: names, now: now, calendar: utc
        ).leavesOutAlerts)
        let plan = result.notifications

        XCTAssertEqual(plan.count, 60)
        XCTAssertEqual(plan.map(\.alertAt), plan.map(\.alertAt).sorted())
        XCTAssertEqual(plan.first?.reminderID, reminders.last?.id)
        // Whatever got no slot comes later than everything that did.
        let last = try XCTUnwrap(plan.last?.alertAt)
        let planned = Set(plan.filter { $0.advanceDay == 0 }.map(\.reminderID))
        XCTAssertTrue(reminders.filter { $0.dueAt < last }.allSatisfy { planned.contains($0.id) })
    }

    func testOnlyEnabledRemindersOfTheGivenPetsAreScheduled() throws {
        let now = try date(2026, 12, 22, 12)
        let pet = UUID()
        var disabled = ReminderItem(
            id: UUID(), petID: pet, title: "a", kind: .vaccine, dueAt: now.addingTimeInterval(86_400)
        )
        disabled.isEnabled = false
        let inactive = ReminderItem(
            id: UUID(), petID: UUID(), title: "b", kind: .vaccine, dueAt: now.addingTimeInterval(86_400)
        )
        let plan = ReminderNotificationPlanner.plan(
            for: [disabled, inactive], petNames: [pet: "a"], now: now, calendar: utc
        )
        XCTAssertTrue(plan.notifications.isEmpty)
    }
}

final class EnglishTextTests: XCTestCase {
    func testMessagesThatUsedToStayChineseHaveEnglishTexts() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: path))
        for key in [
            "完整备份已导出。", "导出失败：%@", "无法选择备份：%@", "恢复失败：%@",
            "已合并恢复 %lld 只宠物、%lld 条记录和 %lld 个提醒。", "计划已创建", "无法创建计划",
            "收藏常去的医院后，会在这里快速找到。", "移动地图或更换关键词后重新搜索。",
            "另有 %lld 个文件超出 9 个附件上限。", "%@的宠物档案", "邀请待接受", "已离开的家庭成员",
            "家庭成员（一位）", "以下宠物暂时撤回失败：%@。请刷新后重试。", "病例图片.jpg", "病例附件.pdf",
        ] {
            let text = english.localizedString(forKey: key, value: nil, table: nil)
            XCTAssertNil(text.range(of: "\\p{Han}", options: .regularExpression), "\(key) → \(text)")
        }
    }

    func testOnlyDefaultAttachmentNamesAreTranslated() {
        XCTAssertEqual(
            HealthRecordAttachment(data: Data(), originalName: "报告 100%.pdf").displayName,
            "报告 100%.pdf"
        )
        let photo = HealthRecordAttachment(data: Data())
        XCTAssertEqual(photo.originalName, "病例图片.jpg")
        XCTAssertEqual(photo.displayName, L10n.dynamic("病例图片.jpg"))
    }
}

final class AppAppearanceTests: XCTestCase {
    func testAppearanceMapsToExpectedColorScheme() {
        XCTAssertNil(AppAppearance.system.colorScheme)
        XCTAssertEqual(AppAppearance.light.colorScheme, .light)
        XCTAssertEqual(AppAppearance.dark.colorScheme, .dark)
    }
}

final class ZojiBackupTests: XCTestCase {
    func testBackupRoundTripPreservesAttachmentsAndCurrency() throws {
        let petID = UUID()
        let archive = ZojiBackupArchive(
            selectedPetID: petID,
            pets: [Pet(id: petID, name: "团子", species: .cat)],
            records: [
                HealthRecord(
                    id: UUID(),
                    petID: petID,
                    kind: .medicalVisit,
                    title: "复诊",
                    occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
                    costCents: 9_999,
                    currencyCode: "USD",
                    attachments: [HealthRecordAttachment(data: Data([1, 2, 3]))]
                )
            ],
            reminders: []
        )

        let data = try ZojiBackupDocument.encode(archive)
        let decoded = try ZojiBackupDocument.decode(data)

        XCTAssertEqual(decoded.pets.first?.name, "团子")
        XCTAssertEqual(decoded.records.first?.attachments.first?.data, Data([1, 2, 3]))
        XCTAssertEqual(decoded.records.first?.costCents, 9_999)
        XCTAssertEqual(decoded.records.first?.currencyCode, "USD")
    }

    func testBackupAcceptsARecordHoldingTheAttachmentsOfBothSides() throws {
        let pet = Pet(id: UUID(), name: "a", species: .cat)
        func archive(count: Int) -> ZojiBackupArchive {
            ZojiBackupArchive(
                selectedPetID: nil, pets: [pet],
                records: [HealthRecord(
                    id: UUID(), petID: pet.id, kind: .custom, title: "a", occurredAt: Date(),
                    attachments: (0 ..< count).map { _ in HealthRecordAttachment(data: Data([1])) }
                )],
                reminders: []
            )
        }
        XCTAssertNoThrow(try archive(count: 18).validate())
        XCTAssertThrowsError(try archive(count: 19).validate())
    }

    func testBackupRejectsRecordWithoutPet() {
        let archive = ZojiBackupArchive(
            selectedPetID: nil,
            pets: [],
            records: [
                HealthRecord(
                    id: UUID(),
                    petID: UUID(),
                    kind: .custom,
                    title: "异常记录",
                    occurredAt: Date()
                )
            ],
            reminders: []
        )

        XCTAssertThrowsError(try archive.validate())
    }
}

final class RegionalFormatTests: XCTestCase {
    func testCurrencyMinorUnitsRespectCurrencyPrecision() {
        XCTAssertEqual(RegionalFormat.minorUnits(from: "12.34", code: "USD"), 1_234)
        XCTAssertEqual(RegionalFormat.minorUnits(from: "1200", code: "JPY"), 1_200)
    }

    func testLegacyRecordWithoutCurrencyDecodesAsChineseYuan() throws {
        let record = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .custom,
            title: "旧记录",
            occurredAt: Date(),
            costCents: 8_800
        )
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(HealthRecord.self, from: data)

        XCTAssertNil(decoded.currencyCode)
        XCTAssertEqual(decoded.resolvedCurrencyCode, "CNY")
    }

    func testMalformedCurrencyDoesNotMergeIntoChineseYuan() {
        let record = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .custom,
            title: "Imported",
            occurredAt: Date(),
            costCents: 100,
            currencyCode: "US"
        )

        XCTAssertEqual(record.resolvedCurrencyCode, "XXX")
    }

    func testOccurrenceYearUsesTheTimeZoneCapturedWithTheRecord() throws {
        let instant = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2025-01-01T00:30:00Z")
        )
        let losAngelesRecord = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .custom,
            title: "New Year's Eve",
            occurredAt: instant,
            timeZoneIdentifier: "America/Los_Angeles"
        )
        let shanghaiRecord = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .custom,
            title: "New Year's Day",
            occurredAt: instant,
            timeZoneIdentifier: "Asia/Shanghai"
        )

        XCTAssertEqual(losAngelesRecord.occurrenceYear(), 2024)
        XCTAssertEqual(shanghaiRecord.occurrenceYear(), 2025)
    }

    func testLegacyRecordWithoutTimeZoneStillDecodes() throws {
        let record = HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .custom,
            title: "Legacy",
            occurredAt: Date()
        )
        let encoded = try JSONEncoder().encode(record)
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        object.removeValue(forKey: "timeZoneIdentifier")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoded = try JSONDecoder().decode(HealthRecord.self, from: legacyData)
        XCTAssertNil(decoded.timeZoneIdentifier)
    }

    func testMassConversionRoundTripsStoredKilograms() {
        let displayed = RegionalFormat.displayedMass(fromKilograms: 27)

        XCTAssertEqual(
            RegionalFormat.kilograms(fromDisplayedMass: displayed),
            27,
            accuracy: 0.000_001
        )
    }

    func testDisplayedMassComparisonIgnoresEditorRoundTripNoise() {
        let storedKilograms = 28.0
        let displayed = RegionalFormat.displayedMass(fromKilograms: storedKilograms)
        let editorKilograms = RegionalFormat.kilograms(fromDisplayedMass: (displayed * 100).rounded() / 100)

        XCTAssertTrue(RegionalFormat.representsSameDisplayedMass(storedKilograms, editorKilograms))
    }

    func testBirdWeightUsesGramsAndPreservesSubgramChangesInEveryUnitSystem() throws {
        let previous = UserDefaults.standard.object(forKey: AppUnitSystem.storageKey)
        defer { UserDefaults.standard.set(previous, forKey: AppUnitSystem.storageKey) }
        for unitSystem in [AppUnitSystem.system, .metric, .us] {
            UserDefaults.standard.set(unitSystem.rawValue, forKey: AppUnitSystem.storageKey)
            XCTAssertEqual(RegionalFormat.massUnitSymbol(for: .bird), "g")
            XCTAssertEqual(RegionalFormat.displayedMass(fromKilograms: 0.0355, species: .bird), 35.5, accuracy: 0.000_001)
            let input = RegionalFormat.massInputString(fromKilograms: 0.0355, species: .bird)
            let value = try XCTUnwrap(RegionalFormat.parseNumber(input))
            XCTAssertEqual(RegionalFormat.kilograms(fromDisplayedMass: value, species: .bird), 0.0355, accuracy: 0.000_001)
            XCTAssertFalse(RegionalFormat.representsSameDisplayedMass(0.0355, 0.0356, species: .bird))
            XCTAssertTrue(RegionalFormat.representsSameDisplayedMass(0.0355, 0.03550000001, species: .bird))
            XCTAssertEqual(RegionalFormat.massUnitSymbol(for: .cat), RegionalFormat.massUnitSymbol)
        }
    }
}

final class MedicalRecordRecognitionTests: XCTestCase {
    func testVisionRequestCancellationBoxHandlesCancellationBeforeRegistration() {
        let cancellation = VisionRequestCancellationBox()
        cancellation.cancel()

        XCTAssertTrue(cancellation.isCancelled)
        XCTAssertFalse(cancellation.register(VNRecognizeTextRequest()))
    }

    func testVisionRequestCancellationBoxTracksCancellationAfterRegistration() {
        let cancellation = VisionRequestCancellationBox()
        let request = VNRecognizeTextRequest()

        XCTAssertTrue(cancellation.register(request))
        cancellation.cancel()
        XCTAssertTrue(cancellation.isCancelled)
        cancellation.unregister(request)
    }

    func testRecognizesUSGroupedAmount() {
        XCTAssertEqual(
            MedicalRecordRecognitionService.detectedCost(in: "Total: 1,234.56"),
            Decimal(string: "1234.56")
        )
    }

    func testRecognizesEuropeanGroupedAmount() {
        XCTAssertEqual(
            MedicalRecordRecognitionService.detectedCost(in: "Amount 1.234,56"),
            Decimal(string: "1234.56")
        )
    }

    func testTreatsThreeTrailingDigitsAsThousands() {
        XCTAssertEqual(
            MedicalRecordRecognitionService.detectedCost(in: "合计 ¥1,234"),
            Decimal(string: "1234")
        )
    }

    func testRecognizesAmountOnImmediatelyFollowingValueLine() {
        XCTAssertEqual(
            MedicalRecordRecognitionService.detectedCost(in: "金额\n¥ 1 200.00"),
            Decimal(string: "1200.00")
        )
    }

    func testDoesNotCrossIntoUnrelatedNumberedLine() {
        XCTAssertNil(
            MedicalRecordRecognitionService.detectedCost(in: "金额说明\n病历编号 1200")
        )
    }
}

final class FamilyPetMergeTests: XCTestCase {
    func testConcurrentWeightAdditionsAreBothPreserved() {
        let petID = UUID()
        let original = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1), kilograms: 10)
        let local = WeightEntry(measuredAt: Date(timeIntervalSince1970: 2), kilograms: 11)
        let remote = WeightEntry(measuredAt: Date(timeIntervalSince1970: 3), kilograms: 12)
        let base = Pet(id: petID, name: "豆豆", species: .dog, weightKilograms: 10, weightEntries: [original])
        let desired = Pet(id: petID, name: "豆豆", species: .dog, weightKilograms: 11, weightEntries: [original, local])
        let server = Pet(id: petID, name: "豆豆", species: .dog, weightKilograms: 12, weightEntries: [original, remote])

        let merged = FamilySharingService.mergingPetChange(server: server, desired: desired, base: base)

        XCTAssertEqual(Set(merged.sortedWeightEntries.map(\.id)), Set([original.id, local.id, remote.id]))
        XCTAssertEqual(merged.weightKilograms, 12)
    }

    func testLocalWeightDeletionDoesNotDeleteConcurrentRemoteAddition() {
        let petID = UUID()
        let deleted = WeightEntry(measuredAt: Date(timeIntervalSince1970: 1), kilograms: 10)
        let remote = WeightEntry(measuredAt: Date(timeIntervalSince1970: 2), kilograms: 12)
        let base = Pet(id: petID, name: "豆豆", species: .dog, weightKilograms: 10, weightEntries: [deleted])
        let desired = Pet(id: petID, name: "豆豆", species: .dog, weightEntries: [])
        let server = Pet(id: petID, name: "豆豆", species: .dog, weightKilograms: 12, weightEntries: [deleted, remote])

        let merged = FamilySharingService.mergingPetChange(server: server, desired: desired, base: base)

        XCTAssertEqual(merged.sortedWeightEntries.map(\.id), [remote.id])
    }

    func testRecordTitleEditPreservesConcurrentAttachmentAddition() {
        let petID = UUID()
        let originalAttachment = HealthRecordAttachment(id: UUID(), data: Data([1]))
        let remoteAttachment = HealthRecordAttachment(id: UUID(), data: Data([2]))
        let base = HealthRecord(
            id: UUID(),
            petID: petID,
            kind: .medicalVisit,
            title: "复诊",
            occurredAt: Date(timeIntervalSince1970: 1),
            attachments: [originalAttachment]
        )
        var desired = base
        desired.title = "复诊结果"
        var server = base
        server.attachments.append(remoteAttachment)

        let merged = FamilySharingService.mergingHealthRecordChange(
            server: server,
            desired: desired,
            base: base
        )

        XCTAssertEqual(merged.title, "复诊结果")
        XCTAssertEqual(Set(merged.attachments.map(\.id)), Set([originalAttachment.id, remoteAttachment.id]))
    }

    func testRecordAttachmentDeletionPreservesConcurrentRemoteAddition() {
        let petID = UUID()
        let deletedAttachment = HealthRecordAttachment(id: UUID(), data: Data([1]))
        let remoteAttachment = HealthRecordAttachment(id: UUID(), data: Data([2]))
        let base = HealthRecord(
            id: UUID(),
            petID: petID,
            kind: .medicalVisit,
            title: "复诊",
            occurredAt: Date(timeIntervalSince1970: 1),
            attachments: [deletedAttachment]
        )
        var desired = base
        desired.attachments = []
        var server = base
        server.attachments.append(remoteAttachment)

        let merged = FamilySharingService.mergingHealthRecordChange(
            server: server,
            desired: desired,
            base: base
        )

        XCTAssertEqual(merged.attachments.map(\.id), [remoteAttachment.id])
    }

    func testReminderTitleEditPreservesConcurrentCompletion() {
        let petID = UUID()
        let originalDueAt = Date(timeIntervalSince1970: 1_700_000_000)
        let nextDueAt = Date(timeIntervalSince1970: 1_702_592_000)
        let completedAt = Date(timeIntervalSince1970: 1_700_000_100)
        let base = ReminderItem(
            id: UUID(),
            petID: petID,
            title: "体内驱虫",
            kind: .internalDeworming,
            dueAt: originalDueAt,
            scheduleType: .intervalDays,
            intervalValue: 30
        )
        var desired = base
        desired.title = "每月体内驱虫"
        var server = base
        server.dueAt = nextDueAt
        server.lastCompletedAt = completedAt

        let merged = FamilySharingService.mergingReminderChange(
            server: server,
            desired: desired,
            base: base
        )

        XCTAssertEqual(merged.title, "每月体内驱虫")
        XCTAssertEqual(merged.dueAt, nextDueAt)
        XCTAssertEqual(merged.lastCompletedAt, completedAt)
    }
}

final class FamilyPendingQueueStorageTests: XCTestCase {
    /// Runs the queue with uploads that fail as given, and returns what was tried.
    private func synchronize(
        _ changes: [FamilyPendingChange],
        failing errors: [UUID: any Error & Sendable]
    ) async throws -> (attempt: FamilySyncAttempt, tried: [UUID], uploadedEntities: [UUID], remaining: [UUID]) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZojiFamilyQueueTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FamilySharingLocalStore(directory: directory)
        for change in changes { try await store.enqueue(change) }
        let log = UploadLog()
        let coordinator = FamilySharingUploadCoordinator(store: store) { change in
            await log.tried(change.id)
            if let error = errors[change.id] { throw error }
            await log.uploaded(change.entityID)
            return nil
        }
        let attempt = await coordinator.synchronize()
        return (attempt, await log.ids, await log.entities, try await store.allPendingChanges().map(\.id))
    }

    private actor UploadLog {
        private(set) var ids: [UUID] = []
        private(set) var entities: [UUID] = []
        func tried(_ id: UUID) { ids.append(id) }
        func uploaded(_ id: UUID) { entities.append(id) }
    }

    private func location(_ name: String) -> FamilyShareLocation {
        FamilyShareLocation(zoneName: name, zoneOwnerName: "owner", databaseScope: .ownerPrivate)
    }

    private func makeReminder() -> ReminderItem {
        ReminderItem(id: UUID(), petID: UUID(), title: "疫苗", kind: .vaccine, dueAt: Date())
    }

    func testChangeOfAnUnsharedPetDoesNotBlockOtherPets() async throws {
        let unshared = FamilyPendingChange.save(Pet(id: UUID(), name: "a", species: .cat), at: location("a"))
        let shared = FamilyPendingChange.save(Pet(id: UUID(), name: "b", species: .cat), at: location("b"))
        let result = try await synchronize(
            [unshared, shared], failing: [unshared.id: FamilySharingError.sharedPetNotFound]
        )
        XCTAssertEqual(result.tried, [unshared.id, shared.id])
        XCTAssertTrue(result.remaining.isEmpty)
        XCTAssertNil(result.attempt.errorDescription)
        XCTAssertEqual(result.attempt.recoveries, [.shareUnavailable(location("a"))])
    }

    /// As in 1.0.3, a member who is invited again still has everything queued
    /// after the first change that found no pet.
    func testChangesOfARemovedMemberStayQueuedAndDoNotBlockOtherPets() async throws {
        let gone = FamilyShareLocation(zoneName: "gone", zoneOwnerName: "owner", databaseScope: .shared)
        let pet = FamilyPendingChange.save(Pet(id: UUID(), name: "a", species: .cat), at: gone)
        let record = FamilyPendingChange.save(makeRecord(attachmentData: Data([1])), at: gone)
        let other = FamilyPendingChange.save(makeReminder(), at: location("b"))
        let result = try await synchronize([pet, record, other], failing: [
            pet.id: FamilySharingError.sharedPetNotFound,
            record.id: CKError(.zoneNotFound),
        ])
        XCTAssertEqual(result.tried, [pet.id, other.id])
        XCTAssertEqual(result.remaining, [pet.id, record.id])
        XCTAssertTrue(result.attempt.recoveries.isEmpty)
    }

    func testCompletionOfADeletedReminderStillUploadsItsRecord() async throws {
        let reminder = makeReminder()
        let record = makeRecord(attachmentData: Data([1]))
        let completion = FamilyPendingChange.complete(
            reminder, replacing: reminder, record: record, at: location("a")
        )
        let other = FamilyPendingChange.save(makeReminder(), at: location("a"))
        let result = try await synchronize(
            [completion, other], failing: [completion.id: FamilySharingError.sharedReminderNotFound]
        )
        XCTAssertEqual(result.uploadedEntities, [record.id, other.entityID])
        XCTAssertTrue(result.remaining.isEmpty)
        XCTAssertTrue(result.attempt.recoveries.isEmpty)
        XCTAssertNil(result.attempt.errorDescription)

        // Deleted since: the record must not come back.
        let deletion = FamilyPendingChange.delete(record, at: location("a"))
        let deleted = try await synchronize(
            [completion, deletion], failing: [completion.id: FamilySharingError.sharedReminderNotFound]
        )
        XCTAssertEqual(deleted.tried, [completion.id, deletion.id])
        XCTAssertTrue(deleted.remaining.isEmpty)
    }

    func testFailingChangeStaysQueuedAndHoldsBackOnlyItsOwnEntry() async throws {
        let reminder = makeReminder()
        let completion = FamilyPendingChange.complete(
            reminder, replacing: reminder, record: makeRecord(attachmentData: Data([1])), at: location("a")
        )
        let unsaved = FamilyPendingChange.save(reminder, at: location("a"))
        let laterEdit = FamilyPendingChange.save(try XCTUnwrap(completion.healthRecord), at: location("a"))
        let other = FamilyPendingChange.save(makeReminder(), at: location("a"))
        let result = try await synchronize(
            // `laterEdit` shares no entry with `unsaved`, only with the completion.
            [unsaved, completion, laterEdit, other], failing: [unsaved.id: FamilySharingError.invalidPayload]
        )
        XCTAssertEqual(result.tried, [unsaved.id, other.id])
        XCTAssertEqual(result.remaining, [unsaved.id, completion.id, laterEdit.id])
        XCTAssertEqual(result.attempt.remainingCount, 3)
        XCTAssertNotNil(result.attempt.errorDescription)
    }

    func testBeingOfflineStopsAtTheFirstChange() async throws {
        let first = FamilyPendingChange.save(makeReminder(), at: location("a"))
        let second = FamilyPendingChange.save(makeReminder(), at: location("b"))
        let result = try await synchronize([first, second], failing: [first.id: CKError(.networkUnavailable)])
        XCTAssertEqual(result.tried, [first.id])
        XCTAssertEqual(result.remaining, [first.id, second.id])
        XCTAssertNotNil(result.attempt.errorDescription)
    }

    func testQueueExternalizesAttachmentBytesAndRestoresThem() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zoji-family-queue-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let attachmentData = Data(repeating: 0xA5, count: 1_000_000)
        let record = makeRecord(attachmentData: attachmentData)
        let change = FamilyPendingChange.save(record, at: makeLocation())
        let store = FamilySharingLocalStore(directory: directory)

        try await store.enqueue(change)

        let pendingData = try Data(contentsOf: directory.appendingPathComponent("pending-changes.plist"))
        XCTAssertLessThan(pendingData.count, 50_000)
        XCTAssertEqual(regularFiles(in: directory.appendingPathComponent("pending-attachment-blobs")).count, 1)

        let reloadedStore = FamilySharingLocalStore(directory: directory)
        let restored = try await reloadedStore.allPendingChanges()
        XCTAssertEqual(restored.first?.healthRecord?.attachments.first?.data, attachmentData)

        try await reloadedStore.markCompleted(change.id)
        XCTAssertTrue(regularFiles(in: directory.appendingPathComponent("pending-attachment-blobs")).isEmpty)
    }

    func testLegacyInlineAttachmentQueueMigratesOnFirstLoad() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zoji-family-legacy-queue-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let attachmentData = Data(repeating: 0x5A, count: 500_000)
        let change = FamilyPendingChange.save(
            makeRecord(attachmentData: attachmentData),
            at: makeLocation()
        )
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode([change]).write(
            to: directory.appendingPathComponent("pending-changes.plist"),
            options: .atomic
        )

        let store = FamilySharingLocalStore(directory: directory)
        let restored = try await store.allPendingChanges()
        XCTAssertEqual(restored.first?.healthRecord?.attachments.first?.data, attachmentData)

        let migratedData = try Data(contentsOf: directory.appendingPathComponent("pending-changes.plist"))
        let storedChanges = try PropertyListDecoder().decode([FamilyPendingChange].self, from: migratedData)
        XCTAssertEqual(storedChanges.first?.attachmentStorageVersion, 1)
        XCTAssertEqual(storedChanges.first?.healthRecord?.attachments.first?.data, Data())
        XCTAssertLessThan(migratedData.count, 50_000)
        XCTAssertEqual(regularFiles(in: directory.appendingPathComponent("pending-attachment-blobs")).count, 1)
    }

    func testMissingAttachmentSidecarFailsInsteadOfRestoringEmptyData() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zoji-family-missing-blob-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = FamilySharingLocalStore(directory: directory)
        try await store.enqueue(.save(
            makeRecord(attachmentData: Data(repeating: 0x11, count: 128_000)),
            at: makeLocation()
        ))
        let blob = try XCTUnwrap(
            regularFiles(in: directory.appendingPathComponent("pending-attachment-blobs")).first
        )
        try FileManager.default.removeItem(at: blob)

        let reloadedStore = FamilySharingLocalStore(directory: directory)
        do {
            _ = try await reloadedStore.allPendingChanges()
            XCTFail("A queue with a missing attachment blob must not load as an empty attachment.")
        } catch {
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
        }
    }

    private func makeRecord(attachmentData: Data) -> HealthRecord {
        HealthRecord(
            id: UUID(),
            petID: UUID(),
            kind: .medicalVisit,
            title: "复诊",
            occurredAt: Date(),
            attachments: [HealthRecordAttachment(data: attachmentData)]
        )
    }

    private func makeLocation() -> FamilyShareLocation {
        FamilyShareLocation(
            zoneName: "ZojiPet_Test",
            zoneOwnerName: "owner",
            databaseScope: .ownerPrivate
        )
    }

    private func regularFiles(in directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) else { return [] }
        return enumerator.compactMap { item -> URL? in
            guard let url = item as? URL,
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                return nil
            }
            return url
        }
    }
}

final class HealthRecordAttachmentPolicyTests: XCTestCase {
    func testAdditionRejectsCountIndividualSizeAndAggregateSize() {
        XCTAssertThrowsError(try HealthRecordAttachmentPolicy.validateAddition(
            kind: .image,
            byteCount: 1,
            currentCount: HealthRecordAttachmentPolicy.maximumCount,
            currentBytes: 0
        )) { error in
            XCTAssertEqual(error as? HealthRecordAttachmentValidationError, .tooManyAttachments)
        }

        XCTAssertThrowsError(try HealthRecordAttachmentPolicy.validateAddition(
            kind: .pdf,
            byteCount: HealthRecordAttachmentPolicy.maximumPDFBytes + 1,
            currentCount: 0,
            currentBytes: 0
        )) { error in
            XCTAssertEqual(error as? HealthRecordAttachmentValidationError, .pdfTooLarge)
        }

        XCTAssertThrowsError(try HealthRecordAttachmentPolicy.validateAddition(
            kind: .image,
            byteCount: 2,
            currentCount: 1,
            currentBytes: HealthRecordAttachmentPolicy.maximumTotalBytes - 1
        )) { error in
            XCTAssertEqual(error as? HealthRecordAttachmentValidationError, .totalTooLarge)
        }
    }

    func testImageProcessorDownsamplesAndCompressesForCloudStorage() throws {
        let sourceSize = CGSize(width: 3_000, height: 2_000)
        let renderer = UIGraphicsImageRenderer(size: sourceSize)
        let sourceImage = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(origin: .zero, size: sourceSize))
            UIColor.white.setStroke()
            context.cgContext.setLineWidth(18)
            for offset in stride(from: 0, through: 3_000, by: 120) {
                context.cgContext.move(to: CGPoint(x: offset, y: 0))
                context.cgContext.addLine(to: CGPoint(x: 3_000 - offset, y: 2_000))
            }
            context.cgContext.strokePath()
        }
        let sourceData = try XCTUnwrap(sourceImage.pngData())

        let processed = try HealthRecordEditorView.processCaseImage(sourceData)
        let resultImage = try XCTUnwrap(UIImage(data: processed.data))

        XCTAssertLessThanOrEqual(
            max(resultImage.size.width, resultImage.size.height),
            CGFloat(HealthRecordAttachmentPolicy.maximumImageDimension)
        )
        XCTAssertLessThanOrEqual(
            processed.data.count,
            HealthRecordAttachmentPolicy.preferredStoredImageBytes
        )
        XCTAssertEqual(processed.sourceByteCount, sourceData.count)
    }

    func testByteCountFormattingIsUserReadable() {
        let formatted = HealthRecordAttachmentPolicy.formattedByteCount(2_500_000)
        XCTAssertTrue(formatted.contains("MB") || formatted.contains("兆"))
    }

    /// Titles of care plans are stored in Chinese and shown translated.
    func testSavingAnUntouchedTitleKeepsTheStoredOne() {
        let original = "体内驱虫"
        XCTAssertEqual(L10n.stored(L10n.dynamic(original), original: original), original)
        XCTAssertEqual(L10n.stored("Milo's pill", original: original), "Milo's pill")
        XCTAssertEqual(L10n.stored("Milo's pill", original: nil), "Milo's pill")
    }
}
