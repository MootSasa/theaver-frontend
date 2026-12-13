import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'on_device_stt_engine.dart';
import 'on_device_stt_models.dart';

// ---- Native C-ABI typedefs matching frontend/native/theaver_asr/include/theaver_asr.h ----

typedef _VersionC = ffi.Uint32 Function();
typedef _VersionDart = int Function();

typedef _StringFreeC = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _StringFreeDart = void Function(ffi.Pointer<Utf8>);

typedef _LidLoadC = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Size,
  ffi.Pointer<Utf8>,
  ffi.Size,
);
typedef _LidLoadDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Uint8>,
  int,
  ffi.Pointer<Utf8>,
  int,
);

typedef _LidFreeC = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _LidFreeDart = void Function(ffi.Pointer<ffi.Void>);

typedef _LidDetectPcmC = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Float>,
  ffi.Size,
  ffi.Uint32,
  ffi.Pointer<Utf8>,
  ffi.Int32,
);
typedef _LidDetectPcmDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Float>,
  int,
  int,
  ffi.Pointer<Utf8>,
  int,
);

typedef _DecodeFileC = ffi.Int32 Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Pointer<ffi.Float>>,
  ffi.Pointer<ffi.Size>,
  ffi.Pointer<Utf8>,
  ffi.Size,
);
typedef _DecodeFileDart = int Function(
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Pointer<ffi.Float>>,
  ffi.Pointer<ffi.Size>,
  ffi.Pointer<Utf8>,
  int,
);

typedef _FreePcmC = ffi.Void Function(ffi.Pointer<ffi.Float>, ffi.Size);
typedef _FreePcmDart = void Function(ffi.Pointer<ffi.Float>, int);

typedef _ModelsLoadC = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Size,
  ffi.Pointer<ffi.Uint8>,
  ffi.Size,
  ffi.Pointer<ffi.Uint8>,
  ffi.Size,
  ffi.Uint32,
  ffi.Pointer<Utf8>,
  ffi.Size,
);
typedef _ModelsLoadDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Uint8>,
  int,
  ffi.Pointer<ffi.Uint8>,
  int,
  ffi.Pointer<ffi.Uint8>,
  int,
  int,
  ffi.Pointer<Utf8>,
  int,
);

typedef _ModelsFreeC = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _ModelsFreeDart = void Function(ffi.Pointer<ffi.Void>);

typedef _TranscribePcmC = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Float>,
  ffi.Size,
  ffi.Pointer<Utf8>,
  ffi.Uint32,
);
typedef _TranscribePcmDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Float>,
  int,
  ffi.Pointer<Utf8>,
  int,
);

typedef _SessionNewC = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  ffi.Uint32,
  ffi.Int32,
);
typedef _SessionNewDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<Utf8>,
  int,
  int,
);

typedef _SessionPushI16C = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Int16>,
  ffi.Size,
);
typedef _SessionPushI16Dart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Int16>,
  int,
);

typedef _SessionFinishC = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);
typedef _SessionFinishDart = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);

typedef _SessionFreeC = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _SessionFreeDart = void Function(ffi.Pointer<ffi.Void>);

ffi.DynamicLibrary? _tryOpenTheaverAsrLibrary() {
  try {
    if (Platform.isIOS) {
      final proc = ffi.DynamicLibrary.process();
      if (proc.providesSymbol('theaver_asr_version')) {
        return proc;
      }
      return null;
    }
    if (Platform.isAndroid) {
      return ffi.DynamicLibrary.open('libtheaver_asr.so');
    }
    if (Platform.isMacOS) {
      final candidates = <String>[
        'libtheaver_asr.dylib',
        p.join(
          p.dirname(Platform.resolvedExecutable),
          '..',
          'Frameworks',
          'libtheaver_asr.dylib',
        ),
      ];
      for (final c in candidates) {
        try {
          return ffi.DynamicLibrary.open(c);
        } catch (_) {}
      }
      final proc = ffi.DynamicLibrary.process();
      if (proc.providesSymbol('theaver_asr_version')) return proc;
      return null;
    }
    if (Platform.isWindows) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      for (final c in <String>[
        p.join(exeDir, 'theaver_asr.dll'),
        'theaver_asr.dll',
      ]) {
        try {
          return ffi.DynamicLibrary.open(c);
        } catch (_) {}
      }
      return null;
    }
    if (Platform.isLinux) {
      final exeDir = p.dirname(Platform.resolvedExecutable);
      for (final c in <String>[
        p.join(exeDir, 'lib', 'libtheaver_asr.so'),
        'libtheaver_asr.so',
        p.join(
          Directory.current.path,
          'native',
          'theaver_asr',
          'target',
          'release',
          'libtheaver_asr.so',
        ),
      ]) {
        try {
          return ffi.DynamicLibrary.open(c);
        } catch (_) {}
      }
      return null;
    }
  } catch (e) {
    debugPrint('[OnDeviceSttNative] DynamicLibrary open failed: $e');
  }
  return null;
}

