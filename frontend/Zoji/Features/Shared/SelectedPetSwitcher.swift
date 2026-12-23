import SwiftUI

struct SelectedPetSwitcher: View {
    enum Style: Equatable {
        case avatar
        case capsule
    }

    enum Purpose {
        case selection
        case records
        case reminders

        func accessibilityLabel(for selection: SelectedPet) -> String {
            switch self {
            case .selection:
                return selection.isShared
                    ? String(localized: "切换到家人共享的 \(selection.pet.name)", locale: L10n.locale)
                    : String(localized: "切换到 \(selection.pet.name)", locale: L10n.locale)
            case .records:
                return String(localized: "查看 \(selection.pet.name) 的记录", locale: L10n.locale)
            case .reminders:
                return String(localized: "查看 \(selection.pet.name) 的健康提醒", locale: L10n.locale)
            }
        }
    }

    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let pets: [SelectedPet]
    let selectedID: SelectedPet.ID?
    let style: Style
    let purpose: Purpose
    let onSelect: (SelectedPet) -> Void
    var onAdd: (() -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: style == .avatar ? 12 : 10) {
                ForEach(pets) { selection in
                    Button {
                        onSelect(selection)
                    } label: {
                        switch style {
                        case .avatar:
                            avatarLabel(selection)
                        case .capsule:
                            capsuleLabel(selection)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(purpose.accessibilityLabel(for: selection))
                    .accessibilityValue(selection.id == selectedID ? L10n.string("当前") : "")
                }

                if let onAdd, style == .avatar {
                    Button(action: onAdd) {
                        VStack(spacing: 7) {
                            Image(systemName: "plus")
                                .font(.title3.bold())
                                .foregroundStyle(theme.accent)
                                .frame(width: 48, height: 48)
                                .background(theme.accent.opacity(0.10), in: Circle())
                            Text("添加")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加宠物")
                }
            }
            .padding(.horizontal, style == .avatar ? 2 : 0)
            .padding(.vertical, style == .avatar ? 2 : 0)
        }
    }

    private func avatarLabel(_ selection: SelectedPet) -> some View {
        let isSelected = selection.id == selectedID
        return VStack(spacing: 7) {
            avatar(selection, size: 48, isSelected: isSelected)

            Text(selection.pet.name)
                .font(.caption.weight(isSelected ? .bold : .medium))
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.center)
                .frame(width: dynamicTypeSize.isAccessibilitySize ? 88 : 62)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func capsuleLabel(_ selection: SelectedPet) -> some View {
        let isSelected = selection.id == selectedID
        return HStack(spacing: 8) {
            avatar(selection, size: 32, isSelected: isSelected)
            Text(selection.pet.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(isSelected ? .white : .primary)
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(isSelected ? theme.accent : theme.surfaceMuted, in: Capsule())
    }

    private func avatar(_ selection: SelectedPet, size: CGFloat, isSelected: Bool) -> some View {
        PetAvatarView(
            avatarData: selection.pet.avatarData,
            avatarPresetID: selection.pet.avatarPresetID,
            fallbackSymbol: selection.pet.avatarSymbol,
            size: size,
            background: isSelected ? (style == .avatar ? theme.accent : .white.opacity(0.22)) : theme.accentSoft,
            foreground: isSelected ? .white : theme.accent
        )
        .overlay {
            if style == .avatar {
                Circle()
                    .strokeBorder(isSelected ? theme.accent : .clear, lineWidth: 2.5)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if selection.isShared {
                Image(systemName: "person.2.fill")
                    .font(.system(size: style == .avatar ? 8 : 6, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: style == .avatar ? 18 : 13, height: style == .avatar ? 18 : 13)
                    .background(theme.accent, in: Circle())
                    .overlay { Circle().stroke(theme.surface, lineWidth: style == .avatar ? 2 : 1) }
            }
        }
    }
}
