//
//  SegmentRotationTiming.swift
//  dictation helper
//
//  Pure timing for segment rotation. The model waits for a pause after the
//  chunk deadline, capped so a continuous speaker still rotates before the
//  recognizer's reliable session length runs out.
//

import Foundation

struct SegmentRotationTiming: Equatable {
    let chunkSeconds: TimeInterval
    let graceSeconds: TimeInterval
    let chunkDeadline: Date
    let hardDeadline: Date

    init(segmentSeconds: Double, startedAt: Date) {
        let chunk = min(max(4.0, segmentSeconds), 40)
        let grace = max(0, min(8.0, chunk * 0.6, 40 - chunk))

        chunkSeconds = chunk
        graceSeconds = grace
        chunkDeadline = startedAt.addingTimeInterval(chunk)
        hardDeadline = startedAt.addingTimeInterval(chunk + grace)
    }
}
