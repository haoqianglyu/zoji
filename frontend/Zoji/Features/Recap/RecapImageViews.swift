import SwiftUI
import UIKit

// These views are drawn at 1 pt = 1 px on a 1080-wide canvas and exported as an
// image. Fixed sizes are intentional: the result must not depend on the
// device, its appearance or the user's text size.

enum RecapCanvas {
    static let width: CGFloat = 1_080
    static let coverHeight: CGFloat = 1_440
}

/// Light-mode colors of the user's theme, resolved once for drawing.
struct RecapPalette {
    let accent: Color
    let accentDeep: Color
    let accentSoft: Color
    let background: Color
    let surface: Color
    let surfaceMuted: Color
    let ink = Color(red: 0.09, green: 0.13, blue: 0.12)
    let secondaryInk = Color(red: 0.32, green: 0.38, blue: 0.37)
    let panelStart: UIColor
    let panelEnd: UIColor

    init(theme: AppColorTheme) {
        let light = UITraitCollection(userInterfaceStyle: .light)
        func resolve(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: light) }
        accent = Color(uiColor: resolve(theme.accent))
        accentDeep = Color(uiColor: resolve(theme.accentDeep))
        accentSoft = Color(uiColor: resolve(theme.accentSoft))
        background = Color(uiColor: resolve(theme.background))
        surface = Color(uiColor: resolve(theme.surface))
        surfaceMuted = Color(uiColor: resolve(theme.surfaceMuted))
        panelEnd = resolve(theme.accentDeep)
        // White text on these two accents falls just short of 4.5:1.
        let needsDarkerStart = theme == .warm || theme == .honey
        panelStart = resolve(theme.accent).scaled(by: needsDarkerStart ? 0.9 : 1)
    }
}

private extension UIColor {
    func scaled(by factor: CGFloat) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return UIColor(red: red * factor, green: green * factor, blue: blue * factor, alpha: alpha)
    }
}

/// Fits "<name>的 2026" beside the stamp: shrink to 60% first, then wrap to two
/// lines, and only then shorten the name. The year is never cut off.
struct RecapTitleLayout: Equatable {
    static let fullSize: CGFloat = 96
    static let minimumSize: CGFloat = 58
    static let maximumWidth: CGFloat = 700

    let text: String
    let fontSize: CGFloat
    let lineCount: Int

    init(petName: String) {
        let text = RecapText.title(petName: petName)
        let scale = Self.maximumWidth / Self.width(of: text, size: Self.fullSize)
        if scale * Self.fullSize >= Self.minimumSize {
            self.text = text
            fontSize = (min(1, scale) * Self.fullSize).rounded(.down)
            lineCount = 1
            return
        }
        var name = petName
        var candidate = text
        while Self.lines(of: candidate) > 2, name.count > 1 {
            name = String(name.dropLast())
            candidate = RecapText.title(petName: name.trimmingCharacters(in: .whitespaces) + "…")
        }
        self.text = candidate
        fontSize = Self.minimumSize
        lineCount = 2
    }

    static func font(size: CGFloat) -> UIFont {
        let font = UIFont.systemFont(ofSize: size, weight: .heavy)
        return font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? font
    }

    static func width(of text: String, size: CGFloat) -> CGFloat {
        max(1, (text as NSString).size(withAttributes: [.font: font(size: size)]).width.rounded(.up))
    }

