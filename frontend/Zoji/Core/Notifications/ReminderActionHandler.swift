import UIKit
import UserNotifications

/// Completes a reminder from outside the app's own screens: a notification
/// button, or a circle ticked on the home screen.
@MainActor
struct RemoteReminderCompletion {
    enum Outcome: Equatable {
        case completed
        /// The reminder has moved on since: done here, by family, or changed.
        /// Nothing is recorded a second time.
        case alreadyHandled
        /// The pet may no longer be changed from this device. Trying again is useless.
        case notAllowed
        case failed
    }

    let store: AppStore
    let familyStore: FamilySharingStore

    /// - Parameters:
    ///   - dueAt: the date the notification or the list was about.
    ///   - recordID: the same for every attempt, so that one repeated after the
    ///     app was stopped halfway never adds a second record.
    func complete(
        reminderID: UUID, dueAt: Date?, at completedAt: Date = .completionTime(), recordID: UUID = UUID()
    ) async -> Outcome {
        await store.loadForBackgroundWork()
        // Something shown as done may still fail to be stored.
        await store.finishWrites()
        if let reminder = store.reminders.first(where: { $0.id == reminderID }) {
            guard isOpen(reminder, dueAt: dueAt, at: completedAt) else { return .alreadyHandled }
            do {
                try await store.completeReminder(id: reminderID, at: completedAt, recordID: recordID)
                return .completed
            } catch HealthRecordValidationError.petNotFound {
                return .notAllowed
            } catch {
                return .failed
            }
        }
        for sharedPet in familyStore.sharedPets {
            guard let reminder = sharedPet.reminders.first(where: { $0.id == reminderID }) else { continue }
            guard isOpen(reminder, dueAt: dueAt, at: completedAt) else { return .alreadyHandled }
            do {
                _ = try await familyStore.completeReminder(
                    reminder, in: sharedPet, at: completedAt, recordID: recordID
                )
                // The change is safely queued by now; its upload has already
                // started and is retried if the app is stopped first.
                return .completed
            } catch FamilySharingError.readOnly, FamilySharingError.sharedPetNotFound {
                return .notAllowed
            } catch {
                return .failed
            }
        }
        // Not found although everything was read: it was deleted.
        return store.hasLoadedEverything ? .alreadyHandled : .failed
    }

    /// Due today or overdue, as far as this device knows.
    func isDue(_ reminderID: UUID, by now: Date, calendar: Calendar = .current) -> Bool {
        let reminders = store.reminders + familyStore.sharedPets.flatMap(\.reminders)
        guard let reminder = reminders.first(where: { $0.id == reminderID }), reminder.isEnabled else { return false }
        return calendar.startOfDay(for: reminder.dueAt) <= calendar.startOfDay(for: now)
    }

    func wasCompleted(_ reminderID: UUID, since dueAt: Date) -> Bool {
        let reminders = store.reminders + familyStore.sharedPets.flatMap(\.reminders)
        guard let reminder = reminders.first(where: { $0.id == reminderID }) else { return true }
        let calendar = Calendar.current
        return reminder.lastCompletedAt.map { calendar.startOfDay(for: $0) >= calendar.startOfDay(for: dueAt) } ?? false
    }

    private func isOpen(_ reminder: ReminderItem, dueAt: Date?, at completedAt: Date) -> Bool {
        reminder.isEnabled && !reminder.isCompletionLocked(at: completedAt)
            && (dueAt.map { Date.isSameMoment($0, reminder.dueAt) } ?? true)
    }
}

/// What the system can launch the app for without showing it.
@MainActor
enum AppServices {
    static var store: AppStore?
    static var familyStore: FamilySharingStore?
}

/// Runs the buttons under a notification.
@MainActor
struct ReminderActionHandler {
    enum Response: Equatable { case openApp, handled }

    let completion: RemoteReminderCompletion
    var snoozes = ReminderSnoozeStore()
    /// Ticks made earlier on the widget come first, in the order they were made.
    var completeEarlierTicks: @MainActor () async -> Set<UUID> = { [] }
    /// Called once the completion itself is settled, before the tidying up.
    var onSettled: @MainActor () -> Void = { }
    var notifyFailure: @MainActor ([AnyHashable: Any]) async -> Void = Self.postFailure

    func handle(
        action: String, userInfo: [AnyHashable: Any], category: String = "",
        now: Date = Date(), calendar: Calendar = .current
    ) async -> Response {
        guard [ReminderNotificationContent.Action.done, ReminderNotificationContent.Action.snooze,
               ReminderNotificationContent.Action.acknowledge].contains(action) else { return .openApp }
        guard let reminderID = (userInfo[ReminderNotificationContent.Key.reminderID] as? String)
            .flatMap(UUID.init(uuidString:)) else { return .handled }
        let dueAt = (userInfo[ReminderNotificationContent.Key.dueAt] as? Double)
            .map(Date.init(timeIntervalSinceReferenceDate:))
        switch action {
        case ReminderNotificationContent.Action.done:
            // Yesterday's tick moves the reminder on to today, which is the day
            // this button is about.
            let ticked = await completeEarlierTicks()
            let isDueAgain = ticked.contains(reminderID) && completion.isDue(reminderID, by: now, calendar: calendar)
            let outcome = await completion.complete(
                reminderID: reminderID, dueAt: isDueAgain ? nil : dueAt
            )
            onSettled()
            if outcome == .failed || outcome == .notAllowed {
                await notifyFailure(userInfo)
            } else {
                // Also after somebody else did it: what is pending is outdated.
                await completion.store.rescheduleNotificationsForCurrentLanguage()
            }
        case ReminderNotificationContent.Action.snooze:
            guard let dueAt else { break }
            snoozes.add(ReminderSnooze(
                reminderID: reminderID, dueAt: dueAt,
                alertAt: ReminderSnooze.alertDate(
                    from: now, untilMorning: category == ReminderNotificationContent.Category.dueEvening,
                    calendar: calendar
                )
            ))
            await completion.store.loadForBackgroundWork()
            if completion.store.canPlanNotifications {
                await completion.store.rescheduleNotificationsForCurrentLanguage()
            } else {
                await notifyFailure(userInfo)
            }
        default:
            break
        }
        return .handled
    }

    /// Never fails silently: the user believes it has been ticked off.
    static func postFailure(userInfo: [AnyHashable: Any]) async {
        let content = UNMutableNotificationContent()
        content.title = L10n.string("没记上，点这里打开爪记")
        content.sound = .default
        content.userInfo = userInfo
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "zoji.reminder-action-failed", content: content, trigger: nil
        ))
    }
}
