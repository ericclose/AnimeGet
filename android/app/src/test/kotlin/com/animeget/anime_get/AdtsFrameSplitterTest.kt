package com.animeget.anime_get

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class AdtsFrameSplitterTest {

    private fun makeAdtsFrame(payload: ByteArray, sampleRateIdx: Int = 3, withCrc: Boolean = false): ByteArray {
        val headerLen = if (withCrc) 9 else 7
        val frameLen = headerLen + payload.size
        val out = ByteArray(frameLen)
        out[0] = 0xFF.toByte()
        // MPEG-4 (0), layer 00, protection_absent = 1 (no CRC) or 0 (with CRC)
        out[1] = (if (withCrc) 0xF0 else 0xF1).toByte()
        // profile=AAC-LC (1), sampleRateIdx (3 = 48kHz), channel=2
        out[2] = ((1 shl 6) or ((sampleRateIdx and 0x0F) shl 2)).toByte()
        out[3] = ((2 shl 6) or ((frameLen ushr 11) and 0x03)).toByte()
        out[4] = ((frameLen ushr 3) and 0xFF).toByte()
        out[5] = (((frameLen and 0x07) shl 5) or 0x1F).toByte()
        out[6] = 0xFC.toByte()
        if (withCrc) {
            out[7] = 0x12
            out[8] = 0x34
        }
        System.arraycopy(payload, 0, out, headerLen, payload.size)
        return out
    }

    @Test
    fun splitsMultiFrameAdtsBufferAndStripsHeadersWithMonotonicPts() {
        val splitter = AdtsFrameSplitter(defaultSampleRate = 48000)

        // Mimic Android MPEG2TSExtractor sample[0]: 6 concatenated ADTS frames
        val payloads0 = List(6) { i -> ByteArray(100 + i * 7) { b -> ((i * 31 + b) and 0xFF).toByte() } }
        val buf0 = payloads0.map { makeAdtsFrame(it) }.reduce { a, b -> a + b }

        // Mimic sample[1]: 5 concatenated ADTS frames arriving 5 frames (106667 us) later
        val payloads1 = List(5) { i -> ByteArray(90 + i * 5) { b -> ((i * 17 + b + 3) and 0xFF).toByte() } }
        val buf1 = payloads1.map { makeAdtsFrame(it) }.reduce { a, b -> a + b }

        val frames0 = splitter.split(buf0, 0, buf0.size, 0L)
        assertEquals(6, frames0.size)
        for (i in payloads0.indices) {
            val actual = buf0.copyOfRange(frames0[i].offset, frames0[i].offset + frames0[i].length)
            assertArrayEquals("frame $i payload mismatch", payloads0[i], actual)
        }

        val frames1 = splitter.split(buf1, 0, buf1.size, 106_667L)
        assertEquals(5, frames1.size)
        for (i in payloads1.indices) {
            val actual = buf1.copyOfRange(frames1[i].offset, frames1[i].offset + frames1[i].length)
            assertArrayEquals("second packet frame $i payload mismatch", payloads1[i], actual)
        }

        // All 11 timestamps must be strictly increasing with ~21333 us spacing (no collision at boundary!)
        val allPts = (frames0 + frames1).map { it.presentationTimeUs }
        for (i in 1 until allPts.size) {
            val delta = allPts[i] - allPts[i - 1]
            assertTrue("Expected ~21333 us step at $i, got $delta", delta in 21_330L..21_340L)
        }
    }

    @Test
    fun stripsNineByteHeaderWhenCrcPresent() {
        val splitter = AdtsFrameSplitter(defaultSampleRate = 48000)
        val payload = byteArrayOf(0x21, 0x18, 0x0A, 0x5E, 0xBE.toByte())
        val adts = makeAdtsFrame(payload, withCrc = true)

        val frames = splitter.split(adts, 0, adts.size, 50_000L)
        assertEquals(1, frames.size)
        val actual = adts.copyOfRange(frames[0].offset, frames[0].offset + frames[0].length)
        assertArrayEquals(payload, actual)
        assertEquals(50_000L, frames[0].presentationTimeUs)
    }

    @Test
    fun passesThroughRawAacUnchanged() {
        val splitter = AdtsFrameSplitter(defaultSampleRate = 48000)
        val raw = byteArrayOf(0x21, 0x19, 0x4B, 0x42, 0x44, 0xFE.toByte(), 0x80.toByte(), 0x27)

        val frames = splitter.split(raw, 0, raw.size, 123_456L)
        assertEquals(1, frames.size)
        assertEquals(0, frames[0].offset)
        assertEquals(raw.size, frames[0].length)
        assertEquals(123_456L, frames[0].presentationTimeUs)
    }

    @Test
    fun reAnchorsPtsOnLargeDiscontinuity() {
        val splitter = AdtsFrameSplitter(defaultSampleRate = 48000)
        val f0 = makeAdtsFrame(ByteArray(32) { 1 })
        val f1 = makeAdtsFrame(ByteArray(32) { 2 })

        val r0 = splitter.split(f0, 0, f0.size, 0L)
        assertEquals(0L, r0[0].presentationTimeUs)

        // Jump forward by 2 seconds
        val r1 = splitter.split(f1, 0, f1.size, 2_000_000L)
        assertEquals(2_000_000L, r1[0].presentationTimeUs)
    }
}
