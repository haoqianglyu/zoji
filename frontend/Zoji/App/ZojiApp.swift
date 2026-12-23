import SwiftData
import SwiftUI

@main
struct ZojiApp: App {
    @UIApplicationDelegateAdaptor(ZojiAppDelegate.self) private var appDelegate
    private let persistenceController: PersistenceController
    @State private var store: AppStore
    @State private var familyStore: FamilySharingStore
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(AppColorTheme.storageKey) private var colorTheme = AppColorTheme.warm

    init() {
        MovedNotice.prepare()
        let persistenceController = PersistenceController.shared
        self.persistenceController = persistenceController
        #if DEBUG
        MarketingDemoData.installIfRequested(in: persistenceController.container)
        _familyStore = State(initialValue: MarketingDemoData.makeFamilySharingStore())
        #else
        _familyStore = State(initialValue: FamilySharingStore())
        #endif
        let appStore = AppStore.live(
            petRepository: SwiftDataPetRepository(modelContainer: persistenceController.container),
            healthRecordRepository: SwiftDataHealthRecordRepository(modelContainer: persistenceController.container),
            reminderRepository: SwiftDataReminderRepository(modelContainer: persistenceController.container),
            notificationScheduler: LocalReminderNotificationScheduler()
        )
        #if DEBUG
        if let petID = MarketingDemoData.creativeSelectedPetID {
            appStore.selectedPetID = petID
        }
        #endif
        _store = State(initialValue: appStore)
        appStore.familyAlerts = { [weak familyStore = _familyStore.wrappedValue] in
            familyStore.map { FamilyNotices.shared.alertSources(among: $0.sharedPets) } ?? []
        }
        AppServices.store = appStore
        AppServices.familyStore = _familyStore.wrappedValue
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(store)
                .environment(familyStore)
                .environment(\.locale, L10n.locale)
                .environment(\.appColorTheme, colorTheme)
                .tint(colorTheme.accent)
                .preferredColorScheme(appearance.colorScheme)
        }
        .modelContainer(persistenceController.container)
    }
}
