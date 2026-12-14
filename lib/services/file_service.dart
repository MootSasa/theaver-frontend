import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:open_file/open_file.dart';
import '../config/app_config.dart';
import 'auth_service.dart';
import 'cache_service.dart';
import 'media_cache_manager.dart';
import 'network_usage_service.dart';
import 'settings_service.dart';
import 'video_note_recorder_service.dart';

/// Service for handling file operations with MinIO backend
class FileService {
  final Dio _dio;
  final String baseUrl;

  FileService({
    String? baseUrl,
    Dio? dio,
  })  : baseUrl = baseUrl ?? AppConfig.baseUrl,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(minutes: 15),
              sendTimeout: const Duration(minutes: 15),
            ));

  /// Returns whether it is safe to copy [sourceFile] directly into the media
  /// cache under [result.url] without poisoning the cache with a wrong container
  /// (e.g. a server-transcoded `.mov`/`.webm` normalized to `.mp4`).
  static bool shouldSeedUploadedFile(File sourceFile, UploadResult result) {
    if (result.url.isEmpty) return false;
    if (result.asDocument) return true;
    final srcExt = path.extension(sourceFile.path).toLowerCase();
    final resPath = (Uri.tryParse(result.url)?.path ?? result.url).toLowerCase();
    final mime = result.mimeType.toLowerCase();
    if (mime.startsWith('video/') ||
        srcExt == '.mov' ||
        srcExt == '.webm' ||
        srcExt == '.mkv' ||
        srcExt == '.avi' ||
        srcExt == '.3gp' ||
        srcExt == '.m4v') {
      return srcExt == '.mp4' && resPath.endsWith('.mp4');
    }
    if (mime.startsWith('audio/')) {
      return srcExt.isNotEmpty && resPath.endsWith(srcExt);
    }
    return true;
  }

  /// Get authorization headers
  Future<Map<String, String>> _getHeaders() async {
    final token = await AuthService.getToken();
    return {
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static const Set<String> _compressibleImageExts = {
    '.jpg',
    '.jpeg',
    '.png',
    '.heic',
    '.heif',
    '.webp',
  };

  /// Compresses outgoing raster images according to the user's device-local
  /// `StorageSettings.compressImages` & `imageCompressionQuality` settings,
  /// recording saved bytes in [NetworkUsageService].
  Future<({File file, bool isTemp})> _maybeCompressImageForUpload(
    File source, {
    required bool compressImage,
  }) async {
    if (!compressImage || kIsWeb) {
      return (file: source, isTemp: false);
    }
    if (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS) {
      return (file: source, isTemp: false);
    }
    final storageSettings = SettingsService().storageSettings;
    if (!storageSettings.compressImages) {
      return (file: source, isTemp: false);
    }
    final ext = path.extension(source.path).toLowerCase();
    if (!_compressibleImageExts.contains(ext)) {
      return (file: source, isTemp: false);
    }
    try {
      final originalLen = await source.length();
      if (originalLen <= 150 * 1024) {
        return (file: source, isTemp: false);
      }
      final quality = storageSettings.imageCompressionQuality.clamp(20, 95);
      final tempDir = await getTemporaryDirectory();
      final outPath = path.join(
        tempDir.path,
        'theav_cmp_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      final compressedXFile = await FlutterImageCompress.compressAndGetFile(
        source.path,
        outPath,
        quality: quality,
        minWidth: 2048,
        minHeight: 2048,
        format: CompressFormat.jpeg,
      );
      if (compressedXFile == null) {
        return (file: source, isTemp: false);
      }
      final compressedFile = File(compressedXFile.path);
      if (!await compressedFile.exists()) {
        return (file: source, isTemp: false);
      }
      final compressedLen = await compressedFile.length();
      if (compressedLen > 0 && compressedLen < originalLen) {
        NetworkUsageService.instance.recordCompressionSavings(
          originalBytes: originalLen,
          compressedBytes: compressedLen,
        );
        return (file: compressedFile, isTemp: true);
      }
      try {
        await compressedFile.delete();
      } catch (_) {}
    } catch (_) {
      // Headless tests or unsupported platform codec — upload original cleanly.
    }
    return (file: source, isTemp: false);
  }

  static String _resolveUploadFileName(
    File originalFile,
    File uploadSource, {
    required bool wasCompressedToJpeg,
    String? overrideFileName,
  }) {
    final base = (overrideFileName != null && overrideFileName.trim().isNotEmpty)
        ? overrideFileName.trim()
        : path.basename(originalFile.path);
    if (!wasCompressedToJpeg) return base;
    final stem = path.basenameWithoutExtension(base);
    return stem.isNotEmpty ? '$stem.jpg' : path.basename(uploadSource.path);
  }

  /// Upload a file to the server
  ///
  /// [file] - The file to upload
  /// [onProgress] - Optional callback for upload progress (0.0 to 1.0)
  /// [onSendBytes] - Optional byte-level progress callback `(sentBytes, totalBytes)`
  Future<UploadResult> uploadFile(
    File file, {
    void Function(double progress)? onProgress,
    void Function(int sentBytes, int totalBytes)? onSendBytes,
    CancelToken? cancelToken,
    bool seedCache = true,
    bool allowDeleteTempSource = false,
    bool compressImage = true,
    bool asDocument = false,
    String? mediaKind,
    String? overrideFileName,
  }) {
    return _uploadFileInternal(
      file,
      onProgress: onProgress,
      onSendBytes: onSendBytes,
      cancelToken: cancelToken,
      seedCache: seedCache,
      allowDeleteTempSource: allowDeleteTempSource,
      compressImage: compressImage,
      asDocument: asDocument,
      mediaKind: mediaKind,
      overrideFileName: overrideFileName,
    );
  }

  Future<UploadResult> _uploadFileInternal(
    File file, {
    void Function(double progress)? onProgress,
    void Function(int sentBytes, int totalBytes)? onSendBytes,
    CancelToken? cancelToken,
    bool seedCache = true,
    bool allowDeleteTempSource = false,
    bool compressImage = true,
    bool asDocument = false,
    String? mediaKind,
    String? overrideFileName,
    int? trimStartMs,
    int? trimEndMs,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const FileUploadCancelledException();
    }

    final pendingTrim = (trimStartMs == null && trimEndMs == null)
        ? VideoNoteRecorderService.takePendingTrimRange(file.path)
        : null;
    final int? effTrimStartMs = trimStartMs ?? pendingTrim?.startMs;
    final int? effTrimEndMs = trimEndMs ?? pendingTrim?.endMs;
    final bool hasServerTrim =
        effTrimEndMs != null && effTrimEndMs > (effTrimStartMs ?? 0);
    final bool effectiveSeedCache = seedCache && !hasServerTrim;

    final multiSegments = VideoNoteRecorderService.takeRecordedSegments(file.path);
    if (multiSegments != null && multiSegments.length > 1) {
      return _uploadAndConcatVideoSegments(
        multiSegments,
        onProgress: onProgress,
        onSendBytes: onSendBytes,
        cancelToken: cancelToken,
        trimStartMs: effTrimStartMs,
        trimEndMs: effTrimEndMs,
      );
    }

    final prepared = await _maybeCompressImageForUpload(
      file,
      compressImage: compressImage && !asDocument,
    );
    final uploadSource = prepared.file;
    final fileName = _resolveUploadFileName(
      file,
      uploadSource,
      wasCompressedToJpeg: prepared.isTemp,
      overrideFileName: overrideFileName,
    );
    final fileLength = await uploadSource.length();

    // Automatically use 4 MB+ chunked upload for files > 8 MB so unlimited size
    // works reliably without choking Nginx rate limits.
    if (fileLength > 8 * 1024 * 1024) {
      try {
        return await _uploadSingleFileChunked(
          uploadSource,
          onProgress: onProgress,
          onSendBytes: onSendBytes,
          cancelToken: cancelToken,
          seedCache: effectiveSeedCache,
          allowDeleteTempSource: allowDeleteTempSource || prepared.isTemp,
          asDocument: asDocument,
          mediaKind: mediaKind,
          overrideFileName: fileName,
          trimStartMs: effTrimStartMs,
          trimEndMs: effTrimEndMs,
        );
      } finally {
        if (prepared.isTemp && await uploadSource.exists()) {
          try {
            await uploadSource.delete();
          } catch (_) {}
        }
      }
    }

    // Determine mime type from file extension
    final mimeType = _getMimeType(fileName);

    final formData = FormData.fromMap({
      'file': MultipartFile.fromStream(
        () => uploadSource.openRead(),
        fileLength,
        filename: fileName,
        contentType: MediaType.parse(mimeType),
      ),
      if (asDocument) 'as_document': 'true',
      if (mediaKind != null && mediaKind.trim().isNotEmpty)
        'media_kind': mediaKind.trim(),
      if (hasServerTrim) 'trim_start_ms': (effTrimStartMs ?? 0).toString(),
      if (hasServerTrim) 'trim_end_ms': effTrimEndMs.toString(),
    });

    try {
      final headers = await _getHeaders();
      final response = await _dio.post(
        '$baseUrl/api/files/upload',
        data: formData,
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          sendTimeout: const Duration(minutes: 15),
          receiveTimeout: const Duration(minutes: 15),
        ),
        onSendProgress: (sent, total) {
          final effTotal = fileLength > 0 ? fileLength : total;
          final clampedSent = effTotal > 0 ? sent.clamp(0, effTotal) : sent;
          if (effTotal > 0) {
            onSendBytes?.call(clampedSent, effTotal);
            // Leave final 4% until server FFmpeg normalization + MinIO store finish
            onProgress?.call(((clampedSent / effTotal) * 0.96).clamp(0.0, 0.96));
          }
        },
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        final result = UploadResult.fromJson(response.data);
        onSendBytes?.call(fileLength, fileLength);
        onProgress?.call(1.0);
        NetworkUsageService.instance.recordMediaTransfer(
          networkType: MediaCacheManager.instance.currentNetworkType,
          mediaCategory: CacheService.categorizeFile(uploadSource.path),
          sentBytes: fileLength,
        );
        if (effectiveSeedCache) {
          await MediaCacheManager.instance.seedCacheFromFile(
            result.url,
            uploadSource,
            deleteSourceIfTemp: allowDeleteTempSource || prepared.isTemp,
            preserveSourceExtension: !shouldSeedUploadedFile(uploadSource, result),
          );
        }
        return result;
      } else {
        throw FileUploadException(
          response.data['message'] ?? 'Upload failed',
        );
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        throw const FileUploadCancelledException();
      }
      final dynamic data = e.response?.data;
      final serverMsg = data is Map ? data['message']?.toString() : null;
      throw FileUploadException(
        serverMsg ?? 'Upload failed: ${e.message}',
      );
    } finally {
      if (prepared.isTemp && await uploadSource.exists()) {
        try {
          await uploadSource.delete();
        } catch (_) {}
      }
    }
  }

  /// Upload a file (uses fast single-stream POST for <= 8 MB and 4 MB chunks for > 8 MB).
  /// Also handles multi-segment video notes recorded when flipping the camera.
  Future<UploadResult> uploadFileChunked(
    File file, {
    void Function(double progress)? onProgress,
    void Function(int sentBytes, int totalBytes)? onSendBytes,
    CancelToken? cancelToken,
    int chunkSize = 4 * 1024 * 1024, // 4 MB default chunk for > 8 MB files
    bool seedCache = true,
    bool allowDeleteTempSource = false,
    bool compressImage = true,
    bool asDocument = false,
    String? mediaKind,
    String? overrideFileName,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw const FileUploadCancelledException();
    }

    final pendingTrim = VideoNoteRecorderService.takePendingTrimRange(file.path);
    final int? effTrimStartMs = pendingTrim?.startMs;
    final int? effTrimEndMs = pendingTrim?.endMs;
    final bool hasServerTrim =
        effTrimEndMs != null && effTrimEndMs > (effTrimStartMs ?? 0);
    final bool effectiveSeedCache = seedCache && !hasServerTrim;

    final multiSegments = VideoNoteRecorderService.takeRecordedSegments(file.path);
    if (multiSegments != null && multiSegments.length > 1) {
      return _uploadAndConcatVideoSegments(
        multiSegments,
        onProgress: onProgress,
        onSendBytes: onSendBytes,
        cancelToken: cancelToken,
        trimStartMs: effTrimStartMs,
        trimEndMs: effTrimEndMs,
      );
    }

    final prepared = await _maybeCompressImageForUpload(
      file,
      compressImage: compressImage && !asDocument,
    );
    final uploadSource = prepared.file;
    final effectiveFileName = _resolveUploadFileName(
      file,
      uploadSource,
      wasCompressedToJpeg: prepared.isTemp,
      overrideFileName: overrideFileName,
    );

    try {
      final rawSize = await uploadSource.length();
      if (rawSize <= 8 * 1024 * 1024) {
        return await _uploadFileInternal(
          uploadSource,
          onProgress: onProgress,
          onSendBytes: onSendBytes,
          cancelToken: cancelToken,
          seedCache: effectiveSeedCache,
          allowDeleteTempSource: allowDeleteTempSource || prepared.isTemp,
          compressImage: false,
          asDocument: asDocument,
          mediaKind: mediaKind,
          overrideFileName: effectiveFileName,
          trimStartMs: effTrimStartMs,
          trimEndMs: effTrimEndMs,
        );
      }

      return await _uploadSingleFileChunked(
        uploadSource,
        onProgress: onProgress,
        onSendBytes: onSendBytes,
        cancelToken: cancelToken,
        chunkSize: chunkSize,
        seedCache: effectiveSeedCache,
        allowDeleteTempSource: allowDeleteTempSource || prepared.isTemp,
        asDocument: asDocument,
        mediaKind: mediaKind,
        overrideFileName: effectiveFileName,
        trimStartMs: effTrimStartMs,
        trimEndMs: effTrimEndMs,
      );
    } finally {
      if (prepared.isTemp && await uploadSource.exists()) {
        try {
          await uploadSource.delete();
        } catch (_) {}
      }
    }
  }

  Future<UploadResult> _uploadAndConcatVideoSegments(
    List<String> segmentPaths, {
    void Function(double progress)? onProgress,
    void Function(int sentBytes, int totalBytes)? onSendBytes,
    CancelToken? cancelToken,
    int? trimStartMs,
    int? trimEndMs,
  }) async {
    final List<String> objectNames = [];
    final int segCount = segmentPaths.length;
    int totalSegBytes = 0;
    for (final sp in segmentPaths) {
      try {
        final f = File(sp);
        if (await f.exists()) totalSegBytes += await f.length();
      } catch (_) {}
    }
    int completedBytes = 0;

    for (int idx = 0; idx < segCount; idx++) {
      if (cancelToken?.isCancelled == true) {
        throw const FileUploadCancelledException();
      }
      final segFile = File(segmentPaths[idx]);
      if (!await segFile.exists() || await segFile.length() == 0) continue;
      final segLen = await segFile.length();

      final segResult = await _uploadSingleFileChunked(
        segFile,
        cancelToken: cancelToken,
        seedCache: false,
        onSendBytes: (sent, _) {
          if (totalSegBytes > 0) {
            final overall = (completedBytes + sent).clamp(0, totalSegBytes);
            onSendBytes?.call(overall, totalSegBytes);
          }
        },
        onProgress: (p) {
          onProgress?.call(((idx + p) / segCount) * 0.9);
        },
      );
      completedBytes += segLen;
      if (segResult.objectName.isNotEmpty) {
        objectNames.add(segResult.objectName);
      }
    }

    if (objectNames.isEmpty) {
      throw const FileUploadException('No valid video segments to upload');
    }

    final headers = await _getHeaders();
    try {
      final concatResp = await _dio.post(
        '$baseUrl/api/files/upload/concat',
        data: {
          'object_names': objectNames,
          'file_name': 'video_note_${DateTime.now().millisecondsSinceEpoch}.mp4',
          if (trimEndMs != null && trimEndMs > (trimStartMs ?? 0)) ...{
            'trim_start_ms': trimStartMs ?? 0,
            'trim_end_ms': trimEndMs,
          },
        },
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          sendTimeout: const Duration(minutes: 15),
          receiveTimeout: const Duration(minutes: 15),
        ),
      );

      for (final sp in segmentPaths) {
        try {
          final f = File(sp);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }

      if (concatResp.statusCode == 200 && concatResp.data['success'] == true) {
        if (totalSegBytes > 0) {
          onSendBytes?.call(totalSegBytes, totalSegBytes);
        }
        onProgress?.call(1.0);
        return UploadResult.fromJson(concatResp.data);
      } else {
        throw FileUploadException(
          concatResp.data['message'] ?? 'Failed to stitch video segments',
        );
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        throw const FileUploadCancelledException();
      }
      rethrow;
    }
  }

  Future<void> _notifyServerCancelChunkedUpload(
    String uploadId,
    Map<String, String> headers,
  ) async {
    try {
      await _dio.delete(
        '$baseUrl/api/files/upload/chunked/$uploadId',
        options: Options(
          headers: headers,
          sendTimeout: const Duration(seconds: 6),
          receiveTimeout: const Duration(seconds: 6),
        ),
      );
    } catch (_) {}
  }

  Future<UploadResult> _uploadSingleFileChunked(
    File file, {
    void Function(double progress)? onProgress,
    void Function(int sentBytes, int totalBytes)? onSendBytes,
    CancelToken? cancelToken,
    int chunkSize = 4 * 1024 * 1024,
    bool seedCache = true,
    bool allowDeleteTempSource = false,
    bool asDocument = false,
    String? mediaKind,
    String? overrideFileName,
    int? trimStartMs,
    int? trimEndMs,
  }) async {
    final fileName =
        (overrideFileName != null && overrideFileName.trim().isNotEmpty)
            ? overrideFileName.trim()
            : path.basename(file.path);
    final rawSize = await file.length();
    final totalSize = math.max(rawSize, 1);
    final mimeType = _getMimeType(fileName);

    // Use 4 MB chunks (8 MB for > 128 MB) so large videos upload fast without
    // hammering Nginx rate limits.
    int effectiveChunkSize = math.max(chunkSize, 4 * 1024 * 1024);
    if (totalSize > 128 * 1024 * 1024) {
      effectiveChunkSize = math.max(effectiveChunkSize, 8 * 1024 * 1024);
    }
    effectiveChunkSize = math.max(effectiveChunkSize, (totalSize / 40000).ceil());
    final partsCount = (totalSize / effectiveChunkSize).ceil().clamp(1, 50000);

    final headers = await _getHeaders();
    String? uploadId;

    try {
      // 1. Initialize chunked upload
      final initResponse = await _dio.post(
        '$baseUrl/api/files/upload/chunked/init',
        data: {
          'file_name': fileName,
          'total_size': totalSize,
          'parts_count': partsCount,
          'mime_type': mimeType,
          if (asDocument) 'as_document': true,
          if (mediaKind != null && mediaKind.trim().isNotEmpty)
            'media_kind': mediaKind.trim(),
          if (trimEndMs != null && trimEndMs > (trimStartMs ?? 0)) ...{
            'trim_start_ms': trimStartMs ?? 0,
            'trim_end_ms': trimEndMs,
          },
        },
        cancelToken: cancelToken,
        options: Options(headers: headers),
      );

      if (initResponse.statusCode != 200 || initResponse.data['success'] != true) {
        throw FileUploadException(
          initResponse.data['message'] ?? 'Failed to initialize chunked upload',
        );
      }

      uploadId = initResponse.data['upload_id'] as String;

      // 2. Upload each chunk with continuous byte progress & exponential retry
      final raf = await file.open(mode: FileMode.read);
      try {
        for (int i = 0; i < partsCount; i++) {
          if (cancelToken?.isCancelled == true) {
            throw const FileUploadCancelledException();
          }
          final start = i * effectiveChunkSize;
          final currentChunkSize = (start + effectiveChunkSize > totalSize)
              ? (totalSize - start)
              : effectiveChunkSize;

          await raf.setPosition(start);
          final chunkBytes = await raf.read(currentChunkSize);
          final partNumber = i + 1;

          Response? partResponse;
          Object? lastError;

          const retryDelaysMs = <int>[600, 1500, 3000];
          for (int attempt = 0; attempt <= retryDelaysMs.length; attempt++) {
            if (cancelToken?.isCancelled == true) {
              throw const FileUploadCancelledException();
            }
            try {
              final formData = FormData.fromMap({
                'upload_id': uploadId,
                'part_number': partNumber.toString(),
                'chunk_index': i.toString(),
                'chunk': MultipartFile.fromBytes(
                  chunkBytes,
                  filename: 'part_$partNumber',
                  contentType: MediaType.parse('application/octet-stream'),
                ),
              });

              partResponse = await _dio.put(
                '$baseUrl/api/files/upload/chunked/part?upload_id=$uploadId&part_number=$partNumber',
                data: formData,
                cancelToken: cancelToken,
                options: Options(headers: headers),
                onSendProgress: (sent, total) {
                  final chunkSent = total > 0
                      ? ((currentChunkSize * sent) / total).round().clamp(0, currentChunkSize)
                      : sent.clamp(0, currentChunkSize);
                  final uploaded = (start + chunkSent).clamp(0, totalSize);
                  onSendBytes?.call(uploaded, totalSize);
                  onProgress?.call(((uploaded / totalSize) * 0.96).clamp(0.0, 0.96));
                },
              );

              if (partResponse.statusCode == 200 && partResponse.data?['success'] == true) {
                lastError = null;
                break;
              } else {
                lastError = partResponse.data?['message'] ?? 'Failed to upload chunk $partNumber';
              }
            } on DioException catch (e) {
              if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
                throw const FileUploadCancelledException();
              }
              lastError = e;
              final status = e.response?.statusCode;
              final bool isFatalClientErr = status != null &&
                  status >= 400 &&
                  status < 500 &&
                  status != 429;
              if (isFatalClientErr || attempt >= retryDelaysMs.length) {
                break;
              }
              await Future.delayed(Duration(milliseconds: retryDelaysMs[attempt]));
            } catch (e) {
              lastError = e;
              if (attempt < retryDelaysMs.length) {
                await Future.delayed(Duration(milliseconds: retryDelaysMs[attempt]));
              }
            }
          }

          if (partResponse == null || partResponse.statusCode != 200 || partResponse.data?['success'] != true) {
            throw FileUploadException(
              lastError != null ? lastError.toString() : 'Failed to upload chunk $partNumber',
            );
          }

          final uploadedNow = math.min(totalSize, start + currentChunkSize);
          onSendBytes?.call(uploadedNow, totalSize);
          onProgress?.call(((uploadedNow / totalSize) * 0.96).clamp(0.0, 0.96));
        }
      } finally {
        await raf.close();
      }

      if (cancelToken?.isCancelled == true) {
        throw const FileUploadCancelledException();
      }

      // 3. Complete chunked upload
      final completeResponse = await _dio.post(
        '$baseUrl/api/files/upload/chunked/complete',
        data: {
          'upload_id': uploadId,
        },
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          sendTimeout: const Duration(minutes: 15),
          receiveTimeout: const Duration(minutes: 15),
        ),
      );

      if (completeResponse.statusCode == 200 && completeResponse.data['success'] == true) {
        final result = UploadResult.fromJson(completeResponse.data);
        onSendBytes?.call(totalSize, totalSize);
        onProgress?.call(1.0);
        NetworkUsageService.instance.recordMediaTransfer(
          networkType: MediaCacheManager.instance.currentNetworkType,
          mediaCategory: CacheService.categorizeFile(file.path),
          sentBytes: totalSize,
        );
        if (seedCache) {
          await MediaCacheManager.instance.seedCacheFromFile(
            result.url,
            file,
            deleteSourceIfTemp: allowDeleteTempSource,
            preserveSourceExtension: !shouldSeedUploadedFile(file, result),
          );
        }
        return result;
      } else {
        throw FileUploadException(
          completeResponse.data['message'] ?? 'Failed to complete chunked upload',
        );
      }
    } on DioException catch (e) {
      if (CancelToken.isCancel(e) || (cancelToken?.isCancelled ?? false)) {
        if (uploadId != null) {
          unawaited(_notifyServerCancelChunkedUpload(uploadId, headers));
        }
        throw const FileUploadCancelledException();
      }
      final dynamic data = e.response?.data;
      final serverMsg = data is Map ? data['message']?.toString() : null;
      throw FileUploadException(
        serverMsg ?? 'Upload failed: ${e.message}',
      );
    } on FileUploadCancelledException {
      if (uploadId != null) {
        unawaited(_notifyServerCancelChunkedUpload(uploadId, headers));
      }
      rethrow;
    }
  }

  /// Uploads a media file in chunks
  Future<UploadResult> uploadMediaFile(
    File file, {
    void Function(double progress)? onProgress,
    void Function(int sentBytes, int totalBytes)? onSendBytes,
    CancelToken? cancelToken,
    bool seedCache = true,
    bool compressImage = true,
    String? overrideFileName,
  }) {
    return uploadFileChunked(
      file,
      onProgress: onProgress,
      onSendBytes: onSendBytes,
      cancelToken: cancelToken,
      seedCache: seedCache,
      compressImage: compressImage,
      overrideFileName: overrideFileName,
    );
  }

  /// Extracts basic local file metadata (file size, is_video) before upload.
  /// The blurred thumbnail and media dimensions are created on the server.
  static Future<Map<String, dynamic>> extractMediaPayload(
    File file, {
    bool isVideo = false,
  }) async {
    try {
      final totalSize = await file.length();
      return {
        'file_size': totalSize,
        'is_video': isVideo,
      };
    } catch (_) {
      return {};
    }
  }

  /// Get a presigned URL for direct upload to MinIO
  Future<PresignedUrlResult> getPresignedUploadUrl(
    String fileName,
    String contentType,
  ) async {
    try {
      final headers = await _getHeaders();
      final response = await _dio.post(
        '$baseUrl/api/files/upload-presigned',
        data: {
          'file_name': fileName,
          'content_type': contentType,
        },
        options: Options(headers: headers),
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return PresignedUrlResult.fromJson(response.data);
      } else {
        throw FileUploadException(
          response.data['message'] ?? 'Failed to get upload URL',
        );
      }
    } on DioException catch (e) {
      throw FileUploadException(
        e.response?.data?['message'] ?? 'Failed to get upload URL: ${e.message}',
      );
    }
  }

  /// Upload file directly to MinIO using presigned URL
  Future<void> uploadToPresignedUrl(
    String presignedUrl,
    File file, {
    void Function(double progress)? onProgress,
  }) async {
    final fileStream = file.openRead();
    final fileLength = await file.length();
    final fileName = path.basename(file.path);
    final mimeType = _getMimeType(fileName);

    try {
      await _dio.put(
        presignedUrl,
        data: fileStream,
        options: Options(
          headers: {
            'Content-Type': mimeType,
            'Content-Length': fileLength.toString(),
          },
        ),
        onSendProgress: (sent, total) {
          if (onProgress != null && total > 0) {
            onProgress(sent / total);
          }
        },
      );
    } on DioException catch (e) {
      throw FileUploadException('Direct upload failed: ${e.message}');
    }
  }

  /// Get a presigned URL for downloading a file
  Future<String> getPresignedDownloadUrl(String objectName) async {
    try {
      final headers = await _getHeaders();
      final response = await _dio.get(
        '$baseUrl/api/files/download-presigned/$objectName',
        options: Options(headers: headers),
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['download_url'];
      } else {
        throw FileDownloadException(
          response.data['message'] ?? 'Failed to get download URL',
        );
      }
    } on DioException catch (e) {
      throw FileDownloadException(
        e.response?.data?['message'] ?? 'Failed to get download URL: ${e.message}',
      );
    }
  }

  /// Download a file from the server (accepts either a full URL or an objectName)
  Future<File> downloadFile(
    String urlOrObjectName,
    String savePath, {
    void Function(double progress)? onProgress,
  }) async {
    try {
      // 1. Check if urlOrObjectName is already a local file on disk
      if (!urlOrObjectName.startsWith('http://') &&
          !urlOrObjectName.startsWith('https://') &&
          (urlOrObjectName.startsWith('/') || urlOrObjectName.contains('\\'))) {
        final localFile = File(urlOrObjectName);
        if (await localFile.exists() && await localFile.length() > 0) {
          onProgress?.call(1.0);
          if (localFile.path == savePath) return localFile;
          return await localFile.copy(savePath);
        }
      }

      // 2. Check MediaCacheManager first to avoid redundant network downloads
      final resolvedUrl = (urlOrObjectName.startsWith('http://') ||
              urlOrObjectName.startsWith('https://') ||
              urlOrObjectName.startsWith('/'))
          ? (AppConfig.resolveMediaUrl(urlOrObjectName) ?? urlOrObjectName)
          : '$baseUrl/api/files/download/$urlOrObjectName';

      try {
        final cached = await MediaCacheManager.instance.getCachedFile(resolvedUrl) ??
            await MediaCacheManager.instance.getCachedFile(urlOrObjectName);
        if (cached != null && await cached.exists() && await cached.length() > 0) {
          onProgress?.call(1.0);
          if (cached.path == savePath) return cached;
          return await cached.copy(savePath);
        }
      } catch (_) {}

      // 3. On native/desktop platforms, route network download through MediaCacheManager
      // so Range resume, private-bucket fallback, and in-flight deduplication avoid redundant transfers.
      if (!kIsWeb) {
        final downloaded = await MediaCacheManager.instance.downloadMedia(
          resolvedUrl,
          onProgress: onProgress,
        );
        if (downloaded != null &&
            await downloaded.exists() &&
            await downloaded.length() > 0) {
          if (downloaded.path == savePath) return downloaded;
          return await downloaded.copy(savePath);
        }
        if (MediaCacheManager.instance.wasCancelledByUser(resolvedUrl) ||
            MediaCacheManager.instance.wasDownloadPaused(resolvedUrl)) {
          throw FileDownloadException('Download cancelled');
        }
      }

      // 4. Web / fallback download via Dio (only attach Bearer token for API endpoints, not direct MinIO URLs)
      final isApiEndpoint = resolvedUrl.contains('/api/');
      final headers = isApiEndpoint ? await _getHeaders() : <String, String>{};

      await _dio.download(
        resolvedUrl,
        savePath,
        options: Options(
          headers: headers,
          followRedirects: true,
        ),
        onReceiveProgress: (received, total) {
          if (onProgress != null && total > 0) {
            onProgress(received / total);
          }
        },
      );
      return File(savePath);
    } on DioException catch (e) {
      throw FileDownloadException('Download failed: ${e.message}');
    }
  }

  /// Download a file to the default downloads directory
  /// Returns the path where the file was saved
  Future<String> downloadToDownloads(
    String objectName,
    String fileName, {
    String? customDownloadPath,
    void Function(double progress)? onProgress,
  }) async {
    try {
      final safeFileName = fileName.trim().isNotEmpty
          ? fileName.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')
          : 'downloaded_file';

      final configuredCustomPath = customDownloadPath?.isNotEmpty == true
          ? customDownloadPath
          : SettingsService().storageSettings.downloadPath;

      // On Android (when no custom directory is forced), save via native MediaStore.Downloads
      // so it works reliably on Android 10-15+ (Scoped Storage) and appears in system Downloads.
      if (!kIsWeb &&
          Platform.isAndroid &&
          (configuredCustomPath == null || configuredCustomPath.isEmpty)) {
        try {
          final tempDir = await getTemporaryDirectory();
          final tempPath = path.join(tempDir.path, 'dl_${DateTime.now().millisecondsSinceEpoch}_$safeFileName');
          final tempFile = await downloadFile(objectName, tempPath, onProgress: onProgress);
          const channel = MethodChannel('app.theaver.messenger/installer');
          final savedUriOrPath = await channel.invokeMethod<String>('saveToDownloads', {
            'filePath': tempFile.path,
            'fileName': safeFileName,
          });
          try {
            if (await tempFile.exists()) await tempFile.delete();
          } catch (_) {}
          if (savedUriOrPath != null && savedUriOrPath.isNotEmpty) {
            return savedUriOrPath;
          }
        } catch (e) {
          debugPrint('[FileService] Native saveToDownloads fallback: $e');
        }
      }

      // Get download directory
      String downloadDir;
      if (configuredCustomPath != null && configuredCustomPath.isNotEmpty) {
        downloadDir = configuredCustomPath;
      } else {
        final defaultDir = await getDefaultDownloadDirectory();
        downloadDir = defaultDir;
      }

      // Ensure directory exists
      final dir = Directory(downloadDir);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      // Generate unique filename if file already exists
      String finalPath = path.join(downloadDir, safeFileName);
      final file = File(finalPath);
      if (await file.exists()) {
        final ext = path.extension(safeFileName);
        final nameWithoutExt = path.basenameWithoutExtension(safeFileName);
        int counter = 1;
        while (await File(finalPath).exists()) {
          finalPath = path.join(downloadDir, '${nameWithoutExt}_$counter$ext');
          counter++;
        }
      }

      // Download file
      await downloadFile(objectName, finalPath, onProgress: onProgress);
      return finalPath;
    } catch (e) {
      throw FileDownloadException('Failed to download to downloads: $e');
    }
  }
  
    /// Get default download directory based on user settings and platform
    Future<String> getDefaultDownloadDirectory() async {
      // 0. Check user-configured custom download path from SettingsService
      try {
        final customPath = SettingsService().storageSettings.downloadPath;
        if (customPath != null && customPath.isNotEmpty) {
          final customDir = Directory(customPath);
          if (await customDir.exists()) {
            return customDir.path;
          }
        }
      } catch (_) {}

      // 1. Try platform-provided Downloads directory (desktop and supported mobile)
      try {
        final downloadsDir = await getDownloadsDirectory();
        if (downloadsDir != null && await downloadsDir.exists()) {
          return downloadsDir.path;
        }
      } catch (_) {}

      // 2. Android public Downloads directory if accessible
      if (Platform.isAndroid) {
        final directory = Directory('/storage/emulated/0/Download');
        if (await directory.exists()) {
          return directory.path;
        }
      }

      // 3. Desktop environment variables
      if (Platform.isLinux || Platform.isMacOS) {
        final home = Platform.environment['HOME'] ?? '';
        if (home.isNotEmpty) {
          final dirPath = path.join(home, 'Downloads');
          if (await Directory(dirPath).exists()) {
            return dirPath;
          }
        }
      } else if (Platform.isWindows) {
        final userProfile = Platform.environment['USERPROFILE'] ?? '';
        if (userProfile.isNotEmpty) {
          final dirPath = path.join(userProfile, 'Downloads');
          if (await Directory(dirPath).exists()) {
            return dirPath;
          }
        }
      }

      // 4. Fallback to app documents/Downloads
      try {
        final docsDir = await getApplicationDocumentsDirectory();
        final downloadsDir = Directory(path.join(docsDir.path, 'Downloads'));
        if (!await downloadsDir.exists()) {
          await downloadsDir.create(recursive: true);
        }
        return downloadsDir.path;
      } catch (_) {}

      // 5. Final fallback to system temp
      return Directory.systemTemp.path;
    }
  
    /// Open a file with the system's default application
    Future<void> openFile(String filePath) async {
      try {
        final file = File(filePath);
        if (!await file.exists()) {
          throw FileOpenException('File does not exist: $filePath');
        }
  
        final result = await OpenFile.open(filePath);
        if (result.type != ResultType.done) {
          throw FileOpenException('Failed to open file: ${result.message}');
        }
      } catch (e) {
        if (e is FileOpenException) rethrow;
        throw FileOpenException('Failed to open file: $e');
      }
    }
  
    /// Download and open a file
    /// Downloads the file to downloads directory and opens it
    Future<String> downloadAndOpen(
      String objectName,
      String fileName, {
      String? customDownloadPath,
      void Function(double progress)? onProgress,
    }) async {
      // Download file
      final filePath = await downloadToDownloads(
        objectName,
        fileName,
        customDownloadPath: customDownloadPath,
        onProgress: onProgress,
      );
  
      // Open file
      await openFile(filePath);
  
      return filePath;
    }

  /// Delete a file from the server
  Future<void> deleteFile(String objectName) async {
    try {
      final headers = await _getHeaders();
      final response = await _dio.delete(
        '$baseUrl/api/files/$objectName',
        options: Options(headers: headers),
      );

      if (response.statusCode != 200 || response.data['success'] != true) {
        throw FileDeleteException(
          response.data['message'] ?? 'Delete failed',
        );
      }
    } on DioException catch (e) {
      throw FileDeleteException(
        e.response?.data?['message'] ?? 'Delete failed: ${e.message}',
      );
    }
  }

  Future<FormData> _buildAvatarFormData(
    File file, {
    Uint8List? bytes,
    String? fileName,
    String? avatarCrop,
  }) async {
    final resolvedName = (fileName != null && fileName.trim().isNotEmpty)
        ? path.basename(fileName.trim())
        : (file.path.isNotEmpty ? path.basename(file.path) : 'avatar.jpg');
    final detectedMime = _getMimeType(resolvedName);
    final mimeType =
        detectedMime.startsWith('image/') ? detectedMime : 'image/jpeg';

    final MultipartFile part;
    if (bytes != null) {
      part = MultipartFile.fromBytes(
        bytes,
        filename: resolvedName,
        contentType: MediaType.parse(mimeType),
      );
    } else {
      final fileLength = await file.length();
      part = MultipartFile.fromStream(
        () => file.openRead(),
        fileLength,
        filename: resolvedName,
        contentType: MediaType.parse(mimeType),
      );
    }
    return FormData.fromMap({
      'avatar': part,
      if (avatarCrop != null && avatarCrop.trim().isNotEmpty)
        'avatar_crop': avatarCrop.trim(),
    });
  }

  /// Upload an avatar image
  Future<String> uploadAvatar(
    File file, {
    String? avatarCrop,
  }) async {
    final formData = await _buildAvatarFormData(
      file,
      avatarCrop: avatarCrop,
    );

    try {
      final headers = await _getHeaders();
      final response = await _dio.post(
        '$baseUrl/api/files/upload-avatar',
        data: formData,
        options: Options(headers: headers),
      );

      if (response.statusCode == 200 && response.data['success'] == true) {
        return response.data['avatar_url'];
      } else {
        throw FileUploadException(
          response.data['message'] ?? 'Avatar upload failed',
        );
      }
    } on DioException catch (e) {
      throw FileUploadException(
        e.response?.data?['message'] ?? 'Avatar upload failed: ${e.message}',
      );
    }
  }

  /// Uploads a public avatar image during group/channel/community creation
  /// (`POST /api/files/upload-public-avatar`) and returns the public URL, or null on failure.
  Future<String?> uploadPublicAvatar(
    File file, {
    Uint8List? bytes,
    String? fileName,
    String? avatarCrop,
  }) async {
    try {
      final formData = await _buildAvatarFormData(
        file,
        bytes: bytes,
        fileName: fileName,
        avatarCrop: avatarCrop,
      );
      final headers = await _getHeaders();
      final response = await _dio.post(
        '$baseUrl/api/files/upload-public-avatar',
        data: formData,
        options: Options(headers: headers),
      );
      if ((response.statusCode == 200 || response.statusCode == 201) &&
          response.data is Map &&
          response.data['success'] == true) {
        final rawUrl =
            (response.data['avatar_url'] ?? response.data['url'])?.toString().trim();
        return (rawUrl != null && rawUrl.isNotEmpty) ? rawUrl : null;
      }
    } catch (e) {
      debugPrint('FileService.uploadPublicAvatar error: $e');
    }
    return null;
  }

  /// Get mime type from file extension
  String _getMimeType(String fileName) {
    final lowerName = path.basename(fileName).toLowerCase();
    final ext = path.extension(lowerName);
    if (lowerName.startsWith('voice_note_') && ext == '.webm') {
      return 'audio/webm';
    }
    final mimeTypes = {
      // Images
      '.jpg': 'image/jpeg',
      '.jpeg': 'image/jpeg',
      '.png': 'image/png',
      '.gif': 'image/gif',
      '.webp': 'image/webp',
      '.heic': 'image/heic',
      '.heif': 'image/heif',
      '.avif': 'image/avif',
      '.svg': 'image/svg+xml',
      '.bmp': 'image/bmp',
      '.tiff': 'image/tiff',
      '.tif': 'image/tiff',
      '.ico': 'image/x-icon',
      // Videos
      '.mp4': 'video/mp4',
      '.m4v': 'video/mp4',
      '.webm': 'video/webm',
      '.mov': 'video/quicktime',
      '.avi': 'video/x-msvideo',
      '.3gp': 'video/3gpp',
      '.mkv': 'video/x-matroska',
      // Audio
      '.mp3': 'audio/mpeg',
      '.ogg': 'audio/ogg',
      '.wav': 'audio/wav',
      '.m4a': 'audio/mp4',
      '.aac': 'audio/aac',
      '.opus': 'audio/opus',
      '.flac': 'audio/flac',
      '.amr': 'audio/amr',
      '.wma': 'audio/x-ms-wma',
      '.aiff': 'audio/aiff',
      '.aif': 'audio/aiff',
      // Documents & Text
      '.pdf': 'application/pdf',
      '.doc': 'application/msword',
      '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      '.xls': 'application/vnd.ms-excel',
      '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      '.ppt': 'application/vnd.ms-powerpoint',
      '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      '.odt': 'application/vnd.oasis.opendocument.text',
      '.ods': 'application/vnd.oasis.opendocument.spreadsheet',
      '.odp': 'application/vnd.oasis.opendocument.presentation',
      '.rtf': 'application/rtf',
      '.epub': 'application/epub+zip',
      '.apk': 'application/vnd.android.package-archive',
      '.txt': 'text/plain',
      '.md': 'text/markdown',
      '.csv': 'text/csv',
      '.json': 'application/json',
      '.xml': 'application/xml',
      '.yaml': 'application/x-yaml',
      '.yml': 'application/x-yaml',
      '.html': 'text/html',
      '.htm': 'text/html',
      '.css': 'text/css',
      '.js': 'application/javascript',
      '.ts': 'text/plain',
      '.dart': 'text/plain',
      '.py': 'text/plain',
      '.go': 'text/plain',
      // Archives
      '.zip': 'application/zip',
      '.rar': 'application/x-rar-compressed',
      '.7z': 'application/x-7z-compressed',
      '.gz': 'application/gzip',
      '.tgz': 'application/gzip',
      '.tar': 'application/x-tar',
      '.bz2': 'application/x-bzip2',
      '.xz': 'application/x-xz',
    };
    return mimeTypes[ext] ?? 'application/octet-stream';
  }
}

