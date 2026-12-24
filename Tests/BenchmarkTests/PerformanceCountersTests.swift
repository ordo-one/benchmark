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
    private func counter(_ value: UInt64?, enabled: UInt64 = 0, running: UInt64 = 0) -> PerformanceCounters.Counter {
        .init(value: value, timeEnabled: enabled, timeRunning: running)
    }

    @Test
    func fullyCountedSampleReturnsDelta() {
        let start = counter(1_000, enabled: 10_000_000, running: 10_000_000)
        let stop = counter(5_000, enabled: 20_000_000, running: 20_000_000)
        #expect(start.delta(to: stop) == 4_000)
    }

    @Test
    func countersWithoutTimesAreAccepted() {
        // Darwin reports no enabled or running times.
        #expect(counter(10).delta(to: counter(30)) == 20)
    }

    @Test
    func nonAdvancingCountIsDropped() {
        #expect(counter(5_000).delta(to: counter(1_000)) == nil)
        #expect(counter(100).delta(to: counter(100), overhead: 10) == nil)
        #expect(counter(0).delta(to: counter(0)) == nil)
    }

    @Test
    func failedReadIsDropped() {
        #expect(counter(nil).delta(to: counter(10)) == nil)
        #expect(counter(0).delta(to: counter(nil)) == nil)
    }

    @Test
    func multiplexedSampleIsDropped() {
        // Enabled for 10 ms but counting for only 6 ms of it.
        let start = counter(0, enabled: 0, running: 0)
        let stop = counter(4_000, enabled: 10_000_000, running: 6_000_000)
        #expect(start.delta(to: stop) == nil)
    }

    @Test
    func smallTimingSkewIsTolerated() {
        // Counters are read one after another, so running can trail enabled slightly.
        let start = counter(0, enabled: 0, running: 0)
        #expect(start.delta(to: counter(10, enabled: 5_000, running: 3_000)) == 10)
        #expect(start.delta(to: counter(10, enabled: 5_000, running: 2_999)) == nil)
        // Long samples allow 0.1%.
        let long = counter(10, enabled: 100_000_000, running: 99_900_000)
        #expect(start.delta(to: long) == 10)
        #expect(start.delta(to: counter(10, enabled: 100_000_000, running: 99_899_999)) == nil)
    }

    @Test
    func timesGoingBackwardsAreDropped() {
        let start = counter(0, enabled: 10_000, running: 10_000)
        #expect(start.delta(to: counter(10, enabled: 5_000, running: 10_000)) == nil)
        #expect(start.delta(to: counter(10, enabled: 10_000, running: 5_000)) == nil)
    }

    @Test
    func timingSlackDoesNotOverflow() {
        #expect(counter(0).delta(to: counter(10, enabled: .max, running: .max)) == 10)
    }

    @Test
    func overheadCorrectionClampsAtZero() {
        let start = counter(100)
        #expect(start.delta(to: counter(160), overhead: 10) == 50)
        #expect(start.delta(to: counter(111), overhead: 10) == 1)
        #expect(start.delta(to: counter(110), overhead: 10) == 0)
        #expect(start.delta(to: counter(105), overhead: 10) == 0)
    }

    @Test
    func countersAreValidatedIndependently() {
        let start = PerformanceCounters(instructions: counter(100), cycles: counter(200))
        let stop = PerformanceCounters(instructions: counter(80), cycles: counter(280))
        #expect(start.instructions.delta(to: stop.instructions) == nil)
        #expect(start.cycles.delta(to: stop.cycles, overhead: 20) == 60)

        let multiplexed = PerformanceCounters(instructions: counter(160), cycles: counter(280, enabled: 10_000, running: 6_000))
        #expect(start.instructions.delta(to: multiplexed.instructions, overhead: 10) == 50)
        #expect(start.cycles.delta(to: multiplexed.cycles) == nil)
    }
}
