//
// Copyright (c) 2026 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

#if canImport(Testing)
import Benchmark
import Foundation
import Testing

@testable import BenchmarkTool

/// `thresholds check --verbose` also prints the comparisons that passed (#270).
@Suite
struct VerboseThresholdsCheckTests {
    enum Outcome {
        case regression, improvement, withinTolerance
    }

    private static let relative = BenchmarkThresholds(relative: [.p90: 5.0])
    private static let absolute = BenchmarkThresholds(absolute: [.p90: 5])

    @Test(arguments: [
        (95, Outcome.withinTolerance), (100, .withinTolerance), (105, .withinTolerance), (94, .improvement), (106, .regression),
    ])
    func everyComparisonEndsUpInOneOutcome(value: Int, expected: Outcome) throws {
        let checks: [(BenchmarkThresholds, BenchmarkThreshold)] = [
            (Self.relative, .absolute(100)),
            (Self.absolute, .absolute(100)),
            (.none, threshold(relative: .init(base: 100, tolerancePercentage: 5))),
            (.none, threshold(range: .init(min: 95, max: 105))),
        ]
        for (tolerances, stored) in checks {
            let results = check(value, against: stored, tolerances: tolerances)
            #expect(results.regressions.count == (expected == .regression ? 1 : 0))
            #expect(results.improvements.count == (expected == .improvement ? 1 : 0))
            #expect(results.withinTolerance.count == (expected == .withinTolerance ? 1 : 0))
        }
    }

    @Test
    func metricWithoutAP90ToleranceIsNotReportedAsPassed() {
        let results = check(200, against: .absolute(100), tolerances: BenchmarkThresholds(relative: [.p50: 5.0]))

        #expect(results.regressions.isEmpty)
        #expect(results.withinTolerance.isEmpty)
    }

    @Test
    func printsPassedComparisonsOnlyWhenVerbose() throws {
        let results = check(103, against: .absolute(100), tolerances: Self.relative)

        #expect(try report(results, flags: []).isEmpty)
        #expect(try report(results, flags: ["--verbose", "--quiet"]).isEmpty)

        #expect(try cells(report(results, flags: ["--verbose"])) == ["p90", "100", "103", "3.0", "5.0"])
    }

    @Test(arguments: [(94, "-1"), (95, "0"), (100, "0"), (105, "0"), (106, "1")])
    func rangeDifferenceIsTheDistanceOutsideTheRange(value: Int, difference: String) throws {
        var results = check(value, against: threshold(range: .init(min: 95, max: 105)), tolerances: .none)
        results.withinTolerance += results.regressions + results.improvements

        #expect(try cells(report(results, flags: ["--verbose"])) == ["p90", "95 ... 105", "\(value)", difference])
    }
}

extension VerboseThresholdsCheckTests {
    private func threshold(
        relative: BenchmarkThreshold.RelativeOrRange.Relative? = nil,
        range: BenchmarkThreshold.RelativeOrRange.Range? = nil
    ) -> BenchmarkThreshold {
        .relativeOrRange(.init(relative: relative, range: range))
    }

    private func check(
        _ value: Int,
        against threshold: BenchmarkThreshold,
        tolerances: BenchmarkThresholds
    ) -> BenchmarkResult.ThresholdDeviations {
        let statistics = Statistics()
        statistics.add(value)
        let result = BenchmarkResult(
            metric: .mallocCountTotal,
            timeUnits: .nanoseconds,
            scalingFactor: .one,
            warmupIterations: 0,
            thresholds: nil,
            statistics: statistics
        )
        return result.deviationsAgainstAbsoluteThresholds(
            thresholds: tolerances,
            p90Threshold: threshold,
            name: "Benchmark",
            target: "Target"
        )
    }

    private func report(_ results: BenchmarkResult.ThresholdDeviations, flags: [String]) throws -> String {
        let tool = try BenchmarkTool.parse(
            ["--command", "thresholds", "--format", "markdown", "--baseline-storage-path", ".", "--grouping", "benchmark"] + flags
        )
        let buffer = ReportBuffer()
        ReportOutput.$buffer.withValue(buffer) {
            tool.printWithinTolerance(results, baselineName: "Current_run")
        }
        return buffer.contents
    }

    private func cells(_ report: String) throws -> [String] {
        let row = try #require(report.split(separator: "\n").first { $0.hasPrefix("| p90") })
        return row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
#endif
