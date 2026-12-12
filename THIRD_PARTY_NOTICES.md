# Third-Party Open-Source Notices

Theaver incorporates the following open-source components for on-device speech
recognition and audio decoding:

---

## 1. tinyasr (On-Device Speech Recognition Engine & Models)
- **Repository:** https://github.com/dkaraush/tinyasr
- **Pinned commit:** `70ba462fabf7683f1da0252f8223a94396aca4f6`
- **Vendored source:** `native/theaver_asr/vendor/tinyasr/`
- **Code license:** GNU General Public License v3.0 or later (`GPL-3.0-or-later`) — full text in `native/theaver_asr/vendor/tinyasr/LICENSE`.
- **Pretrained model weights:** Derived from YODAS v3 / public speech corpora; language-pack `.tzf.gz` weights are distributed under Creative Commons Attribution 3.0 (`CC-BY-3.0`, per upstream `tinyasr` model notices) and downloaded on demand by users.

## 2. tinylid (On-Device Spoken Language Identification, 58 Languages)
- **Repository:** https://github.com/dkaraush/tinylid
- **Pinned commit:** `64739ceb84a49d2b57bf2b017ac5a70cb6659a4f`
- **Vendored source:** `native/theaver_asr/vendor/tinylid/`
- **License:** GNU General Public License v3.0 or later (`GPL-3.0-or-later`) — full text in `native/theaver_asr/vendor/tinylid/LICENSE`.

## 3. Silero VAD (`silero_vad.onnx`)
- **Repository:** https://github.com/snakers4/silero-vad
- **License:** MIT License.

## 4. Symphonia & symphonia-opus (Pure-Rust Media & Opus Audio Decoding)
- **Crates:** `symphonia` (`0.6.x`), `symphonia-opus` (`0.1.x`)
- **License:** Mozilla Public License 2.0 (`MPL-2.0`).
