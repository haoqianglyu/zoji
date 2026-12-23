import SwiftUI

struct HealthRecordTimelineRow: View {
    let record: HealthRecord

    var body: some View {
        TimelineRowLayout(
            date: record.occurredAt,
            symbol: QuickLogKind.record(record.kind).symbol,
            title: localizedTitle,
            detail: secondaryText,
            trailing: record.costCents.map {
                RegionalFormat.shortCurrencyString(minorUnits: $0, code: record.resolvedCurrencyCode)
            }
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
