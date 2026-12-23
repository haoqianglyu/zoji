import SwiftUI

enum TwoColumn {
    /// Two columns narrower than a small phone help nobody: below this, one
    /// column of a comfortable width is centered instead.
    static let minimumWidth: CGFloat = 700
    static let maximumSingleWidth: CGFloat = 560
}

/// One column on a narrow screen, two on a wide one.
///
/// The leading column keeps its identity when the width changes, so its scroll
/// position and whatever is open in it stay put while the phone is folded.
struct TwoColumnLayout<Leading: View, Trailing: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// Space between the columns, on top of the margins they bring themselves.
    var gutter: CGFloat = 18
    @ViewBuilder var leading: (_ isTwoColumn: Bool) -> Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        GeometryReader { proxy in
            let isTwoColumn = horizontalSizeClass == .regular && proxy.size.width >= TwoColumn.minimumWidth
            HStack(spacing: isTwoColumn ? gutter : 0) {
                leading(isTwoColumn)
                    .frame(width: isTwoColumn ? leadingWidth(in: proxy) : min(proxy.size.width, TwoColumn.maximumSingleWidth))
                if isTwoColumn {
                    trailing.frame(maxWidth: .infinity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// Puts the gap on the middle of the display, where it folds, even though
    /// the tab bar beside the content takes width from one side only.
    private func leadingWidth(in proxy: GeometryProxy) -> CGFloat {
        let frame = proxy.frame(in: .global)
        let displayWidth = frame.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing
        let displayMinX = frame.minX - proxy.safeAreaInsets.leading
        let ideal = displayMinX + displayWidth / 2 - gutter / 2 - frame.minX
        let smallest = (frame.width - gutter) * 0.4
        return min(max(ideal, smallest), frame.width - gutter - smallest)
    }
}
