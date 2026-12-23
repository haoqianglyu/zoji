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

struct RecordsView: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var completionFlow = ReminderCompletionFlow()
    @State private var query = ""
    @State private var editor: HealthRecordEditorPresentation?
    @State private var lifeEditor: HealthRecordEditorPresentation?
    @State private var timelineScope = RecordTimelineScope.all
    @State private var recordPendingDeletion: HealthRecord?
    @State private var selectedExpenseYear = Calendar.autoupdatingCurrent.component(.year, from: Date())
    @State private var expenseReferenceDate = Date()
    @State private var isMarketingHealthRecordPresented =
        PersistenceController.isMarketingHealthRecordScreenshot

    private var selectedPet: SelectedPet? { store.selectedPet(using: familyStore) }
    private var selectablePets: [SelectedPet] { store.selectablePets(using: familyStore) }
    private var selectedRecords: [HealthRecord] { selectedPet?.records ?? [] }

    private var filteredRecords: [HealthRecord] {
        let scopedRecords = selectedRecords.filter(timelineScope.includes)
        guard !query.isEmpty else { return scopedRecords }
        return scopedRecords.filter { record in
            record.title.localizedStandardContains(query)
                || L10n.dynamic(record.title).localizedStandardContains(query)
                || record.kind.displayName.localizedStandardContains(query)
                || record.providerName?.localizedStandardContains(query) == true
                || record.localizedNotes?.localizedStandardContains(query) == true
        }
    }

    private var expenseYears: [Int] {
        let calendar = Calendar.autoupdatingCurrent
        return Set(selectedRecords.compactMap { record in
            guard (record.costCents ?? 0) > 0 else { return nil }
            return record.occurrenceYear(fallbackCalendar: calendar)
        }).sorted(by: >)
    }

    private var effectiveExpenseYear: Int {
        expenseYears.contains(selectedExpenseYear)
            ? selectedExpenseYear
            : (expenseYears.first ?? Calendar.autoupdatingCurrent.component(.year, from: expenseReferenceDate))
    }

    private var annualExpenseSummary: AnnualExpenseSummary? {
        AnnualExpenseSummary(records: selectedRecords, year: effectiveExpenseYear)
    }

    private var monthSections: [HealthRecordMonthSection] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: filteredRecords) { record in
            calendar.date(from: calendar.dateComponents([.year, .month], from: record.occurredAt))
                ?? calendar.startOfDay(for: record.occurredAt)
        }
        return groups
            .map { HealthRecordMonthSection(month: $0.key, records: $0.value.sorted { $0.occurredAt > $1.occurredAt }) }
            .sorted { $0.month > $1.month }
    }

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            List {
                if selectablePets.isEmpty {
                    Section {
                        ContentUnavailableView(
                            "先添加宠物",
                            systemImage: "pawprint.circle",
                            description: Text("请先在首页创建宠物档案，再为它记录疫苗、驱虫和就医信息。")
                        )
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section("记录对象") {
                        petSwitcher
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    }

                    Section {
                        Picker("记录范围", selection: $timelineScope) {
                            ForEach(RecordTimelineScope.allCases) { scope in
                                Text(scope.displayName).tag(scope)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    if timelineScope != .life, let annualExpenseSummary {
                        Section("年度花费") {
                            if expenseYears.count > 1 {
                                Picker("统计年份", selection: Binding(
                                    get: { effectiveExpenseYear },
                                    set: { selectedExpenseYear = $0 }
                                )) {
                                    ForEach(expenseYears, id: \.self) { year in
                                        Text(year.formatted(.number.grouping(.never).locale(L10n.locale)))
                                            .tag(year)
                                    }
                                }
                            }
                            AnnualExpenseSummaryCard(summary: annualExpenseSummary)
                        }
                    }

                    if filteredRecords.isEmpty {
                        Section {
                            ContentUnavailableView {
                                Label(emptyStateTitle, systemImage: query.isEmpty ? emptyStateSymbol : "magnifyingglass")
                            } description: {
                                Text(emptyStateDescription)
                            } actions: {
                                if query.isEmpty,
                                   let selectedPet,
                                   selectedPet.canEdit {
                                    Button(emptyStateActionTitle) {
                                        presentNewRecord(for: selectedPet, prefersLife: timelineScope == .life)
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                        }
                    } else {
                        ForEach(monthSections) { section in
                            Section {
                                ForEach(section.records) { record in
                                    NavigationLink {
                                        if let sharedPet = selectedPet?.sharedPet {
                                            FamilySharedRecordDetailView(sharedPet: sharedPet, recordID: record.id)
                                        } else {
                                            HealthRecordDetailView(recordID: record.id)
                                        }
                                    } label: {
                                        HealthRecordTimelineRow(record: record)
                                    }
                                    .swipeActions(edge: .trailing) {
                                        if selectedPet?.canEdit == true {
                                            Button(role: .destructive) {
                                                recordPendingDeletion = record
                                            } label: {
                                                Label("删除", systemImage: "trash")
                                            }

                                            Button {
                                                presentEditor(
                                                    for: record,
                                                    sharedPet: selectedPet?.sharedPet
                                                )
                                            } label: {
                                                Label("编辑", systemImage: "pencil")
                                            }
                                            .tint(theme.accent)
                                        }
                                    }
                                }
                            } header: {
                                Text(
                                    section.month.formatted(
                                        .dateTime
                                            .year()
                                            .month(.wide)
                                            .locale(L10n.locale)
                                    )
                                )
                            }
                        }
                    }
                }
            }
            .refreshable {
                await store.reloadPersistedAndFamilyData(using: familyStore)
                await familyStore.synchronizePendingChanges()
            }
            .task {
                await refreshExpenseReferenceDateAtMidnight()
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索文字、类型或地点"
            )
            .reminderCompletionFlow(completionFlow)
            .navigationTitle("记录")
            .navigationDestination(isPresented: $isMarketingHealthRecordPresented) {
                let recordID = UUID(uuidString: "C0C2F7A3-2E88-4F7C-9404-7C811914E001")!
                if let sharedPet = selectedPet?.sharedPet {
                    FamilySharedRecordDetailView(sharedPet: sharedPet, recordID: recordID)
                } else {
                    HealthRecordDetailView(recordID: recordID)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            guard let selectedPet else { return }
                            presentNewRecord(for: selectedPet, prefersLife: true)
                        } label: {
                            Label("记录生活", systemImage: "camera.fill")
                        }

                        Button {
                            guard let selectedPet else { return }
                            presentNewRecord(for: selectedPet, prefersLife: false)
                        } label: {
                            Label("添加健康记录", systemImage: "heart.text.clipboard")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .fontWeight(.semibold)
                    }
                    .disabled(selectedPet == nil || selectedPet?.canEdit == false)
                    .accessibilityLabel("新增记录")
                }
            }
            .sheet(item: $editor) { presentation in
                HealthRecordEditorView(
                    record: presentation.record,
                    initialPetID: presentation.petID,
                    sharedPet: presentation.sharedPet
                )
                    .environment(store)
            }
            .sheet(item: $lifeEditor) { presentation in
                LifeRecordEditorView(
                    record: presentation.record,
                    initialPetID: presentation.petID,
                    sharedPet: presentation.sharedPet
                )
                .environment(store)
            }
            .alert(
                "删除“\(recordPendingDeletion?.title ?? "这条记录")”？",
                isPresented: Binding(
                    get: { recordPendingDeletion != nil },
                    set: { if !$0 { recordPendingDeletion = nil } }
                )
            ) {
                Button("取消", role: .cancel) { recordPendingDeletion = nil }
                Button("删除记录", role: .destructive) {
                    guard let record = recordPendingDeletion else { return }
                    deleteRecord(record)
                }
            } message: {
                Text("删除后，该记录会从 \(selectedPet?.pet.name ?? "宠物") 的时间线中移除；如果它关联了提醒，提醒也会一并删除。")
            }
            .alert("记录操作失败", isPresented: Binding(
                get: { store.recordPersistenceMessage != nil },
                set: { if !$0 { store.recordPersistenceMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(store.recordPersistenceMessage ?? "请稍后再试。")
            }
        }
    }

    private var petSwitcher: some View {
        SelectedPetSwitcher(
            pets: selectablePets,
            selectedID: selectedPet?.id,
            style: .capsule,
            purpose: .records,
            onSelect: { selection in
                withAnimation(.snappy(duration: 0.25)) {
                    store.select(selection, using: familyStore)
                }
            }
        )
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

    private func presentNewRecord(for pet: SelectedPet, prefersLife: Bool) {
        let presentation = HealthRecordEditorPresentation(
            record: nil,
            petID: pet.pet.id,
            sharedPet: pet.sharedPet
        )
        if prefersLife {
            lifeEditor = presentation
        } else {
            editor = presentation
        }
    }

    private func deleteRecord(_ record: HealthRecord) {
        Task {
            defer { recordPendingDeletion = nil }
            do {
                if let sharedPet = selectedPet?.sharedPet {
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

    private func refreshExpenseReferenceDateAtMidnight() async {
        while !Task.isCancelled {
            let calendar = Calendar.autoupdatingCurrent
            let now = Date()
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
                return
            }
            do {
                try await Task.sleep(for: .seconds(max(nextDay.timeIntervalSince(now), 1)))
            } catch {
                return
            }
            let previousYear = calendar.component(.year, from: expenseReferenceDate)
            expenseReferenceDate = Date()
            let currentYear = calendar.component(.year, from: expenseReferenceDate)
            if currentYear != previousYear {
                selectedExpenseYear = currentYear
            }
        }
    }
}

#Preview {
    RecordsView()
        .environment(AppStore.preview)
}
