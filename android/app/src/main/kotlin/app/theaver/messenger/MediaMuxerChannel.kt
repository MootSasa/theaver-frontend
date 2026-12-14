package app.theaver.messenger

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Native Android media channel providing fast background-thread video thumbnail
 * extraction (`getVideoThumbnail`) and video+audio MP4 muxing (`mux`) for video
 * notes, chats, albums, channel posts, and storage media explorer.
 */
object MediaMuxerChannel {
    private const val CHANNEL = "com.example.app/media_muxer"
    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newFixedThreadPool(2)

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getVideoThumbnail" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val maxSize = (call.argument<Int>("maxSize") ?: 640).coerceIn(120, 1280)
                    val quality = (call.argument<Int>("quality") ?: 82).coerceIn(30, 95)
                    if (videoPath.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    workerExecutor.execute {
                        val payload = extractVideoThumbnail(videoPath, maxSize, quality)
                        mainHandler.post { result.success(payload) }
                    }
                }
                "mux" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val audioPath = call.argument<String>("audioPath")
                    val outputPath = call.argument<String>("outputPath")
                    if (videoPath.isNullOrBlank() || audioPath.isNullOrBlank() || outputPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing videoPath/audioPath/outputPath", null)
                        return@setMethodCallHandler
                    }
                    workerExecutor.execute {
                        val ok = muxVideoAndAudio(videoPath, audioPath, outputPath)
                        mainHandler.post { result.success(ok) }
                    }
                }
                "trimVideo" -> {
                    val inputPath = call.argument<String>("inputPath")
                    val outputPath = call.argument<String>("outputPath")
                    val startMs = call.argument<Number>("startMs")?.toLong() ?: 0L
                    val endMs = call.argument<Number>("endMs")?.toLong() ?: 0L
                    if (inputPath.isNullOrBlank() || outputPath.isNullOrBlank() || endMs <= startMs) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    workerExecutor.execute {
                        val ok = trimVideo(inputPath, outputPath, startMs, endMs)
                        mainHandler.post { result.success(ok) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun extractVideoThumbnail(
        videoPath: String,
        maxSize: Int,
        quality: Int
    ): Map<String, Any>? {
        val file = File(videoPath)
        if (!file.exists() || file.length() <= 0L) return null

        val retriever = MediaMetadataRetriever()
        var bitmap: Bitmap? = null
        try {
            retriever.setDataSource(videoPath)

            val rawWidth = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH
            )?.toIntOrNull() ?: 0
            val rawHeight = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT
            )?.toIntOrNull() ?: 0
            val rotation = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION
            )?.toIntOrNull() ?: 0
            val durationMs = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION
            )?.toLongOrNull() ?: 0L

            val isSwapped = rotation == 90 || rotation == 270
            var effectiveWidth = if (isSwapped) rawHeight else rawWidth
            var effectiveHeight = if (isSwapped) rawWidth else rawHeight

            bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1 &&
                effectiveWidth > 0 && effectiveHeight > 0
            ) {
                val scale = maxSize.toFloat() / max(effectiveWidth, effectiveHeight).toFloat()
                val dstW = (effectiveWidth * scale.coerceAtMost(1f)).roundToInt().coerceAtLeast(1)
                val dstH = (effectiveHeight * scale.coerceAtMost(1f)).roundToInt().coerceAtLeast(1)
                retriever.getScaledFrameAtTime(
                    0L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    dstW,
                    dstH
                ) ?: retriever.getScaledFrameAtTime(
                    500_000L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    dstW,
                    dstH
                )
            } else {
                retriever.getFrameAtTime(
                    0L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                ) ?: retriever.getFrameAtTime(
                    500_000L,
                    MediaMetadataRetriever.OPTION_CLOSEST_SYNC
                )
            }

            if (bitmap == null) {
                // Fallback: return metadata even if codec couldn't decode a keyframe
                val metaOnly = HashMap<String, Any>()
                if (effectiveWidth > 0) metaOnly["width"] = effectiveWidth
                if (effectiveHeight > 0) metaOnly["height"] = effectiveHeight
                if (durationMs > 0L) {
                    metaOnly["duration_ms"] = durationMs.toInt()
                    metaOnly["duration"] = max(1, (durationMs / 1000.0).roundToInt())
                }
                return if (metaOnly.isEmpty()) null else metaOnly
            }

            // Downscale if API < 27 returned a full-resolution 4K/1080p frame
            val maxDim = max(bitmap.width, bitmap.height)
            if (maxDim > maxSize) {
                val scale = maxSize.toFloat() / maxDim.toFloat()
                val scaledW = (bitmap.width * scale).roundToInt().coerceAtLeast(1)
                val scaledH = (bitmap.height * scale).roundToInt().coerceAtLeast(1)
                val scaled = Bitmap.createScaledBitmap(bitmap, scaledW, scaledH, true)
                if (scaled !== bitmap) {
                    bitmap.recycle()
                    bitmap = scaled
                }
            }

            if (effectiveWidth <= 0) effectiveWidth = bitmap.width
            if (effectiveHeight <= 0) effectiveHeight = bitmap.height

            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
            val jpegBytes = out.toByteArray()

            val response = HashMap<String, Any>()
            if (jpegBytes.isNotEmpty()) {
                response["thumbnail"] = jpegBytes
            }
            if (effectiveWidth > 0) response["width"] = effectiveWidth
            if (effectiveHeight > 0) response["height"] = effectiveHeight
            if (durationMs > 0L) {
                response["duration_ms"] = durationMs.toInt()
                response["duration"] = max(1, (durationMs / 1000.0).roundToInt())
            }
            return response
        } catch (_: Throwable) {
            return null
        } finally {
            try {
                bitmap?.let { if (!it.isRecycled) it.recycle() }
            } catch (_: Throwable) {}
            try {
                retriever.release()
            } catch (_: Throwable) {}
        }
    }

    private fun muxVideoAndAudio(
        videoPath: String,
        audioPath: String,
        outputPath: String
    ): Boolean {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        try {
            val outFile = File(outputPath)
            if (outFile.exists()) outFile.delete()

            videoExtractor.setDataSource(videoPath)
            var videoTrackIndex = -1
            var videoFormat: MediaFormat? = null
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("video/")) {
                    videoTrackIndex = i
                    videoFormat = fmt
                    break
                }
            }
            if (videoTrackIndex < 0 || videoFormat == null) return false

            audioExtractor.setDataSource(audioPath)
            var audioTrackIndex = -1
            var audioFormat: MediaFormat? = null
            for (i in 0 until audioExtractor.trackCount) {
                val fmt = audioExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    audioFormat = fmt
                    break
                }
            }

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

            // Preserve original video rotation metadata
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(videoPath)
                val rotation = retriever.extractMetadata(
                    MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION
                )?.toIntOrNull()
                if (rotation != null && rotation != 0) {
                    muxer.setOrientationHint(rotation)
                }
            } catch (_: Throwable) {
            } finally {
                try {
                    retriever.release()
                } catch (_: Throwable) {}
            }

            videoExtractor.selectTrack(videoTrackIndex)
            val muxVideoTrack = muxer.addTrack(videoFormat)
            var muxAudioTrack = -1
            if (audioTrackIndex >= 0 && audioFormat != null) {
                audioExtractor.selectTrack(audioTrackIndex)
                muxAudioTrack = muxer.addTrack(audioFormat)
            }

            muxer.start()

            val buffer = ByteBuffer.allocate(512 * 1024)
            val bufferInfo = MediaCodec.BufferInfo()
            var maxVideoPtsUs = 0L

            while (true) {
                bufferInfo.offset = 0
                bufferInfo.size = videoExtractor.readSampleData(buffer, 0)
                if (bufferInfo.size < 0) break
                bufferInfo.presentationTimeUs = videoExtractor.sampleTime
                bufferInfo.flags = videoExtractor.sampleFlags
                if (bufferInfo.presentationTimeUs > maxVideoPtsUs) {
                    maxVideoPtsUs = bufferInfo.presentationTimeUs
                }
                muxer.writeSampleData(muxVideoTrack, buffer, bufferInfo)
                videoExtractor.advance()
            }

            if (muxAudioTrack >= 0) {
                while (true) {
                    bufferInfo.offset = 0
                    bufferInfo.size = audioExtractor.readSampleData(buffer, 0)
                    if (bufferInfo.size < 0) break
                    val pts = audioExtractor.sampleTime
                    if (maxVideoPtsUs > 0 && pts > maxVideoPtsUs + 200_000L) break
                    bufferInfo.presentationTimeUs = pts
                    bufferInfo.flags = audioExtractor.sampleFlags
                    muxer.writeSampleData(muxAudioTrack, buffer, bufferInfo)
                    audioExtractor.advance()
                }
            }

            muxer.stop()
            return outFile.exists() && outFile.length() > 0L
        } catch (_: Throwable) {
            return false
        } finally {
            try {
                muxer?.release()
            } catch (_: Throwable) {}
            try {
                videoExtractor.release()
            } catch (_: Throwable) {}
            try {
                audioExtractor.release()
            } catch (_: Throwable) {}
        }
    }

    private fun mapExtractorFlags(sampleFlags: Int): Int {
        var flags = 0
        if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
            flags = flags or MediaCodec.BUFFER_FLAG_KEY_FRAME
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            (sampleFlags and MediaExtractor.SAMPLE_FLAG_PARTIAL_FRAME) != 0
        ) {
            flags = flags or MediaCodec.BUFFER_FLAG_PARTIAL_FRAME
        }
        return flags
    }

    private fun trimVideo(
        inputPath: String,
        outputPath: String,
        startMs: Long,
        endMs: Long
    ): Boolean {
        val inFile = File(inputPath)
        if (!inFile.exists() || inFile.length() <= 0L || endMs <= startMs) {
            return false
        }
        val outFile = File(outputPath)
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        try {
            if (outFile.exists()) outFile.delete()

            videoExtractor.setDataSource(inputPath)
            var videoTrackIndex = -1
            var videoFormat: MediaFormat? = null
            var audioTrackIndex = -1
            var audioFormat: MediaFormat? = null
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (videoTrackIndex < 0 && mime.startsWith("video/")) {
                    videoTrackIndex = i
                    videoFormat = fmt
                } else if (audioTrackIndex < 0 && mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    audioFormat = fmt
                }
            }
            if (videoTrackIndex < 0 || videoFormat == null) return false

            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)

            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(inputPath)
                val rotation = retriever.extractMetadata(
                    MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION
                )?.toIntOrNull()
                if (rotation != null && rotation != 0) {
                    muxer.setOrientationHint(rotation)
                }
            } catch (_: Throwable) {
            } finally {
                try {
                    retriever.release()
                } catch (_: Throwable) {}
            }

            videoExtractor.selectTrack(videoTrackIndex)
            val muxVideoTrack = muxer.addTrack(videoFormat)
            var muxAudioTrack = -1
            if (audioTrackIndex >= 0 && audioFormat != null) {
                audioExtractor.setDataSource(inputPath)
                audioExtractor.selectTrack(audioTrackIndex)
                muxAudioTrack = muxer.addTrack(audioFormat)
            }

            muxer.start()
            muxerStarted = true

            val startUs = max(0L, startMs) * 1000L
            val endUs = endMs * 1000L
            val bufferSize = max(
                512 * 1024,
                if (videoFormat.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                    videoFormat.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
                } else {
                    0
                }
            )
            val buffer = ByteBuffer.allocate(bufferSize)
            val bufferInfo = MediaCodec.BufferInfo()

            videoExtractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            var firstVideoPtsUs = -1L
            var lastVideoPtsUs = -1L
            var writtenVideoFrames = 0

            while (true) {
                bufferInfo.offset = 0
                bufferInfo.size = videoExtractor.readSampleData(buffer, 0)
                if (bufferInfo.size < 0) break
                val sampleTime = videoExtractor.sampleTime
                if (sampleTime < 0L) break
                if (sampleTime > endUs && writtenVideoFrames > 0) break
                if (firstVideoPtsUs < 0L) {
                    firstVideoPtsUs = sampleTime
                }
                var pts = (sampleTime - firstVideoPtsUs).coerceAtLeast(0L)
                if (lastVideoPtsUs >= 0L && pts <= lastVideoPtsUs) {
                    pts = lastVideoPtsUs + 1L
                }
                bufferInfo.presentationTimeUs = pts
                bufferInfo.flags = mapExtractorFlags(videoExtractor.sampleFlags)
                muxer.writeSampleData(muxVideoTrack, buffer, bufferInfo)
                lastVideoPtsUs = pts
                writtenVideoFrames++
                if (!videoExtractor.advance()) break
            }

            if (writtenVideoFrames <= 0) {
                try {
                    muxer.stop()
                } catch (_: Throwable) {}
                muxerStarted = false
                if (outFile.exists()) outFile.delete()
                return false
            }

            if (muxAudioTrack >= 0) {
                val audioAnchorUs = if (firstVideoPtsUs >= 0L) firstVideoPtsUs else startUs
                audioExtractor.seekTo(audioAnchorUs, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                var lastAudioPtsUs = -1L
                val maxAudioRelUs = max(endUs - audioAnchorUs, lastVideoPtsUs + 120_000L)
                while (true) {
                    bufferInfo.offset = 0
                    bufferInfo.size = audioExtractor.readSampleData(buffer, 0)
                    if (bufferInfo.size < 0) break
                    val sampleTime = audioExtractor.sampleTime
                    if (sampleTime < 0L) break
                    if (sampleTime < audioAnchorUs) {
                        if (!audioExtractor.advance()) break
                        continue
                    }
                    var pts = sampleTime - audioAnchorUs
                    if (pts > maxAudioRelUs) break
                    if (lastAudioPtsUs >= 0L && pts <= lastAudioPtsUs) {
                        pts = lastAudioPtsUs + 1L
                    }
                    bufferInfo.presentationTimeUs = pts
                    bufferInfo.flags = mapExtractorFlags(audioExtractor.sampleFlags)
                    muxer.writeSampleData(muxAudioTrack, buffer, bufferInfo)
                    lastAudioPtsUs = pts
                    if (!audioExtractor.advance()) break
                }
            }

            muxer.stop()
            muxerStarted = false
            return outFile.exists() && outFile.length() > 0L
        } catch (_: Throwable) {
            if (muxerStarted) {
                try {
                    muxer?.stop()
                } catch (_: Throwable) {}
            }
            try {
                if (outFile.exists()) outFile.delete()
            } catch (_: Throwable) {}
            return false
        } finally {
            try {
                muxer?.release()
            } catch (_: Throwable) {}
            try {
                videoExtractor.release()
            } catch (_: Throwable) {}
            try {
                audioExtractor.release()
            } catch (_: Throwable) {}
        }
    }
}
