import SwiftUI

/// Everything about the pet itself, in the "…" beside its name.
struct PetMenu: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    let pet: SelectedPet
    let onVetSummary: () -> Void

    private enum Page: Identifiable {
        case sharing
        /// The pet it was opened for, whichever is selected later.
        case sharedPet(FamilySharedPet)

        var id: String {
            switch self {
            case .sharing: "sharing"
            case .sharedPet(let pet): pet.id
            }
        }
    }

    @State private var editor: PetEditorPresentation?
    @State private var page: Page?
    @State private var statusChange: PetStatusChange?
    @State private var pendingDeletion: Pet?
    @State private var recap: RecapPresentation?

    var body: some View {
        Menu {
            if let sharedPet = pet.sharedPet {
                Button { page = .sharedPet(sharedPet) } label: {
                    Label(sharedPet.canEdit ? "资料和共享" : "查看资料和共享", systemImage: "person.2")
                }
            } else {
                Button { editor = PetEditorPresentation(pet: pet.pet) } label: {
                    Label("编辑资料", systemImage: "pencil")
                }
                Button { page = .sharing } label: {
                    Label("和家人一起照顾", systemImage: "person.2")
                }
            }
            Button(action: onVetSummary) { Label("给医生看", systemImage: "stethoscope") }
            if let recap = RecapPresentation.available(for: pet, among: store.selectablePets(using: familyStore)) {
                Button { self.recap = recap } label: {
                    Label {
                        Text(verbatim: L10n.string("recap.navigation.title"))
                    } icon: {
                        Image(systemName: "photo.on.rectangle.angled")
                    }
                }
            }
            Section {
                Button { editor = PetEditorPresentation(pet: nil) } label: {
                    Label("添加宠物", systemImage: "plus")
                }
            }
            if !pet.isShared {
                Section {
                    Button { statusChange = PetStatusChange(pet: pet.pet, status: .archived) } label: {
                        Label("归档宠物", systemImage: "archivebox")
                    }
                    Button { statusChange = PetStatusChange(pet: pet.pet, status: .memorial) } label: {
                        Label("设为纪念", systemImage: "heart")
                    }
                    Button(role: .destructive) { pendingDeletion = pet.pet } label: {
                        Label("删除宠物", systemImage: "trash")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.headline)
                .foregroundStyle(theme.accentText)
                .frame(width: 44, height: 44)
                .background(theme.surface, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("管理 \(pet.pet.name) 的资料")
        .sheet(item: $editor) { PetEditorView(pet: $0.pet) }
        .recapSheet($recap, store: store)
        #if DEBUG
        .onAppear {
            guard MarketingDemoData.isTodayScene, MarketingDemoData.scene == "recap" else { return }
            recap = .available(for: pet, among: store.selectablePets(using: familyStore))
        }
        #endif
        .sheet(item: $page) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .sharing: FamilySharingView()
                    case .sharedPet(let sharedPet): FamilySharedPetDetailView(sharedPet: sharedPet)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { self.page = nil }
                    }
                }
            }
            .tint(theme.accentText)
        }
        .confirmationDialog(
            statusChange.map { change in
                change.status == .memorial ? "将 \(change.pet.name) 设为纪念？" : "归档 \(change.pet.name)？"
            } ?? "更改宠物状态",
            isPresented: Binding(get: { statusChange != nil }, set: { if !$0 { statusChange = nil } }),
            titleVisibility: .visible
        ) {
            if let change = statusChange {
                Button(change.status.actionName) { apply(change) }
            }
            Button("取消", role: .cancel) { statusChange = nil }
        } message: {
            Text("健康记录、体重、照片和费用都会保留，但该宠物会退出日常页面，所有系统提醒暂停。")
        }
        .alert(
            "删除 \(pendingDeletion?.name ?? "这份宠物档案")？",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
        ) {
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除宠物档案", role: .destructive) {
                if let pet = pendingDeletion { delete(pet) }
            }
        } message: {
            Text("该宠物的记录和提醒会被删除；如果已开启家庭共享，也会撤销家人访问并删除共享云端副本。")
        }
    }

    private func apply(_ change: PetStatusChange) {
        Task {
            do {
                try await store.setPetProfileStatus(id: change.pet.id, status: change.status)
            } catch {
                store.petPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func delete(_ pet: Pet) {
        Task {
            do {
                try await store.deletePet(id: pet.id)
            } catch {
                store.petPersistenceMessage = error.localizedDescription
            }
        }
    }
}
