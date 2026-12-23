import SwiftUI

struct HealthRecordPetSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    let pets: [Pet]
    @Binding var selection: UUID

    var body: some View {
        NavigationStack {
            List(pets) { pet in
                Button {
                    selection = pet.id
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        PetAvatarView(
                            avatarData: pet.avatarData,
                            avatarPresetID: pet.avatarPresetID,
                            fallbackSymbol: pet.avatarSymbol,
                            size: 38
                        )
                        Text(pet.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        if selection == pet.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("宠物档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

struct HealthRecordKindSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    @Binding var selection: RecordKind
    let kinds: [RecordKind]

    var body: some View {
        NavigationStack {
            List(kinds, id: \.self) { kind in
                Button {
                    selection = kind
                    dismiss()
                } label: {
                    HStack(spacing: 13) {
                        Image(systemName: kind.symbol)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 34, height: 34)
                            .background(theme.accentSoft, in: Circle())
                        Text(kind.displayName)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer()
                        if selection == kind {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("类型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

struct HealthRecordCurrencySelectionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    @Binding var selection: String

    var body: some View {
        NavigationStack {
            List(RegionalFormat.supportedCurrencyCodes, id: \.self) { code in
                Button {
                    selection = code
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(code)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(L10n.locale.localizedString(forCurrencyCode: code) ?? code)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(RegionalFormat.currencySymbol(for: code))
                            .foregroundStyle(.secondary)
                        if selection == code {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("币种")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

struct HealthRecordReminderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    @Binding var dueAt: Date
    @Binding var repeatOption: ReminderRepeatOption
    @Binding var customIntervalDays: String
    @Binding var advanceDays: Set<Int>

    var body: some View {
        NavigationStack {
            Form {
                Section("提醒时间") {
                    DatePicker(
                        "时间",
                        selection: $dueAt,
                        displayedComponents: .hourAndMinute
                    )
                }

                Section("重复周期") {
                    Picker("重复", selection: $repeatOption) {
                        ForEach(ReminderRepeatOption.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.navigationLink)

                    if repeatOption == .customDays {
                        HStack {
                            Text("间隔天数")
                            Spacer()
                            TextField("20", text: $customIntervalDays)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(minWidth: 56, maxWidth: 88)
                            Text("天")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    ForEach([7, 3, 1, 0], id: \.self) { day in
                        Toggle(day == 0 ? "当天" : "提前 \(day) 天", isOn: Binding(
                            get: { advanceDays.contains(day) },
                            set: { isOn in
                                if isOn {
                                    advanceDays.insert(day)
                                } else if advanceDays.count > 1 {
                                    advanceDays.remove(day)
                                }
                            }
                        ))
                    }
                } header: {
                    Text("提前通知")
                } footer: {
                    Text("至少保留一个通知时间。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle("提醒设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                        .disabled(!isCustomIntervalValid)
                }
            }
        }
    }

    private var isCustomIntervalValid: Bool {
        guard repeatOption == .customDays else { return true }
        guard let days = Int(customIntervalDays) else { return false }
        return (1 ... 3650).contains(days)
    }
}
