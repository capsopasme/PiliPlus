package com.example.piliplus

import android.annotation.TargetApi
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.PixelCopy
import android.view.Surface
import com.alexmercerind.media_kit_video.MediaKitVideoPlugin
import com.alexmercerind.media_kit_video.VideoOutput
import com.alexmercerind.media_kit_video.VideoOutputManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * 播放器截图：从视频 Surface 取「最后一帧已送显的缓冲区」（PixelCopy）。
 *
 * - mpv 在 --vo=mediacodec_embed（低功耗直出）下拿不到画面（帧在 MediaCodec 里，没法下载），
 *   这里绕开 mpv，直接读 Surface，两种 vo 都可用。
 * - 读的是视频原始尺寸的缓冲区（已应用解码裁切），不是屏幕，所以没有播放器两侧的黑边。
 * - 编码与写入在后台线程完成，PNG 无损，只向相册写一次，不落临时文件。
 * - 线程空闲 5 秒自动退出，平时不占资源。
 */
object VideoScreenshot {
    private const val CHANNEL = "piliplus/screenshot"

    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val worker by lazy {
        ThreadPoolExecutor(0, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue()) { r ->
            Thread(r, "piliplus-shot")
        }
    }

    fun register(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "capture" -> capture(engine, appContext, call, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun capture(
        engine: FlutterEngine,
        context: Context,
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val textureId = call.argument<Number>("textureId")?.toLong()
        val fileName = call.argument<String>("fileName")
        val album = call.argument<String>("album") ?: "Pictures/PiliPlus"
        val cropBlack = call.argument<Boolean>("cropBlack") ?: true
        val hintW = call.argument<Number>("width")?.toInt() ?: 0
        val hintH = call.argument<Number>("height")?.toInt() ?: 0
        if (textureId == null || fileName == null) {
            result.error("args", "missing args", null)
            return
        }

        val surface = try {
            findSurface(engine, textureId)
        } catch (_: Throwable) {
            null
        }
        if (surface == null || !surface.isValid) {
            result.error("no_surface", "video surface not found", null)
            return
        }

        fun fail(status: Int) {
            mainHandler.post { result.error("copy", "PixelCopy status $status", null) }
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                // 不指定目标位图时，系统按源缓冲区（裁切后）的原始尺寸分配，不缩放
                val request = PixelCopy.Request.Builder.ofSurface(surface).build()
                PixelCopy.request(request, worker) { res ->
                    // 已在后台线程
                    if (res.status == PixelCopy.SUCCESS) {
                        encodeAndSave(context, res.bitmap, fileName, album, cropBlack, result)
                    } else {
                        fail(res.status)
                    }
                }
            } else {
                if (hintW <= 0 || hintH <= 0) {
                    result.error("args", "missing size", null)
                    return
                }
                val bitmap = Bitmap.createBitmap(hintW, hintH, Bitmap.Config.ARGB_8888)
                PixelCopy.request(surface, bitmap, { status ->
                    if (status == PixelCopy.SUCCESS) {
                        worker.execute {
                            encodeAndSave(context, bitmap, fileName, album, cropBlack, result)
                        }
                    } else {
                        bitmap.recycle()
                        fail(status)
                    }
                }, mainHandler)
            }
        } catch (e: Throwable) {
            result.error("copy", e.toString(), null)
        }
    }

    /**
     * media_kit_video 没有公开 Surface，这里按「类型」而不是字段名反射查找，
     * release 构建 R8 混淆字段名后仍然有效。只在主线程调用（与插件同一线程，不会并发修改 map）。
     */
    private fun findSurface(engine: FlutterEngine, textureId: Long): Surface? {
        val plugin = engine.plugins.get(MediaKitVideoPlugin::class.java) as? MediaKitVideoPlugin
            ?: return null
        val manager = plugin.javaClass.declaredFields
            .firstOrNull { VideoOutputManager::class.java.isAssignableFrom(it.type) }
            ?.apply { isAccessible = true }
            ?.get(plugin) as? VideoOutputManager ?: return null
        val outputs = manager.javaClass.declaredFields
            .firstOrNull { Map::class.java.isAssignableFrom(it.type) }
            ?.apply { isAccessible = true }
            ?.get(manager) as? Map<*, *> ?: return null
        val output = outputs.values.firstOrNull { (it as? VideoOutput)?.id == textureId }
            as? VideoOutput ?: return null
        return VideoOutput::class.java.declaredFields
            .firstOrNull { it.type == Surface::class.java }
            ?.apply { isAccessible = true }
            ?.get(output) as? Surface
    }

    private fun encodeAndSave(
        context: Context,
        src: Bitmap,
        fileName: String,
        album: String,
        cropBlack: Boolean,
        result: MethodChannel.Result,
    ) {
        var bitmap = src
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                bitmap.config == Bitmap.Config.HARDWARE
            ) {
                val sw = bitmap.copy(Bitmap.Config.ARGB_8888, false)
                bitmap.recycle()
                bitmap = sw ?: throw IllegalStateException("copy hardware bitmap failed")
            }
            var cropped = false
            if (cropBlack) {
                val rect = blackBarCrop(bitmap)
                if (rect != null) {
                    val sub = Bitmap.createBitmap(bitmap, rect[0], rect[1], rect[2], rect[3])
                    if (sub !== bitmap) {
                        bitmap.recycle()
                        bitmap = sub
                        cropped = true
                    }
                }
            }
            val w = bitmap.width
            val h = bitmap.height
            val reply = HashMap<String, Any>()
            reply["width"] = w
            reply["height"] = h
            reply["cropped"] = cropped
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                saveToMediaStore(context, bitmap, "$fileName.png", album)
            } else {
                // Android 9 及以下交给 Dart 侧原有的保存逻辑（处理存储权限）
                val bos = ByteArrayOutputStream()
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, bos)) {
                    throw IllegalStateException("encode failed")
                }
                reply["bytes"] = bos.toByteArray()
            }
            mainHandler.post { result.success(reply) }
        } catch (e: Throwable) {
            mainHandler.post { result.error("save", e.toString(), null) }
        } finally {
            bitmap.recycle()
        }
    }

    @TargetApi(Build.VERSION_CODES.Q)
    private fun saveToMediaStore(context: Context, bitmap: Bitmap, name: String, album: String) {
        val resolver = context.contentResolver
        val now = System.currentTimeMillis()
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "image/png")
            put(MediaStore.MediaColumns.RELATIVE_PATH, album)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
            put(MediaStore.Images.Media.DATE_TAKEN, now)
        }
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val uri = resolver.insert(collection, values)
            ?: throw IllegalStateException("MediaStore insert failed")
        try {
            val os = resolver.openOutputStream(uri, "w")
                ?: throw IllegalStateException("open output failed")
            // 大块缓冲，减少写入系统调用次数；只写这一份最终文件
            BufferedOutputStream(os, 256 * 1024).use {
                if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) {
                    throw IllegalStateException("encode failed")
                }
            }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Throwable) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Throwable) {
            }
            throw e
        }
    }

    /**
     * 只裁视频本身自带的黑边（如竖屏视频补成横屏、电影遮幅），返回 [x, y, w, h]；不需要裁返回 null。
     * 保守规则：上下（或左右）两侧都必须是整行/整列近黑，且宽度接近对称，避免把暗场景、
     * 一侧有字幕的黑边误裁；全黑画面不裁。裁切无损，不缩放。
     */
    private fun blackBarCrop(bitmap: Bitmap): IntArray? {
        val w = bitmap.width
        val h = bitmap.height
        if (w < 16 || h < 16) return null

        val row = IntArray(w)
        val col = IntArray(h)
        fun rowBlack(y: Int): Boolean {
            bitmap.getPixels(row, 0, w, 0, y, w, 1)
            for (c in row) if (!isBlack(c)) return false
            return true
        }
        fun colBlack(x: Int, y0: Int, y1: Int): Boolean {
            val len = y1 - y0
            bitmap.getPixels(col, 0, 1, x, y0, 1, len)
            for (i in 0 until len) if (!isBlack(col[i])) return false
            return true
        }

        var top = 0
        while (top < h / 2 && rowBlack(top)) top++
        var bottom = 0
        while (bottom < h / 2 && rowBlack(h - 1 - bottom)) bottom++
        val (cutTop, cutBottom) = symmetricBars(top, bottom, h)

        val y0 = cutTop
        val y1 = h - cutBottom
        var left = 0
        while (left < w / 2 && colBlack(left, y0, y1)) left++
        var right = 0
        while (right < w / 2 && colBlack(w - 1 - right, y0, y1)) right++
        val (cutLeft, cutRight) = symmetricBars(left, right, w)

        if (cutTop == 0 && cutBottom == 0 && cutLeft == 0 && cutRight == 0) return null
        return intArrayOf(cutLeft, cutTop, w - cutLeft - cutRight, h - cutTop - cutBottom)
    }

    /** 两侧都是黑边（≥ 4px）、宽度接近、裁后保留 ≥ 20% 时才裁，否则这一方向不动 */
    private fun symmetricBars(a: Int, b: Int, size: Int): Pair<Int, Int> {
        if (a < 4 || b < 4) return 0 to 0
        if (a + b > size * 4 / 5) return 0 to 0
        if (kotlin.math.abs(a - b) > maxOf(4, (a + b) / 8)) return 0 to 0
        return a to b
    }

    private fun isBlack(c: Int): Boolean =
        (c shr 16 and 0xFF) <= 32 && (c shr 8 and 0xFF) <= 32 && (c and 0xFF) <= 32
}