class _TheaverAsrBindings {
  final ffi.DynamicLibrary lib;
  late final _VersionDart version;
  late final _StringFreeDart stringFree;
  late final _LidLoadDart lidLoad;
  late final _LidFreeDart lidFree;
  late final _LidDetectPcmDart lidDetectPcm;
  late final _DecodeFileDart decodeFilePcm16k;
  late final _FreePcmDart freePcm;
  late final _ModelsLoadDart modelsLoad;
  late final _ModelsFreeDart modelsFree;
  late final _TranscribePcmDart transcribePcm;
  late final _SessionNewDart sessionNew;
  late final _SessionPushI16Dart sessionPushI16;
  late final _SessionFinishDart sessionFinish;
  late final _SessionFreeDart sessionFree;

  _TheaverAsrBindings(this.lib) {
    version = lib.lookupFunction<_VersionC, _VersionDart>('theaver_asr_version');
    stringFree = lib.lookupFunction<_StringFreeC, _StringFreeDart>(
      'theaver_asr_string_free',
    );
    lidLoad = lib.lookupFunction<_LidLoadC, _LidLoadDart>('theaver_lid_load');
    lidFree = lib.lookupFunction<_LidFreeC, _LidFreeDart>('theaver_lid_free');
    lidDetectPcm = lib.lookupFunction<_LidDetectPcmC, _LidDetectPcmDart>(
      'theaver_lid_detect_pcm',
    );
    decodeFilePcm16k = lib.lookupFunction<_DecodeFileC, _DecodeFileDart>(
      'theaver_asr_decode_file_pcm16k',
    );
    freePcm = lib.lookupFunction<_FreePcmC, _FreePcmDart>(
      'theaver_asr_free_pcm',
    );
    modelsLoad = lib.lookupFunction<_ModelsLoadC, _ModelsLoadDart>(
      'theaver_asr_models_load',
    );
    modelsFree = lib.lookupFunction<_ModelsFreeC, _ModelsFreeDart>(
      'theaver_asr_models_free',
    );
    transcribePcm = lib.lookupFunction<_TranscribePcmC, _TranscribePcmDart>(
      'theaver_asr_transcribe_pcm',
    );
    sessionNew = lib.lookupFunction<_SessionNewC, _SessionNewDart>(
      'theaver_asr_session_new',
    );
    sessionPushI16 = lib.lookupFunction<_SessionPushI16C, _SessionPushI16Dart>(
      'theaver_asr_session_push_i16',
    );
    sessionFinish = lib.lookupFunction<_SessionFinishC, _SessionFinishDart>(
      'theaver_asr_session_finish',
    );
    sessionFree = lib.lookupFunction<_SessionFreeC, _SessionFreeDart>(
      'theaver_asr_session_free',
    );
  }

  String takeOwnedJson(ffi.Pointer<Utf8> ptr) {
    if (ptr == ffi.nullptr) return '';
    try {
      return ptr.toDartString();
    } finally {
      stringFree(ptr);
    }
  }
}

