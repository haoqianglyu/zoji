import SwiftUI

/// A reminder with its circle: tap it and the thing is done today.
struct TodoRow: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    let item: TodayItem
    let now: Date
    let flow: ReminderCompletionFlow
    /// The time of day and how it repeats, for the list of all reminders.
    var showsSchedule = false
    var onEdit: (() -> Void)?

    private var reminder: ReminderItem { item.reminder }
    private var sharedPet: FamilySharedPet? { item.pet.sharedPet }
    private var canUndo: Bool { item.isDone && flow.offersUndo(reminder, sharedPet: sharedPet) }

    var body: some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 10) {
            circle
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    texts
                    PetNameTag(pet: item.pet.pet)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                texts.frame(maxWidth: .infinity, alignment: .leading)
                PetNameTag(pet: item.pet.pet).frame(maxWidth: 130, alignment: .trailing).fixedSize()
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spokenLabel(now: now))
        .accessibilityAddTraits(isTappable ? .isButton : [])
        .accessibilityAction { if isTappable { toggle() } }
        .accessibilityActions {
            if canUndo {
                Button("改日期") { changeDate() }
                Button("撤回") { toggle() }
            }
            if let onEdit, item.pet.canEdit { Button("编辑提醒") { onEdit() } }
        }
    }

    private var isTappable: Bool { item.pet.canEdit && !flow.isBusy(reminder) && (!item.isDone || canUndo) }

    private var circle: some View {
        Button(action: toggle) {
            ZStack {
                if item.isDone {
                    PawStamp()
                } else {
                    Circle()
                        .strokeBorder(
                            theme.accentFill.opacity(item.pet.canEdit ? 0.75 : 0.3),
                            style: StrokeStyle(lineWidth: 2, dash: item.isEarly(now: now) ? [3.5, 3] : [])
                        )
                        .frame(width: 30, height: 30)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isTappable)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { onEdit?() } label: {
                Text(L10n.dynamic(reminder.title))
                    .font(.headline)
                    .strikethrough(item.isDone)
                    .foregroundStyle(item.isDone ? theme.secondaryText : Color.primary)
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(onEdit != nil && item.pet.canEdit)
            HStack(spacing: 4) {
                Text(statusLine)
                    .fontWeight(item.isOverdue(now: now) ? .semibold : .regular)
                    .foregroundStyle(item.isOverdue(now: now) ? theme.warning : theme.secondaryText)
                if canUndo {
                    Text(verbatim: "·").foregroundStyle(theme.secondaryText)
                    Button(action: changeDate) {
                        Text("改日期")
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.accentText)
                            .padding(.vertical, 12)
                            .padding(.trailing, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -12)
                }
            }
            .font(.footnote)
            if showsSchedule, item.isDone || item.isOverdue(now: now), let schedule = item.schedule(now: now) {
                Text(schedule).font(.footnote).foregroundStyle(theme.secondaryText)
            }
        }
    }

    /// One line, unless the first part stands out or has a button after it.
    private var statusLine: String {
        let status = item.status(now: now)
        guard showsSchedule, !item.isDone, !item.isOverdue(now: now),
              let schedule = item.schedule(now: now) else { return status }
        return "\(status) · \(schedule)"
    }

    private func toggle() {
        if item.isDone {
            flow.requestUndo(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
        } else {
            flow.complete(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
        }
    }

    private func changeDate() {
        flow.requestDateChange(reminder, sharedPet: sharedPet, store: store, familyStore: familyStore)
    }
}

/// The paw print left on something that has been done.
private struct PawStamp: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasLanded = false

    var body: some View {
        Image(systemName: "pawprint.fill")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(theme.onAccent)
            .frame(width: 34, height: 34)
            .background(theme.accentFill, in: Circle())
            .rotationEffect(.degrees(hasLanded || reduceMotion ? -14 : -30))
            .scaleEffect(hasLanded || reduceMotion ? 1 : 1.5)
            .opacity(hasLanded ? 1 : 0)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.55)) {
                    hasLanded = true
                }
            }
    }
}

/// Hairline between rows, starting where the text starts.
struct RowDivider: View {
    @Environment(\.appColorTheme) private var theme
    var inset: CGFloat = 62

    var body: some View {
        Rectangle().fill(theme.line).frame(height: 1).padding(.leading, inset)
    }
}
