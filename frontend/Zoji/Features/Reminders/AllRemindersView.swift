import SwiftUI

/// Every reminder of every pet, pushed from the today page.
struct AllRemindersView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(AppNavigation.self) private var navigation
    let today: TodayModel
    @State private var flow = ReminderCompletionFlow()
    @State private var editor: ReminderEditorPresentation?
    @State private var pendingDeletion: TodayItem?
    @State private var showsCarePlans = false
    @State private var highlighted: UUID?

    private var pet: SelectedPet? { store.selectedPet(using: familyStore) }

    var body: some View {
        let items = today.items(
            for: store.selectablePets(using: familyStore), recent: store.recentCompletions(with: familyStore)
        )
        // By the date it had, so ticking a row does not move it to another section.
        let startOfToday = Calendar.current.startOfDay(for: today.now)
        let overdue = items.filter { $0.dueAt < startOfToday }
        let upcoming = items.filter { $0.dueAt >= startOfToday }
        ScrollViewReader { proxy in
            List {
                if !store.activePets.isEmpty {
                    Section { carePlans }.listRowBackground(theme.surface)
                }
                if store.hasUnscheduledAlerts {
                    Section {
                        Label("提醒较多，较远的会在临近时再安排通知。记得偶尔打开爪记。", systemImage: "bell.badge")
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryText)
                    }
                    .listRowBackground(theme.surface)
                }
                section(L10n.string("已逾期"), items: overdue, isWarning: true)
                section(L10n.string("接下来"), items: upcoming)
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("暂无提醒", systemImage: "bell.badge")
                    } description: {
                        Text(pet?.pet.species == .bird
                             ? (pet?.sharedPet?.notifiesHere == false
                                 ? "添加喂食、换水、笼舍清洁或复诊提醒。"
                                 : "添加喂食、换水、笼舍清洁或复诊提醒，Zoji 会按时通知你。")
                             : "添加疫苗、驱虫、复诊或日常护理提醒。")
                    } actions: {
                        Button("添加提醒") { addReminder() }
                            .buttonStyle(.borderedProminent)
                            .disabled(editablePet == nil)
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 12, for: .scrollContent)
            .task(id: "\(navigation.highlightedReminderID?.uuidString ?? "")\(items.count)\(navigation.quickLog == nil)") {
                await showHighlighted(in: items, proxy: proxy)
            }
            .task(id: highlighted) {
                guard highlighted != nil else { return }
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { withAnimation { highlighted = nil } }
            }
        }
        .background(theme.background)
        .navigationTitle("全部提醒")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { addReminder() } label: { Label("添加提醒", systemImage: "plus") }
                    .disabled(editablePet == nil)
            }
        }
        .refreshable {
            await store.reloadPersistedAndFamilyData(using: familyStore)
            await familyStore.synchronizePendingChanges()
        }
        .sheet(item: $editor) {
            ReminderEditorView(reminder: $0.reminder, initialPetID: $0.petID, sharedPet: $0.sharedPet)
        }
        .sheet(isPresented: $showsCarePlans) {
            CarePlanTemplatePickerView(initialPetID: store.selectedPetID)
        }
        .alert(
            "删除这条提醒？",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
        ) {
            Button("取消", role: .cancel) { pendingDeletion = nil }
            Button("删除提醒", role: .destructive) {
                if let item = pendingDeletion { delete(item) }
            }
        }
        .reminderCompletionFlow(flow, showsBanner: false)
    }

    private var carePlans: some View {
        Button { showsCarePlans = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.stars")
                    .font(.headline)
                    .foregroundStyle(theme.accentText)
                    .frame(width: 40, height: 40)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("快捷计划").font(.headline).foregroundStyle(.primary)
                    Text("一次生成多项提醒").font(.footnote).foregroundStyle(theme.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func section(_ title: String, items: [TodayItem], isWarning: Bool = false) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    TodoRow(item: item, now: today.now, flow: flow, showsSchedule: true) { edit(item) }
                        .id(item.reminder.id)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(highlighted == item.reminder.id ? theme.accentSoft : theme.surface)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 62 }
                        .swipeActions(edge: .trailing) {
                            if item.pet.canEdit {
                                Button(role: .destructive) { pendingDeletion = item } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button { edit(item) } label: { Label("编辑", systemImage: "pencil") }
                                    .tint(theme.accentFill)
                            }
                        }
                        .contextMenu {
                            if item.pet.canEdit {
                                Button { edit(item) } label: { Label("编辑", systemImage: "pencil") }
                                Button(role: .destructive) { pendingDeletion = item } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                }
            } header: {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(isWarning ? theme.warning : theme.secondaryText)
                    .textCase(nil)
            }
        }
    }

    /// The chosen pet, or another one when that may only be looked at.
    private var editablePet: SelectedPet? {
        pet?.canEdit == true ? pet : store.selectablePets(using: familyStore).first(where: \.canEdit)
    }

    private func addReminder() {
        guard let pet = editablePet else { return }
        editor = ReminderEditorPresentation(reminder: nil, petID: pet.pet.id, sharedPet: pet.sharedPet)
    }

    private func edit(_ item: TodayItem) {
        editor = ReminderEditorPresentation(
            reminder: item.reminder, petID: item.reminder.petID, sharedPet: item.pet.sharedPet
        )
    }

    private func delete(_ item: TodayItem) {
        Task {
            do {
                if let sharedPet = item.pet.sharedPet {
                    try await familyStore.deleteReminder(item.reminder, in: sharedPet)
                } else {
                    try await store.deleteReminder(id: item.reminder.id)
                }
            } catch {
                store.reminderPersistenceMessage = error.localizedDescription
            }
        }
    }

    /// Waits for the reminder to be loaded, shows it once, then forgets it, so
    /// coming back to this page does not jump again.
    private func showHighlighted(in items: [TodayItem], proxy: ScrollViewProxy) async {
        guard let id = navigation.highlightedReminderID, navigation.quickLog == nil,
              items.contains(where: { $0.reminder.id == id }) else { return }
        // Anything still open would cover the row while it is pointed out.
        repeat {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
        } while UIApplication.shared.isPresentingSomething
        navigation.highlightedReminderID = nil
        withAnimation { proxy.scrollTo(id, anchor: .center); highlighted = id }
    }
}

private extension UIApplication {
    var isPresentingSomething: Bool {
        connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController?.presentedViewController }
            .contains { !$0.isBeingDismissed }
    }
}
