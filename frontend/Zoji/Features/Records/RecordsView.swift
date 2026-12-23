import SwiftUI

enum RecordTimelineScope: String, CaseIterable, Identifiable {
    case all
    case life
    case health

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .all: L10n.string("全部")
        case .life: L10n.string("生活")
        case .health: L10n.string("健康")
        }
    }

    func includes(_ record: HealthRecord) -> Bool {
        switch self {
        case .all: true
        case .life: record.kind == .life
        case .health: record.kind != .life
        }
    }
}

/// One pet, all of it: who it is, its timeline, its weight and its costs.
struct RecordsView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(AppNavigation.self) private var navigation
    @State private var query = ""
    @State private var timelineScope = RecordTimelineScope.all
    @State private var expandedDays: Set<String> = []
    @State private var expenseYear: Int?
    @State private var editor: HealthRecordEditorPresentation?
    @State private var lifeEditor: HealthRecordEditorPresentation?
    @State private var petEditor: PetEditorPresentation?
    @State private var recordPendingDeletion: HealthRecord?
    @State private var weightEditor: WeightEntryEditorPresentation?
    @State private var weightPendingDeletion: WeightEntry?
    @State private var isMarketingHealthRecordPresented =
        PersistenceController.isMarketingHealthRecordScreenshot

    private var pet: SelectedPet? { store.selectedPet(using: familyStore) }

    var body: some View {
        @Bindable var navigation = navigation
        NavigationStack {
            Group {
                if let pet {
                    TwoColumnLayout(gutter: 2) { isTwoColumn in
                        leadingColumn(pet, isTwoColumn: isTwoColumn)
                    } trailing: {
                        List {
                            weightSections(pet)
                            CostSections(records: pet.records, selectedYear: $expenseYear)
                        }
                        .recordsList()
                        .refreshable { await refresh() }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        PetBar {
                            if pet.canEdit { logButton(pet) }
                        }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 24) {
                            PetBar()
                            Group {
                                if store.initialCloudRestorePhase.isVisible {
                                    InitialCloudRestoreBanner()
                                } else {
                                    EmptyPetState { petEditor = PetEditorPresentation(pet: nil) }
                                }
                            }
                            .frame(maxWidth: 480)
                            .padding(.horizontal, 20)
                        }
                    }
                    .refreshable { await refresh() }
                }
            }
            .background(theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $navigation.showsVetSummary) {
                if let pet { VetSummaryView(pet: pet) }
            }
            .navigationDestination(isPresented: $isMarketingHealthRecordPresented) {
                let recordID = UUID(uuidString: "C0C2F7A3-2E88-4F7C-9404-7C811914E001")!
                if let sharedPet = pet?.sharedPet {
                    FamilySharedRecordDetailView(sharedPet: sharedPet, recordID: recordID)
                } else {
                    HealthRecordDetailView(recordID: recordID)
                }
            }
        }
        .id(navigation.recordsVisit)
        .modifier(sheets)
        .modifier(alerts)
        .onChange(of: navigation.recordsVisit) { _, _ in
            query = ""
            timelineScope = .all
        }
        .onChange(of: pet?.id) { _, _ in
            query = ""
            expandedDays = []
        }
    }

    private func refresh() async {
        await store.reloadPersistedAndFamilyData(using: familyStore)
        await familyStore.synchronizePendingChanges()
    }

    private func logButton(_ pet: SelectedPet) -> some View {
        Button { navigation.quickLog = QuickLogForm(pet: pet, kind: nil) } label: {
            Image(systemName: "plus")
                .font(.title3.weight(.semibold))
                .foregroundStyle(theme.accentText)
                .frame(width: 44, height: 44)
                .background(theme.surface, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("记一笔")
    }

    // MARK: Columns

    private func leadingColumn(_ pet: SelectedPet, isTwoColumn: Bool) -> some View {
        @Bindable var navigation = navigation
        return List {
            Section {
                PetIdentityHeader(pet: pet) { navigation.showsVetSummary = true }
                    .listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 6, trailing: 0))
                if !isTwoColumn {
                    Picker("记录分类", selection: $navigation.recordsSection) {
                        ForEach(AppNavigation.RecordsSection.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                if isTwoColumn || navigation.recordsSection == .timeline { searchAndScope }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)

            switch isTwoColumn ? .timeline : navigation.recordsSection {
            case .timeline: timeline(pet)
            case .weight: weightSections(pet)
            case .costs: CostSections(records: pet.records, selectedYear: $expenseYear)
            }
        }
        .recordsList()
        .refreshable { await refresh() }
    }

    @ViewBuilder
    private var searchAndScope: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("搜索文字、类型或地点", text: $query)
                .foregroundStyle(.primary)
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 32, height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .foregroundStyle(theme.secondaryText)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
        .background(theme.surfaceMuted, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

        FlowLayout {
            ForEach([RecordTimelineScope.all, .health, .life]) { scope in
                Button { withAnimation(.snappy(duration: 0.2)) { timelineScope = scope } } label: {
                    Text(scope.displayName)
                }
                .buttonStyle(ChipButtonStyle(kind: .choice(isSelected: timelineScope == scope), minHeight: 34))
                .frame(minHeight: 44)
                .accessibilityAddTraits(timelineScope == scope ? .isSelected : [])
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private func weightSections(_ pet: SelectedPet) -> some View {
        WeightSections(
            pet: pet,
            onLog: { navigation.quickLog = QuickLogForm(pet: pet, kind: .weight) },
            onEdit: { weightEditor = WeightEntryEditorPresentation(entry: $0) },
            onDelete: { weightPendingDeletion = $0 }
        )
    }

    // MARK: Timeline

    private func filtered(_ records: [HealthRecord]) -> [HealthRecord] {
        let scoped = records.filter(timelineScope.includes)
        guard !query.isEmpty else { return scoped }
        return scoped.filter { record in
            record.title.localizedStandardContains(query)
                || L10n.dynamic(record.title).localizedStandardContains(query)
                || record.kind.displayName.localizedStandardContains(query)
                || record.providerName?.localizedStandardContains(query) == true
                || record.localizedNotes?.localizedStandardContains(query) == true
        }
    }

    @ViewBuilder
    private func timeline(_ pet: SelectedPet) -> some View {
        let records = filtered(pet.records)
        // While searching, every match is worth its own line.
        let entries = query.isEmpty ? TimelineEntry.entries(for: records) : records.map(TimelineEntry.record)
        if records.isEmpty { emptyTimeline(pet) }
        ForEach(TimelineMonth.months(for: entries)) { month in
            Section {
                ForEach(month.entries) { entry in
                    switch entry {
                    case .record(let record): recordRow(record, pet: pet)
                    case .dailyCare(let day, let records):
                        let isExpanded = expandedDays.contains(entry.id)
                        Button {
                            withAnimation(.snappy(duration: 0.25)) {
                                if isExpanded { expandedDays.remove(entry.id) } else { expandedDays.insert(entry.id) }
                            }
                        } label: {
                            DailyCareRow(day: day, records: records, isExpanded: isExpanded)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(isExpanded ? "已展开" : "已收起")
                        .timelineRowInsets()
                        if isExpanded {
                            ForEach(records) { recordRow($0, pet: pet) }
                        }
                    }
                }
            } header: {
                Text(month.month.formatted(.dateTime.year().month(.wide).locale(L10n.locale)))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.secondaryText)
                    .textCase(nil)
            }
            .listRowBackground(theme.surface)
        }
    }

    private func recordRow(_ record: HealthRecord, pet: SelectedPet) -> some View {
        NavigationLink {
            RecordDestination(record: record, pet: pet)
        } label: {
            HealthRecordTimelineRow(record: record)
        }
        .navigationLinkIndicatorVisibility(.hidden)
        .timelineRowInsets()
        .swipeActions(edge: .trailing) {
            if pet.canEdit {
                Button(role: .destructive) { recordPendingDeletion = record } label: {
                    Label("删除", systemImage: "trash")
                }
                Button { presentEditor(for: record, sharedPet: pet.sharedPet) } label: {
                    Label("编辑", systemImage: "pencil")
                }
                .tint(theme.accentFill)
            }
        }
    }

    private func emptyTimeline(_ pet: SelectedPet) -> some View {
        ContentUnavailableView {
            Label(emptyStateTitle, systemImage: query.isEmpty ? emptyStateSymbol : "magnifyingglass")
        } description: {
            Text(emptyStateDescription)
        } actions: {
            if query.isEmpty, pet.canEdit {
                Button(emptyStateActionTitle) {
                    navigation.quickLog = QuickLogForm(pet: pet, kind: timelineScope == .life ? .photo : nil)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }

    private var emptyStateTitle: String {
        guard query.isEmpty else { return L10n.string("没有找到记录") }
        switch timelineScope {
        case .all: return L10n.string("还没有记录")
        case .life: return L10n.string("还没有生活记录")
        case .health: return L10n.string("还没有健康记录")
        }
    }

    private var emptyStateSymbol: String {
        timelineScope == .life ? "camera.circle" : "heart.text.clipboard"
    }

    private var emptyStateDescription: String {
        guard query.isEmpty else { return L10n.string("换个关键词搜索文字、类型或地点。") }
        switch timelineScope {
        case .all:
            return L10n.string("记录日常瞬间，也保留疫苗、驱虫和就医等健康信息。")
        case .life:
            return L10n.string("从一次散步、一张照片或一句话开始，保存和宠物相处的日常。")
        case .health:
            return L10n.string("从第一次疫苗、驱虫或体检开始，建立专属健康时间线。")
        }
    }

    private var emptyStateActionTitle: String {
        timelineScope == .life ? L10n.string("记录今天") : L10n.string("添加第一条记录")
    }

    // MARK: Editing

    private func deleteRecord(_ record: HealthRecord) {
        Task {
            defer { recordPendingDeletion = nil }
            do {
                if let sharedPet = pet?.sharedPet {
                    try await familyStore.deleteHealthRecord(record, in: sharedPet)
                } else {
                    try await store.deleteHealthRecord(id: record.id)
                }
            } catch {
                store.recordPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func presentEditor(for record: HealthRecord, sharedPet: FamilySharedPet?) {
        if let sharedPet {
            let presentation = HealthRecordEditorPresentation(
                record: record,
                petID: record.petID,
                sharedPet: sharedPet
            )
            if record.kind == .life {
                lifeEditor = presentation
            } else {
                editor = presentation
            }
            return
        }

        Task { @MainActor in
            do {
                guard let completeRecord = try await store.healthRecordWithAttachments(id: record.id) else {
                    store.recordPersistenceMessage = L10n.string("这条健康记录已不存在。")
                    return
                }
                let presentation = HealthRecordEditorPresentation(
                    record: completeRecord,
                    petID: completeRecord.petID
                )
                if completeRecord.kind == .life {
                    lifeEditor = presentation
                } else {
                    editor = presentation
                }
            } catch {
                store.recordPersistenceMessage = String(localized: "读取健康记录附件失败：\(error.localizedDescription)", locale: L10n.locale)
            }
        }
    }

    private func deleteWeight(_ entry: WeightEntry) {
        guard let pet else { return }
        Task {
            do {
                if let sharedPet = pet.sharedPet {
                    try await familyStore.deleteWeightEntry(petID: pet.pet.id, entryID: entry.id, in: sharedPet)
                } else {
                    try await store.deleteWeightEntry(petID: pet.pet.id, entryID: entry.id)
                }
            } catch {
                store.recordPersistenceMessage = error.localizedDescription
            }
        }
    }

    private var sheets: some ViewModifier {
        RecordsSheets(
            pet: pet, editor: $editor, lifeEditor: $lifeEditor, petEditor: $petEditor, weightEditor: $weightEditor
        )
    }

    private var alerts: some ViewModifier {
        RecordsAlerts(
            petName: pet?.pet.name,
            record: $recordPendingDeletion, weight: $weightPendingDeletion,
            onDeleteRecord: deleteRecord, onDeleteWeight: deleteWeight
        )
    }
}

private extension View {
    func recordsList() -> some View {
        listStyle(.insetGrouped)
            .listSectionSpacing(14)
            .scrollContentBackground(.hidden)
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            // The same on both sides. Kept a point off the edges, so the list does
            // not reach below the foldable's status column and lose its corners.
            .contentMargins(.horizontal, 15, for: .scrollContent)
            .padding(.horizontal, 1)
    }

    func timelineRowInsets() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 58 }
    }
}

/// The sheets live outside the columns, so an open form survives a layout change.
private struct RecordsSheets: ViewModifier {
    let pet: SelectedPet?
    @Binding var editor: HealthRecordEditorPresentation?
    @Binding var lifeEditor: HealthRecordEditorPresentation?
    @Binding var petEditor: PetEditorPresentation?
    @Binding var weightEditor: WeightEntryEditorPresentation?

    func body(content: Content) -> some View {
        content
            .sheet(item: $editor) {
                HealthRecordEditorView(record: $0.record, initialPetID: $0.petID, sharedPet: $0.sharedPet)
            }
            .sheet(item: $lifeEditor) {
                LifeRecordEditorView(record: $0.record, initialPetID: $0.petID, sharedPet: $0.sharedPet)
            }
            .sheet(item: $petEditor) { PetEditorView(pet: $0.pet) }
            .sheet(item: $weightEditor) {
                if let pet {
                    WeightEntryEditorView(
                        petID: pet.pet.id, entry: $0.entry, species: pet.pet.species, sharedPet: pet.sharedPet
                    )
                }
            }
    }
}

private struct RecordsAlerts: ViewModifier {
    @Environment(AppStore.self) private var store
    let petName: String?
    @Binding var record: HealthRecord?
    @Binding var weight: WeightEntry?
    let onDeleteRecord: (HealthRecord) -> Void
    let onDeleteWeight: (WeightEntry) -> Void

    func body(content: Content) -> some View {
        content
            .alert(
                "删除“\(record.map { L10n.dynamic($0.title) } ?? "这条记录")”？",
                isPresented: Binding(get: { record != nil }, set: { if !$0 { record = nil } })
            ) {
                Button("取消", role: .cancel) { record = nil }
                Button("删除记录", role: .destructive) { if let record { onDeleteRecord(record) } }
            } message: {
                Text("删除后，该记录会从 \(petName ?? "宠物") 的时间线中移除；如果它关联了提醒，提醒也会一并删除。")
            }
            .alert(
                "删除这条体重记录？",
                isPresented: Binding(get: { weight != nil }, set: { if !$0 { weight = nil } })
            ) {
                Button("取消", role: .cancel) { weight = nil }
                Button("删除记录", role: .destructive) { if let weight { onDeleteWeight(weight) } }
            }
    }
}