    private static func lines(of text: String) -> Int {
        let font = font(size: minimumSize)
        let bounds = (text as NSString).boundingRect(
            // Slightly narrower than the real column so SwiftUI never needs a
            // third line that this measurement did not predict.
            with: CGSize(width: maximumWidth - 12, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return Int((bounds.height / font.lineHeight).rounded())
    }
}

struct RecapCoverView: View {
    let card: RecapCard
    let photo: RecapCoverPhoto?
    let fallbackSymbol: String
    let theme: AppColorTheme

    private var palette: RecapPalette { RecapPalette(theme: theme) }

    private var panelHeight: CGFloat {
        let extraTitleLine: CGFloat = titleLayout.lineCount > 1 ? 40 : 0
        if card.isMemorial { return 240 + extraTitleLine }
        return (card.metrics.isEmpty ? 408 : 548) + extraTitleLine
    }

    private var titleLayout: RecapTitleLayout { RecapTitleLayout(petName: card.petName) }

    var body: some View {
        let palette = palette
        let panelHeight = panelHeight
        ZStack(alignment: .top) {
            photoArea(palette)
                .frame(width: RecapCanvas.width, height: RecapCanvas.coverHeight - panelHeight + 72)
                .clipped()

            panel(palette)
                .frame(width: RecapCanvas.width, height: panelHeight, alignment: .topLeading)
                .background {
                    UnevenRoundedRectangle(topLeadingRadius: 72, topTrailingRadius: 72)
                        .fill(LinearGradient(
                            colors: [Color(uiColor: palette.panelStart), Color(uiColor: palette.panelEnd)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                }
                .overlay(alignment: .topTrailing) {
                    if !card.isMemorial {
                        RecapStamp(palette: palette)
                            .rotationEffect(.degrees(-11))
                            .shadow(color: .black.opacity(0.18), radius: 14, y: 10)
                            .offset(x: -70, y: 96 - RecapStamp.diameter)
                    }
                }
                .frame(height: RecapCanvas.coverHeight, alignment: .bottom)
        }
        .frame(width: RecapCanvas.width, height: RecapCanvas.coverHeight, alignment: .top)
        .background(palette.accentDeep)
        .modifier(RecapCanvasEnvironment())
    }

    @ViewBuilder
    private func photoArea(_ palette: RecapPalette) -> some View {
        if let photo {
            Color.clear.overlay(alignment: photo.isBuiltInAvatar ? .top : .center) {
                Image(uiImage: photo.image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            }
        } else {
            LinearGradient(
                colors: [palette.accentSoft, palette.surfaceMuted],
                startPoint: .top,
                endPoint: .bottom
            )
            .overlay {
                ZStack {
                    Circle().fill(.white.opacity(0.35)).frame(width: 1_000, height: 1_000)
                    Circle().fill(.white.opacity(0.5)).frame(width: 760, height: 760)
                    Circle().fill(.white.opacity(0.9)).frame(width: 520, height: 520)
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: 200))
                        .foregroundStyle(palette.accent)
                }
                .offset(y: -28)
            }
        }
    }

    private func panel(_ palette: RecapPalette) -> some View {
        let title = titleLayout
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title.text)
                .font(.system(size: title.fontSize, weight: .heavy, design: .rounded))
                .lineLimit(title.lineCount)
                .fixedSize(horizontal: title.lineCount == 1, vertical: true)
                .frame(
                    width: RecapTitleLayout.maximumWidth,
                    height: title.lineCount > 1 ? 146 : 106,
                    alignment: .leading
                )

            if let line = RecapText.line(for: card) {
                Text(verbatim: line)
                    .font(.system(size: 46, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(height: 60)
                    .padding(.top, 18)
            }

            if !card.metrics.isEmpty {
                metricRow
                    .padding(.top, 46)
            }

            Spacer(minLength: 0)

            if !card.isMemorial {
                footer
                    .padding(.bottom, 52)
            }
        }
        .foregroundStyle(.white)
        .padding(.top, 66)
        .padding(.horizontal, 76)
    }

    private var metricRow: some View {
        // Text starts are evenly spaced; the divider sits inside the gap.
        let inset: CGFloat = 30
        let count = CGFloat(card.metrics.count)
        let textWidth = (RecapCanvas.width - 76 * 2 - inset * (count - 1)) / count
        return HStack(spacing: 0) {
            ForEach(Array(card.metrics.enumerated()), id: \.element.kind) { index, metric in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: RecapText.label(for: metric.kind))
                        .font(.system(size: 31, weight: .medium))
                    Text(verbatim: RecapText.value(for: metric))
                        .font(.system(size: 54, weight: .heavy, design: .rounded))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: textWidth, alignment: .leading)
                .frame(maxHeight: .infinity)
                .padding(.leading, index == 0 ? 0 : inset)
                .overlay(alignment: .leading) {
                    if index > 0 {
                        Rectangle().fill(.white.opacity(0.24)).frame(width: 2)
                    }
                }
            }
        }
        .frame(height: 112)
    }

    private var footer: some View {
        HStack {
            RecapBrand(iconSize: 32, fontSize: 33)
            Spacer()
            if let period = card.period {
                Text(verbatim: RecapText.period(period))
                    .font(.system(size: 31, weight: .medium))
            }
        }
        .frame(height: 40)
    }
}

struct RecapFullView: View {
    let card: RecapCard
    let photo: RecapCoverPhoto?
    let grid: [RecapPhotos.GridPhoto]
    let fallbackSymbol: String
    let theme: AppColorTheme

    private static let contentWidth: CGFloat = 952
    private static let gap: CGFloat = 20

    var body: some View {
        let palette = RecapPalette(theme: theme)
        VStack(spacing: 0) {
            RecapCoverView(card: card, photo: photo, fallbackSymbol: fallbackSymbol, theme: theme)

            VStack(alignment: .leading, spacing: 72) {
                if !card.tiles.isEmpty {
                    section(L10n.string("recap.section.done"), palette) { tiles(palette) }
                }
                if let weight = card.weight {
                    section(RecapText.label(for: .weight), palette) { weightCard(weight, palette) }
                }
                if !grid.isEmpty {
                    section(L10n.string("recap.section.photos"), palette) { photoGrid }
                }
            }
            .frame(width: Self.contentWidth, alignment: .leading)
            .padding(.top, 68)

            VStack(spacing: 14) {
                RecapBrand(iconSize: 36, fontSize: 36)
                    .foregroundStyle(palette.accentDeep)
                Text(verbatim: L10n.string("recap.image.footer"))
                    .font(.system(size: 31))
                    .foregroundStyle(palette.secondaryInk)
            }
            .padding(.top, 78)
            .padding(.bottom, 76)
        }
        .frame(width: RecapCanvas.width)
        .background(palette.background)
        .foregroundStyle(palette.ink)
        .modifier(RecapCanvasEnvironment())
    }

    private func section(
        _ title: String,
        _ palette: RecapPalette,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            Text(verbatim: title)
                .font(.system(size: 46, weight: .heavy, design: .rounded))
                .padding(.horizontal, 8)
            content()
        }
    }

    private func tiles(_ palette: RecapPalette) -> some View {
        HStack(spacing: Self.gap) {
            ForEach(card.tiles, id: \.kind) { metric in
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: Self.symbol(for: metric.kind))
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 76, height: 76)
                        .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    // Shrinking text needs a fixed height, or the exported
                    // image is taller than what is drawn in it.
                    tileValue(metric)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(height: 80)
                        .padding(.top, 20)
                    Text(verbatim: RecapText.label(for: metric.kind))
                        .font(.system(size: 32))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(height: 40)
                        .padding(.top, 8)
                }
                .padding(.horizontal, 28)
                .padding(.top, 30)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
            }
        }
    }

    private func tileValue(_ metric: RecapMetric) -> Text {
        guard case .count(let count) = metric.value, metric.kind != .recordDays, metric.kind != .entries else {
            return Text(verbatim: RecapText.value(for: metric))
                .font(.system(size: 54, weight: .heavy, design: .rounded))
        }
        let number = Text(verbatim: count.formatted(.number.locale(L10n.locale)))
            .font(.system(size: 66, weight: .heavy, design: .rounded))
        let unit = Text(verbatim: RecapText.tileUnit)
            .font(.system(size: 32, weight: .bold))
        return RecapText.tileUnit.isEmpty ? number : number + Text(verbatim: " ").font(.system(size: 20)) + unit
    }

    private func weightCard(_ weight: RecapWeightSection, _ palette: RecapPalette) -> some View {
        let headline = RecapText.weightHeadline(for: weight)
        // Leaves room for the widest gain chip.
        let headlineSize = min(72, 72 * 600 / RecapTitleLayout.width(of: headline, size: 72))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 22) {
                Text(verbatim: headline)
                    .font(.system(size: headlineSize, weight: .heavy, design: .rounded))
                    .fixedSize()
                if let chip = RecapText.weightGainChip(for: weight) {
                    Text(verbatim: chip)
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(palette.accentDeep)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 8)
                        .background(palette.accentSoft, in: Capsule())
                        .fixedSize()
                }
            }
            .lineLimit(1)
            .frame(height: 80)
            Text(verbatim: RecapText.weighCount(weight.points.count))
                .font(.system(size: 32))
                .foregroundStyle(palette.secondaryInk)
                .padding(.top, 10)
            RecapWeightChart(points: weight.points, palette: palette)
                .frame(height: 300)
                .padding(.top, 26)
        }
        .padding(.horizontal, 44)
        .padding(.top, 44)
        .padding(.bottom, 36)
        .frame(width: Self.contentWidth, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
    }

    /// Four photos form a square grid. An odd photo gets a full-width row so
    /// the layout never leaves a hole.
    private var photoGrid: some View {
        let half = (Self.contentWidth - Self.gap) / 2
        let hasWideLead = grid.count % 2 == 1
        let rest = Array(grid.dropFirst(hasWideLead ? 1 : 0))
        return VStack(spacing: Self.gap) {
            if hasWideLead, let lead = grid.first {
                photoTile(lead, width: Self.contentWidth, height: grid.count == 1 ? Self.contentWidth : half * 1.3)
            }
            ForEach(Array(stride(from: 0, to: rest.count, by: 2)), id: \.self) { index in
                HStack(spacing: Self.gap) {
                    ForEach(rest[index ..< min(index + 2, rest.count)]) { photo in
                        photoTile(photo, width: half, height: half)
                    }
                }
            }
        }
    }

    private func photoTile(_ photo: RecapPhotos.GridPhoto, width: CGFloat, height: CGFloat) -> some View {
        Image(uiImage: photo.image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                Text(verbatim: RecapText.month(photo.month))
                    .font(.system(size: 31, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.08, green: 0.12, blue: 0.11).opacity(0.62), in: Capsule())
                    .padding(22)
            }
    }

    private static func symbol(for kind: RecapMetricKind) -> String {
        switch kind {
        case .vaccine: RecordKind.vaccine.symbol
        case .deworming: RecordKind.internalDeworming.symbol
        case .grooming: RecordKind.bathGrooming.symbol
        case .vetVisit: "cross.fill"
        case .molting: RecordKind.molting.symbol
        case .birdBath: RecordKind.birdBath.symbol
        case .recordDays: "calendar"
        case .entries: "list.bullet.clipboard.fill"
        case .weight: "scalemass.fill"
        case .age: "birthday.cake.fill"
        }
    }
}

