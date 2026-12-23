import Foundation

enum RecapLine: Hashable, Sendable {
    case bornThisYear
    case hatchedThisYear
    case gained(fromKilograms: Double, toKilograms: Double)
    case daysLogged(Int)
    case momentsLogged(Int)
    case turned(years: Int)
    case gladYouAreHere

    /// The figure this sentence already tells, so it is not shown twice.
    var metricKind: RecapMetricKind? {
        switch self {
        case .turned: .age
        case .gained: .weight
        case .daysLogged: .recordDays
        case .momentsLogged: .entries
        // "Born this year" does not say how old, so the months may follow.
        case .bornThisYear, .hatchedThisYear, .gladYouAreHere: nil
        }
    }
}

enum RecapMetricValue: Hashable, Sendable {
    case count(Int)
    case weight(kilograms: Double, species: PetSpecies)
    case age(RecapAge)
}

struct RecapMetric: Hashable, Sendable {
    let kind: RecapMetricKind
    let value: RecapMetricValue
}

enum RecapPeriod: Hashable, Sendable {
    case fullYear
    case since(month: Int)
}

struct RecapWeightSection: Hashable, Sendable {
    /// Decides the unit: birds are weighed in grams.
    let species: PetSpecies
    let points: [RecapWeightPoint]
    /// Set when the year's change is large enough to be worth showing.
    let hasNotableChange: Bool
    /// Only growing cats and dogs get the "+0.6 kg" chip. Losing weight may
    /// mean illness, so it is stated without comment.
    let highlightsGain: Bool
}

/// What is drawn on the shared image.
///
/// The pet's name is the only free text here. Titles, notes, clinics and costs
/// have no field to travel in, so they cannot reach an image by accident.
struct RecapCard: Hashable, Sendable {
    static let maximumMetrics = 3
    static let maximumTiles = 4

    let petName: String
    /// Photo, name and year only.
    let isMemorial: Bool
    let line: RecapLine?
    /// A lone figure is appended to the sentence instead of forming a row.
    let inlineMetric: RecapMetric?
    let metrics: [RecapMetric]
    let period: RecapPeriod?
    let tiles: [RecapMetric]
    let weight: RecapWeightSection?
    let offersFullRecap: Bool

    init(summary: RecapSummary) {
        petName = summary.petName
        isMemorial = summary.isMemorial
        guard !summary.isMemorial else {
            line = nil
            inlineMetric = nil
            metrics = []
            period = nil
            tiles = []
            weight = nil
            offersFullRecap = false
            return
        }

        let line = Self.line(for: summary)
        func figures(_ order: [RecapMetricKind]) -> [RecapMetric] {
            order.filter { $0 != line.metricKind }.compactMap { Self.metric($0, in: summary) }
        }
        let available = figures(summary.rules.metricOrder).prefix(Self.maximumMetrics)

        self.line = line
        let lone = available.count == 1 ? available.first : nil
        // "1 day logged, 1 entry" would say the same thing twice.
        let repeatsDays = line == .daysLogged(summary.entryCount) && lone?.kind == .entries
        inlineMetric = repeatsDays ? nil : lone
        metrics = available.count > 1 ? Array(available) : []
        period = summary.firstMonth.map { $0 == 1 ? .fullYear : .since(month: $0) }
        let tiles = figures(summary.rules.tileOrder).prefix(Self.maximumTiles)
        // "What we did" needs something that was done, not just totals.
        self.tiles = tiles.contains { !$0.kind.recordKinds.isEmpty } ? Array(tiles) : []
        weight = Self.weightSection(for: summary)
        offersFullRecap = [!self.tiles.isEmpty, weight != nil, !summary.photos.isEmpty].count { $0 } >= 2
    }

    private static func line(for summary: RecapSummary) -> RecapLine {
        if summary.wasBornInYear { return summary.rules.hatches ? .hatchedThisYear : .bornThisYear }
        if summary.rules.celebratesGrowth,
           let first = summary.weights.first?.kilograms,
           let last = summary.weights.last?.kilograms,
           milligrams(last) - milligrams(first) >= 100_000 {
            return .gained(fromKilograms: first, toKilograms: last)
        }
        if summary.rules.leadsWithRecordDays {
            if summary.recordDayCount > 0 { return .daysLogged(summary.recordDayCount) }
        } else if summary.entryCount > 0 {
            return .momentsLogged(summary.entryCount)
        }
        if case .years(let years) = summary.age { return .turned(years: years) }
        return .gladYouAreHere
    }

    private static func metric(_ kind: RecapMetricKind, in summary: RecapSummary) -> RecapMetric? {
        let value: RecapMetricValue? = switch kind {
        case .vaccine, .deworming, .grooming, .vetVisit, .molting, .birdBath:
            summary.counts[kind].map { .count($0) }
        case .recordDays:
            summary.recordDayCount > 0 && (summary.hasDailyRecords || summary.rules.leadsWithRecordDays)
                ? .count(summary.recordDayCount) : nil
        case .entries:
            summary.entryCount > 0 ? .count(summary.entryCount) : nil
        case .weight:
            summary.latestWeightKilograms.map { .weight(kilograms: $0, species: summary.species) }
        case .age:
            summary.age.map { .age($0) }
        }
        return value.map { RecapMetric(kind: kind, value: $0) }
    }

    private static func weightSection(for summary: RecapSummary) -> RecapWeightSection? {
        guard summary.weights.count >= 2,
              let first = summary.weights.first?.kilograms,
              let last = summary.weights.last?.kilograms else { return nil }
        let change = milligrams(last) - milligrams(first)
        let isNotable = abs(change) >= milligrams(summary.rules.weightStepKilograms)
            && Double(abs(change)) >= Double(milligrams(first)) * 0.05
        return RecapWeightSection(
            species: summary.species,
            points: summary.weights,
            hasNotableChange: isNotable,
            highlightsGain: isNotable && change > 0 && summary.rules.celebratesGrowth
        )
    }

    /// Compares whole milligrams so 4.7 − 4.6 reliably equals 0.1, while a
    /// bird's 48.6 g keeps its decimal.
    private static func milligrams(_ kilograms: Double) -> Int {
        Int((kilograms * 1_000_000).rounded())
    }
}
