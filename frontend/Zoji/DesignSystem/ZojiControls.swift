import SwiftUI

/// Lays views out in rows, wrapping like words.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let rows = rows(in: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(
            width: proposal.width ?? rows.map(\.width).max() ?? 0,
            height: rows.last.map { $0.y + $0.height } ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for row in rows(in: bounds.width, subviews: subviews) {
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + row.y + (row.height - item.size.height) / 2),
                    proposal: ProposedViewSize(item.size)
                )
            }
        }
    }

    private struct Row {
        var items: [(index: Int, x: CGFloat, size: CGSize)] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(in width: CGFloat, subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width {
                size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if let last = rows.last, !last.items.isEmpty, last.width + spacing + size.width > width {
                rows.append(Row(y: last.y + last.height + spacing))
            }
            let x = rows[rows.count - 1].items.isEmpty ? 0 : rows[rows.count - 1].width + spacing
            rows[rows.count - 1].items.append((index, x, size))
            rows[rows.count - 1].width = x + size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

/// A capsule that is either chosen, available, or an outlined "add this" chip.
struct ChipButtonStyle: ButtonStyle {
    enum Kind { case choice(isSelected: Bool), add }

    @Environment(\.appColorTheme) private var theme
    let kind: Kind
    var minHeight: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: minHeight)
            .background {
                switch kind {
                case .choice(let isSelected):
                    Capsule().fill(isSelected ? theme.accentFill : theme.surface)
                case .add:
                    Capsule().strokeBorder(theme.line, lineWidth: 1.5)
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }

    private var foreground: Color {
        switch kind {
        case .choice(let isSelected): isSelected ? theme.onAccent : .primary
        case .add: theme.secondaryText
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(theme.onAccent)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(theme.accentFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

extension Font {
    /// Large type for a name. The rounded face lacks many Chinese characters and
    /// would mix two typefaces within one name, so those use the system's own.
    static func name(_ name: String, style: Font.TextStyle = .title) -> Font {
        let isLatin = name.unicodeScalars.allSatisfy { $0.value < 0x2E80 }
        return .system(style, design: isLatin ? .rounded : .default, weight: .heavy)
    }
}

extension View {
    /// The one card shape every list on the new pages uses.
    func groupSurface(cornerRadius: CGFloat = 22) -> some View {
        modifier(GroupSurface(cornerRadius: cornerRadius))
    }
}

private struct GroupSurface: ViewModifier {
    @Environment(\.appColorTheme) private var theme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content.background(theme.surface, in: shape).clipShape(shape)
    }
}

struct GroupLabel: View {
    @Environment(\.appColorTheme) private var theme
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(theme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}
