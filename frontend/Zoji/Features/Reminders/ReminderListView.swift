import SwiftUI

struct ReminderListView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @State private var editor: ReminderEditorPresentation?
    @State private var reminderPendingDeletion: ReminderItem?
    @State private var completingReminderIDs: Set<UUID> = []
    @State private var completionMessage: String?
    @State private var completionFeedbackTrigger = 0
    @State private var showsCarePlanTemplates = false
    @Binding private var notificationRoute: ReminderNotificationRoute?

    init(notificationRoute: Binding<ReminderNotificationRoute?> = .constant(nil)) {
        _notificationRoute = notificationRoute
    }

    private var selectedPet: SelectedPet? { store.selectedPet(using: familyStore) }
    private var selectablePets: [SelectedPet] { store.selectablePets(using: familyStore) }
    private var activeReminders: [ReminderItem] { selectedPet?.reminders ?? [] }

    var body: some View {
        @Bindable var store = store

        List {
            if selectablePets.count > 1 {
                Section("宠物") {
                    reminderPetSwitcher
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                }
            }

            if selectedPet?.isShared == false {
                Section("快捷计划") {
                Button {
                    showsCarePlanTemplates = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wand.and.stars")
                            .font(.headline)
                            .foregroundStyle(theme.accent)
                            .frame(width: 40, height: 40)
                            .background(theme.accentSoft, in: Circle())

                        VStack(alignment: .leading, spacing: 4) {
                            Text(selectedPet?.pet.species == .bird ? "鸟类日常照护" : "疫苗与驱虫计划模板")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text("一次生成多项提醒，可逐项选择")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.activePets.isEmpty)
                }
            }

            if activeReminders.isEmpty {
                ContentUnavailableView {
                    Label("暂无提醒", systemImage: "bell.badge")
                } description: {
                    Text(selectedPet?.pet.species == .bird
                         ? "添加喂食、换水、笼舍清洁或复诊提醒，Zoji 会按时通知你。"
                         : "添加疫苗、驱虫、复诊或日常护理提醒。")
                } actions: {
                    Button("添加提醒") {
                        presentNewReminder()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedPet == nil || selectedPet?.canEdit == false)
                }
                .listRowBackground(Color.clear)
            } else {
                let overdue = activeReminders.filter(\.isOverdue)
                let upcoming = activeReminders.filter { !$0.isOverdue }

                if !overdue.isEmpty {
                    reminderSection(title: "已逾期", reminders: overdue)
                }
                if !upcoming.isEmpty {
                    reminderSection(title: "接下来", reminders: upcoming)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("健康提醒")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    presentNewReminder()
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(selectedPet == nil || selectedPet?.canEdit == false)
                .accessibilityLabel("添加提醒")
            }
        }
        .sheet(item: $editor) { presentation in
            ReminderEditorView(
                reminder: presentation.reminder,
                initialPetID: presentation.petID,
                sharedPet: presentation.sharedPet
            )
                .environment(store)
        }
        .sheet(isPresented: $showsCarePlanTemplates) {
            CarePlanTemplatePickerView(initialPetID: store.selectedPetID)
                .environment(store)
        }
        .alert(
            "删除这条提醒？",
            isPresented: Binding(
                get: { reminderPendingDeletion != nil },
                set: { if !$0 { reminderPendingDeletion = nil } }
            )
        ) {
            Button("取消", role: .cancel) { reminderPendingDeletion = nil }
            Button("删除提醒", role: .destructive) {
                guard let reminder = reminderPendingDeletion else { return }
                deleteReminder(reminder)
            }
        }
        .alert("提醒操作失败", isPresented: Binding(
            get: { store.reminderPersistenceMessage != nil },
            set: { if !$0 { store.reminderPersistenceMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(store.reminderPersistenceMessage ?? "请稍后再试。")
        }
        .overlay(alignment: .top) {
            TransientSuccessBanner(message: $completionMessage)
        }
        .sensoryFeedback(.success, trigger: completionFeedbackTrigger)
        .task(id: notificationRoute?.deliveryID) {
            guard let notificationRoute else { return }
            presentNotificationReminder(notificationRoute)
        }
    }

    private func presentNewReminder() {
        editor = ReminderEditorPresentation(
            reminder: nil,
            petID: selectedPet?.pet.id,
            sharedPet: selectedPet?.sharedPet
        )
    }

    private func presentNotificationReminder(_ route: ReminderNotificationRoute) {
        if let reminder = store.reminders.first(where: { $0.id == route.reminderID }) {
            editor = ReminderEditorPresentation(
                reminder: reminder,
                petID: route.petID,
                sharedPet: nil
            )
            return
        }
        for sharedPet in familyStore.sharedPets {
            if let reminder = sharedPet.reminders.first(where: { $0.id == route.reminderID }) {
                editor = ReminderEditorPresentation(
                    reminder: reminder,
                    petID: route.petID,
                    sharedPet: sharedPet
                )
                return
            }
        }
    }

    @ViewBuilder
    private func reminderSection(title: String, reminders: [ReminderItem]) -> some View {
        Section {
            ForEach(reminders) { reminder in
                let completionLocked = reminder.isCompletionLocked()
                HStack(spacing: 12) {
                    Button {
                        editor = ReminderEditorPresentation(
                            reminder: reminder,
                            petID: reminder.petID,
                            sharedPet: selectedPet?.sharedPet
                        )
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: reminder.kind.symbol)
                                .font(.headline)
                                .foregroundStyle(reminder.isOverdue ? theme.warning : theme.accent)
                                .frame(width: 40, height: 40)
                                .background(
                                    (reminder.isOverdue ? theme.warning : theme.accent).opacity(0.12),
                                    in: Circle()
                                )

                            VStack(alignment: .leading, spacing: 4) {
                                Text(L10n.dynamic(reminder.title))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(reminderDateText(reminder.dueAt))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.82)
                                    if reminder.scheduleType != .oneOff {
                                        Text(ReminderRepeatOption.displayName(for: reminder))
                                            .lineLimit(1)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(reminder.isOverdue ? theme.warning : .secondary)
                            }

                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(selectedPet?.canEdit == false)

                    if selectedPet?.canEdit == true {
                        Button {
                            completeReminder(reminder)
                        } label: {
                            if completingReminderIDs.contains(reminder.id) {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text(completionLocked ? "已完成" : "完成")
                            }
                        }
                        .disabled(completingReminderIDs.contains(reminder.id) || completionLocked)
                        .frame(minWidth: 48)
                        .fixedSize(horizontal: true, vertical: false)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Text(completionLocked ? "已完成" : "待办")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions(edge: .trailing) {
                    if selectedPet?.canEdit == true {
                        Button(role: .destructive) {
                            reminderPendingDeletion = reminder
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
        } header: {
            Text(L10n.dynamic(title))
        }
    }

    private var reminderPetSwitcher: some View {
        SelectedPetSwitcher(
            pets: selectablePets,
            selectedID: selectedPet?.id,
            style: .capsule,
            purpose: .reminders,
            onSelect: { selection in
                withAnimation(.snappy(duration: 0.25)) {
                    store.select(selection, using: familyStore)
                }
            }
        )
    }

    private func reminderDateText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.component(.year, from: date) == calendar.component(.year, from: Date()) {
            return date.formatted(
                .dateTime
                    .month(.abbreviated)
                    .day()
                    .hour()
                    .minute()
                    .locale(L10n.locale)
            )
        }
        return date.formatted(
            .dateTime
                .year()
                .month(.abbreviated)
                .day()
                .hour()
                .minute()
                .locale(L10n.locale)
        )
    }

    private func completeReminder(_ reminder: ReminderItem) {
        guard !reminder.isCompletionLocked() else { return }
        completingReminderIDs.insert(reminder.id)
        Task {
            defer { completingReminderIDs.remove(reminder.id) }
            do {
                let nextDueAt: Date?
                if let sharedPet = selectedPet?.sharedPet {
                    nextDueAt = try await familyStore.completeReminder(reminder, in: sharedPet)
                } else {
                    nextDueAt = try await store.completeReminder(id: reminder.id)
                }
                if let nextDueAt {
                    showCompletion(
                        String(localized: "本次已记录，下次提醒：\(L10n.date(nextDueAt, dateStyle: .long, timeStyle: .shortened))。", locale: L10n.locale)
                    )
                } else {
                    showCompletion(L10n.string("这条一次性提醒已完成，可在健康时间线中查看记录。"))
                }
            } catch {
                store.reminderPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func deleteReminder(_ reminder: ReminderItem) {
        Task {
            defer { reminderPendingDeletion = nil }
            do {
                if let sharedPet = selectedPet?.sharedPet {
                    try await familyStore.deleteReminder(reminder, in: sharedPet)
                } else {
                    try await store.deleteReminder(id: reminder.id)
                }
            } catch {
                store.reminderPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func showCompletion(_ message: String) {
        withAnimation(.snappy(duration: 0.28)) {
            completionMessage = message
        }
        completionFeedbackTrigger += 1
    }
}