private struct RecapCanvasEnvironment: ViewModifier {
    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, .light)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.legibilityWeight, .regular)
            .environment(\.layoutDirection, .leftToRight)
    }
}

private struct RecapBrand: View {
    let iconSize: CGFloat
    let fontSize: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: iconSize - 4))
            Text(verbatim: L10n.string("爪记 Zoji"))
                .font(.system(size: fontSize, weight: .bold))
        }
        .fixedSize()
    }
}

/// The postmark, the one decorative element of the design.
private struct RecapStamp: View {
    static let diameter: CGFloat = 232

    let palette: RecapPalette

    /// Geometry comes from the 220-unit design artwork.
    private static let scale = diameter / 220
    private static let textRadius: CGFloat = 78
    private static let startAngle = -132.0
    private static let sweep = 258.0

    var body: some View {
        ZStack {
            Circle().fill(palette.surface).padding(2)
            Circle().strokeBorder(palette.accent, lineWidth: 3).padding(9.5)
            Circle()
                .stroke(palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 7]))
                .padding(48)
            Image(systemName: "pawprint.fill")
                .font(.system(size: 62))
                .foregroundStyle(palette.accent)
            ForEach(Self.glyphs(), id: \.offset) { glyph in
                Text(verbatim: glyph.text)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(palette.accentDeep)
                    .fixedSize()
                    .offset(y: -(Self.textRadius + 8))
                    .rotationEffect(.degrees(glyph.degrees))
            }
        }
        .frame(width: 220, height: 220)
        .scaleEffect(Self.scale)
        .frame(width: Self.diameter, height: Self.diameter)
        .accessibilityHidden(true)
    }

    /// Spreads the characters over the arc in proportion to their widths.
    private static func glyphs() -> [(offset: Int, text: String, degrees: Double)] {
        let characters = L10n.string("recap.stamp").map(String.init)
        let widths = characters.map { Double(RecapTitleLayout.width(of: $0, size: 22)) }
        let circumferenceDegrees = 360 / (2 * Double.pi * Double(textRadius))
        let gaps = Double(max(characters.count - 1, 1))
        let gap = max(0, sweep / circumferenceDegrees - widths.reduce(0, +)) / gaps
        var position = 0.0
        return characters.enumerated().map { index, text in
            let center = position + widths[index] / 2
            position += widths[index] + gap
            return (index, text, startAngle + center * circumferenceDegrees)
        }
    }
}

