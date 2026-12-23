import PhotosUI
import SwiftUI
import UIKit

struct LifeRecordEditorView: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme

    let record: HealthRecord?
    private let sharedPet: FamilySharedPet?
    @State private var petID: UUID
    @State private var occurredAt: Date
    @State private var notes: String
    @State private var location: String
    @State private var attachments: [HealthRecordAttachment]
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var gallery: HealthRecordAttachmentGalleryPresentation?
    @State private var isLoadingPhotos = false
    @State private var isSaving = false
    @State private var processingMessage: String?
    @State private var errorMessage: String?
    @FocusState private var isTextFocused: Bool

    init(record: HealthRecord?, initialPetID: UUID, sharedPet: FamilySharedPet? = nil) {
        self.record = record
        self.sharedPet = sharedPet
        _petID = State(initialValue: record?.petID ?? initialPetID)
        _occurredAt = State(initialValue: record?.occurredAt ?? Date())
        _notes = State(initialValue: record?.localizedNotes ?? "")
        _location = State(initialValue: record?.providerName ?? "")
        _attachments = State(initialValue: record?.attachments.filter { $0.kind == .image } ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                petSection

                Section {
                    TextEditor(text: $notes)
                        .focused($isTextFocused)
                        .frame(minHeight: 150)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if notes.isEmpty {
                                Text("今天和宠物发生了什么？")
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 16)
                                    .allowsHitTesting(false)
                            }
                        }
                } header: {
                    Text("这一刻")
                } footer: {
                    Text("可以只写一句话，也可以只分享照片。仅你和有权限的家庭成员可见。")
                }

                Section("时间与地点") {
                    DatePicker(
                        "发生时间",
                        selection: $occurredAt,
                        in: ...Date(),
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    TextField("地点（选填）", text: $location)
                }

                Section {
                    photoEditor
                } header: {
                    Text("照片")
                } footer: {
                    Text("最多 9 张；照片会在本机压缩后保存和同步。")
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background)
            .navigationTitle(record == nil ? "记录生活" : "编辑生活记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave || isSaving || isLoadingPhotos)
                }
            }
            .onChange(of: notes) { _, value in
                if value.count > 2_000 { notes = String(value.prefix(2_000)) }
            }
            .onChange(of: location) { _, value in
                if value.count > 120 { location = String(value.prefix(120)) }
            }
            .onChange(of: selectedPhotos) { _, items in
                loadPhotos(items)
            }
            .fullScreenCover(item: $gallery) { presentation in
                HealthRecordAttachmentGallery(
                    attachments: presentation.attachments,
                    initialAttachmentID: presentation.initialAttachmentID
                )
            }
            .interactiveDismissDisabled(isSaving || isLoadingPhotos)
            .onChange(of: errorMessage) { _, message in
                if message != nil { ReviewPromptCenter.shared.noteError() }
            }
            .alert("无法保存生活记录", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "请稍后再试。")
            }
        }
    }

    @ViewBuilder
    private var petSection: some View {
        if let sharedPet {
            Section("记录对象") {
                LabeledContent("宠物", value: sharedPet.pet.name)
            }
        } else if record == nil, store.activePets.count > 1 {
            Section("记录对象") {
                Picker("宠物", selection: $petID) {
                    ForEach(store.activePets) { pet in
                        Text(pet.name).tag(pet.id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var photoEditor: some View {
        if !attachments.isEmpty {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                spacing: 8
            ) {
                ForEach(attachments) { attachment in
                    photoTile(attachment)
                }
            }
            .padding(.vertical, 2)
        } else {
            HStack(spacing: 12) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.title2)
                    .foregroundStyle(theme.accent)
                    .frame(width: 46, height: 46)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("添加今天的照片")
                        .font(.headline)
                    Text("散步、玩耍、旅行或成长瞬间")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if attachments.count < HealthRecordAttachmentPolicy.maximumCount {
            PhotosPicker(
                selection: $selectedPhotos,
                maxSelectionCount: HealthRecordAttachmentPolicy.maximumCount - attachments.count,
                matching: .images
            ) {
                Label("选择照片", systemImage: "photo.badge.plus")
            }
            .disabled(isLoadingPhotos)
        }

        if isLoadingPhotos {
            HStack(spacing: 10) {
                ProgressView()
                Text("正在处理照片…")
                    .foregroundStyle(.secondary)
            }
        } else if let processingMessage {
            Label(processingMessage, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(theme.accent)
        }
    }

    private func photoTile(_ attachment: HealthRecordAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            Button {
                gallery = HealthRecordAttachmentGalleryPresentation(
                    attachments: attachments,
                    initialAttachmentID: attachment.id
                )
            } label: {
                theme.surfaceMuted
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image = UIImage(data: attachment.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipped()
                        } else {
                            Image(systemName: "photo.badge.exclamationmark")
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看照片")

            Button {
                attachments.removeAll { $0.id == attachment.id }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.65))
                    .padding(5)
            }
            .accessibilityLabel("移除照片")
        }
    }

    private var canSave: Bool {
        !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        isLoadingPhotos = true
        processingMessage = nil

        Task {
            defer {
                isLoadingPhotos = false
                selectedPhotos = []
            }

            var accepted: [HealthRecordAttachment] = []
            var failedCount = 0
            var sourceBytes = 0
            var storedBytes = 0
            var currentBytes = attachments.reduce(0) { $0 + $1.data.count }
            let slots = max(0, HealthRecordAttachmentPolicy.maximumCount - attachments.count)

            for item in items.prefix(slots) {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw HealthRecordAttachmentValidationError.unreadableImage
                    }
                    let processed = try await Task.detached(priority: .userInitiated) {
                        try HealthRecordEditorView.processCaseImage(data)
                    }.value
                    try HealthRecordAttachmentPolicy.validateAddition(
                        kind: .image,
                        byteCount: processed.data.count,
                        currentCount: attachments.count + accepted.count,
                        currentBytes: currentBytes
                    )
                    accepted.append(HealthRecordAttachment(
                        data: processed.data,
                        originalName: "life-photo.jpg"
                    ))
                    sourceBytes += processed.sourceByteCount
                    storedBytes += processed.data.count
                    currentBytes += processed.data.count
                } catch {
                    failedCount += 1
                }
            }

            attachments.append(contentsOf: accepted)
            if !accepted.isEmpty {
                processingMessage = sourceBytes > storedBytes
                    ? String(localized: "已添加 \(accepted.count) 张，压缩 \(HealthRecordAttachmentPolicy.formattedByteCount(sourceBytes)) → \(HealthRecordAttachmentPolicy.formattedByteCount(storedBytes))", locale: L10n.locale)
                    : String(localized: "已添加 \(accepted.count) 张图片", locale: L10n.locale)
            }
            if failedCount > 0 {
                errorMessage = String(localized: "有 \(failedCount) 张照片未能添加，请换一张重试。", locale: L10n.locale)
            }
        }
    }

    private func save() {
        Task {
            isSaving = true
            defer { isSaving = false }

            do {
                guard canSave else { throw LifeRecordValidationError.contentRequired }
                try HealthRecordAttachmentPolicy.validate(attachments)
                let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = generatedTitle(from: trimmedNotes)

                if let sharedPet {
                    let savedRecord = HealthRecord(
                        id: record?.id ?? UUID(),
                        petID: petID,
                        kind: .life,
                        title: title,
                        occurredAt: occurredAt,
                        providerName: trimmedLocation.isEmpty ? nil : trimmedLocation,
                        costCents: nil,
                        currencyCode: nil,
                        timeZoneIdentifier: record.map { $0.timeZone(afterMovingTo: occurredAt) }
                            ?? TimeZone.autoupdatingCurrent.identifier,
                        notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
                        attachments: attachments
                    )
                    try await familyStore.saveHealthRecord(savedRecord, in: sharedPet)
                } else if let record {
                    try await store.updateHealthRecord(
                        id: record.id,
                        kind: .life,
                        title: title,
                        occurredAt: occurredAt,
                        providerName: trimmedLocation,
                        costCents: nil,
                        notes: trimmedNotes,
                        attachments: attachments
                    )
                } else {
                    try await store.addHealthRecord(
                        petID: petID,
                        kind: .life,
                        title: title,
                        occurredAt: occurredAt,
                        providerName: trimmedLocation,
                        costCents: nil,
                        notes: trimmedNotes,
                        attachments: attachments
                    )
                }
                if sharedPet == nil { familyStore.selectPrivatePet() }
                if record == nil {
                    ReviewPromptCenter.shared.noteSuccess(
                        with: sharedPet?.pet ?? store.pets.first { $0.id == petID }
                    )
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func generatedTitle(from text: String) -> String {
        // Store the catalog key instead of a localized value so a photo-only
        // entry follows the app language when it changes later.
        guard !text.isEmpty else { return "生活记录" }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        return String(firstLine.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }
}

enum LifeRecordValidationError: LocalizedError {
    case contentRequired

    var errorDescription: String? {
        L10n.string("写点内容或至少添加一张照片。")
    }
}
