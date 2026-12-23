import SwiftUI

/// One clean page to hand to the vet: large text, nothing to press by accident.
struct VetSummaryView: View {
    @Environment(\.appColorTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let pet: SelectedPet
    @State private var range = VetSummary.Range.lastYear
    @State private var includesNotes = false

    var body: some View {
        let summary = VetSummary(pet: pet.pet, records: pet.records, range: range, includesNotes: includesNotes)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header(summary)
                options
                ForEach(summary.sections) { section in
                    VStack(spacing: 8) {
                        GroupLabel(text: summary.title(of: section.kind))
                        sectionBody(section, summary: summary)
                    }
                }
                Text(summary.footer)
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(theme.background)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ShareLink(
                item: VetSummaryPDF(summary: summary),
                preview: SharePreview("\(pet.pet.name) · \(L10n.string("给医生看"))", image: Image(systemName: "doc.richtext"))
            ) {
                Text("存为 PDF")
            }
            .buttonStyle(PrimaryButtonStyle())
            .frame(maxWidth: 608)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(theme.background)
        }
        // Handed to someone else: nothing to press by accident.
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle("给医生看")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ summary: VetSummary) -> some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 14) {
            PetAvatarView(
                avatarData: pet.pet.avatarData,
                avatarPresetID: pet.pet.avatarPresetID,
                fallbackSymbol: pet.pet.avatarSymbol,
                size: 64
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(pet.pet.name)
                    .font(.name(pet.pet.name))
                    .accessibilityAddTraits(.isHeader)
                Text(summary.identity).font(.subheadline).foregroundStyle(theme.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var options: some View {
        FlowLayout {
            rangeButton(L10n.string("近 12 个月"), .lastYear)
            rangeButton(L10n.string("vet.range.all"), .all)
            Button { withAnimation(.snappy(duration: 0.2)) { includesNotes.toggle() } } label: {
                Label("带上备注", systemImage: includesNotes ? "checkmark" : "plus").labelStyle(CompactLabelStyle())
            }
            .buttonStyle(ChipButtonStyle(kind: includesNotes ? .choice(isSelected: true) : .add, minHeight: 36))
            .frame(minHeight: 44)
            .accessibilityAddTraits(includesNotes ? .isSelected : [])
        }
    }

    private func rangeButton(_ title: String, _ value: VetSummary.Range) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { range = value } } label: { Text(title) }
            .buttonStyle(ChipButtonStyle(kind: .choice(isSelected: range == value), minHeight: 36))
            .frame(minHeight: 44)
            .accessibilityAddTraits(range == value ? .isSelected : [])
    }

    private func sectionBody(_ section: VetSummary.Section, summary: VetSummary) -> some View {
        LazyVStack(spacing: 0) {
            if section.kind == .weight, summary.showsWeightCurve {
                VStack(alignment: .leading, spacing: 8) {
                    WeightChart(entries: summary.weightCurve, species: pet.pet.species).frame(height: 140)
                    if let note = summary.weightNote {
                        Text(note).font(.footnote).foregroundStyle(theme.secondaryText)
                    }
                }
                .padding(16)
                RowDivider(inset: 0)
            }
            if section.lines.isEmpty {
                Text("没有记录")
                    .foregroundStyle(theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .padding(.horizontal, 16)
            }
            ForEach(section.lines) { line in
                if line.id != section.lines.first?.id { RowDivider(inset: 16) }
                row(line)
            }
        }
        .groupSurface()
    }

    private func row(_ line: VetSummary.Line) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title).font(.headline)
                if let detail = line.detail {
                    Text(detail).font(.footnote).foregroundStyle(theme.secondaryText)
                }
                if let notes = line.notes {
                    Text(notes).font(.subheadline).foregroundStyle(theme.secondaryText).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(line.day)
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}
