import SwiftUI
import UIKit

/// Says once that reminders of shared pets now ring here too, before they do.
struct FamilyNoticeCard: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.openURL) private var openURL
    let pets: [FamilySharedPet]
    var notices = FamilyNotices.shared
    let onShowDetails: (FamilySharedPet) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
            FlowLayout(spacing: 8) { buttons }
                .padding(.top, 2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: pets.map(\.id)) { notices.markShown(pets) }
        .transition(.opacity)
    }

    private var name: String { Self.names(pets.map(\.pet.name)) }

    /// "豆包", "豆包和啾啾", "3 只共享宠物".
    static func names(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        case 2: String(localized: "\(names[0])和\(names[1])", locale: L10n.locale)
        default: String(localized: "\(names.count) 只共享宠物", locale: L10n.locale)
        }
    }

    private var title: String {
        switch notices.permission {
        case .allowed: String(localized: "\(name)的提醒，你这边也会响了", locale: L10n.locale)
        case .undecided: String(localized: "要在\(name)该照顾时提醒你吗？", locale: L10n.locale)
        case .denied: String(localized: "\(name)的提醒现在可以通知你", locale: L10n.locale)
        }
    }

    private var message: String {
        switch notices.permission {
        case .allowed: L10n.string("到点时这台设备会通知你。不想收，可以在共享详情里关掉。")
        case .undecided: String(localized: "允许通知后，\(name)的提醒到点时这台设备也会响。", locale: L10n.locale)
        case .denied: L10n.string("这台设备关了爪记的通知。想收的话，去系统设置里打开。")
        }
    }

    @ViewBuilder
    private var buttons: some View {
        switch notices.permission {
        case .allowed:
            button("知道了", isMain: true) { notices.close(pets) }
            button("去看看", isMain: false) {
                if let pet = pets.first { onShowDetails(pet) }
                notices.close(pets)
            }
        case .undecided:
            button("允许通知", isMain: true) { Task { await notices.allow(pets) } }
            button("暂不", isMain: false) { notices.decline(pets) }
        case .denied:
            button("去设置", isMain: true) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                notices.close(pets)
            }
            button("不用了", isMain: false) { notices.decline(pets) }
        }
    }

    private func button(_ title: LocalizedStringKey, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } label: {
            Text(title)
        }
        .buttonStyle(ChipButtonStyle(kind: .choice(isSelected: isMain)))
    }
}

/// The switch on a shared pet's page.
struct FamilyNoticeSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appColorTheme) private var theme
    @Environment(\.openURL) private var openURL
    let pet: FamilySharedPet
    var notices = FamilyNotices.shared
    @State private var isWorking = false

    var body: some View {
        Section {
            Toggle("提醒也通知我", isOn: Binding(
                get: { notices.isOn(pet) },
                set: { isOn in
                    isWorking = true
                    Task {
                        await notices.set(isOn, for: pet)
                        isWorking = false
                    }
                }
            ))
            .disabled(isWorking)
            if notices.permission == .denied {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    (Text("这台设备关了爪记的通知") + Text(verbatim: " · ")
                        + Text("去设置").fontWeight(.semibold).foregroundStyle(theme.accentText))
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryText)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            }
        } footer: {
            Text(pet.canEdit
                 ? "\(pet.pet.name)的提醒到点时，这台设备会收到通知。只对这台设备生效，不影响其他家人。"
                 : "\(pet.pet.name)的提醒到点时，这台设备会收到通知，但不能在通知上打勾。只对这台设备生效。")
        }
        .task(id: scenePhase) { await notices.refreshPermission() }
    }
}
