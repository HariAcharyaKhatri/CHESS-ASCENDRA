package com.haryx.chessascendra

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.UUID

class MainActivity : FlutterActivity(), TextToSpeech.OnInitListener {
    private val methodChannelName = "com.haryx.chessascendra/voice"
    private val eventChannelName = "com.haryx.chessascendra/voice_events"
    private val audioPermReqCode = 7401

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var isListening = false
    private var currentPreferOffline: Boolean? = null
    private var pendingStartRunnable: Runnable? = null
    private var needsRecreate = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        tts = TextToSpeech(this, this)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(hasAudioPermission())
                    "requestPermission" -> requestAudioPermission(result)
                    "isSpeechAvailable" -> result.success(SpeechRecognizer.isRecognitionAvailable(this))
                    "isOnDeviceAvailable" -> {
                        val available = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
                        } else {
                            false
                        }
                        result.success(available)
                    }
                    "isHeadsetConnected" -> result.success(checkHeadsetConnected())
                    "startListening" -> {
                        val locale = call.argument<String>("locale") ?: "en-IN"
                        val preferOffline = call.argument<Boolean>("preferOffline") ?: true
                        startListening(locale, preferOffline)
                        result.success(true)
                    }
                    "stopListening" -> {
                        stopListening()
                        result.success(true)
                    }
                    "cancelListening" -> {
                        cancelListening()
                        result.success(true)
                    }
                    "speak" -> {
                        val text = call.argument<String>("text") ?: ""
                        val locale = call.argument<String>("locale") ?: "en-IN"
                        val voiceName = call.argument<String>("voiceName")
                        val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                        val pitch = (call.argument<Double>("pitch") ?: 1.0).toFloat()
                        val volume = (call.argument<Double>("volume") ?: 0.9).toFloat()
                        result.success(speak(text, locale, voiceName, rate, pitch, volume))
                    }
                    "stopSpeaking" -> {
                        stopSpeaking()
                        result.success(true)
                    }
                    "listVoices" -> result.success(listVoices())
                    "release" -> {
                        releaseVoiceResources()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasAudioPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun requestAudioPermission(result: MethodChannel.Result) {
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        pendingPermResult = result
        ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.RECORD_AUDIO), audioPermReqCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == audioPermReqCode) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermResult?.success(granted)
            pendingPermResult = null
        }
    }

    private fun checkHeadsetConnected(): Boolean {
        val am = audioManager ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
                it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
            }
        } else {
            @Suppress("DEPRECATION")
            am.isWiredHeadsetOn || am.isBluetoothScoOn
        }
    }

    private fun emit(map: Map<String, Any?>) {
        mainHandler.post { eventSink?.success(map) }
    }

    private fun ensureRecognizer(preferOffline: Boolean) {
        if (recognizer != null && !needsRecreate && currentPreferOffline == preferOffline) return
        if (recognizer != null) {
            try {
                recognizer?.cancel()
                recognizer?.destroy()
            } catch (_: Exception) {}
            recognizer = null
        }
        needsRecreate = false
        currentPreferOffline = preferOffline
        recognizer = if (preferOffline &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
        ) {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
        } else {
            SpeechRecognizer.createSpeechRecognizer(this)
        }

        recognizer?.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                isListening = true
                emit(mapOf("type" to "status", "status" to "listening"))
            }

            override fun onBeginningOfSpeech() {
                emit(mapOf("type" to "status", "status" to "recognizing"))
            }

            override fun onRmsChanged(rmsdB: Float) {
                emit(mapOf("type" to "rms", "rms" to rmsdB.toDouble()))
            }

            override fun onBufferReceived(buffer: ByteArray?) {}

            override fun onEndOfSpeech() {
                isListening = false
                emit(mapOf("type" to "status", "status" to "processing"))
            }

            override fun onError(error: Int) {
                isListening = false
                if (error == SpeechRecognizer.ERROR_CLIENT ||
                    error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY ||
                    error == SpeechRecognizer.ERROR_SERVER_DISCONNECTED
                ) {
                    needsRecreate = true
                }
                emit(mapOf("type" to "error", "code" to error, "message" to speechErrorName(error)))
            }

            override fun onResults(results: Bundle?) {
                isListening = false
                val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION) ?: arrayListOf()
                val scores = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                val confidence = if (scores != null && scores.isNotEmpty()) scores[0].toDouble() else 0.8
                emit(
                    mapOf(
                        "type" to "final",
                        "text" to (matches.firstOrNull() ?: ""),
                        "alternatives" to matches,
                        "confidence" to confidence,
                    ),
                )
            }

            override fun onPartialResults(partialResults: Bundle?) {
                val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                val text = matches?.firstOrNull() ?: return
                emit(mapOf("type" to "partial", "text" to text))
            }

            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
    }

    private fun startListening(localeTag: String, preferOffline: Boolean) {
        if (!hasAudioPermission()) {
            emit(mapOf("type" to "error", "code" to -1, "message" to "permission_denied"))
            return
        }
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            emit(mapOf("type" to "error", "code" to -2, "message" to "speech_unavailable"))
            return
        }
        stopSpeaking()
        pendingStartRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = Runnable {
            pendingStartRunnable = null
            try {
                // Reuse the existing recognizer instance to prevent Android 16 AiAi
                // "Client has opened 2 sessions" / "Pipe closed" failures!
                val willRecreate = recognizer == null || needsRecreate || currentPreferOffline != preferOffline
                if (!willRecreate && isListening) {
                    try {
                        recognizer?.cancel()
                    } catch (_: Exception) {}
                    isListening = false
                }
                ensureRecognizer(preferOffline)
                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, localeTag)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
                    putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, preferOffline)
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1500L)
                    putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1200L)
                }
                isListening = true
                recognizer?.startListening(intent)
            } catch (e: Exception) {
                isListening = false
                needsRecreate = true
                emit(mapOf("type" to "error", "code" to -3, "message" to (e.message ?: "start_failed")))
            }
        }
        pendingStartRunnable = runnable
        val delayMs = if (needsRecreate) 260L else 60L
        mainHandler.postDelayed(runnable, delayMs)
    }

    private fun stopListening() {
        pendingStartRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingStartRunnable = null
        mainHandler.post {
            isListening = false
            try {
                recognizer?.stopListening()
            } catch (_: Exception) {}
        }
    }

    private fun cancelListening() {
        pendingStartRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingStartRunnable = null
        mainHandler.post {
            isListening = false
            try {
                recognizer?.cancel()
            } catch (_: Exception) {}
        }
    }

    override fun onInit(status: Int) {
        ttsReady = status == TextToSpeech.SUCCESS
        if (!ttsReady) return
        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {
                emit(mapOf("type" to "tts_start", "id" to utteranceId))
            }

            override fun onDone(utteranceId: String?) {
                abandonAudioFocus()
                emit(mapOf("type" to "tts_done", "id" to utteranceId))
            }

            override fun onStop(utteranceId: String?, interrupted: Boolean) {
                abandonAudioFocus()
                emit(mapOf("type" to "tts_done", "id" to utteranceId))
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                abandonAudioFocus()
                emit(mapOf("type" to "tts_error", "id" to utteranceId))
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                abandonAudioFocus()
                emit(mapOf("type" to "tts_error", "id" to utteranceId))
            }
        })
    }

    private fun requestAudioFocus() {
        val am = audioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_ACCESSIBILITY)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .build()
            audioFocusRequest = req
            am.requestAudioFocus(req)
        }
    }

    private fun abandonAudioFocus() {
        val am = audioManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            audioFocusRequest?.let { am.abandonAudioFocusRequest(it) }
        }
    }

    private fun speak(
        text: String,
        localeTag: String,
        voiceName: String?,
        rate: Float,
        pitch: Float,
        volume: Float,
    ): Boolean {
        val engine = tts
        if (!ttsReady || engine == null || text.isBlank()) return false
        cancelListening()
        requestAudioFocus()
        val loc = Locale.forLanguageTag(localeTag)
        engine.language = loc
        if (!voiceName.isNullOrBlank()) {
            engine.voices?.firstOrNull { it.name == voiceName }?.let { engine.voice = it }
        }
        engine.setSpeechRate(rate.coerceIn(0.5f, 1.8f))
        engine.setPitch(pitch.coerceIn(0.6f, 1.5f))
        val params = Bundle().apply {
            putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, volume.coerceIn(0f, 1f))
        }
        val id = UUID.randomUUID().toString()
        val res = engine.speak(text, TextToSpeech.QUEUE_FLUSH, params, id)
        return res == TextToSpeech.SUCCESS
    }

    private fun stopSpeaking() {
        try {
            tts?.stop()
        } catch (_: Exception) {}
        abandonAudioFocus()
    }

    private fun listVoices(): List<Map<String, String>> {
        val engine = tts ?: return emptyList()
        if (!ttsReady) return emptyList()
        return engine.voices
            ?.filter { it.locale.language == "en" || it.locale.language == "hi" }
            ?.take(40)
            ?.map {
                mapOf(
                    "name" to it.name,
                    "locale" to it.locale.toLanguageTag(),
                )
            } ?: emptyList()
    }

    private fun speechErrorName(code: Int): String = when (code) {
        SpeechRecognizer.ERROR_AUDIO -> "audio_error"
        SpeechRecognizer.ERROR_CLIENT -> "client_error"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission_denied"
        SpeechRecognizer.ERROR_NETWORK -> "network_error"
        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "network_timeout"
        SpeechRecognizer.ERROR_NO_MATCH -> "no_match"
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "recognizer_busy"
        SpeechRecognizer.ERROR_SERVER -> "server_error"
        SpeechRecognizer.ERROR_SERVER_DISCONNECTED -> "server_disconnected"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "speech_timeout"
        else -> "error_$code"
    }

    private fun releaseVoiceResources() {
        isListening = false
        needsRecreate = false
        currentPreferOffline = null
        pendingStartRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingStartRunnable = null
        mainHandler.post {
            try {
                recognizer?.cancel()
                recognizer?.destroy()
            } catch (_: Exception) {}
            recognizer = null
        }
        stopSpeaking()
    }

    override fun onPause() {
        if (isListening) cancelListening()
        super.onPause()
    }

    override fun onDestroy() {
        releaseVoiceResources()
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }
}
