import Foundation

/// The year this recap covers. Every label that spells out the year lives in
/// the string catalog under the `recap.` prefix.
enum RecapYear {
    static let current = 2026
}

/// A figure that can appear on the recap image.
enum RecapMetricKind: String, CaseIterable, Hashable, Sendable {
    case vaccine
    case deworming
    case grooming
    case vetVisit
    case recordDays
    case entries
    case weight
    case age

    /// Record kinds counted by this figure. Empty for derived figures.
    var recordKinds: Set<RecordKind> {
        switch self {
        case .vaccine: [.vaccine]
        case .deworming: [.internalDeworming, .externalDeworming]
        case .grooming: [.bathGrooming]
        case .vetVisit: [.medicalVisit]
        case .recordDays, .entries, .weight, .age: []
        }
    }
}

/// Everything that differs between species, kept as data so a new species is a
/// new row in this table rather than new branches elsewhere.
struct RecapRules: Hashable, Sendable {
    /// The cover shows the first three non-zero figures in this order.
    var metricOrder: [RecapMetricKind]
    /// The full recap shows the first four non-zero figures in this order.
    var tileOrder: [RecapMetricKind]
    /// Whether gaining weight may be used as the headline sentence.
    var celebratesGrowth: Bool
    /// Whether the headline counts days rather than entries.
    var leadsWithRecordDays: Bool
    /// Smallest weight difference the app displays for this species.
    var weightStepKilograms: Double
    /// Kinds that are typically logged every day. They count toward the number
    /// of days logged and never toward the number of entries.
    var dailyKinds: Set<RecordKind>

    static func standard(for species: PetSpecies) -> RecapRules {
        RecapRules(
            metricOrder: [.vaccine, .deworming, .grooming, .vetVisit, .recordDays, .entries, .weight, .age],
            tileOrder: [.vaccine, .deworming, .grooming, .vetVisit],
            celebratesGrowth: species == .cat || species == .dog,
            leadsWithRecordDays: false,
            weightStepKilograms: 0.1,
            dailyKinds: dailyKinds
        )
    }

    /// No kind that ships today is logged daily. Bird care kinds (feeding and
    /// water changes) belong here once the bird release is merged.
    static let dailyKinds: Set<RecordKind> = []
}

extension Pet {
    /// A pet born after the year has no part in it.
    func isEligibleForRecap(year: Int = RecapYear.current, calendar: Calendar = .recap()) -> Bool {
        birthday.map { calendar.component(.year, from: $0) <= year } ?? true
    }
}

/// When the recap is offered. Always evaluated in the Gregorian calendar so a
/// device set to the Buddhist or Japanese calendar gets the same dates.
enum RecapWindow {
    static func showsHomeCard(on date: Date, timeZone: TimeZone = .current) -> Bool {
        contains(date, untilMonth: 2, timeZone: timeZone)
    }

    static func showsProfileEntry(on date: Date, timeZone: TimeZone = .current) -> Bool {
        contains(date, untilMonth: 3, timeZone: timeZone)
    }

    private static func contains(_ date: Date, untilMonth month: Int, timeZone: TimeZone) -> Bool {
        let calendar = Calendar.recap(timeZone: timeZone)
        guard let start = calendar.date(from: DateComponents(year: RecapYear.current, month: 12, day: 20)),
              let end = calendar.date(from: DateComponents(year: RecapYear.current + 1, month: month, day: 1)) else {
            return false
        }
        return date >= start && date < end
    }
}

extension Calendar {
    static func recap(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}
