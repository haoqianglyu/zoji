import PDFKit
import XCTest
@testable import Zoji

/// Fictional pets and records only.
final class VetSummaryTests: XCTestCase {
    private let calendar = Calendar.current
    private let now = Date()

    func testSectionsForACat() {
        let cat = makePet(.cat)
        let summary = VetSummary(pet: cat, records: [
            record(cat, .vaccine, months: -30), record(cat, .vaccine, months: -3),
            record(cat, .internalDeworming, months: -2), record(cat, .externalDeworming, months: -13),
            record(cat, .medicalVisit, months: -1), record(cat, .medication, months: -14),
            record(cat, .life, months: -1), record(cat, .bathGrooming, months: -1), record(cat, .custom, months: -1)
        ], now: now)
        XCTAssertEqual(summary.sections.map(\.kind), [.vaccines, .deworming, .weight, .visits, .other])
        XCTAssertEqual(counts(summary), [.vaccines: 2, .deworming: 1, .weight: 0, .visits: 1, .other: 1])
        let all = VetSummary(pet: cat, records: [
            record(cat, .externalDeworming, months: -13), record(cat, .medication, months: -14)
        ], range: .all, now: now)
        XCTAssertEqual(counts(all), [.vaccines: 0, .deworming: 1, .weight: 0, .visits: 1])
    }

    func testTwelveMonthBoundary() {
        let cat = makePet(.cat)
        let edge = calendar.date(byAdding: .month, value: -12, to: calendar.startOfDay(for: now))!
        func visits(_ date: Date) -> Int {
            let record = HealthRecord(id: UUID(), petID: cat.id, kind: .medicalVisit, title: "复查", occurredAt: date)
            return counts(VetSummary(pet: cat, records: [record], now: now))[.visits]!
        }
        XCTAssertEqual(visits(edge), 1)
        XCTAssertEqual(visits(edge.addingTimeInterval(-1)), 0)
        XCTAssertEqual(visits(now), 1)
        XCTAssertEqual(visits(now.addingTimeInterval(60)), 0)
    }

    func testBirdsGetObservationsInstead() {
        let bird = makePet(.bird)
        let records = [
            record(bird, .molting, days: -5), record(bird, .wellnessObservation, days: -29),
            record(bird, .droppingsObservation, days: -31), record(bird, .birdBath, days: -1),
            record(bird, .feeding, days: -1), record(bird, .waterChange, days: -1), record(bird, .cageCleaning, days: -1)
        ]
        let summary = VetSummary(pet: bird, records: records, now: now)
        XCTAssertEqual(summary.sections.map(\.kind), [.weight, .observations, .visits])
        XCTAssertEqual(counts(summary)[.observations], 3)
        // Kept from before the species was corrected: shown, not hidden.
        let changed = VetSummary(pet: bird, records: records + [record(bird, .vaccine, days: -9)], now: now)
        XCTAssertEqual(changed.sections.first?.kind, .vaccines)
    }

    func testWeightsAreLimitedForAYear() {
        var cat = makePet(.cat)
        cat.weightEntries = (0 ..< 20).map {
            WeightEntry(measuredAt: calendar.date(byAdding: .day, value: -$0 * 25, to: now)!, kilograms: 4 + Double($0) / 100)
        }
        let year = VetSummary(pet: cat, records: [], now: now)
        XCTAssertEqual(year.weights.count, 12)
        XCTAssertEqual(year.weights.first?.kilograms, 4)
        XCTAssertTrue(year.showsWeightCurve)
        XCTAssertEqual(year.weightCurve.count, 15)
        XCTAssertNotNil(year.weightNote)
        XCTAssertEqual(VetSummary(pet: cat, records: [], range: .all, now: now).weights.count, 20)
    }

    func testTickedChoresDoNotFillTheSummary() {
        let cat = makePet(.cat)
        func ticked(_ title: String, _ day: Double) -> HealthRecord {
            HealthRecord(
                id: UUID(), petID: cat.id, kind: .custom, title: title, occurredAt: now.addingTimeInterval(-60 - day * 86_400),
                notes: HealthRecord.reminderCompletionNoteMarker
            )
        }
        let written = HealthRecord(
            id: UUID(), petID: cat.id, kind: .custom, title: "刷牙", occurredAt: now.addingTimeInterval(-9 * 86_400), notes: "牙龈红"
        )
        let brushing = (0 ..< 5).map { ticked("刷牙", Double($0)) }
        let summary = VetSummary(pet: cat, records: brushing + [ticked("拆线", 3), written], now: now)
        let other = summary.sections.first { $0.kind == .other }
        XCTAssertEqual(other?.lines.map(\.title), ["刷牙", "拆线", "刷牙"])
        XCTAssertEqual(other?.lines.first?.id, brushing[0].id)
        XCTAssertEqual(other?.lines.first?.detail?.contains("5"), true)
        XCTAssertNil(other?.lines[1].detail)
        XCTAssertEqual(other?.lines.last?.id, written.id)
    }

    func testAChangedDateIsReadInTheZoneItWasPickedIn() {
        let old = HealthRecord(
            id: UUID(), petID: UUID(), kind: .vaccine, title: "疫苗", occurredAt: now, timeZoneIdentifier: "Pacific/Kiritimati"
        )
        XCTAssertEqual(old.timeZone(afterMovingTo: now), "Pacific/Kiritimati")
        XCTAssertEqual(old.timeZone(afterMovingTo: now.addingTimeInterval(-86_400)), TimeZone.autoupdatingCurrent.identifier)
    }

