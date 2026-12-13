/* Theaver On-Device WebAssembly Speech Recognition Worker (tinyasr + tinylid).
 * Runs entirely off the main UI thread with CacheStorage persistence for downloaded
 * language packs (~30 MB .tzf.gz) and core assets (silero_vad, tinylid, tinypar).
 *
 * Underlying engines (tinyasr & tinylid) are licensed under GNU GPL v3.0-or-later.
 */
'use strict';

const CACHE_NAME = 'theaver-stt-models-v1';
const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

let asrWasm = null;
let asrMem = null;
let lidWasm = null;
let lidMem = null;

let vadBytes = null;
let paraBytes = null;
let loadedAsrPackId = null;
let loadedAsrPtr = 0;
let loadedLidPtr = 0;
let liveSessionPtr = 0;
let livePackId = null;

const activeAbortControllers = new Map();

function supportsRelaxedSimd() {
  try {
    // Minimal valid module containing an i32x4.relaxed_trunc_f32x4_s instruction.
    const probe = new Uint8Array([
      0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00,
      0x01, 0x05, 0x01, 0x60, 0x00, 0x01, 0x7b,
      0x03, 0x02, 0x01, 0x00,
      0x0a, 0x16, 0x01, 0x14, 0x00,
      0xfd, 0x0c, 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
      0xfd, 0x81, 0x02, 0x0b,
    ]);
    return WebAssembly.validate(probe);
  } catch (_) {
    return false;
  }
}

async function ensureAsrWasm(wasmBaseUrl) {
  if (asrWasm) return asrWasm;
  const base = (wasmBaseUrl || './wasm').replace(/\/+$/, '');
  const file = supportsRelaxedSimd() ? 'tinyasr-relaxed.wasm' : 'tinyasr.wasm';
  const resp = await fetch(`${base}/${file}`);
  if (!resp.ok) {
    throw new Error(`Failed to fetch ${file}: HTTP ${resp.status}`);
  }
  const bytes = await resp.arrayBuffer();
  const { instance } = await WebAssembly.instantiate(bytes, {
    env: {
      now: () => performance.now() / 1000.0,
    },
  });
  asrWasm = instance.exports;
  asrMem = asrWasm.memory;
  return asrWasm;
}

async function ensureLidWasm(wasmBaseUrl) {
  if (lidWasm) return lidWasm;
  const base = (wasmBaseUrl || './wasm').replace(/\/+$/, '');
  const resp = await fetch(`${base}/tinylid.wasm`);
  if (!resp.ok) {
    throw new Error(`Failed to fetch tinylid.wasm: HTTP ${resp.status}`);
  }
  const bytes = await resp.arrayBuffer();
  const { instance } = await WebAssembly.instantiate(bytes, {});
  lidWasm = instance.exports;
  lidMem = lidWasm.memory;
  return lidWasm;
}

function asrU8() {
  return new Uint8Array(asrMem.buffer);
}

function asrPutBytes(u8) {
  const ptr = asrWasm.tinyasr_alloc(u8.length);
  if (!ptr) throw new Error('tinyasr_alloc failed');
  asrU8().set(u8, ptr);
  return [ptr, u8.length];
}

function asrPutCString(str) {
  const encoded = textEncoder.encode(`${str || ''}\0`);
  return asrPutBytes(encoded);
}

function asrReadCString(ptr) {
  if (!ptr) return '';
  const mem = asrU8();
  let end = ptr;
  while (end < mem.length && mem[end] !== 0) end++;
  return textDecoder.decode(mem.slice(ptr, end));
}

function asrFree([ptr, len]) {
  if (ptr) asrWasm.tinyasr_dealloc(ptr, len);
}

function lidU8() {
  return new Uint8Array(lidMem.buffer);
}

function lidPutBytes(u8) {
  const ptr = lidWasm.tinylid_alloc(u8.length);
  if (!ptr) throw new Error('tinylid_alloc failed');
  lidU8().set(u8, ptr);
  return [ptr, u8.length];
}

