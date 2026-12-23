import SwiftUI

struct UnitSystemPickerSheet: View {
    @Binding var selection: AppUnitSystem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ForEach(AppUnitSystem.allCases) { option in
                    Button {
                        selection = option
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: option.symbol)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(theme.accent)
                                .frame(width: 40, height: 40)
                                .background(theme.accentSoft, in: Circle())

                            VStack(alignment: .leading, spacing: 3) {
                                Text(option.displayName)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(option.detailText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if selection == option {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(theme.accent)
                            } else {
                                Image(systemName: "circle")
                                    .font(.title3)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity, minHeight: 70)
                        .background(
                            selection == option ? theme.accentSoft : theme.surface,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(
                                    selection == option
                                        ? theme.accent.opacity(0.45)
                                        : Color.secondary.opacity(0.10)
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }
            .padding(20)
            .background(theme.background)
            .navigationTitle("单位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(350)])
        .presentationDragIndicator(.visible)
    }
}

struct ColorThemePickerSheet: View {
    @Binding var selection: AppColorTheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var currentTheme

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(AppColorTheme.allCases) { theme in
                        Button {
                            selection = theme
                            dismiss()
                        } label: {
                            HStack(spacing: 11) {
                                Image(systemName: theme.symbol)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(theme.accent)
                                    .frame(width: 34, height: 34)
                                    .background(theme.accentSoft, in: Circle())

                                Text(theme.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                                    .layoutPriority(1)

                                Spacer(minLength: 4)

                                if selection == theme {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            .padding(.horizontal, 13)
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(
                                selection == theme ? theme.accentSoft : currentTheme.surface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(selection == theme ? theme.accent.opacity(0.45) : Color.secondary.opacity(0.10))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(selection == theme ? L10n.string("已选择") : "")
                    }
                }
                .padding(20)
            }
            .background(currentTheme.background)
            .navigationTitle("配色主题")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .tint(selection.accent)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
