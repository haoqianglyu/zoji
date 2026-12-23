import SwiftUI

struct AnnualExpenseSummary: Sendable {
    struct KindAmount: Identifiable, Sendable {
        let kind: RecordKind
        let minorUnits: Int
        var id: RecordKind { kind }
    }

    struct CurrencyGroup: Identifiable, Sendable {
        let code: String
        let totalMinorUnits: Int
        let kindAmounts: [KindAmount]
        var id: String { code }
    }

    let year: Int
    let recordCount: Int
    let currencyGroups: [CurrencyGroup]

    init?(records: [HealthRecord], year: Int, calendar: Calendar = .autoupdatingCurrent) {
        let paidRecords = records.filter {
            $0.occurrenceYear(fallbackCalendar: calendar) == year && ($0.costCents ?? 0) > 0
        }
        guard !paidRecords.isEmpty else { return nil }

        let groupedByCurrency = Dictionary(grouping: paidRecords, by: \.resolvedCurrencyCode)
        let currencyGroups = groupedByCurrency.map { code, currencyRecords in
            let total = currencyRecords.reduce(0) { $0 + ($1.costCents ?? 0) }
            let byKind = Dictionary(grouping: currencyRecords, by: \.kind)
            let kindAmounts = byKind.map { kind, kindRecords in
                KindAmount(
                    kind: kind,
                    minorUnits: kindRecords.reduce(0) { $0 + ($1.costCents ?? 0) }
                )
            }
            .sorted {
                if $0.minorUnits == $1.minorUnits {
                    return $0.kind.displayName < $1.kind.displayName
                }
                return $0.minorUnits > $1.minorUnits
            }
            return CurrencyGroup(code: code, totalMinorUnits: total, kindAmounts: kindAmounts)
        }
        .sorted { $0.code < $1.code }

        self.year = year
        self.recordCount = paidRecords.count
        self.currencyGroups = currencyGroups
    }
}

/// What was spent on the pet in one year, by kind. Currencies are never mixed.
struct CostSections: View {
    @Environment(\.appColorTheme) private var theme
    let records: [HealthRecord]
    @Binding var selectedYear: Int?

    private var years: [Int] {
        Set(records.filter { ($0.costCents ?? 0) > 0 }.map { $0.occurrenceYear() }).sorted(by: >)
    }

    var body: some View {
        let years = years
        let year = selectedYear.flatMap { years.contains($0) ? $0 : nil }
            ?? years.first ?? Calendar.autoupdatingCurrent.component(.year, from: Date())
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(String(year)) 年花费")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.secondaryText)
                    Spacer()
                    if years.count > 1 {
                        Picker("统计年份", selection: Binding(get: { year }, set: { selectedYear = $0 })) {
                            ForEach(years, id: \.self) { Text(verbatim: String($0)).tag($0) }
                        }
                        .labelsHidden()
                    }
                }
                if let summary = AnnualExpenseSummary(records: records, year: year) {
                    ForEach(summary.currencyGroups) { group in
                        CurrencyCosts(group: group)
                    }
                    notes(summary)
                } else {
                    Text("还没有花费").font(.headline)
                    Text("记一笔时填上费用，这里会按年份和类型汇总。")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .padding(.vertical, 8)
        }
        .listRowBackground(theme.surface)
    }

    @ViewBuilder
    private func notes(_ summary: AnnualExpenseSummary) -> some View {
        let lines = [
            summary.currencyGroups.count > 1 ? L10n.string("不同币种分别统计，不进行汇率换算。") : nil,
            summary.currencyGroups.contains { $0.code == "XXX" } ? L10n.string("部分记录的币种未知，已单独列出。") : nil
        ].compactMap { $0 }
        if !lines.isEmpty {
            Text(lines.joined(separator: "\n")).font(.caption).foregroundStyle(theme.secondaryText)
        }
    }
}

private struct CurrencyCosts: View {
    @Environment(\.appColorTheme) private var theme
    let group: AnnualExpenseSummary.CurrencyGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(RegionalFormat.shortCurrencyString(minorUnits: group.totalMinorUnits, code: group.code))
                .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                .minimumScaleFactor(0.6)
            ForEach(group.kindAmounts) { item in
                VStack(spacing: 6) {
                    HStack {
                        Text(item.kind.displayName)
                        Spacer(minLength: 8)
                        Text(RegionalFormat.shortCurrencyString(minorUnits: item.minorUnits, code: group.code))
                            .fontWeight(.bold)
                    }
                    .font(.subheadline)
                    GeometryReader { proxy in
                        Capsule().fill(theme.surfaceMuted)
                        Capsule().fill(theme.accentFill)
                            .frame(width: proxy.size.width * CGFloat(item.minorUnits) / CGFloat(max(group.totalMinorUnits, 1)))
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