function lidReadCString(ptr) {
  if (!ptr) return '';
  const mem = lidU8();
  let end = ptr;
  while (end < mem.length && mem[end] !== 0) end++;
  return textDecoder.decode(mem.slice(ptr, end));
}

function lidFree([ptr, len]) {
  if (ptr) lidWasm.tinylid_dealloc(ptr, len);
}

function joinWords(words) {
  let out = '';
  for (const w of words || []) {
    if (!w || !w.text) continue;
    if (out.length > 0 && !w.join && !out.endsWith('\n')) {
      out += ' ';
    }
    out += w.text;
  }
  return out;
}

async function gunzipBytes(compressed) {
  if (compressed.length >= 2 && compressed[0] === 0x1f && compressed[1] === 0x8b) {
    const ds = new DecompressionStream('gzip');
    const stream = new Blob([compressed]).stream().pipeThrough(ds);
    const ab = await new Response(stream).arrayBuffer();
    return new Uint8Array(ab);
  }
  return compressed;
}

function cacheKeyFor(filename) {
  return `https://theaver.local/stt-models/${encodeURIComponent(filename)}`;
}

async function readCachedRaw(filename) {
  const cache = await caches.open(CACHE_NAME);
  const match = await cache.match(cacheKeyFor(filename));
  if (!match) return null;
  const buf = await match.arrayBuffer();
  return new Uint8Array(buf);
}

async function readCachedDecompressed(filename) {
  const raw = await readCachedRaw(filename);
  if (!raw) return null;
  return gunzipBytes(raw);
}

async function listInstalledAssets() {
  const cache = await caches.open(CACHE_NAME);
  const keys = await cache.keys();
  const items = [];
  for (const req of keys) {
    const idx = req.url.lastIndexOf('/');
    const filename = idx >= 0 ? decodeURIComponent(req.url.slice(idx + 1)) : req.url;
    const resp = await cache.match(req);
    let size = 0;
    if (resp) {
      const lenHdr = resp.headers.get('X-Theaver-Bytes') || resp.headers.get('Content-Length');
      size = lenHdr ? parseInt(lenHdr, 10) || 0 : (await resp.clone().arrayBuffer()).byteLength;
    }
    items.push({ filename, sizeBytes: size });
  }
  return items;
}

async function downloadAsset(msg) {
  const { id, filename, url } = msg;
  const controller = new AbortController();
  activeAbortControllers.set(filename, controller);
  try {
    const resp = await fetch(url, { signal: controller.signal, credentials: 'omit' });
    if (!resp.ok) {
      throw new Error(`Download failed (${resp.status})`);
    }
    const total = parseInt(resp.headers.get('Content-Length') || '0', 10) || (msg.expectedBytes || 0);
    const chunks = [];
    let received = 0;

    if (resp.body && resp.body.getReader) {
      const reader = resp.body.getReader();
      let lastReport = 0;
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        chunks.push(value);
        received += value.byteLength;
        const now = performance.now();
        if (now - lastReport > 90 || (total > 0 && received >= total)) {
          lastReport = now;
          self.postMessage({
            type: 'downloadProgress',
            id,
            filename,
            receivedBytes: received,
            totalBytes: total,
            progress: total > 0 ? Math.min(1, received / total) : 0,
          });
        }
      }
    } else {
      const buf = new Uint8Array(await resp.arrayBuffer());
      chunks.push(buf);
      received = buf.byteLength;
    }

    const merged = new Uint8Array(received);
    let offset = 0;
    for (const c of chunks) {
      merged.set(c, offset);
      offset += c.byteLength;
    }
    if (filename.endsWith('.gz') && (merged.length < 16 || merged[0] !== 0x1f || merged[1] !== 0x8b)) {
      throw new Error('Downloaded model file is not valid gzip');
    }

    const cache = await caches.open(CACHE_NAME);
    await cache.put(
      cacheKeyFor(filename),
      new Response(merged, {
        headers: {
          'Content-Type': 'application/octet-stream',
          'X-Theaver-Bytes': String(merged.byteLength),
        },
      }),
    );

    if (filename === 'silero_vad.onnx.gz') vadBytes = null;
    if (filename === 'tinypar.tpar.gz') paraBytes = null;
    if (filename === 'tinylid.bin.gz' && loadedLidPtr && lidWasm) {
      lidWasm.tinylid_free(loadedLidPtr);
      loadedLidPtr = 0;
    }

    return { ok: true, filename, sizeBytes: merged.byteLength };
  } finally {
    activeAbortControllers.delete(filename);
  }
}

