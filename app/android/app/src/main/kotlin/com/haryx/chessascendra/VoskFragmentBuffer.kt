package com.haryx.chessascendra

internal data class VoskCandidate(val text: String, val rawScore: Double?)
internal sealed class VoskFragmentOutcome {
    data class Wait(val text: String? = null, val remainingMs: Long = 0) : VoskFragmentOutcome()
    data class Complete(val candidates: List<VoskCandidate>, val joined: Boolean) : VoskFragmentOutcome()
    data class Reject(val reason: String) : VoskFragmentOutcome()
}

/** A single mic request only. Never carries a fragment past a turn/cancel/restart. */
internal class VoskFragmentBuffer {
    private var fragment: String? = null
    private var deadline = 0L

    companion object {
        private const val WINDOW_MS = 4000L
        private val piece = "(king|queen|rook|bishop|knight|pawn|night|horse|ruk)"
        private val file = "(a|b|c|d|e|f|g|h|ay|bee|see|dee|ee|ef|gee|aitch)"
        private val rank = "([1-8]|one|two|three|four|five|six|seven|eight)"
        private val square = Regex("^$file\\s*$rank$")
        private val rankOnly = Regex("^$rank$")
        private val fileOnly = Regex("^$file$")
        private val pieceOnly = Regex("^$piece$")
        private val pieceFile = Regex("^$piece\\s+$file$")
        fun knownText(raw: String): String? {
            val text = raw.trim().lowercase().replace(Regex("\\s+"), " ")
            return text.takeIf { it.isNotEmpty() && it.split(" ").any { word -> word != "[unk]" && word != "unk" } }
        }
        private fun incomplete(text: String) =
            pieceOnly.matches(text) || fileOnly.matches(text) || pieceFile.matches(text)
    }

    fun accept(candidates: List<VoskCandidate>, nowMs: Long, final: Boolean): VoskFragmentOutcome {
        val known = candidates.filter { knownText(it.text) != null }
        // A partial unknown-word utterance is not a safe command, even if a lower
        // ranked alternative omitted the unknown token.
        if (known.firstOrNull()?.text?.contains("[unk]") == true && fragment != null) {
            return if (final) VoskFragmentOutcome.Reject("incomplete_command") else VoskFragmentOutcome.Wait()
        }
        if (fragment != null && nowMs >= deadline) {
            fragment = null
            // A late bare square must not override an earlier named piece.
            return VoskFragmentOutcome.Reject("incomplete_command")
        }
        if (known.isEmpty()) {
            return if (final) VoskFragmentOutcome.Reject(
                if (fragment != null) "incomplete_command" else "no_match"
            ) else VoskFragmentOutcome.Wait()
        }
        val held = fragment
        if (held != null) {
            val joined = known.mapNotNull { alt ->
                val text = alt.text
                when {
                    pieceOnly.matches(held) && (square.matches(text) || fileOnly.matches(text)) ->
                        VoskCandidate("$held $text", null)
                    (pieceFile.matches(held) || fileOnly.matches(held)) && rankOnly.matches(text) ->
                        VoskCandidate("$held $text", null)
                    else -> null
                }
            }.distinctBy { it.text }
            if (joined.isNotEmpty()) {
                if (!incomplete(joined.first().text)) {
                    fragment = null
                    return VoskFragmentOutcome.Complete(joined.filterNot { incomplete(it.text) }, true)
                }
                if (!final) {
                    fragment = joined.first().text
                    return VoskFragmentOutcome.Wait(fragment, deadline - nowMs)
                }
            }
            // An independent full command can supersede a fragment; incompatible
            // bare speech must not be interpreted as a different move.
            if (known.first().text.matches(Regex("^$piece\\s+$file\\s*$rank$"))) {
                fragment = null
                return VoskFragmentOutcome.Complete(known.filterNot { incomplete(it.text) }, false)
            }
            return if (final) VoskFragmentOutcome.Reject("incomplete_command") else VoskFragmentOutcome.Wait()
        }
        if (incomplete(known.first().text)) {
            if (final) return VoskFragmentOutcome.Reject("incomplete_command")
            fragment = known.first().text
            deadline = nowMs + WINDOW_MS
            return VoskFragmentOutcome.Wait(fragment, WINDOW_MS)
        }
        return VoskFragmentOutcome.Complete(known.filterNot { incomplete(it.text) }, false)
    }
}
