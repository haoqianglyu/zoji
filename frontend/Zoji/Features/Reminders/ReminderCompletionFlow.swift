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
    struct EarlyCompletion: Identifiable {
        let id = UUID()
        let reminder: ReminderItem
        let sharedPet: FamilySharedPet?
        let nextDueAt: Date?
    }

    struct UndoRequest: Identifiable {
        let id = UUID()
        let reminder: ReminderItem
        let sharedPet: FamilySharedPet?
        var plan: ReminderUndoPlan
        var deletesRecord = true
        let onFinished: (() -> Void)?
    }

    var early: EarlyCompletion?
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

    func requestCompletion(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore
    ) {
        guard !reminder.isCompletionLocked(), !isBusy(reminder) else { return }
        guard EarlyReminderCompletion.needsConfirmation(reminder) else {
            complete(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
            return
        }
        early = EarlyCompletion(
            reminder: reminder,
            sharedPet: sharedPet,
            nextDueAt: ReminderCalculator.nextDueDate(
                after: Date(),
                scheduleType: reminder.scheduleType,
                intervalValue: reminder.intervalValue,
                preservingTimeFrom: reminder.dueAt
            )
        )
    }

    func complete(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore
    ) {
        guard ReminderActivity.shared.begin(reminder.id) else { return }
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

    // MARK: Undoing

    func requestUndo(_ target: ReminderBanner.UndoTarget, store: AppStore, familyStore: FamilySharingStore) {
        ReviewPromptCenter.shared.clear()
        let sharedPet = target.sharedPetID.flatMap { id in familyStore.sharedPets.first { $0.id == id } }
        let reminders = target.sharedPetID == nil ? store.reminders : sharedPet?.reminders ?? []
        guard let reminder = reminders.first(where: { $0.id == target.reminderID }) else {
            ReviewPromptCenter.shared.noteError()
            errorMessage = ReminderUndoError.noLongerLatest.localizedDescription
            return
        }
        requestUndo(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
    }

    func requestUndo(
        _ reminder: ReminderItem,
        sharedPet: FamilySharedPet?,
        store: AppStore,
        familyStore: FamilySharingStore,
        onFinished: (() -> Void)? = nil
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
                    ReminderBannerView { flow.requestUndo($0, store: store, familyStore: familyStore) }
                }
            }
            .task(id: familyStore.sharedPets.flatMap(\.reminders).map(\.lastCompletedAt)) {
                flow.setOwnCompletions(await familyStore.completionsMadeHere())
            }
            .sensoryFeedback(.success, trigger: flow.completionCount)
            .sensoryFeedback(.impact(weight: .light), trigger: flow.undoCount)
            // Alerts rather than dialogs: a dialog becomes a popover that points at
            // the middle of the list and leaves out Cancel.
            .alert(
                L10n.string("undo.early.title"),
                isPresented: isPresented($flow.early),
                presenting: flow.early
            ) { early in
                Button(L10n.string("undo.early.confirm")) {
                    flow.complete(early.reminder, sharedPet: early.sharedPet, store: store, familyStore: familyStore)
                }
                Button(L10n.string("取消"), role: .cancel) { }
            } message: { early in
                Text(earlyMessage(early))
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

    private func earlyMessage(_ early: ReminderCompletionFlow.EarlyCompletion) -> String {
        let title = L10n.dynamic(early.reminder.title)
        let due = ReminderText.day(early.reminder.dueAt)
        return early.nextDueAt.map {
            L10n.string("undo.early.message.repeating \(title) \(due) \(ReminderText.day($0))")
        } ?? L10n.string("undo.early.message.oneOff \(title) \(due)")
    }

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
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
