import SwiftUI

struct ReminderEditorView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.dismiss) private var dismiss

    let reminder: ReminderItem?
    private let sharedPet: FamilySharedPet?
    @State private var petID: UUID?
    @State private var title: String
    @State private var kind: RecordKind
    @State private var dueAt: Date
    @State private var repeatOption: ReminderRepeatOption
    @State private var customIntervalDays: String
    @State private var advanceDays: Set<Int>
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var completionFlow = ReminderCompletionFlow()

    init(reminder: ReminderItem?, initialPetID: UUID?, sharedPet: FamilySharedPet? = nil) {
        self.reminder = reminder
        self.sharedPet = sharedPet
        _petID = State(initialValue: reminder?.petID ?? initialPetID)
        _title = State(initialValue: reminder.map { L10n.dynamic($0.title) } ?? RecordKind.vaccine.defaultTitle)
        _kind = State(initialValue: reminder?.kind ?? .vaccine)
        _dueAt = State(initialValue: reminder?.dueAt
            ?? Calendar.current.date(byAdding: .day, value: 7, to: Date())!)
        _repeatOption = State(initialValue: reminder.map(ReminderRepeatOption.init(reminder:)) ?? .none)
        _customIntervalDays = State(initialValue: String(
            reminder?.scheduleType == .intervalDays
                ? reminder?.intervalValue ?? 20
                : 20
        ))
        _advanceDays = State(initialValue: Set(reminder?.advanceDays ?? [1, 0]))
    }

    private var selectedSpecies: PetSpecies? {
        sharedPet?.pet.species ?? store.pets.first(where: { $0.id == petID })?.species
    }

    private var availableKinds: [RecordKind] {
        RecordKind.healthCases(for: selectedSpecies, preserving: reminder?.kind)
    }

    private func updateDefaultKind() {
        guard reminder == nil, !availableKinds.contains(kind) else { return }
        let usesDefaultTitle = title.isEmpty || title == kind.defaultTitle
        kind = selectedSpecies?.defaultRecordKind ?? .vaccine
        if usesDefaultTitle { title = kind.defaultTitle }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let reminder {
                    ReminderLastCompletionSection(
                        reminder: reminder,
                        sharedPet: sharedPet,
                        flow: completionFlow,
                        // The fields below still hold the completed state, and
                        // saving them would bring it back.
                        onUndone: { dismiss() }
                    )
                }

                Section("提醒对象") {
                    if let sharedPet {
                        LabeledContent("宠物") {
                            Text(sharedPet.pet.name)
                                .foregroundStyle(.secondary)
                        }
                    } else if reminder?.sourceRecordID != nil {
                        LabeledContent("宠物") {
                            Text(store.pets.first(where: { $0.id == petID })?.name ?? "未知")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("宠物", selection: $petID) {
                            ForEach(store.activePets) { pet in
                                Text(pet.name).tag(Optional(pet.id))
                            }
                        }
                    }
                }

                Section("提醒内容") {
                    Picker("类型", selection: $kind) {
                        ForEach(availableKinds, id: \.self) { kind in
                            Label(kind.displayName, systemImage: kind.symbol).tag(kind)
                        }
                    }
                    TextField("提醒名称", text: $title)
                    DatePicker(
                        "日期",
                        selection: $dueAt,
                        in: earliestDueDay...,
                        displayedComponents: .date
                    )
                }

                Section("重复") {
                    Picker("重复周期", selection: $repeatOption) {
                        ForEach(ReminderRepeatOption.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    if repeatOption == .customDays {
                        HStack {
                            Text("间隔天数")
                            Spacer()
                            TextField("20", text: $customIntervalDays)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 72)
                            Text("天")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("通知时间") {
                    DatePicker(
                        "提醒时间",
                        selection: $dueAt,
                        displayedComponents: .hourAndMinute
                    )
                    ForEach([7, 3, 1, 0], id: \.self) { day in
                        Toggle(day == 0 ? "当天" : "提前 \(day) 天", isOn: Binding(
                            get: { advanceDays.contains(day) },
                            set: { isOn in
                                if isOn {
                                    advanceDays.insert(day)
                                } else {
                                    advanceDays.remove(day)
                                }
                            }
                        ))
                    }
                    Text(sharedPet?.notifiesHere == false
                         ? "至少选择一个提前日期。"
                         : "系统会在所选时间发送通知。至少选择一个提前日期。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .reminderCompletionFlow(completionFlow, showsBanner: false)
            .navigationTitle(reminder == nil ? "添加提醒" : "编辑提醒")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { updateDefaultKind() }
            .onChange(of: petID) { _, _ in updateDefaultKind() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                        .disabled(
                            isSaving
                                || petID == nil
                                || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || advanceDays.isEmpty
                                || !isCustomIntervalValid
                        )
                }
            }
            .onChange(of: kind) { oldKind, newKind in
                if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || title == oldKind.defaultTitle {
                    title = newKind.defaultTitle
                }
            }
            .alert("无法保存提醒", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "请稍后再试。")
            }
        }
    }

    /// Today, or the date an overdue reminder already has.
    private var earliestDueDay: Date {
        min(reminder?.dueAt ?? .distantFuture, Calendar.current.startOfDay(for: Date()))
    }

    /// The date to save. If the reminder was completed or undone while this page
    /// was open and the date was not touched here, the newer one is kept.
    private var dueAtToSave: Date {
        guard let reminder, dueAt == reminder.dueAt else { return dueAt }
        let live = sharedPet.map { shared in
            familyStore.sharedPets.first { $0.id == shared.id }?.reminders ?? []
        } ?? store.reminders
        guard let current = live.first(where: { $0.id == reminder.id }), current.dueAt != reminder.dueAt else {
            return dueAt
        }
        return current.dueAt
    }

    private var titleToSave: String {
        L10n.stored(title, original: reminder?.title)
    }

    private func save() {
        guard let petID else { return }
        let dueAt = dueAtToSave
        isSaving = true
        Task {
            do {
                if let sharedPet {
                    let normalizedReminder = ReminderItem(
                        id: reminder?.id ?? UUID(),
                        petID: petID,
                        sourceRecordID: reminder?.sourceRecordID,
                        title: titleToSave.trimmingCharacters(in: .whitespacesAndNewlines),
                        kind: kind,
                        dueAt: dueAt,
                        scheduleType: repeatOption.scheduleType,
                        intervalValue: selectedIntervalValue,
                        advanceDays: Array(advanceDays).sorted(by: >),
                        isEnabled: reminder?.staysFinished(as: repeatOption.scheduleType, dueAt: dueAt) != true,
                        lastCompletedAt: reminder?.lastCompletedAt
                    )
                    try await familyStore.saveReminder(normalizedReminder, in: sharedPet)
                } else if let reminder {
                    try await store.updateReminder(
                        id: reminder.id,
                        petID: petID,
                        title: titleToSave,
                        kind: kind,
                        dueAt: dueAt,
                        scheduleType: repeatOption.scheduleType,
                        intervalValue: selectedIntervalValue,
                        advanceDays: Array(advanceDays)
                    )
                    familyStore.selectPrivatePet()
                } else {
                    try await store.addReminder(
                        petID: petID,
                        title: titleToSave,
                        kind: kind,
                        dueAt: dueAt,
                        scheduleType: repeatOption.scheduleType,
                        intervalValue: selectedIntervalValue,
                        advanceDays: Array(advanceDays)
                    )
                    familyStore.selectPrivatePet()
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }

    private var selectedIntervalValue: Int? {
        repeatOption == .customDays ? Int(customIntervalDays) : repeatOption.intervalValue
    }

    private var isCustomIntervalValid: Bool {
        guard repeatOption == .customDays else { return true }
        guard let days = Int(customIntervalDays) else { return false }
        return (1 ... 3650).contains(days)
    }
}

struct ReminderEditorPresentation: Identifiable {
    let id = UUID()
    let reminder: ReminderItem?
    let petID: UUID?
    let sharedPet: FamilySharedPet?

    init(reminder: ReminderItem?, petID: UUID?, sharedPet: FamilySharedPet? = nil) {
        self.reminder = reminder
        self.petID = petID
        self.sharedPet = sharedPet
    }
}

enum ReminderRepeatOption: String, CaseIterable, Identifiable {
    case none
    case weekly
    case every30Days
    case customDays
    case monthly
    case quarterly
    case halfYear
    case yearly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: L10n.string("不重复")
        case .weekly: L10n.string("每周")
        case .every30Days: L10n.string("每 30 天")
        case .customDays: L10n.string("自定义天数")
        case .monthly: L10n.string("每月")
        case .quarterly: L10n.string("每 3 个月")
        case .halfYear: L10n.string("每半年")
        case .yearly: L10n.string("每年")
        }
    }

    var scheduleType: ScheduleType {
        switch self {
        case .none: .oneOff
        case .weekly, .every30Days, .customDays: .intervalDays
        case .monthly, .quarterly, .halfYear: .calendarMonths
        case .yearly: .calendarYears
        }
    }

    var intervalValue: Int? {
        switch self {
        case .none: nil
        case .weekly: 7
        case .every30Days: 30
        case .customDays: nil
        case .monthly: 1
        case .quarterly: 3
        case .halfYear: 6
        case .yearly: 1
        }
    }

    init(reminder: ReminderItem) {
        switch (reminder.scheduleType, reminder.intervalValue) {
        case (.intervalDays, 7): self = .weekly
        case (.intervalDays, 30): self = .every30Days
        case (.intervalDays, _): self = .customDays
        case (.calendarMonths, 1), (.preset, 1): self = .monthly
        case (.calendarMonths, 3), (.preset, 3): self = .quarterly
        case (.calendarMonths, 6), (.preset, 6): self = .halfYear
        case (.calendarYears, 1): self = .yearly
        default: self = .none
        }
    }

    static func displayName(for reminder: ReminderItem) -> String {
        let option = ReminderRepeatOption(reminder: reminder)
        if option == .customDays, let intervalValue = reminder.intervalValue {
            if intervalValue == 1 { return L10n.string("每天") }
            return String(localized: "每 \(intervalValue) 天", locale: L10n.locale)
        }
        return option.displayName
    }
}
