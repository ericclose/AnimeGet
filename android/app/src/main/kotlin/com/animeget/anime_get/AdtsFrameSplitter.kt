package com.animeget.anime_get

/**
 * Splits ADTS-framed AAC buffers (as returned by Android's MPEG2TSExtractor)
 * into individual raw AAC access units suitable for ISO BMFF (MP4 `mp4a`) muxing.
 *
 * ISO/IEC 14496-14 requires each `mp4a` sample to be a single raw AAC frame
 * without ADTS headers. Android's MPEG2TSExtractor returns PES-level buffers
 * containing multiple concatenated ADTS frames; writing them verbatim to
 * MediaMuxer produces MP4s that lenient Android players tolerate but macOS
 * CoreAudio / AVFoundation rejects with OSStatus -50 (paramErr).
 */
data class AacFrameSlice(
    val offset: Int,
    val length: Int,
    val presentationTimeUs: Long,
)

class AdtsFrameSplitter(private val defaultSampleRate: Int = 48000) {
    private var anchored = false
    private var basePtsUs = 0L
    private var emittedFrames = 0L

    fun split(data: ByteArray, offset: Int, length: Int, sampleTimeUs: Long): List<AacFrameSlice> {
        if (length < 7) {
            return listOf(AacFrameSlice(offset, length, sampleTimeUs))
        }

        val end = offset + length
        var pos = offset
        var detectedSampleRate = if (defaultSampleRate > 0) defaultSampleRate else 48000
        val rawOffsets = ArrayList<Int>(8)
        val rawLengths = ArrayList<Int>(8)

        while (pos + 7 <= end) {
            val b0 = data[pos].toInt() and 0xFF
            val b1 = data[pos + 1].toInt() and 0xFF
            // ADTS syncword 0xFFF (12 bits) + layer == 00 (bits 1..2 of b1)
            if (b0 != 0xFF || (b1 and 0xF6) != 0xF0) {
                return listOf(AacFrameSlice(offset, length, sampleTimeUs))
            }

            val protectionAbsent = (b1 and 0x01) == 1
            val headerSize = if (protectionAbsent) 7 else 9
            val frameLength =
                ((data[pos + 3].toInt() and 0x03) shl 11) or
                    ((data[pos + 4].toInt() and 0xFF) shl 3) or
                    ((data[pos + 5].toInt() and 0xE0) ushr 5)

            if (frameLength <= headerSize || pos + frameLength > end) {
                return listOf(AacFrameSlice(offset, length, sampleTimeUs))
            }

            if (defaultSampleRate <= 0 && rawOffsets.isEmpty()) {
                val srIdx = (data[pos + 2].toInt() ushr 2) and 0x0F
                if (srIdx < AAC_SAMPLE_RATES.size) {
                    detectedSampleRate = AAC_SAMPLE_RATES[srIdx]
                }
            }

            rawOffsets.add(pos + headerSize)
            rawLengths.add(frameLength - headerSize)
            pos += frameLength
        }

        // Only treat as ADTS if the entire buffer was cleanly consumed by valid ADTS frames.
        if (pos != end || rawOffsets.isEmpty()) {
            return listOf(AacFrameSlice(offset, length, sampleTimeUs))
        }

        val sampleRate = detectedSampleRate.toLong()
        val frameDurationUs = (AAC_SAMPLES_PER_FRAME * 1_000_000L) / sampleRate
        val expectedPtsUs = if (anchored) {
            basePtsUs + (emittedFrames * AAC_SAMPLES_PER_FRAME * 1_000_000L) / sampleRate
        } else {
            sampleTimeUs
        }

        if (!anchored || sampleTimeUs - expectedPtsUs > frameDurationUs * 2L) {
            anchored = true
            basePtsUs = sampleTimeUs
            emittedFrames = 0L
        }

        val result = ArrayList<AacFrameSlice>(rawOffsets.size)
        for (i in rawOffsets.indices) {
            val ptsUs = basePtsUs + (emittedFrames * AAC_SAMPLES_PER_FRAME * 1_000_000L) / sampleRate
            emittedFrames++
            result.add(AacFrameSlice(rawOffsets[i], rawLengths[i], ptsUs))
        }
        return result
    }

    companion object {
        private const val AAC_SAMPLES_PER_FRAME = 1024L
        private val AAC_SAMPLE_RATES = intArrayOf(
            96000, 88200, 64000, 48000, 44100, 32000,
            24000, 22050, 16000, 12000, 11025, 8000, 7350,
        )
    }
}
