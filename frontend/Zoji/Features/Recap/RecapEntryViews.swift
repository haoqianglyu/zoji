import SwiftUI
import UIKit

struct RecapPresentation: Identifiable {
    let id = UUID()
    let pets: [SelectedPet]
    let selectedID: SelectedPet.ID?
}

extension RecapPresentation {
    /// `nil` outside the season, or if this pet's year is not told.
    @MainActor
    static func available(for pet: SelectedPet, among pets: [SelectedPet], on date: Date = Date()) -> Self? {
        guard RecapWindow.showsProfileEntry(on: date), pet.pet.isEligibleForRecap() else { return nil }
        return Self(pets: pets.filter { $0.pet.isEligibleForRecap() }, selectedID: pet.id)
    }
}

extension View {
    func recapSheet(_ presentation: Binding<RecapPresentation?>, store: AppStore) -> some View {
        sheet(item: presentation) { presentation in
            RecapView(pets: presentation.pets, selectedID: presentation.selectedID)
                .environment(store)
        }
    }
}

/// Card shown on Today from 20 December to 31 January until it is dismissed.
struct RecapHomeCard: View {
    static let dismissedKey = "zoji.recap.2026.dismissed"

    private struct ThumbnailKey: Hashable {
        let summary: RecapSummary
        let avatarData: Data?
        let avatarPresetID: String?
    }

    @Environment(AppStore.self) private var store
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(RecapHomeCard.dismissedKey) private var isDismissed = false
    @State private var presentation: RecapPresentation?
    @State private var photo: RecapCoverPhoto?

    let selection: SelectedPet
    let pets: [SelectedPet]

    nonisolated static func isVisible(on date: Date, isDismissed: Bool, timeZone: TimeZone = .current) -> Bool {
        !isDismissed && RecapWindow.showsHomeCard(on: date, timeZone: timeZone)
    }

    var body: some View {
        if selection.pet.isEligibleForRecap(), Self.isVisible(on: Date(), isDismissed: isDismissed) {
            card
                .recapSheet($presentation, store: store)
        }
    }

    /// Beside large text the thumbnail would squeeze it to a few characters
    /// per line, so it moves above.
    private var contentLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 13))
            : AnyLayout(HStackLayout(spacing: 13))
    }

    private var card: some View {
        let summary = RecapSummary(pet: selection.pet, records: selection.records)
        return HStack(alignment: .top, spacing: 0) {
            Button {
                presentation = RecapPresentation(
                    pets: pets.filter { $0.pet.isEligibleForRecap() },
                    selectedID: selection.id
                )
            } label: {
                contentLayout {
                    thumbnail(RecapCard(summary: summary))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: RecapText.entryTitle(petName: selection.pet.name))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(verbatim: L10n.string("recap.entry.subtitle"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { isDismissed = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(theme.surfaceMuted, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.string("recap.entry.dismiss"))
            .padding(.top, 6)
            .padding(.trailing, 6)
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onChange(of: selection.id) { photo = nil }
        .task(id: ThumbnailKey(
            summary: summary,
            avatarData: selection.pet.avatarData,
            avatarPresetID: selection.pet.avatarPresetID
        )) {
            let loaded = await RecapPhotoLoader.thumbnail(for: selection, summary: summary, store: store)
            if !Task.isCancelled { photo = loaded }
        }
    }

    /// The real cover, drawn small. It is decoration here: the button's title
    /// already says what opens.
    private func thumbnail(_ card: RecapCard) -> some View {
        let width: CGFloat = 51
        let scale = width / RecapCanvas.width
        return RecapCoverView(
            card: card,
            photo: photo,
            fallbackSymbol: selection.pet.avatarSymbol,
            theme: theme
        )
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: width, height: RecapCanvas.coverHeight * scale, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 5, y: 3)
        .accessibilityHidden(true)
    }
}

/// Row in the settings, available until the end of February.
struct RecapProfileRow: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var presentation: RecapPresentation?

    var body: some View {
        let pets = store.selectablePets(using: familyStore).filter { $0.pet.isEligibleForRecap() }
        if !pets.isEmpty, RecapWindow.showsProfileEntry(on: Date()) {
            RecapRowButton {
                presentation = RecapPresentation(
                    pets: pets,
                    selectedID: store.selectedPet(using: familyStore)?.id
                )
            }
            .recapSheet($presentation, store: store)
        }
    }
}

/// Quiet entry on a memorial pet's own profile page. Nothing else in the app
/// mentions the recap for this pet.
struct RecapMemorialSection: View {
    @Environment(AppStore.self) private var store
    @Environment(\.appColorTheme) private var theme
    @State private var presentation: RecapPresentation?

    let pet: Pet

    var body: some View {
        if pet.resolvedProfileStatus == .memorial, RecapWindow.showsProfileEntry(on: Date()) {
            Section {
                RecapRowButton {
                    let selection = SelectedPet.local(
                        pet: pet,
                        records: store.records.filter { $0.petID == pet.id },
                        reminders: []
                    )
                    presentation = RecapPresentation(pets: [selection], selectedID: selection.id)
                }
                .recapSheet($presentation, store: store)
            }
        }
    }
}

private struct RecapRowButton: View {
    @Environment(\.appColorTheme) private var theme
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Label {
                    Text(verbatim: L10n.string("recap.navigation.title"))
                        .foregroundStyle(.primary)
                } icon: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .foregroundStyle(theme.accent)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
