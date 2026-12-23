import AppIntents
import Foundation

/// Ticks a circle on the widget. The app records it the next time it runs.
struct CheckTodayItemIntent: AppIntent {
    static let title: LocalizedStringResource = "勾掉今天要做的事"
    static let isDiscoverable = false

    @Parameter(title: "提醒") var itemID: String

    init() { }

    init(itemID: String) { self.itemID = itemID }

    func perform() async throws -> some IntentResult {
        try TodayChecklistStore()?.toggle(itemID)
        return .result()
    }
}