/// Result of a file upload operation
class UploadResult {
  final int fileId;
  final String objectName;
  final String url;
  final String fileName;
  final String mimeType;
  final int size;
  final String? thumbBase64;
  final String? thumbUrl;
  final int width;
  final int height;
  final int duration;
  final String? sha256;
  final bool asDocument;
  final String? artist;
  final String? title;
  final String? album;
  final int bitrate;
  final String? codec;
  final List<int>? waveform;
  final bool exifStripped;
  final Map<String, dynamic>? mediaMetadata;

  UploadResult({
    required this.fileId,
    required this.objectName,
    required this.url,
    required this.fileName,
    required this.mimeType,
    required this.size,
    this.thumbBase64,
    this.thumbUrl,
    this.width = 0,
    this.height = 0,
    this.duration = 0,
    this.sha256,
    this.asDocument = false,
    this.artist,
    this.title,
    this.album,
    this.bitrate = 0,
    this.codec,
    this.waveform,
    this.exifStripped = false,
    this.mediaMetadata,
  });

  int get fileSize => size;

  Map<String, dynamic> toMediaPayload() {
    return {
      if (fileId > 0) 'file_id': fileId,
      if (size > 0) 'file_size': size,
      if (fileName.isNotEmpty) 'file_name': fileName,
      if (mimeType.isNotEmpty) 'mime_type': mimeType,
      if (sha256 != null && sha256!.isNotEmpty) 'sha256': sha256,
      if (asDocument) 'as_document': true,
      if (thumbBase64 != null && thumbBase64!.isNotEmpty) 'thumb_base64': thumbBase64,
      if (thumbUrl != null && thumbUrl!.isNotEmpty) 'thumb_url': thumbUrl,
      if (width > 0) 'width': width,
      if (height > 0) 'height': height,
      if (duration > 0) 'duration': duration,
      if (artist != null && artist!.isNotEmpty) 'artist': artist,
      if (title != null && title!.isNotEmpty) 'title': title,
      if (album != null && album!.isNotEmpty) 'album': album,
      if (bitrate > 0) 'bitrate': bitrate,
      if (codec != null && codec!.isNotEmpty) 'codec': codec,
      if (waveform != null && waveform!.isNotEmpty) 'waveform': waveform,
      if (exifStripped) 'exif_stripped': true,
    };
  }

