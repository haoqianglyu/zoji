import SwiftUI

/// Tells people who knew the five-tab layout where two of the tabs went.
/// Shown until it is closed, and never to someone who starts with this version.
enum MovedNotice {
    static let storageKey = "zoji.moved-notice.v1"

    /// Call once at launch, before anything else can accept the privacy terms:
    /// having accepted them already is what tells an update from a new install.
    static func prepare(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: storageKey) == nil else { return }
        defaults.set(defaults.bool(forKey: AppPrivacyConsent.storageKey), forKey: storageKey)
    }
}

struct MovedNoticeCard: View {
    @Environment(\.appColorTheme) private var theme
    @AppStorage(MovedNotice.storageKey) private var isVisible = false

    var body: some View {
        if isVisible, !PersistenceController.isMarketingDemo || MovedNoticeCard.isForced {
            HStack(spacing: 10) {
                Image(systemName: "signpost.right")
                    .foregroundStyle(theme.accentDeepText)
                    .accessibilityHidden(true)
                Text("提醒搬到了今天，设置在右上角")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accentDeepText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { isVisible = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(theme.accentDeepText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
            .padding(.leading, 14)
            .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .transition(.opacity)
        }
    }

    private static var isForced: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-zojiShowMovedNotice")
        #else
        false
        #endif
    }
}
