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

    private struct PhotoKey: Hashable {
        let summary: RecapSummary
        let avatarData: Data?
        let avatarPresetID: String?
        let hasCustomCover: Bool
    }

    private struct Output {
        let key: RenderKey
        let photos: RecapPhotos
        let coverPhoto: RecapCoverPhoto?
        let cover: UIImage
        let offersFull: Bool
        /// Drawn the first time the owner asks for it.
        var full: UIImage?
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
    /// Picks still loading, one per pet.
    @State private var pickTasks: [SelectedPet.ID: Task<Void, Never>] = [:]
    @State private var loadedPhotos: [SelectedPet.ID: (key: PhotoKey, photos: RecapPhotos)] = [:]
    @State private var output: Output?
    @State private var errorMessage: String?
    @State private var visibleHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var previewHeight: CGFloat = 0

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
            pickedItem = nil
            usePhoto(item, for: id)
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
        let key = RenderKey(
            selectionID: selection.id,
            summary: summary,
            avatarData: selection.pet.avatarData,
            avatarPresetID: selection.pet.avatarPresetID,
            fallbackSymbol: selection.pet.avatarSymbol,
            theme: theme,
            photoVersion: photoVersion
        )
        // An outdated image of the same pet stays visible while its successor
        // is made, but it cannot be shared.
        let current = output?.key.selectionID == selection.id ? output : nil
        let isUpToDate = current?.key == key && pickTasks[selection.id] == nil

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

                preview(card: card, output: current, isUpToDate: isUpToDate)

                if current?.offersFull == true {
                    Picker(L10n.string("recap.mode"), selection: modeSelection(card: card)) {
                        Text(L10n.string("recap.mode.cover")).tag(Mode.cover)
                        Text(L10n.string("recap.mode.full")).tag(Mode.full)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 204)
                }

                note(for: card)

                if dynamicTypeSize.isAccessibilitySize {
                    actions(for: selection, card: card, output: isUpToDate ? current : nil)
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // At accessibility sizes the stacked buttons would cover half the
            // screen, so they scroll with the content instead.
            if !dynamicTypeSize.isAccessibilitySize {
                actions(for: selection, card: card, output: isUpToDate ? current : nil)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(theme.background)
            }
        }
        .task(id: key) {
            await render(selection, summary: summary, card: card, key: key)
        }
    }

    /// `nil` with Reduce Motion: layout changes apply at once and only the
    /// image itself cross-fades.
    private var contentAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.3)
    }

    private var imageTransition: AnyTransition {
        reduceMotion
            ? .opacity.animation(.easeInOut(duration: 0.2))
            : .opacity.combined(with: .scale(scale: 0.97))
    }

    private func modeSelection(card: RecapCard) -> Binding<Mode> {
        Binding(get: { mode }, set: { newMode in
            if newMode == .full, let current = output, current.full == nil {
                output?.full = RecapRenderer.fullRecap(
                    card: card,
                    photos: current.photos,
                    cover: current.coverPhoto,
                    fallbackSymbol: current.key.fallbackSymbol,
                    theme: current.key.theme
                )
            }
            withAnimation(contentAnimation) { mode = newMode }
        })
    }

    /// Shrinks the cover a little when the notes below it would otherwise start
    /// under the buttons. Long images and large text scroll anyway.
    private var coverWidthLimit: CGFloat {
        guard mode == .cover, !dynamicTypeSize.isAccessibilitySize,
              visibleHeight > 0, contentHeight > previewHeight, previewHeight > 0 else { return .infinity }
        let available = visibleHeight - (contentHeight - previewHeight)
        return max(180, available * RecapCanvas.width / RecapCanvas.coverHeight)
    }

    private func image(in output: Output?) -> UIImage? {
        mode == .full ? output?.full ?? output?.cover : output?.cover
    }

    // MARK: Preview

    private func preview(card: RecapCard, output: Output?, isUpToDate: Bool) -> some View {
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
                        photoCount: output?.photos.grid.count ?? 0
                    ))
                    .id(ObjectIdentifier(image))
                    .transition(imageTransition)
            } else {
                shape
                    .fill(theme.surfaceMuted)
                    .aspectRatio(RecapCanvas.width / RecapCanvas.coverHeight, contentMode: .fit)
                    .overlay { ProgressView() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.string("recap.preview.loading"))
            }
        }
        .overlay {
            if output != nil, !isUpToDate {
                ProgressView()
                    .padding(18)
                    .background(.regularMaterial, in: Circle())
                    .accessibilityLabel(L10n.string("recap.preview.loading"))
            }
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.18), radius: 15, y: 10)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { previewHeight = $0 }
        .containerRelativeFrame(.horizontal) { width, _ in min(width * 0.77, 420, coverWidthLimit) }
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

    private func render(_ selection: SelectedPet, summary: RecapSummary, card: RecapCard, key: RenderKey) async {
        let customPhoto = customPhotos[selection.id]
        let photos = await photos(for: selection, summary: summary, hasCustomCover: customPhoto != nil)
        guard !Task.isCancelled else { return }
        let coverPhoto = customPhoto.map { RecapCoverPhoto(image: $0) } ?? photos.cover
        guard let cover = RecapRenderer.cover(
            card: card,
            photo: coverPhoto,
            fallbackSymbol: key.fallbackSymbol,
            theme: key.theme
        ) else {
            errorMessage = L10n.string("无法读取这张图片，请重新选择。")
            return
        }

        // Photos that could not be read may leave too little for a long image.
        let sections = [!card.tiles.isEmpty, card.weight != nil, !photos.grid.isEmpty]
        var result = Output(
            key: key,
            photos: photos,
            coverPhoto: coverPhoto,
            cover: cover,
            offersFull: card.offersFullRecap && sections.filter { $0 }.count >= 2
        )
        if result.offersFull, mode == .full {
            result.full = RecapRenderer.fullRecap(
                card: card,
                photos: photos,
                cover: coverPhoto,
                fallbackSymbol: key.fallbackSymbol,
                theme: key.theme
            )
        }
        withAnimation(contentAnimation) {
            output = result
            if !result.offersFull { mode = .cover }
        }
    }

    private func photos(
        for selection: SelectedPet,
        summary: RecapSummary,
        hasCustomCover: Bool
    ) async -> RecapPhotos {
        let key = PhotoKey(
            summary: summary,
            avatarData: selection.pet.avatarData,
            avatarPresetID: selection.pet.avatarPresetID,
            hasCustomCover: hasCustomCover
        )
        if let cached = loadedPhotos[selection.id], cached.key == key { return cached.photos }
        let photos = await RecapPhotoLoader.photos(
            for: selection,
            summary: summary,
            hasCustomCover: hasCustomCover,
            store: store
        )
        // Decoded photos are large, so only the pet on screen is kept.
        if !Task.isCancelled { loadedPhotos = [selection.id: (key, photos)] }
        return photos
    }

    /// Only the latest pick for a pet counts; an earlier one still downloading
    /// from iCloud is dropped.
    private func usePhoto(_ item: PhotosPickerItem, for id: SelectedPet.ID) {
        pickTasks[id]?.cancel()
        pickTasks[id] = Task {
            let data = try? await item.loadTransferable(type: Data.self)
            let image: UIImage? = if let data { await RecapPhotoLoader.decode(data) } else { nil }
            guard !Task.isCancelled else { return }
            pickTasks[id] = nil
            guard let image else {
                // The old photo is still in place, so there is nothing to say
                // about a pet that is no longer on screen.
                if selection?.id == id {
                    errorMessage = L10n.string("无法读取这张图片，请重新选择。")
                }
                return
            }
            customPhotos[id] = image
            photoVersion += 1
        }
    }
}
