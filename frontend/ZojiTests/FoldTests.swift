import SwiftUI
import XCTest
@testable import Zoji

/// Opens and closes a foldable's worth of space around the real pages.
///
/// The simulator cannot be unfolded from a test, so the pages run in a window
/// of the inner display's size and size class. Pictures are left in the
/// temporary folder `zoji-fold`. Fictional data only.
@MainActor
final class FoldTests: XCTestCase {
    private static let inner = CGSize(width: 951, height: 669)
    private static let innerUpright = CGSize(width: 669, height: 951)
    private static let outer = CGSize(width: 466, height: 678)

    private let cat = Pet(
        id: UUID(), name: "年糕", species: .cat, breed: "橘猫", avatarPresetID: "cat-orange-tabby", weightKilograms: 4.6,
        weightEntries: (0 ..< 6).map {
            WeightEntry(measuredAt: Date().addingTimeInterval(Double($0 - 6) * 30 * 86_400), kilograms: 4 + Double($0) * 0.12)
        }
    )
    private let bird = Pet(
        id: UUID(), name: "啾啾", species: .bird, breed: "虎皮鹦鹉", avatarPresetID: "bird-budgie-green", weightKilograms: 0.036
    )

    func testFoldingKeepsEverythingInPlace() async throws {
        let device = try makeDevice()
        await device.resize(to: Self.inner, isWide: true)
        try device.picture("today-open")

        // Another pet, another page, half a log and a scrolled list.
        device.store.select(device.pet(bird), using: device.family)
        device.store.select(device.pet(cat), using: device.family)
        device.navigation.openRecords(.timeline)
        await device.settle()
        try device.picture("records-open")
        let list = try XCTUnwrap(device.leadingScrollView())
        list.setContentOffset(CGPoint(x: 0, y: 420), animated: false)
        await device.settle()
        let form = QuickLogForm(pet: device.pet(cat), kind: .record(.medicalVisit))
        form.title = "复查"
        form.notes = "写到一半"
        device.navigation.quickLog = form
        await device.settle(seconds: 1.2)
        try device.picture("log-open")

        await device.resize(to: Self.outer, isWide: false)
        try device.picture("log-closed")
        XCTAssertTrue(device.navigation.quickLog === form)
        XCTAssertEqual(form.notes, "写到一半")
        XCTAssertEqual(device.navigation.tab, .records)
        XCTAssertEqual(device.store.selectedPetID, cat.id)
        device.navigation.quickLog = nil
        await device.settle(seconds: 1)
        try device.picture("records-closed")
        XCTAssertTrue(device.leadingScrollView() === list, "The list was rebuilt")
        XCTAssertGreaterThan(list.contentOffset.y, 200)

        await device.resize(to: Self.innerUpright, isWide: true)
        try device.picture("records-open-upright")
        XCTAssertTrue(device.leadingScrollView() === list, "The list was rebuilt")
        XCTAssertGreaterThan(list.contentOffset.y, 200)
        device.navigation.tab = .today
        await device.settle()
        try device.picture("today-open-upright")
        device.close()
    }

    // MARK: A window that can be folded

    @MainActor private final class Device {
        let store: AppStore
        let family: FamilySharingStore
        let navigation = AppNavigation()
        private let window: UIWindow
        private let frame = UIViewController()
        private var page: UIViewController!

        init(scene: UIWindowScene, store: AppStore, family: FamilySharingStore) {
            self.store = store
            self.family = family
            window = UIWindow(windowScene: scene)
            page = UIHostingController(rootView: RootTabView()
                .environment(store).environment(family).environment(navigation)
                .environment(\.locale, L10n.locale).environment(\.appColorTheme, .mint)
                .tint(AppColorTheme.mint.accent))
            frame.addChild(page)
            frame.view.addSubview(page.view)
            page.didMove(toParent: frame)
            window.rootViewController = frame
            window.isHidden = false
        }

        func pet(_ pet: Pet) -> SelectedPet {
            store.selectablePets(using: family).first { $0.pet.id == pet.id }!
        }

        func resize(to size: CGSize, isWide: Bool) async {
            window.traitOverrides.horizontalSizeClass = isWide ? .regular : .compact
            window.traitOverrides.userInterfaceStyle = .light
            window.frame = CGRect(origin: .zero, size: size)
            page.view.frame = CGRect(origin: .zero, size: size)
            await settle(seconds: 1)
        }

        func settle(seconds: Double = 0.6) async {
            window.layoutIfNeeded()
            try? await Task.sleep(for: .seconds(seconds))
        }

        /// The leftmost tall scroll view that is on screen.
        func leadingScrollView() -> UIScrollView? {
            var found: [UIScrollView] = []
            func visit(_ view: UIView) {
                guard !view.isHidden, view.window != nil else { return }
                if let scroll = view as? UIScrollView, scroll.bounds.height > 300, scroll.bounds.width > 200,
                   scroll.contentSize.height > scroll.bounds.height { found.append(scroll) }
                view.subviews.forEach(visit)
            }
            visit(page.view)
            return found.min { $0.convert(CGPoint.zero, to: nil).x < $1.convert(CGPoint.zero, to: nil).x }
        }

        func picture(_ name: String) throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("zoji-fold")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let url = folder.appendingPathComponent("\(name).png")
            try image.pngData()?.write(to: url)
            print("fold picture:", url.path)
        }

        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    private func makeDevice() throws -> Device {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let kinds: [RecordKind] = [.bathGrooming, .externalDeworming, .medicalVisit, .vaccine]
        let records = (0 ..< 40).map { index in
            HealthRecord(
                id: UUID(), petID: cat.id, kind: kinds[index % 4], title: kinds[index % 4].displayName,
                occurredAt: Date().addingTimeInterval(-Double(index) * 6 * 86_400),
                costCents: index % 3 == 0 ? 12_000 : nil, currencyCode: "CNY"
            )
        }
        let reminders = [(cat, RecordKind.externalDeworming, 0), (bird, .feeding, 0), (bird, .waterChange, 0), (cat, .vaccine, 4)]
            .map { pet, kind, day in
                ReminderItem(
                    id: UUID(), petID: pet.id, title: kind.displayName, kind: kind,
                    dueAt: Date().addingTimeInterval(Double(day) * 86_400), scheduleType: .intervalDays, intervalValue: 30
                )
            }
        let store = AppStore(
            selectedPetID: cat.id, pets: [cat, bird], reminders: reminders, records: records, hospitals: []
        )
        return Device(scene: scene, store: store, family: FamilySharingStore(restoredSharedPets: []))
    }
}