    func testDaysKeepTheTimeZoneTheyWereWrittenIn() {
        let cat = makePet(.cat)
        var record = record(cat, .vaccine)
        record.occurredAt = Date(timeIntervalSince1970: 1_790_000_000)
        func day(_ zone: String) -> String {
            record.timeZoneIdentifier = zone
            return VetSummary(pet: cat, records: [record], now: Date(timeIntervalSince1970: 1_790_900_000)).sections[0].lines[0].day
        }
        XCTAssertNotEqual(day("Pacific/Kiritimati"), day("Pacific/Pago_Pago"))
    }

    func testCostsNeverAndNotesOnlyWhenAskedFor() throws {
        let cat = makePet(.cat)
        var visit = record(cat, .medicalVisit, days: -3)
        visit.costCents = 98_765
        visit.currencyCode = "CNY"
        visit.notes = "私人备注XYZ"
        visit.providerName = "安心宠物医院"
        var ticked = record(cat, .medication, days: -2)
        ticked.notes = HealthRecord.reminderCompletionNoteMarker

        var older = record(cat, .medication, days: -4)
        older.notes = "由健康提醒完成后自动生成。"

        let plain = VetSummary(pet: cat, records: [visit, ticked, older], now: now)
        XCTAssertTrue(plain.sections.flatMap(\.lines).allSatisfy { $0.notes == nil })
        let text = try pdfText(plain)
        XCTAssertTrue(text.contains("安心宠物医院"))
        XCTAssertFalse(text.contains("私人备注XYZ"))
        XCTAssertFalse(text.contains("987"))

        let withNotes = VetSummary(pet: cat, records: [visit, ticked, older], includesNotes: true, now: now)
        XCTAssertEqual(withNotes.sections.flatMap(\.lines).compactMap(\.notes), ["私人备注XYZ"])
        let noted = try pdfText(withNotes)
        XCTAssertTrue(noted.contains("私人备注XYZ"))
        XCTAssertFalse(noted.contains("zoji:system-note"))
    }

    func testPDFHasSelectableTextAndTurnsPages() throws {
        var cat = makePet(.cat)
        cat.weightEntries = (0 ..< 5).map {
            WeightEntry(measuredAt: calendar.date(byAdding: .day, value: -$0 * 25, to: now)!, kilograms: 4.5)
        }
        let short = try XCTUnwrap(PDFDocument(data: VetSummaryPDF(summary: VetSummary(pet: cat, records: [], now: now)).data()))
        XCTAssertEqual(short.pageCount, 1)
        XCTAssertTrue(plain(short.string).contains("年糕"))
        XCTAssertTrue(plain(short.string).contains(L10n.string("没有记录")))
        let page = try XCTUnwrap(short.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(page.width, 595.2, accuracy: 1)
        XCTAssertEqual(page.height, 841.8, accuracy: 1)

        var long = record(cat, .medicalVisit, days: -1)
        long.notes = (0 ..< 200).map { "第 \($0) 行" }.joined(separator: "\n")
        let many = (0 ..< 60).map { record(cat, .vaccine, days: -$0 - 2) } + [long]
        let document = try XCTUnwrap(PDFDocument(data: VetSummaryPDF(
            summary: VetSummary(pet: cat, records: many, includesNotes: true, now: now)
        ).data()))
        var wordy = record(cat, .medicalVisit, days: -1)
        wordy.title = String(repeating: "长", count: 2_000) + "END"
        XCTAssertTrue(try pdfText(VetSummary(pet: cat, records: [wordy], now: now)).contains("END"))
        XCTAssertGreaterThan(document.pageCount, 3)
        XCTAssertTrue(plain(document.string).contains("199"))
    }

    func testFileNameIsSafeAndTheFileIsWritten() async throws {
        var cat = makePet(.cat)
        cat.name = "年/糕:1"
        let pdf = VetSummaryPDF(summary: VetSummary(pet: cat, records: [], now: now))
        XCTAssertTrue(pdf.fileName.hasPrefix("年糕1-"))
        let url = try await pdf.write()
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 1_000)
        try FileManager.default.removeItem(at: url)
    }

    // MARK: Helpers

    private func makePet(_ species: PetSpecies) -> Pet { Pet(id: UUID(), name: "年糕", species: species) }

    private func record(_ pet: Pet, _ kind: RecordKind, months: Int = 0, days: Int = 0) -> HealthRecord {
        let date = calendar.date(byAdding: .month, value: months, to: now)!
        return HealthRecord(
            id: UUID(), petID: pet.id, kind: kind, title: kind.displayName,
            occurredAt: calendar.date(byAdding: .day, value: days, to: date)!
        )
    }

    private func counts(_ summary: VetSummary) -> [VetSummary.Section.Kind: Int] {
        Dictionary(uniqueKeysWithValues: summary.sections.map { ($0.kind, $0.lines.count) })
    }

    private func pdfText(_ summary: VetSummary) throws -> String {
        try plain(XCTUnwrap(PDFDocument(data: VetSummaryPDF(summary: summary).data())?.string))
    }

    /// PDFs hand some characters back as look-alike radicals.
    private func plain(_ text: String?) -> String { (text ?? "").precomposedStringWithCompatibilityMapping }
}
