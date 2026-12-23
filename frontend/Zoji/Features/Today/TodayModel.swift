import SwiftUI

/// The current day, and what this device remembers about today's completions.
@MainActor
@Observable
final class TodayModel {
    private(set) var now = Date()
    private var snapshots: [UUID: ReminderCompletionSnapshot] = [:]

    func items(for pets: [SelectedPet], recent: [UUID: ReminderCompletionSnapshot]) -> [TodayItem] {
        TodayItem.all(for: pets, snapshots: snapshots.merging(recent) { _, latest in latest }, now: now)
    }

    func refreshNow() { now = Date() }

    func reloadSnapshots() async { snapshots = await ReminderCompletionHistory.shared.all() }
}

extension View {
    /// Keeps `model` on today: past midnight, after the app was away, and after
    /// every completion.
    func tracksToday(_ model: TodayModel) -> some View { modifier(TodayTracking(model: model)) }
}

private struct TodayTracking: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    let model: TodayModel

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in if phase == .active { model.refreshNow() } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
                model.refreshNow()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                model.refreshNow()
            }
            .task(id: completions) { await model.reloadSnapshots() }
    }

    private var completions: [Date?] {
        store.reminders.map(\.lastCompletedAt) + familyStore.sharedPets.flatMap(\.reminders).map(\.lastCompletedAt)
    }
}
