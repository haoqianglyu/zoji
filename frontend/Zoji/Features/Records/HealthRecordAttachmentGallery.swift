import PDFKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HealthRecordAttachmentGalleryPresentation: Identifiable {
    let id = UUID()
    let attachments: [HealthRecordAttachment]
    let initialAttachmentID: UUID
}

struct HealthRecordAttachmentGallery: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    let attachments: [HealthRecordAttachment]
    @State private var selectedAttachmentID: UUID

    init(attachments: [HealthRecordAttachment], initialAttachmentID: UUID) {
        self.attachments = attachments
        _selectedAttachmentID = State(initialValue: initialAttachmentID)
    }

    private var selectedIndex: Int {
        attachments.firstIndex { $0.id == selectedAttachmentID } ?? 0
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selectedAttachmentID) {
                ForEach(attachments) { attachment in
                    attachmentPage(attachment)
                        .tag(attachment.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(attachments.isEmpty ? "附件" : "\(selectedIndex + 1) / \(attachments.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.92), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !attachments.isEmpty {
                        Text(attachments[selectedIndex].kind == .pdf ? "PDF" : "图片")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                    }
                    .accessibilityLabel("关闭附件预览")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !attachments.isEmpty {
                    VStack(spacing: 4) {
                        Text(attachments[selectedIndex].originalName)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        Text(HealthRecordAttachmentPolicy.formattedByteCount(attachments[selectedIndex].data.count))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.9))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func attachmentPage(_ attachment: HealthRecordAttachment) -> some View {
        switch attachment.kind {
        case .image:
            if let image = UIImage(data: attachment.data) {
                ZoomableHealthRecordImage(image: image)
                    .id(attachment.id)
            } else {
                ContentUnavailableView("图片无法预览", systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.white)
            }
        case .pdf:
            PDFKitDocumentView(data: attachment.data)
                .id(attachment.id)
        }
    }
}

struct HealthRecordPDFPreview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appColorTheme) private var theme
    let attachment: HealthRecordAttachment

    var body: some View {
        NavigationStack {
            PDFKitDocumentView(data: attachment.data)
                .background(theme.background)
                .navigationTitle(attachment.originalName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}

struct HealthRecordImagePreview: View {
    @Environment(\.dismiss) private var dismiss
    let attachment: HealthRecordAttachment

    var body: some View {
        NavigationStack {
            Group {
                if let image = UIImage(data: attachment.data) {
                    ZoomableHealthRecordImage(image: image)
                } else {
                    ContentUnavailableView("图片无法预览", systemImage: "photo.badge.exclamationmark")
                }
            }
            .background(Color.black)
            .navigationTitle(attachment.originalName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct ZoomableHealthRecordImage: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 6
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .black
        scrollView.bouncesZoom = true
        // At the minimum scale, let the surrounding paged gallery own the
        // horizontal swipe. Once zoomed in, panning moves the current image.
        scrollView.panGestureRecognizer.isEnabled = false

        let imageView = context.coordinator.imageView
        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.imageView.image = image
        if scrollView.zoomScale == scrollView.minimumZoomScale {
            context.coordinator.imageView.frame = scrollView.bounds
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let isZoomed = scrollView.zoomScale > scrollView.minimumZoomScale + 0.01
            if scrollView.panGestureRecognizer.isEnabled != isZoomed {
                scrollView.panGestureRecognizer.isEnabled = isZoomed
            }
        }
    }
}

struct PDFKitDocumentView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFKit.PDFView {
        let view = PDFKit.PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFKit.PDFView, context: Context) {
        if view.document?.dataRepresentation() != data {
            view.document = PDFDocument(data: data)
        }
    }
}