async function deleteAsset(filename) {
  const ctrl = activeAbortControllers.get(filename);
  if (ctrl) {
    ctrl.abort();
    activeAbortControllers.delete(filename);
  }
  const cache = await caches.open(CACHE_NAME);
  await cache.delete(cacheKeyFor(filename));

  if (loadedAsrPackId && `${loadedAsrPackId}.tzf.gz` === filename) {
    if (liveSessionPtr && asrWasm) {
      asrWasm.tinyasr_session_free(liveSessionPtr);
      liveSessionPtr = 0;
      livePackId = null;
    }
    if (loadedAsrPtr && asrWasm) {
      asrWasm.tinyasr_free(loadedAsrPtr);
      loadedAsrPtr = 0;
      loadedAsrPackId = null;
    }
  }
  if (filename === 'tinylid.bin.gz' && loadedLidPtr && lidWasm) {
    lidWasm.tinylid_free(loadedLidPtr);
    loadedLidPtr = 0;
  }
  return { ok: true, filename };
}

async function ensureLidLoaded(wasmBaseUrl) {
  await ensureLidWasm(wasmBaseUrl);
  if (loadedLidPtr) return loadedLidPtr;
  const bytes = await readCachedDecompressed('tinylid.bin.gz');
  if (!bytes) throw new Error('tinylid model not downloaded');
  const buf = lidPutBytes(bytes);
  try {
    loadedLidPtr = lidWasm.tinylid_load(buf[0], buf[1]);
  } finally {
    lidFree(buf);
  }
  if (!loadedLidPtr) throw new Error('tinylid_load failed');
  return loadedLidPtr;
}

async function ensureAsrModelLoaded(packId, wasmBaseUrl) {
  await ensureAsrWasm(wasmBaseUrl);
  if (loadedAsrPtr && loadedAsrPackId === packId) {
    return loadedAsrPtr;
  }
  if (liveSessionPtr) {
    asrWasm.tinyasr_session_free(liveSessionPtr);
    liveSessionPtr = 0;
    livePackId = null;
  }
  if (loadedAsrPtr) {
    asrWasm.tinyasr_free(loadedAsrPtr);
    loadedAsrPtr = 0;
    loadedAsrPackId = null;
  }

  if (!vadBytes) {
    vadBytes = await readCachedDecompressed('silero_vad.onnx.gz');
    if (!vadBytes) throw new Error('silero_vad model not downloaded');
  }
  if (!paraBytes) {
    paraBytes = await readCachedDecompressed('tinypar.tpar.gz');
  }
  const asrBytes = await readCachedDecompressed(`${packId}.tzf.gz`);
  if (!asrBytes) throw new Error(`Language pack ${packId} not downloaded`);

  const aBuf = asrPutBytes(asrBytes);
  const vBuf = asrPutBytes(vadBytes);
  const errPtr = asrWasm.tinyasr_alloc(256);
  let modelPtr = 0;
  let errMsg = '';
  try {
    modelPtr = asrWasm.tinyasr_load(aBuf[0], aBuf[1], vBuf[0], vBuf[1], errPtr, 256);
    errMsg = asrReadCString(errPtr);
  } finally {
    asrFree(aBuf);
    asrFree(vBuf);
    asrWasm.tinyasr_dealloc(errPtr, 256);
  }
  if (!modelPtr) {
    throw new Error(errMsg || `tinyasr_load failed for ${packId}`);
  }
  if (paraBytes && paraBytes.length > 0) {
    const pBuf = asrPutBytes(paraBytes);
    const pErr = asrWasm.tinyasr_alloc(256);
    try {
      asrWasm.tinyasr_set_para(modelPtr, pBuf[0], pBuf[1], pErr, 256);
    } finally {
      asrFree(pBuf);
      asrWasm.tinyasr_dealloc(pErr, 256);
    }
  }

  loadedAsrPtr = modelPtr;
  loadedAsrPackId = packId;
  return loadedAsrPtr;
}

