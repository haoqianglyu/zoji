import SwiftUI

/// The same row on every page: whose page this is, and what else can be done.
struct PetBar<Actions: View>: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var width: CGFloat = 0
    @ViewBuilder var actions: Actions

    var body: some View {
        let pets = store.selectablePets(using: familyStore)
        let selectedID = store.selectedPet(using: familyStore)?.id
        HStack(spacing: 8) {
            PetSwitcherRow(pets: pets, selectedID: selectedID) { pet in
                withAnimation(.snappy(duration: 0.28)) { store.select(pet, using: familyStore) }
            }
            actions
            Button {
                navigation.showsSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 16)
        // Lines up with the single centered column of an upright foldable.
        .frame(maxWidth: isCentered ? TwoColumn.maximumSingleWidth : .infinity)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(theme.background)
    }

    private var isCentered: Bool { horizontalSizeClass == .regular && width > 0 && width < TwoColumn.minimumWidth }
}

extension PetBar where Actions == EmptyView {
    init() { self.init { EmptyView() } }
}

/// The pets as a row of portraits, the chosen one with its name.
struct PetSwitcherRow: View {
    @Environment(\.appColorTheme) private var theme
    let pets: [SelectedPet]
    let selectedID: SelectedPet.ID?
    let onSelect: (SelectedPet) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(pets) { pet in
                        petButton(pet, isSelected: pet.id == selectedID).id(pet.id)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 4)
            }
            .onChange(of: selectedID) { _, id in
                withAnimation(.snappy(duration: 0.28)) { proxy.scrollTo(id) }
            }
        }
    }

    private func petButton(_ pet: SelectedPet, isSelected: Bool) -> some View {
        Button {
            onSelect(pet)
        } label: {
            HStack(spacing: 8) {
                PetAvatarView(
                    avatarData: pet.pet.avatarData,
                    avatarPresetID: pet.pet.avatarPresetID,
                    fallbackSymbol: pet.pet.avatarSymbol,
                    size: 40
                )
                .overlay(alignment: .bottomTrailing) { if pet.isShared { sharedBadge } }
                if isSelected {
                    Text(pet.pet.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 160)
                        .fixedSize()
                }
            }
            .padding(2)
            .padding(.trailing, isSelected ? 12 : 0)
            .background { if isSelected { Capsule().fill(theme.surface) } }
            .overlay { if isSelected { Capsule().strokeBorder(theme.accentFill, lineWidth: 2) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            pet.isShared
                ? String(localized: "\(pet.pet.name)，家人共享", locale: L10n.locale)
                : pet.pet.name
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sharedBadge: some View {
        Image(systemName: "person.2.fill")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(theme.onAccent)
            .frame(width: 17, height: 17)
            .background(theme.accentFill, in: Circle())
            .overlay { Circle().stroke(theme.background, lineWidth: 2) }
            .offset(x: 3, y: 2)
    }
}

struct PetNameTag: View {
    @Environment(\.appColorTheme) private var theme
    let pet: Pet

    var body: some View {
        HStack(spacing: 6) {
            PetAvatarView(
                avatarData: pet.avatarData,
                avatarPresetID: pet.avatarPresetID,
                fallbackSymbol: pet.avatarSymbol,
                size: 24
            )
            Text(pet.name).lineLimit(1)
        }
        .font(.footnote)
        .foregroundStyle(theme.secondaryText)
    }
}
