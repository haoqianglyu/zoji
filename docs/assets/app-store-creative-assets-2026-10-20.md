# App Store creative assets — 2026-10-20

Four localized static assets for Zoji. Pet order is dog, cat, bird, with the dog
as the primary visual. The header introduces the brand; search artwork uses
actual dog-profile, cat-reminder, and bird-profile screens.

## Local delivery

- Output and contact sheet: `marketing/screenshots/2026-10-20/creative/`.
- Upload-only files: `marketing/screenshots/2026-10-20/creative/upload/`.
- Editable compositor and design brief: `marketing/creatives/`.
- Reproducible capture: `scripts/capture_zoji_creative_assets.sh`.

| Asset | Language | Size | Apple asset ID |
| --- | --- | --- | --- |
| Header | English | 3840 × 1646 | `32400019-5727-8454-8022-25a6d67b14ec` |
| Header | Simplified Chinese | 3840 × 1646 | `b9400019-5727-8454-8005-777a08e94e55` |
| Search | English | 3840 × 2560 | `31000019-5727-8454-8038-3978b8720c93` |
| Search | Simplified Chinese | 3840 × 2560 | `ea400019-5727-8454-8018-56e3d4995a1f` |

## Validation

- Opaque RGB PNGs, exact placement dimensions, source and export checksums.
- Six actual app screenshots captured from a new, account-free simulator using
  the Debug-only, in-memory fictional fixture. No production data involved.
- Time 9:41, full cellular/Wi-Fi signal, battery 100%, no charging indicator.
- Local OCR verified all capture timestamps and the dog/cat/bird name order,
  and checked that no account verification dialog was present.
- Chinese and English full-resolution artwork and thumbnail contact sheet
  reviewed; full device frame and tab bar visible.
- Debug build succeeded. These fixture changes are excluded from Release.

## App Store Connect

- Four final PNGs uploaded and accepted as Product Page Header / Search Results.
- Four image assets submitted independently on 2026-10-20 at 15:39 (Asia/Shanghai).
- Verified status on 2026-10-21: Approved for all four assets.
- Submission ID: `de4e281a-fe81-40b9-b775-38b00e956531`.
- Review page: https://appstoreconnect.apple.com/apps/6802273364/distribution/reviewsubmissions/details/de4e281a-fe81-40b9-b775-38b00e956531
- App version 1.0.3 (10) verified Ready for Distribution on 2026-10-21.
- All four placements were assigned and published on 2026-10-21: Simplified Chinese Header, Simplified Chinese Search Results, English (U.S.) Header, and English (U.S.) Search Results.
- Each placement was verified as 1 of 1 asset after publishing, using its matching localized file.
- App Store Connect device previews were checked; the phone product-page header applies edge cropping and overlays its own navigation. Public storefront caches may take time to refresh.