  static String? _nonEmpty(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    return s.isNotEmpty ? s : null;
  }

  static int _toInt(dynamic raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString() ?? '') ?? 0;
  }

  static List<int>? _parseWaveform(dynamic raw) {
    if (raw is! List) return null;
    final out = <int>[];
    for (final v in raw) {
      if (v is num) {
        out.add(v.toInt());
      } else {
        final parsed = int.tryParse(v.toString());
        if (parsed != null) out.add(parsed);
      }
    }
    return out.isNotEmpty ? out : null;
  }

  factory UploadResult.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic>? meta = json['media_metadata'] is Map
        ? Map<String, dynamic>.from(json['media_metadata'] as Map)
        : null;
    final rawAsDoc = json['as_document'] ?? meta?['as_document'];
    final asDoc = rawAsDoc == true || rawAsDoc == 1 || rawAsDoc == 'true';
    final rawExif = json['exif_stripped'] ?? meta?['exif_stripped'];
    final exifStripped = rawExif == true || rawExif == 1 || rawExif == 'true';
    return UploadResult(
      fileId: _toInt(json['file_id']),
      objectName: (json['object_name'] ?? '').toString(),
      url: (json['url'] ?? '').toString(),
      fileName: (json['file_name'] ?? '').toString(),
      mimeType: (json['mime_type'] ?? '').toString(),
      size: _toInt(json['size']),
      thumbBase64: _nonEmpty(json['thumb_base64'] ?? meta?['thumb_base64']),
      thumbUrl: _nonEmpty(
        json['thumb_url'] ??
            json['thumbnail_url'] ??
            meta?['thumb_url'] ??
            meta?['thumbnail_url'],
      ),
      width: _toInt(json['width'] ?? meta?['width']),
      height: _toInt(json['height'] ?? meta?['height']),
      duration: _toInt(json['duration'] ?? meta?['duration']),
      sha256: _nonEmpty(json['sha256'] ?? meta?['sha256']),
      asDocument: asDoc,
      artist: _nonEmpty(json['artist'] ?? meta?['artist']),
      title: _nonEmpty(json['title'] ?? meta?['title']),
      album: _nonEmpty(json['album'] ?? meta?['album']),
      bitrate: _toInt(json['bitrate'] ?? meta?['bitrate']),
      codec: _nonEmpty(json['codec'] ?? meta?['codec']),
      waveform: _parseWaveform(json['waveform'] ?? meta?['waveform']),
      exifStripped: exifStripped,
      mediaMetadata: meta,
    );
  }
}

