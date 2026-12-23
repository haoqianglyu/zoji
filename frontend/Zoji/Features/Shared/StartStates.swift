import SwiftUI

/// Progress of the first restore from iCloud.
struct InitialCloudRestoreBanner: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store

    var body: some View {
        let phase = store.initialCloudRestorePhase
        let isDelayed: Bool = {
            if case .delayed = phase { return true }
            return false
        }()

        return ZojiCard {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.accentSoft)
                        .frame(width: 48, height: 48)

                    if isDelayed {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(theme.accent)
                    } else {
                        ProgressView()
                            .tint(theme.accent)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(isDelayed ? L10n.string("iCloud 同步时间较长") : restoreTitle(for: phase))
                        .font(.headline)

                    Text(restoreDetail(for: phase))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if isDelayed {
                        Button("重新检查") {
                            NotificationCenter.default.post(
                                name: InitialCloudRestore.retryNotification,
                                object: nil
                            )
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 0)
            }
        }
    }

    private func restoreTitle(for phase: InitialCloudRestorePhase) -> String {
        if case .checking = phase {
            return L10n.string("正在检查 iCloud 资料…")
        }
        return L10n.string("正在从 iCloud 恢复资料…")
    }

    private func restoreDetail(for phase: InitialCloudRestorePhase) -> String {
        if case .delayed = phase {
            return L10n.string("资料会继续在后台恢复，你可以先使用已显示的内容。")
        }

        let count = phase.restoredPetCount
        guard count > 0 else {
            return L10n.string("正在查找宠物档案、健康记录和提醒。")
        }
        return String(
            localized: "已找到 \(count) 只宠物，其他资料会继续同步。",
            locale: L10n.locale
        )
    }
}

/// Shown while there is no pet in daily use.
struct EmptyPetState: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    let onCreate: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle()
                    .fill(theme.accentSoft)
                    .frame(width: 132, height: 132)
                Circle()
                    .stroke(theme.accent.opacity(0.12), lineWidth: 1)
                    .frame(width: 164, height: 164)
                Image(systemName: store.inactivePets.isEmpty ? "pawprint.fill" : "archivebox.fill")
                    .font(.system(size: 58, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }

            VStack(spacing: 10) {
                Text(store.inactivePets.isEmpty ? "先认识一下你的伙伴" : "日常档案已清空")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                Text(store.inactivePets.isEmpty
                     ? "建立宠物档案后，疫苗、驱虫、体检和就医记录都会整理在它的专属时间线里。"
                     : "归档与纪念资料仍被完整保留，可到“设置 → 管理宠物档案”中查看或恢复。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }

            Button {
                onCreate()
            } label: {
                Label("创建宠物档案", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .foregroundStyle(theme.onAccent)
                    .background(theme.accentFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(26)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

struct PetEditorPresentation: Identifiable {
    let id = UUID()
    let pet: Pet?
}
