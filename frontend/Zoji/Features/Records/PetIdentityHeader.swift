import SwiftUI

struct PetIdentityHeader: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    // Redraws the weight when the unit changes in settings.
    @AppStorage(AppUnitSystem.storageKey) private var unitSystem = AppUnitSystem.system
    let pet: SelectedPet
    let onVetSummary: () -> Void

    var body: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 14) {
            PetAvatarView(
                avatarData: pet.pet.avatarData,
                avatarPresetID: pet.pet.avatarPresetID,
                fallbackSymbol: pet.pet.avatarSymbol,
                size: 64
            )
            .padding(3)
            .background(theme.surface, in: Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(pet.pet.name)
                    .font(.system(.title, design: .rounded, weight: .heavy))
                    .accessibilityAddTraits(.isHeader)
                Text(Self.summary(of: pet.pet)).id(unitSystem)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                if let sharedPet = pet.sharedPet {
                    Label(sharedPet.canEdit ? "家人共享 · 可以编辑" : "家人共享 · 仅查看", systemImage: "person.2.fill")
                        .labelStyle(CompactLabelStyle())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accentDeepText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(theme.accentSoft, in: Capsule())
                        .padding(.top, 3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            PetMenu(pet: pet, onVetSummary: onVetSummary)
        }
    }

    /// "橘猫 · 3 岁 · 4.6 kg"; what is unknown is left out.
    static func summary(of pet: Pet, now: Date = Date(), calendar: Calendar = .current) -> String {
        [
            pet.localizedBreed.flatMap { $0.isEmpty ? nil : $0 } ?? pet.species.displayName,
            pet.birthday.map { age(from: $0, now: now, calendar: calendar) },
            pet.weightKilograms.map { RegionalFormat.massString(fromKilograms: $0, species: pet.species) }
        ]
        .compactMap { $0 }
        .map(\.unbroken)
        .joined(separator: " · ")
    }

    static func age(from birthday: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let age = calendar.dateComponents([.year, .month], from: birthday, to: now)
        if let years = age.year, years > 0 { return String(localized: "\(years) 岁", locale: L10n.locale) }
        if let months = age.month, months > 0 { return String(localized: "\(months) 个月", locale: L10n.locale) }
        return L10n.string("未满月")
    }
}

extension String {
    /// Keeps a number and its unit on one line.
    var unbroken: String { replacingOccurrences(of: " ", with: "\u{00A0}") }
}
