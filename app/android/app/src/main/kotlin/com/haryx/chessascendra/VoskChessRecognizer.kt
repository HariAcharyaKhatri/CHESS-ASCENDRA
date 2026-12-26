package com.haryx.chessascendra

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.RecognitionListener
import org.vosk.android.SpeechService
import java.io.BufferedInputStream
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream

/**
 * Offline, chess-only grammar recognizer powered by `com.alphacephei:vosk-android`
 * using `vosk-model-small-en-in-0.4`. Raw audio stays strictly in memory.
 */
class VoskChessRecognizer(
    private val context: Context,
    private val mainHandler: Handler = Handler(Looper.getMainLooper()),
) {
    companion object {
        const val MODEL_NAME = "vosk-model-small-en-in-0.4"
        private const val MODEL_URL = "https://alphacephei.com/vosk/models/$MODEL_NAME.zip"
        private const val SAMPLE_RATE = 16000.0f
        private const val MAX_ALTERNATIVES = 5
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val modelsRoot = File(context.filesDir, "vosk")
    private val modelDir = File(modelsRoot, MODEL_NAME)

    @Volatile
    private var model: Model? = null

    @Volatile
    private var activeId: Long? = null

    @Volatile
    private var currentGrammar: List<String> = listOf("[unk]")

    @Volatile
    private var grammarDirty: Boolean = false

    private var recognizer: Recognizer? = null
    private var speechService: SpeechService? = null
    private var lastGrammarJson: String? = null

    @Volatile private var modelStatus: Map<String, Any?> = mapOf(
        "status" to if (isValidModelDir(modelDir)) "installed" else "not_downloaded"
    )
    private var preparing = false
    @Volatile private var released = false

    fun getModelStatus(): Map<String, Any?> = modelStatus

    private fun publishModel(status: String, message: String? = null, progress: Int? = null) {
        val update = mapOf("status" to status, "message" to message, "progress" to progress)
        modelStatus = update
        mainHandler.post { if (!released) modelStatusListener?.invoke(update) }
    }

    var modelStatusListener: ((Map<String, Any?>) -> Unit)? = null

    @Synchronized
    fun prepareModel(): Map<String, Any?> {
        if (released || model != null || preparing) return modelStatus
        preparing = true
        publishModel("loading", "Preparing offline chess model…")
        executor.execute {
            try {
                model = ensureModel()
                synchronized(this) {
                    preparing = false
                    publishModel("ready", "Offline voice model ready", 100)
                }
            } catch (_: Exception) {
                synchronized(this) {
                    preparing = false
                    publishModel("failed", "Could not prepare model. Retry in Voice Settings.")
                }
            }
        }
        return modelStatus
    }


    fun updateGrammar(phrases: List<String>) {
        val cleaned = normalizeGrammar(phrases)
        currentGrammar = cleaned
        grammarDirty = true
        // Do NOT call recognizer.setGrammar() in place: libvosk's native Recognizer::SetGrm()
        // can throw an uncatchable C++ kaldi::KaldiFatalError (SIGABRT) when called on a
        // previously used or concurrently finalized recognizer. Instead, startListening()
        // safely closes and recreates the Recognizer when the grammar JSON changes.
    }

    fun startListening(
        id: Long,
        grammarPhrases: List<String>,
        onReady: () -> Unit,
        onPartial: (String) -> Unit,
        onFinal: (String, List<String>, List<Double?>, Boolean) -> Unit,
        onError: (String) -> Unit,
    ) {
        cancel()
        activeId = id
        val normalized = normalizeGrammar(if (grammarPhrases.isNotEmpty()) grammarPhrases else currentGrammar)
        currentGrammar = normalized
        val grammarJson = JSONArray(normalized).toString()

        if (model == null) {
            prepareModel()
            activeId = null
            onError("model_not_ready")
            return
        }
        executor.execute {
            if (activeId != id) return@execute
            try {
                val loadedModel = model ?: return@execute
                if (activeId != id) return@execute

                // Always wait for any previous SpeechService thread to stop before resetting/closing Recognizer.
                synchronized(this) {
                    if (activeId != id) return@execute
                    stopServiceInternal()
                }
                val rec = recognizer
                val activeRec = if (rec != null && !grammarDirty && lastGrammarJson == grammarJson) {
                    try {
                        rec.reset()
                        rec
                    } catch (_: Exception) {
                        try {
                            rec.close()
                        } catch (_: Exception) {}
                        Recognizer(loadedModel, SAMPLE_RATE, grammarJson).also {
                            it.setMaxAlternatives(MAX_ALTERNATIVES)
                            recognizer = it
                            lastGrammarJson = grammarJson
                            grammarDirty = false
                        }
                    }
                } else {
                    try {
                        rec?.close()
                    } catch (_: Exception) {}
                    Recognizer(loadedModel, SAMPLE_RATE, grammarJson).also {
                        it.setMaxAlternatives(MAX_ALTERNATIVES)
                        recognizer = it
                        lastGrammarJson = grammarJson
                        grammarDirty = false
                    }
                }
                if (activeId != id) return@execute

                val fragments = VoskFragmentBuffer()
                var fragmentTimer: Runnable? = null
                fun clearFragmentTimer() {
                    fragmentTimer?.let { mainHandler.removeCallbacks(it) }
                    fragmentTimer = null
                }
                fun finishError(reason: String) {
                    if (activeId != id) return
                    clearFragmentTimer()
                    activeId = null
                    stopServiceInternal()
                    onError(reason)
                }
                fun handleResult(hypothesis: String?, isFinal: Boolean) {
                    if (activeId != id) return
                    val parsed = parseHypothesis(hypothesis.orEmpty())
                    val outcome = fragments.accept(parsed, android.os.SystemClock.elapsedRealtime(), isFinal)
                    when (outcome) {
                        is VoskFragmentOutcome.Wait -> {
                            if (outcome.text != null) {
                                onPartial(outcome.text)
                                clearFragmentTimer()
                                val timer = Runnable { finishError("incomplete_command") }
                                fragmentTimer = timer
                                mainHandler.postDelayed(timer, outcome.remainingMs)
                            }
                        }
                        is VoskFragmentOutcome.Reject -> finishError(outcome.reason)
                        is VoskFragmentOutcome.Complete -> {
                            clearFragmentTimer()
                            activeId = null
                            stopServiceInternal()
                            val candidates = outcome.candidates
                            onFinal(candidates.first().text, candidates.map { it.text },
                                candidates.map { it.rawScore }, outcome.joined)
                        }
                    }
                }
                val listener = object : RecognitionListener {
                    override fun onPartialResult(hypothesis: String?) {
                        if (activeId != id || hypothesis.isNullOrBlank()) return
                        val partial = try {
                            JSONObject(hypothesis).optString("partial").trim()
                        } catch (_: Exception) {
                            ""
                        }
                        if (VoskFragmentBuffer.knownText(partial) != null) {
                            mainHandler.post {
                                if (activeId == id) onPartial(partial)
                            }
                        }
                    }

                    override fun onResult(hypothesis: String?) {
                        handleResult(hypothesis, isFinal = false)
                    }

                    override fun onFinalResult(hypothesis: String?) {
                        handleResult(hypothesis, isFinal = true)
                    }

                    override fun onError(exception: Exception?) {
                        if (activeId != id) return
                        finishError(exception?.message ?: "vosk_error")
                    }

                    override fun onTimeout() {
                        if (activeId != id) return
                        finishError("speech_timeout")
                    }
                }

                val service = SpeechService(activeRec, SAMPLE_RATE)
                synchronized(this) {
                    if (activeId != id) {
                        service.shutdown()
                        return@execute
                    }
                    speechService = service
                    if (!service.startListening(listener, 16000)) {
                        throw IllegalStateException("Vosk speech service did not start")
                    }
                }
                mainHandler.post {
                    if (activeId == id) onReady()
                }
            } catch (e: Exception) {
                if (activeId != id) return@execute
                mainHandler.post {
                    if (activeId == id) {
                        activeId = null
                        stopServiceInternal()
                        onError("vosk_unavailable")
                    }
                }
            }
        }
    }

    private fun parseHypothesis(raw: String): List<VoskCandidate> {
        return try {
            val obj = JSONObject(raw)
            val altsArray = obj.optJSONArray("alternatives")
            val out = mutableListOf<VoskCandidate>()
            if (altsArray != null) {
                for (i in 0 until altsArray.length()) {
                    val item = altsArray.optJSONObject(i) ?: continue
                    val txt = VoskFragmentBuffer.knownText(item.optString("text")) ?: continue
                    val score = item.optDouble("confidence", Double.NaN).takeIf { it.isFinite() }
                    if (out.none { it.text == txt }) out.add(VoskCandidate(txt, score))
                }
            } else {
                val txt = VoskFragmentBuffer.knownText(obj.optString("text"))
                if (txt != null) out.add(VoskCandidate(txt, null))
            }
            out
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun stop() {
        val service = speechService
        if (service != null) {
            try {
                service.stop()
            } catch (_: Exception) {
                cancel()
            }
        }
    }

    fun cancel() {
        activeId = null
        stopServiceInternal()
    }

    @Synchronized
    private fun stopServiceInternal() {
        val service = speechService
        speechService = null
        if (service != null) {
            try {
                service.cancel()
            } catch (_: Exception) {}
            try {
                service.shutdown()
            } catch (_: Exception) {}
        }
    }

    fun release() {
        released = true
        cancel()
        executor.execute {
            try {
                recognizer?.close()
            } catch (_: Exception) {}
            recognizer = null
            lastGrammarJson = null
            try {
                model?.close()
            } catch (_: Exception) {}
            model = null
        }
        executor.shutdown()
    }

    private fun normalizeGrammar(phrases: List<String>): List<String> {
        val out = LinkedHashSet<String>()
        val allowed = Regex("[^a-z0-9\\s]")
        for (p in phrases) {
            val cleaned = p.trim().lowercase().replace(allowed, " ").replace(Regex("\\s+"), " ").trim()
            if (cleaned.isNotEmpty() && cleaned != "unk") out.add(cleaned)
        }
        out.add("yes")
        out.add("no")
        out.add("cancel")
        out.add("[unk]")
        return out.toList()
    }

    private fun isValidModelDir(dir: File): Boolean =
        dir.isDirectory &&
            File(dir, "conf/model.conf").isFile && File(dir, "am/final.mdl").isFile

    private fun ensureModel(): Model {
        if (isValidModelDir(modelDir)) {
            return Model(modelDir.absolutePath)
        }

        // Support optional pre-bundled asset folder if supplied later.
        val bundledEntries = try {
            context.assets.list(MODEL_NAME)
        } catch (_: Exception) {
            null
        }
        if (bundledEntries != null && bundledEntries.isNotEmpty()) {
            val tmpDir = File(modelsRoot, "$MODEL_NAME.unpack")
            tmpDir.deleteRecursively()
            tmpDir.mkdirs()
            copyAssetFolder(MODEL_NAME, tmpDir)
            if (isValidModelDir(tmpDir)) {
                modelDir.deleteRecursively()
                if (!tmpDir.renameTo(modelDir)) {
                    throw IllegalStateException("Could not finalize unpacked Vosk model")
                }
                return Model(modelDir.absolutePath)
            }
            tmpDir.deleteRecursively()
        }

        // One-time HTTPS download into private app storage.
        modelsRoot.mkdirs()
        val zipFile = File(modelsRoot, "$MODEL_NAME.zip.tmp")
        val tmpDir = File(modelsRoot, "$MODEL_NAME.tmp")
        zipFile.delete()
        tmpDir.deleteRecursively()

        val conn = (URL(MODEL_URL).openConnection() as HttpURLConnection).apply {
            connectTimeout = 15000
            readTimeout = 30000
            instanceFollowRedirects = true
        }
        publishModel("downloading", "Downloading chess voice model…")
        try {
            if (conn.responseCode != HttpURLConnection.HTTP_OK) {
                throw java.io.IOException("HTTP ${conn.responseCode}")
            }
            val totalBytes = conn.contentLengthLong
            var downloaded = 0L
            var lastPct = -1
            conn.inputStream.use { input ->
                FileOutputStream(zipFile).use { output ->
                    val buf = ByteArray(16 * 1024)
                    while (true) {
                        if (released) throw InterruptedException("Released")
                        val read = input.read(buf)
                        if (read <= 0) break
                        output.write(buf, 0, read)
                        downloaded += read
                        if (totalBytes > 0) {
                            val pct = ((downloaded * 100) / totalBytes).toInt().coerceIn(0, 100)
                            if (pct / 5 != lastPct / 5 || lastPct < 0 || pct == 100) {
                                lastPct = pct
                                publishModel("downloading", "Downloading chess voice model… $pct%", pct)
                            }
                        }
                    }
                }
            }
        } finally {
            conn.disconnect()
        }

        publishModel("extracting", "Extracting chess voice model…")
        tmpDir.mkdirs()
        val canonicalRoot = tmpDir.canonicalPath + File.separator
        ZipInputStream(BufferedInputStream(zipFile.inputStream())).use { zis ->
            var entry = zis.nextEntry
            val buf = ByteArray(16 * 1024)
            while (entry != null) {
                if (released) throw InterruptedException("Released")
                val outFile = File(tmpDir, entry.name)
                if (!outFile.canonicalPath.startsWith(canonicalRoot)) {
                    throw SecurityException("Invalid zip entry path: ${entry.name}")
                }
                if (entry.isDirectory) {
                    outFile.mkdirs()
                } else {
                    outFile.parentFile?.mkdirs()
                    FileOutputStream(outFile).use { fos ->
                        while (true) {
                            val n = zis.read(buf)
                            if (n <= 0) break
                            fos.write(buf, 0, n)
                        }
                    }
                }
                zis.closeEntry()
                entry = zis.nextEntry
            }
        }
        zipFile.delete()

        val extractedRoot = when {
            isValidModelDir(tmpDir) -> tmpDir
            isValidModelDir(File(tmpDir, MODEL_NAME)) -> File(tmpDir, MODEL_NAME)
            else -> tmpDir.listFiles()?.firstOrNull { isValidModelDir(it) }
                ?: throw java.io.IOException("Downloaded archive missing Vosk model files")
        }

        modelDir.deleteRecursively()
        if (!extractedRoot.renameTo(modelDir)) {
            throw java.io.IOException("Failed moving extracted Vosk model")
        }
        if (extractedRoot != tmpDir) tmpDir.deleteRecursively()
        return Model(modelDir.absolutePath)
    }

    private fun copyAssetFolder(assetPath: String, destDir: File) {
        val list = context.assets.list(assetPath).orEmpty()
        if (list.isEmpty()) {
            destDir.parentFile?.mkdirs()
            context.assets.open(assetPath).use { input ->
                FileOutputStream(destDir).use { output -> input.copyTo(output) }
            }
        } else {
            destDir.mkdirs()
            for (child in list) {
                copyAssetFolder("$assetPath/$child", File(destDir, child))
            }
        }
    }
}
