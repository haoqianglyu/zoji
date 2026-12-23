import SwiftUI

struct FamilyOwnedPetSharingView: View {
    let petID: UUID
    let onInvite: (FamilyAccessRole) -> Void

    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var memberPendingRemoval: FamilyShareMember?
    @State private var isUpdatingMemberID: String?
    @State private var operationMessage: String?

    private var sharedPet: FamilySharedPet? {
        familyStore.ownedSharedPets.first { $0.pet.id == petID }
    }

    private var managedMembers: [FamilyShareMember] {
        sharedPet?.caregivers.filter { $0.role != .owner && $0.status != .removed } ?? []
    }

    var body: some View {
        List {
            if let sharedPet {
                Section {
                    HStack(spacing: 13) {
                        PetAvatarView(
                            avatarData: sharedPet.pet.avatarData,
                            avatarPresetID: sharedPet.pet.avatarPresetID,
                            fallbackSymbol: sharedPet.pet.avatarSymbol,
                            size: 54
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            Text(sharedPet.pet.name).font(.headline)
                            Text("每位成员只拥有这只宠物的独立权限")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    if managedMembers.isEmpty {
                        ContentUnavailableView(
                            "还没有共同照护者",
                            systemImage: "person.2",
                            description: Text("新增成员后，可在这里单独调整权限或撤回这只宠物。")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(managedMembers) { member in
                            HStack(spacing: 12) {
                                memberAvatar(member)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(L10n.dynamic(member.displayName))
                                        .font(.headline)
                                    if let accountIdentifier = member.accountIdentifier {
                                        Text(accountIdentifier)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                    Text(member.accessSummary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isUpdatingMemberID == member.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Menu {
                                        Button {
                                            update(member, to: .editor, in: sharedPet)
                                        } label: {
                                            Label(
                                                "可编辑",
                                                systemImage: member.role == .editor
                                                    ? "checkmark"
                                                    : FamilyAccessRole.editor.symbol
                                            )
                                        }
                                        .disabled(member.role == .editor)

                                        Button {
                                            update(member, to: .viewer, in: sharedPet)
                                        } label: {
                                            Label(
                                                "仅查看",
                                                systemImage: member.role == .viewer
                                                    ? "checkmark"
                                                    : FamilyAccessRole.viewer.symbol
                                            )
                                        }
                                        .disabled(member.role == .viewer)

                                        Divider()
                                        Button(role: .destructive) {
                                            memberPendingRemoval = member
                                        } label: {
                                            Label("撤回这只宠物", systemImage: "person.badge.minus")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                            .font(.title3)
                                    }
                                    .accessibilityLabel("管理\(L10n.dynamic(member.displayName))")
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                } header: {
                    Text("共同照护者")
                } footer: {
                    Text("邀请接受前，Apple 可能不会提供成员姓名；姓名或账户信息可用后会自动显示。")
                }

                Section("新增成员") {
                    Button { onInvite(.editor) } label: {
                        Label("邀请可编辑成员", systemImage: FamilyAccessRole.editor.symbol)
                    }
                    Button { onInvite(.viewer) } label: {
                        Label("邀请仅查看成员", systemImage: FamilyAccessRole.viewer.symbol)
                    }
                }
            } else {
                ContentUnavailableView(
                    "暂时无法读取共享成员",
                    systemImage: "icloud.slash",
                    description: Text("返回家庭共享页面下拉刷新后再试。")
                )
                .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("共享成员")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "撤回\(memberPendingRemoval?.displayName ?? "这位成员")对这只宠物的访问？",
            isPresented: Binding(
                get: { memberPendingRemoval != nil },
                set: { if !$0 { memberPendingRemoval = nil } }
            )
        ) {
            Button("取消", role: .cancel) { memberPendingRemoval = nil }
            Button("撤回这只宠物", role: .destructive) {
                guard let member = memberPendingRemoval, let sharedPet else { return }
                remove(member, from: sharedPet)
            }
        } message: {
            Text("只撤回当前这只宠物；该成员对其他宠物的共享不会受到影响。")
        }
        .alert("成员权限", isPresented: Binding(
            get: { operationMessage != nil },
            set: { if !$0 { operationMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { operationMessage = nil }
        } message: {
            Text(operationMessage ?? "操作已完成。")
        }
    }

    private func memberAvatar(_ member: FamilyShareMember) -> some View {
        Image(systemName: member.status == .pending
            ? "person.crop.circle.badge.clock"
            : (member.role == .editor ? "person.crop.circle.badge.checkmark" : "person.crop.circle"))
            .font(.title2)
            .foregroundStyle(theme.accent)
            .frame(width: 42, height: 42)
            .background(theme.accentSoft, in: Circle())
    }

    private func update(_ member: FamilyShareMember, to role: FamilyAccessRole, in sharedPet: FamilySharedPet) {
        isUpdatingMemberID = member.id
        Task {
            defer { isUpdatingMemberID = nil }
            do {
                try await familyStore.updatePermission(for: member, in: sharedPet, to: role)
                operationMessage = String(localized: "已将\(member.displayName)设为“\(role.displayName)”。", locale: L10n.locale)
            } catch {
                operationMessage = error.localizedDescription
            }
        }
    }

    private func remove(_ member: FamilyShareMember, from sharedPet: FamilySharedPet) {
        isUpdatingMemberID = member.id
        memberPendingRemoval = nil
        Task {
            defer { isUpdatingMemberID = nil }
            do {
                try await familyStore.remove(member, from: sharedPet)
                operationMessage = String(localized: "已撤回\(member.displayName)对“\(sharedPet.pet.name)”的访问。", locale: L10n.locale)
            } catch {
                operationMessage = error.localizedDescription
            }
        }
    }
}
