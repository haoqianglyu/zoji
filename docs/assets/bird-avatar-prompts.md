# Bird avatar generation prompts

Created with the built-in `image_gen` tool for Zoji. The existing British Shorthair and Shiba Inu assets were style references. The user-supplied parrot photograph was a color reference for the yellow-green lovebird only; it is not bundled with the app.

Final app assets are 512 × 512 JPEGs under `frontend/Zoji/Assets.xcassets/PetAvatars/`. Asset conversion uses `sips` with JPEG quality 88. Existing cat and dog assets are unchanged.

## Shared prompt

```text
Use case: stylized-concept. Asset type: one finished square preset pet avatar for Zoji iOS, matching the existing cat and dog avatar reference images as a cohesive family. Create a NEW bird portrait, NOT a collage and NOT editing the cat/dog themselves. Style: premium soft semi-realistic digital pet illustration, fine individual feather detail, rounded natural proportions, friendly glossy dark eyes, warm gentle studio light. Background: flat pastel mint green square edge-to-edge with a large pale cream circular disc centered behind the bird, exactly the visual system of the style references. Framing: a single bird head and upper chest centered, face large, full head/crown/crest within a circular-safe inset of about 8%, chest continues naturally toward the bottom; consistent scale with references and readable at 40 pixels. No text, typography, labels, borders, watermark, cage, ropes, perches, accessories, hands, or other animals. Output one square image, opaque background.
```

## 黄绿牡丹 — PetAvatarLovebirdYellowGreen

The full initial prompt consists of the shared prompt above followed by:

```text
Subject: a small yellow-green lovebird, orange forehead blending into rich golden-yellow face and chest, lime green shoulders/body, pale horn ivory hooked beak and round dark eyes. Face mostly forward with a very slight three-quarter angle. The third reference is a SUBJECT COLOR reference from the user's pet; retain its orange-yellow face and yellow-green feathers, exclude the entire cage and swing. The first two references are STYLE references only.
```

## 蓝白牡丹 — PetAvatarLovebirdBlueWhite

The full initial prompt consists of the shared prompt above followed by:

```text
Subject: a small blue-and-white lovebird, clean white face, soft powder sky-blue chest and turquoise-blue shoulders, pale ivory hooked beak and round dark eyes. A compact rounded head, facing nearly forward at slight three-quarter angle. First two images are STYLE references only.
```

## 绿虎皮 — PetAvatarBudgieGreen

The full initial prompt consists of the shared prompt above followed by:

```text
Subject: a classic small green budgerigar, bright yellow face, grass-green upper chest, subtle black scalloped crown and wing markings, small violet cheek patches and dark throat spots, natural small curved beak and blue cere. Almost front-facing. Retain recognizable realistic budgerigar anatomy, NOT a lovebird. First two images are STYLE references only.
```

## 蓝虎皮 — PetAvatarBudgieBlue

The full initial prompt consists of the shared prompt above followed by:

```text
Subject: a classic small sky-blue budgerigar, white face, sky-blue upper chest, black scalloped crown and wing markings, violet cheek patches and small dark throat spots, small pale curved beak and blue cere. Nearly front-facing. Recognizable budgerigar anatomy. First two images are STYLE references only.
```

## 灰玄凤 — PetAvatarCockatielGrey

The full initial prompt consists of the shared prompt above followed by:

```text
Subject: a classic grey cockatiel, yellow face, soft charcoal-grey upper chest and shoulders, two orange cheek patches, upright elegant yellow-grey crest fully in frame with generous top margin, natural small pale-grey hooked beak and dark eyes. Nearly front-facing with subtle three-quarter angle. Recognizable cockatiel anatomy. First two images are STYLE references only.
```

Final framing correction applied to the generated avatar:

```text
Edit this bird-avatar image only to correct framing for a circular app avatar. Keep the existing beautiful illustration style, species, feather colors, facial expression, mint-green square background and large cream background disc unchanged. IMPORTANT: fully reconstruct any crest feathers clipped by the top edge, and shrink and lower the whole bird enough that the TOPMOST crest tip is at 12% of image height (not at the top edge). Full head, crest and cheeks must remain inside an inset circle with 8% margin on all sides. The head without crest should still be large enough to read as a small app avatar. Let the chest extend to the bottom as before. Do not shrink the background disc or add extra circles. No text, no border, no watermark. Return one square final avatar.
```

## 黄化玄凤 — PetAvatarCockatielLutino

The full initial prompt consists of the shared prompt above followed by:

```text
Subject: a classic lutino cockatiel, pale butter-yellow upright crest, creamy ivory upper chest and shoulders, yellow face and two vivid orange cheek patches, natural pale horn hooked beak and warm dark reddish-brown eyes, cute but anatomically believable. Entire tall crest stays inside a circular-safe inset with generous top margin. Nearly front-facing at subtle three-quarter angle. First two images are STYLE references only.
```

Final framing correction applied to the generated avatar:

```text
Edit this bird-avatar image only to correct framing for a circular app avatar. Keep the existing beautiful illustration style, species, feather colors, facial expression, mint-green square background and large cream background disc unchanged. IMPORTANT: fully reconstruct any crest feathers clipped by the top edge, and shrink and lower the whole bird enough that the TOPMOST crest tip is at 12% of image height (not at the top edge). Full head, crest and cheeks must remain inside an inset circle with 8% margin on all sides. The head without crest should still be large enough to read as a small app avatar. Let the chest extend to the bottom as before. Do not shrink the background disc or add extra circles. No text, no border, no watermark. Return one square final avatar.
```
