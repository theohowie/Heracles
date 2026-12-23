package com.theohowie.heracles.bridge

import android.content.Context
import android.media.MediaPlayer
import android.os.Build
import android.speech.tts.TextToSpeech
import android.util.Log
import java.io.File
import java.util.Locale
import java.util.UUID

/**
 * Android 原生 TextToSpeech 桥接（方案一：零依赖、零费用、离线可用）。
 *
 * 初始化为异步；尚未 ready 时暂存待播报句子，ready 后自动按序播报，避免丢第一句。
 */
class VoiceTtsBridge(context: Context) {
    private val appContext: Context = context.applicationContext

    @Volatile
    private var tts: TextToSpeech? = null

    @Volatile
    private var ready: Boolean = false

    @Volatile
    private var initFailed: Boolean = false

    private var speechRate: Float = 1.0f
    private val pendingQueue = ArrayDeque<Pair<String, Boolean>>()
    private var mediaPlayer: MediaPlayer? = null
    private var tempAudioFile: File? = null

    companion object {
        private const val TAG = "HERC-TTS"
    }

    private fun ensureInit() {
        if (tts != null || initFailed) return
        synchronized(this) {
            if (tts != null || initFailed) return
            try {
                tts = TextToSpeech(appContext) { status ->
                    if (status == TextToSpeech.SUCCESS) {
                        val engine = tts
                        if (engine != null) {
                            val zhRes = engine.setLanguage(Locale.SIMPLIFIED_CHINESE)
                            if (zhRes == TextToSpeech.LANG_MISSING_DATA ||
                                zhRes == TextToSpeech.LANG_NOT_SUPPORTED
                            ) {
                                engine.setLanguage(Locale.getDefault())
                            }
                            engine.setSpeechRate(speechRate)
                        }
                        ready = true
                        flushPending()
                    } else {
                        initFailed = true
                        synchronized(pendingQueue) { pendingQueue.clear() }
                        Log.w(TAG, "TextToSpeech init failed: status=$status")
                    }
                }
            } catch (e: Throwable) {
                initFailed = true
                Log.w(TAG, "TextToSpeech init threw: ${e.javaClass.simpleName} ${e.message}")
            }
        }
    }

    private fun flushPending() {
        val batch = mutableListOf<Pair<String, Boolean>>()
        synchronized(pendingQueue) {
            while (pendingQueue.isNotEmpty()) {
                batch.add(pendingQueue.removeFirst())
            }
        }
        for ((text, flush) in batch) {
            speakNow(text, flush)
        }
    }

    private fun speakNow(text: String, flush: Boolean) {
        val engine = tts ?: return
        val mode = if (flush) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
        val utteranceId = UUID.randomUUID().toString()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            engine.speak(text, mode, null, utteranceId)
        } else {
            @Suppress("DEPRECATION")
            engine.speak(text, mode, null)
        }
    }

    fun speak(text: String, flush: Boolean = false): Map<String, Any?> {
        val cleaned = text.trim()
        if (cleaned.isEmpty()) return mapOf("ok" to true, "skipped" to true)
        ensureInit()
        if (initFailed) {
            return mapOf("ok" to false, "error" to "系统语音合成引擎初始化失败")
        }
        if (!ready) {
            synchronized(pendingQueue) {
                if (flush) pendingQueue.clear()
                pendingQueue.addLast(cleaned to flush)
            }
            return mapOf("ok" to true, "queued" to true)
        }
        speakNow(cleaned, flush)
        return mapOf("ok" to true)
    }

    fun playBytes(bytes: ByteArray): Map<String, Any?> {
        if (bytes.isEmpty()) return mapOf("ok" to false, "error" to "音频数据为空")
        return try {
            stopMediaPlayer()
            val file = File(appContext.cacheDir, "tts_${UUID.randomUUID()}.mp3")
            file.writeBytes(bytes)
            tempAudioFile = file
            val mp = MediaPlayer()
            mp.setDataSource(file.absolutePath)
            mp.setOnCompletionListener { stopMediaPlayer() }
            mp.setOnErrorListener { _, _, _ ->
                stopMediaPlayer()
                true
            }
            mp.prepare()
            mp.start()
            mediaPlayer = mp
            mapOf("ok" to true)
        } catch (e: Throwable) {
            stopMediaPlayer()
            mapOf("ok" to false, "error" to "播放云端语音失败：${e.javaClass.simpleName}")
        }
    }

    private fun stopMediaPlayer() {
        val mp = mediaPlayer
        mediaPlayer = null
        if (mp != null) {
            runCatching {
                if (mp.isPlaying) mp.stop()
                mp.release()
            }
        }
        val f = tempAudioFile
        tempAudioFile = null
        if (f != null) {
            runCatching { f.delete() }
        }
    }

    fun stop(): Map<String, Any?> {
        synchronized(pendingQueue) { pendingQueue.clear() }
        stopMediaPlayer()
        val engine = tts ?: return mapOf("ok" to true)
        runCatching { engine.stop() }
        return mapOf("ok" to true)
    }

    fun setRate(rate: Double): Map<String, Any?> {
        val clamped = rate.toFloat().coerceIn(0.5f, 2.0f)
        speechRate = clamped
        tts?.setSpeechRate(clamped)
        return mapOf("ok" to true, "rate" to clamped.toDouble())
    }

    fun isSpeaking(): Map<String, Any?> {
        val speaking = tts?.isSpeaking == true
        return mapOf("ok" to true, "speaking" to speaking)
    }

    fun shutdown() {
        synchronized(pendingQueue) { pendingQueue.clear() }
        stopMediaPlayer()
        val engine = tts
        tts = null
        ready = false
        if (engine != null) {
            runCatching {
                engine.stop()
                engine.shutdown()
            }
        }
    }
}
