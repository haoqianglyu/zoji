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

struct AnnualExpenseSummaryCard: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let summary: AnnualExpenseSummary
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: isExpanded ? 14 : 0) {
            Button {
                withAnimation(.snappy(duration: 0.28)) {
                    isExpanded.toggle()
                }
            } label: {
                expenseHeader
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)

            if isExpanded {
                Divider()

                ForEach(summary.currencyGroups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        if summary.currencyGroups.count > 1 {
                            Text(RegionalFormat.currencyString(minorUnits: group.totalMinorUnits, code: group.code))
                                .font(.subheadline.bold())
                                .foregroundStyle(theme.accentDeep)
                        }

                        ForEach(group.kindAmounts) { item in
                            VStack(spacing: 5) {
                                HStack {
                                    Label(item.kind.displayName, systemImage: item.kind.symbol)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(RegionalFormat.currencyString(minorUnits: item.minorUnits, code: group.code))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .font(.caption)

                                ProgressView(
                                    value: Double(item.minorUnits),
                                    total: Double(max(group.totalMinorUnits, 1))
                                )
                                .tint(theme.accent)
                            }
                        }
                    }

                    if group.id != summary.currencyGroups.last?.id {
                        Divider()
                    }
                }

                Text("不同币种分别统计，不进行汇率换算。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                if summary.currencyGroups.contains(where: { $0.code == "XXX" }) {
                    Text("部分记录的币种未知，已单独列出且未并入人民币。")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var expenseHeader: some View {
        if dynamicTypeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    expenseIcon
                    expenseIdentity
                    Spacer(minLength: 8)
                    expansionChevron
                }
                expenseTotals
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(spacing: 12) {
                expenseIcon
                expenseIdentity
                Spacer(minLength: 10)
                expenseTotals
                expansionChevron
            }
        }
    }

    private var expenseIcon: some View {
        Image(systemName: "chart.pie.fill")
            .font(.headline)
            .foregroundStyle(theme.accent)
            .frame(width: 40, height: 40)
            .background(theme.accentSoft, in: Circle())
    }

    private var expenseIdentity: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(summary.year.formatted(.number.grouping(.never).locale(L10n.locale)))
                .font(.headline)
            Text("\(summary.recordCount) 笔含费用记录")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var expenseTotals: some View {
        VStack(alignment: dynamicTypeSize >= .xxLarge ? .leading : .trailing, spacing: 2) {
            ForEach(summary.currencyGroups) { group in
                Text(RegionalFormat.currencyString(minorUnits: group.totalMinorUnits, code: group.code))
                    .font(.subheadline.bold())
                    .foregroundStyle(theme.accentDeep)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var expansionChevron: some View {
        Image(systemName: "chevron.down")
            .font(.caption.bold())
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isExpanded ? 180 : 0))
    }
}
