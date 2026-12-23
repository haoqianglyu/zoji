import SwiftUI

struct TransientSuccessBanner: View {
    @Environment(\.appColorTheme) private var theme
    @Binding var message: String?

    var body: some View {
        Group {
            if let displayedMessage = message {
                Label(displayedMessage, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(theme.accentDeep, in: Capsule())
                    .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .task(id: message) {
            guard let currentMessage = message else { return }
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled, message == currentMessage else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                message = nil
            }
        }
    }
}
