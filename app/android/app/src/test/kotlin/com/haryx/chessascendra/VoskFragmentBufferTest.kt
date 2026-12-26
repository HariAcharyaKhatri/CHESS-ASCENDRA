package com.haryx.chessascendra

import org.junit.Assert.*
import org.junit.Test

class VoskFragmentBufferTest {
    private fun candidate(s: String, score: Double? = null) = listOf(VoskCandidate(s, score))

    @Test fun silenceDoesNotEndActiveRequest() {
        val buffer = VoskFragmentBuffer()
        assertTrue(buffer.accept(emptyList(), 0, false) is VoskFragmentOutcome.Wait)
        assertTrue(buffer.accept(candidate("[unk] [unk]"), 1, false) is VoskFragmentOutcome.Wait)
        val result = buffer.accept(candidate("e4", 23.5), 2, false) as VoskFragmentOutcome.Complete
        assertEquals("e4", result.candidates.single().text)
        assertEquals(23.5, result.candidates.single().rawScore!!, 0.0)
    }
    @Test fun pieceFileRankJoinsWithinFourSeconds() {
        val buffer = VoskFragmentBuffer()
        assertEquals("knight", (buffer.accept(candidate("knight"), 0, false) as VoskFragmentOutcome.Wait).text)
        assertEquals("knight h", (buffer.accept(candidate("h"), 1500, false) as VoskFragmentOutcome.Wait).text)
        val result = buffer.accept(candidate("four", 45.0), 3999, false) as VoskFragmentOutcome.Complete
        assertEquals("knight h four", result.candidates.single().text)
        assertTrue(result.joined)
        assertNull(result.candidates.single().rawScore)
    }
    @Test fun lateSquareCannotSilentlyReplacePiece() {
        val buffer = VoskFragmentBuffer()
        buffer.accept(candidate("bishop"), 0, false)
        assertEquals("incomplete_command",
            (buffer.accept(candidate("e4"), 4000, false) as VoskFragmentOutcome.Reject).reason)
    }
    @Test fun partialUnknownCannotOverrideNamedPiece() {
        val buffer = VoskFragmentBuffer()
        buffer.accept(candidate("rook"), 0, false)
        assertTrue(buffer.accept(listOf(VoskCandidate("[unk] g4", 21.0), VoskCandidate("g4", 20.0)), 1, false) is VoskFragmentOutcome.Wait)
        val result = buffer.accept(candidate("c1"), 2, false) as VoskFragmentOutcome.Complete
        assertEquals("rook c1", result.candidates.single().text)
    }
    @Test fun incompleteFinalRejectedAndNewRequestIsIndependent() {
        val buffer = VoskFragmentBuffer()
        buffer.accept(candidate("b"), 0, false)
        assertEquals("incomplete_command",
            (buffer.accept(emptyList(), 1, true) as VoskFragmentOutcome.Reject).reason)
        val result = VoskFragmentBuffer().accept(candidate("e4"), 2, false) as VoskFragmentOutcome.Complete
        assertFalse(result.joined)
        assertEquals("e4", result.candidates.single().text)
    }
    @Test fun mixedUnknownReachesDartForConfirmationWithoutLosingMarker() {
        val result = VoskFragmentBuffer().accept(
            listOf(VoskCandidate("[unk] e4", 35.5), VoskCandidate("e4", 29.0)), 0, false
        ) as VoskFragmentOutcome.Complete
        assertEquals("[unk] e4", result.candidates.first().text)
    }
    @Test fun fileAndRankJoin() {
        val buffer = VoskFragmentBuffer()
        buffer.accept(candidate("e"), 0, false)
        val result = buffer.accept(candidate("four"), 1, false) as VoskFragmentOutcome.Complete
        assertEquals("e four", result.candidates.single().text)
    }
}
