package com.example.piliplus.media3

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.text.Cue
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.text.DefaultSubtitleParserFactory
import androidx.media3.extractor.text.SubtitleParser
import java.util.NavigableMap
import java.util.TreeMap
import java.util.TreeSet

internal inline fun subtitlePositionUs(
    windowIndex: Int,
    windowPositionUs: Long,
    durationUs: (Int) -> Long,
): Long {
    var positionUs = windowPositionUs
    for (index in 0 until windowIndex) {
        val duration = durationUs(index)
        if (duration == C.TIME_UNSET) return C.TIME_UNSET
        positionUs += duration
    }
    return positionUs
}

@UnstableApi
internal class ExternalSubtitle private constructor(
    val format: Format,
    private val textChanges: NavigableMap<Long, String>,
) {
    fun textAt(positionUs: Long): String = textChanges.floorEntry(positionUs)?.value.orEmpty()

    fun nextChangeTimeUs(positionUs: Long): Long? = textChanges.higherKey(positionUs)

    private data class SubtitleCue(val startTimeUs: Long, val endTimeUs: Long, val text: String)

    private class CueBoundary {
        val starting = mutableListOf<Int>()
        val ending = mutableListOf<Int>()
    }

    companion object {
        fun parse(format: Format, bytes: ByteArray): ExternalSubtitle {
            val parser = DefaultSubtitleParserFactory().create(format)
            val cues = mutableListOf<SubtitleCue>()
            parser.parse(bytes, SubtitleParser.OutputOptions.allCues()) { cueGroup ->
                val startTimeUs = if (cueGroup.startTimeUs == C.TIME_UNSET) 0L else cueGroup.startTimeUs
                val endTimeUs = if (cueGroup.durationUs == C.TIME_UNSET) {
                    Long.MAX_VALUE
                } else {
                    startTimeUs + cueGroup.durationUs
                }
                val text = cueGroup.cues.toCueText()
                cues.add(SubtitleCue(startTimeUs, endTimeUs, text))
            }
            val replace = parser.cueReplacementBehavior == Format.CUE_REPLACEMENT_BEHAVIOR_REPLACE
            return ExternalSubtitle(format, buildTextChanges(cues, replace))
        }

        private fun buildTextChanges(cues: List<SubtitleCue>, replace: Boolean): NavigableMap<Long, String> {
            val byStartTime = compareBy<SubtitleCue> { it.startTimeUs }
            val sortedCues = cues.sortedWith(
                if (replace) byStartTime else byStartTime.thenByDescending { it.endTimeUs },
            )
            val boundaries = TreeMap<Long, CueBoundary>()
            for ((index, cue) in sortedCues.withIndex()) {
                val endTimeUs = if (replace) {
                    // A replacement ends the previous cue even if it contains no visible text.
                    minOf(cue.endTimeUs, sortedCues.getOrNull(index + 1)?.startTimeUs ?: Long.MAX_VALUE)
                } else {
                    cue.endTimeUs
                }
                if (cue.text.isEmpty() || endTimeUs <= cue.startTimeUs) continue
                boundaries.getOrPut(cue.startTimeUs, ::CueBoundary).starting.add(index)
                if (endTimeUs != Long.MAX_VALUE) {
                    boundaries.getOrPut(endTimeUs, ::CueBoundary).ending.add(index)
                }
            }

            val textChanges = TreeMap<Long, String>()
            val activeCues = TreeSet<Int>()
            var previousText = ""
            for ((timeUs, boundary) in boundaries) {
                activeCues.removeAll(boundary.ending)
                activeCues.addAll(boundary.starting)
                val text = activeCues.joinToString("\n") { sortedCues[it].text }
                if (text != previousText) {
                    textChanges[timeUs] = text
                    previousText = text
                }
            }
            return textChanges
        }
    }
}

@UnstableApi
internal fun List<Cue>.toCueText(): String = mapNotNull { cue ->
    cue.text?.toString()?.takeIf(String::isNotBlank)
}.joinToString("\n")
