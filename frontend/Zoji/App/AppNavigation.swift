import Foundation
import Observation
import UIKit

/// Where the user is. Kept in one place, above every layout, so folding,
/// opening or rotating the phone never changes it.
@MainActor
@Observable
final class AppNavigation {
    enum Tab: Hashable { case today, records, hospitals }
    enum RecordsSection: String, CaseIterable, Identifiable {
        case timeline, weight, costs

        var id: Self { self }

        var title: String {
            switch self {
            case .timeline: L10n.string("时间线")
            case .weight: L10n.string("体重")
            case .costs: L10n.string("花费")
            }
        }
    }

    var tab = Tab.today
    var recordsSection = RecordsSection.timeline
    var showsAllReminders = false
    var showsSettings = false
    var showsVetSummary = false
    /// Changes to start the records page anew, without a page of another pet.
    private(set) var recordsVisit = 0
    var quickLog: QuickLogForm?
    /// The reminder a notification was about, until its row has been shown.
    var highlightedReminderID: UUID?

    init() {
        #if DEBUG
        if PersistenceController.isMarketingFamilyScreenshot {
            showsSettings = true
        } else if PersistenceController.isMarketingRecordsScreenshot
                    || PersistenceController.isMarketingHealthRecordScreenshot {
            tab = .records
        } else if PersistenceController.isMarketingRemindersScreenshot {
            showsAllReminders = true
        } else if PersistenceController.isMarketingHospitalsUSScreenshot {
            tab = .hospitals
        }
        #endif
    }

    func openRecords(_ section: RecordsSection) {
        recordsSection = section
        showsVetSummary = false
        recordsVisit += 1
        tab = .records
    }

    /// Not while something is open on top of it, such as a pet being edited:
    /// what was typed there would be gone. Then the user closes it.
    func closeSettings() {
        guard showsSettings, !UIApplication.shared.presentsSomethingOverASheet else { return }
        showsSettings = false
    }

    func open(_ route: ReminderNotificationRoute) {
        // A half-written log stays open; the reminder is pointed out afterwards.
        if quickLog?.hasContent != true { quickLog = nil }
        closeSettings()
        tab = .today
        showsAllReminders = true
        highlightedReminderID = route.reminderID
    }
}

private extension UIApplication {
    var presentsSomethingOverASheet: Bool {
        connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }
            .contains { !$0.isBeingDismissed && $0.presentedViewController?.isBeingDismissed == false }
    }
}
