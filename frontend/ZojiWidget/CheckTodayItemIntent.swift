import AppIntents
import Foundation

/// Ticks a circle on the widget. The app records it the next time it runs.
struct CheckTodayItemIntent: AppIntent {
    static let title: LocalizedStringResource = "勾掉今天要做的事"
    static let isDiscoverable = false

    @Parameter(title: "提醒") var reminderID: String

    init() { }

    init(reminderID: UUID) { self.reminderID = reminderID.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: reminderID) { try TodayChecklistStore()?.toggle(id) }
        return .result()
    }
}
