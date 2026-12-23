import SwiftUI

struct CrossPetReminderEntry: Identifiable {
    let selection: SelectedPet
    let reminder: ReminderItem

    var id: String { "\(selection.id)-\(reminder.id.uuidString)" }

    static func visibleEntries(
        from selections: [SelectedPet],
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> [Self] {
        let upperBound = calendar.date(byAdding: .day, value: 7, to: now) ?? now
        return selections
            .flatMap { selection in
                selection.reminders.compactMap { reminder in
                    guard reminder.isEnabled,
                          reminder.dueAt <= upperBound,
                          !reminder.isCompletionLocked(at: now, calendar: calendar) else {
                        return nil
                    }
                    return Self(selection: selection, reminder: reminder)
                }
            }
            .sorted { lhs, rhs in
                if lhs.reminder.isOverdue != rhs.reminder.isOverdue {
                    return lhs.reminder.isOverdue
                }
                return lhs.reminder.dueAt < rhs.reminder.dueAt
            }
    }
}

struct CrossPetReminderOverviewView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @State private var completingIDs: Set<UUID> = []
    @State private var operationMessage: String?
    @State private var errorMessage: String?

    private var entries: [CrossPetReminderEntry] {
        CrossPetReminderEntry.visibleEntries(from: store.selectablePets(using: familyStore))
    }

    private var overdue: [CrossPetReminderEntry] {
        entries.filter { $0.reminder.isOverdue }
    }

    private var upcoming: [CrossPetReminderEntry] {
        entries.filter { !$0.reminder.isOverdue }
    }

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView(
                    "未来 7 天暂无待办",
                    systemImage: "checkmark.circle",
                    description: Text("所有日常宠物目前都没有逾期或即将到期的提醒。")
                )
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            } else {
                if !overdue.isEmpty {
                    Section("已逾期") {
                        ForEach(overdue) { entry in
                            reminderRow(entry)
                        }
                    }
                }
                if !upcoming.isEmpty {
                    Section("未来 7 天") {
                        ForEach(upcoming) { entry in
                            reminderRow(entry)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("全部宠物待办")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await store.reloadPersistedAndFamilyData(using: familyStore)
            await familyStore.synchronizePendingChanges()
        }
        .overlay(alignment: .top) {
            TransientSuccessBanner(message: $operationMessage)
        }
        .alert("无法完成提醒", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "请稍后重试。")
        }
    }

    private func reminderRow(_ entry: CrossPetReminderEntry) -> some View {
        HStack(spacing: 12) {
            PetAvatarView(
                avatarData: entry.selection.pet.avatarData,
                avatarPresetID: entry.selection.pet.avatarPresetID,
                fallbackSymbol: entry.selection.pet.avatarSymbol,
                size: 42
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.dynamic(entry.reminder.title))
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 5) {
                    Text(entry.selection.pet.name)
                    Text("·")
                    Text(L10n.date(entry.reminder.dueAt, dateStyle: .abbreviated, timeStyle: .shortened))
                }
                .font(.caption)
                .foregroundStyle(entry.reminder.isOverdue ? .red : .secondary)
            }

            Spacer(minLength: 6)

            if entry.selection.canEdit {
                Button {
                    complete(entry)
                } label: {
                    if completingIDs.contains(entry.reminder.id) {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("完成")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(completingIDs.contains(entry.reminder.id))
            } else {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("仅查看")
            }
        }
        .padding(.vertical, 4)
    }

    private func complete(_ entry: CrossPetReminderEntry) {
        completingIDs.insert(entry.reminder.id)
        Task {
            defer { completingIDs.remove(entry.reminder.id) }
            do {
                let nextDueAt: Date?
                if let sharedPet = entry.selection.sharedPet {
                    nextDueAt = try await familyStore.completeReminder(entry.reminder, in: sharedPet)
                } else {
                    nextDueAt = try await store.completeReminder(id: entry.reminder.id)
                }
                operationMessage = nextDueAt.map {
                    String(localized: "已完成，下次提醒：\(L10n.date($0, dateStyle: .abbreviated, timeStyle: .shortened))", locale: L10n.locale)
                } ?? L10n.string("这条一次性提醒已完成，可在健康时间线中查看记录。")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
