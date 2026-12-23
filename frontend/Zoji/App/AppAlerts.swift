import SwiftUI
import UIKit

extension View {
    /// Messages that can come up anywhere. A sheet covers alerts of the page
    /// below it, so settings shows them itself while it is open.
    func appAlerts(isActive: Bool) -> some View { modifier(AppAlerts(isActive: isActive)) }
}

private struct AppAlerts: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.openURL) private var openURL
    @AppStorage("zoji.notification-permission-prompt-suppressed") private var suppressesNotificationPrompt = false
    let isActive: Bool

    func body(content: Content) -> some View {
        content
            .alert("宠物资料操作失败", isPresented: Binding(
                get: { isActive && store.petPersistenceMessage != nil },
                set: { if !$0 { store.petPersistenceMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(store.petPersistenceMessage ?? "请稍后再试。")
            }
            .alert("提醒操作失败", isPresented: Binding(
                get: { isActive && store.reminderPersistenceMessage != nil },
                set: { if !$0 { store.reminderPersistenceMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(store.reminderPersistenceMessage ?? "请稍后再试。")
            }
            .alert("记录操作失败", isPresented: Binding(
                get: { isActive && store.recordPersistenceMessage != nil },
                set: { if !$0 { store.recordPersistenceMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(store.recordPersistenceMessage ?? "请稍后再试。")
            }
            .alert("系统通知未开启", isPresented: Binding(
                get: { isActive && store.notificationPermissionMessage != nil && !suppressesNotificationPrompt },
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
            .alert("家庭共享动态", isPresented: Binding(
                get: { isActive && familyStore.pendingActivity != nil },
                set: { isPresented in
                    if !isPresented {
                        Task { await familyStore.acknowledgeActivities() }
                    }
                }
            )) {
                Button("知道了") {
                    Task { await familyStore.acknowledgeActivities() }
                }
            } message: {
                Text(familyStore.pendingActivity?.message ?? "家庭共享成员已发生变化。")
            }
    }
}
