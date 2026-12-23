import CoreTransferable
import UIKit
import UniformTypeIdentifiers

/// The summary on A4 with selectable text. Made on this device, only when the
/// user shares it.
struct VetSummaryPDF: Transferable {
    let summary: VetSummary

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { document in
            SentTransferredFile(try await document.write())
        }
        .suggestedFileName { $0.fileName }
    }

    var fileName: String {
        let name = summary.pet.name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined()
        let day = summary.createdAt.formatted(
            Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
        )
        return "\(name)-\(L10n.string("给医生看"))-\(day).pdf"
    }

    func write() async throws -> URL {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("vet-summary", isDirectory: true)
        let folder = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Copies nobody is still handing over are not kept around.
        for old in (try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: [.creationDateKey]
        )) ?? [] {
            let created = (try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if created < Date().addingTimeInterval(-600) { try? FileManager.default.removeItem(at: old) }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName)
        try data().write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    private static let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
    private static let margin: CGFloat = 48
    private static let ink = UIColor(white: 0.1, alpha: 1)
    private static let gray = UIColor(white: 0.38, alpha: 1)

    func data() -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "\(summary.pet.name) · \(L10n.string("给医生看"))",
            kCGPDFContextCreator as String: "Zoji"
        ]
        return UIGraphicsPDFRenderer(bounds: Self.page, format: format).pdfData { context in
            var cursor = Cursor(context: context, footer: summary.footer)
            cursor.startPage()
            cursor.draw(summary.pet.name, font: .systemFont(ofSize: 26, weight: .bold))
            cursor.draw(summary.identity, font: .systemFont(ofSize: 12), color: Self.gray)
            cursor.space(6)
            for section in summary.sections {
                cursor.space(14)
                // Keep a heading together with its first line.
                cursor.reserve(section.kind == .weight && summary.showsWeightCurve ? 140 : 60)
                cursor.draw(summary.title(of: section.kind), font: .systemFont(ofSize: 14, weight: .semibold))
                cursor.rule()
                if section.lines.isEmpty {
                    cursor.draw(L10n.string("没有记录"), font: .systemFont(ofSize: 11), color: Self.gray)
                }
                if section.kind == .weight, summary.showsWeightCurve {
                    cursor.drawCurve(summary.weightCurve)
                }
                if section.kind == .weight, let note = summary.weightNote {
                    cursor.draw(note, font: .systemFont(ofSize: 10), color: Self.gray)
                }
                for line in section.lines {
                    cursor.drawLine(line)
                }
            }
        }
    }

    /// Writes from top to bottom and turns the page when it is full.
    private struct Cursor {
        let context: UIGraphicsPDFRendererContext
        let footer: String
        var y: CGFloat = 0

        private var width: CGFloat { VetSummaryPDF.page.width - VetSummaryPDF.margin * 2 }
        private var bottom: CGFloat { VetSummaryPDF.page.height - VetSummaryPDF.margin - 24 }

        init(context: UIGraphicsPDFRendererContext, footer: String) {
            self.context = context
            self.footer = footer
        }

        mutating func startPage() {
            context.beginPage()
            y = VetSummaryPDF.margin
            text(footer, font: .systemFont(ofSize: 9), color: VetSummaryPDF.gray).draw(
                with: CGRect(x: VetSummaryPDF.margin, y: bottom + 12, width: width, height: 24),
                options: .usesLineFragmentOrigin, context: nil
            )
        }

        mutating func space(_ height: CGFloat) { y += height }

        mutating func reserve(_ height: CGFloat) {
            if y + height > bottom { startPage() }
        }

        mutating func rule() {
            VetSummaryPDF.gray.withAlphaComponent(0.4).setFill()
            context.fill(CGRect(x: VetSummaryPDF.margin, y: y + 1, width: width, height: 0.5))
            y += 6
        }

        mutating func draw(
            _ string: String, font: UIFont, color: UIColor = VetSummaryPDF.ink, indent: CGFloat = 0
        ) {
            // A long note may be taller than a page, so it is set line by line.
            let storage = NSTextStorage(attributedString: text(string, font: font, color: color))
            let layout = NSLayoutManager(), container = NSTextContainer(
                size: CGSize(width: width - indent, height: .greatestFiniteMagnitude)
            )
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
            let glyphs = layout.glyphRange(for: container)
            var lines: [(NSRange, CGRect)] = []
            layout.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, range, _ in lines.append((range, rect)) }
            for (range, rect) in lines {
                reserve(rect.height)
                layout.drawGlyphs(
                    forGlyphRange: range,
                    at: CGPoint(x: VetSummaryPDF.margin + indent, y: y - rect.minY)
                )
                y += rect.height
            }
            y += 2
        }

        mutating func drawLine(_ line: VetSummary.Line) {
            let title = line.detail.map { L10n.usesEnglish ? "\(line.title) (\($0))" : "\(line.title)（\($0)）" } ?? line.title
            let dateWidth: CGFloat = 120
            // Longer than any real title: set it like a note, so nothing is cut off.
            if title.count > 200 {
                draw(line.day, font: .systemFont(ofSize: 11), color: VetSummaryPDF.gray)
                draw(title, font: .systemFont(ofSize: 11.5, weight: .medium))
                if let notes = line.notes {
                    draw(notes, font: .systemFont(ofSize: 10), color: VetSummaryPDF.gray, indent: 12)
                }
                return
            }
            let titleText = text(title, font: .systemFont(ofSize: 11.5, weight: .medium), color: VetSummaryPDF.ink)
            let box = titleText.boundingRect(
                with: CGSize(width: width - dateWidth, height: 400), options: .usesLineFragmentOrigin, context: nil
            )
            let height = ceil(box.height)
            reserve(height + 6)
            titleText.draw(
                with: CGRect(x: VetSummaryPDF.margin, y: y, width: width - dateWidth, height: height),
                options: .usesLineFragmentOrigin, context: nil
            )
            let date = text(
                line.day,
                font: .systemFont(ofSize: 11), color: VetSummaryPDF.gray, alignment: .right
            )
            date.draw(
                with: CGRect(x: VetSummaryPDF.margin + width - dateWidth, y: y, width: dateWidth, height: 20),
                options: .usesLineFragmentOrigin, context: nil
            )
            y += height + 4
            if let notes = line.notes {
                draw(notes, font: .systemFont(ofSize: 10), color: VetSummaryPDF.gray, indent: 12)
                y += 2
            }
        }

        mutating func drawCurve(_ entries: [WeightEntry]) {
            let height: CGFloat = 90
            reserve(height + 10)
            let values = entries.map(\.kilograms), times = entries.map(\.measuredAt.timeIntervalSinceReferenceDate)
            guard let low = values.min(), let high = values.max(),
                  let start = times.first, let end = times.last, end > start else { return }
            let points = zip(times, values).map { time, value in
                CGPoint(
                    x: VetSummaryPDF.margin + 6 + CGFloat((time - start) / (end - start)) * (width - 12),
                    y: y + height - 12 - (high == low ? 0.5 : CGFloat((value - low) / (high - low))) * (height - 24)
                )
            }
            let path = UIBezierPath()
            path.lineWidth = 1.5
            path.lineJoinStyle = .round
            for (index, point) in points.enumerated() { index == 0 ? path.move(to: point) : path.addLine(to: point) }
            VetSummaryPDF.ink.setStroke()
            path.stroke()
            VetSummaryPDF.ink.setFill()
            for point in points {
                UIBezierPath(ovalIn: CGRect(x: point.x - 2, y: point.y - 2, width: 4, height: 4)).fill()
            }
            y += height
        }

        private func text(
            _ string: String, font: UIFont, color: UIColor, alignment: NSTextAlignment = .natural
        ) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.alignment = alignment
            style.lineSpacing = 1.5
            return NSAttributedString(string: string, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style
            ])
        }
    }
}
