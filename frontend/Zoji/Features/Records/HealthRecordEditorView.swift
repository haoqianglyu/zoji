import PDFKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HealthRecordEditorPresentation: Identifiable {
    let id = UUID()
    let record: HealthRecord?
    let petID: UUID
    let sharedPet: FamilySharedPet?

    init(record: HealthRecord?, petID: UUID, sharedPet: FamilySharedPet? = nil) {
        self.record = record
        self.petID = petID
        self.sharedPet = sharedPet
    }
}

struct HealthRecordEditorView: View {
    @Environment(\.appColorTheme) private var theme

    private enum SelectionSheet: String, Identifiable {
        case pet
        case recordKind
        case currency

        var id: String { rawValue }
    }

    private enum FocusedField: Hashable {
        case title
        case details
        case provider
        case cost
    }

    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.dismiss) private var dismiss

    let record: HealthRecord?
    private let sharedPet: FamilySharedPet?
    @State private var petID: UUID
    @State private var kind: RecordKind
    @State private var title: String
    @State private var occurredAt: Date
    @State private var providerName: String
    @State private var costAmount: String
    @State private var currencyCode: String
    @State private var notes: String
    @State private var attachments: RecordAttachmentController
    @State private var setsReminder = false
    @State private var reminderDueAt: Date
    @State private var reminderRepeatOption: ReminderRepeatOption = .none
    @State private var reminderCustomIntervalDays = "20"
    @State private var reminderAdvanceDays: Set<Int> = [1, 0]
    @State private var linkedReminderID: UUID?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var selectionSheet: SelectionSheet?
    @State private var showsAdvancedReminderSettings = false
    @FocusState private var focusedField: FocusedField?

    init(record: HealthRecord?, initialPetID: UUID, sharedPet: FamilySharedPet? = nil) {
        self.record = record
        self.sharedPet = sharedPet
        let initialKind = record?.kind ?? .vaccine
        _petID = State(initialValue: record?.petID ?? initialPetID)
        _kind = State(initialValue: initialKind)
        _title = State(initialValue: record.map { L10n.dynamic($0.title) } ?? initialKind.defaultTitle)
        _occurredAt = State(initialValue: record?.occurredAt ?? Date())
        _providerName = State(initialValue: record?.providerName ?? "")
        _notes = State(initialValue: record?.localizedNotes ?? "")
        _attachments = State(initialValue: RecordAttachmentController(attachments: record?.attachments ?? []))
        _reminderDueAt = State(initialValue: Calendar.current.date(byAdding: .month, value: 1, to: Date())!)
        let initialCurrencyCode = record?.currencyCode
            ?? (record?.costCents == nil ? RegionalFormat.defaultCurrencyCode : "CNY")
        _currencyCode = State(initialValue: RegionalFormat.normalizedCurrencyCode(initialCurrencyCode))
        if let minorUnits = record?.costCents {
            _costAmount = State(
                initialValue: RegionalFormat.currencyInputString(
                    minorUnits: minorUnits,
                    code: initialCurrencyCode
                )
            )
        } else {
            _costAmount = State(initialValue: "")
        }
    }

    private var selectedSpecies: PetSpecies? {
        sharedPet?.pet.species ?? store.pets.first(where: { $0.id == petID })?.species
    }

    private var availableKinds: [RecordKind] {
        RecordKind.healthCases(for: selectedSpecies, preserving: record?.kind)
    }

    private func updateDefaultKind() {
        guard record == nil, !availableKinds.contains(kind) else { return }
        let usesDefaultTitle = title.isEmpty || title == kind.defaultTitle
        kind = selectedSpecies?.defaultRecordKind ?? .vaccine
        if usesDefaultTitle { title = kind.defaultTitle }
    }

    var body: some View {
        NavigationStack {
            Form {
                recordObjectSection
                recordContentSection
                supplementalInformationSection
                nextReminderSection
                attachmentsSection
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background)
            .background {
                KeyboardDismissTapBridge {
                    focusedField = nil
                }
            }
            .navigationTitle(record == nil ? "添加健康记录" : "编辑健康记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(
                            title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || isSaving || attachments.isLoadingAttachments
                        )
                }
            }
            .onChange(of: kind) { oldValue, newValue in
                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || title == oldValue.defaultTitle {
                    title = newValue.defaultTitle
                }
            }
            .onChange(of: title) { _, value in
                if value.count > 80 { title = String(value.prefix(80)) }
            }
            .onChange(of: notes) { _, value in
                if value.count > 5_000 { notes = String(value.prefix(5_000)) }
            }
            .recordAttachmentPresentations(attachments)
            .task {
                updateDefaultKind()
                restoreLinkedReminderIfNeeded()
            }
            .onChange(of: petID) { _, _ in updateDefaultKind() }
            .sheet(item: $selectionSheet) { sheet in
                selectionView(for: sheet)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showsAdvancedReminderSettings) {
                HealthRecordReminderSettingsView(
                    dueAt: $reminderDueAt,
                    repeatOption: $reminderRepeatOption,
                    customIntervalDays: $reminderCustomIntervalDays,
                    advanceDays: $reminderAdvanceDays
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .interactiveDismissDisabled(isSaving || attachments.isLoadingAttachments)
            .onChange(of: errorMessage) { _, message in
                if message != nil { ReviewPromptCenter.shared.noteError() }
            }
            .alert("无法保存", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "请检查填写内容。")
            }
        }
    }

    @ViewBuilder
    private var recordObjectSection: some View {
        if sharedPet == nil, record == nil, store.activePets.count > 1 {
            Section("记录对象") {
                Button {
                    focusedField = nil
                    selectionSheet = .pet
                } label: {
                    selectionRow(
                        title: "宠物档案",
                        value: store.pets.first(where: { $0.id == petID })?.name ?? L10n.string("未知")
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var recordContentSection: some View {
        Section("记录内容") {
            Button {
                focusedField = nil
                selectionSheet = .recordKind
            } label: {
                selectionRow(
                    title: "类型",
                    value: kind.displayName,
                    systemImage: kind.symbol
                )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 8) {
                Text("记录名称")
                TextField(kind.titlePrompt, text: $title)
                    .textInputAutocapitalization(.never)
                    .focused($focusedField, equals: .title)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                    .background(
                        theme.surfaceMuted,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
            }

            detailsEditor
            DatePicker("发生日期", selection: $occurredAt, in: ...Date(), displayedComponents: .date)
        }
    }

    private var supplementalInformationSection: some View {
        Section {
            TextField("医院/机构（选填）", text: $providerName)
                .focused($focusedField, equals: .provider)

            HStack {
                TextField("费用（选填）", text: $costAmount)
                    .keyboardType(.decimalPad)
                    .focused($focusedField, equals: .cost)
                Button {
                    focusedField = nil
                    selectionSheet = .currency
                } label: {
                    HStack(spacing: 7) {
                        Text(RegionalFormat.currencyPickerLabel(for: currencyCode))
                            .foregroundStyle(theme.accent)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("补充信息")
        } footer: {
            Text("记录会先安全保存在这台设备，开启 iCloud 后自动同步。")
        }
    }

    private var nextReminderSection: some View {
        Section {
            Toggle("设置下次提醒", isOn: $setsReminder)

            if setsReminder {
                DatePicker(
                    "提醒日期",
                    selection: $reminderDueAt,
                    in: min(reminderDueAt, Calendar.current.startOfDay(for: Date()))...,
                    displayedComponents: .date
                )

                Picker("常用周期", selection: $reminderRepeatOption) {
                    ForEach(quickReminderOptions) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.menu)

                Button {
                    focusedField = nil
                    showsAdvancedReminderSettings = true
                } label: {
                    selectionRow(
                        title: "更多设置",
                        value: L10n.date(reminderDueAt, dateStyle: .omitted, timeStyle: .shortened)
                    )
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("下次提醒")
        } footer: {
            if setsReminder {
                Text("提醒会关联到本条记录；时间、完整周期和提前通知可在更多设置中调整。")
            }
        }
    }

    private var quickReminderOptions: [ReminderRepeatOption] {
        var options: [ReminderRepeatOption] = [.none, .weekly, .every30Days, .monthly, .yearly]
        if !options.contains(reminderRepeatOption) {
            options.append(reminderRepeatOption)
        }
        return options
    }

    private var attachmentsSection: some View {
        Section {
            RecordAttachmentRows(controller: attachments, onRecognized: applyRecognition)
        } header: {
            Text("附件")
        } footer: {
            Text("最多 9 个、总计 75 MB。文字识别仅在点击扫描按钮后于本机进行；多张图片可连续识别，保存前请核对内容。")
        }
    }

    private var detailsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("详情")
            TextEditor(text: $notes)
                .focused($focusedField, equals: .details)
                .frame(minHeight: 112)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(
                    theme.surfaceMuted,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(alignment: .topLeading) {
                    if notes.isEmpty {
                        Text(selectedSpecies == .bird && (kind.isBirdCare || kind == .custom)
                             ? "记录食物、饮水、清洁情况或观察到的变化…"
                             : "详细记录症状、诊断、用药和医生建议…")
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
            }
        }
    }

    private func selectionRow(
        title: LocalizedStringKey,
        value: String,
        systemImage: String? = nil
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            if let systemImage {
                Image(systemName: systemImage)
                    .foregroundStyle(theme.accent)
            }
            Text(value)
                .foregroundStyle(theme.accent)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func selectionView(for sheet: SelectionSheet) -> some View {
        switch sheet {
        case .pet:
            HealthRecordPetSelectionView(pets: store.activePets, selection: $petID)
        case .recordKind:
            HealthRecordKindSelectionView(selection: $kind, kinds: availableKinds)
        case .currency:
            HealthRecordCurrencySelectionView(selection: $currencyCode)
        }
    }

    private var draft: HealthRecordDraft {
        HealthRecordDraft(
            petID: petID,
            kind: kind,
            title: title,
            occurredAt: occurredAt,
            providerName: providerName,
            costAmount: costAmount,
            currencyCode: currencyCode,
            notes: notes
        )
    }

    private func applyRecognition(_ result: MedicalRecordRecognitionResult) -> String {
        var draft = draft
        let message = draft.apply(result)
        title = draft.title
        providerName = draft.providerName
        costAmount = draft.costAmount
        notes = draft.notes
        return message
    }

    private func save() {
        Task {
            isSaving = true
            defer { isSaving = false }

            do {
                let writer = RecordWriter(store: store, familyStore: familyStore)
                let linkedReminder = setsReminder
                    ? LinkedReminderDraft(
                        dueAt: reminderDueAt,
                        repeatOption: reminderRepeatOption,
                        customIntervalDays: reminderCustomIntervalDays,
                        advanceDays: reminderAdvanceDays
                    )
                    : nil
                // Checked before the record is written, so nothing is half saved.
                _ = try linkedReminder?.intervalValue()
                var draft = draft
                draft.title = L10n.stored(title, original: record?.title)
                let recordID = try await writer.save(
                    draft,
                    replacing: record,
                    attachments: attachments.attachments,
                    sharedPet: sharedPet
                )
                try await writer.saveLinkedReminder(
                    linkedReminder,
                    replacing: linkedReminderID,
                    recordID: recordID,
                    record: draft,
                    sharedPet: sharedPet
                )
                if sharedPet == nil {
                    familyStore.selectPrivatePet()
                }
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

    private func restoreLinkedReminderIfNeeded() {
        guard let record, linkedReminderID == nil else { return }
        let reminders = sharedPet?.reminders ?? store.reminders
        guard let reminder = reminders.first(where: { $0.sourceRecordID == record.id && $0.isEnabled }) else {
            return
        }
        linkedReminderID = reminder.id
        setsReminder = true
        reminderDueAt = reminder.dueAt
        reminderRepeatOption = ReminderRepeatOption(reminder: reminder)
        if reminderRepeatOption == .customDays, let intervalValue = reminder.intervalValue {
            reminderCustomIntervalDays = String(intervalValue)
        }
        reminderAdvanceDays = Set(reminder.advanceDays)
    }

    nonisolated static func pdfThumbnail(from data: Data) -> UIImage? {
        guard let document = PDFDocument(data: data), let page = document.page(at: 0) else { return nil }
        return page.thumbnail(of: CGSize(width: 360, height: 360), for: .mediaBox)
    }

    struct ProcessedCaseImage: Sendable {
        let data: Data
        let sourceByteCount: Int
    }

    nonisolated static func processCaseImage(_ data: Data) throws -> ProcessedCaseImage {
        guard data.count <= HealthRecordAttachmentPolicy.maximumImageSourceBytes else {
            throw HealthRecordAttachmentValidationError.imageSourceTooLarge
        }
        guard let image = UIImage(data: data) else {
            throw HealthRecordAttachmentValidationError.unreadableImage
        }
        let currentMaximum = max(image.size.width, image.size.height)
        let pixelCount = image.size.width * image.size.height
        guard currentMaximum > 0, pixelCount <= 80_000_000 else {
            throw HealthRecordAttachmentValidationError.imageSourceTooLarge
        }

        let startingDimension = min(
            currentMaximum,
            CGFloat(HealthRecordAttachmentPolicy.maximumImageDimension)
        )
        let dimensionCandidates = [startingDimension, startingDimension * 0.82, startingDimension * 0.67]
        let compressionQualities: [CGFloat] = [0.86, 0.76, 0.66, 0.54]
        var smallestData: Data?

        for maximumDimension in dimensionCandidates {
            let ratio = maximumDimension / currentMaximum
            let targetSize = CGSize(
                width: max(1, image.size.width * ratio),
                height: max(1, image.size.height * ratio)
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let resized = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                UIColor.white.setFill()
                UIRectFill(CGRect(origin: .zero, size: targetSize))
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }

            for quality in compressionQualities {
                guard let candidate = resized.jpegData(compressionQuality: quality) else { continue }
                if smallestData == nil || candidate.count < smallestData!.count {
                    smallestData = candidate
                }
                if candidate.count <= HealthRecordAttachmentPolicy.preferredStoredImageBytes {
                    return ProcessedCaseImage(data: candidate, sourceByteCount: data.count)
                }
            }
        }

        guard let smallestData,
              smallestData.count <= HealthRecordAttachmentPolicy.maximumStoredImageBytes else {
            throw HealthRecordAttachmentValidationError.imageTooLarge
        }
        return ProcessedCaseImage(data: smallestData, sourceByteCount: data.count)
    }
}
