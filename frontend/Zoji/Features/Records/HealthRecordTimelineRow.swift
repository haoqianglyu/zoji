import SwiftUI

struct HealthRecordTimelineRow: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let record: HealthRecord

    var body: some View {
        Group {
            if dynamicTypeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 13) {
                        dateColumn
                        kindIcon
                        titleColumn
                        Spacer(minLength: 0)
                    }
                    costLabel
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            } else {
                HStack(spacing: 13) {
                    dateColumn
                    kindIcon
                    titleColumn
                    Spacer(minLength: 4)
                    costLabel
                }
            }
        }
        .padding(.vertical, 5)
    }

    private var dateColumn: some View {
        VStack(spacing: 3) {
            Text(dayText)
                .font(.title3.bold().monospacedDigit())
                .lineLimit(1)
            Text(weekdayText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(minWidth: 46, alignment: .center)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.date(record.occurredAt, dateStyle: .long, timeStyle: .omitted))
    }

    private var kindIcon: some View {
        Image(systemName: record.kind.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.accent)
            .frame(width: 38, height: 38)
            .background(theme.accentSoft, in: Circle())
    }

    private var titleColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(localizedTitle)
                .font(.headline)
                .lineLimit(dynamicTypeSize >= .xxLarge ? 2 : 1)
                .fixedSize(horizontal: false, vertical: true)
            if let secondaryText {
                Text(secondaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var costLabel: some View {
        if let cost = record.costCents {
            Text(RegionalFormat.currencyString(minorUnits: cost, code: record.resolvedCurrencyCode))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private var dayText: String {
        String(Calendar.current.component(.day, from: record.occurredAt))
    }

    private var weekdayText: String {
        record.occurredAt.formatted(
            .dateTime
                .weekday(.abbreviated)
                .locale(L10n.locale)
        )
    }

    private var localizedTitle: String {
        L10n.dynamic(record.title)
    }

    private var secondaryText: String? {
        if let providerName = record.providerName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !providerName.isEmpty {
            return providerName
        }

        let normalizedTitle = localizedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultTitles = [record.kind.defaultTitle, record.kind.displayName]
        return defaultTitles.contains(normalizedTitle) ? nil : record.kind.displayName
    }
}

struct HealthRecordMonthSection: Identifiable {
    let month: Date
    let records: [HealthRecord]
    var id: Date { month }
}