function trimSilenceForLid(pcm) {
  const win = 320; // 20 ms @ 16 kHz
  const maxSamples = 30 * 16000;
  const minVoiced = 6400; // 0.4 s
  if (!pcm || pcm.length < win) return pcm || new Float32Array(0);
  const nWin = Math.floor(pcm.length / win);
  const active = new Uint8Array(nWin);
  for (let i = 0; i < nWin; i++) {
    let sq = 0;
    const base = i * win;
    for (let j = 0; j < win; j++) {
      const s = pcm[base + j];
      sq += s * s;
    }
    if (Math.sqrt(sq / win) >= 0.008) active[i] = 1;
  }
  const keep = new Uint8Array(nWin);
  for (let i = 0; i < nWin; i++) {
    if (!active[i]) continue;
    const from = Math.max(0, i - 8);
    const to = Math.min(nWin, i + 12);
    for (let k = from; k < to; k++) keep[k] = 1;
  }
  let keepCount = 0;
  for (let i = 0; i < nWin; i++) if (keep[i]) keepCount++;
  const totalOut = Math.min(maxSamples, keepCount * win);
  if (totalOut < minVoiced) {
    return pcm.length > maxSamples ? pcm.subarray(0, maxSamples) : pcm;
  }
  const out = new Float32Array(totalOut);
  let offset = 0;
  for (let i = 0; i < nWin && offset < totalOut; i++) {
    if (!keep[i]) continue;
    const take = Math.min(win, totalOut - offset);
    out.set(pcm.subarray(i * win, i * win + take), offset);
    offset += take;
  }
  return out;
}

async function handleDetectLanguage(msg) {
  const lidPtr = await ensureLidLoaded(msg.wasmBaseUrl);
  let rawPcm;
  if (msg.pcmI16) {
    const i16 = new Int16Array(msg.pcmI16);
    rawPcm = new Float32Array(i16.length);
    for (let i = 0; i < i16.length; i++) rawPcm[i] = i16[i] / 32768.0;
  } else {
    rawPcm = msg.pcm instanceof Float32Array ? msg.pcm : new Float32Array(msg.pcm);
  }
  const sampleRate = msg.sampleRate || 16000;
  const pcm = sampleRate === 16000 ? trimSilenceForLid(rawPcm) : rawPcm;
  const useExact = Boolean(msg.exact) || (sampleRate === 16000 && pcm.length < 4 * 16000);
  const numLangs = lidWasm.tinylid_num_languages(lidPtr);

  const audioPtr = lidWasm.tinylid_alloc(pcm.length * 4);
  const probsPtr = lidWasm.tinylid_alloc(numLangs * 4);
  let langsBuf = null;
  try {
    new Float32Array(lidMem.buffer, audioPtr, pcm.length).set(pcm);
    const rc = lidWasm.tinylid_predict(lidPtr, audioPtr, pcm.length, sampleRate, useExact ? 1 : 0, probsPtr);
    if (rc !== 0) throw new Error(`tinylid_predict failed (${rc})`);
    if (msg.allowedLangs) {
      const enc = textEncoder.encode(`${msg.allowedLangs}\0`);
      langsBuf = lidPutBytes(enc);
      lidWasm.tinylid_restrict(lidPtr, probsPtr, langsBuf[0], probsPtr);
    }
    const probs = new Float32Array(lidMem.buffer, probsPtr, numLangs).slice();
    const scored = [];
    for (let i = 0; i < numLangs; i++) {
      const code = lidReadCString(lidWasm.tinylid_language(lidPtr, i));
      scored.push({ lang: code, prob: probs[i] });
    }
    scored.sort((a, b) => b.prob - a.prob);
    const top = scored.slice(0, 5);
    return {
      ok: true,
      lang: top[0] ? top[0].lang : '',
      prob: top[0] ? top[0].prob : 0,
      top,
    };
  } finally {
    lidWasm.tinylid_dealloc(audioPtr, pcm.length * 4);
    lidWasm.tinylid_dealloc(probsPtr, numLangs * 4);
    if (langsBuf) lidFree(langsBuf);
  }
}

