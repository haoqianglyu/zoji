import Combine
import SwiftUI

struct RootTabView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(AppNavigation.self) private var navigation
    @State private var flow = ReminderCompletionFlow()

    var body: some View {
        @Bindable var navigation = navigation
        TabView(selection: $navigation.tab) {
            TodayView()
                .overlay(alignment: .bottom) { banner }
                .tabItem { Label("今天", systemImage: "calendar.badge.checkmark") }
                .tag(AppNavigation.Tab.today)

            RecordsView()
                .overlay(alignment: .bottom) { banner }
                .tabItem { Label("记录", systemImage: "list.bullet.rectangle.portrait.fill") }
                .tag(AppNavigation.Tab.records)

            HospitalsView()
                .overlay(alignment: .bottom) { banner }
                .tabItem { Label("tab.hospitals", systemImage: "cross.fill") }
                .tag(AppNavigation.Tab.hospitals)
        }
        .toolbarBackground(theme.surface, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .requestsReviewWhenAppropriate()
        .onChange(of: navigation.tab) { ReviewPromptCenter.shared.clear() }
        .plansFamilyAlerts()
        .syncsTodayWidget()
        .onOpenURL { url in
            guard url.scheme == "zoji", url.host() == "today" else { return }
            navigation.tab = .today
            navigation.showsAllReminders = false
        }
        .sheet(item: $navigation.quickLog) { form in
            QuickLogSheet(form: form) { pet in
                ReminderBannerCenter.shared.show(.saved(pet.pet))
            }
        }
        .sheet(isPresented: $navigation.showsSettings) {
            ProfileView().appAlerts(isActive: true)
        }
        #if DEBUG
        .task { await MarketingDemoData.openScene(navigation: navigation, store: store, familyStore: familyStore) }
        #endif
        .task {
            if let route = ReminderNotificationRouter.pendingRoute { open(route) }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: ReminderNotificationRouter.didOpenNotification
        ).receive(on: DispatchQueue.main)) { notification in
            guard let route = notification.object as? ReminderNotificationRoute else { return }
            open(route)
        }
        .reminderCompletionFlow(flow, showsBanner: false)
        .appAlerts(isActive: !navigation.showsSettings)
        .onChange(of: FamilyShareAcceptanceState.shared.isLoading) { _, isLoading in
            // Its progress and result are shown on the page below.
            if isLoading { navigation.showsSettings = false }
        }
    }

    /// Above the tab bar, where it hides neither the pets nor the list.
    private var banner: some View {
        ReminderBannerView(
            onChangeDate: { flow.requestDateChange($0, store: store, familyStore: familyStore) },
            onUndo: { flow.requestUndo($0, store: store, familyStore: familyStore) }
        )
    }

    private func open(_ route: ReminderNotificationRoute) {
        navigation.open(route)
        ReminderNotificationRouter.clear(route)
    }
}

#Preview {
    RootTabView()
        .environment(AppStore.preview)
        .environment(FamilySharingStore(restoredSharedPets: []))
        .environment(AppNavigation())
}
