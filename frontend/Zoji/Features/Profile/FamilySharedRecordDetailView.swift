import SwiftUI
import UniformTypeIdentifiers

struct FamilySharedRecordDetailView: View {
    let sharedPet: FamilySharedPet
    let recordID: UUID
    @Environment(FamilySharingStore.self) private var familyStore
    @Environment(\.appColorTheme) private var theme
    @State private var attachmentGallery: HealthRecordAttachmentGalleryPresentation?
    @State private var showsEditor = false
    @State private var completionFlow = ReminderCompletionFlow()
    @State private var completedReminder: ReminderItem?
    @Environment(\.dismiss) private var dismiss

    private var currentSharedPet: FamilySharedPet {
        familyStore.sharedPets.first(where: { $0.id == sharedPet.id }) ?? sharedPet
    }

    private var record: HealthRecord? {
        currentSharedPet.records.first { $0.id == recordID }
    }

    var body: some View {
        Group {
        if let record {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: record.kind.symbol)
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 74, height: 74)
                        .background(theme.accentSoft, in: Circle())
                    Text(L10n.dynamic(record.title))
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text("家庭共享 · \(currentSharedPet.role.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            }

            Section(record.kind == .life ? "记录信息" : "记录详情") {
                LabeledContent("宠物", value: currentSharedPet.pet.name)
                LabeledContent("类型", value: record.kind.displayName)
                LabeledContent(
                    record.kind == .life ? "发生时间" : "发生日期",
                    value: L10n.date(
                        record.occurredAt,
                        dateStyle: .long,
                        timeStyle: record.kind == .life ? .shortened : .omitted
                    )
                )
                if let provider = record.providerName, !provider.isEmpty {
                    LabeledContent(record.kind == .life ? "地点" : "医院/机构", value: provider)
                }
                if let cost = record.costCents {
                    LabeledContent(
                        "费用",
                        value: RegionalFormat.currencyString(minorUnits: cost, code: record.resolvedCurrencyCode)
                    )
                }
            }

            if let notes = record.localizedNotes, !notes.isEmpty {
                Section(record.kind == .life ? "这一刻" : "详情") {
                    Text(notes)
                        .textSelection(.enabled)
                }
            }

            ReminderCompletionRecordSection(
                sharedPet: currentSharedPet,
                flow: completionFlow,
                onUndone: { dismiss() },
                reminder: completedReminder
            )

            if !record.attachments.isEmpty {
                Section(record.kind == .life ? "照片" : "附件") {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                        spacing: 8
                    ) {
                        ForEach(record.attachments) { attachment in
                            attachmentTile(attachment)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(theme.background)
        .task(id: currentSharedPet.reminders.map(\.lastCompletedAt)) {
            completedReminder = await familyStore.reminder(completedBy: record, in: currentSharedPet)
        }
        .reminderCompletionFlow(completionFlow, showsBanner: false)
        .navigationTitle("共享记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if currentSharedPet.canEdit {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("编辑") { showsEditor = true }
                }
            }
        }
        .sheet(isPresented: $showsEditor) {
            if record.kind == .life {
                LifeRecordEditorView(
                    record: record,
                    initialPetID: currentSharedPet.pet.id,
                    sharedPet: currentSharedPet
                )
            } else {
                HealthRecordEditorView(
                    record: record,
                    initialPetID: currentSharedPet.pet.id,
                    sharedPet: currentSharedPet
                )
            }
        }
        .fullScreenCover(item: $attachmentGallery) { presentation in
            HealthRecordAttachmentGallery(
                attachments: presentation.attachments,
                initialAttachmentID: presentation.initialAttachmentID
            )
        }
        } else {
            ContentUnavailableView("记录已删除", systemImage: "trash", description: Text("这条记录可能已被其他家庭成员删除。"))
        }
        }
    }

    private func attachmentTile(_ attachment: HealthRecordAttachment) -> some View {
        Button {
            attachmentGallery = HealthRecordAttachmentGalleryPresentation(
                attachments: record?.attachments ?? [],
                initialAttachmentID: attachment.id
            )
        } label: {
            theme.surfaceMuted
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Group {
                        if attachment.kind == .image,
                           let image = UIImage(data: attachment.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else if attachment.kind == .pdf,
                                  let thumbnail = HealthRecordEditorView.pdfThumbnail(from: attachment.data) {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: attachment.kind == .pdf ? "doc.richtext" : "photo.badge.exclamationmark")
                                .font(.title2)
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                }
                .overlay(alignment: .bottomTrailing) {
                    if attachment.kind == .pdf {
                        Image(systemName: "doc.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.58), in: Circle())
                            .padding(5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.kind == .pdf ? "查看 PDF" : "放大查看图片")
    }
}
