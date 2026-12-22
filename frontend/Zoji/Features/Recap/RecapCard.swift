import Foundation

enum RecapLine: Hashable, Sendable {
    case bornThisYear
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
        case .bornThisYear, .gladYouAreHere: nil
        }
    }
}

enum RecapMetricValue: Hashable, Sendable {
    case count(Int)
    case weight(kilograms: Double)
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
        let available = summary.rules.metricOrder
            .filter { $0 != line.metricKind }
            .compactMap { Self.metric($0, in: summary) }
            .prefix(Self.maximumMetrics)

        self.line = line
        inlineMetric = available.count == 1 ? available.first : nil
        metrics = available.count > 1 ? Array(available) : []
        period = summary.firstMonth.map { $0 == 1 ? .fullYear : .since(month: $0) }
        tiles = Array(
            summary.rules.tileOrder.compactMap { Self.metric($0, in: summary) }.prefix(Self.maximumTiles)
        )
        weight = Self.weightSection(for: summary)
        offersFullRecap = [!tiles.isEmpty, weight != nil, !summary.photos.isEmpty].count { $0 } >= 2
    }

    private static func line(for summary: RecapSummary) -> RecapLine {
        if summary.wasBornInYear { return .bornThisYear }
        if summary.rules.celebratesGrowth,
           let first = summary.weights.first?.kilograms,
           let last = summary.weights.last?.kilograms,
           grams(last) - grams(first) >= 100 {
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
        case .vaccine, .deworming, .grooming, .vetVisit:
            summary.counts[kind].map { .count($0) }
        case .recordDays:
            summary.recordDayCount > 0 && (summary.hasDailyRecords || summary.rules.leadsWithRecordDays)
                ? .count(summary.recordDayCount) : nil
        case .entries:
            summary.entryCount > 0 ? .count(summary.entryCount) : nil
        case .weight:
            summary.latestWeightKilograms.map { .weight(kilograms: $0) }
        case .age:
            summary.age.map { .age($0) }
        }
        return value.map { RecapMetric(kind: kind, value: $0) }
    }

    private static func weightSection(for summary: RecapSummary) -> RecapWeightSection? {
        guard summary.weights.count >= 2,
              let first = summary.weights.first?.kilograms,
              let last = summary.weights.last?.kilograms else { return nil }
        let change = grams(last) - grams(first)
        let isNotable = abs(change) >= grams(summary.rules.weightStepKilograms)
            && Double(abs(change)) >= Double(grams(first)) * 0.05
        return RecapWeightSection(
            points: summary.weights,
            hasNotableChange: isNotable,
            highlightsGain: isNotable && change > 0 && summary.rules.celebratesGrowth
        )
    }

    /// Compares weights in whole grams so 4.7 − 4.6 reliably equals 0.1.
    private static func grams(_ kilograms: Double) -> Int {
        Int((kilograms * 1_000).rounded())
    }
}
