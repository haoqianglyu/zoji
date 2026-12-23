import SwiftUI

/// Reminders being completed or undone right now, on any screen. Two screens
/// can show the same reminder, and an undo must not overtake its completion.
@MainActor
@Observable
final class ReminderActivity {
    static let shared = ReminderActivity()
    private var busyIDs: Set<UUID> = []

    func contains(_ id: UUID) -> Bool { busyIDs.contains(id) }
    func begin(_ id: UUID) -> Bool { busyIDs.insert(id).inserted }
    func end(_ id: UUID) { busyIDs.remove(id) }
}

/// Completes and undoes reminders for whichever screen owns it, including the
/// questions that sometimes have to be asked first.
@MainActor
@Observable
final class ReminderCompletionFlow {
    struct UndoRequest: Identifiable {
        let id = UUID()
        let reminder: ReminderItem
        let sharedPet: FamilySharedPet?
        var plan: ReminderUndoPlan
        var deletesRecord = true
        let onFinished: (() -> Void)?
    }

    var dayQuestion: UndoRequest?
    var recordQuestion: UndoRequest?
    var dateQuestion: UndoRequest?
    var errorMessage: String?
    /// Completions made on this device, which its user may take back in a pet
    /// that someone else owns.
    private(set) var ownCompletions: [UUID: Date] = [:]
    private(set) var completionCount = 0
    private(set) var undoCount = 0

    /// The owner may undo any completion, a caregiver only their own.
    func offersUndo(_ reminder: ReminderItem, sharedPet: FamilySharedPet?) -> Bool {
        guard let lastCompletedAt = reminder.lastCompletedAt else { return false }
        guard let sharedPet else { return true }
        return sharedPet.canEdit && Date.isSameMoment(ownCompletions[reminder.id], lastCompletedAt)
    }

    func setOwnCompletions(_ completions: [UUID: Date]) { ownCompletions = completions }

    func isBusy(_ reminder: ReminderItem) -> Bool { ReminderActivity.shared.contains(reminder.id) }

    // MARK: Completing

