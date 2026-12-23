import StoreKit
import SwiftUI
import UIKit

/// When the system rating request may be shown.
struct ReviewPromptConditions: Equatable {
    static let minimumDaysInstalled = 7
    static let minimumRecords = 5
    static let minimumDaysBetweenRequests = 120

    var now: Date
    var installedAt: Date
    var recordCount: Int
    var currentVersion: String
    var lastRequestedVersion: String?
    var lastRequestedAt: Date?
    var hadError: Bool
    /// The pet on screen is alive and one the user may edit.
    var isViewingEligiblePet: Bool

    var allowRequest: Bool {
        let day: TimeInterval = 24 * 60 * 60
        guard !hadError, isViewingEligiblePet, recordCount >= Self.minimumRecords, lastRequestedVersion != currentVersion,
              now.timeIntervalSince(installedAt) >= Double(Self.minimumDaysInstalled) * day else { return false }
        guard let lastRequestedAt else { return true }
        return now.timeIntervalSince(lastRequestedAt) >= Double(Self.minimumDaysBetweenRequests) * day
    }
}

/// Remembers that something just went well until it is a good moment to ask.
@MainActor
@Observable
final class ReviewPromptCenter {
    static let shared = ReviewPromptCenter()

    private static let versionKey = "zoji.review-request.version"
    private static let dateKey = "zoji.review-request.date"

    /// Changes with every success, so the newest one restarts the wait.
    private(set) var pendingID: UUID?
    @ObservationIgnored private(set) var hadError = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func noteSuccess(with pet: Pet?) {
        guard pet?.isActiveProfile == true else { return clear() }
        pendingID = UUID()
    }

    /// Undone, asked, or no longer a good moment.
    func clear() { pendingID = nil }

    /// Nobody is asked for a rating in a session in which something failed.
    func noteError() {
        hadError = true
        clear()
    }

    func conditions(recordCount: Int, isViewingEligiblePet: Bool, now: Date = Date()) -> ReviewPromptConditions {
        ReviewPromptConditions(
            now: now,
            installedAt: Self.installedAt ?? now,
            recordCount: recordCount,
            currentVersion: Self.currentVersion,
            lastRequestedVersion: defaults.string(forKey: Self.versionKey),
            lastRequestedAt: defaults.object(forKey: Self.dateKey) as? Date,
            hadError: hadError,
            isViewingEligiblePet: isViewingEligiblePet
        )
    }

    func recordRequest(now: Date = Date()) {
        defaults.set(Self.currentVersion, forKey: Self.versionKey)
        defaults.set(now, forKey: Self.dateKey)
        clear()
    }

    private static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// The app's container is created on installation and kept by updates.
    private static var installedAt: Date? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            .flatMap { try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate }
    }
}

extension View {
    /// Shows the system rating request after a success, once the banner is gone
    /// and nothing else is on screen.
    func requestsReviewWhenAppropriate() -> some View {
        modifier(ReviewPromptModifier())
    }
}

private struct ReviewPromptModifier: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.requestReview) private var requestReview
    @Environment(\.scenePhase) private var scenePhase

    private var center: ReviewPromptCenter { .shared }

    func body(content: Content) -> some View {
        content
            .task(id: center.pendingID) {
                guard center.pendingID != nil, !PersistenceController.isMarketingDemo else { return }
                await requestWhenCalm()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { center.clear() }
            }
            .onChange(of: isViewingEligiblePet) { _, isEligible in
                if !isEligible { center.clear() }
            }
            .onChange(of: hasErrorMessage) { _, hasError in
                if hasError { center.noteError() }
            }
    }

    private var hasErrorMessage: Bool {
        store.petPersistenceMessage != nil || store.recordPersistenceMessage != nil
            || store.reminderPersistenceMessage != nil
    }

    private var recordCount: Int {
        store.records.count + familyStore.sharedPets.filter(\.canEdit).reduce(0) { $0 + $1.records.count }
    }

    private var isViewingEligiblePet: Bool {
        store.selectedPet(using: familyStore).map { $0.pet.isActiveProfile && $0.canEdit } ?? false
    }

    /// Waits up to half a minute for a quiet second, then gives up rather than
    /// interrupt whatever the user has moved on to.
    private func requestWhenCalm() async {
        var calmChecks = 0
        for _ in 0 ..< 60 {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            calmChecks = isCalm ? calmChecks + 1 : 0
            guard calmChecks >= 2 else { continue }
            if center.conditions(
                recordCount: recordCount,
                isViewingEligiblePet: isViewingEligiblePet
            ).allowRequest {
                center.recordRequest()
                requestReview()
            } else {
                center.clear()
            }
            return
        }
        center.clear()
    }

    /// No banner, nothing presented and no system alert in front, which also
    /// rules out the editors and the year in review. Read from UIKit because
    /// this runs long after the view that started it was drawn.
    private var isCalm: Bool {
        guard UIApplication.shared.applicationState == .active,
              ReminderBannerCenter.shared.banner == nil,
              !store.initialCloudRestorePhase.isVisible else { return false }
        let roots = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
        return !roots.isEmpty && roots.allSatisfy { $0.presentedViewController == nil }
    }
}
