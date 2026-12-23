import Combine
import SwiftUI
import UIKit

struct RootTabView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.openURL) private var openURL
    @AppStorage("zoji.notification-permission-prompt-suppressed") private var suppressesNotificationPrompt = false
    @State private var navigation = AppNavigation()

    var body: some View {
        @Bindable var navigation = navigation
        TabView(selection: $navigation.tab) {
            TodayView()
                .tabItem { Label("今天", systemImage: "calendar.badge.checkmark") }
                .tag(AppNavigation.Tab.today)

            RecordsView()
                .tabItem { Label("记录", systemImage: "list.bullet.rectangle.portrait.fill") }
                .tag(AppNavigation.Tab.records)

            HospitalsView()
                .tabItem { Label("医院", systemImage: "cross.fill") }
                .tag(AppNavigation.Tab.hospitals)
        }
        .toolbarBackground(theme.surface, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .environment(navigation)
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
            ProfileView().environment(navigation)
        }
        .task {
            if let route = ReminderNotificationRouter.pendingRoute { open(route) }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: ReminderNotificationRouter.didOpenNotification
        ).receive(on: DispatchQueue.main)) { notification in
            guard let route = notification.object as? ReminderNotificationRoute else { return }
            open(route)
        }
        .alert("宠物资料操作失败", isPresented: Binding(
            get: { store.petPersistenceMessage != nil },
            set: { if !$0 { store.petPersistenceMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(store.petPersistenceMessage ?? "请稍后再试。")
        }
        .alert("提醒操作失败", isPresented: Binding(
            get: { store.reminderPersistenceMessage != nil },
            set: { if !$0 { store.reminderPersistenceMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(store.reminderPersistenceMessage ?? "请稍后再试。")
        }
        .alert("系统通知未开启", isPresented: Binding(
            get: { store.notificationPermissionMessage != nil && !suppressesNotificationPrompt },
            set: { if !$0 { store.notificationPermissionMessage = nil } }
        )) {
            Button("前往设置") {
                store.notificationPermissionMessage = nil
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("不再提示") {
                suppressesNotificationPrompt = true
                store.notificationPermissionMessage = nil
            }
            Button("稍后", role: .cancel) {
                store.notificationPermissionMessage = nil
            }
        } message: {
            Text(store.notificationPermissionMessage ?? "提醒仍会保存在 App 中。")
        }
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
}
