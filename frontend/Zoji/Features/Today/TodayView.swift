import SwiftUI

struct TodayView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(AppNavigation.self) private var navigation
    @State private var today = TodayModel()
    @State private var flow = ReminderCompletionFlow()
    @State private var petEditor: PetEditorPresentation?
    @State private var sharedPetPage: FamilySharedPet?
    @State private var showedFamilyNotice = false
    @State private var hasReadPermission = false
    private let familyNotices = FamilyNotices.shared
    @State private var reminderEditor: ReminderEditorPresentation?

    private var pet: SelectedPet? { store.selectedPet(using: familyStore) }

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack {
            Group {
                if let pet {
                    TwoColumnLayout { isTwoColumn in
                        ScrollView {
                            VStack(spacing: 22) {
                                care(for: pet)
                                if !isTwoColumn { about(pet) }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 24)
                        }
                        .refreshable { await refresh() }
                        #if DEBUG
                        .defaultScrollAnchor(MarketingDemoData.scene == "recap-card" ? .bottom : .top)
                        #endif
                    } trailing: {
                        ScrollView {
                            VStack(spacing: 22) { about(pet) }
                                .padding(.trailing, 16)
                                .padding(.vertical, 12)
                        }
                        .refreshable { await refresh() }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) { PetBar() }
                } else {
                    withoutPets
                }
            }
            .background(theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $navigation.showsAllReminders) {
                AllRemindersView(today: today)
            }
            .animation(.easeInOut(duration: 0.25), value: store.initialCloudRestorePhase)
            .reminderCompletionFlow(flow, showsBanner: false)
        }
        .tracksToday(today)
        .task(id: scenePhase) {
            await familyNotices.refreshPermission()
            hasReadPermission = true
        }
        #if DEBUG
        .task {
            guard MarketingDemoData.isTodayScene, MarketingDemoData.scene == "when" else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard let done = store.reminders.first(where: { $0.lastCompletedAt != nil }) else { return }
            flow.requestDateChange(done, sharedPet: nil, store: store, familyStore: familyStore)
        }
        #endif
        .sheet(item: $sharedPetPage) { pet in
            NavigationStack {
                FamilySharedPetDetailView(sharedPet: pet)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("关闭") { sharedPetPage = nil } }
                    }
            }
        }
        .sheet(item: $petEditor) { PetEditorView(pet: $0.pet) }
        .sheet(item: $reminderEditor) {
            ReminderEditorView(reminder: $0.reminder, initialPetID: $0.petID, sharedPet: $0.sharedPet)
        }
    }

    private func refresh() async {
        await store.reloadPersistedAndFamilyData(using: familyStore)
    }

    private var withoutPets: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack {
                    Spacer()
                    Button { navigation.showsSettings = true } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title3)
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("设置")
                }
                if store.initialCloudRestorePhase.isVisible {
                    InitialCloudRestoreBanner()
                } else {
                    EmptyPetState { petEditor = PetEditorPresentation(pet: nil) }
                        .frame(maxWidth: 480)
                }
            }
            .padding(.horizontal, 20)
        }
        .refreshable { await refresh() }
    }

    // MARK: What has to be done

    @ViewBuilder
    private func care(for pet: SelectedPet) -> some View {
        let all = today.items(
            for: store.selectablePets(using: familyStore), recent: store.recentCompletions(with: familyStore)
        )
        let items = TodayItem.today(all, now: today.now)
        VStack(alignment: .leading, spacing: 14) {
            notice.padding(.top, 8)
            if store.initialCloudRestorePhase.isVisible {
                InitialCloudRestoreBanner().transition(.opacity)
            }
            dateHeader(items)
            VStack(spacing: 0) {
                ForEach(items) { item in
                    TodoRow(item: item, now: today.now, flow: flow) { edit(item) }
                    RowDivider(inset: item.id == items.last?.id ? 0 : 62)
                }
                allRemindersLink(nextWeek: TodayItem.countInNextWeek(all, now: today.now))
            }
            .groupSurface()
            // Not while the page is filled for the first time.
            .animation(store.isLoaded ? .snappy(duration: 0.28) : nil, value: items.map(\.id))
        }
        if pet.canEdit {
            QuickLogRow(pet: pet) { navigation.quickLog = QuickLogForm(pet: pet, kind: $0) }
        }
    }

    /// One note at a time. The other one waits for the next time the app opens.
    @ViewBuilder
    private var notice: some View {
        let pets = familyNotices.unannounced(among: familyStore.sharedPets)
        if !pets.isEmpty, familyNotices.permission != .undecided || hasReadPermission {
            FamilyNoticeCard(pets: pets) { sharedPetPage = $0 }
                .onAppear { showedFamilyNotice = true }
        } else if !showedFamilyNotice {
            MovedNoticeCard()
        }
    }

    private func dateHeader(_ items: [TodayItem]) -> some View {
        let open = items.filter { !$0.isDone }
        let overdue = open.filter { $0.isOverdue(now: today.now) }.count
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return VStack(alignment: .leading, spacing: 4) {
            layout {
                if L10n.usesEnglish {
                    Text(today.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(L10n.locale)))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                } else {
                    Text(today.now.formatted(.dateTime.month().day().locale(L10n.locale)))
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    Text(today.now.formatted(.dateTime.weekday(.abbreviated).locale(L10n.locale)))
                        .font(.headline)
                        .foregroundStyle(theme.secondaryText)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Group {
                if open.isEmpty {
                    Text(items.isEmpty ? "今天没有要做的事" : "今天的都做完了")
                } else if overdue == 0 {
                    Text("今天 \(open.count) 件事")
                } else {
                    Text("今天 \(open.count) 件事") + Text(L10n.string("undo.list.separator"))
                        + Text("\(overdue) 件已逾期").fontWeight(.semibold).foregroundStyle(theme.warning)
                }
            }
            .font(.subheadline)
            .foregroundStyle(theme.secondaryText)
        }
        .padding(.horizontal, 2)
        .padding(.top, 12)
    }

    private func allRemindersLink(nextWeek: Int) -> some View {
        Button { navigation.showsAllReminders = true } label: {
            HStack {
                Text(nextWeek > 0
                     ? String(localized: "接下来 7 天还有 \(nextWeek) 件 · 全部提醒", locale: L10n.locale)
                     : L10n.string("全部提醒"))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(theme.accentText)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func edit(_ item: TodayItem) {
        reminderEditor = ReminderEditorPresentation(
            reminder: item.reminder, petID: item.reminder.petID, sharedPet: item.pet.sharedPet
        )
    }

    // MARK: About the chosen pet

    @ViewBuilder
    private func about(_ pet: SelectedPet) -> some View {
        VStack(spacing: 8) {
            GroupLabel(text: pet.pet.name)
            PetFactsView(pet: pet, now: today.now) { navigation.openRecords(.weight) }
        }
        RecapHomeCard(selection: pet, pets: store.selectablePets(using: familyStore))
        recent(pet)
    }

    @ViewBuilder
    private func recent(_ pet: SelectedPet) -> some View {
        let entries = Array(TimelineEntry.entries(for: pet.records).prefix(3))
        VStack(spacing: 8) {
            HStack {
                GroupLabel(text: L10n.string("最近记录"))
                Button { navigation.openRecords(.timeline) } label: {
                    Text("全部记录")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.accentText)
                        .padding(.leading, 12)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -8)
                .padding(.trailing, 4)
            }
            VStack(spacing: 0) {
                if entries.isEmpty {
                    Text("还没有记录")
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 60)
                }
                ForEach(entries) { entry in
                    if entry.id != entries.first?.id { RowDivider(inset: 72) }
                    switch entry {
                    case .record(let record):
                        NavigationLink {
                            RecordDestination(record: record, pet: pet)
                        } label: {
                            HealthRecordTimelineRow(record: record)
                                .padding(.horizontal, 14)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    case .dailyCare(let day, let records):
                        Button { navigation.openRecords(.timeline) } label: {
                            DailyCareRow(day: day, records: records)
                                .padding(.horizontal, 14)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .groupSurface()
        }
    }
}

struct RecordDestination: View {
    let record: HealthRecord
    let pet: SelectedPet

    var body: some View {
        if let sharedPet = pet.sharedPet {
            FamilySharedRecordDetailView(sharedPet: sharedPet, recordID: record.id)
        } else {
            HealthRecordDetailView(recordID: record.id)
        }
    }
}
