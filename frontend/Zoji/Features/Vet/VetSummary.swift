import Foundation

/// What a vet needs to know, taken from the owner's records. Costs, everyday
/// moments, attachments, reminders and family details never get in here.
struct VetSummary {
    enum Range: Hashable { case lastYear, all }

    struct Line: Identifiable, Equatable {
        let id: UUID
        let title: String
        var detail: String?
        let notes: String?
        let date: Date
        /// Where it was written down, so the day does not shift on a trip.
        var timeZoneIdentifier: String?

        var day: String {
            var style = Date.FormatStyle(date: .long, time: .omitted).locale(L10n.locale)
            if let timeZoneIdentifier, let timeZone = TimeZone(identifier: timeZoneIdentifier) {
                style.timeZone = timeZone
            }
            return date.formatted(style)
        }
    }

    struct Section: Identifiable, Equatable {
        enum Kind: CaseIterable { case vaccines, deworming, weight, observations, visits, other }

        let kind: Kind
        let lines: [Line]
        var id: Kind { kind }
    }

    static let maximumYearlyWeights = 12

    let pet: Pet
    let range: Range
    let createdAt: Date
    /// Newest first. For a year of frequent weighing only the latest are listed.
    let weights: [WeightEntry]
    /// Every weighing in the range, oldest first, so the curve hides nothing.
    let weightCurve: [WeightEntry]
    let sections: [Section]

    init(
        pet: Pet, records: [HealthRecord], range: Range = .lastYear, includesNotes: Bool = false,
        now: Date = Date(), calendar: Calendar = .current
    ) {
        self.pet = pet
        self.range = range
        createdAt = now
        let today = calendar.startOfDay(for: now)
        let yearAgo = calendar.date(byAdding: .month, value: -12, to: today) ?? .distantPast
        let monthAgo = calendar.date(byAdding: .day, value: -30, to: today) ?? .distantPast
        let start = range == .all ? Date.distantPast : yearAgo

        let measured = pet.sortedWeightEntries.reversed().filter { $0.measuredAt >= start }
        weightCurve = measured.reversed()
        weights = range == .all ? Array(measured) : Array(measured.prefix(Self.maximumYearlyWeights))

        /// By the day it is shown with, which was written down in its own zone.
        func isInRange(_ record: HealthRecord, since start: Date) -> Bool {
            guard record.occurredAt <= now else { return false }
            guard start > .distantPast, let zone = record.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) else {
                return record.occurredAt >= start
            }
            var there = calendar
            there.timeZone = zone
            let day = calendar.dateComponents([.year, .month, .day], from: start)
            return record.occurredAt >= (there.date(from: day) ?? start)
        }

        func lines(_ kinds: Set<RecordKind>, since start: Date) -> [Line] {
            records
                .filter { kinds.contains($0.kind) && isInRange($0, since: start) }
                .sorted { $0.occurredAt > $1.occurredAt }
                .map { record in
                    Line(
                        id: record.id, title: L10n.dynamic(record.title), detail: record.providerName,
                        notes: includesNotes && !record.hasGeneratedNotes ? record.notes : nil, date: record.occurredAt,
                        timeZoneIdentifier: record.timeZoneIdentifier
                    )
                }
        }
        // Every vaccination counts, however long ago it was.
        let vaccines = Section(kind: .vaccines, lines: lines([.vaccine], since: .distantPast))
        let deworming = Section(kind: .deworming, lines: lines([.internalDeworming, .externalDeworming], since: start))
        let weight = Section(kind: .weight, lines: weights.map {
            Line(
                id: $0.id, title: RegionalFormat.massString(fromKilograms: $0.kilograms, species: pet.species),
                detail: nil, notes: nil, date: $0.measuredAt
            )
        })
        let visits = Section(kind: .visits, lines: lines([.medicalVisit, .medication], since: start))
        // Listed only when there is something: a vet must know of it either way.
        // Of something ticked off again and again only the latest time is.
        let ticked = Set(records.filter { $0.kind == .custom && $0.isUntouchedReminderCompletion }.map(\.id))
        let custom = lines([.custom], since: start)
        let counts = Dictionary(grouping: custom.filter { ticked.contains($0.id) }, by: \.title).mapValues(\.count)
        var listed: Set<String> = []
        let other = Section(kind: .other, lines: custom.compactMap { line in
            guard ticked.contains(line.id) else { return line }
            guard listed.insert(line.title).inserted else { return nil }
            var line = line
            if let count = counts[line.title], count > 1 {
                line.detail = String(localized: "共 \(count) 次，最近一次", locale: L10n.locale)
            }
            return line
        })
        let others = other.lines.isEmpty ? [] : [other]
        let observations = Section(kind: .observations, lines: lines(
            [.molting, .wellnessObservation, .droppingsObservation, .birdBath],
            since: range == .all ? .distantPast : monthAgo
        ))
        if pet.species == .bird {
            // Birds have neither by default, but what was recorded is not hidden.
            sections = [vaccines, deworming].filter { !$0.lines.isEmpty } + [weight, observations, visits] + others
        } else {
            // Noted while the pet was still filed as a bird.
            sections = [vaccines, deworming, weight]
                + (observations.lines.isEmpty ? [] : [observations]) + [visits] + others
        }
    }

    func title(of kind: Section.Kind) -> String {
        switch kind {
        case .vaccines: L10n.string("vet.vaccines")
        case .deworming: L10n.string("驱虫")
        case .weight: L10n.string("体重")
        case .observations: range == .all ? L10n.string("日常观察") : L10n.string("日常观察（近 30 天）")
        case .visits: L10n.string("就诊与用药")
        case .other: L10n.string("其他健康记录")
        }
    }

    /// "猫 · 橘猫 · 妹妹 · 3 岁 · 4.6 kg"
    var identity: String {
        [
            pet.species.displayName,
            pet.localizedBreed,
            pet.sex.flatMap { $0 == .unknown ? nil : $0.displayName },
            pet.birthday.map { PetIdentityHeader.age(from: $0, now: createdAt) },
            pet.weightKilograms.map { RegionalFormat.massString(fromKilograms: $0, species: pet.species) }
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .map(\.unbroken)
        .joined(separator: "\u{00A0}· ")
    }

    var footer: String {
        String(
            localized: "由主人在爪记里的记录生成，仅供参考 · \(L10n.date(createdAt, dateStyle: .long, timeStyle: .omitted))",
            locale: L10n.locale
        )
    }

    var showsWeightCurve: Bool { weightCurve.count >= 3 }

    /// Says so when the list is shorter than the curve.
    var weightNote: String? {
        guard weightCurve.count > weights.count else { return nil }
        return String(
            localized: "一共称了 \(weightCurve.count) 次，下面是最近 \(weights.count) 次", locale: L10n.locale
        )
    }
}