/// Persistent background isolate entry point owning all native FFI pointers so
/// UI frames are never blocked by model loading, decoding, LID, or inference.
void _asrWorkerIsolateMain(SendPort mainSendPort) {
  final receivePort = ReceivePort();
  mainSendPort.send(receivePort.sendPort);

  final lib = _tryOpenTheaverAsrLibrary();
  final _TheaverAsrBindings? bindings =
      lib != null ? _TheaverAsrBindings(lib) : null;

  ffi.Pointer<ffi.Void> lidPtr = ffi.nullptr;
  String? loadedLidPath;
  ffi.Pointer<ffi.Void> asrModelsPtr = ffi.nullptr;
  String? loadedAsrKey;
  ffi.Pointer<ffi.Void> liveSessionPtr = ffi.nullptr;

  // Cache most recently decoded file PCM briefly so detectLanguage -> transcribe
  // on the exact same voice note decodes the audio container only once!
  String? cachedPcmPath;
  ffi.Pointer<ffi.Float> cachedPcmPtr = ffi.nullptr;
  int cachedPcmLen = 0;

  void clearCachedPcm() {
    if (bindings != null && cachedPcmPtr != ffi.nullptr) {
      bindings.freePcm(cachedPcmPtr, cachedPcmLen);
    }
    cachedPcmPtr = ffi.nullptr;
    cachedPcmLen = 0;
    cachedPcmPath = null;
  }

  void closeLiveSession() {
    if (bindings != null && liveSessionPtr != ffi.nullptr) {
      bindings.sessionFree(liveSessionPtr);
    }
    liveSessionPtr = ffi.nullptr;
  }

  void unloadAll() {
    closeLiveSession();
    clearCachedPcm();
    if (bindings != null && asrModelsPtr != ffi.nullptr) {
      bindings.modelsFree(asrModelsPtr);
    }
    asrModelsPtr = ffi.nullptr;
    loadedAsrKey = null;
    if (bindings != null && lidPtr != ffi.nullptr) {
      bindings.lidFree(lidPtr);
    }
    lidPtr = ffi.nullptr;
    loadedLidPath = null;
  }

  Timer? idleUnloadTimer;
  void bumpIdleTimer() {
    idleUnloadTimer?.cancel();
    idleUnloadTimer = Timer(const Duration(minutes: 3), () {
      if (liveSessionPtr == ffi.nullptr) {
        unloadAll();
      }
    });
  }

  String? ensureDecodedFile(String filePath) {
    if (bindings == null) return 'Native theaver_asr library unavailable';
    if (cachedPcmPath == filePath && cachedPcmPtr != ffi.nullptr) {
      return null;
    }
    clearCachedPcm();
    final pathPtr = filePath.toNativeUtf8();
    final outPcmPtr = calloc<ffi.Pointer<ffi.Float>>();
    final outLenPtr = calloc<ffi.Size>();
    final errBuf = calloc<ffi.Uint8>(512).cast<Utf8>();
    try {
      final rc = bindings.decodeFilePcm16k(
        pathPtr,
        outPcmPtr,
        outLenPtr,
        errBuf,
        512,
      );
      if (rc != 0) {
        final err = errBuf.toDartString();
        return err.isNotEmpty ? err : 'Failed to decode audio file';
      }
      cachedPcmPtr = outPcmPtr.value;
      cachedPcmLen = outLenPtr.value;
      cachedPcmPath = filePath;
      return null;
    } finally {
      calloc.free(pathPtr);
      calloc.free(outPcmPtr);
      calloc.free(outLenPtr);
      calloc.free(errBuf);
    }
  }

  String? ensureLidLoaded(String lidPath) {
    if (bindings == null) return 'Native theaver_asr library unavailable';
    if (lidPtr != ffi.nullptr && loadedLidPath == lidPath) return null;
    if (lidPtr != ffi.nullptr) {
      bindings.lidFree(lidPtr);
      lidPtr = ffi.nullptr;
      loadedLidPath = null;
    }
    final file = File(lidPath);
    if (!file.existsSync()) return 'tinylid model file not found';
    final bytes = file.readAsBytesSync();
    final nativeBuf = calloc<ffi.Uint8>(bytes.length);
    final errBuf = calloc<ffi.Uint8>(256).cast<Utf8>();
    try {
      nativeBuf.asTypedList(bytes.length).setAll(0, bytes);
      lidPtr = bindings.lidLoad(nativeBuf, bytes.length, errBuf, 256);
      if (lidPtr == ffi.nullptr) {
        final err = errBuf.toDartString();
        return err.isNotEmpty ? err : 'tinylid_load failed';
      }
      loadedLidPath = lidPath;
      return null;
    } finally {
      calloc.free(nativeBuf);
      calloc.free(errBuf);
    }
  }

  String? ensureAsrLoaded({
    required String asrPath,
    required String vadPath,
    String? paraPath,
  }) {
    if (bindings == null) return 'Native theaver_asr library unavailable';
    final cacheKey = '$asrPath|$vadPath|${paraPath ?? ''}';
    if (asrModelsPtr != ffi.nullptr && loadedAsrKey == cacheKey) return null;

    closeLiveSession();
    if (asrModelsPtr != ffi.nullptr) {
      bindings.modelsFree(asrModelsPtr);
      asrModelsPtr = ffi.nullptr;
      loadedAsrKey = null;
    }

    final asrFile = File(asrPath);
    final vadFile = File(vadPath);
    if (!asrFile.existsSync()) return 'Language pack file not found';
    if (!vadFile.existsSync()) return 'VAD model file not found';

    final asrBytes = asrFile.readAsBytesSync();
    final vadBytes = vadFile.readAsBytesSync();
    Uint8List? paraBytes;
    if (paraPath != null && paraPath.isNotEmpty) {
      final pf = File(paraPath);
      if (pf.existsSync()) {
        paraBytes = pf.readAsBytesSync();
      }
    }

    final asrBuf = calloc<ffi.Uint8>(asrBytes.length);
    final vadBuf = calloc<ffi.Uint8>(vadBytes.length);
    final paraBuf = paraBytes != null && paraBytes.isNotEmpty
        ? calloc<ffi.Uint8>(paraBytes.length)
        : ffi.nullptr;
    final errBuf = calloc<ffi.Uint8>(256).cast<Utf8>();

    try {
      asrBuf.asTypedList(asrBytes.length).setAll(0, asrBytes);
      vadBuf.asTypedList(vadBytes.length).setAll(0, vadBytes);
      if (paraBuf != ffi.nullptr && paraBytes != null) {
        paraBuf.asTypedList(paraBytes.length).setAll(0, paraBytes);
      }
      final cores = Platform.numberOfProcessors;
      final threads = cores >= 6 ? 4 : (cores >= 3 ? 2 : 1);
      asrModelsPtr = bindings.modelsLoad(
        asrBuf,
        asrBytes.length,
        vadBuf,
        vadBytes.length,
        paraBuf,
        paraBytes?.length ?? 0,
        threads,
        errBuf,
        256,
      );
      if (asrModelsPtr == ffi.nullptr) {
        final err = errBuf.toDartString();
        return err.isNotEmpty ? err : 'tinyasr_load failed';
      }
      loadedAsrKey = cacheKey;
      return null;
    } finally {
      calloc.free(asrBuf);
      calloc.free(vadBuf);
      if (paraBuf != ffi.nullptr) calloc.free(paraBuf);
      calloc.free(errBuf);
    }
  }

  receivePort.listen((dynamic rawMsg) {
    if (rawMsg is! Map) return;
    final SendPort replyPort = rawMsg['reply'] as SendPort;
    final String cmd = (rawMsg['cmd'] ?? '').toString();

    try {
      bumpIdleTimer();
      if (bindings == null && cmd != 'unload') {
        replyPort.send(<String, dynamic>{
          'ok': false,
          'error': 'Native theaver_asr library is not bundled in this build',
        });
        return;
      }

      switch (cmd) {
        case 'detectLanguage':
          final filePath = (rawMsg['filePath'] ?? '').toString();
          final lidPath = (rawMsg['lidPath'] ?? '').toString();
          final allowedCsv = (rawMsg['allowedCsv'] ?? '').toString();
          final exact = rawMsg['exact'] == true;

          final decErr = ensureDecodedFile(filePath);
          if (decErr != null) {
            replyPort.send(<String, dynamic>{'ok': false, 'error': decErr});
            return;
          }
          if (cachedPcmLen == 0) {
            replyPort.send(<String, dynamic>{
              'ok': true,
              'lang': '',
              'prob': 0.0,
            });
            return;
          }
          final lidErr = ensureLidLoaded(lidPath);
          if (lidErr != null) {
            replyPort.send(<String, dynamic>{'ok': false, 'error': lidErr});
            return;
          }
          final allowedPtr =
              allowedCsv.isNotEmpty ? allowedCsv.toNativeUtf8() : ffi.nullptr;
          try {
            final jsonStr = bindings!.takeOwnedJson(
              bindings.lidDetectPcm(
                lidPtr,
                cachedPcmPtr,
                cachedPcmLen,
                16000,
                allowedPtr,
                exact ? 1 : 0,
              ),
            );
            replyPort.send(jsonDecode(jsonStr));
          } finally {
            if (allowedPtr != ffi.nullptr) calloc.free(allowedPtr);
          }
          break;

        case 'detectLanguagePcm16':
          final lidPath = (rawMsg['lidPath'] ?? '').toString();
          final allowedCsv = (rawMsg['allowedCsv'] ?? '').toString();
          final exact = rawMsg['exact'] == true;
          final TransferableTypedData? ttd =
              rawMsg['pcm'] as TransferableTypedData?;
          if (ttd == null) {
            replyPort.send(<String, dynamic>{
              'ok': true,
              'lang': '',
              'prob': 0.0,
              'top': const [],
            });
            return;
          }
          final byteData = ttd.materialize().asUint8List();
          final sampleCount = byteData.lengthInBytes ~/ 2;
          if (sampleCount <= 0) {
            replyPort.send(<String, dynamic>{
              'ok': true,
              'lang': '',
              'prob': 0.0,
              'top': const [],
            });
            return;
          }
          final lidErr = ensureLidLoaded(lidPath);
          if (lidErr != null) {
            replyPort.send(<String, dynamic>{'ok': false, 'error': lidErr});
            return;
          }
          final bd = ByteData.sublistView(byteData);
          final f32Ptr = calloc<ffi.Float>(sampleCount);
          final allowedPtr =
              allowedCsv.isNotEmpty ? allowedCsv.toNativeUtf8() : ffi.nullptr;
          try {
            final f32View = f32Ptr.asTypedList(sampleCount);
            for (int i = 0; i < sampleCount; i++) {
              f32View[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
            }
            final jsonStr = bindings!.takeOwnedJson(
              bindings.lidDetectPcm(
                lidPtr,
                f32Ptr,
                sampleCount,
                16000,
                allowedPtr,
                exact ? 1 : 0,
              ),
            );
            replyPort.send(jsonDecode(jsonStr));
          } finally {
            calloc.free(f32Ptr);
            if (allowedPtr != ffi.nullptr) calloc.free(allowedPtr);
          }
          break;

        case 'transcribe':
          final filePath = (rawMsg['filePath'] ?? '').toString();
          final asrPath = (rawMsg['asrPath'] ?? '').toString();
          final vadPath = (rawMsg['vadPath'] ?? '').toString();
          final paraPath = rawMsg['paraPath']?.toString();
          final langsCsv = (rawMsg['langsCsv'] ?? '').toString();
          final beam = (rawMsg['beam'] as int?) ?? 4;

          final decErr = ensureDecodedFile(filePath);
          if (decErr != null) {
            replyPort.send(<String, dynamic>{'ok': false, 'error': decErr});
            return;
          }
          if (cachedPcmLen == 0) {
            replyPort.send(<String, dynamic>{
              'ok': true,
              'text': '',
              'lang': '',
            });
            return;
          }
          final loadErr = ensureAsrLoaded(
            asrPath: asrPath,
            vadPath: vadPath,
            paraPath: paraPath,
          );
          if (loadErr != null) {
            replyPort.send(<String, dynamic>{'ok': false, 'error': loadErr});
            return;
          }
          final langsPtr =
              langsCsv.isNotEmpty ? langsCsv.toNativeUtf8() : ffi.nullptr;
          try {
            final jsonStr = bindings!.takeOwnedJson(
              bindings.transcribePcm(
                asrModelsPtr,
                cachedPcmPtr,
                cachedPcmLen,
                langsPtr,
                beam,
              ),
            );
            replyPort.send(jsonDecode(jsonStr));
          } finally {
            if (langsPtr != ffi.nullptr) calloc.free(langsPtr);
          }
          break;

        case 'liveStart':
          final asrPath = (rawMsg['asrPath'] ?? '').toString();
          final vadPath = (rawMsg['vadPath'] ?? '').toString();
          final paraPath = rawMsg['paraPath']?.toString();
          final langsCsv = (rawMsg['langsCsv'] ?? '').toString();
          final startLang = (rawMsg['startLang'] ?? '').toString();
          final beam = (rawMsg['beam'] as int?) ?? 1;
          final lowCpu = rawMsg['lowCpu'] == true;

          final loadErr = ensureAsrLoaded(
            asrPath: asrPath,
            vadPath: vadPath,
            paraPath: paraPath,
          );
          if (loadErr != null) {
            replyPort.send(<String, dynamic>{'ok': false, 'error': loadErr});
            return;
          }
          closeLiveSession();
          final langsPtr =
              langsCsv.isNotEmpty ? langsCsv.toNativeUtf8() : ffi.nullptr;
          final startPtr =
              startLang.isNotEmpty ? startLang.toNativeUtf8() : ffi.nullptr;
          try {
            liveSessionPtr = bindings!.sessionNew(
              asrModelsPtr,
              langsPtr,
              startPtr,
              beam,
              lowCpu ? 1 : 0,
            );
            replyPort.send(<String, dynamic>{
              'ok': liveSessionPtr != ffi.nullptr,
            });
          } finally {
            if (langsPtr != ffi.nullptr) calloc.free(langsPtr);
            if (startPtr != ffi.nullptr) calloc.free(startPtr);
          }
          break;

        case 'livePush':
          if (liveSessionPtr == ffi.nullptr) {
            replyPort.send(<String, dynamic>{'ok': true, 'events': const []});
            return;
          }
          final TransferableTypedData? ttd =
              rawMsg['pcm'] as TransferableTypedData?;
          if (ttd == null) {
            replyPort.send(<String, dynamic>{'ok': true, 'events': const []});
            return;
          }
          final byteData = ttd.materialize().asUint8List();
          final sampleCount = byteData.lengthInBytes ~/ 2;
          if (sampleCount <= 0) {
            replyPort.send(<String, dynamic>{'ok': true, 'events': const []});
            return;
          }
          final i16Ptr = calloc<ffi.Int16>(sampleCount);
          try {
            final dstBytes = i16Ptr.cast<ffi.Uint8>().asTypedList(
                  sampleCount * 2,
                );
            dstBytes.setRange(0, sampleCount * 2, byteData);
            final jsonStr = bindings!.takeOwnedJson(
              bindings.sessionPushI16(liveSessionPtr, i16Ptr, sampleCount),
            );
            replyPort.send(jsonDecode(jsonStr));
          } finally {
            calloc.free(i16Ptr);
          }
          break;

        case 'liveFinish':
          if (liveSessionPtr == ffi.nullptr) {
            replyPort.send(<String, dynamic>{'ok': true, 'events': const []});
            return;
          }
          try {
            final jsonStr = bindings!.takeOwnedJson(
              bindings.sessionFinish(liveSessionPtr),
            );
            replyPort.send(jsonDecode(jsonStr));
          } finally {
            closeLiveSession();
          }
          break;

        case 'liveCancel':
          closeLiveSession();
          replyPort.send(<String, dynamic>{'ok': true});
          break;

        case 'unload':
          unloadAll();
          replyPort.send(<String, dynamic>{'ok': true});
          break;

        default:
          replyPort.send(<String, dynamic>{
            'ok': false,
            'error': 'Unknown worker command: $cmd',
          });
      }
    } catch (e) {
      replyPort.send(<String, dynamic>{'ok': false, 'error': e.toString()});
    }
  });
}

class _NativeOnDeviceSttEngine extends OnDeviceSttEngine {
  bool? _availabilityCache;
  String? _unavailableReason;
  SendPort? _workerSendPort;
  Future<SendPort>? _workerInitFuture;

  @override
  bool get isAvailable {
    if (_availabilityCache != null) return _availabilityCache!;
    final lib = _tryOpenTheaverAsrLibrary();
    if (lib != null) {
      _availabilityCache = true;
      _unavailableReason = null;
    } else {
      _availabilityCache = false;
      _unavailableReason =
          'Нативная библиотека theaver_asr не найдена в этой сборке';
    }
    return _availabilityCache!;
  }

  @override
  String? get unavailableReason {
    isAvailable;
    return _unavailableReason;
  }

  Future<SendPort> _ensureWorker() async {
    if (_workerSendPort != null) return _workerSendPort!;
    if (_workerInitFuture != null) return _workerInitFuture!;

    final completer = Completer<SendPort>();
    _workerInitFuture = completer.future;
    final handshake = ReceivePort();
    handshake.listen((dynamic message) {
      if (message is SendPort && !completer.isCompleted) {
        _workerSendPort = message;
        handshake.close();
        completer.complete(message);
      }
    });
    await Isolate.spawn(_asrWorkerIsolateMain, handshake.sendPort);
    return completer.future;
  }

  Future<Map<String, dynamic>> _callWorker(Map<String, dynamic> payload) async {
    final port = await _ensureWorker();
    final reply = ReceivePort();
    payload['reply'] = reply.sendPort;
    port.send(payload);
    final dynamic response = await reply.first;
    reply.close();
    if (response is Map) {
      return Map<String, dynamic>.from(response);
    }
    return const <String, dynamic>{
      'ok': false,
      'error': 'Unexpected worker response',
    };
  }

  List<OnDeviceSttLiveEvent> _parseLiveEvents(Map<String, dynamic> resp) {
    final raw = resp['events'];
    if (raw is! List) return const <OnDeviceSttLiveEvent>[];
    final out = <OnDeviceSttLiveEvent>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final typeStr = (item['type'] ?? '').toString();
      switch (typeStr) {
        case 'commit':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.commit,
              text: (item['text'] ?? '').toString(),
              words: SttTimedWord.listFromJson(item['words']),
            ),
          );
          break;
        case 'replace':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.replace,
              text: (item['text'] ?? '').toString(),
              words: SttTimedWord.listFromJson(item['words']),
            ),
          );
          break;
        case 'partial':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.partial,
              text: (item['text'] ?? '').toString(),
              words: SttTimedWord.listFromJson(item['words']),
            ),
          );
          break;
        case 'language':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.language,
              text: (item['lang'] ?? '').toString(),
              language: (item['lang'] ?? '').toString(),
            ),
          );
          break;
      }
    }
    return out;
  }

  @override
  Future<OnDeviceSttLidResult> detectLanguage({
    required String mediaPathOrUrl,
    required String lidModelPath,
    Map<String, String>? httpHeaders,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async {
    if (!isAvailable) {
      return OnDeviceSttLidResult(ok: false, error: unavailableReason);
    }
    final resp = await _callWorker(<String, dynamic>{
      'cmd': 'detectLanguage',
      'filePath': mediaPathOrUrl,
      'lidPath': lidModelPath,
      'allowedCsv': (allowedLanguages ?? const <String>[]).join(','),
      'exact': exact,
    });
    if (resp['ok'] != true) {
      return OnDeviceSttLidResult(
        ok: false,
        error: resp['error']?.toString() ?? 'Language detection failed',
      );
    }
    return OnDeviceSttLidResult(
      ok: true,
      language: (resp['lang'] ?? '').toString(),
      probability: (resp['prob'] is num) ? (resp['prob'] as num).toDouble() : 0,
      top: OnDeviceSttLidResult.parseTop(resp['top']),
    );
  }

  @override
  Future<OnDeviceSttLidResult> detectLanguageFromPcm16({
    required Uint8List pcm16Bytes,
    required String lidModelPath,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async {
    if (!isAvailable) {
      return OnDeviceSttLidResult(ok: false, error: unavailableReason);
    }
    if (pcm16Bytes.length < 4) {
      return const OnDeviceSttLidResult(ok: true);
    }
    final resp = await _callWorker(<String, dynamic>{
      'cmd': 'detectLanguagePcm16',
      'pcm': TransferableTypedData.fromList(<Uint8List>[pcm16Bytes]),
      'lidPath': lidModelPath,
      'allowedCsv': (allowedLanguages ?? const <String>[]).join(','),
      'exact': exact,
    });
    if (resp['ok'] != true) {
      return OnDeviceSttLidResult(
        ok: false,
        error: resp['error']?.toString() ?? 'Language detection failed',
      );
    }
    return OnDeviceSttLidResult(
      ok: true,
      language: (resp['lang'] ?? '').toString(),
      probability: (resp['prob'] is num) ? (resp['prob'] as num).toDouble() : 0,
      top: OnDeviceSttLidResult.parseTop(resp['top']),
    );
  }

  @override
  Future<OnDeviceSttTranscript> transcribe({
    required String mediaPathOrUrl,
    required String packId,
    required String asrModelPath,
    required String vadModelPath,
    String? paraModelPath,
    Map<String, String>? httpHeaders,
    List<String>? languages,
    int beam = 4,
  }) async {
    if (!isAvailable) {
      return OnDeviceSttTranscript(ok: false, error: unavailableReason);
    }
    final resp = await _callWorker(<String, dynamic>{
      'cmd': 'transcribe',
      'filePath': mediaPathOrUrl,
      'asrPath': asrModelPath,
      'vadPath': vadModelPath,
      'paraPath': paraModelPath,
      'langsCsv': (languages ?? const <String>[]).join(','),
      'beam': beam,
    });
    if (resp['ok'] != true) {
      return OnDeviceSttTranscript(
        ok: false,
        error: resp['error']?.toString() ?? 'On-device transcription failed',
      );
    }
    final rawScore = resp['score'];
    return OnDeviceSttTranscript(
      ok: true,
      text: (resp['text'] ?? '').toString(),
      language: (resp['lang'] ?? '').toString(),
      score: rawScore is num ? rawScore.toDouble() : null,
      words: SttTimedWord.listFromJson(resp['words']),
    );
  }

  @override
  Future<bool> startLiveSession({
    required String packId,
    required String asrModelPath,
    required String vadModelPath,
    String? paraModelPath,
    List<String>? languages,
    String? startLang,
    int beam = 1,
    bool lowCpu = false,
  }) async {
    if (!isAvailable) return false;
    final resp = await _callWorker(<String, dynamic>{
      'cmd': 'liveStart',
      'asrPath': asrModelPath,
      'vadPath': vadModelPath,
      'paraPath': paraModelPath,
      'langsCsv': (languages ?? const <String>[]).join(','),
      'startLang': startLang ?? '',
      'beam': beam,
      'lowCpu': lowCpu,
    });
    return resp['ok'] == true;
  }

  @override
  Future<List<OnDeviceSttLiveEvent>> pushLivePcm16(Uint8List pcmBytes) async {
    if (!isAvailable || pcmBytes.isEmpty) return const <OnDeviceSttLiveEvent>[];
    final resp = await _callWorker(<String, dynamic>{
      'cmd': 'livePush',
      'pcm': TransferableTypedData.fromList(<Uint8List>[pcmBytes]),
    });
    return _parseLiveEvents(resp);
  }

  @override
  Future<List<OnDeviceSttLiveEvent>> finishLiveSession() async {
    if (!isAvailable) return const <OnDeviceSttLiveEvent>[];
    final resp = await _callWorker(<String, dynamic>{'cmd': 'liveFinish'});
    return _parseLiveEvents(resp);
  }

  @override
  Future<void> cancelLiveSession() async {
    if (_workerSendPort == null) return;
    await _callWorker(<String, dynamic>{'cmd': 'liveCancel'});
  }

  @override
  Future<void> unloadModels() async {
    if (_workerSendPort == null) return;
    await _callWorker(<String, dynamic>{'cmd': 'unload'});
  }
}

OnDeviceSttEngine createPlatformOnDeviceSttEngine() =>
    _NativeOnDeviceSttEngine();
