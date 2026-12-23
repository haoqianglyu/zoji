import ImageIO
import SwiftUI
import UIKit

/// The picture filling the upper part of the cover.
struct RecapCoverPhoto: Sendable {
    let image: UIImage
    /// The app's own portraits are cropped at the bottom only, so ears and
    /// crests stay whole. Photos are cropped around their center.
    var isBuiltInAvatar = false
}

/// Photos resolved for one pet's recap.
struct RecapPhotos: Sendable {
    struct GridPhoto: Identifiable, Sendable {
        let id: UUID
        let month: Int
        let image: UIImage
    }

    var cover: RecapCoverPhoto?
    var grid: [GridPhoto] = []
}

enum RecapPhotoLoader {
    /// Shorter side, in pixels, needed to fill the cover without upscaling.
    private static let coverSide: CGFloat = 1_080
    private static let gridSide: CGFloat = 960
    private static let thumbnailSide: CGFloat = 240
    /// Stop looking after this many unreadable or not-yet-downloaded images.
    private static let maximumCoverAttempts = 3
    private static let maximumGridFailures = 8

    @MainActor
    static func thumbnail(for selection: SelectedPet, summary: RecapSummary, store: AppStore) async -> RecapCoverPhoto? {
        let source = Source(selection: selection, store: store)
        return await resolveCover(from: source, summary: summary, side: thumbnailSide).photo
    }

    /// - Parameter hasCustomCover: when the owner picked their own cover, no
    ///   life photo is used up by it and all of them may appear in the grid.
    @MainActor
    static func photos(
        for selection: SelectedPet,
        summary: RecapSummary,
        hasCustomCover: Bool,
        store: AppStore
    ) async -> RecapPhotos {
        let source = Source(selection: selection, store: store)
        let cover = await resolveCover(from: source, summary: summary, side: coverSide)
        var result = RecapPhotos(cover: cover.photo)
        guard !summary.isMemorial else { return result }

        // Re-plan whenever an image cannot be read so another takes its place.
        var candidates = summary.photos
        var loaded: [UUID: UIImage] = [:]
        var failures = 0
        while !Task.isCancelled {
            if failures == maximumGridFailures {
                candidates.removeAll { loaded[$0.attachmentID] == nil }
            }
            let plan = RecapPhotoPlan.grid(
                from: candidates,
                excluding: hasCustomCover ? nil : cover.attachmentID
            )
            guard let next = plan.first(where: { loaded[$0.attachmentID] == nil }) else {
                result.grid = plan.compactMap { photo in
                    loaded[photo.attachmentID].map {
                        .init(id: photo.attachmentID, month: photo.month, image: $0)
                    }
                }
                break
            }
            if let image = await source.image(for: next, shorterSide: gridSide) {
                loaded[next.attachmentID] = image
            } else {
                candidates.removeAll { $0.attachmentID == next.attachmentID }
                failures += 1
            }
        }
        return result
    }

    @MainActor
    private static func resolveCover(
        from source: Source,
        summary: RecapSummary,
        side: CGFloat
    ) async -> (photo: RecapCoverPhoto?, attachmentID: UUID?) {
        let candidates = RecapPhotoPlan.coverCandidates(from: summary.photos)
        for photo in candidates.prefix(maximumCoverAttempts) {
            if let image = await source.image(for: photo, shorterSide: side) {
                return (RecapCoverPhoto(image: image), photo.attachmentID)
            }
        }
        let pet = source.selection.pet
        if let data = pet.avatarData, let image = await decode(data, shorterSide: side) {
            return (RecapCoverPhoto(image: image), nil)
        }
        let builtIn = PetAvatarPreset.find(pet.avatarPresetID).flatMap { UIImage(named: $0.assetName) }
        return (builtIn.map { RecapCoverPhoto(image: $0, isBuiltInAvatar: true) }, nil)
    }

    /// Reads image data for one load. The in-memory records are kept light, so
    /// the data comes from the local store the same way the record detail
    /// screen gets it, once per record.
    @MainActor
    private final class Source {
        let selection: SelectedPet
        private let store: AppStore
        private var lastRecord: HealthRecord?

        init(selection: SelectedPet, store: AppStore) {
            self.selection = selection
            self.store = store
        }

        func image(for photo: RecapPhotoReference, shorterSide: CGFloat) async -> UIImage? {
            if lastRecord?.id != photo.recordID {
                lastRecord = selection.isShared
                    ? selection.records.first { $0.id == photo.recordID }
                    : try? await store.healthRecordWithAttachments(id: photo.recordID)
            }
            guard let data = lastRecord?.attachments.first(where: { $0.id == photo.attachmentID })?.data,
                  !data.isEmpty else { return nil }
            return await decode(data, shorterSide: shorterSide)
        }
    }

    /// Decodes away from the main thread, applying EXIF orientation and scaling
    /// down so that the shorter side still covers `shorterSide`.
    nonisolated static func decode(_ data: Data, shorterSide: CGFloat = coverSide) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
                  let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
                  width > 0, height > 0 else { return nil }
            // Bounded so a panorama cannot ask for an enormous bitmap.
            let longest = min(max(width, height) / min(width, height) * shorterSide, 4_096)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: longest.rounded(.up)
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                .map { UIImage(cgImage: $0) }
        }.value
    }
}
