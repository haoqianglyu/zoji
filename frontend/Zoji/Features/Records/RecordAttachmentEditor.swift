import PDFKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Loads, checks and recognizes the attachments of the record being written.
/// Shared by the full record form and the quick log sheet.
@MainActor
@Observable
final class RecordAttachmentController {
    var attachments: [HealthRecordAttachment]
    var selectedPhotos: [PhotosPickerItem] = []
    var isImportingPDFs = false
    var previewedPDF: HealthRecordAttachment?
    var errorMessage: String?
    private(set) var errorTitle = L10n.string("无法添加附件")
    private(set) var isLoadingAttachments = false
    var attachmentProcessingMessage: String?
    private(set) var recognizingAttachmentID: UUID?
    private(set) var recognitionMessage: String?
    @ObservationIgnored var imageName: String?
    @ObservationIgnored private var recognitionTask: Task<Void, Never>?

    init(attachments: [HealthRecordAttachment] = []) {
        self.attachments = attachments
    }

    func cancelRecognition() {
        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private struct PDFLoadResult: Sendable {
        let attachment: HealthRecordAttachment?
        let failureReason: String?
    }

    func loadImages(from items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        attachmentProcessingMessage = nil
        recognitionMessage = nil
        isLoadingAttachments = true

        Task {
            defer {
                isLoadingAttachments = false
                selectedPhotos = []
            }

            var newAttachments: [HealthRecordAttachment] = []
            var failedCount = 0
            var failureReasons: [String] = []
            var sourceByteCount = 0
            var storedByteCount = 0
            var currentTotalBytes = attachments.reduce(0) { $0 + $1.data.count }
            let availableSlots = max(0, HealthRecordAttachmentPolicy.maximumCount - attachments.count)

            for item in items.prefix(availableSlots) {
                do {
                    guard let sourceData = try await item.loadTransferable(type: Data.self) else {
                        throw HealthRecordAttachmentValidationError.unreadableImage
                    }
                    let processed = try await Task.detached(priority: .userInitiated) {
                        try HealthRecordEditorView.processCaseImage(sourceData)
                    }.value
                    try HealthRecordAttachmentPolicy.validateAddition(
                        kind: .image,
                        byteCount: processed.data.count,
                        currentCount: attachments.count + newAttachments.count,
                        currentBytes: currentTotalBytes
                    )

                    newAttachments.append(HealthRecordAttachment(
                        data: processed.data,
                        originalName: imageName
                    ))
                    sourceByteCount += processed.sourceByteCount
                    storedByteCount += processed.data.count
                    currentTotalBytes += processed.data.count
                } catch {
                    failedCount += 1
                    let reason = error.localizedDescription
                    if !failureReasons.contains(reason) {
                        failureReasons.append(reason)
                    }
                }
            }

            attachments.append(contentsOf: newAttachments)
            if !newAttachments.isEmpty {
                if sourceByteCount > storedByteCount {
                    attachmentProcessingMessage = String(localized: "已添加 \(newAttachments.count) 张，压缩 \(HealthRecordAttachmentPolicy.formattedByteCount(sourceByteCount)) → \(HealthRecordAttachmentPolicy.formattedByteCount(storedByteCount))", locale: L10n.locale)
                } else {
                    attachmentProcessingMessage = String(localized: "已添加 \(newAttachments.count) 张图片", locale: L10n.locale)
                }
            }
            if failedCount > 0 {
                let reasons = failureReasons.prefix(2).joined(separator: "；")
                errorTitle = L10n.string("无法添加附件")
                errorMessage = String(localized: "有 \(failedCount) 张图片未添加：\(reasons)", locale: L10n.locale)
            }
        }
    }

    func recognize(
        _ attachment: HealthRecordAttachment,
        apply: @escaping @MainActor (MedicalRecordRecognitionResult) -> String
    ) {
        guard attachment.kind == .image, recognizingAttachmentID == nil else { return }
        recognizingAttachmentID = attachment.id
        recognitionMessage = nil

        recognitionTask?.cancel()
        recognitionTask = Task {
            defer { recognizingAttachmentID = nil }
            do {
                let result = try await MedicalRecordRecognitionService.recognize(imageData: attachment.data)
                try Task.checkCancellation()
                guard attachments.contains(where: { $0.id == attachment.id }) else { return }
                recognitionMessage = apply(result)
            } catch is CancellationError {
                return
            } catch {
                errorTitle = L10n.string("无法识别")
                errorMessage = String(
                    localized: "无法识别这张图片：\(error.localizedDescription)",
                    locale: L10n.locale
                )
            }
        }
    }

    func recognizeAllImages(
        apply: @escaping @MainActor (MedicalRecordRecognitionResult) -> String
    ) {
        let imageAttachments = attachments.filter { $0.kind == .image }
        guard imageAttachments.count > 1, recognizingAttachmentID == nil else { return }
        recognitionMessage = nil

        recognitionTask?.cancel()
        recognitionTask = Task {
            var recognizedCount = 0
            var failedCount = 0
            var failureReasons: [String] = []
            defer { recognizingAttachmentID = nil }

            for attachment in imageAttachments {
                do {
                    try Task.checkCancellation()
                    guard attachments.contains(where: { $0.id == attachment.id }) else { continue }
                    recognizingAttachmentID = attachment.id
                    let result = try await MedicalRecordRecognitionService.recognize(imageData: attachment.data)
                    try Task.checkCancellation()
                    guard attachments.contains(where: { $0.id == attachment.id }) else { continue }
                    recognitionMessage = apply(result)
                    recognizedCount += 1
                } catch is CancellationError {
                    return
                } catch {
                    failedCount += 1
                    let reason = error.localizedDescription
                    if !failureReasons.contains(reason) {
                        failureReasons.append(reason)
                    }
                }
            }

            if recognizedCount == 0 {
                errorTitle = L10n.string("无法识别")
                if let reason = failureReasons.first {
                    errorMessage = String(
                        localized: "这些图片均未识别成功：\(reason)",
                        locale: L10n.locale
                    )
                } else {
                    errorMessage = L10n.string("这些图片均未识别成功，请选择更清晰的图片重试。")
                }
            } else if failedCount > 0 {
                recognitionMessage = String(
                    localized: "识别完成：\(recognizedCount) 张；未成功：\(failedCount) 张",
                    locale: L10n.locale
                )
            } else {
                recognitionMessage = String(
                    localized: "识别完成：\(recognizedCount) 张，已合并到详情",
                    locale: L10n.locale
                )
            }
        }
    }

    func importPDFs(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            attachmentProcessingMessage = nil
            let availableSlots = max(0, HealthRecordAttachmentPolicy.maximumCount - attachments.count)
            guard availableSlots > 0 else {
                errorTitle = L10n.string("无法添加附件")
                errorMessage = HealthRecordAttachmentValidationError.tooManyAttachments.localizedDescription
                return
            }

            isLoadingAttachments = true
            Task {
                defer { isLoadingAttachments = false }
                let selectedURLs = Array(urls.prefix(availableSlots))
                let loadedResults = await Task.detached(priority: .userInitiated) {
                    selectedURLs.map(Self.loadPDFAttachment(from:))
                }.value
                var accepted: [HealthRecordAttachment] = []
                var failureReasons = loadedResults.compactMap(\.failureReason)
                var currentTotalBytes = attachments.reduce(0) { $0 + $1.data.count }

                for loaded in loadedResults.compactMap(\.attachment) {
                    do {
                        try HealthRecordAttachmentPolicy.validateAddition(
                            kind: .pdf,
                            byteCount: loaded.data.count,
                            currentCount: attachments.count + accepted.count,
                            currentBytes: currentTotalBytes
                        )
                        accepted.append(loaded)
                        currentTotalBytes += loaded.data.count
                    } catch {
                        failureReasons.append(error.localizedDescription)
                    }
                }

                let omittedCount = max(0, urls.count - selectedURLs.count)
                if omittedCount > 0 {
                    failureReasons.append(L10n.string("另有 \(omittedCount) 个文件超出 9 个附件上限。"))
                }

                attachments.append(contentsOf: accepted)
                if !accepted.isEmpty {
                    let addedBytes = accepted.reduce(0) { $0 + $1.data.count }
                    attachmentProcessingMessage = String(localized: "已添加 \(accepted.count) 个 PDF，共 \(HealthRecordAttachmentPolicy.formattedByteCount(addedBytes))", locale: L10n.locale)
                }

                if !failureReasons.isEmpty {
                    let uniqueReasons = failureReasons.reduce(into: [String]()) { result, reason in
                        if !result.contains(reason) { result.append(reason) }
                    }
                    errorTitle = L10n.string("无法添加附件")
                    errorMessage = String(localized: "有 \(failureReasons.count) 个 PDF 未添加：\(uniqueReasons.prefix(2).joined(separator: "；"))", locale: L10n.locale)
                }
            }
        } catch {
            errorTitle = L10n.string("无法添加附件")
            errorMessage = L10n.string("无法导入 PDF，请重新选择。")
        }
    }

