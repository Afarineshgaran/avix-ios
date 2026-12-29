# Avix (آویکس) — Agent Context

**Avix (آویکس)** is an offline-first Persian voice typing suite owned by `ohid.app`, powered by `dkaraush/tinyasr` (Rust C API, INT4 Zipformer/Zapformer, ~34.2 MiB Persian model `fa.tzf.gz`).

## Cross-Platform Brand & Identifier Standard
- Brand Name: **Avix** (`آویکس`)
- Domain: `ohid.app`
- Base Reverse-Domain ID: `app.ohid.avix`
  - **iOS Main App:** `app.ohid.avix`
  - **iOS Keyboard Extension:** `app.ohid.avix.keyboard`
  - **iOS App Group:** `group.app.ohid.avix`
  - **URL Scheme:** `avix://dictate`
  - **Future Android App:** `app.ohid.avix`
  - **Future macOS App:** `app.ohid.avix.mac`
  - **Future Windows App:** `app.ohid.avix.desktop`
  - **Future Browser Extension:** `avix-extension` (WASM)

## Critical iOS Architecture Rules (DO NOT VIOLATE)
1. **Never link or load `TinyASR.xcframework` inside `AvixKeyboard`.** iOS keyboard extensions have a ~30–60 MB Jetsam RAM cap and no direct microphone access.
2. **All microphone capture (`AVAudioEngine`, 16 kHz mono Float32) and `tinyasr` inference MUST run inside `AvixApp`.**
3. **Keep 0.7s leading silence** before recorded speech in `TinyASREngine.swift` so the first word is not dropped.
4. **Lock language explicitly to Persian (`fa`)** and use second-pass full-context decoding (`beam=4`) after stop for higher accuracy.
5. Pass text between `AvixApp` and `AvixKeyboard` via `SharedConstants` (App Group `group.app.ohid.avix`).

## Next Steps for Agent (Antigravity + Gemini Helium)
- Step 1: Run `./scripts/build_ios.sh` (with `tinyasr` cloned beside this folder) to generate `Frameworks/TinyASR.xcframework`. Fix any build/header/modulemap issues.
- Step 2: Inspect `Frameworks/headers/tinyasr.h` and wire the real C API calls inside `AvixApp/TinyASREngine.swift`.
- Step 3: Bundle or download the Persian model (`fa.tzf.gz`) into `AvixApp` only.
- Step 4: Verify RAM usage of `AvixKeyboard` on a physical iPhone (target <15 MB).
- Step 5: Polish UX (history view, custom Persian dictionary, smooth handoff back from `AvixApp` to host app).
