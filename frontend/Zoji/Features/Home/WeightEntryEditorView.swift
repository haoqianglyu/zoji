import SwiftUI

struct WeightEntryEditorPresentation: Identifiable {
    let id = UUID()
    let entry: WeightEntry?
}

struct WeightEntryEditorView: View {
    @Environment(AppStore.self) private var store
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme

    let petID: UUID
    let entry: WeightEntry?
    let species: PetSpecies
    let sharedPet: FamilySharedPet?

    @State private var weight: String
    @State private var measuredAt: Date
    @State private var errorMessage: String?
    @State private var isSaving = false
    @FocusState private var weightIsFocused: Bool

    init(petID: UUID, entry: WeightEntry?, species: PetSpecies, sharedPet: FamilySharedPet? = nil) {
        self.petID = petID
        self.entry = entry
        self.species = species
        self.sharedPet = sharedPet
        _weight = State(initialValue: entry.map {
            RegionalFormat.massInputString(fromKilograms: $0.kilograms, species: species)
        } ?? "")
        _measuredAt = State(initialValue: entry?.measuredAt ?? Date())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("称重信息") {
                    LabeledContent("体重") {
                        HStack(spacing: 6) {
                            TextField("0", text: $weight)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .focused($weightIsFocused)
                            Text(RegionalFormat.massUnitSymbol(for: species))
                                .foregroundStyle(.secondary)
                        }
                    }
                    DatePicker("称重日期", selection: $measuredAt, in: ...Date(), displayedComponents: .date)
                }

                Section {
                    Label("定期在相似时间和条件下称重，更容易看出真实变化。", systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.background)
            .navigationTitle(entry == nil ? "记录体重" : "编辑体重")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(isSaving || weight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("无法保存", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "请稍后再试。")
            }
            .onAppear { weightIsFocused = entry == nil }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func save() {
        guard let displayedValue = RegionalFormat.parseNumber(weight) else {
            errorMessage = species == .bird
                ? L10n.string("请输入正确的克数，例如 35.5。")
                : L10n.string("请输入正确的体重，例如 4.5。")
            return
        }
        let kilograms = RegionalFormat.kilograms(fromDisplayedMass: displayedValue, species: species)
        if species == .bird, !(kilograms > 0 && kilograms <= 200) {
            errorMessage = L10n.string("请检查体重数值，单位为克（g）。")
            return
        }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                if let entry, let sharedPet {
                    try await familyStore.updateWeightEntry(
                        petID: petID,
                        entryID: entry.id,
                        kilograms: kilograms,
                        measuredAt: measuredAt,
                        in: sharedPet
                    )
                } else if let sharedPet {
                    try await familyStore.addWeightEntry(
                        petID: petID,
                        kilograms: kilograms,
                        measuredAt: measuredAt,
                        in: sharedPet
                    )
                } else if let entry {
                    try await store.updateWeightEntry(
                        petID: petID,
                        entryID: entry.id,
                        kilograms: kilograms,
                        measuredAt: measuredAt
                    )
                } else {
                    try await store.addWeightEntry(
                        petID: petID,
                        kilograms: kilograms,
                        measuredAt: measuredAt
                    )
                }
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
