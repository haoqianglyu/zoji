import SwiftUI

/// The lines under a reminder's title once its current cycle is done: what was
/// completed, then when the next one is due.
struct ReminderCompletedStatus: View {
    @Environment(\.appColorTheme) private var theme
    let reminder: ReminderItem
    var includesRepeat = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let lastCompletedAt = reminder.lastCompletedAt {
                Label {
                    Text(ReminderText.completed(lastCompletedAt))
                } icon: {
                    Image(systemName: "checkmark")
                }
                .labelStyle(CompactStatusLabelStyle())
                .foregroundStyle(theme.accent)
            }
            if let next = ReminderText.next(reminder, includesRepeat: includesRepeat) {
                Text(next)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CompactStatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon.font(.caption2.weight(.bold))
            configuration.title.fontWeight(.medium)
        }
    }
}

/// Trailing button of a reminder row: complete it, take it back, or nothing.
struct ReminderRowAction: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    let reminder: ReminderItem
    let sharedPet: FamilySharedPet?
    let flow: ReminderCompletionFlow

    /// Ticked today for an earlier day: done, not waiting to be done again.
    private var wasTickedToday: Bool {
        guard let snapshot = store.recentCompletions(with: familyStore)[reminder.id],
              Date.isSameMoment(snapshot.completed.lastCompletedAt, reminder.lastCompletedAt),
              let tomorrow = Calendar.current.date(
                  byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())
              ) else { return false }
        return reminder.dueAt >= tomorrow && snapshot.tappedAt.map(Calendar.current.isDateInToday) == true
    }

    var body: some View {
        if flow.isBusy(reminder) {
            ProgressView()
                .controlSize(.small)
                .frame(minWidth: 48)
        } else if !reminder.isCompletionLocked(), !wasTickedToday {
            Button(L10n.string("完成")) {
                flow.complete(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        } else if reminder.offersQuickUndo(), flow.offersUndo(reminder, sharedPet: sharedPet) {
            // Unlike "完成" in the same spot, so neither is tapped by habit.
            Button {
                flow.requestUndo(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
            } label: {
                Label(L10n.string("undo.action"), systemImage: "arrow.uturn.backward")
                    .labelStyle(.titleAndIcon)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(L10n.string("undo.action.completion"))
        }
    }
}

extension View {
    /// Offers undo from the reminder's row itself to VoiceOver, so nobody has
    /// to catch the banner in time.
    func reminderUndoAction(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        flow: ReminderCompletionFlow,
        store: AppStore,
        familyStore: FamilySharingStore
    ) -> some View {
        accessibilityActions {
            if reminder.isCompletionLocked(), flow.offersUndo(reminder, sharedPet: sharedPet) {
                Button(L10n.string("undo.action.completion")) {
                    flow.requestUndo(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
                }
            }
        }
    }
}

/// "上次完成" on a reminder's own page. Undo is offered for as long as the
/// completion is still the latest one.
struct ReminderLastCompletionSection: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    let reminder: ReminderItem
    let sharedPet: FamilySharedPet?
    let flow: ReminderCompletionFlow
    let onUndone: () -> Void

    var body: some View {
        if let lastCompletedAt = reminder.lastCompletedAt {
            let offersUndo = flow.offersUndo(reminder, sharedPet: sharedPet)
            Section {
                Text(ReminderText.dayAndTime(lastCompletedAt))
                if offersUndo {
                    Button(L10n.string("undo.action.this")) {
                        flow.requestUndo(
                            reminder,
                            sharedPet: sharedPet,
                            store: store,
                            familyStore: familyStore,
                            onFinished: onUndone
                        )
                    }
                    .disabled(flow.isBusy(reminder))
                }
            } header: {
                Text(L10n.string("undo.section.lastCompleted"))
            } footer: {
                if !offersUndo { Text(L10n.string("undo.shared.notAllowed")) }
            }
        }
    }
}

/// On the page of a record that a completion created. This is how a one-off
/// reminder, which leaves every list once completed, can still be brought back.
struct ReminderCompletionRecordSection: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    let sharedPet: FamilySharedPet?
    let flow: ReminderCompletionFlow
    let onUndone: () -> Void
    let reminder: ReminderItem?

    var body: some View {
        if let reminder, flow.offersUndo(reminder, sharedPet: sharedPet) {
            Section {
                Text(L10n.string("undo.record.source \(L10n.dynamic(reminder.title))"))
                    .foregroundStyle(.secondary)
                Button(L10n.string("undo.action.this")) {
                    flow.requestUndo(
                        reminder,
                        sharedPet: sharedPet,
                        store: store,
                        familyStore: familyStore,
                        onFinished: onUndone
                    )
                }
                .disabled(flow.isBusy(reminder))
            }
        }
    }
}
