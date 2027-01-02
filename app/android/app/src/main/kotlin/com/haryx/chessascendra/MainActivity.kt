package com.haryx.chessascendra

import android.Manifest
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Locale
import java.util.UUID

class MainActivity : FlutterActivity(), TextToSpeech.OnInitListener {
    private val methodChannelName = "com.haryx.chessascendra/voice"
    private val eventChannelName = "com.haryx.chessascendra/voice_events"
    private val updaterChannelName = "com.haryx.chessascendra/updater"
    private val mediaChannelName = "com.haryx.chessascendra/media"
    private val audioPermReqCode = 7401
    private val pickImageReqCode = 7402
    private val exportPgnReqCode = 7403
    private var pendingPgnResult: MethodChannel.Result? = null
    private var pendingPgnText: String? = null
    private var pendingImageResult: MethodChannel.Result? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var recognizer: SpeechRecognizer? = null
    private var voskRecognizer: VoskChessRecognizer? = null
    private var activeUsingVosk = false
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var audioManager: AudioManager? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var activeRequest: Long? = null
    private var utterance: String? = null
    private var currentPreferOffline: Boolean? = null
    private var pendingStartRunnable: Runnable? = null
    private var needsRecreate = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        voskRecognizer = VoskChessRecognizer(applicationContext, mainHandler).also { vosk ->
            vosk.modelStatusListener = { status ->
                emit(mapOf("type" to "model_status", "modelStatus" to status))
            }
            if (vosk.getModelStatus()["status"] == "installed") vosk.prepareModel()
        }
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
                    "getVoskModelStatus" -> result.success(voskRecognizer?.getModelStatus())
                    "prepareVoskModel" -> result.success(voskRecognizer?.prepareModel())
                    "startListening" -> {
                        val requestedLocale = call.argument<String>("locale") ?: "en-IN"
                        val locale = if (requestedLocale.startsWith("en-", ignoreCase = true)) requestedLocale else "en-IN"
                        val preferOffline = call.argument<Boolean>("preferOffline") ?: true
                        val engine = call.argument<String>("engine") ?: "android"
                        val id = call.argument<Number>("requestId")?.toLong()
                        val biasingStrings = call.argument<List<String>>("biasingStrings")
                            ?.filter { it.isNotBlank() }
                            ?.take(100)
                            .orEmpty()
                        val grammar = call.argument<List<String>>("grammar")
                            ?.filter { it.isNotBlank() }
                            .orEmpty()
                        result.success(
                            id != null && startListening(id, locale, preferOffline, biasingStrings, engine, grammar),
                        )
                    }
                    "updateGrammar" -> {
                        val grammar = call.argument<List<String>>("grammar")
                            ?.filter { it.isNotBlank() }
                            .orEmpty()
                        voskRecognizer?.updateGrammar(grammar)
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updaterChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> result.success(getInstalledAppVersion())
                    "canRequestPackageInstalls" -> {
                        val canInstall = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(canInstall)
                    }
                    "openInstallPermissionSettings" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_ERROR", e.message, null)
                        }
                    }
                    "sha256File" -> {
                        val filePath = call.argument<String>("path")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is required", null)
                        } else {
                            Thread {
                                try {
                                    val digest = computeFileSha256(filePath)
                                    mainHandler.post { result.success(digest) }
                                } catch (e: Exception) {
                                    mainHandler.post { result.error("HASH_ERROR", e.message, null) }
                                }
                            }.start()
                        }
                    }
                    "openReleasePage" -> {
                        try {
                            // Fixed official repository page; no arbitrary URL passed from Dart.
                            val intent = Intent(Intent.ACTION_VIEW,
                                Uri.parse("https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest"))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("RELEASE_PAGE_ERROR", e.message, null)
                        }
                    }
                    "installApk" -> {
                        val filePath = call.argument<String>("path")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is required", null)
                        } else {
                            try {
                                launchApkInstaller(filePath)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("INSTALL_ERROR", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "exportPgn" -> {
                        val pgn = call.argument<String>("pgn")
                        if (pgn.isNullOrBlank() || pgn.length > 1_000_000) {
                            result.error("INVALID_PGN", "PGN unavailable or too large", null)
                        } else if (pendingPgnResult != null) {
                            result.error("BUSY", "A document export is already open", null)
                        } else {
                            pendingPgnResult = result
                            pendingPgnText = pgn
                            try {
                                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "application/x-chess-pgn"
                                    putExtra(Intent.EXTRA_TITLE, "Chess-Ascendra.pgn")
                                }
                                startActivityForResult(intent, exportPgnReqCode)
                            } catch (e: Exception) {
                                pendingPgnResult = null
                                pendingPgnText = null
                                result.error("EXPORT_ERROR", e.message, null)
                            }
                        }
                    }
                    "shareGame" -> {
                        val pgn = call.argument<String>("pgn")
                        if (pgn.isNullOrBlank()) {
                            result.error("EMPTY_GAME", "PGN unavailable", null)
                        } else {
                            try {
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_TEXT, pgn)
                                }
                                startActivity(Intent.createChooser(intent, "Share Game"))
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("SHARE_ERROR", e.message, null)
                            }
                        }
                    }
                    "pickImage" -> {
                        if (pendingImageResult != null) {
                            result.error("BUSY", "Image picker already open", null)
                            return@setMethodCallHandler
                        }
                        pendingImageResult = result
                        try {
                            val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                                type = "image/*"
                                addCategory(Intent.CATEGORY_OPENABLE)
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(Intent.createChooser(intent, "Choose profile photo"), pickImageReqCode)
                        } catch (e: Exception) {
                            pendingImageResult = null
                            result.error("PICK_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Deprecated in AndroidX ComponentActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == exportPgnReqCode) {
            val cb = pendingPgnResult ?: return
            val pgn = pendingPgnText
            pendingPgnResult = null
            pendingPgnText = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null || pgn == null) {
                cb.success(false)
                return
            }
            Thread {
                try {
                    val stream = contentResolver.openOutputStream(uri)
                        ?: throw IllegalStateException("Could not open destination")
                    stream.use { it.write(pgn.toByteArray(Charsets.UTF_8)) }
                    mainHandler.post { cb.success(true) }
                } catch (e: Exception) {
                    mainHandler.post { cb.error("EXPORT_ERROR", e.message, null) }
                }
            }.start()
            return
        }
        if (requestCode == pickImageReqCode) {
            val cb = pendingImageResult ?: return
            pendingImageResult = null
            if (resultCode != RESULT_OK || data?.data == null) {
                cb.success(null)
                return
            }
            val uri = data.data!!
            Thread {
                try {
                    val maxBytes = 5 * 1024 * 1024
                    val bytes = contentResolver.openInputStream(uri)?.use { input ->
                        val out = java.io.ByteArrayOutputStream()
                        val buf = ByteArray(16 * 1024)
                        var total = 0
                        while (true) {
                            val n = input.read(buf)
                            if (n <= 0) break
                            total += n
                            if (total > maxBytes) {
                                throw IllegalStateException("Selected image exceeds 5 MB limit")
                            }
                            out.write(buf, 0, n)
                        }
                        out.toByteArray()
                    }
                    mainHandler.post { cb.success(bytes) }
                } catch (e: Exception) {
                    mainHandler.post { cb.error("READ_ERROR", e.message, null) }
                }
            }.start()
        }
    }

    private fun getInstalledAppVersion(): Map<String, Any> {
        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(packageName, PackageManager.PackageInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            pkgInfo.versionCode.toLong()
        }
        val updatesDir = File(cacheDir, "updates").apply { mkdirs() }
        return mapOf(
            "versionName" to (pkgInfo.versionName ?: "1.0.0"),
            "versionCode" to code,
            "updatesDir" to updatesDir.absolutePath,
            "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
        )
    }

    private fun computeFileSha256(filePath: String): String {
        val allowedRoot = File(cacheDir, "updates").canonicalPath
        val target = File(filePath).canonicalFile
        if (!target.path.startsWith(allowedRoot + File.separator)) {
            throw SecurityException("APK path must reside inside updates cache directory")
        }
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(64 * 1024)
        FileInputStream(target).use { input ->
            var read = input.read(buf)
            while (read > 0) {
                md.update(buf, 0, read)
                read = input.read(buf)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun launchApkInstaller(filePath: String) {
        if (isFinishing || isDestroyed) {
            throw IllegalStateException("Return to Chess Ascendra to open the installer")
        }
        val allowedRoot = File(cacheDir, "updates").canonicalPath
        val apkFile = File(filePath).canonicalFile
        if (!apkFile.path.startsWith(allowedRoot + File.separator) || !apkFile.isFile) {
            throw SecurityException("Invalid or missing update APK file")
        }
        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            apkFile,
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            clipData = ClipData.newRawUri("Chess Ascendra update", apkUri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            // Launch from the current Activity task (not a separate task).
            // Android still controls its consent and signature checks.
        }
        startActivity(intent)
    }

    private fun hasAudioPermission(): Boolean =
        ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun requestAudioPermission(result: MethodChannel.Result) {
        if (hasAudioPermission()) {
            result.success(true)
            return
        }
        if (pendingPermResult != null) {
            result.success(false)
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

    // Keep the service connection across completed turns. Never reuse an
    // in-flight recognizer which had to be cancelled or timed out.
    private fun ensureRecognizer(offline: Boolean): SpeechRecognizer {
        val current = recognizer
        if (current != null && !needsRecreate && currentPreferOffline == offline) return current
        current?.destroy()
        recognizer = null
        val next = if (offline && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
        } else {
            SpeechRecognizer.createSpeechRecognizer(this)
        }
        recognizer = next
        needsRecreate = false
        currentPreferOffline = offline
        return next
    }

    private fun listenerFor(id: Long) = object : RecognitionListener {
        private fun send(type: String, vararg fields: Pair<String, Any?>) {
            if (id != activeRequest) return
            if (type == "final" || type == "error") activeRequest = null
            emit(mapOf("type" to type, "requestId" to id, *fields))
        }

        override fun onReadyForSpeech(params: Bundle?) {
            if (id != activeRequest) return
            vibrateReadyCue()
            send("status", "status" to "listening")
        }
        override fun onBeginningOfSpeech() = send("status", "status" to "recognizing")
        override fun onEndOfSpeech() = send("status", "status" to "processing")
        override fun onRmsChanged(rmsdB: Float) {}
        override fun onBufferReceived(buffer: ByteArray?) {}
        override fun onEvent(eventType: Int, params: Bundle?) {}

        override fun onError(error: Int) {
            if (id != activeRequest) return
            if (error == SpeechRecognizer.ERROR_CLIENT ||
                error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY ||
                error == SpeechRecognizer.ERROR_SERVER_DISCONNECTED ||
                error == SpeechRecognizer.ERROR_AUDIO
            ) needsRecreate = true
            send("error", "code" to error, "message" to speechErrorName(error))
        }

        override fun onResults(results: Bundle?) {
            val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty()
            val scores = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
            val confidences = matches.indices.map { i ->
                scores?.getOrNull(i)?.toDouble()?.takeIf { it.isFinite() && it in 0.0..1.0 }
            }
            send("final", "text" to matches.firstOrNull().orEmpty(), "alternatives" to matches,
                "confidence" to confidences.firstOrNull(),
                "alternativeConfidences" to confidences)
        }

        override fun onPartialResults(partialResults: Bundle?) {
            val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                ?.firstOrNull() ?: return
            send("partial", "text" to text)
        }
    }

    private fun vibrateReadyCue() {
        try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            } ?: return
            if (!vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(45L, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(45L)
            }
        } catch (_: Exception) {}
    }

    private fun startListening(
        id: Long,
        localeTag: String,
        preferOffline: Boolean,
        biasingStrings: List<String> = emptyList(),
        engineType: String = "android",
        grammar: List<String> = emptyList(),
    ): Boolean {
        if (activeRequest != null) cancelListening()
        stopSpeaking()
        activeRequest = id
        val useVosk = engineType == "vosk"
        activeUsingVosk = useVosk
        val runnable = Runnable {
            if (id != activeRequest) return@Runnable
            pendingStartRunnable = null
            fun fail(reason: String) {
                activeRequest = null
                activeUsingVosk = false
                emit(mapOf("type" to "error", "requestId" to id, "message" to reason))
            }
            if (useVosk) {
                when {
                    !hasAudioPermission() -> fail("permission_denied")
                    audioManager?.isMicrophoneMute == true -> fail("mic_muted")
                    else -> {
                        val vosk = voskRecognizer
                        if (vosk == null) {
                            fail("vosk_unavailable")
                        } else {
                            vosk.startListening(
                                id = id,
                                grammarPhrases = grammar,
                                onReady = {
                                    if (id != activeRequest) return@startListening
                                    vibrateReadyCue()
                                    emit(mapOf("type" to "status", "requestId" to id, "status" to "listening"))
                                },
                                onPartial = { partial ->
                                    if (id != activeRequest) return@startListening
                                    emit(mapOf("type" to "partial", "requestId" to id, "text" to partial))
                                },
                                onFinal = { text, alts, rawScores, joinedFragment ->
                                    if (id != activeRequest) return@startListening
                                    activeRequest = null
                                    activeUsingVosk = false
                                    emit(
                                        mapOf(
                                            "type" to "final",
                                            "requestId" to id,
                                            "text" to text,
                                            "alternatives" to alts,
                                            // Vosk N-best scores are not calibrated probabilities.
                                            "confidence" to null,
                                            "alternativeConfidences" to List<Double?>(alts.size) { null },
                                            "alternativeScores" to rawScores,
                                            "joinedFragment" to joinedFragment,
                                        ),
                                    )
                                },
                                onError = { reason ->
                                    if (id != activeRequest) return@startListening
                                    activeRequest = null
                                    activeUsingVosk = false
                                    emit(mapOf("type" to "error", "requestId" to id, "message" to reason))
                                },
                            )
                        }
                    }
                }
                return@Runnable
            }
            try {
                // Prefer the device's default SpeechRecognizer (e.g., GoogleTTSRecognitionService,
                // which supports hybrid SODA offline + online S3 reliably). Only fall back to
                // createOnDeviceSpeechRecognizer (AiAi) if no system recognition service exists,
                // because Android 16 AiAi drops audio pipes silently on this device class.
                val hasSystemService = SpeechRecognizer.isRecognitionAvailable(this)
                val useDedicatedOnDevice = !hasSystemService &&
                    preferOffline &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
                when {
                    !hasAudioPermission() -> fail("permission_denied")
                    audioManager?.isMicrophoneMute == true -> fail("mic_muted")
                    !useDedicatedOnDevice && !hasSystemService -> fail("speech_unavailable")
                    else -> {
                        val engine = ensureRecognizer(useDedicatedOnDevice)
                        engine.setRecognitionListener(listenerFor(id))
                        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, localeTag)
                            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
                            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1500L)
                            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_POSSIBLY_COMPLETE_SILENCE_LENGTH_MILLIS, 1200L)
                            if (preferOffline) putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && biasingStrings.isNotEmpty()) {
                                putStringArrayListExtra(
                                    RecognizerIntent.EXTRA_BIASING_STRINGS,
                                    ArrayList(biasingStrings),
                                )
                            }
                        }
                        engine.startListening(intent)
                    }
                }
            } catch (_: SecurityException) {
                needsRecreate = true
                fail("permission_denied")
            } catch (_: Exception) {
                needsRecreate = true
                fail("start_failed")
            }
        }
        pendingStartRunnable = runnable
        // Acceptance only queues the start. onReadyForSpeech signals readiness.
        return mainHandler.postDelayed(runnable, if (needsRecreate) 300L else 60L)
    }

    private fun stopListening() {
        if (pendingStartRunnable != null) {
            cancelListening()
        } else if (activeUsingVosk) {
            voskRecognizer?.stop()
        } else if (activeRequest != null) {
            try {
                recognizer?.stopListening()
            } catch (_: Exception) {
                cancelListening()
            }
        }
    }

    private fun cancelListening() {
        val pending = pendingStartRunnable
        pending?.let { mainHandler.removeCallbacks(it) }
        pendingStartRunnable = null
        val wasVosk = activeUsingVosk
        activeUsingVosk = false
        if (activeRequest == null) {
            if (wasVosk) voskRecognizer?.cancel()
            return
        }
        activeRequest = null
        if (pending != null) return
        if (wasVosk) {
            voskRecognizer?.cancel()
            return
        }
        needsRecreate = true
        try {
            recognizer?.cancel()
        } catch (_: Exception) {}
        try {
            recognizer?.destroy()
        } catch (_: Exception) {}
        recognizer = null
    }

    override fun onInit(status: Int) {
        ttsReady = status == TextToSpeech.SUCCESS
        if (!ttsReady) return
        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            private fun report(id: String?, type: String) {
                mainHandler.post {
                    // QUEUE_FLUSH can finish the old announcement after a new
                    // one started. Never let it reopen or cancel the mic.
                    if (id == null || id != utterance) return@post
                    if (type != "tts_start") {
                        utterance = null
                        abandonAudioFocus()
                    }
                    eventSink?.success(mapOf("type" to type, "id" to id))
                }
            }

            override fun onStart(utteranceId: String?) = report(utteranceId, "tts_start")
            override fun onDone(utteranceId: String?) = report(utteranceId, "tts_done")
            override fun onStop(utteranceId: String?, interrupted: Boolean) = report(utteranceId, "tts_done")
            override fun onError(utteranceId: String?, errorCode: Int) = report(utteranceId, "tts_error")

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) = report(utteranceId, "tts_error")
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
            audioFocusRequest = null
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
        abandonAudioFocus()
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
        utterance = id
        val res = engine.speak(text, TextToSpeech.QUEUE_FLUSH, params, id)
        if (res != TextToSpeech.SUCCESS) {
            utterance = null
            abandonAudioFocus()
            return false
        }
        return true
    }

    private fun stopSpeaking() {
        utterance = null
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
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED -> "language_not_supported"
        SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE -> "language_unavailable"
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
        cancelListening()
        try {
            recognizer?.destroy()
        } catch (_: Exception) {}
        recognizer = null
        needsRecreate = false
        currentPreferOffline = null
        stopSpeaking()
    }

    override fun onPause() {
        cancelListening()
        super.onPause()
    }

    override fun onDestroy() {
        releaseVoiceResources()
        voskRecognizer?.release()
        voskRecognizer = null
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }
}
