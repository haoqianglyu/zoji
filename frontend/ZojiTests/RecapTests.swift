import XCTest
@testable import Zoji

/// Fictional pets and records only.
final class RecapTests: XCTestCase {
    private let petID = UUID()
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
    private var calendar: Calendar { .recap(timeZone: shanghai) }

    // MARK: Empty and sparse data

    func testPetWithNothingRecordedStillGetsACard() {
        let card = makeCard(makePet())
        XCTAssertEqual(card.line, .gladYouAreHere)
        XCTAssertNil(card.inlineMetric)
        XCTAssertTrue(card.metrics.isEmpty)
        XCTAssertTrue(card.tiles.isEmpty)
        XCTAssertNil(card.period)
        XCTAssertNil(card.weight)
        XCTAssertFalse(card.offersFullRecap)
    }

    func testSingleWeightJoinsTheSentence() {
        let pet = makePet(birthday: day(2023, 5, 1), weights: [(day(2026, 11, 3), 9.4)])
        let card = makeCard(pet)
        XCTAssertEqual(card.line, .turned(years: 3))
        XCTAssertEqual(card.inlineMetric, RecapMetric(kind: .weight, value: .weight(kilograms: 9.4, species: .cat)))
        XCTAssertTrue(card.metrics.isEmpty)
        XCTAssertEqual(card.period, .since(month: 11))
        XCTAssertFalse(card.offersFullRecap)
    }

    func testProfileWeightIsUsedOnlyWithoutWeightHistory() {
        XCTAssertEqual(makeSummary(makePet(profileWeight: 4.2)).latestWeightKilograms, 4.2)
        // Only a 2027 weight exists, and it does not belong on the 2026 image.
        let later = makePet(profileWeight: 5, weights: [(day(2027, 1, 5), 5)])
        XCTAssertNil(makeSummary(later).latestWeightKilograms)
        let mixed = makePet(profileWeight: 5, weights: [(day(2025, 3, 1), 4), (day(2027, 1, 5), 5)])
        XCTAssertEqual(makeSummary(mixed).latestWeightKilograms, 4)
        XCTAssertTrue(makeSummary(mixed).weights.isEmpty)
    }

    func testZeroFiguresAreOmitted() {
        let card = makeCard(makePet(), [record(.vaccine, day(2026, 3, 1)), record(.custom, day(2026, 3, 2))])
        XCTAssertEqual(card.line, .momentsLogged(2))
        XCTAssertEqual(card.inlineMetric, RecapMetric(kind: .vaccine, value: .count(1)))
        XCTAssertEqual(card.tiles.map(\.kind), [.vaccine])
    }

    // MARK: Year boundaries

    func testOnlyRecordsFromTheYearCount() {
        let summary = makeSummary(makePet(), [
            record(.vaccine, day(2025, 12, 31, hour: 23)),
            record(.vaccine, day(2026, 1, 1)),
            record(.vaccine, day(2026, 12, 31, hour: 23)),
            record(.vaccine, day(2027, 1, 1))
        ])
        XCTAssertEqual(summary.counts[.vaccine], 2)
        XCTAssertEqual(summary.entryCount, 2)
        XCTAssertEqual(summary.firstMonth, 1)
    }

