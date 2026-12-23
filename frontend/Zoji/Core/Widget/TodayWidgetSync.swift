import SwiftUI
import WidgetKit

/// Keeps the widget's list current and does what was ticked there.
@MainActor
struct TodayWidgetSync {
    let store: AppStore
    let familyStore: FamilySharingStore
    var files = TodayChecklistStore()
    var reloadWidgets: @MainActor () -> Void = { WidgetCenter.shared.reloadTimelines(ofKind: Self.kind) }

    static let kind = "ZojiTodayWidget"

    private static var lastRun: Task<Set<UUID>, Never>?

    /// Records every circle ticked on the widget, dated to when it was tapped.
    /// One that has been taken care of in the meantime is simply dropped.
    ///
    /// One run at a time: a second one could take a completion that is still
    /// being stored for a finished one and drop its tick.
    ///
    /// - Returns: the reminders that were completed.
    @discardableResult
    func completePendingChecks() async -> Set<UUID> {
        guard let files else { return [] }
        let previous = Self.lastRun
        let run = Task { @MainActor in
            _ = await previous?.value
            let completion = RemoteReminderCompletion(store: store, familyStore: familyStore)
            var completed: Set<UUID> = []
            for check in files.pending().lazy.compactMap(files.claim) {
                let tappedAt = Date(
                    timeIntervalSinceReferenceDate: check.tappedAt.timeIntervalSinceReferenceDate.rounded(.down)
                )
                let outcome = await completion.complete(
                    reminderID: check.reminderID, dueAt: check.dueAt, at: min(tappedAt, .completionTime()),
                    recordID: check.id
                )
                if outcome == .completed { completed.insert(check.reminderID) }
                if outcome == .notAllowed, !store.reminders.contains(where: { $0.id == check.reminderID }) {
                    ReminderBannerCenter.shared.show(.widgetTickDropped(isViewer: true))
                } else if outcome == .alreadyHandled, completion.isDue(check.reminderID, by: Date()),
                          !completion.wasCompleted(check.reminderID, since: check.dueAt) {
                    ReminderBannerCenter.shared.show(.widgetTickDropped(isViewer: false))
                }
                // One that failed to save stays ticked and is tried again next time.
                if outcome != .failed { files.remove(check) }
            }
            return completed
        }
        Self.lastRun = run
        return await run.value
    }

    /// Everything at once, for the end of work done off screen.
    func run() async {
        await store.loadForBackgroundWork()
        await completePendingChecks()
        await writeChecklist()
    }

    func writeChecklist(now: Date = Date()) async {
        guard let files, store.isLoaded else { return }
        let checklist = Self.checklist(
            for: store.selectablePets(using: familyStore),
            snapshots: await ReminderCompletionHistory.shared.all()
                .merging(store.recentCompletions(with: familyStore)) { _, latest in latest },
            theme: UserDefaults.standard.string(forKey: AppColorTheme.storageKey) ?? AppColorTheme.warm.rawValue,
            now: now
        )
        if let current = files.checklist(), current.items == checklist.items, current.theme == checklist.theme,
           current.hasPets == checklist.hasPets, now.timeIntervalSince(current.writtenAt) < 60 * 60 { return }
        try? files.save(checklist)
        reloadWidgets()
    }

    static func checklist(
        for pets: [SelectedPet],
        snapshots: [UUID: ReminderCompletionSnapshot] = [:],
        theme: String,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TodayChecklist {
        // Two days ahead, so the list is right after midnight without the app.
        let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
        let items = TodayItem.all(for: pets, snapshots: snapshots, now: now, calendar: calendar)
            .filter { $0.isDone || $0.dueAt < end }
            .prefix(40)
            .map { item in
                TodayChecklist.Item(
                    reminderID: item.reminder.id,
                    title: title(of: item.reminder),
                    petName: item.pet.pet.name,
                    dueAt: item.isDone ? item.dueAt : item.reminder.dueAt,
                    canComplete: item.pet.canEdit,
                    isDone: item.isDone,
                    nextDueAt: item.isDone
                        ? (item.reminder.isEnabled ? item.reminder.dueAt : nil)
                        : ReminderCompletionRule.nextDueAt(for: item.reminder, completedAt: now, calendar: calendar)
                )
            }
        return TodayChecklist(writtenAt: now, theme: theme, items: Array(items), hasPets: !pets.isEmpty)
    }

    /// Visits and medication show only what kind they are, never what the
    /// owner wrote: the home screen is seen by others.
    static func title(of reminder: ReminderItem) -> String {
        [.medicalVisit, .medication].contains(reminder.kind) ? reminder.kind.displayName : L10n.dynamic(reminder.title)
    }
}

extension View {
    func syncsTodayWidget() -> some View { modifier(TodayWidgetSyncing()) }
}

private struct TodayWidgetSyncing: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore

    private struct Watched: Hashable {
        let reminders: [ReminderItem]
        let pets: [String]
        let theme: AppColorTheme
        let isActive: Bool
        let isLoaded: Bool
    }

    func body(content: Content) -> some View {
        content
            .task(id: watched) {
                guard scenePhase == .active, !PersistenceController.isMarketingDemo else { return }
                // Lets a burst of changes settle first.
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                let sync = TodayWidgetSync(store: store, familyStore: familyStore)
                await sync.completePendingChecks()
                await sync.writeChecklist()
            }
            .onChange(of: scenePhase) { _, phase in
                // Someone who ticks a thing off and leaves at once.
                guard phase == .background, !PersistenceController.isMarketingDemo else { return }
                let time = BackgroundTime { }
                Task {
                    await TodayWidgetSync(store: store, familyStore: familyStore).writeChecklist()
                    time.end()
                }
            }
    }

    private var watched: Watched {
        Watched(
            reminders: store.reminders + familyStore.sharedPets.flatMap(\.reminders),
            pets: store.activePets.map(\.name) + familyStore.sharedPets.map { "\($0.pet.name) \($0.canEdit)" },
            theme: theme, isActive: scenePhase == .active, isLoaded: store.isLoaded
        )
    }
}
