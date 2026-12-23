import Foundation
import Observation
import SwiftUI
import UserNotifications

/// Whether this device also alerts for pets that someone else shares with it.
///
/// Stored on this device only. People who may edit get the alerts unless they
/// turn them off, but nothing rings before they have been told; people who may
/// only look have to turn them on.
@MainActor
@Observable
final class FamilyNotices {
    static let shared = FamilyNotices()

    enum Permission: Equatable { case allowed, undecided, denied }

    private static let choicesKey = "zoji.family-notices.choices.v1"
    private static let announcedKey = "zoji.family-notices.announced.v1"
    private static let closedKey = "zoji.family-notices.closed.v1"

    private(set) var permission = Permission.undecided
    private var choices: [String: Bool]
    private var announced: Set<String>
    private var closed: Set<String>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let readPermission: @Sendable () async -> Permission
    @ObservationIgnored private let askPermission: @Sendable () async -> Bool

    init(
        defaults: UserDefaults = .standard,
        readPermission: @escaping @Sendable () async -> Permission = FamilyNotices.systemPermission,
        askPermission: @escaping @Sendable () async -> Bool = {
            await LocalReminderNotificationScheduler().requestAuthorization()
        }
    ) {
        self.defaults = defaults
        self.readPermission = readPermission
        self.askPermission = askPermission
        choices = defaults.dictionary(forKey: Self.choicesKey) as? [String: Bool] ?? [:]
        announced = Set(defaults.stringArray(forKey: Self.announcedKey) ?? [])
        closed = Set(defaults.stringArray(forKey: Self.closedKey) ?? [])
    }

    static let systemPermission: @Sendable () async -> Permission = {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        default: .undecided
        }
    }

    func refreshPermission() async { permission = await readPermission() }

    // MARK: The switch

    /// What the switch on the pet's sharing page shows.
    func isOn(_ pet: FamilySharedPet) -> Bool { choices[pet.id] ?? pet.canEdit }

    /// - Returns: whether it could be turned on; not without permission.
    @discardableResult
    func set(_ isOn: Bool, for pet: FamilySharedPet) async -> Bool {
        var isOn = isOn
        if isOn {
            await refreshPermission()
            if permission == .undecided {
                isOn = await askPermission()
                await refreshPermission()
            }
        }
        choices[pet.id] = isOn
        // Whoever has found the switch does not need to be told about it.
        close([pet])
        save()
        return isOn
    }

    /// Whether alerts for this pet are planned on this device.
    func alerts(for pet: FamilySharedPet) -> Bool {
        pet.pet.isActiveProfile && (choices[pet.id] ?? (pet.canEdit && announced.contains(pet.id)))
    }

    func alertSources(among pets: [FamilySharedPet]) -> [FamilyAlertSource] {
        pets.filter(alerts).map {
            FamilyAlertSource(petName: $0.pet.name, canComplete: $0.canEdit, reminders: $0.reminders)
        }
    }

    // MARK: Telling people first

    /// Pets whose alerts are about to start on this device for the first time.
    func unannounced(among pets: [FamilySharedPet]) -> [FamilySharedPet] {
        pets.filter { $0.canEdit && $0.pet.isActiveProfile && choices[$0.id] == nil && !closed.contains($0.id) }
    }

    /// The note is on screen. From now on the alerts are planned.
    func markShown(_ pets: [FamilySharedPet]) {
        let ids = Set(pets.map(\.id))
        guard !ids.isSubset(of: announced) else { return }
        announced.formUnion(ids)
        save()
    }

    func close(_ pets: [FamilySharedPet]) {
        announced.formUnion(pets.map(\.id))
        closed.formUnion(pets.map(\.id))
        save()
    }

    func decline(_ pets: [FamilySharedPet]) {
        for pet in pets { choices[pet.id] = false }
        close(pets)
    }

    func allow(_ pets: [FamilySharedPet]) async {
        let isAllowed = await askPermission()
        await refreshPermission()
        if isAllowed { close(pets) } else { decline(pets) }
    }

    private func save() {
        defaults.set(choices, forKey: Self.choicesKey)
        defaults.set(announced.sorted(), forKey: Self.announcedKey)
        defaults.set(closed.sorted(), forKey: Self.closedKey)
    }
}

extension View {
    /// Plans the notifications again whenever the family's reminders, or whether
    /// they ring here, have changed.
    func plansFamilyAlerts() -> some View { modifier(FamilyAlertPlanning()) }
}

private struct FamilyAlertPlanning: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    private let notices = FamilyNotices.shared

    func body(content: Content) -> some View {
        content
            .onChange(of: notices.alertSources(among: familyStore.sharedPets)) { plan() }
            .onChange(of: notices.permission) { plan() }
    }

    private func plan() {
        // Before that, the own reminders are unknown and would be left out.
        guard store.hasLoadedEverything else { return }
        Task { await store.rescheduleNotificationsForCurrentLanguage() }
    }
}
