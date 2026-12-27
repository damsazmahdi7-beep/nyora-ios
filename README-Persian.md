# Nyora Persian — فارسی

A GPL-licensed extension of [Nyora iOS](https://github.com/Nyora-Manga/nyora-ios), with Persian manga translation overlays. Based on upstream main at d3652bb22bf3ede8f5e50dc51f35fa8729f8f8d4. The original app, readers, sources and upstream license are retained.

## ساخت IPA

1. On GitHub, open **Actions** and enable workflows for this fork if prompted.
2. Choose **Build Nyora Persian IPA** → **Run workflow** → branch **main**.
3. After the run succeeds, download the artifact `Nyora-Persian-...` and unzip it to obtain the unsigned IPA.
4. Sign and install it using your own iOS sideloading workflow. The upstream bundle identifier is unchanged; a signer may replace the original installation. Optional AniList authentication needs the upstream `NYORA_ANILIST_CLIENT_SECRET` Actions secret; translation does not need this secret.

## استفاده

- Settings → Translation → Translate to → **فارسی (Persian)**.
- Choose **Google (free)** for no-key online translation, or **Custom (API key)** for direct OpenAI-compatible AI translation. Enter endpoint, model and key in the app; the key stays in iOS Keychain.
- Set source language to Auto-detect or the actual source, especially Japanese for vertical manga or English for scanlations.
- Tap the translation bubble icon inside the reader to switch between original text and overlay.
- For a custom API, Conversational Persian controls phrasing. A manual name glossary (one `source=فارسی` per line) overrides learned names. Learned character spellings and recent dialogue are scoped by series and API configuration. AI results are probabilistic and context can vary if reading out of order.
- Saved translation overlays and context persist locally when enabled. Cache is bounded (128 MB for page translations, 8 MB for contextual data). Clear via Translation settings. Offline reuse requires an already saved translation and available page bitmap. Prefetch is opt-in because it may use paid API quota.
- Google uses its unofficial online endpoint and may rate-limit/fail. It does not use the AI-only conversational setting or learned glossary. Persian Apple Intelligence requests fall back to Google; its on-device refine option is bypassed for Persian.
- Text is rendered with bundled SIL OFL Vazirmatn, Unicode bidi and adaptive font sizing. Failed/unchanged results and boxes too small for the result keep the source visible. The overlay uses geometric OCR grouping and sampled backgrounds; it is not image inpainting and cannot guarantee perfect results on complex art or handwriting.

## Verification

Swift Testing cases cover the language mapping, Persian normalization, glossary, and basic OCR grouping in `AidokuTests/PersianTranslationTests.swift`. Build and run these using Xcode. The Persian changes have not yet been compiled on an iOS SDK or tested on physical hardware.