    /// Tapping the circle always means "done today", also ahead of time: the
    /// banner says what that changes and offers to take it back.
    func complete(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore
    ) {
        guard !reminder.isCompletionLocked(), ReminderActivity.shared.begin(reminder.id) else { return }
        Task {
            defer { ReminderActivity.shared.end(reminder.id) }
            do {
                let nextDueAt: Date? = if let sharedPet {
                    try await familyStore.completeReminder(reminder, in: sharedPet)
                } else {
                    try await store.completeReminder(id: reminder.id)
                }
                completionCount += 1
                ReviewPromptCenter.shared.noteSuccess(
                    with: sharedPet?.pet ?? store.pets.first { $0.id == reminder.petID }
                )
                ReminderBannerCenter.shared.show(
                    .completed(reminder, nextDueAt: nextDueAt, sharedPetID: sharedPet?.id)
                )
            } catch {
                ReviewPromptCenter.shared.noteError()
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Changing the day

    func requestDateChange(_ target: ReminderBanner.UndoTarget, store: AppStore, familyStore: FamilySharingStore) {
        guard let (reminder, sharedPet) = find(target, store: store, familyStore: familyStore) else { return }
        requestDateChange(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
    }

    func requestDateChange(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore
    ) {
        withPlan(for: reminder, sharedPet: sharedPet, store: store, familyStore: familyStore) { plan in
            self.dayQuestion = UndoRequest(reminder: reminder, sharedPet: sharedPet, plan: plan, onFinished: nil)
        }
    }

    func move(_ request: UndoRequest, to day: Date, store: AppStore, familyStore: FamilySharingStore) {
        ReviewPromptCenter.shared.clear()
        guard ReminderActivity.shared.begin(request.reminder.id) else { return }
        let completedAt = ReminderCompletionRule.completionTime(on: day)
        Task {
            defer { ReminderActivity.shared.end(request.reminder.id) }
            do {
                if let sharedPet = request.sharedPet {
                    _ = try await familyStore.changeReminderCompletion(request.plan, to: completedAt, in: sharedPet)
                } else {
                    try await store.changeReminderCompletion(request.plan, to: completedAt)
                }
                completionCount += 1
                ReminderBannerCenter.shared.show(.moved(
                    to: completedAt, reminderID: request.reminder.id, sharedPetID: request.sharedPet?.id
                ))
            } catch {
                ReviewPromptCenter.shared.noteError()
                errorMessage = error.localizedDescription
            }
        }
    }

    private func find(
        _ target: ReminderBanner.UndoTarget, store: AppStore, familyStore: FamilySharingStore
    ) -> (ReminderItem, FamilySharedPet?)? {
        let sharedPet = target.sharedPetID.flatMap { id in familyStore.sharedPets.first { $0.id == id } }
        let reminders = target.sharedPetID == nil ? store.reminders : sharedPet?.reminders ?? []
        guard let reminder = reminders.first(where: { $0.id == target.reminderID }) else {
            ReviewPromptCenter.shared.noteError()
            errorMessage = ReminderUndoError.noLongerLatest.localizedDescription
            return nil
        }
        return (reminder, sharedPet)
    }

    private func withPlan(
        for reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore,
        perform: @escaping @MainActor (ReminderUndoPlan) -> Void
    ) {
        ReviewPromptCenter.shared.clear()
        guard ReminderActivity.shared.begin(reminder.id) else { return }
        Task {
            let plan = if let sharedPet {
                await familyStore.reminderUndoPlan(for: reminder.id, in: sharedPet)
            } else {
                await store.reminderUndoPlan(for: reminder.id)
            }
            ReminderActivity.shared.end(reminder.id)
            guard let plan else {
                ReviewPromptCenter.shared.noteError()
                errorMessage = ReminderUndoError.noLongerLatest.localizedDescription
                return
            }
            guard !plan.recordIsAmbiguous else {
                ReviewPromptCenter.shared.noteError()
                errorMessage = ReminderUndoError.ambiguousRecord.localizedDescription
                return
            }
            perform(plan)
        }
    }

    // MARK: Undoing

    func requestUndo(_ target: ReminderBanner.UndoTarget, store: AppStore, familyStore: FamilySharingStore) {
        guard let (reminder, sharedPet) = find(target, store: store, familyStore: familyStore) else { return }
        requestUndo(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
    }

    func requestUndo(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore,
        onFinished: (() -> Void)? = nil
    ) {
        withPlan(for: reminder, sharedPet: sharedPet, store: store, familyStore: familyStore) { [self] plan in
            let request = UndoRequest(reminder: reminder, sharedPet: sharedPet, plan: plan, onFinished: onFinished)
            if plan.recordWasEdited, !plan.recordIsReferenced {
                recordQuestion = request
            } else {
                proceed(with: request, store: store, familyStore: familyStore)
            }
        }
    }

    /// Continues once the record question is settled.
    func proceed(with request: UndoRequest, store: AppStore, familyStore: FamilySharingStore) {
        if request.plan.dateSource == .known {
            undo(request, store: store, familyStore: familyStore)
        } else {
            dateQuestion = request
        }
    }

    func undo(_ request: UndoRequest, store: AppStore, familyStore: FamilySharingStore) {
        guard ReminderActivity.shared.begin(request.reminder.id) else { return }
        Task {
            defer { ReminderActivity.shared.end(request.reminder.id) }
            do {
                let restored = if let sharedPet = request.sharedPet {
                    try await familyStore.undoReminderCompletion(
                        request.plan,
                        deletingRecord: request.deletesRecord,
                        in: sharedPet
                    )
                } else {
                    try await store.undoReminderCompletion(request.plan, deletingRecord: request.deletesRecord)
                }
                undoCount += 1
                request.onFinished?()
                ReminderBannerCenter.shared.show(.undone(restored))
            } catch {
                ReviewPromptCenter.shared.noteError()
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension View {
    /// Adds the banner and every question `flow` may need to ask.
    func reminderCompletionFlow(_ flow: ReminderCompletionFlow, showsBanner: Bool = true) -> some View {
        modifier(ReminderCompletionFlowModifier(flow: flow, showsBanner: showsBanner))
    }
}

private struct ReminderCompletionFlowModifier: ViewModifier {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Bindable var flow: ReminderCompletionFlow
    let showsBanner: Bool

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if showsBanner {
                    ReminderBannerView(
                        onChangeDate: { flow.requestDateChange($0, store: store, familyStore: familyStore) },
                        onUndo: { flow.requestUndo($0, store: store, familyStore: familyStore) }
                    )
                }
            }
            .task(id: familyStore.sharedPets.flatMap(\.reminders).map(\.lastCompletedAt)) {
                flow.setOwnCompletions(await familyStore.completionsMadeHere())
            }
            .sensoryFeedback(.success, trigger: flow.completionCount)
            .sensoryFeedback(.impact(weight: .light), trigger: flow.undoCount)
            .sheet(item: $flow.dayQuestion) { request in
                ReminderCompletionDayView(request: request) { day in
                    flow.move(request, to: day, store: store, familyStore: familyStore)
                }
            }
            .alert(
                L10n.string("undo.record.title"),
                isPresented: isPresented($flow.recordQuestion),
                presenting: flow.recordQuestion
            ) { request in
                Button(L10n.string("undo.record.keep")) { answer(request, deletesRecord: false) }
                Button(L10n.string("undo.record.delete"), role: .destructive) { answer(request, deletesRecord: true) }
                Button(L10n.string("取消"), role: .cancel) { }
            } message: { request in
                Text(L10n.string("undo.record.message \(L10n.dynamic(request.reminder.title))"))
            }
            .sheet(item: $flow.dateQuestion) { request in
                ReminderUndoDateView(request: request) { dueAt in
                    var request = request
                    request.plan.before.dueAt = dueAt
                    flow.undo(request, store: store, familyStore: familyStore)
                }
            }
            .alert(
                flow.errorMessage ?? "",
                isPresented: isPresented($flow.errorMessage)
            ) {
                Button(L10n.string("知道了"), role: .cancel) { }
            }
    }

    private func answer(_ request: ReminderCompletionFlow.UndoRequest, deletesRecord: Bool) {
        var request = request
        request.deletesRecord = deletesRecord
        flow.proceed(with: request, store: store, familyStore: familyStore)
    }

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}

/// "When was it done?": today, yesterday, the day before, or any other day.
struct ReminderCompletionDayView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppStore.self) private var store
    let request: ReminderCompletionFlow.UndoRequest
    let onSelect: (Date) -> Void
    @State private var picksDay = false
    @State private var pickedDay: Date
    @State private var height: CGFloat = 320

    init(request: ReminderCompletionFlow.UndoRequest, onSelect: @escaping (Date) -> Void) {
        self.request = request
        self.onSelect = onSelect
        _pickedDay = State(initialValue: request.plan.completed.lastCompletedAt ?? Date())
    }

    private var earliestDay: Date {
        ReminderCompletionRule.earliestDay(for: request.plan.before) ?? .distantPast
    }

    private var petName: String {
        request.sharedPet?.pet.name ?? store.pets.first { $0.id == request.reminder.petID }?.name ?? ""
    }

    var body: some View {
        let calendar = Calendar.current
        let days = (0 ... 2)
            .compactMap { calendar.date(byAdding: .day, value: -$0, to: Date()) }
            .filter { calendar.startOfDay(for: $0) >= earliestDay }
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("哪天做的")
                        .font(.system(.title2, design: .rounded, weight: .heavy))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭")
                }
                Text("\(L10n.dynamic(request.reminder.title)) · \(petName)")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
                VStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        row(day, isSelected: calendar.isDate(
                            day, inSameDayAs: request.plan.completed.lastCompletedAt ?? .distantPast
                        ))
                        Divider().overlay(theme.line)
                    }
                    if picksDay {
                        DatePicker(
                            "选个日子…",
                            selection: $pickedDay,
                            in: earliestDay ... Date(),
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .padding(.horizontal, 10)
                        Button("完成") { select(pickedDay) }
                            .buttonStyle(PrimaryButtonStyle())
                            .padding(14)
                    } else {
                        Button {
                            withAnimation(.snappy(duration: 0.25)) { picksDay = true }
                        } label: {
                            Text("选个日子…")
                                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                                .padding(.horizontal, 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .groupSurface(cornerRadius: 18)
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.background)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.background)
    }

    private func row(_ day: Date, isSelected: Bool) -> some View {
        Button { select(day) } label: {
            HStack {
                Text(ReminderText.loggedDay(day))
                Spacer()
                Text(ReminderText.day(day)).foregroundStyle(theme.secondaryText)
                if isSelected {
                    Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(theme.accentText)
                }
            }
            .frame(minHeight: 52)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func select(_ day: Date) {
        dismiss()
        if let current = request.plan.completed.lastCompletedAt,
           Calendar.current.isDate(day, inSameDayAs: current) { return }
        onSelect(day)
    }
}

/// Asks for the date to return to when this device did not make the completion.
private struct ReminderUndoDateView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    let request: ReminderCompletionFlow.UndoRequest
    let onConfirm: (Date) -> Void
    @State private var dueAt: Date

    init(request: ReminderCompletionFlow.UndoRequest, onConfirm: @escaping (Date) -> Void) {
        self.request = request
        self.onConfirm = onConfirm
        _dueAt = State(initialValue: request.plan.before.dueAt)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(L10n.string("提醒名称"), value: L10n.dynamic(request.reminder.title))
                    DatePicker(L10n.string("undo.date.due"), selection: $dueAt)
                } footer: {
                    Text(footer)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(L10n.string("undo.date.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.string("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.string("undo.action")) {
                        dismiss()
                        onConfirm(dueAt)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .tint(theme.accent)
        .presentationDetents([.medium, .large])
    }

    private var footer: String {
        let explanation = L10n.string("undo.date.message")
        return request.plan.dateSource == .unknown
            ? explanation + "\n" + L10n.string("undo.date.unknown")
            : explanation
    }
}