async function handleTranscribePcm(msg) {
  const modelPtr = await ensureAsrModelLoaded(msg.packId, msg.wasmBaseUrl);
  const pcm = msg.pcm instanceof Float32Array ? msg.pcm : new Float32Array(msg.pcm);
  if (pcm.length === 0) {
    return { ok: true, text: '', lang: '' };
  }
  // Light peak-safe gain boost for quiet recordings (matches native Rust audio.rs).
  let sumSq = 0;
  for (let i = 0; i < pcm.length; i++) sumSq += pcm[i] * pcm[i];
  const rms = Math.sqrt(sumSq / pcm.length);
  if (rms > 0.0005 && rms < 0.06) {
    const gain = Math.min(12.0, 0.10 / rms);
    for (let i = 0; i < pcm.length; i++) {
      const v = pcm[i] * gain;
      pcm[i] = v > 0.98 ? 0.98 : v < -0.98 ? -0.98 : v;
    }
  }

  const audioPtr = asrWasm.tinyasr_alloc(pcm.length * 4);
  const langsBuf = asrPutCString(msg.langsCsv || '');
  let filePtr = 0;
  try {
    new Float32Array(asrMem.buffer, audioPtr, pcm.length).set(pcm);
    const beam = msg.beam || 4;
    filePtr = asrWasm.tinyasr_file_new(modelPtr, audioPtr, pcm.length, langsBuf[0], beam);
    if (!filePtr) throw new Error('tinyasr_file_new failed');
    const allWords = [];
    for (let piecePtr; (piecePtr = asrWasm.tinyasr_file_next(filePtr)); ) {
      const pieceJson = asrReadCString(piecePtr);
      const pieceWords = JSON.parse(pieceJson);
      for (const w of pieceWords) allWords.push(w);
    }
    const lang = asrReadCString(asrWasm.tinyasr_file_lang(filePtr));
    let score = null;
    if (typeof asrWasm.tinyasr_file_mean_logp === 'function') {
      const rawScore = asrWasm.tinyasr_file_mean_logp(filePtr);
      if (Number.isFinite(rawScore)) score = rawScore;
    }
    return {
      ok: true,
      text: joinWords(allWords).trim(),
      lang,
      score,
      words: allWords,
    };
  } finally {
    if (filePtr) asrWasm.tinyasr_file_free(filePtr);
    asrFree(langsBuf);
    asrWasm.tinyasr_dealloc(audioPtr, pcm.length * 4);
  }
}

function normalizeLiveEvents(rawEvents, lang) {
  const out = [];
  for (const ev of rawEvents || []) {
    if (!ev) continue;
    if (ev.type === 'commit') {
      out.push({ type: 'commit', text: joinWords(ev.words), words: ev.words || [] });
    } else if (ev.type === 'replace') {
      out.push({ type: 'replace', text: joinWords(ev.words), words: ev.words || [] });
    } else if (ev.type === 'partial') {
      const combined = [...(ev.open || []), ...(ev.tail || [])];
      out.push({
        type: 'partial',
        text: joinWords(combined),
        words: combined,
      });
    } else if (ev.type === 'language') {
      out.push({ type: 'language', lang: ev.lang || '' });
    }
  }
  return { ok: true, lang: lang || '', events: out };
}

