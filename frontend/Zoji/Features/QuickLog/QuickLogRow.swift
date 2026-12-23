import SwiftUI

/// The row of things this pet's owner logs most, plus everything else.
struct QuickLogRow: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let pet: SelectedPet
    let onSelect: (QuickLogKind?) -> Void

    var body: some View {
        let kinds = QuickLogKind.frequent(for: pet.pet, records: pet.records)
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8, alignment: .top),
            count: dynamicTypeSize.isAccessibilitySize ? 2 : 4
        )
        VStack(spacing: 8) {
            GroupLabel(text: String(localized: "记一笔 · \(pet.pet.name)", locale: L10n.locale))
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Array(kinds.enumerated()), id: \.element) { index, kind in
                    button(kind.displayName, symbol: kind.symbol, isPrimary: index == 0) { onSelect(kind) }
                        .accessibilityLabel(String(
                            localized: "给\(pet.pet.name)记\(kind.displayName)", locale: L10n.locale
                        ))
                }
                button(L10n.string("更多"), symbol: "ellipsis", isPrimary: false) { onSelect(nil) }
                    .accessibilityLabel(String(localized: "给\(pet.pet.name)记别的", locale: L10n.locale))
            }
        }
    }

    private func button(
        _ title: String, symbol: String, isPrimary: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(isPrimary ? theme.onAccent : theme.accentText)
                    .frame(height: 26)
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(isPrimary ? theme.onAccent : Color.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity)
            .background(
                isPrimary ? theme.accentFill : theme.surface,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
