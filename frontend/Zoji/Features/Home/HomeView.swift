import SwiftUI

struct HomeView: View {
    private static let scrollTopAnchor = "home-scroll-top"

    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @State private var petEditor: PetEditorPresentation?
    @State private var recordEditor: HealthRecordEditorPresentation?
    @State private var reminderEditor: ReminderEditorPresentation?
    @State private var quickLog: QuickLogForm?
    @State private var petPendingDeletion: Pet?
    @State private var profileStatusChange: HomePetStatusChange?
    @State private var completingReminderIDs: Set<UUID> = []
    @State private var reminderCompletionMessage: String?
    @State private var reminderCompletionFeedbackTrigger = 0

    private var selectedPet: SelectedPet? { store.selectedPet(using: familyStore) }
    private var selectablePets: [SelectedPet] { store.selectablePets(using: familyStore) }

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    Color.clear
                        .frame(height: 1)
                        .id(Self.scrollTopAnchor)
                        .accessibilityHidden(true)

                    if let selectedPet {
                        LazyVStack(spacing: 20) {
                            if store.initialCloudRestorePhase.isVisible {
                                initialCloudRestoreBanner
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                            combinedPetSwitcher
                            if selectablePets.count > 1 {
                                crossPetReminderCard
                            }
                            if selectedPet.canEdit {
                                QuickLogRow(pet: selectedPet) { kind in
                                    quickLog = QuickLogForm(pet: selectedPet, kind: kind)
                                }
                            }
                            petProfileCard(selectedPet)
                            weightTrendCard(selectedPet)
                            careSummary(for: selectedPet)
                            remindersSection(for: selectedPet)
                            recentRecordsSection(for: selectedPet)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    } else if store.initialCloudRestorePhase.isVisible {
                        initialCloudRestoreBanner
                            .padding(.horizontal, 16)
                            .padding(.top, 24)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else {
                        emptyPetState
                            .padding(20)
                            .padding(.top, 54)
                    }
                }
                .refreshable {
                    await store.reloadPersistedAndFamilyData(using: familyStore)
                    // UIRefreshControl restores its own inset first. Once that motion
                    // is almost complete, smoothly settle any stale overscroll left by
                    // the large navigation title instead of snapping it into place.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) {
                            scrollProxy.scrollTo(Self.scrollTopAnchor, anchor: .top)
                        }
                    }
                    // The reload path already starts pending uploads in the background.
                    // Waiting for the entire outbox here can leave the refresh control
                    // pinned when CloudKit is slow or temporarily unavailable.
                }
                .background(theme.background)
                .tint(theme.accent)
                .animation(.easeInOut(duration: 0.22), value: theme)
                .animation(.easeInOut(duration: 0.25), value: store.initialCloudRestorePhase)
            }
            .navigationTitle("爪记 Zoji")
            .sheet(item: $petEditor) { presentation in
                PetEditorView(pet: presentation.pet)
                    .environment(store)
            }
            .sheet(item: $quickLog) { form in
                QuickLogSheet(form: form) { pet in
                    showReminderCompletion(String(localized: "已记下 · \(pet.pet.name)", locale: L10n.locale))
                }
            }
            .sheet(item: $recordEditor) { presentation in
                HealthRecordEditorView(
                    record: presentation.record,
                    initialPetID: presentation.petID,
                    sharedPet: presentation.sharedPet
                )
                    .environment(store)
            }
            .sheet(item: $reminderEditor) { presentation in
                ReminderEditorView(
                    reminder: presentation.reminder,
                    initialPetID: presentation.petID,
                    sharedPet: presentation.sharedPet
                )
                    .environment(store)
            }
            .confirmationDialog(
                profileStatusChange.map { change in
                    change.status == .memorial
                        ? "将 \(change.pet.name) 设为纪念？"
                        : "归档 \(change.pet.name)？"
                } ?? "更改宠物状态",
                isPresented: Binding(
                    get: { profileStatusChange != nil },
                    set: { if !$0 { profileStatusChange = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let change = profileStatusChange {
                    Button(change.status.actionName) {
                        changeProfileStatus(change)
                    }
                }
                Button("取消", role: .cancel) { profileStatusChange = nil }
            } message: {
                Text("健康记录、体重、照片和费用都会保留，但该宠物会退出日常页面，所有系统提醒暂停。")
            }
            .alert(
                "删除 \(petPendingDeletion?.name ?? "这份宠物档案")？",
                isPresented: Binding(
                    get: { petPendingDeletion != nil },
                    set: { if !$0 { petPendingDeletion = nil } }
                )
            ) {
                Button("取消", role: .cancel) { petPendingDeletion = nil }
                Button("删除宠物档案", role: .destructive) {
                    guard let pet = petPendingDeletion else { return }
                    deletePet(pet)
                }
            } message: {
                Text("该宠物的记录和提醒会被删除；如果已开启家庭共享，也会撤销家人访问并删除共享云端副本。")
            }
            .alert("宠物资料操作失败", isPresented: Binding(
                get: { store.petPersistenceMessage != nil },
                set: { if !$0 { store.petPersistenceMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(store.petPersistenceMessage ?? "请稍后再试。")
            }
            .alert("提醒操作失败", isPresented: Binding(
                get: { store.reminderPersistenceMessage != nil },
                set: { if !$0 { store.reminderPersistenceMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(store.reminderPersistenceMessage ?? "请稍后再试。")
            }
            .overlay(alignment: .top) {
                TransientSuccessBanner(message: $reminderCompletionMessage)
            }
            .sensoryFeedback(.success, trigger: reminderCompletionFeedbackTrigger)
        }
    }

    private var initialCloudRestoreBanner: some View {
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

    private var combinedPetSwitcher: some View {
        SelectedPetSwitcher(
            pets: selectablePets,
            selectedID: selectedPet?.id,
            style: .avatar,
            purpose: .selection,
            onSelect: { selection in
                withAnimation(.snappy(duration: 0.28)) {
                    store.select(selection, using: familyStore)
                }
            },
            onAdd: { petEditor = PetEditorPresentation(pet: nil) }
        )
    }

    private var crossPetReminderCard: some View {
        let entries = CrossPetReminderEntry.visibleEntries(from: selectablePets)
        let overdueCount = entries.filter { $0.reminder.isOverdue }.count
        let upcomingCount = entries.count - overdueCount

        return NavigationLink {
            CrossPetReminderOverviewView()
        } label: {
            ZojiCard {
                HStack(spacing: 14) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.title2)
                        .foregroundStyle(theme.accent)
                        .frame(width: 48, height: 48)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 15))

                    VStack(alignment: .leading, spacing: 5) {
                        Text("全部宠物待办")
                            .font(.headline)
                        if entries.isEmpty {
                            Text("未来 7 天暂无安排")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 10) {
                                if overdueCount > 0 {
                                    Label("逾期 \(overdueCount)", systemImage: "exclamationmark.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                if upcomingCount > 0 {
                                    Label("7 天内 \(upcomingCount)", systemImage: "calendar")
                                        .foregroundStyle(theme.accent)
                                }
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }

                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看全部宠物未来 7 天和已逾期提醒")
    }

    @ViewBuilder
    private func petProfileCard(_ selection: SelectedPet) -> some View {
        if let sharedPet = selection.sharedPet {
            NavigationLink {
                FamilySharedPetDetailView(sharedPet: sharedPet)
            } label: {
                petProfileCardContent(selection, showsChevron: true)
            }
            .buttonStyle(.plain)
        } else {
            petProfileCardContent(selection, showsChevron: false)
        }
    }

    private func petProfileCardContent(_ selection: SelectedPet, showsChevron: Bool) -> some View {
        let pet = selection.pet
        return ZStack(alignment: .topTrailing) {
            LinearGradient(
                colors: [theme.accent, theme.accentDeep],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(.white.opacity(0.08))
                .frame(width: 180, height: 180)
                .offset(x: 62, y: -72)

            VStack(alignment: .leading, spacing: 18) {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 12) {
                        profileAvatar(for: pet)
                        profileIdentity(for: selection)
                    }
                    .padding(.trailing, 48)
                } else {
                    HStack(spacing: 16) {
                        profileAvatar(for: pet)
                        profileIdentity(for: selection)
                        Spacer(minLength: 0)
                    }
                }

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: 10) {
                        profileMetricRow(title: "年龄", value: ageText(for: pet))
                        profileMetricRow(title: "体重", value: weightText(for: pet))
                        profileMetricRow(title: "记录", value: recordCountText(selection.records.count))
                    }
                } else {
                    HStack(spacing: 0) {
                        profileMetric(title: "年龄", value: ageText(for: pet))
                        metricDivider
                        profileMetric(title: "体重", value: weightText(for: pet))
                        metricDivider
                        profileMetric(title: "记录", value: recordCountText(selection.records.count))
                    }
                }
            }
            .padding(22)
            .foregroundStyle(.white)

            if showsChevron {
                Image(systemName: "chevron.right")
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(20)
            } else {
                Menu {
                    Button {
                        petEditor = PetEditorPresentation(pet: pet)
                    } label: {
                        Label("编辑资料", systemImage: "pencil")
                    }

                    Button {
                        profileStatusChange = HomePetStatusChange(pet: pet, status: .archived)
                    } label: {
                        Label("归档宠物", systemImage: "archivebox")
                    }

                    Button {
                        profileStatusChange = HomePetStatusChange(pet: pet, status: .memorial)
                    } label: {
                        Label("设为纪念", systemImage: "heart")
                    }

                    Button(role: .destructive) {
                        petPendingDeletion = pet
                    } label: {
                        Label("删除宠物", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.14), in: Circle())
                }
                .padding(16)
                .accessibilityLabel("管理 \(pet.name) 的资料")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: theme.accent.opacity(0.18), radius: 18, y: 10)
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.20))
            .frame(width: 1, height: 32)
    }

    private func profileAvatar(for pet: Pet) -> some View {
        PetAvatarView(
            avatarData: pet.avatarData,
            avatarPresetID: pet.avatarPresetID,
            fallbackSymbol: pet.avatarSymbol,
            size: 78,
            background: .white.opacity(0.94),
            foreground: theme.accent
        )
        .overlay { Circle().stroke(.white.opacity(0.8), lineWidth: 3) }
    }

    private func profileIdentity(for selection: SelectedPet) -> some View {
        let pet = selection.pet
        return VStack(alignment: .leading, spacing: 6) {
            Text(pet.name)
                .font(.system(.title, design: .rounded, weight: .bold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            Text(petDescription(pet))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            if let sharingLabel = selection.sharingLabel,
               let sharedPet = selection.sharedPet {
                Label(sharingLabel, systemImage: sharedPet.role.symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func weightTrendCard(_ selection: SelectedPet) -> some View {
        NavigationLink {
            WeightTrendView(
                petID: selection.pet.id,
                sharedPet: selection.sharedPet,
                canEdit: selection.canEdit
            )
        } label: {
            WeightTrendPreviewCard(pet: selection.pet)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看 \(selection.pet.name) 的体重趋势")
    }

    private func profileMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.dynamic(title))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.70))
            Text(value)
                .font(.subheadline.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 12)
    }

    private func profileMetricRow(title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(L10n.dynamic(title))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.76))
            Spacer(minLength: 12)
            Text(value)
                .font(.headline)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func careSummary(for selection: SelectedPet) -> some View {
        if let sharedPet = selection.sharedPet, !selection.canEdit {
            NavigationLink {
                FamilySharedPetDetailView(sharedPet: sharedPet)
            } label: {
                careSummaryCard(for: selection)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 \(selection.pet.name) 的健康记录")
        } else {
            Button {
                recordEditor = HealthRecordEditorPresentation(
                    record: nil,
                    petID: selection.pet.id,
                    sharedPet: selection.sharedPet
                )
            } label: {
                careSummaryCard(for: selection)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("为 \(selection.pet.name) 添加健康记录")
        }
    }

    private func careSummaryCard(for selection: SelectedPet) -> some View {
        ZojiCard {
            HStack(spacing: 14) {
                Image(systemName: "heart.text.clipboard.fill")
                    .font(.title2)
                    .foregroundStyle(theme.accent)
                    .frame(width: 48, height: 48)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 15))

                VStack(alignment: .leading, spacing: 4) {
                    Text(careSummaryTitle(for: selection))
                        .font(.headline)
                    Text(careSummaryDetail(for: selection))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                }

                Spacer(minLength: 4)

                Image(systemName: selection.canEdit ? "plus.circle.fill" : "eye.fill")
                    .font(.title2)
                    .foregroundStyle(theme.accent)
            }
        }
    }

    private func careSummaryTitle(for selection: SelectedPet) -> String {
        if !selection.canEdit {
            return String(localized: "查看 \(selection.pet.name) 的健康", locale: L10n.locale)
        }
        return selection.reminders.isEmpty
            ? String(localized: "开始记录 \(selection.pet.name) 的健康", locale: L10n.locale)
            : taskSummaryText(for: selection.pet, count: selection.reminders.count)
    }

    private func careSummaryDetail(for selection: SelectedPet) -> String {
        if selection.isShared {
            return selection.canEdit
                ? L10n.string("修改会同步给共享成员。")
                : L10n.string("拥有者授予的是仅查看权限。")
        }
        if selection.pet.species == .bird, selection.reminders.isEmpty {
            return L10n.string("记录喂食、换水、换羽观察和就诊情况，建立专属照护时间线。")
        }
        return selection.reminders.isEmpty
            ? L10n.string("保存疫苗、驱虫、体检或就医经历，建立专属健康时间线。")
            : L10n.string("按时完成照护事项，让每一次健康变化都有迹可循。")
    }

    private func remindersSection(for selection: SelectedPet) -> some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("近期待办")
                    .font(.title3.bold())
                Spacer()
                NavigationLink("管理提醒") {
                    ReminderListView()
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 2)

            if selection.reminders.isEmpty {
                Button {
                    guard selection.canEdit else { return }
                    reminderEditor = ReminderEditorPresentation(
                        reminder: nil,
                        petID: selection.pet.id,
                        sharedPet: selection.sharedPet
                    )
                } label: {
                    emptyContentCard(
                        title: "暂时没有待办",
                        message: selection.pet.species == .bird
                            ? "添加喂食、换水、笼舍清洁或复诊提醒，Zoji 会按时通知你。"
                            : "添加疫苗、驱虫、复诊或护理提醒，Zoji 会按时通知你。",
                        symbol: "bell.badge"
                    )
                }
                .buttonStyle(.plain)
                .disabled(!selection.canEdit)
            } else {
                ForEach(selection.reminders.prefix(3)) { reminder in
                    reminderCard(reminder, for: selection)
                }
            }
        }
    }

    private func reminderCard(_ reminder: ReminderItem, for selection: SelectedPet) -> some View {
        let completionLocked = reminder.isCompletionLocked()
        return ZojiCard {
            HStack(spacing: 12) {
                Button {
                    reminderEditor = ReminderEditorPresentation(
                        reminder: reminder,
                        petID: reminder.petID,
                        sharedPet: selection.sharedPet
                    )
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: reminder.kind.symbol)
                            .frame(width: 38, height: 38)
                            .foregroundStyle(reminder.isOverdue ? theme.warning : theme.accent)
                            .background((reminder.isOverdue ? theme.warning : theme.accent).opacity(0.12), in: Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.dynamic(reminder.title))
                                .font(.headline)
                            Text(reminder.isOverdue ? "\(L10n.string("已逾期")) · \(L10n.date(reminder.dueAt, dateStyle: .abbreviated, timeStyle: .shortened))" : L10n.date(reminder.dueAt, dateStyle: .abbreviated, timeStyle: .shortened))
                                .font(.caption)
                                .foregroundStyle(reminder.isOverdue ? theme.warning : .secondary)
                        }

                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!selection.canEdit)
                .accessibilityLabel("查看提醒详情：\(reminder.title)")

                if selection.canEdit {
                    Button {
                        completeReminder(reminder, for: selection)
                    } label: {
                        if completingReminderIDs.contains(reminder.id) {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(completionLocked ? "本期已完成" : "完成")
                        }
                    }
                    .disabled(completingReminderIDs.contains(reminder.id) || completionLocked)
                    .frame(minWidth: 48)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Image(systemName: "eye.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                }
            }
        }
    }

    private func completeReminder(_ reminder: ReminderItem, for selection: SelectedPet) {
        guard !reminder.isCompletionLocked() else { return }
        completingReminderIDs.insert(reminder.id)
        Task {
            defer { completingReminderIDs.remove(reminder.id) }
            do {
                let nextDueAt: Date?
                if let sharedPet = selection.sharedPet {
                    nextDueAt = try await familyStore.completeReminder(reminder, in: sharedPet)
                } else {
                    nextDueAt = try await store.completeReminder(id: reminder.id)
                }
                if let nextDueAt {
                    showReminderCompletion(
                        String(localized: "本次已记录，下次提醒：\(L10n.date(nextDueAt, dateStyle: .long, timeStyle: .shortened))。", locale: L10n.locale)
                    )
                } else {
                    showReminderCompletion(L10n.string("这条一次性提醒已完成，可在健康时间线中查看记录。"))
                }
            } catch {
                store.reminderPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func showReminderCompletion(_ message: String) {
        withAnimation(.snappy(duration: 0.28)) {
            reminderCompletionMessage = message
        }
        reminderCompletionFeedbackTrigger += 1
    }

    private func recentRecordsSection(for selection: SelectedPet) -> some View {
        VStack(spacing: 10) {
            sectionHeader(title: "最近记录", subtitle: selection.isShared ? "共享时间线" : nil)

            if selection.records.isEmpty {
                emptyContentCard(
                    title: "还没有记录",
                    message: selection.pet.species == .bird
                        ? "到记录页保存生活照片，或记录喂食、换羽、食欲与就诊情况。"
                        : "到记录页保存生活照片，或添加疫苗、驱虫、体检和就医信息。",
                    symbol: "list.bullet.clipboard"
                )
            } else {
                ZojiCard {
                    VStack(spacing: 0) {
                        ForEach(Array(selection.records.prefix(3).enumerated()), id: \.element.id) { index, record in
                            NavigationLink {
                                recordDetailDestination(record, for: selection)
                            } label: {
                                recordRow(record)
                            }
                            .buttonStyle(.plain)
                            if index < min(selection.records.count, 3) - 1 {
                                Divider().padding(.leading, 50)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func recordDetailDestination(_ record: HealthRecord, for selection: SelectedPet) -> some View {
        if let sharedPet = selection.sharedPet {
            FamilySharedRecordDetailView(sharedPet: sharedPet, recordID: record.id)
        } else {
            HealthRecordDetailView(recordID: record.id)
        }
    }

    private func sectionHeader(title: String, subtitle: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(L10n.dynamic(title))
                .font(.title3.bold())
            Spacer()
            if let subtitle {
                Text(L10n.dynamic(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 2)
    }

    private func emptyContentCard(title: String, message: String, symbol: String) -> some View {
        ZojiCard {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(theme.accent)
                    .frame(width: 44, height: 44)
                    .background(theme.accent.opacity(0.10), in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.dynamic(title)).font(.subheadline.bold())
                    Text(L10n.dynamic(message))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func recordRow(_ record: HealthRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: record.kind.symbol)
                .frame(width: 36, height: 36)
                .foregroundStyle(theme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.dynamic(record.title)).font(.subheadline.weight(.semibold))
                Text(L10n.date(record.occurredAt, dateStyle: .abbreviated, timeStyle: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let cost = record.costCents {
                Text(RegionalFormat.currencyString(minorUnits: cost, code: record.resolvedCurrencyCode))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 10)
    }

    private var emptyPetState: some View {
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
                     : "归档与纪念资料仍被完整保留，可到“我的 → 宠物档案”中查看或恢复。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
            }

            Button {
                petEditor = PetEditorPresentation(pet: nil)
            } label: {
                Label("创建宠物档案", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .foregroundStyle(.white)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(26)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func petDescription(_ pet: Pet) -> String {
        [pet.localizedBreed, pet.species.displayName, pet.sex?.displayName]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private func recordCountText(_ count: Int) -> String {
        String(localized: "\(count) 条", locale: L10n.locale)
    }

    private func taskSummaryText(for pet: Pet, count: Int) -> String {
        String(localized: "\(pet.name) 有 \(count) 项待办", locale: L10n.locale)
    }

    private func ageText(for pet: Pet) -> String {
        guard let birthday = pet.birthday else { return L10n.string("待补充") }
        let components = Calendar.current.dateComponents([.year, .month], from: birthday, to: Date())
        if let years = components.year, years > 0 {
            return String(localized: "\(years) 岁", locale: L10n.locale)
        }
        if let months = components.month, months > 0 {
            return String(localized: "\(months) 个月", locale: L10n.locale)
        }
        return L10n.string("未满月")
    }

    private func weightText(for pet: Pet) -> String {
        guard let weight = pet.weightKilograms else { return L10n.string("待补充") }
        return RegionalFormat.massString(fromKilograms: weight, species: pet.species)
    }

    private func deletePet(_ pet: Pet) {
        Task {
            defer {
                petPendingDeletion = nil
            }
            do {
                try await store.deletePet(id: pet.id)
            } catch {
                store.petPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func changeProfileStatus(_ change: HomePetStatusChange) {
        Task {
            defer { profileStatusChange = nil }
            do {
                try await store.setPetProfileStatus(id: change.pet.id, status: change.status)
            } catch {
                store.petPersistenceMessage = error.localizedDescription
            }
        }
    }
}

struct HomePetStatusChange: Identifiable {
    let pet: Pet
    let status: PetProfileStatus
    var id: String { "\(pet.id.uuidString)-\(status.rawValue)" }
}

struct PetEditorPresentation: Identifiable {
    let id = UUID()
    let pet: Pet?
}
