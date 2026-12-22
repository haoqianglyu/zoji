import ImageIO
import SwiftUI
import UIKit

/// Photos resolved for one pet's recap.
struct RecapPhotos: Sendable {
    struct GridPhoto: Identifiable, Sendable {
        let id: UUID
        let month: Int
        let image: UIImage
    }

    var cover: UIImage?
    var grid: [GridPhoto] = []
}

enum RecapPhotoLoader {
    /// Shorter side, in pixels, needed to fill the cover without upscaling.
    private static let coverSide: CGFloat = 1_080
    private static let gridSide: CGFloat = 960
    /// Stop looking after this many unreadable or not-yet-downloaded images.
    private static let maximumCoverAttempts = 3

    @MainActor
    static func cover(for selection: SelectedPet, summary: RecapSummary, store: AppStore) async -> UIImage? {
        await resolveCover(for: selection, summary: summary, store: store).image
    }

    @MainActor
    static func photos(for selection: SelectedPet, summary: RecapSummary, store: AppStore) async -> RecapPhotos {
        let cover = await resolveCover(for: selection, summary: summary, store: store)
        var result = RecapPhotos(cover: cover.image)
        guard !summary.isMemorial else { return result }
        for photo in RecapPhotoPlan.grid(from: summary.photos, excluding: cover.attachmentID) {
            guard !Task.isCancelled else { break }
            if let image = await image(for: photo, in: selection, side: gridSide, store: store) {
                result.grid.append(.init(id: photo.attachmentID, month: photo.month, image: image))
            }
        }
        return result
    }

    @MainActor
    private static func resolveCover(
        for selection: SelectedPet,
        summary: RecapSummary,
        store: AppStore
    ) async -> (image: UIImage?, attachmentID: UUID?) {
        let candidates = RecapPhotoPlan.coverCandidates(from: summary.photos)
        for photo in candidates.prefix(maximumCoverAttempts) {
            if let image = await image(for: photo, in: selection, side: coverSide, store: store) {
                return (image, photo.attachmentID)
            }
        }
        if let data = selection.pet.avatarData, let image = await decode(data, shorterSide: coverSide) {
            return (image, nil)
        }
        return (PetAvatarPreset.find(selection.pet.avatarPresetID).flatMap { UIImage(named: $0.assetName) }, nil)
    }

    /// The in-memory records are kept light, so image data is read back from
    /// the local store the same way the record detail screen does it.
    @MainActor
    private static func image(
        for photo: RecapPhotoReference,
        in selection: SelectedPet,
        side: CGFloat,
        store: AppStore
    ) async -> UIImage? {
        let record = selection.isShared
            ? selection.records.first { $0.id == photo.recordID }
            : try? await store.healthRecordWithAttachments(id: photo.recordID)
        guard let data = record?.attachments.first(where: { $0.id == photo.attachmentID })?.data,
              !data.isEmpty else { return nil }
        return await decode(data, shorterSide: side)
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