    func testRecordsUseTheTimeZoneTheyWereEnteredIn() {
        // One instant: already New Year in Shanghai, still 2025 in Los Angeles.
        let instant = day(2026, 1, 1, hour: 1)
        let inShanghai = record(.vaccine, instant, timeZone: "Asia/Shanghai")
        let inLosAngeles = record(.vaccine, instant, timeZone: "America/Los_Angeles")
        XCTAssertEqual(makeSummary(makePet(), [inShanghai, inLosAngeles]).counts[.vaccine], 1)

        // Records without a stored zone fall back to the device's.
        let unzoned = record(.vaccine, instant, timeZone: nil)
        let losAngeles = Calendar.recap(timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        XCTAssertEqual(makeSummary(makePet(), [unzoned]).entryCount, 1)
        XCTAssertEqual(RecapSummary(pet: makePet(), records: [unzoned], calendar: losAngeles).entryCount, 0)
    }

    func testRecordDaysUseEachRecordsOwnDate() {
        let instant = day(2026, 6, 2, hour: 1)
        let summary = makeSummary(makePet(), [
            record(.custom, instant, timeZone: "Asia/Shanghai"),
            record(.life, instant.addingTimeInterval(60), timeZone: "Asia/Shanghai"),
            record(.custom, instant, timeZone: "America/Los_Angeles")
        ])
        XCTAssertEqual(summary.recordDayCount, 2)
    }

    func testDefaultCalendarIsGregorian() {
        XCTAssertEqual(Calendar.recap().identifier, .gregorian)
    }

    func testRecordsOfOtherPetsAreIgnored() {
        let other = HealthRecord(id: UUID(), petID: UUID(), kind: .vaccine, title: "x", occurredAt: day(2026, 5, 1))
        XCTAssertEqual(makeSummary(makePet(), [other]).entryCount, 0)
    }

    func testDuplicatedRecordsCountOnce() {
        let photo = record(.life, day(2026, 3, 1), images: 2)
        let summary = makeSummary(makePet(), [photo, photo])
        XCTAssertEqual(summary.entryCount, 1)
        XCTAssertEqual(summary.photos.count, 2)
        XCTAssertEqual(RecapPhotoPlan.grid(from: summary.photos, excluding: nil).count, 2)
    }

    func testDuplicatedWeightsCountOnce() {
        var pet = makePet(weights: [(day(2026, 3, 1), 4.0), (day(2026, 9, 1), 4.6)])
        pet.weightEntries = (pet.weightEntries ?? []) + (pet.weightEntries ?? [])
        XCTAssertEqual(makeSummary(pet).weights.count, 2)
        pet.weightEntries = pet.weightEntries.map { [$0[0], $0[0]] }
        XCTAssertNil(makeCard(pet).weight)
    }

    /// Memorial pets keep their plain card however much was recorded, and are
    /// offered neither on Home nor in the switcher.
    @MainActor
    func testMemorialPetWithDuplicatesStaysPlain() {
        let life = record(.life, day(2026, 3, 1), images: 1)
        let pet = makePet(weights: [(day(2026, 3, 1), 4.0)], status: .memorial)
        let card = makeCard(pet, [life, life])
        XCTAssertTrue(card.isMemorial)
        XCTAssertNil(card.line)
        XCTAssertTrue(card.metrics.isEmpty && card.tiles.isEmpty)
        let store = AppStore(selectedPetID: petID, pets: [pet], reminders: [], records: [life, life], hospitals: [])
        XCTAssertTrue(store.selectablePets(using: FamilySharingStore(restoredSharedPets: [])).isEmpty)
    }

    func testPetsBornAfterTheYearAreNotEligible() {
        XCTAssertFalse(makePet(birthday: day(2027, 1, 5)).isEligibleForRecap(calendar: calendar))
        XCTAssertTrue(makePet(birthday: day(2026, 12, 31)).isEligibleForRecap(calendar: calendar))
        XCTAssertTrue(makePet().isEligibleForRecap(calendar: calendar))
    }

    // MARK: Age

    func testPetBornThisYearMayStillShowItsMonths() {
        let card = makeCard(makePet(birthday: day(2026, 6, 15)))
        XCTAssertEqual(card.line, .bornThisYear)
        XCTAssertEqual(card.inlineMetric, RecapMetric(kind: .age, value: .age(.months(6))))
    }

    func testAge() {
        XCTAssertEqual(makeSummary(makePet(birthday: day(2023, 12, 31))).age, .years(3))
        XCTAssertEqual(makeSummary(makePet(birthday: day(2025, 12, 31))).age, .years(1))
        XCTAssertEqual(makeSummary(makePet(birthday: day(2026, 1, 1))).age, .months(11))
        XCTAssertEqual(makeSummary(makePet(birthday: day(2026, 6, 15))).age, .months(6))
        XCTAssertNil(makeSummary(makePet(birthday: day(2026, 12, 20))).age)
        XCTAssertNil(makeSummary(makePet(birthday: day(2027, 1, 2))).age)
        XCTAssertNil(makeSummary(makePet()).age)
    }

    // MARK: Sentence priority

    func testSentencePriority() {
        let gain = [(day(2026, 1, 5), 4.0), (day(2026, 12, 1), 4.6)]
        let records = [record(.vaccine, day(2026, 2, 1))]
        XCTAssertEqual(makeCard(makePet(birthday: day(2026, 2, 1), weights: gain), records).line, .bornThisYear)
        XCTAssertEqual(
            makeCard(makePet(birthday: day(2020, 2, 1), weights: gain), records).line,
            .gained(fromKilograms: 4.0, toKilograms: 4.6)
        )
        XCTAssertEqual(makeCard(makePet(birthday: day(2020, 2, 1)), records).line, .momentsLogged(1))
        XCTAssertEqual(makeCard(makePet(birthday: day(2020, 2, 1))).line, .turned(years: 6))
        XCTAssertEqual(makeCard(makePet()).line, .gladYouAreHere)
    }

    func testGainThresholdIsExactlyOneHundredGrams() {
        func line(_ last: Double) -> RecapLine? {
            makeCard(makePet(weights: [(day(2026, 1, 5), 4.6), (day(2026, 12, 1), last)])).line
        }
        XCTAssertEqual(line(4.7), .gained(fromKilograms: 4.6, toKilograms: 4.7))
        XCTAssertEqual(line(4.69), .gladYouAreHere)
    }

    func testWeightLossIsNeverTheSentence() throws {
        let card = makeCard(makePet(weights: [(day(2026, 1, 5), 4.8), (day(2026, 12, 1), 4.5)]))
        XCTAssertEqual(card.line, .gladYouAreHere)
        let weight = try XCTUnwrap(card.weight)
        XCTAssertTrue(weight.hasNotableChange)
        XCTAssertFalse(weight.highlightsGain)
        XCTAssertNil(RecapText.weightGainChip(for: weight))
    }

    func testOtherSpeciesDoNotCelebrateGrowth() throws {
        let card = makeCard(makePet(species: .other, weights: [(day(2026, 1, 5), 1), (day(2026, 12, 1), 2)]))
        XCTAssertEqual(card.line, .gladYouAreHere)
        XCTAssertFalse(try XCTUnwrap(card.weight).highlightsGain)
    }

    func testFiguresNeverRepeatTheSentence() {
        let records = [record(.vaccine, day(2026, 2, 1)), record(.bathGrooming, day(2026, 3, 1))]
        let weights = [(day(2026, 1, 5), 4.0), (day(2026, 12, 1), 4.6)]
        let cards = [
            makeCard(makePet(birthday: day(2026, 1, 2), weights: weights), records),
            makeCard(makePet(birthday: day(2020, 1, 2), weights: weights)),
            makeCard(makePet(birthday: day(2020, 1, 2)), records),
            makeCard(makePet(birthday: day(2020, 1, 2)))
        ]
        for card in cards {
            let repeated = card.line?.metricKind
            let shown = card.metrics.map(\.kind) + [card.inlineMetric?.kind].compactMap { $0 }
            XCTAssertFalse(shown.contains { $0 == repeated })
            XCTAssertLessThanOrEqual(card.metrics.count, 3)
            XCTAssertNotEqual(card.metrics.count, 1)
        }
    }

    func testFigureOrder() {
        let kinds: [RecordKind] = [.medicalVisit, .bathGrooming, .externalDeworming, .internalDeworming, .vaccine]
        let card = makeCard(makePet(), kinds.map { record($0, day(2026, 4, 1)) })
        XCTAssertEqual(card.metrics.map(\.kind), [.vaccine, .deworming, .grooming])
        XCTAssertEqual(card.metrics[1].value, .count(2))
        XCTAssertEqual(card.tiles.map(\.kind), [.vaccine, .deworming, .grooming, .vetVisit])
    }

    // MARK: Species rules

    func testDailyKindsCountDaysInsteadOfEntries() {
        var rules = RecapRules.standard(for: .cat)
        rules.dailyKinds = [.custom]
        let records = [
            record(.custom, day(2026, 5, 1)), record(.custom, day(2026, 5, 1, hour: 20)),
            record(.custom, day(2026, 5, 2)), record(.vaccine, day(2026, 5, 2))
        ]
        let summary = makeSummary(makePet(birthday: day(2026, 1, 1)), records, rules: rules)
        XCTAssertEqual(summary.entryCount, 1)
        XCTAssertEqual(summary.recordDayCount, 2)
        XCTAssertEqual(RecapCard(summary: summary).metrics.map(\.kind), [.vaccine, .recordDays, .entries])
    }

    func testEveryKindTheBirdPlanRepeatsWithinThreeDaysIsDaily() {
        for template in CarePlanTemplateCatalog.templates {
            for step in template.steps where step.scheduleType == .intervalDays && (step.intervalValue ?? .max) <= 3 {
                XCTAssertTrue(RecapRules.dailyKinds.contains(step.kind), "\(step.kind)")
            }
        }
        XCTAssertTrue(RecapRules.dailyKinds.contains(.droppingsObservation))
        XCTAssertFalse(RecapRules.dailyKinds.contains(.birdBath))
        XCTAssertFalse(RecapRules.dailyKinds.contains(.molting))
    }

    func testBirdFigures() {
        let daily: [RecordKind] = [.feeding, .waterChange, .cageCleaning, .wellnessObservation, .droppingsObservation]
        var records = daily.map { record($0, day(2026, 10, 20)) }
        records += daily.map { record($0, day(2026, 10, 21)) }
        records += [
            record(.molting, day(2026, 10, 21)), record(.birdBath, day(2026, 10, 22)),
            record(.bathGrooming, day(2026, 10, 23)), record(.medicalVisit, day(2026, 10, 24))
        ]
        let pet = makePet(species: .bird, birthday: day(2023, 5, 1), weights: [(day(2026, 10, 20), 0.0486)])
        let summary = makeSummary(pet, records)
        XCTAssertEqual(summary.entryCount, 4)
        XCTAssertEqual(summary.recordDayCount, 5)
        let card = RecapCard(summary: summary)
        XCTAssertEqual(card.line, .daysLogged(5))
        XCTAssertEqual(card.metrics, [
            RecapMetric(kind: .molting, value: .count(1)),
            RecapMetric(kind: .birdBath, value: .count(2)),
            RecapMetric(kind: .vetVisit, value: .count(1))
        ])
        XCTAssertEqual(card.tiles.map(\.kind), [.molting, .birdBath, .vetVisit, .weight])
        XCTAssertEqual(card.period, .since(month: 10))
    }

    func testBirdSentences() {
        let feeding = [record(.feeding, day(2026, 11, 1))]
        XCTAssertEqual(makeCard(makePet(species: .bird, birthday: day(2026, 4, 1)), feeding).line, .hatchedThisYear)
        XCTAssertEqual(makeCard(makePet(species: .bird, birthday: day(2022, 4, 1)), feeding).line, .daysLogged(1))
        XCTAssertEqual(makeCard(makePet(species: .bird, birthday: day(2022, 4, 1))).line, .turned(years: 4))
        XCTAssertEqual(makeCard(makePet(species: .bird)).line, .gladYouAreHere)
        let grown = makePet(species: .bird, weights: [(day(2026, 10, 1), 0.3), (day(2026, 12, 1), 0.5)])
        XCTAssertEqual(makeCard(grown).line, .gladYouAreHere)
    }

    func testBirdWithOnlyDailyCareHasNoWhatWeDidSection() {
        let pet = makePet(species: .bird, birthday: day(2022, 4, 1), weights: [(day(2026, 11, 1), 0.0486)])
        let card = makeCard(pet, [record(.feeding, day(2026, 11, 1))])
        XCTAssertEqual(card.metrics.map(\.kind), [.weight, .age])
        XCTAssertTrue(card.tiles.isEmpty)
        XCTAssertFalse(card.offersFullRecap)
    }

    func testBirdTotalsAloneAreNotThingsThatWereDone() {
        let photo = makeCard(makePet(species: .bird), [record(.life, day(2026, 11, 1), images: 1)])
        XCTAssertEqual(photo.line, .daysLogged(1))
        XCTAssertNil(photo.inlineMetric)
        XCTAssertTrue(photo.tiles.isEmpty)
        XCTAssertFalse(photo.offersFullRecap)
        let sameDay = makeCard(
            makePet(species: .bird), [record(.custom, day(2026, 11, 1)), record(.custom, day(2026, 11, 1, hour: 20))]
        )
        XCTAssertEqual(sameDay.line, .daysLogged(1))
        XCTAssertEqual(sameDay.inlineMetric, RecapMetric(kind: .entries, value: .count(2)))
        let hatched = makeCard(
            makePet(species: .bird, birthday: day(2026, 3, 1)), [record(.feeding, day(2026, 11, 1))]
        )
        XCTAssertTrue(hatched.tiles.isEmpty)
    }

    func testCoverMayUseAnOlderPhotoButNeverANewerOne() {
        let old = record(.life, day(2025, 12, 1), images: 1)
        let new = record(.life, day(2027, 1, 2), images: 1)
        let summary = makeSummary(makePet(), [old, new])
        XCTAssertTrue(summary.photos.isEmpty)
        XCTAssertEqual(summary.coverPhotos.map(\.recordID), [old.id])
        XCTAssertEqual(summary.entryCount, 0)
        XCTAssertNil(summary.firstMonth)
    }

    func testBirdWeightIsShownInGramsWhateverTheUnitSetting() throws {
        func section(_ first: Double, _ last: Double) throws -> RecapWeightSection {
            let pet = makePet(species: .bird, weights: [(day(2026, 9, 1), first), (day(2026, 12, 1), last)])
            return try XCTUnwrap(makeCard(pet).weight)
        }
        for units in [AppUnitSystem.metric, .us] {
            try withUnits(units) {
                let changed = try section(0.036, 0.0385)
                XCTAssertEqual(RecapText.weightHeadline(for: changed), "36.0 → 38.5 g")
                XCTAssertNil(RecapText.weightGainChip(for: changed))
                // One gram on a 36 g bird is scale noise; two grams is not.
                XCTAssertEqual(RecapText.weightHeadline(for: try section(0.036, 0.037)), "37 g")
                XCTAssertTrue(try section(0.036, 0.038).hasNotableChange)
                XCTAssertEqual(
                    RecapText.value(for: RecapMetric(kind: .weight, value: .weight(kilograms: 0.0486, species: .bird))),
                    "48.6 g"
                )
            }
        }
    }

    func testSmallChangeOnALargePetIsNotDrawnAsAChange() throws {
        let card = makeCard(makePet(weights: [(day(2026, 1, 5), 30), (day(2026, 12, 1), 30.5)]))
        let weight = try XCTUnwrap(card.weight)
        XCTAssertFalse(weight.hasNotableChange)
        XCTAssertFalse(RecapText.weightHeadline(for: weight).contains("→"))
    }

    // MARK: Full recap

    func testFullRecapNeedsTwoSections() {
        let twoWeights = [(day(2026, 1, 5), 4.0), (day(2026, 12, 1), 4.6)]
        let vaccine = record(.vaccine, day(2026, 2, 1))
        let photo = record(.life, day(2026, 3, 1), images: 1)
        XCTAssertFalse(makeCard(makePet(weights: twoWeights)).offersFullRecap)
        XCTAssertFalse(makeCard(makePet(), [vaccine]).offersFullRecap)
        XCTAssertFalse(makeCard(makePet(), [photo]).offersFullRecap)
        XCTAssertTrue(makeCard(makePet(weights: twoWeights), [vaccine]).offersFullRecap)
        XCTAssertTrue(makeCard(makePet(weights: twoWeights), [photo]).offersFullRecap)
        XCTAssertTrue(makeCard(makePet(), [vaccine, photo]).offersFullRecap)
        XCTAssertFalse(makeCard(makePet(weights: [twoWeights[0]]), [vaccine]).offersFullRecap)
    }

    // MARK: Photos

    func testOnlyImagesOnLifeRecordsAreCandidates() {
        var pdf = record(.life, day(2026, 4, 1))
        pdf.attachments = [HealthRecordAttachment(kind: .pdf, data: Data([1]))]
        let summary = makeSummary(makePet(), [
            record(.medicalVisit, day(2026, 5, 1), images: 2),
            record(.vaccine, day(2026, 5, 2), images: 1),
            record(.life, day(2025, 5, 2), images: 1),
            pdf,
            record(.life, day(2026, 3, 1), images: 2)
        ])
        XCTAssertEqual(summary.photos.count, 2)
        XCTAssertEqual(Set(summary.photos.map(\.month)), [3])
    }

    func testPhotoGridSpreadsOverMonthsAndSkipsTheCover() throws {
        let records = [1, 1, 1, 4, 6, 9, 12].enumerated().map { index, month in
            record(.life, day(2026, month, index + 1), images: 1)
        }
        let photos = makeSummary(makePet(), records).photos
        let cover = try XCTUnwrap(RecapPhotoPlan.coverCandidates(from: photos).first)
        XCTAssertEqual(cover.month, 12)
        XCTAssertEqual(RecapPhotoPlan.grid(from: photos, excluding: cover.attachmentID).map(\.month), [1, 4, 6, 9])
        XCTAssertEqual(RecapPhotoPlan.grid(from: photos, excluding: nil).map(\.month), [1, 4, 9, 12])

        let twoMonths = Array(photos.prefix(4))
        XCTAssertEqual(RecapPhotoPlan.grid(from: twoMonths, excluding: nil).map(\.month), [1, 1, 1, 4])
        XCTAssertEqual(RecapPhotoPlan.grid(from: [cover], excluding: cover.attachmentID), [cover])
        XCTAssertTrue(RecapPhotoPlan.grid(from: [], excluding: nil).isEmpty)
    }

    // MARK: Privacy

    func testCardCarriesNoFreeTextExceptTheName() {
        let secret = "机密-诊断-医院"
        var records = RecordKind.allCases.map { record($0, day(2026, 5, 1), images: 1) }
        for index in records.indices {
            records[index].title = secret
            records[index].notes = secret
            records[index].providerName = secret
            records[index].costCents = 987_654
        }
        let pet = makePet(birthday: day(2020, 1, 1), weights: [(day(2026, 1, 5), 4.0), (day(2026, 12, 1), 4.6)])
        let summary = makeSummary(pet, records)
        let card = RecapCard(summary: summary)
        XCTAssertEqual(Set(strings(in: card)), [pet.name])
        XCTAssertEqual(Set(strings(in: summary)), [pet.name])
        XCTAssertFalse(String(describing: card).contains("987654"))
    }

    func testMemorialCardHasOnlyNameAndPhoto() {
        let pet = makePet(
            birthday: day(2015, 1, 1),
            weights: [(day(2026, 1, 5), 4.0), (day(2026, 5, 1), 4.6)],
            status: .memorial
        )
        let summary = makeSummary(pet, [record(.vaccine, day(2026, 2, 1)), record(.life, day(2026, 3, 1), images: 1)])
        let card = RecapCard(summary: summary)
        XCTAssertTrue(card.isMemorial)
        XCTAssertNil(card.line)
        XCTAssertNil(card.inlineMetric)
        XCTAssertNil(card.period)
        XCTAssertNil(card.weight)
        XCTAssertTrue(card.metrics.isEmpty && card.tiles.isEmpty)
        XCTAssertFalse(card.offersFullRecap)
        XCTAssertEqual(
            RecapText.accessibilityLabel(for: card, fullRecap: false, photoCount: 0),
            RecapText.title(petName: pet.name)
        )
    }

    // MARK: Selection and family sharing

    @MainActor
    func testInactivePetsAreNeverOfferedAndEveryRoleCanSeeTheRecap() {
        let active = makePet()
        let memorial = Pet(id: UUID(), name: "测试二", species: .cat, profileStatus: .memorial)
        let archived = Pet(id: UUID(), name: "测试三", species: .dog, profileStatus: .archived)
        let store = AppStore(
            selectedPetID: active.id, pets: [active, memorial, archived],
            reminders: [], records: [], hospitals: []
        )
        let family = FamilySharingStore(restoredSharedPets: [])
        let roles: [FamilyAccessRole] = [.owner, .editor, .viewer]
        family.sharedPets = roles.enumerated().map { index, role in
            let sharedID = UUID()
            let shared = Pet(id: sharedID, name: "共享\(index)", species: .cat)
            return FamilySharedPet(
                location: FamilyShareLocation(
                    zoneName: "zone-\(index)", zoneOwnerName: "tester", databaseScope: .shared
                ),
                ownerName: "测试家人",
                role: role,
                payload: FamilyPetSharePayload(
                    exportedAt: day(2026, 12, 1),
                    pet: shared,
                    records: [HealthRecord(
                        id: UUID(), petID: sharedID, kind: .vaccine, title: "x",
                        occurredAt: day(2026, 5, 1), timeZoneIdentifier: "Asia/Shanghai"
                    )],
                    reminders: []
                )
            )
        }
        let pets = store.selectablePets(using: family)
        XCTAssertEqual(pets.map(\.pet.name), [active.name, "共享0", "共享1", "共享2"])
        for selection in pets where selection.isShared {
            let card = RecapCard(summary: RecapSummary(pet: selection.pet, records: selection.records))
            XCTAssertEqual(card.line, .momentsLogged(1))
        }
    }

    // MARK: Dates

    func testWindows() {
        let cases: [(Date, home: Bool, profile: Bool)] = [
            (day(2026, 12, 19, hour: 23), false, false),
            (day(2026, 12, 20, hour: 0), true, true),
            (day(2027, 1, 31, hour: 23), true, true),
            (day(2027, 2, 1, hour: 0), false, true),
            (day(2027, 2, 28, hour: 23), false, true),
            (day(2027, 3, 1, hour: 0), false, false),
            (day(2027, 12, 25), false, false)
        ]
        for (date, home, profile) in cases {
            XCTAssertEqual(RecapWindow.showsHomeCard(on: date, timeZone: shanghai), home, "\(date)")
            XCTAssertEqual(RecapWindow.showsProfileEntry(on: date, timeZone: shanghai), profile, "\(date)")
            XCTAssertFalse(RecapHomeCard.isVisible(on: date, isDismissed: true, timeZone: shanghai))
            XCTAssertEqual(RecapHomeCard.isVisible(on: date, isDismissed: false, timeZone: shanghai), home)
        }
        // The window opens at local midnight.
        let losAngeles = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertFalse(RecapWindow.showsHomeCard(on: day(2026, 12, 20), timeZone: losAngeles))
    }

    // MARK: Copy

    func testWeightTextInKilogramsAndPounds() throws {
        let card = makeCard(makePet(weights: [(day(2026, 1, 5), 4.0), (day(2026, 12, 1), 4.6)]))
        let weight = try XCTUnwrap(card.weight)
        try withUnits(.metric) {
            XCTAssertEqual(RecapText.weightHeadline(for: weight), "4.0 → 4.6 kg")
            XCTAssertEqual(RecapText.weightGainChip(for: weight), "+0.6 kg")
            XCTAssertTrue(try XCTUnwrap(RecapText.line(for: card)).contains("0.6 kg"))
        }
        try withUnits(.us) {
            XCTAssertEqual(RecapText.weightHeadline(for: weight), "8.82 → 10.14 lb")
            XCTAssertEqual(RecapText.weightGainChip(for: weight), "+1.32 lb")
            XCTAssertTrue(try XCTUnwrap(RecapText.line(for: card)).contains("1.32 lb"))
        }
    }

    func testEveryKeyIsLocalizedInBothLanguages() throws {
        var keysByLanguage: [String: Set<String>] = [:]
        for language in ["zh-Hans", "en"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            let keys = try recapKeys(in: bundle)
            XCTAssertGreaterThan(keys.count, 50, language)
            keysByLanguage[language] = keys
            let info = bundle.localizedString(
                forKey: "NSPhotoLibraryAddUsageDescription", value: nil, table: "InfoPlist"
            )
            XCTAssertNotEqual(info, "NSPhotoLibraryAddUsageDescription", language)
        }
        XCTAssertEqual(keysByLanguage["en"], keysByLanguage["zh-Hans"])
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription"))
    }

    /// Reads the compiled tables, so a key missing from one language shows up.
    private func recapKeys(in bundle: Bundle) throws -> Set<String> {
        var keys = Set<String>()
        for type in ["strings", "stringsdict"] {
            guard let url = bundle.url(forResource: "Localizable", withExtension: type) else { continue }
            let table = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            keys.formUnion((table as? [String: Any] ?? [:]).keys.filter { $0.hasPrefix("recap.") })
        }
        return keys
    }

    func testNoTextFallsBackToItsKey() {
        let birthday = day(2020, 1, 1)
        let records = RecordKind.allCases.map { record($0, day(2026, 9, 1), images: 1) }
        let weights = [(day(2026, 9, 5), 4.0), (day(2026, 12, 1), 4.6)]
        let cards = [
            makeCard(makePet(birthday: birthday, weights: weights), records),
            makeCard(makePet(birthday: birthday), records),
            makeCard(makePet(birthday: birthday)),
            makeCard(makePet(birthday: day(2026, 3, 1)))
        ]
        for card in cards {
            let label = RecapText.accessibilityLabel(for: card, fullRecap: true, photoCount: 4)
            XCTAssertFalse(label.contains("recap."), label)
            XCTAssertFalse(label.contains("%"), label)
        }
        for kind in RecapMetricKind.allCases {
            XCTAssertFalse(RecapText.label(for: kind).contains("recap."))
            XCTAssertFalse(RecapText.phrase(for: RecapMetric(kind: kind, value: .count(2))).contains("recap."))
        }
        XCTAssertFalse(RecapText.tileUnit.contains("recap."))
    }

    // MARK: Helpers

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func makePet(
        species: PetSpecies = .cat,
        birthday: Date? = nil,
        profileWeight: Double? = nil,
        weights: [(Date, Double)] = [],
        status: PetProfileStatus? = nil
    ) -> Pet {
        Pet(
            id: petID, name: "测试宠物", species: species, birthday: birthday,
            weightKilograms: profileWeight ?? weights.last?.1,
            weightEntries: weights.isEmpty ? nil : weights.map { WeightEntry(measuredAt: $0.0, kilograms: $0.1) },
            profileStatus: status
        )
    }

    private func record(
        _ kind: RecordKind, _ date: Date, timeZone: String? = "Asia/Shanghai", images: Int = 0
    ) -> HealthRecord {
        HealthRecord(
            id: UUID(), petID: petID, kind: kind, title: "测试", occurredAt: date, timeZoneIdentifier: timeZone,
            attachments: (0 ..< images).map { _ in HealthRecordAttachment(data: Data()) }
        )
    }

    private func makeSummary(_ pet: Pet, _ records: [HealthRecord] = [], rules: RecapRules? = nil) -> RecapSummary {
        RecapSummary(pet: pet, records: records, year: 2026, calendar: calendar, rules: rules)
    }

    private func makeCard(_ pet: Pet, _ records: [HealthRecord] = []) -> RecapCard {
        RecapCard(summary: makeSummary(pet, records))
    }

    private func strings(in value: Any) -> [String] {
        if let string = value as? String { return [string] }
        if value is Date || value is UUID { return [] }
        return Mirror(reflecting: value).children.flatMap { strings(in: $0.value) }
    }

    private func withUnits(_ units: AppUnitSystem, _ body: () throws -> Void) rethrows {
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: AppUnitSystem.storageKey)
        defaults.set(units.rawValue, forKey: AppUnitSystem.storageKey)
        defer { defaults.set(previous, forKey: AppUnitSystem.storageKey) }
        try body()
    }
}