/// Result of getting a presigned URL
class PresignedUrlResult {
  final String uploadUrl;
  final String objectName;
  final int expiresIn;

  PresignedUrlResult({
    required this.uploadUrl,
    required this.objectName,
    required this.expiresIn,
  });

  factory PresignedUrlResult.fromJson(Map<String, dynamic> json) {
    return PresignedUrlResult(
      uploadUrl: json['upload_url'] ?? '',
      objectName: json['object_name'] ?? '',
      expiresIn: json['expires_in'] ?? 0,
    );
  }
}

/// Exception thrown during file upload
class FileUploadException implements Exception {
  final String message;
  const FileUploadException(this.message);
  
  @override
  String toString() => 'FileUploadException: $message';
}

/// Exception thrown when an active upload is cancelled by the user.
class FileUploadCancelledException extends FileUploadException {
  const FileUploadCancelledException([super.message = 'Upload cancelled']);
}

/// Exception thrown during file download
class FileDownloadException implements Exception {
  final String message;
  FileDownloadException(this.message);
  
  @override
  String toString() => 'FileDownloadException: $message';
}

/// Exception thrown during file deletion
class FileDeleteException implements Exception {
  final String message;
  FileDeleteException(this.message);

  @override
  String toString() => 'FileDeleteException: $message';
}

/// Exception thrown during file open
class FileOpenException implements Exception {
  final String message;
  FileOpenException(this.message);

  @override
  String toString() => 'FileOpenException: $message';
}
