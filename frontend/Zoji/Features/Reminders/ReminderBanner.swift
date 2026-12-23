import SwiftUI
import UIKit

struct ReminderBanner: Identifiable {
    let id = UUID()
    let message: String
    let announcement: String
    /// Set when the completion can be taken back from here.
    let undoTarget: UndoTarget?
    var isSuccess = true

    struct UndoTarget: Hashable {
        let reminderID: UUID
        let sharedPetID: String?
    }

    static func completed(_ reminder: ReminderItem, nextDueAt: Date?, sharedPetID: String?) -> Self {
        let title = L10n.dynamic(reminder.title)
        let next = nextDueAt.map { ReminderText.day($0) }
        let message = next.map { L10n.string("undo.banner.completed.next \(title) \($0)") }
            ?? L10n.string("undo.banner.completed \(title)")
        return Self(
            message: message,
            announcement: next.map { L10n.string("undo.banner.completed.next.spoken \(title) \($0)") }
                ?? L10n.string("undo.banner.completed.spoken \(title)"),
            undoTarget: UndoTarget(reminderID: reminder.id, sharedPetID: sharedPetID)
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
        case .recordChanged: .plain(L10n.string("undo.banner.recordChanged"), isSuccess: false)
        }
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onUndo: (ReminderBanner.UndoTarget) -> Void

    private var center: ReminderBannerCenter { .shared }

    var body: some View {
        Group {
            if let banner = center.banner {
                content(banner)
                    .id(banner.id)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
    }

    private func content(_ banner: ReminderBanner) -> some View {
        let isLarge = dynamicTypeSize.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Label(banner.message, systemImage: banner.isSuccess ? "checkmark.circle.fill" : "info.circle.fill")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: isLarge || banner.undoTarget != nil ? .infinity : nil, alignment: .leading)
                .accessibilityAddTraits(.isStaticText)
            if let target = banner.undoTarget {
                if !isLarge {
                    Rectangle()
                        .fill(.white.opacity(0.3))
                        .frame(width: 1, height: 24)
                        .accessibilityHidden(true)
                }
                Button {
                    center.dismiss()
                    onUndo(target)
                } label: {
                    Text(L10n.string("undo.action"))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(maxWidth: isLarge ? .infinity : nil, minHeight: 44)
                        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: !isLarge, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, banner.undoTarget == nil || isLarge ? 16 : 6)
        .padding(.vertical, banner.undoTarget == nil || isLarge ? 12 : 6)
        .background(ReminderPalette.banner(theme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in center.hold() }
                .onEnded { _ in center.scheduleDismissal() }
        )
    }
}

enum ReminderPalette {
    /// The dark themes' deep accents are too light for white text, so they are
    /// darkened until the contrast reaches 4.5:1.
    static func banner(_ theme: AppColorTheme) -> Color {
        Color(uiColor: UIColor { traits in
            var color = UIColor(theme.accentDeep).resolvedColor(with: traits)
            while contrastWithWhite(color) < 4.5 { color = color.darkened() }
            return color
        })
    }

    static func contrastWithWhite(_ color: UIColor) -> CGFloat {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: nil)
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 1.05 / (0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue) + 0.05)
    }
}

private extension UIColor {
    func darkened() -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: nil)
        return UIColor(red: red * 0.95, green: green * 0.95, blue: blue * 0.95, alpha: 1)
    }
}
