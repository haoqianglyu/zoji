import SwiftUI

struct QuickLogSheet: View {
    private enum Field: Hashable { case title, weight, notes, cost, provider, interval }

    @Environment(\.appColorTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Bindable var form: QuickLogForm
    var onSaved: (SelectedPet) -> Void = { _ in }

    @State private var contentHeight: CGFloat = 0
    @State private var showsCurrencies = false
    @State private var showsReminderSettings = false
    @State private var asksAboutMoment = false
    @FocusState private var focus: Field?

    private var pets: [SelectedPet] { store.selectablePets(using: familyStore).filter(\.canEdit) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if pets.count > 1 { petChips }
                kindChips
                if let kind = form.kind { fields(for: kind) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 20)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if form.kind != nil { saveButton }
        }
        .background(theme.background)
        .presentationDetents(detents)
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.background)
        .interactiveDismissDisabled(form.isSaving || form.attachments.isLoadingAttachments || form.hasContent)
        .onChange(of: form.errorMessage) { _, message in
            if message != nil { ReviewPromptCenter.shared.noteError() }
        }
        .recordAttachmentPresentations(form.attachments)
        .sheet(isPresented: $showsCurrencies) {
            HealthRecordCurrencySelectionView(selection: $form.currencyCode)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsReminderSettings) {
            HealthRecordReminderSettingsView(
                dueAt: $form.reminder.dueAt,
                repeatOption: $form.reminder.repeatOption,
                customIntervalDays: $form.reminder.customIntervalDays,
                advanceDays: $form.reminder.advanceDays
            )
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            "有些内容还没有保存", isPresented: $asksAboutMoment, titleVisibility: .visible
        ) {
            Button("不要它们，继续保存", role: .destructive) { save() }
            Button("取消", role: .cancel) { }
        } message: {
            Text("这个类型里放不下前面填好的一些内容。要留下的话，请先选别的类型保存。")
        }
        .alert("无法保存", isPresented: Binding(
            get: { form.errorMessage != nil },
            set: { if !$0 { form.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { }
        } message: {
            Text(form.errorMessage ?? "请检查填写内容。")
        }
        .onChange(of: form.title) { _, value in
            if value.count > 80 { form.title = String(value.prefix(80)) }
        }
        .onChange(of: form.notes) { _, value in
            let limit = form.kind == .photo ? 2_000 : 5_000
            if value.count > limit { form.notes = String(value.prefix(limit)) }
        }
        .onAppear { form.attachments.imageName = form.kind == .photo ? "life-photo.jpg" : nil }
        .onChange(of: form.kind) { _, kind in
            form.attachments.imageName = kind == .photo ? "life-photo.jpg" : nil
        }
    }

    /// Just tall enough for its content, so one tap on a kind leaves Save in reach.
    private var detents: Set<PresentationDetent> {
        guard contentHeight > 0, !dynamicTypeSize.isAccessibilitySize else { return [.large] }
        return [.height(contentHeight + (form.kind == nil ? 12 : 78)), .large]
    }

    private var header: some View {
        HStack {
            Text("记一笔")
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
            .disabled(form.isSaving)
            .accessibilityLabel("关闭")
        }
    }

    private var petChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pets) { pet in
                    Button {
                        form.select(pet)
                    } label: {
                        HStack(spacing: 6) {
                            PetAvatarView(
                                avatarData: pet.pet.avatarData,
                                avatarPresetID: pet.pet.avatarPresetID,
                                fallbackSymbol: pet.pet.avatarSymbol,
                                size: 26
                            )
                            .padding(.leading, -6)
                            Text(pet.pet.name)
                        }
                    }
                    .buttonStyle(ChipButtonStyle(kind: .choice(isSelected: pet.id == form.pet.id)))
                    .accessibilityAddTraits(pet.id == form.pet.id ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
        .disabled(form.isSaving)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("给谁记")
    }

    private var kindChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            GroupLabel(text: L10n.string("记什么"))
            FlowLayout {
                ForEach(form.kinds) { kind in
                    Button {
                        focus = nil
                        withAnimation(.snappy(duration: 0.25)) { form.select(kind) }
                    } label: {
                        Label {
                            Text(kind.displayName)
                        } icon: {
                            Image(systemName: kind.symbol).font(.footnote.weight(.semibold))
                        }
                        .labelStyle(CompactLabelStyle())
                    }
                    .buttonStyle(ChipButtonStyle(kind: .choice(isSelected: kind == form.kind)))
                    .accessibilityAddTraits(kind == form.kind ? .isSelected : [])
                }
            }
        }
        .disabled(form.isSaving)
    }

