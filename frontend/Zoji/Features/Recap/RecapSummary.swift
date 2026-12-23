import Foundation

enum RecapAge: Hashable, Sendable {
    case years(Int)
    case months(Int)
}

struct RecapWeightPoint: Hashable, Sendable {
    let date: Date
    let kilograms: Double
}

/// Points at an image attached to a life record. It carries identifiers only;
/// titles, notes and file names never leave the record.
struct RecapPhotoReference: Hashable, Sendable {
    let recordID: UUID
    let attachmentID: UUID
    let date: Date
    let month: Int
}

/// Every figure the recap can draw on, computed from plain values with no side
/// effects. Records are placed in a year by the time zone they were entered in;
/// weights and birthdays use the supplied calendar.
struct RecapSummary: Hashable, Sendable {
    let petName: String
    let species: PetSpecies
    let isMemorial: Bool
    let rules: RecapRules
    let wasBornInYear: Bool
    /// Age on the last day of the year. `nil` without a birthday, before birth,
    /// or in the first month of life.
    let age: RecapAge?
    let counts: [RecapMetricKind: Int]
    let entryCount: Int
    let recordDayCount: Int
    let hasDailyRecords: Bool
    let weights: [RecapWeightPoint]
    let latestWeightKilograms: Double?
    let firstMonth: Int?
    /// Images from this year's life records, oldest first.
    let photos: [RecapPhotoReference]
    /// Images from life records up to the end of the year, oldest first. An
    /// older photo of the pet is still a better cover than its avatar.
    let coverPhotos: [RecapPhotoReference]

    init(
        pet: Pet,
        records allRecords: [HealthRecord],
        year: Int = RecapYear.current,
        calendar: Calendar = .recap(),
        rules: RecapRules? = nil
    ) {
        let rules = rules ?? .standard(for: pet.species)
        // The store has no unique constraint, so a restore on two devices can
        // leave the same record twice.
        var seenIDs = Set<UUID>()
        let recordsSoFar = allRecords
            .filter { $0.petID == pet.id && $0.occurrenceYear(fallbackCalendar: calendar) <= year }
            .filter { seenIDs.insert($0.id).inserted }
            .sorted { $0.occurredAt < $1.occurredAt }
        let records = recordsSoFar.filter { $0.occurrenceYear(fallbackCalendar: calendar) == year }

        petName = pet.name
        species = pet.species
        isMemorial = pet.resolvedProfileStatus == .memorial
        self.rules = rules

        wasBornInYear = pet.birthday.map { calendar.component(.year, from: $0) == year } ?? false
        age = pet.birthday.flatMap { Self.age(bornOn: $0, atEndOf: year, calendar: calendar) }

        counts = RecapMetricKind.allCases.reduce(into: [:]) { counts, metric in
            let count = records.count { metric.recordKinds.contains($0.kind) }
            if count > 0 { counts[metric] = count }
        }
        entryCount = records.count { !rules.dailyKinds.contains($0.kind) }
        hasDailyRecords = records.contains { rules.dailyKinds.contains($0.kind) }
        recordDayCount = Set(records.map { Self.day(of: $0, calendar: calendar) }).count

        var seenWeightIDs = Set<UUID>()
        let entries = pet.sortedWeightEntries.filter { seenWeightIDs.insert($0.id).inserted }
        weights = entries
            .filter { calendar.component(.year, from: $0.measuredAt) == year && $0.kilograms > 0 }
            .map { RecapWeightPoint(date: $0.measuredAt, kilograms: $0.kilograms) }
        latestWeightKilograms = Self.latestWeight(of: pet, entries: entries, year: year, calendar: calendar)

        firstMonth = (
            records.map { Self.day(of: $0, calendar: calendar).month ?? 1 }
                + weights.map { calendar.component(.month, from: $0.date) }
        ).min()

        coverPhotos = Self.photos(in: recordsSoFar, calendar: calendar)
        let recordIDs = Set(records.map(\.id))
        photos = coverPhotos.filter { recordIDs.contains($0.recordID) }
    }

    private static func photos(in records: [HealthRecord], calendar: Calendar) -> [RecapPhotoReference] {
        var seenIDs = Set<UUID>()
        return records.filter { $0.kind == .life }.flatMap { record in
            record.attachments.filter {
                $0.kind == .image && seenIDs.insert($0.id).inserted
            }.map { attachment in
                RecapPhotoReference(
                    recordID: record.id,
                    attachmentID: attachment.id,
                    date: record.occurredAt,
                    month: day(of: record, calendar: calendar).month ?? 1
                )
            }
        }
    }

    private static func age(bornOn birthday: Date, atEndOf year: Int, calendar: Calendar) -> RecapAge? {
        guard let lastDay = calendar.date(from: DateComponents(year: year, month: 12, day: 31)) else { return nil }
        let components = calendar.dateComponents(
            [.year, .month],
            from: calendar.startOfDay(for: birthday),
            to: lastDay
        )
        if let years = components.year, years > 0 { return .years(years) }
        if let months = components.month, months > 0 { return .months(months) }
        return nil
    }

    private static func day(of record: HealthRecord, calendar: Calendar) -> DateComponents {
        var calendar = calendar
        if let timeZone = record.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) {
            calendar.timeZone = timeZone
        }
        return calendar.dateComponents([.year, .month, .day], from: record.occurredAt)
    }

    /// The last weight known by the end of the year. Opening the recap in
    /// January must not put a new-year weight on last year's image.
    private static func latestWeight(
        of pet: Pet,
        entries: [WeightEntry],
        year: Int,
        calendar: Calendar
    ) -> Double? {
        let weight = entries.isEmpty
            ? pet.weightKilograms
            : entries.last { calendar.component(.year, from: $0.measuredAt) <= year }?.kilograms
        return weight.flatMap { $0 > 0 ? $0 : nil }
    }
}

/// Chooses which life photos appear, given that the cover already uses one.
enum RecapPhotoPlan {
    static let gridCount = 4

    /// Newest first, so an unreadable image can fall through to the next one.
    static func coverCandidates(from photos: [RecapPhotoReference]) -> [RecapPhotoReference] {
        photos.reversed()
    }

    /// Up to four photos spread over as many months as possible, oldest first.
    /// The cover photo is only repeated when it is the only one.
    static func grid(from photos: [RecapPhotoReference], excluding coverID: UUID?) -> [RecapPhotoReference] {
        let others = photos.filter { $0.attachmentID != coverID }
        let candidates = others.isEmpty ? photos : others
        let months = Dictionary(grouping: candidates, by: \.month)
        let orderedMonths = months.keys.sorted()

        var picked: [RecapPhotoReference] = []
        if orderedMonths.count >= gridCount {
            let step = Double(orderedMonths.count - 1) / Double(gridCount - 1)
            picked = (0 ..< gridCount).compactMap { index in
                months[orderedMonths[Int((Double(index) * step).rounded())]]?.first
            }
        } else {
            var round = 0
            while picked.count < min(gridCount, candidates.count) {
                for month in orderedMonths where picked.count < gridCount {
                    if let photos = months[month], photos.indices.contains(round) {
                        picked.append(photos[round])
                    }
                }
                round += 1
            }
        }
        let pickedIDs = Set(picked.map(\.attachmentID))
        return candidates.filter { pickedIDs.contains($0.attachmentID) }
    }
}
