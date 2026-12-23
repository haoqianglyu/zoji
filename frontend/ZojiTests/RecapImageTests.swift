import UIKit
import XCTest
@testable import Zoji

@MainActor
final class RecapImageTests: XCTestCase {
    func testCoverHasTheSameSizeInEveryThemeAndAppearance() throws {
        let card = makeCard(name: "测试宠物")
        for theme in AppColorTheme.allCases {
            var bottoms: [UIColor] = []
            for style in [UIUserInterfaceStyle.light, .dark] {
                var image: UIImage?
                UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                    image = RecapRenderer.cover(card: card, photo: nil, fallbackSymbol: "cat.fill", theme: theme)
                }
                let cover = try XCTUnwrap(image)
                XCTAssertEqual(cover.size, CGSize(width: 1_080, height: 1_440))
                XCTAssertEqual(cover.scale, 1)
                bottoms.append(try pixel(in: cover, x: 1_070, y: 1_430))
            }
            XCTAssertEqual(bottoms[0], bottoms[1], "\(theme) changes in dark mode")
            XCTAssertLessThan(luminance(bottoms[0]), 0.2, "\(theme) panel is missing")
        }
    }

    func testWhiteTextIsReadableOnEveryTheme() {
        for theme in AppColorTheme.allCases {
            let palette = RecapPalette(theme: theme)
            for color in [palette.panelStart, palette.panelEnd] {
                XCTAssertGreaterThanOrEqual(1.05 / (luminance(color) + 0.05), 4.5, "\(theme)")
            }
        }
    }

    func testLongNamesKeepTheYearAndFitTwoLines() {
        XCTAssertEqual(RecapTitleLayout(petName: "年糕").fontSize, RecapTitleLayout.fullSize)
        for name in [
            "年糕", "一只名字特别特别长的猫", String(repeating: "长", count: 30),
            String(repeating: "W", count: 30), "Sir Reginald Fluffington III"
        ] {
            let layout = RecapTitleLayout(petName: name)
            XCTAssertTrue(layout.text.contains("2026"), name)
            XCTAssertGreaterThanOrEqual(layout.fontSize, RecapTitleLayout.minimumSize)
            let font = RecapTitleLayout.font(size: layout.fontSize)
            let height = (layout.text as NSString).boundingRect(
                with: CGSize(width: RecapTitleLayout.maximumWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
            ).height
            XCTAssertEqual(Int((height / font.lineHeight).rounded()), layout.lineCount, name)
        }
    }

    func testExtremePhotosAreDecodedAndCropped() async throws {
        for size in [CGSize(width: 4_000, height: 200), CGSize(width: 200, height: 4_000), CGSize(width: 40, height: 40)] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) {
                UIColor.systemTeal.setFill()
                $0.fill(CGRect(origin: .zero, size: size))
            }
            let decoded = await RecapPhotoLoader.decode(data)
            let photo = try XCTUnwrap(decoded)
            XCTAssertLessThanOrEqual(max(photo.size.width, photo.size.height), 4_096)
            let cover = try XCTUnwrap(RecapRenderer.cover(
                card: makeCard(name: "测试"), photo: RecapCoverPhoto(image: photo), fallbackSymbol: "cat.fill", theme: .mint
            ))
            XCTAssertEqual(cover.size, CGSize(width: 1_080, height: 1_440))
            // The photo reaches every corner of its area.
            for point in [CGPoint(x: 2, y: 2), CGPoint(x: 1_077, y: 2), CGPoint(x: 540, y: 400)] {
                var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
                try pixel(in: cover, x: Int(point.x), y: Int(point.y)).getRed(&red, green: &green, blue: &blue, alpha: nil)
                XCTAssertLessThan(red, 0.4, "\(size) \(point)")
                XCTAssertGreaterThan(green, 0.6, "\(size) \(point)")
            }
        }
        let unreadable = await RecapPhotoLoader.decode(Data([0, 1, 2]))
        XCTAssertNil(unreadable)
    }

    func testBuiltInAvatarsKeepTheirTopEdge() throws {
        // Red only in the top 2%, which a centered crop would cut away.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image {
            UIColor.blue.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 512, height: 10))
        }
        for (isBuiltIn, expectsRed) in [(true, true), (false, false)] {
            let cover = try XCTUnwrap(RecapRenderer.cover(
                card: makeCard(name: "测试"),
                photo: RecapCoverPhoto(image: image, isBuiltInAvatar: isBuiltIn),
                fallbackSymbol: "cat.fill", theme: .mint
            ))
            var red: CGFloat = 0, blue: CGFloat = 0
            try pixel(in: cover, x: 540, y: 4).getRed(&red, green: nil, blue: &blue, alpha: nil)
            XCTAssertEqual(red > blue, expectsRed)
        }
    }

    func testEveryBuiltInAvatarReachesTheCover() async throws {
        XCTAssertEqual(PetAvatarPreset.all.count, 22)
        for preset in PetAvatarPreset.all {
            let pet = Pet(id: UUID(), name: "测试", species: preset.species, avatarPresetID: preset.id)
            let store = AppStore(selectedPetID: pet.id, pets: [pet], reminders: [], records: [], hospitals: [])
            let photos = await RecapPhotoLoader.photos(
                for: .local(pet: pet, records: [], reminders: []),
                summary: RecapSummary(pet: pet, records: []), hasCustomCover: false, store: store
            )
            XCTAssertEqual(photos.cover?.isBuiltInAvatar, true, preset.id)
        }
    }

    func testUnreadablePhotosAreReplacedByReadableOnes() async throws {
        let readable = try XCTUnwrap(
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { $0.fill(.infinite) }.pngData()
        )
        let pet = Pet(id: UUID(), name: "测试", species: .cat)
        func load(_ isReadable: [Bool], hasCustomCover: Bool = false) async -> RecapPhotos {
            let records = isReadable.enumerated().map { index, isReadable in
                HealthRecord(
                    id: UUID(), petID: pet.id, kind: .life, title: "测试",
                    occurredAt: Calendar.recap().date(
                        from: DateComponents(year: 2026, month: index % 12 + 1, day: index + 1, hour: 12)
                    )!,
                    attachments: [HealthRecordAttachment(data: isReadable ? readable : Data())]
                )
            }
            // Without a repository the store hands back its in-memory records.
            let store = AppStore(selectedPetID: pet.id, pets: [pet], reminders: [], records: records, hospitals: [])
            return await RecapPhotoLoader.photos(
                for: .local(pet: pet, records: records, reminders: []),
                summary: RecapSummary(pet: pet, records: records),
                hasCustomCover: hasCustomCover,
                store: store
            )
        }

        // Months 1, 4 and 6 are unreadable; the newest photo is the cover.
        let mixed = await load([false, true, true, false, true, false, true, true])
        XCTAssertNotNil(mixed.cover)
        XCTAssertEqual(mixed.grid.map(\.month), [2, 3, 5, 7])

        let swapped = await load([true, true], hasCustomCover: true)
        XCTAssertEqual(swapped.grid.count, 2)
        let automatic = await load([true, true])
        XCTAssertEqual(automatic.grid.count, 1)

        // Giving up keeps what was already read.
        let mostlyMissing = await load([true] + Array(repeating: false, count: 14) + [true])
        XCTAssertEqual(mostlyMissing.grid.map(\.month), [1, 4])
        let missing = await load(Array(repeating: false, count: 5))
        XCTAssertNil(missing.cover)
        XCTAssertTrue(missing.grid.isEmpty)
    }

    func testFullRecapRendersWithOneToFourPhotos() throws {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 50)).image { $0.fill(.infinite) }
        var heights: [CGFloat] = []
        for count in 0 ... 4 {
            let grid = (0 ..< count).map { RecapPhotos.GridPhoto(id: UUID(), month: $0 + 1, image: photo) }
            let image = try XCTUnwrap(RecapRenderer.fullRecap(
                card: makeCard(name: "测试"), photos: RecapPhotos(cover: nil, grid: grid), cover: nil,
                fallbackSymbol: "dog.fill", theme: .mint
            ))
            XCTAssertEqual(image.size.width, 1_080)
            // Black edges mean the layout and the exported size disagree.
            XCTAssertGreaterThan(luminance(try pixel(in: image, x: 540, y: 1)), 0.2)
            XCTAssertGreaterThan(luminance(try pixel(in: image, x: 540, y: Int(image.size.height) - 2)), 0.7)
            heights.append(image.size.height)
        }
        XCTAssertGreaterThan(heights[4], heights[0] + 900)
        XCTAssertEqual(heights[4], 3_941, accuracy: 80)
    }

    private func makeCard(name: String) -> RecapCard {
        let id = UUID()
        let calendar = Calendar.recap()
        func date(_ month: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: 9, hour: 12))! }
        let kinds: [RecordKind] = [.vaccine, .internalDeworming, .bathGrooming, .medicalVisit]
        return RecapCard(summary: RecapSummary(
            pet: Pet(id: id, name: name, species: .cat, weightEntries: [1, 4, 8, 12].map {
                WeightEntry(measuredAt: date($0), kilograms: 4 + Double($0) * 0.05)
            }),
            records: kinds.map { HealthRecord(id: UUID(), petID: id, kind: $0, title: "测试", occurredAt: date(2)) }
        ))
    }

    private func pixel(in image: UIImage, x: Int, y: Int) throws -> UIColor {
        let cgImage = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(
            red: CGFloat(bytes[0]) / 255, green: CGFloat(bytes[1]) / 255, blue: CGFloat(bytes[2]) / 255, alpha: 1
        )
    }

    private func luminance(_ color: UIColor) -> CGFloat {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