    @ViewBuilder
    private func fields(for kind: QuickLogKind) -> some View {
        switch kind {
        case .weight:
            weightEditor
            dayField
        case .record(.life):
            notesField(prompt: "今天和宠物发生了什么？")
            attachmentField(allowsDocuments: false)
            dayField
            if form.details.contains(.provider) { removableDetail(.provider, recordKind: .life) }
            if !form.addableDetails.isEmpty { addableDetails }
        case .record(let recordKind):
            field("名称") {
                TextField(recordKind.titlePrompt, text: $form.title, prompt: Text(recordKind.titlePrompt).foregroundStyle(theme.placeholder))
                    .multilineTextAlignment(.trailing)
                    .focused($focus, equals: .title)
                    .accessibilityLabel("记录名称")
            }
            dayField
            ForEach(form.details) { removableDetail($0, recordKind: recordKind) }
            if !form.addableDetails.isEmpty { addableDetails }
        }
    }

    private func removableDetail(_ detail: QuickLogForm.Detail, recordKind: RecordKind) -> some View {
        let title = form.title(of: detail)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                GroupLabel(text: title)
                Button {
                    focus = nil
                    withAnimation(.snappy(duration: 0.25)) { form.remove(detail) }
                } label: {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(theme.secondaryText)
                        .frame(width: 44, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "移除\(title)", locale: L10n.locale))
            }
            detailField(detail, recordKind: recordKind)
        }
    }

    private var weightEditor: some View {
        let unit = RegionalFormat.massUnitSymbol(for: form.pet.pet.species)
        return VStack(spacing: 6) {
            GroupLabel(text: L10n.string("体重"))
            HStack(spacing: 14) {
                stepButton(up: false)
                TextField("0", text: $form.weight)
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .fixedSize()
                    .focused($focus, equals: .weight)
                    .accessibilityLabel("体重")
                    .accessibilityValue("\(form.weight) \(unit)")
                Text(unit)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(theme.secondaryText)
                    .accessibilityHidden(true)
                stepButton(up: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { focus = .weight }
            if let last = form.lastWeight {
                Text("上次 \(RegionalFormat.massString(fromKilograms: last.kilograms, species: form.pet.pet.species))")
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }

    private func stepButton(up: Bool) -> some View {
        Button {
            form.stepWeight(up: up)
        } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(.title3.weight(.bold))
                .foregroundStyle(theme.accentText)
                .frame(width: 48, height: 48)
                .background(theme.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(up ? "增加" : "减少")
    }

    private var dayField: some View {
        VStack(spacing: 0) {
            field("什么时候", surface: false) {
                HStack(spacing: 4) {
                    dayButton(.today) { Text("今天") }
                    dayButton(.yesterday) { Text("昨天") }
                    dayButton(.other) {
                        if form.day == .other, !Calendar.current.isDateInToday(form.otherDate) {
                            Text(ReminderText.day(form.otherDate))
                        } else {
                            Image(systemName: "calendar").frame(minWidth: 20)
                        }
                    }
                    .accessibilityLabel("选个日子…")
                    .accessibilityValue(form.day == .other ? ReminderText.day(form.otherDate) : "")
                }
            }
            if form.day == .other {
                DatePicker(
                    "选个日子…",
                    selection: $form.otherDate,
                    in: ...Date(),
                    displayedComponents: form.kind == .photo ? [.date, .hourAndMinute] : .date
                )
                .datePickerStyle(.compact)
                .font(.subheadline)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
        }
        .groupSurface(cornerRadius: 14)
    }

    private func dayButton(_ day: QuickLogForm.Day, @ViewBuilder label: () -> some View) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { form.day = day }
        } label: {
            label()
        }
        .buttonStyle(ChipButtonStyle(kind: .choice(isSelected: form.day == day), minHeight: 36))
        .frame(minHeight: 44)
        .accessibilityAddTraits(form.day == day ? .isSelected : [])
    }

    private var addableDetails: some View {
        FlowLayout {
            ForEach(form.addableDetails) { detail in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { form.add(detail) }
                    focus = switch detail {
                    case .notes: .notes
                    case .cost: .cost
                    case .provider: .provider
                    case .attachments, .reminder: nil
                    }
                } label: {
                    Label(form.title(of: detail), systemImage: "plus").labelStyle(CompactLabelStyle())
                }
                .buttonStyle(ChipButtonStyle(kind: .add))
                .accessibilityLabel(String(localized: "添加\(form.title(of: detail))", locale: L10n.locale))
            }
        }
    }

    @ViewBuilder
    private func detailField(_ detail: QuickLogForm.Detail, recordKind: RecordKind) -> some View {
        switch detail {
        case .notes:
            notesField(prompt: form.pet.pet.species == .bird && (recordKind.isBirdCare || recordKind == .custom)
                       ? "记录食物、饮水、清洁情况或观察到的变化…"
                       : "详细记录症状、诊断、用药和医生建议…")
        case .cost:
            HStack(spacing: 10) {
                Text("金额").font(.subheadline).foregroundStyle(theme.secondaryText)
                TextField("0", text: $form.costAmount)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .focused($focus, equals: .cost)
                    .accessibilityLabel("费用")
                Button {
                    focus = nil
                    showsCurrencies = true
                } label: {
                    Text(RegionalFormat.currencyPickerLabel(for: form.currencyCode))
                        .foregroundStyle(theme.accentText)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .groupSurface(cornerRadius: 14)
        case .provider:
            TextField("选填", text: $form.providerName, prompt: Text("选填").foregroundStyle(theme.placeholder))
                .focused($focus, equals: .provider)
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .groupSurface(cornerRadius: 14)
                .accessibilityLabel(form.title(of: .provider))
        case .attachments:
            attachmentField(allowsDocuments: true)
        case .reminder:
            reminderField
        }
    }

    private func notesField(prompt: LocalizedStringKey) -> some View {
        TextField("备注", text: $form.notes, prompt: Text(prompt).foregroundStyle(theme.placeholder), axis: .vertical)
            .lineLimit(3 ... 8)
            .focused($focus, equals: .notes)
            .padding(14)
            .groupSurface(cornerRadius: 14)
            .accessibilityLabel("备注")
    }

    private func attachmentField(allowsDocuments: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            RecordAttachmentRows(
                controller: form.attachments,
                allowsDocuments: allowsDocuments,
                onRecognized: { form.apply($0) }
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .groupSurface(cornerRadius: 14)
    }

    private var reminderField: some View {
        VStack(spacing: 4) {
            DatePicker(
                "下次提醒",
                selection: $form.reminder.dueAt,
                in: Calendar.current.startOfDay(for: Date())...,
                displayedComponents: .date
            )
            HStack {
                Text("重复")
                Spacer()
                Picker("重复", selection: $form.reminder.repeatOption) {
                    ForEach(ReminderRepeatOption.allCases) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
            }
            if form.reminder.repeatOption == .customDays {
                HStack {
                    Text("间隔天数")
                    TextField("20", text: $form.reminder.customIntervalDays)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .focused($focus, equals: .interval)
                    Text("天").foregroundStyle(theme.secondaryText)
                }
                .frame(minHeight: 44)
            }
            Button {
                focus = nil
                showsReminderSettings = true
            } label: {
                HStack {
                    Text("时间和提前通知").foregroundStyle(.primary)
                    Spacer()
                    Text(L10n.date(form.reminder.dueAt, dateStyle: .omitted, timeStyle: .shortened))
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .foregroundStyle(theme.accentText)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .groupSurface(cornerRadius: 14)
    }

    @ViewBuilder
    private func field(
        _ title: LocalizedStringKey,
        surface: Bool = true,
        @ViewBuilder content: () -> some View
    ) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 10))
        let row = layout {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            HStack(spacing: 10) { content() }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .frame(minHeight: 50)
        if surface { row.groupSurface(cornerRadius: 14) } else { row }
    }

    private var saveButton: some View {
        Button {
            focus = nil
            if form.leavesSomethingBehind { asksAboutMoment = true } else { save() }
        } label: {
            if form.isSaving {
                ProgressView().tint(theme.onAccent)
            } else {
                Text("保存")
            }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(!form.canSave)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(theme.background)
        // Fields fade out above the button instead of being cut in half.
        .overlay(alignment: .top) {
            LinearGradient(colors: [theme.background.opacity(0), theme.background], startPoint: .top, endPoint: .bottom)
                .frame(height: 16)
                .offset(y: -16)
                .allowsHitTesting(false)
        }
    }
}

extension QuickLogSheet {
    private func save() {
        Task {
            let pet = form.pet
            guard await form.save(using: RecordWriter(store: store, familyStore: familyStore)) else { return }
            store.select(pet, using: familyStore)
            ReviewPromptCenter.shared.noteSuccess(with: pet.pet)
            onSaved(pet)
            dismiss()
        }
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}
