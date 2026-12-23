import SwiftUI

/// "When did we last…": the latest record of each kind, and what comes next.
struct LastTimeFact: Identifiable, Equatable {
    let kind: RecordKind
    let lastAt: Date
    let nextAt: Date?
    var id: RecordKind { kind }

    static func facts(
        for pet: SelectedPet, limit: Int = 3, now: Date = Date(), calendar: Calendar = .current
    ) -> [Self] {
        var facts: [Self] = []
        // Something logged a moment ago is later than the page's own clock.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        for record in pet.records where record.kind != .life && record.kind != .custom && record.occurredAt < tomorrow {
            guard !facts.contains(where: { $0.kind == record.kind }) else { continue }
            let next = pet.reminders
                .first { $0.kind == record.kind && $0.dueAt > now }
                .map(\.dueAt)
            facts.append(Self(kind: record.kind, lastAt: record.occurredAt, nextAt: next))
            if facts.count == limit { break }
        }
        return facts
    }

    func detail(now: Date = Date()) -> String {
        let last = Self.daysAgo(lastAt, now: now)
        guard let nextAt else { return last }
        return last + " · " + String(localized: "下次 \(ReminderText.day(nextAt, now: now))", locale: L10n.locale)
    }

    static func daysAgo(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)
        ).day ?? 0
        return days <= 0 ? L10n.string("今天") : String(localized: "\(days) 天前", locale: L10n.locale)
    }
}

struct PetFactsView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let pet: SelectedPet
    let now: Date
    let onOpenWeight: () -> Void
    // Redraws the weight when the unit changes in settings.
    @AppStorage(AppUnitSystem.storageKey) private var unitSystem = AppUnitSystem.system

    var body: some View {
        let facts = LastTimeFact.facts(for: pet, now: now)
        VStack(spacing: 10) {
            Button(action: onOpenWeight) { weight.id(unitSystem) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("查看体重记录")
            if !facts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(facts) { fact in
                        if fact.id != facts.first?.id { RowDivider(inset: 0) }
                        factRow(fact)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .groupSurface()
            }
        }
    }

    private var weight: some View {
        let entries = pet.pet.sortedWeightEntries
        let current = entries.last?.kilograms ?? pet.pet.weightKilograms
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("体重").font(.footnote.weight(.semibold)).foregroundStyle(theme.secondaryText)
                if let current {
                    MassText(kilograms: current, species: pet.pet.species, style: .title)
                } else {
                    Text("还没有体重记录").font(.headline)
                }
                if let last = entries.last {
                    Text("上次 \(LastTimeFact.daysAgo(last.measuredAt, now: now))")
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            Spacer(minLength: 8)
            if entries.count > 1, !dynamicTypeSize.isAccessibilitySize {
                Sparkline(values: entries.suffix(12).map(\.kilograms))
                    .frame(width: 104, height: 46)
                    .accessibilityHidden(true)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(theme.secondaryText)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
        .groupSurface()
    }

    private func factRow(_ fact: LastTimeFact) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            Text("上次\(fact.kind.displayName)")
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(fact.detail(now: now))
                .fontWeight(.semibold)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

/// A weight with a large number and a small unit.
struct MassText: View {
    let kilograms: Double
    let species: PetSpecies
    var style: Font.TextStyle = .title

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(RegionalFormat.massInputString(fromKilograms: kilograms, species: species))
                .font(.system(style, design: .rounded, weight: .heavy))
            Text(RegionalFormat.massUnitSymbol(for: species))
                .font(.subheadline.weight(.bold))
        }
    }
}

struct Sparkline: View {
    @Environment(\.appColorTheme) private var theme
    let values: [Double]

    var body: some View {
        GeometryReader { proxy in
            let points = points(in: proxy.size)
            Path { path in
                path.addLines(points)
            }
            .stroke(theme.accentFill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            if let last = points.last {
                Circle().fill(theme.accentFill).frame(width: 8, height: 8).position(last)
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard let low = values.min(), let high = values.max(), values.count > 1 else { return [] }
        let spread = high - low
        return values.enumerated().map { index, value in
            CGPoint(
                x: 4 + CGFloat(index) / CGFloat(values.count - 1) * (size.width - 8),
                y: spread == 0 ? size.height / 2 : size.height - 6 - CGFloat((value - low) / spread) * (size.height - 12)
            )
        }
    }
}
