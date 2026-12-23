import SwiftUI

struct FamilySharedPetDetailView: View {
    let sharedPet: FamilySharedPet
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    @State private var recordEditor: HealthRecordEditorPresentation?
    @State private var lifeRecordEditor: HealthRecordEditorPresentation?
    @State private var reminderEditor: ReminderEditorPresentation?
    @State private var showsPetEditor = false
    @State private var completingReminderIDs: Set<UUID> = []
    @State private var operationMessage: String?
    @State private var reminderCompletionMessage: String?
    @State private var reminderCompletionFeedbackTrigger = 0
    @State private var showsLeaveConfirmation = false
    @State private var isLeavingShare = false
    @State private var recordPendingDeletion: HealthRecord?
    @State private var reminderPendingDeletion: ReminderItem?

    private var currentSharedPet: FamilySharedPet {
        familyStore.sharedPets.first(where: { $0.id == sharedPet.id }) ?? sharedPet
    }

    var body: some View {
        let sharedPet = currentSharedPet
        List {
            Section {
                VStack(spacing: 12) {
                    PetAvatarView(
                        avatarData: sharedPet.pet.avatarData,
                        avatarPresetID: sharedPet.pet.avatarPresetID,
                        fallbackSymbol: sharedPet.pet.avatarSymbol,
                        size: 84
                    )
                    Text(sharedPet.pet.name)
                        .font(.title2.bold())
                    Label("家庭共享 · \(sharedPet.role.displayName)", systemImage: sharedPet.role.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.accentSoft, in: Capsule())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }

            Section("基本资料") {
                LabeledContent("类别", value: sharedPet.pet.species.displayName)
                if let breed = sharedPet.pet.localizedBreed, !breed.isEmpty {
                    LabeledContent("品种", value: breed)
                }
                if let sex = sharedPet.pet.sex {
                    LabeledContent("性别", value: sex.displayName)
                }
                if let birthday = sharedPet.pet.birthday {
                    LabeledContent("生日", value: L10n.date(birthday, dateStyle: .long, timeStyle: .omitted))
                }
                if let weight = sharedPet.pet.weightKilograms {
                    LabeledContent("体重", value: RegionalFormat.massString(fromKilograms: weight, species: sharedPet.pet.species))
                }
                if sharedPet.canEdit {
                    Button {
                        showsPetEditor = true
                    } label: {
                        Label("编辑宠物资料", systemImage: "pencil")
                    }
                }
            }

            Section {
                if sharedPet.caregivers.isEmpty {
                    Text("Apple 暂未提供其他成员的显示信息。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sharedPet.caregivers.filter { $0.status != .removed }) { member in
                        HStack(spacing: 12) {
                            Image(systemName: member.role == .owner ? "crown.fill" : "person.fill")
                                .foregroundStyle(theme.accent)
                                .frame(width: 36, height: 36)
                                .background(theme.accentSoft, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(member.isCurrentUser
                                    ? (L10n.usesEnglish
                                        ? "\(L10n.dynamic(member.displayName)) (Me)"
                                        : "\(L10n.dynamic(member.displayName))（我）")
                                    : L10n.dynamic(member.displayName))
                                    .font(.headline)
                                Text(member.accessSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("共同照护者")
            } footer: {
                Text("这里只显示 Apple 为这只宠物提供的成员身份，不展示手机号、邮箱或 Apple ID。")
            }

            Section("记录") {
                if sharedPet.records.isEmpty {
                    Text("暂无记录")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sharedPet.records.sorted { $0.occurredAt > $1.occurredAt }) { record in
                        NavigationLink {
                            FamilySharedRecordDetailView(sharedPet: sharedPet, recordID: record.id)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: record.kind.symbol)
                                    .foregroundStyle(theme.accent)
                                    .frame(width: 36, height: 36)
                                    .background(theme.accentSoft, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L10n.dynamic(record.title))
                                        .font(.headline)
                                    Text(L10n.date(record.occurredAt, dateStyle: .abbreviated, timeStyle: .omitted))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if sharedPet.canEdit {
                                Button(role: .destructive) {
                                    recordPendingDeletion = record
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    let presentation = HealthRecordEditorPresentation(record: record, petID: record.petID)
                                    if record.kind == .life {
                                        lifeRecordEditor = presentation
                                    } else {
                                        recordEditor = presentation
                                    }
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .tint(theme.accent)
                            }
                        }
                    }
                }
                if sharedPet.canEdit {
                    Menu {
                        Button {
                            lifeRecordEditor = HealthRecordEditorPresentation(record: nil, petID: sharedPet.pet.id)
                        } label: {
                            Label("记录生活", systemImage: "camera.fill")
                        }
                        Button {
                            recordEditor = HealthRecordEditorPresentation(record: nil, petID: sharedPet.pet.id)
                        } label: {
                            Label("添加健康记录", systemImage: "heart.text.clipboard")
                        }
                    } label: {
                        Label("新增记录", systemImage: "plus")
                    }
                }
            }

            Section("提醒") {
                if sharedPet.reminders.isEmpty {
                    Text("暂无提醒")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sharedPet.reminders.sorted { $0.dueAt < $1.dueAt }) { reminder in
                        HStack(spacing: 12) {
                            Image(systemName: reminder.kind.symbol)
                                .foregroundStyle(theme.accent)
                                .frame(width: 36, height: 36)
                                .background(theme.accentSoft, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.dynamic(reminder.title))
                                    .font(.headline)
                                Text(L10n.date(reminder.dueAt, dateStyle: .long, timeStyle: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if sharedPet.canEdit, reminder.isEnabled {
                                Button {
                                    complete(reminder, in: sharedPet)
                                } label: {
                                    if completingReminderIDs.contains(reminder.id) {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text(reminder.isCompletionLocked() ? "本期已完成" : "完成")
                                    }
                                }
                                .disabled(completingReminderIDs.contains(reminder.id) || reminder.isCompletionLocked())
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                Text(reminder.isEnabled ? "待办" : "已完成")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard sharedPet.canEdit else { return }
                            reminderEditor = ReminderEditorPresentation(reminder: reminder, petID: reminder.petID)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if sharedPet.canEdit {
                                Button(role: .destructive) {
                                    reminderPendingDeletion = reminder
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                if sharedPet.canEdit {
                    Button {
                        reminderEditor = ReminderEditorPresentation(reminder: nil, petID: sharedPet.pet.id)
                    } label: {
                        Label("添加提醒", systemImage: "plus")
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    showsLeaveConfirmation = true
                } label: {
                    HStack {
                        Label("退出这只宠物的共享", systemImage: "rectangle.portrait.and.arrow.right")
                        Spacer()
                        if isLeavingShare {
                            ProgressView()
                        }
                    }
                }
                .disabled(isLeavingShare)
            } footer: {
                Text("退出后，这只宠物会从你的爪记中移除；不会删除主人保存的宠物资料，也不会影响其他家庭成员。")
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle(sharedPet.pet.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            try? await familyStore.refresh(sharedPet)
        }
        .sheet(isPresented: $showsPetEditor) {
            PetEditorView(pet: sharedPet.pet, sharedPet: sharedPet)
        }
        .sheet(item: $recordEditor) { presentation in
            HealthRecordEditorView(
                record: presentation.record,
                initialPetID: presentation.petID,
                sharedPet: sharedPet
            )
        }
        .sheet(item: $lifeRecordEditor) { presentation in
            LifeRecordEditorView(
                record: presentation.record,
                initialPetID: presentation.petID,
                sharedPet: sharedPet
            )
        }
        .sheet(item: $reminderEditor) { presentation in
            ReminderEditorView(
                reminder: presentation.reminder,
                initialPetID: presentation.petID,
                sharedPet: sharedPet
            )
        }
        .alert(
            "删除“\(recordPendingDeletion?.title ?? "这条记录")”？",
            isPresented: Binding(
                get: { recordPendingDeletion != nil },
                set: { if !$0 { recordPendingDeletion = nil } }
            )
        ) {
            Button("取消", role: .cancel) { recordPendingDeletion = nil }
            Button("删除记录", role: .destructive) {
                guard let record = recordPendingDeletion else { return }
                recordPendingDeletion = nil
                Task {
                    do {
                        try await familyStore.deleteHealthRecord(record, in: sharedPet)
                    } catch {
                        operationMessage = error.localizedDescription
                    }
                }
            }
        } message: {
            Text("此操作会将记录从时间线中移除；如果它关联了提醒，提醒也会一并删除。")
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
                reminderPendingDeletion = nil
                Task {
                    do {
                        try await familyStore.deleteReminder(reminder, in: sharedPet)
                    } catch {
                        operationMessage = error.localizedDescription
                    }
                }
            }
        }
        .alert(
            "退出“\(sharedPet.pet.name)”的共享？",
            isPresented: $showsLeaveConfirmation
        ) {
            Button("退出共享", role: .destructive) {
                leaveShare(sharedPet)
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("只会移除你对这只宠物的访问权限，主人和其他家庭成员的数据不受影响。")
        }
        .alert("家庭共享", isPresented: Binding(
            get: { operationMessage != nil },
            set: { if !$0 { operationMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(operationMessage ?? "操作已完成。")
        }
        .overlay(alignment: .top) {
            TransientSuccessBanner(message: $reminderCompletionMessage)
        }
        .sensoryFeedback(.success, trigger: reminderCompletionFeedbackTrigger)
    }

    private func complete(_ reminder: ReminderItem, in sharedPet: FamilySharedPet) {
        completingReminderIDs.insert(reminder.id)
        Task {
            defer { completingReminderIDs.remove(reminder.id) }
            do {
                let nextDueAt = try await familyStore.completeReminder(reminder, in: sharedPet)
                reminderCompletionMessage = nextDueAt.map {
                    String(localized: "本次已记录，下次提醒：\(L10n.date($0, dateStyle: .long, timeStyle: .shortened))。", locale: L10n.locale)
                } ?? L10n.string("这条一次性提醒已完成，可在健康时间线中查看记录。")
                reminderCompletionFeedbackTrigger += 1
            } catch {
                operationMessage = error.localizedDescription
            }
        }
    }

    private func leaveShare(_ sharedPet: FamilySharedPet) {
        isLeavingShare = true
        Task {
            do {
                try await familyStore.leave(sharedPet)
                dismiss()
            } catch {
                isLeavingShare = false
                operationMessage = String(localized: "退出共享失败：\(error.localizedDescription)", locale: L10n.locale)
            }
        }
    }
}
