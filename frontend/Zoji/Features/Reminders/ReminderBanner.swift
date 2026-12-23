import SwiftUI
import UIKit

struct ReminderBanner: Identifiable {
    let id = UUID()
    let message: String
    let announcement: String
    /// Set when the completion can be taken back from here.
    let undoTarget: UndoTarget?
    var offersDateChange = false
    var isSuccess = true

    struct UndoTarget: Hashable {
        let reminderID: UUID
        let sharedPetID: String?
    }

    /// Says which day it was logged for, or, when it was done ahead of time,
    /// what that did to the next date.
    static func completed(
        _ reminder: ReminderItem,
        nextDueAt: Date?,
        sharedPetID: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Self {
        let isEarly = calendar.startOfDay(for: reminder.dueAt) > calendar.startOfDay(for: now)
        let message = isEarly && nextDueAt != nil
            ? String(localized: "提前完成 · 下次 \(ReminderText.day(nextDueAt!))", locale: L10n.locale)
            : L10n.string("已完成 · 记为今天")
        return Self(
            message: message,
            announcement: [
                L10n.dynamic(reminder.title), message, L10n.string("可以改日期或撤回")
            ].joined(separator: L10n.string("undo.list.separator")),
            undoTarget: UndoTarget(reminderID: reminder.id, sharedPetID: sharedPetID),
            offersDateChange: true
        )
    }

    static func moved(to day: Date, reminderID: UUID, sharedPetID: String?) -> Self {
        let message = String(localized: "已完成 · 记为\(ReminderText.loggedDay(day, midSentence: true))", locale: L10n.locale)
        return Self(
            message: message,
            announcement: message,
            undoTarget: UndoTarget(reminderID: reminderID, sharedPetID: sharedPetID)
        )
    }

    static func undone(_ reminder: ReminderItem) -> Self {
        let title = L10n.dynamic(reminder.title)
        return .plain(
            reminder.scheduleType == .oneOff
                ? L10n.string("undo.banner.undone.oneOff \(title)")
                : L10n.string("undo.banner.undone \(title) \(ReminderText.day(reminder.dueAt))")
        )
    }

    static func refused(_ refusal: ReminderUndoRefusal) -> Self {
        switch refusal {
        case .reminderChanged: .plain(L10n.string("undo.banner.reminderChanged"), isSuccess: false)
        case .dayNotChanged: .plain(L10n.string("家人刚改过这次完成，没有改日期"), isSuccess: false)
        case .recordKept: .plain(L10n.string("undo.banner.recordKept"))
        case .recordChanged: .plain(L10n.string("undo.banner.recordChanged"), isSuccess: false)
        }
    }

    static func saved(_ pet: Pet) -> Self {
        .plain(String(localized: "已记下 · \(pet.name)", locale: L10n.locale))
    }

    /// A circle ticked on the widget that could not be recorded.
    static func widgetTickDropped(isViewer: Bool) -> Self {
        plain(isViewer
              ? L10n.string("桌面上勾的一件没记上：你现在只能查看这只宠物")
              : L10n.string("桌面上勾的一件没记上：它的时间改过了，请再看一眼"), isSuccess: false)
    }

    private static func plain(_ message: String, isSuccess: Bool = true) -> Self {
        Self(message: message, announcement: message, undoTarget: nil, isSuccess: isSuccess)
    }
}

/// Holds the one banner every reminder screen shows, so its timer and its
/// VoiceOver announcement happen once however many screens are on the stack.
@MainActor
@Observable
final class ReminderBannerCenter {
    static let shared = ReminderBannerCenter()

    private(set) var banner: ReminderBanner?
    @ObservationIgnored private var dismissal: Task<Void, Never>?

    func show(_ banner: ReminderBanner) {
        withAnimation(Self.animation) { self.banner = banner }
        AccessibilityNotification.Announcement(banner.announcement).post()
        scheduleDismissal()
    }

    func dismiss() {
        dismissal?.cancel()
        withAnimation(Self.animation) { banner = nil }
    }

    /// Keeps the banner up while a finger rests on it.
    func hold() {
        dismissal?.cancel()
    }

    func scheduleDismissal() {
        dismissal?.cancel()
        guard let banner else { return }
        let duration = Self.duration(
            offersUndo: banner.undoTarget != nil,
            isVoiceOverRunning: UIAccessibility.isVoiceOverRunning
        )
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    static func duration(offersUndo: Bool, isVoiceOverRunning: Bool) -> Duration {
        switch (offersUndo, isVoiceOverRunning) {
        case (true, true): .seconds(20)
        case (true, false): .seconds(6)
        case (false, true): .seconds(8)
        case (false, false): .seconds(3)
        }
    }

    private static var animation: Animation { .snappy(duration: 0.28) }
}

struct ReminderBannerView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onChangeDate: (ReminderBanner.UndoTarget) -> Void
    let onUndo: (ReminderBanner.UndoTarget) -> Void

    private var center: ReminderBannerCenter { .shared }

    var body: some View {
        Group {
            if let banner = center.banner {
                content(banner)
                    .id(banner.id)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private func content(_ banner: ReminderBanner) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(banner.message)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.primary)
                .padding(.vertical, 12)
                .padding(.trailing, banner.undoTarget == nil ? 0 : 6)
            if let target = banner.undoTarget {
                HStack(spacing: 4) {
                    if banner.offersDateChange {
                        action("改日期") { onChangeDate(target) }
                    }
                    action("撤回") { onUndo(target) }
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.leading, 18)
        .padding(.trailing, banner.undoTarget == nil ? 18 : 10)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        // The banner stands out by using the other appearance's colors.
        .environment(\.colorScheme, colorScheme == .dark ? .light : .dark)
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in center.hold() }
                .onEnded { _ in center.scheduleDismissal() }
        )
    }

    private func action(_ title: LocalizedStringKey, perform: @escaping () -> Void) -> some View {
        Button {
            center.dismiss()
            perform()
        } label: {
            Text(title)
                .foregroundStyle(theme.accentText)
                .padding(.horizontal, 8)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}
