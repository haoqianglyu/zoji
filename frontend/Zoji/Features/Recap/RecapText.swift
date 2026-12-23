import Foundation

/// Turns the figures on a `RecapCard` into localized copy.
enum RecapText {
    static func title(for card: RecapCard) -> String {
        title(petName: card.petName)
    }

    static func title(petName: String) -> String {
        L10n.string("recap.title \(petName)")
    }

    static func entryTitle(petName: String) -> String {
        L10n.string("recap.entry.title \(petName)")
    }

    /// The sentence under the title, including a lone figure when there is one.
    static func line(for card: RecapCard) -> String? {
        guard let line = card.line else { return nil }
        let sentence = text(for: line)
        guard let metric = card.inlineMetric else { return sentence }
        let figure = phrase(for: metric)
        // "2026 was better with you" is a complete thought, so the figure is
        // set beside it rather than run on with a comma.
        return line == .gladYouAreHere
            ? "\(sentence) · \(figure)"
            : L10n.string("recap.line.joined \(sentence) \(figure)")
    }

    private static func text(for line: RecapLine) -> String {
        switch line {
        case .bornThisYear: L10n.string("recap.line.born")
        case .hatchedThisYear: L10n.string("recap.line.hatched")
        case .gained(let first, let last): L10n.string("recap.line.gained \(massDifference(from: first, to: last))")
        case .daysLogged(let days): L10n.string("recap.line.days \(days)")
        case .momentsLogged(let count): L10n.string("recap.line.moments \(count)")
        case .turned(let years): L10n.string("recap.line.turned \(years)")
        case .gladYouAreHere: L10n.string("recap.line.glad")
        }
    }

    static func label(for kind: RecapMetricKind) -> String {
        switch kind {
        case .vaccine: L10n.string("recap.metric.vaccine")
        case .deworming: L10n.string("recap.metric.deworming")
        case .grooming: L10n.string("recap.metric.grooming")
        case .vetVisit: L10n.string("recap.metric.vetVisit")
        case .molting: L10n.string("recap.metric.molting")
        case .birdBath: L10n.string("recap.metric.birdBath")
        case .recordDays: L10n.string("recap.metric.recordDays")
        case .entries: L10n.string("recap.metric.entries")
        case .weight: L10n.string("recap.metric.weight")
        case .age: L10n.string("recap.metric.age")
        }
    }

    static func value(for metric: RecapMetric) -> String {
        switch metric.value {
        case .count(let count):
            switch metric.kind {
            case .recordDays: L10n.string("recap.value.days \(count)")
            case .entries: L10n.string("recap.value.entries \(count)")
            default: L10n.string("recap.value.times \(count)")
            }
        case .weight(let kilograms, let species): RegionalFormat.massString(fromKilograms: kilograms, species: species)
        case .age(.years(let years)): L10n.string("recap.value.years \(years)")
        case .age(.months(let months)): L10n.string("recap.value.months \(months)")
        }
    }

    /// Unit set in small type after the number on a tile. Empty in English.
    static var tileUnit: String { L10n.string("recap.tile.unit") }

    /// A figure as it reads inside a sentence, for example "疫苗 2 次".
    static func phrase(for metric: RecapMetric) -> String {
        guard case .count(let count) = metric.value else { return value(for: metric) }
        return switch metric.kind {
        case .vaccine: L10n.string("recap.phrase.vaccine \(count)")
        case .deworming: L10n.string("recap.phrase.deworming \(count)")
        case .grooming: L10n.string("recap.phrase.grooming \(count)")
        case .vetVisit: L10n.string("recap.phrase.vetVisit \(count)")
        case .molting: L10n.string("recap.phrase.molting \(count)")
        case .birdBath: L10n.string("recap.phrase.birdBath \(count)")
        case .recordDays: L10n.string("recap.phrase.days \(count)")
        case .entries, .weight, .age: L10n.string("recap.phrase.entries \(count)")
        }
    }

    static func period(_ period: RecapPeriod) -> String {
        switch period {
        case .fullYear: L10n.string("recap.period.fullYear")
        case .since(let month): L10n.string("recap.period.since \(monthName(month))")
        }
    }

    static func month(_ month: Int) -> String {
        L10n.string("recap.month \(monthName(month))")
    }

