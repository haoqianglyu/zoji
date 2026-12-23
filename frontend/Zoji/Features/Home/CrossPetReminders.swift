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
    @State private var completionFlow = ReminderCompletionFlow()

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
        .reminderCompletionFlow(completionFlow)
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
                ReminderRowAction(
                    reminder: entry.reminder,
                    sharedPet: entry.selection.sharedPet,
                    flow: completionFlow
                )
            } else {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("仅查看")
            }
        }
        .padding(.vertical, 4)
    }
}
