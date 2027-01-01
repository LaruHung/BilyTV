package com.bili.tv.bili_tv_app

import android.media.MediaCodecList
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import android.content.ActivityNotFoundException
import android.content.Intent
import android.speech.RecognizerIntent

class MainActivity : FlutterActivity() {
    private val CODEC_CHANNEL = "com.bili.tv/codec"
    // BilyTV 自動更新（下載與驗證在 Dart；此處只做 APK 檢查與系統安裝）
    private val UPDATE_CHANNEL = "io.github.laruhung.bilytv/update"
    private var updateChannel: MethodChannel? = null
    // 語音搜尋：呼叫系統語音辨識（不需要麥克風權限，錄音由系統處理）
    private val SPEECH_CHANNEL = "io.github.laruhung.bilytv/speech"
    private val SPEECH_REQUEST = 7301
    private var speechResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        setupUpdateChannel(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SPEECH_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "listen") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            speechResult?.success(null)
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-TW")
                putExtra(RecognizerIntent.EXTRA_PROMPT, "請說出要搜尋的內容")
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            try {
                speechResult = result
                startActivityForResult(intent, SPEECH_REQUEST)
            } catch (e: ActivityNotFoundException) {
                speechResult = null
                result.error("UNSUPPORTED", "no speech recognizer", null)
            }
        }

        // 编码器检测 Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CODEC_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getHardwareDecoders" -> {
                    try {
                        val hwCodecs = getHardwareDecoders()
                        result.success(hwCodecs)
                    } catch (e: Exception) {
                        result.error("CODEC_ERROR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun setupUpdateChannel(flutterEngine: FlutterEngine) {
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
        updateChannel = channel
        val main = Handler(Looper.getMainLooper())
        Updater.statusListener = { status, message ->
            main.post { updateChannel?.invokeMethod("installStatus", mapOf("status" to status, "message" to message)) }
        }
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "canRequestInstall" -> result.success(Updater.canRequestInstall(this))
                    "openInstallSettings" -> result.success(Updater.openInstallSettings(this))
                    "freeBytes" -> result.success(Updater.freeBytes(this))
                    "abandonStaleSessions" -> result.success(Updater.abandonStaleSessions(this))
                    "inspect" -> {
                        // 解析 APK 與讀簽章比較慢，放到背景執行緒，結果回主執行緒再回報
                        val path = call.argument<String>("path")!!
                        Thread {
                            try {
                                val info = Updater.inspect(this, path)
                                main.post { result.success(info) }
                            } catch (e: Exception) {
                                main.post { result.error("UPDATE_ERROR", e.javaClass.simpleName + ": " + (e.message ?: ""), null) }
                            }
                        }.start()
                    }
                    "install" -> {
                        val path = call.argument<String>("path")!!
                        Thread {
                            try {
                                Updater.install(this, path)
                                main.post { result.success(true) }
                            } catch (e: Exception) {
                                main.post { result.error("INSTALL_ERROR", e.javaClass.simpleName + ": " + (e.message ?: ""), null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("UPDATE_ERROR", e.javaClass.simpleName + ": " + (e.message ?: ""), null)
            }
        }
    }

    @Deprecated("FlutterActivity still routes results here")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != SPEECH_REQUEST) return
        val text = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull()
        speechResult?.success(if (resultCode == RESULT_OK) text else null)
        speechResult = null
    }

    override fun onDestroy() {
        Updater.statusListener = null
        updateChannel = null
        super.onDestroy()
    }

    // 获取硬件解码器支持的格式
    private fun getHardwareDecoders(): List<String> {
        val supportedFormats = mutableSetOf<String>()
        val codecList = MediaCodecList(MediaCodecList.ALL_CODECS)

        for (info in codecList.codecInfos) {
            // 只检查解码器，跳过编码器
            if (info.isEncoder) continue

            // 检查是否是硬件解码器 (不包含 google/software)
            val name = info.name.lowercase()
            val isHardware = !name.contains("google") &&
                            !name.contains("software") &&
                            !name.contains("sw") &&
                            !name.startsWith("c2.android")

            if (isHardware) {
                for (type in info.supportedTypes) {
                    when {
                        type.equals("video/avc", ignoreCase = true) -> supportedFormats.add("avc")
                        type.equals("video/hevc", ignoreCase = true) -> supportedFormats.add("hevc")
                        type.equals("video/av01", ignoreCase = true) -> supportedFormats.add("av1")
                        type.equals("video/x-vnd.on2.vp9", ignoreCase = true) -> supportedFormats.add("vp9")
                    }
                }
            }
        }

        return supportedFormats.toList()
    }
}
