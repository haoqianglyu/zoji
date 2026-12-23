import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HealthRecordDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    let recordID: UUID
    @State private var editor: HealthRecordEditorPresentation?
    @State private var lifeEditor: HealthRecordEditorPresentation?
    @State private var attachmentGallery: HealthRecordAttachmentGalleryPresentation?
    @State private var isConfirmingDeletion = false
    @State private var loadedRecord: HealthRecord?
    /// The entry in the store that `loadedRecord` was read for.
    @State private var loadedEntry: HealthRecord?
    @State private var hasLoadedAttachmentData = false
    @State private var completionFlow = ReminderCompletionFlow()
    @State private var completedReminder: ReminderItem?

    private var record: HealthRecord? {
        loadedRecord ?? storedEntry
    }

    /// Without attachment data. It changes with every edit.
    private var storedEntry: HealthRecord? {
        store.records.first { $0.id == recordID }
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
                            Text(record.kind.displayName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }

                    Section(record.kind == .life ? "记录信息" : "记录详情") {
                        LabeledContent("宠物", value: store.pets.first(where: { $0.id == record.petID })?.name ?? "未知")
                        LabeledContent(
                            record.kind == .life ? "发生时间" : "发生日期",
                            value: L10n.date(
                                record.occurredAt,
                                dateStyle: .long,
                                timeStyle: record.kind == .life ? .shortened : .omitted
                            )
                        )
                        if let provider = record.providerName {
                            LabeledContent(record.kind == .life ? "地点" : "医院/机构", value: provider)
                        }
                        if let cost = record.costCents {
                            LabeledContent(
                                "费用",
                                value: RegionalFormat.currencyString(
                                    minorUnits: cost,
                                    code: record.resolvedCurrencyCode
                                )
                            )
                        }
                    }

                    if let notes = record.localizedNotes {
                        Section(record.kind == .life ? "这一刻" : "详情") {
                            Text(notes)
                                .textSelection(.enabled)
                        }
                    }

                    ReminderCompletionRecordSection(
                        sharedPet: nil,
                        flow: completionFlow,
                        onUndone: { dismiss() },
                        reminder: completedReminder
                    )

                    if hasLoadedAttachmentData, !record.attachments.isEmpty {
                        Section(record.kind == .life ? "照片" : "附件") {
                            LazyVGrid(
                                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                                spacing: 8
                            ) {
                                ForEach(record.attachments) { attachment in
                                    detailAttachmentTile(attachment)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    Section {
                        Button("删除这条记录", role: .destructive) {
                            isConfirmingDeletion = true
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .scrollContentBackground(.hidden)
                .background(theme.background)
                .task(id: store.reminders.map(\.lastCompletedAt)) {
                    completedReminder = await store.reminder(completedBy: record)
                }
                .reminderCompletionFlow(completionFlow, showsBanner: false)
                .navigationTitle(record.kind == .life ? "生活记录" : "记录详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("编辑") {
                            let presentation = HealthRecordEditorPresentation(record: record, petID: record.petID)
                            if record.kind == .life {
                                lifeEditor = presentation
                            } else {
                                editor = presentation
                            }
                        }
                        // Editing outdated content would save it over the last edit.
                        .disabled(!hasLoadedAttachmentData || storedEntry == nil || loadedEntry != storedEntry)
                    }
                }
                .sheet(item: $editor) { presentation in
                    HealthRecordEditorView(record: presentation.record, initialPetID: presentation.petID)
                        .environment(store)
                }
                .sheet(item: $lifeEditor) { presentation in
                    LifeRecordEditorView(record: presentation.record, initialPetID: presentation.petID)
                        .environment(store)
                }
                .fullScreenCover(item: $attachmentGallery) { presentation in
                    HealthRecordAttachmentGallery(
                        attachments: presentation.attachments,
                        initialAttachmentID: presentation.initialAttachmentID
                    )
                }
                .alert("删除“\(L10n.dynamic(record.title))”？", isPresented: $isConfirmingDeletion) {
                    Button("取消", role: .cancel) { }
                    Button("删除记录", role: .destructive) { deleteRecord(record) }
                } message: {
                    Text("此操作会将记录从时间线中移除；如果它关联了提醒，提醒也会一并删除。")
                }
            } else {
                ContentUnavailableView("记录不存在", systemImage: "exclamationmark.triangle")
            }
        }
        .task(id: storedEntry) {
            let entry = storedEntry
            do {
                // Keeps showing a record that was just deleted while the page closes.
                let latest = try await store.healthRecordWithAttachments(id: recordID) ?? loadedRecord
                guard !Task.isCancelled else { return }
                loadedRecord = latest
                loadedEntry = entry
                hasLoadedAttachmentData = true
            } catch {
                store.recordPersistenceMessage = String(localized: "读取健康记录附件失败：\(error.localizedDescription)", locale: L10n.locale)
            }
        }
    }

    private func deleteRecord(_ record: HealthRecord) {
        Task {
            do {
                try await store.deleteHealthRecord(id: record.id)
                dismiss()
            } catch {
                store.recordPersistenceMessage = error.localizedDescription
            }
        }
    }

    private func detailAttachmentTile(_ attachment: HealthRecordAttachment) -> some View {
        Button {
            guard let record else { return }
            attachmentGallery = HealthRecordAttachmentGalleryPresentation(
                attachments: record.attachments,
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
                .overlay(alignment: .bottomLeading) {
                    Text(HealthRecordAttachmentPolicy.formattedByteCount(attachment.data.count))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.58), in: Capsule())
                        .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            attachment.kind == .pdf
                ? "查看 PDF \(attachment.displayName)"
                : "放大查看 \(attachment.displayName)"
        )
    }
}
