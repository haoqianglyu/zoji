import Charts
import SwiftUI

/// The pet's weight as list sections: now, the curve, and every weighing.
struct WeightSections: View {
    @Environment(\.appColorTheme) private var theme
    @AppStorage(AppUnitSystem.storageKey) private var unitSystem = AppUnitSystem.system
    let pet: SelectedPet
    let onLog: () -> Void
    let onEdit: (WeightEntry) -> Void
    let onDelete: (WeightEntry) -> Void
    @State private var range = WeightChartRange.all

    private var species: PetSpecies { pet.pet.species }

    var body: some View {
        let entries = pet.pet.sortedWeightEntries
        Section {
            summary(entries)
        }
        .listRowBackground(theme.surface)
        .id(unitSystem)
        if pet.canEdit {
            Section {
                Button(action: onLog) { Label("记体重", systemImage: "plus") }
                    .buttonStyle(PrimaryButtonStyle())
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
        if !entries.isEmpty {
            Section {
                ForEach(entries.reversed()) { entry in
                    row(entry)
                }
            }
            .listRowBackground(theme.surface)
        }
    }

    private func summary(_ entries: [WeightEntry]) -> some View {
        let visible = range.cutoffDate.map { cutoff in entries.filter { $0.measuredAt >= cutoff } } ?? entries
        return VStack(alignment: .leading, spacing: 8) {
            if let current = entries.last?.kilograms ?? pet.pet.weightKilograms {
                FlowLayout(spacing: 10) {
                    MassText(kilograms: current, species: species, style: .largeTitle)
                    if let change = WeightChange(entries: entries, species: species) {
                        Text(change.text)
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(theme.accentDeepText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(theme.accentSoft, in: Capsule())
                    }
                }
            }
            if entries.isEmpty {
                Text("还没有体重记录").font(.headline)
                Text("定期记录后，这里会显示体重变化曲线。")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            } else {
                Text("从第一次称重到现在 · 一共称了 \(entries.count) 次")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                if entries.count > 1 {
                    if visible.isEmpty {
                        Text("这段时间没有称重")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 170)
                    } else {
                        WeightChart(entries: visible, species: species).frame(height: 170)
                    }
                    Picker("时间范围", selection: $range) {
                        ForEach(WeightChartRange.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func row(_ entry: WeightEntry) -> some View {
        HStack {
            Text(RegionalFormat.massString(fromKilograms: entry.kilograms, species: species)).font(.headline)
            Spacer()
            Text(ReminderText.day(entry.measuredAt)).font(.subheadline).foregroundStyle(theme.secondaryText)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
        .onTapGesture { if pet.canEdit { onEdit(entry) } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(pet.canEdit ? .isButton : [])
        .swipeActions(edge: .trailing) {
            if pet.canEdit {
                Button(role: .destructive) { onDelete(entry) } label: { Label("删除", systemImage: "trash") }
                Button { onEdit(entry) } label: { Label("编辑", systemImage: "pencil") }.tint(theme.accentFill)
            }
        }
        .contextMenu {
            if pet.canEdit {
                Button { onEdit(entry) } label: { Label("编辑", systemImage: "pencil") }
                Button(role: .destructive) { onDelete(entry) } label: { Label("删除", systemImage: "trash") }
            }
        }
    }
}

/// The whole change since the first weighing, as it is displayed.
struct WeightChange {
    let text: String

    init?(entries: [WeightEntry], species: PetSpecies) {
        guard entries.count > 1, let first = entries.first, let last = entries.last,
              !RegionalFormat.representsSameDisplayedMass(first.kilograms, last.kilograms, species: species) else {
            return nil
        }
        let delta = last.kilograms - first.kilograms
        text = (delta > 0 ? "+" : "−") + RegionalFormat.massString(fromKilograms: abs(delta), species: species)
    }
}

struct WeightChart: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entries: [WeightEntry]
    let species: PetSpecies

    var body: some View {
        let domain = domain
        Chart(entries) { entry in
            AreaMark(
                x: .value(L10n.string("日期"), entry.measuredAt),
                yStart: .value(L10n.string("下限"), domain.lowerBound),
                yEnd: .value(L10n.string("体重"), mass(entry))
            )
            .foregroundStyle(theme.accentFill.opacity(0.12))
            LineMark(
                x: .value(L10n.string("日期"), entry.measuredAt),
                y: .value(L10n.string("体重"), mass(entry))
            )
            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .foregroundStyle(theme.accentFill)
            PointMark(
                x: .value(L10n.string("日期"), entry.measuredAt),
                y: .value(L10n.string("体重"), mass(entry))
            )
            .symbol {
                Circle()
                    .fill(theme.surface)
                    .stroke(theme.accentFill, lineWidth: 2.5)
                    .frame(width: 9, height: 9)
            }
            .accessibilityLabel(L10n.date(entry.measuredAt, dateStyle: .long, timeStyle: .omitted))
            .accessibilityValue(RegionalFormat.massString(fromKilograms: entry.kilograms, species: species))
        }
        .chartYScale(domain: domain)
        .chartYAxis(.hidden)
        .chartXAxis {
            if dynamicTypeSize.isAccessibilitySize {
                // Only as many as fit beside each other; the list has every date.
                AxisMarks(values: ends) { value in
                    AxisValueLabel(
                        format: .dateTime.month(.abbreviated).locale(L10n.locale),
                        anchor: value.index == 0 ? .topLeading : value.index == value.count - 1 ? .topTrailing : .top
                    )
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day().locale(L10n.locale))
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var ends: [Date] {
        guard let first = entries.first?.measuredAt, let last = entries.last?.measuredAt, last > first else {
            return entries.prefix(1).map(\.measuredAt)
        }
        return [first, first.addingTimeInterval(last.timeIntervalSince(first) / 2), last]
    }

    private func mass(_ entry: WeightEntry) -> Double {
        RegionalFormat.displayedMass(fromKilograms: entry.kilograms, species: species)
    }

    private var domain: ClosedRange<Double> {
        let values = entries.map(mass)
        guard let low = values.min(), let high = values.max() else { return 0 ... 1 }
        let spread = max(high - low, max(high * 0.04, 0.2))
        return max(0, low - spread * 0.3) ... high + spread * 0.2
    }
}