    nonisolated private static func loadPDFAttachment(from url: URL) -> PDFLoadResult {
        let canAccess = url.startAccessingSecurityScopedResource()
        defer {
            if canAccess { url.stopAccessingSecurityScopedResource() }
        }

        if let resourceValues = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = resourceValues.fileSize,
           fileSize > HealthRecordAttachmentPolicy.maximumPDFBytes {
            return PDFLoadResult(
                attachment: nil,
                failureReason: HealthRecordAttachmentValidationError.pdfTooLarge.localizedDescription
            )
        }

        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return PDFLoadResult(
                attachment: nil,
                failureReason: HealthRecordAttachmentValidationError.unreadablePDF.localizedDescription
            )
        }
        guard data.count <= HealthRecordAttachmentPolicy.maximumPDFBytes else {
            return PDFLoadResult(
                attachment: nil,
                failureReason: HealthRecordAttachmentValidationError.pdfTooLarge.localizedDescription
            )
        }
        guard let document = PDFDocument(data: data),
              document.pageCount > 0,
              !document.isLocked
        else {
            return PDFLoadResult(
                attachment: nil,
                failureReason: HealthRecordAttachmentValidationError.unreadablePDF.localizedDescription
            )
        }

        return PDFLoadResult(
            attachment: HealthRecordAttachment(
                kind: .pdf,
                data: data,
                originalName: String(url.lastPathComponent.prefix(120))
            ),
            failureReason: nil
        )
    }
}

