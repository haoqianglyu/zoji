import CloudKit
import CoreTransferable
import SwiftUI

struct PreparedFamilyInvitation: Identifiable {
    let id = UUID()
    let pet: Pet
    let payload: FamilyPetSharePayload
    let role: FamilyAccessRole
    let share: CKShare
}

struct PreparedFamilyInvitationView: View {
    let invitation: PreparedFamilyInvitation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                PetAvatarView(
                    avatarData: invitation.pet.avatarData,
                    avatarPresetID: invitation.pet.avatarPresetID,
                    fallbackSymbol: invitation.pet.avatarSymbol,
                    size: 88
                )

                VStack(spacing: 8) {
                    Text("邀请已准备好")
                        .font(.title2.bold())
                    Text("\(invitation.pet.name)的宠物档案")
                        .font(.headline)
                    Label(invitation.role == .editor ? "允许一起编辑" : "仅允许查看",
                          systemImage: invitation.role.symbol)
                        .foregroundStyle(theme.accent)
                }

                Text(invitation.role == .editor
                     ? "对方可以修改宠物资料，并添加、修改和删除生活与健康记录、附件和提醒。"
                     : "对方可以查看档案，但不能修改或删除内容。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                ShareLink(
                    item: FamilyPetShareItem(
                        payload: invitation.payload,
                        invitedRole: invitation.role,
                        preparedShare: invitation.share
                    ),
                    preview: SharePreview("\(invitation.pet.name)的宠物档案")
                ) {
                    Label("选择家人并发送", systemImage: "paperplane.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(.white)
                        .background(theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(24)
            .background(theme.background)
            .navigationTitle("家庭邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
