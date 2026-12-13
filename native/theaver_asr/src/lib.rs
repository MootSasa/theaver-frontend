//! Unified C-ABI wrapper around `tinyasr`, `tinylid`, and pure-Rust audio decoding
//! for Theaver (Android, iOS, macOS, Windows, Linux).

#![allow(clippy::missing_safety_doc)]

mod audio;

use std::ffi::{CStr, CString};
use std::os::raw::{c_char, c_int};
use std::path::Path;
use std::slice;
use std::time::Instant;

use tinyasr::{Event, Files, Models, Options, Session, Transcription, Word};
use tinylid::{Mode, Model as LidModel};

pub struct TheaverAsrModels {
    inner: Box<Models>,
}

pub struct TheaverLidModel {
    inner: Box<LidModel>,
}

/// Live streaming session holding a self-contained raw pointer to its parent `Models`.
/// Caller guarantees `TheaverAsrModels` outlives every `TheaverAsrSession` created from it.
pub struct TheaverAsrSession {
    inner: Session<'static>,
}

fn copy_err(err: *mut c_char, err_len: usize, msg: &str) {
    if err.is_null() || err_len == 0 {
        return;
    }
    let bytes = msg.as_bytes();
    let copy_len = bytes.len().min(err_len - 1);
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), err as *mut u8, copy_len);
        *err.add(copy_len) = 0;
    }
}

fn to_owned_c_string(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(cs) => cs.into_raw(),
        Err(_) => {
            // Strip any embedded NUL bytes defensively.
            let clean: String = s_strip_nul();
            CString::new(clean).unwrap().into_raw()
        }
    }
}

fn s_strip_nul() -> String {
    r#"{"ok":false,"error":"invalid utf8/nul in response"}"#.to_string()
}

fn json_escape(input: &str) -> String {
    let mut out = String::with_capacity(input.len() + 8);
    for ch in input.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out
}

fn join_words(words: &[Word]) -> String {
    let mut out = String::new();
    for w in words {
        if w.text.is_empty() {
            continue;
        }
        if !out.is_empty() && !w.join && !out.ends_with('\n') {
            out.push(' ');
        }
        out.push_str(&w.text);
    }
    out
}