/// The attachment rows. Lay them out inside a form section or a stack.
struct RecordAttachmentRows: View {
    @Environment(\.appColorTheme) private var theme
    @Bindable var controller: RecordAttachmentController
    /// Off for everyday moments, which only take photos and skip text recognition.
    var allowsDocuments = true
    var onRecognized: @MainActor (MedicalRecordRecognitionResult) -> String = { _ in "" }

    @ViewBuilder
    var body: some View {
        if !controller.attachments.isEmpty {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                spacing: 8
            ) {
                ForEach(controller.attachments) { attachment in
                    attachmentTile(attachment)
                }
            }
        } else {
            HStack(spacing: 12) {
                Image(systemName: allowsDocuments ? "paperclip" : "photo.on.rectangle.angled")
                    .font(.title2)
                    .foregroundStyle(theme.accent)
                    .frame(width: 46, height: 46)
                    .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(allowsDocuments ? "添加图片或 PDF" : "添加照片")
                        .font(.headline)
                    Text(allowsDocuments ? "添加后可点击图片上的扫描按钮识别文字" : "散步、玩耍、旅行或成长瞬间")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        if controller.attachments.count < HealthRecordAttachmentPolicy.maximumCount {
            HStack(spacing: 10) {
                PhotosPicker(
                    selection: $controller.selectedPhotos,
                    maxSelectionCount: HealthRecordAttachmentPolicy.maximumCount - controller.attachments.count,
                    matching: .images
                ) {
                    Label(allowsDocuments ? "图片" : "选照片", systemImage: "photo")
                }
                .buttonStyle(.bordered)

                if allowsDocuments {
                    Button {
                        controller.isImportingPDFs = true
                    } label: {
                        Label("PDF", systemImage: "doc.richtext")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .disabled(controller.recognizingAttachmentID != nil || controller.isLoadingAttachments)
        }

        if allowsDocuments, controller.attachments.filter({ $0.kind == .image }).count > 1 {
            Button {
                controller.recognizeAllImages(apply: onRecognized)
            } label: {
                Label("识别全部图片", systemImage: "text.viewfinder")
            }
            .buttonStyle(.bordered)
            .disabled(controller.recognizingAttachmentID != nil || controller.isLoadingAttachments)
        }

        if controller.isLoadingAttachments {
            HStack(spacing: 9) {
                ProgressView()
                Text("正在处理附件…")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        } else if let attachmentProcessingMessage = controller.attachmentProcessingMessage {
            Label(attachmentProcessingMessage, systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(theme.accent)
        }

        if controller.recognizingAttachmentID != nil {
            HStack(spacing: 9) {
                ProgressView()
                Text("正在识别病例文字…")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        } else if let recognitionMessage = controller.recognitionMessage {
            Label(recognitionMessage, systemImage: "checkmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(theme.accent)
        }

        if !controller.attachments.isEmpty {
            HStack {
                Text("已添加 \(controller.attachments.count)/\(HealthRecordAttachmentPolicy.maximumCount)")
                Spacer()
                Text("共 \(HealthRecordAttachmentPolicy.formattedByteCount(controller.attachments.reduce(0) { $0 + $1.data.count }))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func attachmentTile(_ attachment: HealthRecordAttachment) -> some View {
        ZStack(alignment: .topTrailing) {
            theme.surfaceMuted
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                Group {
                    switch attachment.kind {
                    case .image:
                        if let image = UIImage(data: attachment.data) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            attachmentFallback(symbol: "photo.badge.exclamationmark", title: "图片无法预览")
                        }
                    case .pdf:
                        Button {
                            controller.previewedPDF = attachment
                        } label: {
                            if let thumbnail = HealthRecordEditorView.pdfThumbnail(from: attachment.data) {
                                Image(uiImage: thumbnail)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                attachmentFallback(symbol: "doc.richtext", title: attachment.displayName)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                controller.attachments.removeAll { $0.id == attachment.id }
                controller.attachmentProcessingMessage = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.black.opacity(0.58))
            }
            .padding(7)
            .accessibilityLabel("移除附件")

            VStack(spacing: 0) {
                Spacer()
                HStack {
                    Text(HealthRecordAttachmentPolicy.formattedByteCount(attachment.data.count))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.58), in: Capsule())
                    Spacer()

                    if allowsDocuments, attachment.kind == .image {
                        Button {
                            controller.recognize(attachment, apply: onRecognized)
                        } label: {
                            Group {
                                if controller.recognizingAttachmentID == attachment.id {
                                    ProgressView()
                                        .tint(.white)
                                } else {
                                    Image(systemName: "text.viewfinder")
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.black.opacity(0.58), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(controller.recognizingAttachmentID != nil || controller.isLoadingAttachments)
                        .accessibilityLabel("识别文字")
                    }
                }
            }
            .padding(7)
        }
    }

    private func attachmentFallback(symbol: String, title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.title)
                .foregroundStyle(theme.accent)
            Text(L10n.dynamic(title))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Everything `RecordAttachmentRows` may need to present. Attach it once, outside the rows.
    func recordAttachmentPresentations(_ controller: RecordAttachmentController) -> some View {
        modifier(RecordAttachmentPresentations(controller: controller))
    }
}

private struct RecordAttachmentPresentations: ViewModifier {
    @Bindable var controller: RecordAttachmentController

    func body(content: Content) -> some View {
        content
            .onChange(of: controller.selectedPhotos) { _, items in
                controller.loadImages(from: items)
            }
            .onDisappear { controller.cancelRecognition() }
            .onChange(of: controller.errorMessage) { _, message in
                if message != nil { ReviewPromptCenter.shared.noteError() }
            }
            .fileImporter(
                isPresented: $controller.isImportingPDFs,
                allowedContentTypes: [.pdf],
                allowsMultipleSelection: true,
                onCompletion: controller.importPDFs
            )
            .sheet(item: $controller.previewedPDF) { attachment in
                HealthRecordPDFPreview(attachment: attachment)
            }
            .alert(controller.errorTitle, isPresented: Binding(
                get: { controller.errorMessage != nil },
                set: { if !$0 { controller.errorMessage = nil } }
            )) {
                Button("知道了", role: .cancel) { }
            } message: {
                Text(controller.errorMessage ?? "请稍后再试。")
            }
    }
}
