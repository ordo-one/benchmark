//
// Copyright (c) 2026 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

import Testing

@testable import Benchmark

@Suite("PerformanceCounters")
struct PerformanceCountersTests {
    private func counters(
        _ instructions: UInt64,
        enabled: UInt64 = 0,
        running: UInt64 = 0,
        valid: Bool = true
    ) -> PerformanceCounters {
        .init(instructions: instructions, timeEnabled: enabled, timeRunning: running, valid: valid)
    }

    @Test
    func fullyCountedSampleReturnsDelta() {
        let start = counters(1_000, enabled: 10_000_000, running: 10_000_000)
        let stop = counters(5_000, enabled: 20_000_000, running: 20_000_000)
        #expect(PerformanceCounters.instructions(from: start, to: stop) == 4_000)
    }

    @Test
    func countersWithoutTimesAreAccepted() {
        // Darwin reports no enabled or running times.
        #expect(PerformanceCounters.instructions(from: counters(10), to: counters(30)) == 20)
    }

    @Test
    func countGoingBackwardsIsDroppedInsteadOfTrapping() {
        #expect(PerformanceCounters.instructions(from: counters(5_000), to: counters(1_000)) == nil)
    }

    @Test
    func failedReadIsDropped() {
        #expect(PerformanceCounters.instructions(from: counters(0, valid: false), to: counters(10)) == nil)
        #expect(PerformanceCounters.instructions(from: counters(0), to: counters(10, valid: false)) == nil)
    }

    @Test
    func multiplexedSampleIsDropped() {
        // Enabled for 10 ms but counting for only 6 ms of it.
        let start = counters(0, enabled: 0, running: 0)
        let stop = counters(4_000, enabled: 10_000_000, running: 6_000_000)
        #expect(PerformanceCounters.instructions(from: start, to: stop) == nil)
    }

    @Test
    func smallTimingSkewIsTolerated() {
        // Counters are read one after another, so running can trail enabled slightly.
        let start = counters(0, enabled: 0, running: 0)
        #expect(PerformanceCounters.instructions(from: start, to: counters(10, enabled: 5_000, running: 3_500)) == 10)
        #expect(PerformanceCounters.instructions(from: start, to: counters(10, enabled: 5_000, running: 2_999)) == nil)
        // Long samples allow 0.1%.
        let long = counters(10, enabled: 100_000_000, running: 99_950_000)
        #expect(PerformanceCounters.instructions(from: start, to: long) == 10)
    }

    @Test
    func timesGoingBackwardsAreDropped() {
        let start = counters(0, enabled: 10_000, running: 10_000)
        #expect(PerformanceCounters.instructions(from: start, to: counters(10, enabled: 5_000, running: 5_000)) == nil)
    }
}
