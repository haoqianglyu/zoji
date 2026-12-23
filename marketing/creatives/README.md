# App Store creative assets

Editable, repeatable brand artwork for Zoji's product-page header and search
results. These are optional creative assets, separate from standard screenshots.
The composition and capture checklist are in [DESIGN.md](DESIGN.md).

## Capture

Use a dedicated iPhone 17 Pro Max simulator (1320 × 2868) with no personal Apple
Account. Build the Debug app with the `DEBUG` compilation condition and install
it. Then:

```sh
scripts/capture_zoji_creative_assets.sh <UDID> 2026-10-20
```

The launch flags enable an isolated, in-memory fixture. Creative scenes use dog,
cat, bird order, fictional profiles, and fully localized text. Changing the
selected pet doesn't change the order. No production data is read or modified.

## Render

```sh
python3 marketing/creatives/make_assets.py --date 2026-10-20
```

Requires the local Google Chrome installation. It renders local HTML into PNG;
no remote resources, fonts, or image services are used.

Output: `marketing/screenshots/2026-10-20/creative/` (Git-ignored).

- `zh-Hans/zoji-header-zh-Hans.png`, `en/zoji-header-en.png`: 3840 × 1646.
- `zh-Hans/zoji-search-zh-Hans.png`, `en/zoji-search-en.png`: 3840 × 2560.
- `upload/`: the same four final PNGs, with unique locale-specific names, for the file picker.
- `review.html` / `review.png`: bilingual contact sheet.
- `manifest.json`: dimensions, opacity and source/output checksums.
- `zoji-app-store-creative-assets.zip`: only the four uploadable PNGs and manifest.
- `<locale>/raw/`: immutable actual app captures, not upload artwork.

The existing Apple product bezel is reused without modification. Shipped Zoji
avatars and the app icon retain the established visual identity. Device UIs
are real screenshots, with 9:41, full signal/Wi-Fi and 100% battery.

## Store review

Upload the four final PNGs to App Store Connect's Asset Library as creative
assets. They may be submitted independently without cancelling the 1.0.3 app
review. Once approved, assign the correct locale and placement, check Apple's
Preview on iPhone/iPad, and publish the placement. Do not upload `raw/`, the
contact sheet, or HTML sources.