private struct RecapWeightChart: View {
    let points: [RecapWeightPoint]
    let palette: RecapPalette

    private struct AxisLabel: Identifiable {
        let id: Int
        let month: Int
        let x: CGFloat
    }

    var body: some View {
        GeometryReader { proxy in
            let plotHeight = proxy.size.height - 50
            let positions = positions(in: CGSize(width: proxy.size.width, height: plotHeight))
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addLines(positions)
                    path.addLine(to: CGPoint(x: positions.last?.x ?? 0, y: plotHeight))
                    path.addLine(to: CGPoint(x: positions.first?.x ?? 0, y: plotHeight))
                    path.closeSubpath()
                }
                .fill(LinearGradient(
                    colors: [palette.accent.opacity(0.24), palette.accent.opacity(0.02)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                Path { $0.addLines(positions) }
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                ForEach(positions.indices, id: \.self) { index in
                    if showsMarker(at: index) {
                        let radius: CGFloat = isEnd(index) ? 11 : 7
                        Circle()
                            .fill(palette.surface)
                            .stroke(palette.accent, lineWidth: 5)
                            .frame(width: radius * 2, height: radius * 2)
                            .position(positions[index])
                    }
                }
                ForEach(axisLabels(for: positions)) { label in
                    Text(verbatim: RecapText.month(label.month))
                        .font(.system(size: 31))
                        .foregroundStyle(palette.secondaryInk)
                        .fixedSize()
                        .position(x: min(max(label.x, 36), proxy.size.width - 36), y: plotHeight + 30)
                }
            }
        }
    }

    private func isEnd(_ index: Int) -> Bool {
        index == 0 || index == points.count - 1
    }

    /// Weekly weighers would turn the line into a string of beads.
    private func showsMarker(at index: Int) -> Bool {
        isEnd(index) || points.count <= 14
    }

    private func positions(in size: CGSize) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return [] }
        let weights = points.map(\.kilograms)
        let low = weights.min() ?? 0
        let range = (weights.max() ?? 0) - low
        let duration = last.date.timeIntervalSince(first.date)
        return points.enumerated().map { index, point in
            let progress = duration > 0
                ? point.date.timeIntervalSince(first.date) / duration
                : Double(index) / Double(max(points.count - 1, 1))
            // A flat year is drawn across the middle.
            let level = range > 0 ? (point.kilograms - low) / range : 0.5
            return CGPoint(
                x: 20 + CGFloat(progress) * (size.width - 40),
                y: size.height - 60 - CGFloat(level) * (size.height - 100)
            )
        }
    }

    /// First and last month, plus up to two in between where they fit.
    private func axisLabels(for positions: [CGPoint]) -> [AxisLabel] {
        let calendar = Calendar.recap()
        let labels = zip(points, positions).enumerated().map { index, pair in
            AxisLabel(id: index, month: calendar.component(.month, from: pair.0.date), x: pair.1.x)
        }
        guard let first = labels.first, let last = labels.last else { return [] }
        guard first.month != last.month else { return [first] }
        var result = [first]
        let spacing = (last.x - first.x) / 4.5
        for label in labels.dropFirst().dropLast()
        where label.month != result[result.count - 1].month && label.month != last.month
            && label.x - result[result.count - 1].x >= spacing && last.x - label.x >= spacing {
            result.append(label)
        }
        return result + [last]
    }
}

/// Exports the recap views. Runs on the main actor because `ImageRenderer`
/// requires it; nothing here touches the network or the disk.
@MainActor
enum RecapRenderer {
    static func cover(
        card: RecapCard,
        photo: RecapCoverPhoto?,
        fallbackSymbol: String,
        theme: AppColorTheme
    ) -> UIImage? {
        render(RecapCoverView(card: card, photo: photo, fallbackSymbol: fallbackSymbol, theme: theme))
    }

    static func fullRecap(
        card: RecapCard,
        photos: RecapPhotos,
        cover: RecapCoverPhoto?,
        fallbackSymbol: String,
        theme: AppColorTheme
    ) -> UIImage? {
        render(RecapFullView(
            card: card,
            photo: cover,
            grid: photos.grid,
            fallbackSymbol: fallbackSymbol,
            theme: theme
        ))
    }

    private static func render(_ view: some View) -> UIImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.uiImage
    }
}
