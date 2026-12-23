import SwiftUI

struct FamilyMemberPetAccess: Identifiable {
    let petID: UUID
    let petName: String
    let member: FamilyShareMember

    var id: String { "\(petID.uuidString)|\(member.id)" }
}

struct FamilyMemberOverview: Identifiable {
    let id: String
    let displayName: String
    var accesses: [FamilyMemberPetAccess]
}

extension FamilyShareMember {
    var accessSummary: String {
        status == .accepted
            ? role.displayName
            : "\(role.displayName) · \(status.displayName)"
    }
}

struct FamilyMemberOverviewView: View {
    let personID: String
    let fallbackName: String

    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var pendingRemoval: FamilyMemberPetAccess?
    @State private var showsRemoveAllConfirmation = false
    @State private var updatingAccessID: String?
    @State private var operationMessage: String?

    private var accesses: [FamilyMemberPetAccess] {
        familyStore.ownedSharedPets.flatMap { sharedPet in
            sharedPet.caregivers.compactMap { member in
                guard member.personID == personID,
                      member.role != .owner,
                      member.status != .removed else { return nil }
                return FamilyMemberPetAccess(
                    petID: sharedPet.pet.id,
                    petName: sharedPet.pet.name,
                    member: member
                )
            }
        }.sorted { $0.petName.localizedStandardCompare($1.petName) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(theme.accent)
                        .frame(width: 54, height: 54)
                        .background(theme.accentSoft, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(accesses.first?.member.displayName ?? fallbackName)
                            .font(.headline)
                        Text("每只宠物分别授权")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("宠物权限") {
                if accesses.isEmpty {
                    ContentUnavailableView(
                        "已无共享权限",
                        systemImage: "person.badge.minus",
                        description: Text("这位成员目前不能访问你的任何宠物。")
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(accesses) { access in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(access.petName).font(.headline)
                                Text(access.member.accessSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if updatingAccessID == access.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Menu {
                                    Button {
                                        update(access, to: .editor)
                                    } label: {
                                        Label(
                                            "可编辑",
                                            systemImage: access.member.role == .editor
                                                ? "checkmark"
                                                : FamilyAccessRole.editor.symbol
                                        )
                                    }
                                    .disabled(access.member.role == .editor)
                                    Button {
                                        update(access, to: .viewer)
                                    } label: {
                                        Label(
                                            "仅查看",
                                            systemImage: access.member.role == .viewer
                                                ? "checkmark"
                                                : FamilyAccessRole.viewer.symbol
                                        )
                                    }
                                    .disabled(access.member.role == .viewer)
                                    Divider()
                                    Button(role: .destructive) {
                                        pendingRemoval = access
                                    } label: {
                                        Label("撤回\(access.petName)", systemImage: "person.badge.minus")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title3)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            if !accesses.isEmpty {
                Section {
                    Button(role: .destructive) {
                        showsRemoveAllConfirmation = true
                    } label: {
                        HStack {
                            Label("撤销此成员的全部共享", systemImage: "person.crop.circle.badge.minus")
                            Spacer()
                            if updatingAccessID == "all" {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .disabled(updatingAccessID != nil)
                } footer: {
                    Text("会逐只撤回当前列出的宠物，不会删除宠物资料。")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .navigationTitle("成员权限")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "撤回“\(pendingRemoval?.petName ?? "这只宠物")”？",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingRemoval = nil }
            Button("只撤回这只宠物", role: .destructive) {
                guard let access = pendingRemoval else { return }
                remove(access)
            }
        } message: {
            Text("该成员对其他宠物的共享和权限保持不变。")
        }
        .alert(
            "撤销此成员的全部共享？",
            isPresented: $showsRemoveAllConfirmation
        ) {
            Button("撤销全部共享", role: .destructive) {
                removeAllAccess()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("将撤回对 \(accesses.count) 只宠物的访问；宠物资料和其他成员不受影响。")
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

    private func sharedPet(for access: FamilyMemberPetAccess) -> FamilySharedPet? {
        familyStore.ownedSharedPets.first { $0.pet.id == access.petID }
    }

    private func update(_ access: FamilyMemberPetAccess, to role: FamilyAccessRole) {
        guard let sharedPet = sharedPet(for: access) else { return }
        updatingAccessID = access.id
        Task {
            defer { updatingAccessID = nil }
            do {
                try await familyStore.updatePermission(
                    for: access.member,
                    in: sharedPet,
                    to: role
                )
                operationMessage = String(localized: "已将“\(access.petName)”设为\(role.displayName)。", locale: L10n.locale)
            } catch {
                operationMessage = error.localizedDescription
            }
        }
    }

    private func remove(_ access: FamilyMemberPetAccess) {
        guard let sharedPet = sharedPet(for: access) else { return }
        updatingAccessID = access.id
        pendingRemoval = nil
        Task {
            defer { updatingAccessID = nil }
            do {
                try await familyStore.remove(access.member, from: sharedPet)
                operationMessage = String(localized: "已撤回“\(access.petName)”，其他宠物保持不变。", locale: L10n.locale)
            } catch {
                operationMessage = error.localizedDescription
            }
        }
    }

    private func removeAllAccess() {
        let values = accesses
        guard !values.isEmpty else { return }
        updatingAccessID = "all"
        Task {
            defer { updatingAccessID = nil }
            var failures: [String] = []
            for access in values {
                guard let sharedPet = sharedPet(for: access) else {
                    failures.append(access.petName)
                    continue
                }
                do {
                    try await familyStore.remove(access.member, from: sharedPet)
                } catch {
                    failures.append(access.petName)
                }
            }
            operationMessage = failures.isEmpty
                ? L10n.string("已撤销此成员的全部宠物共享。")
                : L10n.string("以下宠物暂时撤回失败：\(failures.joined(separator: L10n.usesEnglish ? ", " : "、"))。请刷新后重试。")
        }
    }
}
