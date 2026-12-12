//! Pure-Rust audio file decoder -> mono 16 kHz f32 PCM in [-1, 1].
//!
//! Supports M4A/MP4 (AAC), OGG/WebM/MKV (Opus & Vorbis), MP3, WAV, and FLAC
//! with zero external C libraries (via Symphonia 0.6 + pure-Rust `symphonia-opus`).

use std::fs::File;
use std::path::Path;

use symphonia::core::audio::conv::FromSample;
use symphonia::core::audio::sample::Sample;
use symphonia::core::audio::{Audio, AudioBuffer, GenericAudioBufferRef};
use symphonia::core::codecs::audio::AudioDecoderOptions;
use symphonia::core::codecs::registry::CodecRegistry;
use symphonia::core::common::Tier;
use symphonia::core::errors::Error as SymphoniaError;
use symphonia::core::formats::probe::Hint;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::default::get_probe;
use symphonia_opus::OpusDecoder;

/// Target sample rate required by both `tinyasr` and `tinylid`.
pub const TARGET_SAMPLE_RATE: u32 = 16_000;

/// Cap decoded audio duration to 10 minutes to bound memory usage on mobile devices.
const MAX_DECODED_SECONDS: usize = 600;

fn build_codec_registry() -> CodecRegistry {
    let mut registry = CodecRegistry::new();
    // Register Symphonia default codecs plus pure-Rust Opus fallback.
    symphonia::default::register_enabled_codecs(&mut registry);
    registry.register_audio_decoder_at_tier::<OpusDecoder>(Tier::Fallback);
    registry
}

fn push_mono_f32_from_buffer<S: Sample>(buf: &AudioBuffer<S>, out: &mut Vec<f32>)
where
    f32: FromSample<S>,
{
    let frames = buf.frames();
    let num_channels = buf.spec().channels().count();
    if frames == 0 || num_channels == 0 {
        return;
    }
    if num_channels == 1 {
        let ch0 = buf.plane(0).unwrap_or(&[]);
        out.reserve(frames);
        for &s in ch0.iter().take(frames) {
            out.push(f32::from_sample(s).clamp(-1.0, 1.0));
        }
        return;
    }
    let inv_ch = 1.0_f32 / (num_channels as f32);
    out.reserve(frames);
    for frame in 0..frames {
        let mut sum = 0.0_f32;
        for ch in 0..num_channels {
            if let Some(plane) = buf.plane(ch) {
                if let Some(&s) = plane.get(frame) {
                    sum += f32::from_sample(s);
                }
            }
        }
        out.push((sum * inv_ch).clamp(-1.0, 1.0));
    }
}

fn append_generic_buffer(decoded: GenericAudioBufferRef<'_>, out: &mut Vec<f32>) {
    match decoded {
        GenericAudioBufferRef::F32(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::F64(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::S32(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::S24(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::S16(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::S8(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::U32(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::U24(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::U16(b) => push_mono_f32_from_buffer(b, out),
        GenericAudioBufferRef::U8(b) => push_mono_f32_from_buffer(b, out),
    }
}

/// Decodes any supported audio/video file into mono 16 kHz `f32` PCM samples in `[-1.0, 1.0]`.
pub fn decode_file_to_16k_mono(path: &Path) -> Result<Vec<f32>, String> {
    let file = File::open(path).map_err(|e| format!("open audio file failed: {e}"))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());

    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        let lower = ext.to_ascii_lowercase();
        let mapped = match lower.as_str() {
            "oga" | "opus" => "ogg",
            other => other,
        };
        hint.with_extension(mapped);
    }

    let format_opts = FormatOptions::default();
    let metadata_opts = MetadataOptions::default();

    let mut format = get_probe()
        .probe(&hint, mss, format_opts, metadata_opts)
        .map_err(|e| format!("probe audio container failed: {e}"))?;

    let track = format
        .default_track(symphonia::core::formats::TrackType::Audio)
        .ok_or_else(|| "no audio track found in media file".to_string())?;

    let track_id = track.id;
    let audio_params = track
        .codec_params
        .as_ref()
        .and_then(|cp| cp.audio())
        .ok_or_else(|| "missing audio codec parameters".to_string())?
        .clone();

    let mut sample_rate = audio_params.sample_rate.unwrap_or(TARGET_SAMPLE_RATE);

    let registry = build_codec_registry();
    let mut decoder = registry
        .make_audio_decoder(&audio_params, &AudioDecoderOptions::default())
        .map_err(|e| format!("create audio decoder failed: {e}"))?;

    let mut mono_raw: Vec<f32> = Vec::new();
    let max_raw_samples = (sample_rate.max(8_000) as usize).saturating_mul(MAX_DECODED_SECONDS);

    loop {
        let packet = match format.next_packet() {
            Ok(Some(pkt)) => pkt,
            Ok(None) => break,
            Err(SymphoniaError::IoError(ref io_err))
                if io_err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(SymphoniaError::ResetRequired) => {
                decoder.reset();
                continue;
            }
            Err(e) => {
                if !mono_raw.is_empty() {
                    break;
                }
                return Err(format!("read packet failed: {e}"));
            }
        };

        if packet.track_id != track_id {
            continue;
        }

        match decoder.decode(&packet) {
            Ok(decoded) => {
                let spec_rate = decoded.spec().rate();
                if spec_rate > 0 {
                    sample_rate = spec_rate;
                }
                append_generic_buffer(decoded, &mut mono_raw);
                if mono_raw.len() >= max_raw_samples {
                    break;
                }
            }
            Err(SymphoniaError::DecodeError(_)) => {
                // Skip individual corrupt frames gracefully.
                continue;
            }
            Err(SymphoniaError::IoError(ref io_err))
                if io_err.kind() == std::io::ErrorKind::UnexpectedEof =>
            {
                break;
            }
            Err(e) => {
                if !mono_raw.is_empty() {
                    break;
                }
                return Err(format!("decode audio packet failed: {e}"));
            }
        }
    }

    if mono_raw.is_empty() {
        return Ok(Vec::new());
    }

    // Light peak-safe normalization for very quiet voice recordings before VAD/ASR.
    let rms = (mono_raw.iter().map(|&x| (x as f64) * (x as f64)).sum::<f64>()
        / (mono_raw.len() as f64))
        .sqrt() as f32;
    if rms > 0.0005 && rms < 0.06 {
        let gain = (0.10 / rms).min(12.0);
        for s in &mut mono_raw {
            *s = (*s * gain).clamp(-0.98, 0.98);
        }
    }

    if sample_rate == TARGET_SAMPLE_RATE {
        Ok(mono_raw)
    } else {
        Ok(tinylid::resample(&mono_raw, sample_rate, TARGET_SAMPLE_RATE))
    }
}