async function handleLiveStart(msg) {
  const modelPtr = await ensureAsrModelLoaded(msg.packId, msg.wasmBaseUrl);
  if (liveSessionPtr) {
    asrWasm.tinyasr_session_free(liveSessionPtr);
    liveSessionPtr = 0;
  }
  const langsBuf = asrPutCString(msg.langsCsv || '');
  const startBuf = msg.startLang ? asrPutCString(msg.startLang) : null;
  try {
    const beam = msg.beam || 1;
    liveSessionPtr = asrWasm.tinyasr_session_new(
      modelPtr,
      langsBuf[0],
      startBuf ? startBuf[0] : 0,
      asrWasm.tinyasr_clock(),
      beam,
      1,
    );
    if (!liveSessionPtr) throw new Error('tinyasr_session_new failed');
    livePackId = msg.packId;
    return { ok: true };
  } finally {
    asrFree(langsBuf);
    if (startBuf) asrFree(startBuf);
  }
}

function handleLivePush(msg) {
  if (!liveSessionPtr || !asrWasm) {
    return { ok: true, lang: '', events: [] };
  }
  let f32;
  if (msg.pcmI16) {
    const i16 = new Int16Array(msg.pcmI16);
    f32 = new Float32Array(i16.length);
    for (let i = 0; i < i16.length; i++) f32[i] = i16[i] / 32768.0;
  } else if (msg.pcm) {
    f32 = msg.pcm instanceof Float32Array ? msg.pcm : new Float32Array(msg.pcm);
  } else {
    return { ok: true, lang: '', events: [] };
  }
  if (f32.length === 0) return { ok: true, lang: '', events: [] };

  const audioPtr = asrWasm.tinyasr_alloc(f32.length * 4);
  try {
    new Float32Array(asrMem.buffer, audioPtr, f32.length).set(f32);
    const evStr = asrReadCString(asrWasm.tinyasr_session_push(liveSessionPtr, audioPtr, f32.length));
    const lang = asrReadCString(asrWasm.tinyasr_session_lang(liveSessionPtr));
    return normalizeLiveEvents(evStr ? JSON.parse(evStr) : [], lang);
  } finally {
    asrWasm.tinyasr_dealloc(audioPtr, f32.length * 4);
  }
}

function handleLiveFinish() {
  if (!liveSessionPtr || !asrWasm) {
    return { ok: true, lang: '', events: [] };
  }
  try {
    const evStr = asrReadCString(asrWasm.tinyasr_session_finish(liveSessionPtr));
    const lang = asrReadCString(asrWasm.tinyasr_session_lang(liveSessionPtr));
    return normalizeLiveEvents(evStr ? JSON.parse(evStr) : [], lang);
  } finally {
    asrWasm.tinyasr_session_free(liveSessionPtr);
    liveSessionPtr = 0;
    livePackId = null;
  }
}

function handleLiveCancel() {
  if (liveSessionPtr && asrWasm) {
    asrWasm.tinyasr_session_free(liveSessionPtr);
    liveSessionPtr = 0;
    livePackId = null;
  }
  return { ok: true };
}

self.onmessage = async (event) => {
  const msg = event.data || {};
  const id = msg.id;
  try {
    let result;
    switch (msg.type) {
      case 'listInstalled':
        result = { ok: true, items: await listInstalledAssets() };
        break;
      case 'downloadAsset':
        result = await downloadAsset(msg);
        break;
      case 'cancelDownload': {
        const ctrl = activeAbortControllers.get(msg.filename);
        if (ctrl) ctrl.abort();
        result = { ok: true };
        break;
      }
      case 'deleteAsset':
        result = await deleteAsset(msg.filename);
        break;
      case 'detectLanguage':
        result = await handleDetectLanguage(msg);
        break;
      case 'transcribePcm':
        result = await handleTranscribePcm(msg);
        break;
      case 'liveStart':
        result = await handleLiveStart(msg);
        break;
      case 'livePush':
        result = handleLivePush(msg);
        break;
      case 'liveFinish':
        result = handleLiveFinish();
        break;
      case 'liveCancel':
        result = handleLiveCancel();
        break;
      default:
        result = { ok: false, error: `Unknown command: ${msg.type}` };
    }
    self.postMessage({ type: 'response', id, result });
  } catch (err) {
    self.postMessage({
      type: 'response',
      id,
      result: { ok: false, error: err && err.message ? err.message : String(err) },
    });
  }
};