    private static func monthName(_ month: Int) -> String {
        guard L10n.usesEnglish else { return "\(month)" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        let symbols = calendar.shortMonthSymbols
        return symbols.indices.contains(month - 1) ? symbols[month - 1] : ""
    }

    // MARK: Weight

    /// "4.0 → 4.6 kg", or the latest weight when the year's change is small.
    static func weightHeadline(for section: RecapWeightSection) -> String {
        guard let first = section.points.first?.kilograms,
              let last = section.points.last?.kilograms else { return "" }
        guard section.hasNotableChange else {
            return RegionalFormat.massString(fromKilograms: last, species: section.species)
        }
        let values = [first, last].map { displayedHundredths($0, species: section.species) }
        // Both ends share a precision, so 4 is written 4.0 next to 4.6.
        let digits = values.map { $0 % 10 != 0 ? 2 : ($0 % 100 != 0 ? 1 : 0) }.max() ?? 0
        let numbers = values.map { number(hundredths: $0, minimumDigits: digits) }
        return "\(numbers[0]) → \(numbers[1]) \(RegionalFormat.massUnitSymbol(for: section.species))"
    }

    /// The same information without the arrow, which VoiceOver reads literally.
    private static func spokenWeight(for section: RecapWeightSection) -> String {
        guard section.hasNotableChange,
              let first = section.points.first?.kilograms,
              let last = section.points.last?.kilograms else { return weightHeadline(for: section) }
        let start = RegionalFormat.massString(fromKilograms: first, species: section.species)
        let end = RegionalFormat.massString(fromKilograms: last, species: section.species)
        return L10n.string("recap.weight.spoken \(start) \(end)")
    }

    static func weightGainChip(for section: RecapWeightSection) -> String? {
        guard section.highlightsGain,
              let first = section.points.first?.kilograms,
              let last = section.points.last?.kilograms else { return nil }
        return "+\(massDifference(from: first, to: last))"
    }

    static func weighCount(_ count: Int) -> String {
        L10n.string("recap.weight.count \(count)")
    }

    /// Subtracts the two weights as displayed, so the difference always agrees
    /// with the numbers printed next to it, in kilograms and in pounds. Only
    /// used for cats and dogs, the species whose growth is pointed out.
    static func massDifference(from first: Double, to last: Double) -> String {
        let difference = displayedHundredths(last) - displayedHundredths(first)
        return "\(number(hundredths: difference, minimumDigits: 0)) \(RegionalFormat.massUnitSymbol)"
    }

    private static func displayedHundredths(_ kilograms: Double, species: PetSpecies? = nil) -> Int {
        Int((RegionalFormat.displayedMass(fromKilograms: kilograms, species: species) * 100).rounded())
    }

    private static func number(hundredths: Int, minimumDigits: Int) -> String {
        (Double(hundredths) / 100).formatted(
            .number
                .precision(.fractionLength(minimumDigits ... 2))
                .locale(L10n.locale)
        )
    }

    // MARK: Accessibility

    /// Reads out what the image shows. The image itself is a single element.
    static func accessibilityLabel(for card: RecapCard, fullRecap: Bool, photoCount: Int) -> String {
        var sentences = [title(for: card)]
        if let line = line(for: card) { sentences.append(line) }
        let figures = fullRecap && !card.tiles.isEmpty
            ? card.metrics.filter { !card.tiles.contains($0) } + card.tiles
            : card.metrics
        if !figures.isEmpty {
            sentences.append(
                figures.map { metric in
                    if case .count = metric.value { return phrase(for: metric) }
                    return "\(label(for: metric.kind)) \(value(for: metric))"
                }.joined(separator: L10n.string("recap.list.separator"))
            )
        }
        if fullRecap, let weight = card.weight {
            sentences.append("\(label(for: .weight)) \(spokenWeight(for: weight))")
            sentences.append(weighCount(weight.points.count))
        }
        if fullRecap, photoCount > 0 {
            sentences.append(L10n.string("recap.photos.count \(photoCount)"))
        }
        if let period = card.period { sentences.append(Self.period(period)) }
        return sentences.joined(separator: L10n.string("recap.sentence.separator"))
    }
}
