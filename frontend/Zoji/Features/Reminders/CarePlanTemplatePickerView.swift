import SwiftUI

struct CarePlanTemplatePickerView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.dismiss) private var dismiss

    @State private var petID: UUID?
    @State private var selectedTemplate: CarePlanTemplate?
    @State private var selectedStepIDs: Set<String> = []
    @State private var startDate = Calendar.current.startOfDay(for: Date())
    @State private var notificationTime = Date()
    @State private var isSaving = false
    @State private var resultTitle = ""
    @State private var resultMessage: String?
    @State private var dismissAfterResult = false
    @State private var showsPetSelection = false

    init(initialPetID: UUID?) {
        _petID = State(initialValue: initialPetID)
    }

    private var selectedPet: Pet? {
        store.pets.first { $0.id == petID }
    }

    private var availableTemplates: [CarePlanTemplate] {
        guard let selectedPet else { return [] }
        return CarePlanTemplateCatalog.templates(for: selectedPet.species)
            .sorted { first, second in
                let firstRecommended = CarePlanTemplateCatalog.isRecommended(first, for: selectedPet)
                let secondRecommended = CarePlanTemplateCatalog.isRecommended(second, for: selectedPet)
                return firstRecommended && !secondRecommended
            }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("计划对象") {
                    Button {
                        showsPetSelection = true
                    } label: {
                        HStack(spacing: 12) {
                            if let selectedPet {
                                PetAvatarView(
                                    avatarData: selectedPet.avatarData,
                                    avatarPresetID: selectedPet.avatarPresetID,
                                    fallbackSymbol: selectedPet.avatarSymbol,
                                    size: 36
                                )
                                Text(selectedPet.name)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            } else {
                                Label("选择宠物", systemImage: "pawprint")
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if let selectedTemplate {
                    templateDetail(selectedTemplate)
                } else if availableTemplates.isEmpty {
                    ContentUnavailableView(
                        "暂无适用模板",
                        systemImage: "pawprint",
                        description: Text("当前宠物可以使用右上角加号创建自定义提醒。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    Section("选择模板") {
                        ForEach(availableTemplates) { template in
                            templateButton(template)
                        }
                    }

                    if selectedPet?.species != .bird {
                        Section {
                            Label("模板只用于安排日程，不代替兽医诊疗。疫苗品种、针数、间隔和驱虫频率请以兽医、产品说明及当地规定为准。", systemImage: "cross.case")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(selectedTemplate == nil ? "照护计划模板" : "确认计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if selectedTemplate == nil {
                        Button("取消") { dismiss() }
                            .disabled(isSaving)
                    } else {
                        Button {
                            withAnimation(.snappy) {
                                self.selectedTemplate = nil
                                selectedStepIDs = []
                            }
                        } label: {
                            Label("返回", systemImage: "chevron.left")
                        }
                        .disabled(isSaving)
                    }
                }

                if selectedTemplate != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("创建计划") { savePlan() }
                            .fontWeight(.semibold)
                            .disabled(isSaving || selectedStepIDs.isEmpty || petID == nil)
                    }
                }
            }
            .onChange(of: petID) { _, _ in
                selectedTemplate = nil
                selectedStepIDs = []
            }
            .sheet(isPresented: $showsPetSelection) {
                CarePlanPetSelectionView(pets: store.activePets, selection: $petID)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .alert(resultTitle, isPresented: Binding(
                get: { resultMessage != nil },
                set: { if !$0 { resultMessage = nil } }
            )) {
                Button("知道了") {
                    if dismissAfterResult {
                        dismiss()
                    }
                }
            } message: {
                Text(resultMessage ?? "")
            }
        }
    }

    private func templateButton(_ template: CarePlanTemplate) -> some View {
        Button {
            select(template)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: template.symbol)
                    .font(.headline)
                    .foregroundStyle(theme.accent)
                    .frame(width: 42, height: 42)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text(template.localizedTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let selectedPet,
                       CarePlanTemplateCatalog.isRecommended(template, for: selectedPet) {
                        Text("推荐")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.accentSoft, in: Capsule())
                    }
                    Text(template.localizedSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("包含 \(template.steps.count) 项")
                        .font(.caption2)
                        .foregroundStyle(theme.accent)
                }

                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func templateDetail(_ template: CarePlanTemplate) -> some View {
        Section {
            Label(template.localizedTitle, systemImage: template.symbol)
                .font(.headline)
                .foregroundStyle(theme.accent)
            Text(template.localizedSummary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            DatePicker(
                "首次计划日期",
                selection: $startDate,
                in: Calendar.current.startOfDay(for: Date())...,
                displayedComponents: .date
            )
            DatePicker(
                "提醒时间",
                selection: $notificationTime,
                displayedComponents: .hourAndMinute
            )
        }

        Section("计划项目") {
            ForEach(template.steps) { step in
                Toggle(isOn: Binding(
                    get: { selectedStepIDs.contains(step.id) },
                    set: { isSelected in
                        if isSelected {
                            selectedStepIDs.insert(step.id)
                        } else {
                            selectedStepIDs.remove(step.id)
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.localizedTitle)
                            .foregroundStyle(.primary)
                        HStack(spacing: 5) {
                            Text(L10n.date(step.dueDate(from: startDate), dateStyle: .abbreviated, timeStyle: .omitted))
                            if step.scheduleType != .oneOff {
                                Text("·")
                                Text(step.scheduleDescription)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                .tint(theme.accent)
            }
        }

        if template.species != .bird {
            Section {
                Label("模板只用于安排日程，不代替兽医诊疗。疫苗品种、针数、间隔和驱虫频率请以兽医、产品说明及当地规定为准。", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func select(_ template: CarePlanTemplate) {
        selectedTemplate = template
        selectedStepIDs = Set(template.steps.map(\.id))
        if let selectedPet {
            startDate = CarePlanTemplateCatalog.suggestedStartDate(for: selectedPet, template: template)
        }
    }

    private func savePlan() {
        guard let petID, let selectedTemplate else { return }
        isSaving = true
        Task {
            do {
                let count = try await store.addCarePlan(
                    petID: petID,
                    template: selectedTemplate,
                    startDate: startDate,
                    notificationTime: notificationTime,
                    selectedStepIDs: selectedStepIDs
                )
                familyStore.selectPrivatePet()
                resultTitle = L10n.string("计划已创建")
                resultMessage = String(localized: "已添加 \(count) 项健康提醒。之后完成任一提醒时，会自动生成对应的健康记录。", locale: L10n.locale)
                dismissAfterResult = true
            } catch {
                resultTitle = L10n.string("无法创建计划")
                resultMessage = error.localizedDescription
                dismissAfterResult = false
            }
            isSaving = false
        }
    }
}

struct CarePlanPetSelectionView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    let pets: [Pet]
    @Binding var selection: UUID?

    var body: some View {
        NavigationStack {
            List(pets) { pet in
                Button {
                    selection = pet.id
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        PetAvatarView(
                            avatarData: pet.avatarData,
                            avatarPresetID: pet.avatarPresetID,
                            fallbackSymbol: pet.avatarSymbol,
                            size: 38
                        )
                        Text(pet.name)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        if selection == pet.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("选择宠物")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