fn push_words_json(words: &[Word], out: &mut String) {
    out.push('[');
    let mut first = true;
    for w in words {
        if w.text.is_empty() {
            continue;
        }
        if !first {
            out.push(',');
        }
        first = false;
        out.push_str(r#"{"text":""#);
        out.push_str(&json_escape(&w.text));
        out.push_str(&format!(
            r#"","start":{:.3},"end":{:.3},"join":{}}}"#,
            w.start, w.end, w.join
        ));
    }
    out.push(']');
}

/// Strips leading/trailing/long internal silence using 20 ms RMS energy frames
/// before passing audio to `tinylid` so short or padded voice notes detect accurately.
fn trim_silence_for_lid(pcm_16k: &[f32]) -> Vec<f32> {
    const WIN: usize = 320; // 20 ms @ 16 kHz
    const MAX_SAMPLES: usize = 30 * 16_000;
    const MIN_VOICED: usize = 6_400; // 0.4 s
    if pcm_16k.len() < WIN {
        return pcm_16k.to_vec();
    }
    let n_win = pcm_16k.len() / WIN;
    let mut active = vec![false; n_win];
    for (i, flag) in active.iter_mut().enumerate() {
        let slice = &pcm_16k[i * WIN..(i + 1) * WIN];
        let sq: f64 = slice.iter().map(|&s| (s as f64) * (s as f64)).sum();
        let rms = (sq / WIN as f64).sqrt();
        if rms >= 0.008 {
            *flag = true;
        }
    }
    let mut keep = vec![false; n_win];
    for i in 0..n_win {
        if active[i] {
            let from = i.saturating_sub(8); // 160 ms pre-pad
            let to = (i + 12).min(n_win); // 240 ms post-pad
            for k in &mut keep[from..to] {
                *k = true;
            }
        }
    }
    let mut out = Vec::with_capacity(pcm_16k.len().min(MAX_SAMPLES));
    for (i, &k) in keep.iter().enumerate() {
        if !k {
            continue;
        }
        let remain = MAX_SAMPLES.saturating_sub(out.len());
        if remain == 0 {
            break;
        }
        let chunk = &pcm_16k[i * WIN..((i + 1) * WIN).min(pcm_16k.len())];
        let take = remain.min(chunk.len());
        out.extend_from_slice(&chunk[..take]);
    }
    if out.len() < MIN_VOICED {
        let take = pcm_16k.len().min(MAX_SAMPLES);
        return pcm_16k[..take].to_vec();
    }
    out
}

fn parse_csv_langs(ptr: *const c_char) -> Vec<String> {
    if ptr.is_null() {
        return Vec::new();
    }
    let raw = unsafe { CStr::from_ptr(ptr) }.to_string_lossy();
    raw.split(',')
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect()
}

fn format_events_json(events: &[Event], current_lang: &str) -> String {
    let mut out = String::from(r#"{"ok":true,"lang":""#);
    out.push_str(&json_escape(current_lang));
    out.push_str(r#"","events":["#);

    for (idx, ev) in events.iter().enumerate() {
        if idx > 0 {
            out.push(',');
        }
        match ev {
            Event::Commit(words) => {
                out.push_str(r#"{"type":"commit","text":""#);
                out.push_str(&json_escape(&join_words(words)));
                out.push_str(r#"","words":"#);
                push_words_json(words, &mut out);
                out.push('}');
            }
            Event::Replace(words) => {
                out.push_str(r#"{"type":"replace","text":""#);
                out.push_str(&json_escape(&join_words(words)));
                out.push_str(r#"","words":"#);
                push_words_json(words, &mut out);
                out.push('}');
            }
            Event::Partial { open, tail } => {
                let mut combined = Vec::with_capacity(open.len() + tail.len());
                combined.extend_from_slice(open);
                combined.extend_from_slice(tail);
                out.push_str(r#"{"type":"partial","text":""#);
                out.push_str(&json_escape(&join_words(&combined)));
                out.push_str(r#"","words":"#);
                push_words_json(&combined, &mut out);
                out.push('}');
            }
            Event::Language(code) => {
                out.push_str(r#"{"type":"language","lang":""#);
                out.push_str(&json_escape(code));
                out.push_str(r#""}"#);
            }
            Event::Eou { at, p } => {
                out.push_str(&format!(r#"{{"type":"eou","at":{at:.3},"p":{p:.3}}}"#));
            }
        }
    }
    out.push_str("]}");
    out
}

#[unsafe(no_mangle)]
pub extern "C" fn theaver_asr_version() -> u32 {
    tinyasr::version()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_lid_load(
    model_ptr: *const u8,
    model_len: usize,
    err: *mut c_char,
    err_len: usize,
) -> *mut TheaverLidModel {
    if model_ptr.is_null() || model_len == 0 {
        copy_err(err, err_len, "empty tinylid buffer");
        return std::ptr::null_mut();
    }
    let bytes = unsafe { slice::from_raw_parts(model_ptr, model_len) };
    match LidModel::from_bytes(bytes) {
        Ok(m) => Box::into_raw(Box::new(TheaverLidModel { inner: Box::new(m) })),
        Err(e) => {
            copy_err(err, err_len, e);
            std::ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_lid_free(m: *mut TheaverLidModel) {
    if !m.is_null() {
        unsafe {
            let _ = Box::from_raw(m);
        }
    }
}

fn run_lid_json(lid: &LidModel, pcm_16k: &[f32], allowed_langs: &[String], exact: bool) -> String {
    if pcm_16k.is_empty() {
        return r#"{"ok":true,"lang":"","prob":0.0,"top":[]}"#.to_string();
    }
    let voiced = trim_silence_for_lid(pcm_16k);
    // Use Mode::Exact automatically for short clips (< 4.0 s) where zero-padding matches training best.
    let use_exact = exact || voiced.len() < 4 * (audio::TARGET_SAMPLE_RATE as usize);
    let mode = if use_exact { Mode::Exact } else { Mode::Fast };
    let mut probs = lid.predict(&voiced, mode);
    if !allowed_langs.is_empty() {
        let refs: Vec<&str> = allowed_langs.iter().map(|s| s.as_str()).collect();
        probs = lid.restrict(&probs, &refs);
    }
    let top = lid.top(&probs, 5);
    let (best_lang, best_prob) = top.first().copied().unwrap_or(("", 0.0));

    let mut out = format!(
        r#"{{"ok":true,"lang":"{}","prob":{:.4},"top":["#,
        json_escape(best_lang),
        best_prob
    );
    for (i, (lang, prob)) in top.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&format!(
            r#"{{"lang":"{}","prob":{:.4}}}"#,
            json_escape(lang),
            prob
        ));
    }
    out.push_str("]}");
    out
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_lid_detect_pcm(
    m: *const TheaverLidModel,
    pcm: *const f32,
    n: usize,
    sample_rate: u32,
    allowed_langs_csv: *const c_char,
    exact: c_int,
) -> *mut c_char {
    if m.is_null() || pcm.is_null() || n == 0 || sample_rate == 0 {
        return to_owned_c_string(r#"{"ok":false,"error":"invalid arguments"}"#.to_string());
    }
    let lid = unsafe { &(*m).inner };
    let raw = unsafe { slice::from_raw_parts(pcm, n) };
    let allowed = parse_csv_langs(allowed_langs_csv);
    let json = if sample_rate == audio::TARGET_SAMPLE_RATE {
        run_lid_json(lid, raw, &allowed, exact != 0)
    } else {
        let resampled = tinylid::resample(raw, sample_rate, audio::TARGET_SAMPLE_RATE);
        run_lid_json(lid, &resampled, &allowed, exact != 0)
    };
    to_owned_c_string(json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_decode_file_pcm16k(
    file_path: *const c_char,
    out_pcm: *mut *mut f32,
    out_len: *mut usize,
    err: *mut c_char,
    err_len: usize,
) -> c_int {
    if file_path.is_null() || out_pcm.is_null() || out_len.is_null() {
        copy_err(err, err_len, "null pointer argument");
        return -1;
    }
    let path_str = match unsafe { CStr::from_ptr(file_path) }.to_str() {
        Ok(s) => s,
        Err(_) => {
            copy_err(err, err_len, "invalid utf-8 file path");
            return -1;
        }
    };
    match audio::decode_file_to_16k_mono(Path::new(path_str)) {
        Ok(mut pcm) => {
            pcm.shrink_to_fit();
            let len = pcm.len();
            let ptr = pcm.as_mut_ptr();
            std::mem::forget(pcm);
            unsafe {
                *out_pcm = ptr;
                *out_len = len;
            }
            0
        }
        Err(msg) => {
            copy_err(err, err_len, &msg);
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_free_pcm(ptr: *mut f32, len: usize) {
    if !ptr.is_null() {
        unsafe {
            let _ = Vec::from_raw_parts(ptr, len, len);
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_models_load(
    asr_ptr: *const u8,
    asr_len: usize,
    vad_ptr: *const u8,
    vad_len: usize,
    para_ptr: *const u8,
    para_len: usize,
    threads: u32,
    err: *mut c_char,
    err_len: usize,
) -> *mut TheaverAsrModels {
    if asr_ptr.is_null() || asr_len == 0 || vad_ptr.is_null() || vad_len == 0 {
        copy_err(err, err_len, "missing asr or vad model bytes");
        return std::ptr::null_mut();
    }
    let asr_bytes = unsafe { slice::from_raw_parts(asr_ptr, asr_len) };
    let vad_bytes = unsafe { slice::from_raw_parts(vad_ptr, vad_len) };

    let mut models = match Models::load(Files {
        asr: asr_bytes,
        vad: vad_bytes,
    }) {
        Ok(m) => m,
        Err(e) => {
            copy_err(err, err_len, e);
            return std::ptr::null_mut();
        }
    };

    if !para_ptr.is_null() && para_len > 0 {
        let para_bytes = unsafe { slice::from_raw_parts(para_ptr, para_len) };
        if let Err(e) = models.set_para(Some(para_bytes)) {
            copy_err(err, err_len, e);
            // Non-fatal: continue without paragraphing if tinypar fails.
        }
    }

    if threads > 1 {
        models.set_threads(threads as usize);
    }

    Box::into_raw(Box::new(TheaverAsrModels {
        inner: Box::new(models),
    }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_models_free(m: *mut TheaverAsrModels) {
    if !m.is_null() {
        unsafe {
            let _ = Box::from_raw(m);
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_transcribe_pcm(
    m: *const TheaverAsrModels,
    pcm: *const f32,
    n: usize,
    langs_csv: *const c_char,
    beam: u32,
) -> *mut c_char {
    if m.is_null() || pcm.is_null() || n == 0 {
        return to_owned_c_string(r#"{"ok":false,"error":"invalid arguments"}"#.to_string());
    }
    let models = unsafe { &(*m).inner };
    let audio_slice = unsafe { slice::from_raw_parts(pcm, n) };
    let langs = parse_csv_langs(langs_csv);
    let lang_refs: Vec<&str> = langs.iter().map(|s| s.as_str()).collect();
    let effective_beam = if beam == 0 {
        tinyasr::DEFAULT_BEAM
    } else {
        beam as usize
    };

    let mut tr = Transcription::new(models, audio_slice, &lang_refs, effective_beam);
    let mut all_words: Vec<Word> = Vec::new();
    for piece in &mut tr {
        all_words.extend(piece);
    }
    let text = join_words(&all_words).trim().to_string();
    let lang = tr.lang().to_string();
    let score_json = match tr.mean_logp() {
        Some(sc) if sc.is_finite() => format!("{sc:.4}"),
        _ => "null".to_string(),
    };

    let mut json = format!(
        r#"{{"ok":true,"text":"{}","lang":"{}","score":{},"words":"#,
        json_escape(&text),
        json_escape(&lang),
        score_json
    );
    push_words_json(&all_words, &mut json);
    json.push('}');
    to_owned_c_string(json)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_transcribe_file(
    m: *const TheaverAsrModels,
    file_path: *const c_char,
    langs_csv: *const c_char,
    beam: u32,
) -> *mut c_char {
    if m.is_null() || file_path.is_null() {
        return to_owned_c_string(r#"{"ok":false,"error":"invalid arguments"}"#.to_string());
    }
    let path_str = match unsafe { CStr::from_ptr(file_path) }.to_str() {
        Ok(s) => s,
        Err(_) => {
            return to_owned_c_string(r#"{"ok":false,"error":"invalid utf-8 file path"}"#.to_string());
        }
    };
    let pcm = match audio::decode_file_to_16k_mono(Path::new(path_str)) {
        Ok(p) => p,
        Err(e) => {
            return to_owned_c_string(format!(r#"{{"ok":false,"error":"{}"}}"#, json_escape(&e)));
        }
    };
    if pcm.is_empty() {
        return to_owned_c_string(r#"{"ok":true,"text":"","lang":""}"#.to_string());
    }
    unsafe { theaver_asr_transcribe_pcm(m, pcm.as_ptr(), pcm.len(), langs_csv, beam) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_session_new(
    m: *const TheaverAsrModels,
    langs_csv: *const c_char,
    start_lang: *const c_char,
    beam: u32,
    low_cpu: c_int,
) -> *mut TheaverAsrSession {
    if m.is_null() {
        return std::ptr::null_mut();
    }
    // SAFETY: Caller guarantees `TheaverAsrModels` stays alive and pinned on heap until all sessions are freed.
    let models_ref: &'static Models = unsafe { &*(&*(*m).inner as *const Models) };
    let langs = parse_csv_langs(langs_csv);
    let lang_refs: Vec<&str> = langs.iter().map(|s| s.as_str()).collect();
    let start_str = if start_lang.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(start_lang) }
            .to_string_lossy()
            .trim()
            .to_string()
    };

    let t0 = Instant::now();
    let opt = Options {
        start_lang: start_str,
        clock: Some(Box::new(move || t0.elapsed().as_secs_f64())),
        decode_rtf: 0.1,
        beam: if beam == 0 {
            tinyasr::DEFAULT_BEAM
        } else {
            beam as usize
        },
        low_cpu: low_cpu != 0,
    };

    let session = Session::new(models_ref, &lang_refs, opt);
    Box::into_raw(Box::new(TheaverAsrSession { inner: session }))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_session_push_i16(
    s: *mut TheaverAsrSession,
    pcm_i16: *const i16,
    n: usize,
) -> *mut c_char {
    if s.is_null() || pcm_i16.is_null() || n == 0 {
        return to_owned_c_string(r#"{"ok":true,"lang":"","events":[]}"#.to_string());
    }
    let sess = unsafe { &mut (*s).inner };
    let raw = unsafe { slice::from_raw_parts(pcm_i16, n) };
    let mut f32_buf = Vec::with_capacity(n);
    for &sample in raw {
        f32_buf.push((sample as f32) / 32768.0);
    }
    let events = sess.push(&f32_buf);
    let lang = sess.lang().to_string();
    to_owned_c_string(format_events_json(&events, &lang))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_session_finish(s: *mut TheaverAsrSession) -> *mut c_char {
    if s.is_null() {
        return to_owned_c_string(r#"{"ok":true,"lang":"","events":[]}"#.to_string());
    }
    let sess = unsafe { &mut (*s).inner };
    let events = sess.finish();
    let lang = sess.lang().to_string();
    to_owned_c_string(format_events_json(&events, &lang))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn theaver_asr_session_free(s: *mut TheaverAsrSession) {
    if !s.is_null() {
        unsafe {
            let _ = Box::from_raw(s);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_and_json_escape_work() {
        assert!(theaver_asr_version() >= 8);
        assert_eq!(json_escape("a\"b\\c\nd"), "a\\\"b\\\\c\\nd");
    }

    #[test]
    fn join_words_respects_join_flag_and_newlines() {
        let words = vec![
            Word { text: "Привет,".into(), start: 0.0, end: 0.4, join: false },
            Word { text: "мир!".into(), start: 0.4, end: 0.8, join: false },
            Word { text: "\n\n".into(), start: 0.8, end: 0.8, join: true },
            Word { text: "Новый".into(), start: 0.9, end: 1.2, join: false },
            Word { text: "абзац.".into(), start: 1.2, end: 1.6, join: false },
        ];
        assert_eq!(join_words(&words), "Привет, мир!\n\nНовый абзац.");
    }

    #[test]
    fn format_events_json_includes_word_timestamps() {
        let events = vec![
            Event::Commit(vec![
                Word { text: "Привет!".into(), start: 0.12, end: 0.54, join: false },
            ]),
            Event::Partial {
                open: vec![Word { text: "Как".into(), start: 0.60, end: 0.85, join: false }],
                tail: vec![Word { text: "дела".into(), start: 0.86, end: 1.15, join: false }],
            },
        ];
        let json = format_events_json(&events, "ru");
        assert!(json.contains(r#""start":0.120"#));
        assert!(json.contains(r#""end":0.540"#));
        assert!(json.contains(r#""text":"Как дела""#));
        assert!(json.contains(r#""start":0.860"#));
    }

    #[test]
    fn trim_silence_for_lid_drops_long_silence() {
        let mut pcm = vec![0.0_f32; 16_000 * 5];
        for s in &mut pcm[16_000 * 2..16_000 * 3] {
            *s = 0.25;
        }
        let trimmed = trim_silence_for_lid(&pcm);
        assert!(trimmed.len() >= 16_000);
        assert!(trimmed.len() < 16_000 * 2);
    }
}
