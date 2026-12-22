import PhotosUI
import SwiftUI
import UIKit

/// Preview, photo swap and sharing for one or more pets. Read-only: nothing
/// chosen here is written back to the pet or its records.
struct RecapView: View {
    private enum Mode: Hashable {
        case cover
        case full
    }

    /// Everything that changes the finished images.
    private struct RenderKey: Hashable {
        let selectionID: SelectedPet.ID
        let summary: RecapSummary
        let avatarData: Data?
        let avatarPresetID: String?
        let fallbackSymbol: String
        let theme: AppColorTheme
        let photoVersion: Int
    }

    private struct Output {
        let selectionID: SelectedPet.ID
        let cover: UIImage
        let full: UIImage?
        let photoCount: Int
    }

    @Environment(AppStore.self) private var store
    @Environment(\.appColorTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let pets: [SelectedPet]
    @State private var selectedID: SelectedPet.ID?
    @State private var mode = Mode.cover
    @State private var isPickingPhoto = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var customPhotos: [SelectedPet.ID: UIImage] = [:]
    @State private var photoVersion = 0
    @State private var output: Output?
    @State private var errorMessage: String?

    init(pets: [SelectedPet], selectedID: SelectedPet.ID?) {
        self.pets = pets
        _selectedID = State(initialValue: selectedID)
    }

    private var selection: SelectedPet? {
        pets.first { $0.id == selectedID } ?? pets.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if let selection {
                    content(for: selection)
                } else {
                    Color.clear.onAppear { dismiss() }
                }
            }
            .background(theme.background)
            .navigationTitle(L10n.string("recap.navigation.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("完成")) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(theme.accent)
        .presentationDragIndicator(.visible)
        .photosPicker(isPresented: $isPickingPhoto, selection: $pickedItem, matching: .images)
        .onChange(of: pickedItem) { _, item in
            guard let item, let id = selection?.id else { return }
            Task { await usePhoto(item, for: id) }
        }
        .alert(
            errorMessage ?? "",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button(L10n.string("知道了"), role: .cancel) { }
        }
    }

    private func content(for selection: SelectedPet) -> some View {
        let summary = RecapSummary(pet: selection.pet, records: selection.records)
        let card = RecapCard(summary: summary)
        let current = output?.selectionID == selection.id ? output : nil

        return ScrollView {
            VStack(spacing: 16) {
                if pets.count > 1 {
                    SelectedPetSwitcher(
                        pets: pets,
                        selectedID: selection.id,
                        style: .avatar,
                        purpose: .selection,
                        onSelect: { selected in
                            withAnimation(contentAnimation) {
                                selectedID = selected.id
                                mode = .cover
                            }
                        }
                    )
                    .padding(.horizontal, 16)
                }

                preview(card: card, output: current)

                if current?.full != nil {
                    Picker(L10n.string("recap.mode"), selection: $mode.animation(contentAnimation)) {
                        Text(L10n.string("recap.mode.cover")).tag(Mode.cover)
                        Text(L10n.string("recap.mode.full")).tag(Mode.full)
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }

                note(for: card)

                if dynamicTypeSize.isAccessibilitySize {
                    actions(for: selection, card: card, output: current)
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // At accessibility sizes the stacked buttons would cover half the
            // screen, so they scroll with the content instead.
            if !dynamicTypeSize.isAccessibilitySize {
                actions(for: selection, card: card, output: current)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(theme.background)
            }
        }
        .task(id: RenderKey(
            selectionID: selection.id,
            summary: summary,
            avatarData: selection.pet.avatarData,
            avatarPresetID: selection.pet.avatarPresetID,
            fallbackSymbol: selection.pet.avatarSymbol,
            theme: theme,
            photoVersion: photoVersion
        )) {
            await render(selection, summary: summary, card: card)
        }
    }

    private var contentAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3)
    }

    private func image(in output: Output?) -> UIImage? {
        mode == .full ? output?.full ?? output?.cover : output?.cover
    }

    // MARK: Preview

    private func preview(card: RecapCard, output: Output?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            if let image = image(in: output) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(shape)
                    .accessibilityLabel(RecapText.accessibilityLabel(
                        for: card,
                        fullRecap: mode == .full,
                        photoCount: output?.photoCount ?? 0
                    ))
                    .id(ObjectIdentifier(image))
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
            } else {
                shape
                    .fill(theme.surfaceMuted)
                    .aspectRatio(RecapCanvas.width / RecapCanvas.coverHeight, contentMode: .fit)
                    .overlay { ProgressView() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.string("recap.preview.loading"))
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.18), radius: 15, y: 10)
        .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.77, 420) }
        .padding(.bottom, 8)
    }

    private func note(for card: RecapCard) -> some View {
        var lines = [L10n.string("recap.note.local")]
        if !card.isMemorial {
            // A sparse image has nothing sensitive to explain, so the second
            // sentence looks ahead instead.
            let isSparse = card.metrics.isEmpty && !card.offersFullRecap
            lines.append(L10n.string(isSparse ? "recap.note.nextYear" : "recap.note.privacy"))
        }
        return Text(verbatim: lines.joined(separator: "\n"))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 28)
    }

    // MARK: Actions

    private func actions(for selection: SelectedPet, card: RecapCard, output: Output?) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 10) {
            if selection.isShared {
                Label(L10n.string("recap.note.shared"), systemImage: "person.2.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }
            layout {
                Button { isPickingPhoto = true } label: {
                    actionLabel("recap.action.changePhoto", systemImage: "photo")
                        .foregroundStyle(colorScheme == .dark ? theme.accent : theme.accentDeep)
                        .background(theme.accentSoft, in: Self.buttonShape)
                }

                if let image = image(in: output) {
                    let shared = Image(uiImage: image)
                    ShareLink(
                        item: shared,
                        preview: SharePreview(RecapText.entryTitle(petName: card.petName), image: shared)
                    ) {
                        shareLabel
                    }
                } else {
                    shareLabel
                        .opacity(0.5)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private static let buttonShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    private var shareLabel: some View {
        actionLabel("recap.action.share", systemImage: "square.and.arrow.up")
            // Dark themes use a pale accent, which needs dark text.
            .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.85) : .white)
            .background(theme.accent, in: Self.buttonShape)
    }

    private func actionLabel(_ key: String.LocalizationValue, systemImage: String) -> some View {
        Label(L10n.string(key), systemImage: systemImage)
            .font(.headline)
            .multilineTextAlignment(.center)
            .padding(.vertical, 14)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 50)
            .contentShape(Self.buttonShape)
    }

    // MARK: Work

    private func render(_ selection: SelectedPet, summary: RecapSummary, card: RecapCard) async {
        let photos = await RecapPhotoLoader.photos(for: selection, summary: summary, store: store)
        guard !Task.isCancelled else { return }
        let cover = customPhotos[selection.id] ?? photos.cover
        let symbol = selection.pet.avatarSymbol
        guard let coverImage = RecapRenderer.cover(
            card: card,
            photo: cover,
            fallbackSymbol: symbol,
            theme: theme
        ) else {
            errorMessage = L10n.string("无法读取这张图片，请重新选择。")
            return
        }

        // Photos that could not be read may leave too little for a long image.
        let sections = [!card.tiles.isEmpty, card.weight != nil, !photos.grid.isEmpty]
        let offersFull = card.offersFullRecap && sections.filter { $0 }.count >= 2
        let full = offersFull
            ? RecapRenderer.fullRecap(card: card, photos: photos, cover: cover, fallbackSymbol: symbol, theme: theme)
            : nil

        withAnimation(contentAnimation) {
            output = Output(
                selectionID: selection.id,
                cover: coverImage,
                full: full,
                photoCount: photos.grid.count
            )
            if full == nil { mode = .cover }
        }
    }

    private func usePhoto(_ item: PhotosPickerItem, for id: SelectedPet.ID) async {
        defer { pickedItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = await RecapPhotoLoader.decode(data) else {
            errorMessage = L10n.string("无法读取这张图片，请重新选择。")
            return
        }
        customPhotos[id] = image
        photoVersion += 1
    }
}
