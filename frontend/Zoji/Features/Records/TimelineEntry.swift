import SwiftUI

/// A line of the timeline. Feeding, water and the like are ticked off every
/// day, so a day of them takes one line instead of burying everything else.
/// The records themselves are untouched.
enum TimelineEntry: Identifiable {
    case record(HealthRecord)
    case dailyCare(day: Date, records: [HealthRecord])

    var id: String {
        switch self {
        case .record(let record): record.id.uuidString
        case .dailyCare(let day, _): "daily-\(day.timeIntervalSinceReferenceDate)"
        }
    }

    var date: Date {
        switch self {
        case .record(let record): record.occurredAt
        case .dailyCare(let day, let records): records.first?.occurredAt ?? day
        }
    }

    /// Newest first. Only untouched records written by a reminder are folded:
    /// anything with a note, a photo or a cost stays on its own.
    static func entries(for records: [HealthRecord], calendar: Calendar = .current) -> [Self] {
        let sorted = records.sorted { $0.occurredAt > $1.occurredAt }
        let daily = Dictionary(grouping: sorted.filter { $0.kind.isBirdCare && $0.isUntouchedReminderCompletion }) {
            calendar.startOfDay(for: $0.occurredAt)
        }
        .filter { $0.value.count > 1 }
        let folded = Set(daily.values.joined().map(\.id))
        return (sorted.filter { !folded.contains($0.id) }.map(Self.record)
            + daily.map { Self.dailyCare(day: $0.key, records: $0.value) })
            .sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }
}

struct TimelineMonth: Identifiable {
    let month: Date
    let entries: [TimelineEntry]
    var id: Date { month }

    static func months(for entries: [TimelineEntry], calendar: Calendar = .current) -> [Self] {
        Dictionary(grouping: entries) { entry in
            calendar.dateInterval(of: .month, for: entry.date)?.start ?? calendar.startOfDay(for: entry.date)
        }
        .map { Self(month: $0.key, entries: $0.value) }
        .sorted { $0.month > $1.month }
    }
}

struct DailyCareRow: View {
    let day: Date
    let records: [HealthRecord]
    var isExpanded: Bool?

    var body: some View {
        TimelineRowLayout(
            date: day,
            symbol: "checklist",
            title: L10n.string("日常照护"),
            detail: summary,
            trailing: String(localized: "\(records.count) 次", locale: L10n.locale),
            isExpanded: isExpanded
        )
    }

    private var summary: String {
        var names: [String] = []
        // Always in the same order, whichever was ticked off first.
        let order = RecordKind.birdCareCases
        for record in records.sorted(by: {
            (order.firstIndex(of: $0.kind) ?? order.count, $0.occurredAt)
                < (order.firstIndex(of: $1.kind) ?? order.count, $1.occurredAt)
        }) {
            let name = L10n.dynamic(record.title)
            if !names.contains(name) { names.append(name) }
        }
        return names.joined(separator: L10n.usesEnglish ? ", " : "、")
    }
}

/// Date, symbol, title and one trailing value.
struct TimelineRowLayout: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let date: Date
    let symbol: String
    let title: String
    let detail: String?
    let trailing: String?
    var isExpanded: Bool?

    var body: some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        HStack(alignment: isLarge ? .top : .center, spacing: 12) {
            VStack(spacing: 1) {
                Text(date.formatted(.dateTime.day().locale(L10n.locale)).filter(\.isNumber))
                    .font(.system(.title3, design: .rounded, weight: .heavy))
                Text(date.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryText)
            }
            .lineLimit(1)
            .frame(minWidth: 34)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.date(date, dateStyle: .long, timeStyle: .omitted))
            if !isLarge {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accentText)
                    .frame(width: 40, height: 40)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(isLarge ? nil : 2)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(theme.secondaryText).lineLimit(isLarge ? nil : 1)
                }
                if isLarge { trailingText }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isLarge { trailingText }
            if let isExpanded {
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 62)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var trailingText: some View {
        if let trailing {
            Text(trailing).font(.subheadline).foregroundStyle(theme.secondaryText).lineLimit(1).fixedSize()
        }
    }
}
