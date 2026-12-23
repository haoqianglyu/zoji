import CloudKit
import Combine
import CoreTransferable
import SwiftUI

struct FamilySharingView: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var ownedSharedPetIDs = Set<UUID>()
    @State private var hasCheckedOwnedShares = false
    @State private var ownedShareCheckTimedOut = false
    @State private var ownedShareCheckDeadline: Task<Void, Never>?
    @State private var preparingInvitationPetID: UUID?
    @State private var preparedInvitation: PreparedFamilyInvitation?
    @State private var invitationError: String?
    @State private var managedPetID: UUID?

    private var memberOverviews: [FamilyMemberOverview] {
        var grouped: [String: FamilyMemberOverview] = [:]
        for sharedPet in familyStore.ownedSharedPets {
            for member in sharedPet.caregivers where member.role != .owner && member.status != .removed {
                let access = FamilyMemberPetAccess(
                    petID: sharedPet.pet.id,
                    petName: sharedPet.pet.name,
                    member: member
                )
                if var overview = grouped[member.personID] {
                    overview.accesses.append(access)
                    grouped[member.personID] = overview
                } else {
                    grouped[member.personID] = FamilyMemberOverview(
                        id: member.personID,
                        displayName: member.displayName,
                        accesses: [access]
                    )
                }
            }
        }
        return grouped.values.sorted {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "person.2.crop.square.stack.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 66, height: 66)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    Text("和家人一起照顾宠物")
                        .font(.title2.bold())

                    Text("可以按宠物邀请家人共同维护资料、生活与健康记录和提醒。邀请时可选择“可更改”或“仅查看”。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
            }

            Section("共享的内容") {
                sharingContentRow("宠物资料与头像", symbol: "pawprint.fill")
                sharingContentRow("生活与健康记录、照片和附件", symbol: "list.bullet.clipboard.fill")
                sharingContentRow("提醒规则与完成记录", symbol: "bell.badge.fill")
            }

            if !familyStore.sharedPets.isEmpty {
                Section {
                    ForEach(familyStore.sharedPets) { sharedPet in
                        NavigationLink {
                            FamilySharedPetDetailView(sharedPet: sharedPet)
                        } label: {
                            HStack(spacing: 13) {
                                PetAvatarView(
                                    avatarData: sharedPet.pet.avatarData,
                                    avatarPresetID: sharedPet.pet.avatarPresetID,
                                    fallbackSymbol: sharedPet.pet.avatarSymbol,
                                    size: 46
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(sharedPet.pet.name)
                                        .font(.headline)
                                    Text("家庭共享 · \(sharedPet.role.displayName)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                } header: {
                    Text("家人分享给我")
                } footer: {
                    Text("共享档案会出现在首页和记录页；有编辑权限时，家人的修改会同步到同一份 iCloud 数据。")
                }
            }

            if !memberOverviews.isEmpty {
                Section {
                    ForEach(memberOverviews) { overview in
                        NavigationLink {
                            FamilyMemberOverviewView(
                                personID: overview.id,
                                fallbackName: L10n.dynamic(overview.displayName)
                            )
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(theme.accent)
                                    .frame(width: 42, height: 42)
                                    .background(theme.accentSoft, in: Circle())
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L10n.dynamic(overview.displayName)).font(.headline)
                                    Text(accessiblePetCountText(overview.accesses.count))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("家庭成员")
                } footer: {
                    Text("从成员视角查看每只宠物的独立权限；撤回一只宠物不会影响其他宠物。")
                }
            }

            Section {
                if store.activePets.isEmpty {
                    ContentUnavailableView {
                        Label("还没有宠物档案", systemImage: "pawprint")
                    } description: {
                        Text("先添加宠物，之后可以按宠物分别邀请家人。")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(store.activePets) { pet in
                        HStack(spacing: 13) {
                            PetAvatarView(
                                avatarData: pet.avatarData,
                                avatarPresetID: pet.avatarPresetID,
                                fallbackSymbol: pet.avatarSymbol,
                                size: 46
                            )

                            VStack(alignment: .leading, spacing: 4) {
                                Text(pet.name)
                                    .font(.headline)
                                Text(sharingStatusText(for: pet))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            if isOwnedSharedPet(pet) {
                                Button {
                                    managedPetID = pet.id
                                } label: {
                                    shareCapsuleLabel(
                                        "管理",
                                        systemImage: "person.2.badge.gearshape.fill"
                                    )
                                }
                                .buttonStyle(.plain)
                            } else if ownedShareCheckTimedOut {
                                Button {
                                    Task { await refreshSharingState() }
                                } label: {
                                    shareCapsuleLabel(
                                        "重试",
                                        systemImage: "arrow.clockwise.icloud"
                                    )
                                }
                                .buttonStyle(.plain)
                            } else if familyStore.isRefreshing {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("检查中")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                            } else if hasCheckedOwnedShares {
                                Menu {
                                    inviteShareLink(for: pet, role: .editor)
                                    inviteShareLink(for: pet, role: .viewer)
                                } label: {
                                    shareCapsuleLabel(
                                        "邀请",
                                        systemImage: "person.badge.plus"
                                    )
                                }
                                .buttonStyle(.plain)
                            } else {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("检查中")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            } header: {
                Text("我分享的宠物")
            } footer: {
                Text(availabilityDetail)
            }

            Section {
                HStack(alignment: .top, spacing: 13) {
                    Image(systemName: "person.2.badge.gearshape.fill")
                        .foregroundStyle(theme.accent)
                        .frame(width: 28, height: 28)
                        .background(theme.accentSoft, in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        Text("发送邀请前选择权限")
                            .font(.subheadline.weight(.semibold))
                        Text("点击“邀请”后，爪记会先让你明确选择“允许一起编辑”或“仅允许查看”，再选择家人。拥有者仍可随时管理成员或停止共享。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("当前权限")
            } footer: {
                Text("完成提醒时使用 CloudKit 原子校验，同一期不会因多人点击而重复生成记录。")
            }

            Section {
                if let syncMessage = familyStore.syncState.message {
                    HStack {
                        Label(L10n.dynamic(syncMessage), systemImage: syncStatusSymbol)
                            .foregroundStyle(syncStatusColor)
                        Spacer()
                        if case .syncing = familyStore.syncState {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                }

                if case .failed = familyStore.syncState {
                    Button {
                        familyStore.retrySync()
                    } label: {
                        Label("重试未同步的修改", systemImage: "arrow.clockwise.icloud")
                    }
                }

                Button {
                    Task { await refreshSharingState() }
                } label: {
                    HStack {
                        Label("刷新共享数据", systemImage: "arrow.clockwise.icloud.fill")
                        Spacer()
                        if familyStore.isRefreshing {
                            ProgressView()
                        }
                    }
                }
                .disabled(familyStore.isRefreshing)

                if let sharingStatusMessage = familyStore.statusMessage {
                    Text(L10n.dynamic(sharingStatusMessage))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if !familyStore.recentActivities.isEmpty {
                Section("家庭动态") {
                    ForEach(familyStore.recentActivities.prefix(5)) { activity in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: activity.kind == .joined ? "person.badge.plus" : "person.badge.minus")
                                .foregroundStyle(theme.accent)
                                .frame(width: 34, height: 34)
                                .background(theme.accentSoft, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L10n.dynamic(activity.message))
                                    .font(.subheadline.weight(activity.isAcknowledged ? .regular : .semibold))
                                Text(L10n.date(activity.occurredAt, dateStyle: .abbreviated, timeStyle: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section {
                Label("共享邀请通过 Apple 的私有 CloudKit 完成，爪记不建立公开家庭成员目录，也不需要手机号登录。", systemImage: "lock.icloud.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("家庭共享")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: Binding(
            get: { managedPetID != nil },
            set: { isPresented in
                if !isPresented { managedPetID = nil }
            }
        )) {
            if let managedPetID,
               let pet = store.pets.first(where: { $0.id == managedPetID }) {
                FamilyOwnedPetSharingView(
                    petID: managedPetID,
                    onInvite: { role in
                        prepareInvitation(for: pet, role: role)
                    }
                )
            }
        }
        .overlay {
            if let petID = preparingInvitationPetID,
               let pet = store.pets.first(where: { $0.id == petID }) {
                ZStack {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
                    VStack(spacing: 13) {
                        ProgressView()
                            .controlSize(.large)
                        Text("正在准备\(pet.name)的邀请…")
                            .font(.headline)
                        Text("准备完成后才能发送，请稍候")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
            }
        }
        .sheet(item: $preparedInvitation) { invitation in
            PreparedFamilyInvitationView(invitation: invitation)
        }
        .alert("无法准备邀请", isPresented: Binding(
            get: { invitationError != nil },
            set: { if !$0 { invitationError = nil } }
        )) {
            Button("知道了", role: .cancel) { invitationError = nil }
        } message: {
            Text(invitationError ?? "请稍后重试。")
        }
        .task {
            await refreshSharingState()
        }
        .refreshable {
            await refreshSharingState()
        }
        .onDisappear {
            ownedShareCheckDeadline?.cancel()
            ownedShareCheckDeadline = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: FamilySharingService.didAcceptShareNotification)
            .receive(on: DispatchQueue.main)) { notification in
            if let error = notification.userInfo?["error"] as? Error {
                familyStore.statusMessage = String(localized: "接受邀请失败：\(error.localizedDescription)", locale: L10n.locale)
            } else {
                familyStore.statusMessage = L10n.string("家庭邀请已接受，正在读取共享档案。")
                Task { await refreshSharingState() }
            }
        }
    }

    private var availabilityDetail: String {
        if PersistenceController.isCloudKitConfigured {
            return L10n.string("点击“邀请”先选择权限，再从 Apple 的共享面板选择家人。对方只会看到这只宠物。")
        }
        return L10n.string("当前构建未启用 iCloud，只保存到本机。启用 CloudKit 并完成共享联调后，才会出现“邀请家人”按钮。")
    }

    private var syncStatusSymbol: String {
        switch familyStore.syncState {
        case .idle: "checkmark.icloud.fill"
        case .syncing: "arrow.triangle.2.circlepath.icloud.fill"
        case .pending: "clock.badge"
        case .failed: "exclamationmark.icloud.fill"
        }
    }

    private var syncStatusColor: Color {
        if case .failed = familyStore.syncState { return .orange }
        return theme.accent
    }

    private func sharingContentRow(_ title: String, symbol: String) -> some View {
        Label(L10n.dynamic(title), systemImage: symbol)
    }

    private func sharingStatusText(for pet: Pet) -> String {
        if isOwnedSharedPet(pet) { return L10n.string("已开启家庭共享") }
        if ownedShareCheckTimedOut { return L10n.string("iCloud 响应较慢，请重试") }
        if familyStore.isRefreshing { return L10n.string("正在检查共享状态…") }
        return hasCheckedOwnedShares
            ? L10n.string("当前仅自己可见")
            : L10n.string("正在检查共享状态…")
    }

    private func isOwnedSharedPet(_ pet: Pet) -> Bool {
        if PersistenceController.isMarketingFamilyScreenshot {
            return familyStore.ownedSharedPets.contains { $0.pet.name == pet.name }
        }
        return ownedSharedPetIDs.contains(pet.id)
    }

    private func accessiblePetCountText(_ count: Int) -> String {
        if count == 1 {
            return L10n.string("可访问 1 只宠物")
        }
        return String(localized: "可访问 \(count) 只宠物", locale: L10n.locale)
    }

    private func shareCapsuleLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
            Text(L10n.dynamic(title))
                .lineLimit(1)
                .minimumScaleFactor(0.88)
        }
            .font(.caption.weight(.semibold))
            .foregroundStyle(theme.accent)
            .frame(width: 104, height: 34)
            .background(theme.accentSoft, in: Capsule())
    }

    @ViewBuilder
    private func inviteShareLink(
        for pet: Pet,
        role: FamilyAccessRole,
        title: String? = nil
    ) -> some View {
        Button {
            prepareInvitation(for: pet, role: role)
        } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(L10n.dynamic(title ?? (role == .editor ? "允许一起编辑" : "仅允许查看")))
                    Text(L10n.dynamic(role == .editor
                         ? "可修改资料、记录、附件和提醒"
                         : "不能修改或删除任何内容"))
                }
            } icon: {
                Image(systemName: role.symbol)
            }
        }
    }

    private func prepareInvitation(for pet: Pet, role: FamilyAccessRole) {
        guard preparingInvitationPetID == nil else { return }
        preparingInvitationPetID = pet.id
        invitationError = nil
        Task {
            do {
                let sharePayload = try await store.familySharePayload(for: pet)
                let share = try await FamilySharingService.shared.prepareOrUpdateShare(payload: sharePayload)
                preparedInvitation = PreparedFamilyInvitation(
                    pet: pet,
                    payload: sharePayload,
                    role: role,
                    share: share
                )
            } catch {
                invitationError = error.localizedDescription
            }
            preparingInvitationPetID = nil
        }
    }

    private func refreshSharingState() async {
        if PersistenceController.isMarketingDemo {
            ownedSharedPetIDs = Set(familyStore.ownedSharedPets.map(\.pet.id))
                .intersection(store.pets.map(\.id))
            hasCheckedOwnedShares = true
            ownedShareCheckTimedOut = false
            return
        }
        guard PersistenceController.isCloudKitConfigured else { return }
        ownedShareCheckDeadline?.cancel()
        hasCheckedOwnedShares = false
        ownedShareCheckTimedOut = false
        ownedShareCheckDeadline = Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, familyStore.isRefreshing else { return }
            ownedShareCheckTimedOut = true
        }
        defer {
            ownedShareCheckDeadline?.cancel()
            ownedShareCheckDeadline = nil
        }
        if let cachedIDs = try? await FamilySharingLocalStore.shared.ownedPetIDs() {
            ownedSharedPetIDs = cachedIDs.intersection(store.pets.map(\.id))
            hasCheckedOwnedShares = true
        }
        let payloads: [FamilyPetSharePayload]
        do {
            payloads = try await store.familySharePayloads()
        } catch {
            invitationError = String(localized: "读取共享附件失败：\(error.localizedDescription)", locale: L10n.locale)
            return
        }
        await familyStore.refresh(privatePayloads: payloads)
        ownedSharedPetIDs = Set(familyStore.ownedSharedPets.map(\.pet.id))
            .intersection(store.pets.map(\.id))
        hasCheckedOwnedShares = true
        ownedShareCheckTimedOut = false
    }
}
