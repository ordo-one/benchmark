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

/// The values users see in the result, comparison and threshold deviation tables (#291).
@Suite
struct DisplayedValuesTests {
    struct Comparison: CustomTestStringConvertible, Sendable {
        var base: Int
        var new: Int
        var metric = BenchmarkMetric.custom("Work", polarity: .prefersSmaller, useScalingFactor: true)
        var shown: [String]

        var testDescription: String { "\(metric) \(base) -> \(new)" }
    }

    @Test(arguments: [
        // Rounded to 10 K and 11 K, which are 10% apart.
        Comparison(base: 10_400, new: 10_660, shown: ["10", "11", "1", "-2"]),
        Comparison(base: 10_660, new: 10_400, shown: ["11", "10", "-1", "2"]),
        // Both rounded to 11 K, which hides the difference.
        Comparison(base: 10_600, new: 11_300, shown: ["11", "11", "0", "-7"]),
        Comparison(base: 10_400, new: 10_400, shown: ["10", "10", "0", "0"]),
        Comparison(base: 10_400, new: 20_800, shown: ["10", "21", "11", "-100"]),
        Comparison(base: 100, new: 150, shown: ["100", "150", "50", "-50"]),
        Comparison(base: 150, new: 100, shown: ["150", "100", "-50", "33"]),
        Comparison(base: 0, new: 5, shown: ["0", "5", "5", "0"]),
        Comparison(base: 10_400_000, new: 10_660_000, metric: .wallClock, shown: ["10", "11", "1", "-2"]),
        Comparison(base: 10_400, new: 10_660, metric: .throughput, shown: ["10", "11", "1", "2"]),
        Comparison(base: 10_660, new: 10_400, metric: .throughput, shown: ["11", "10", "-1", "-2"]),
        Comparison(base: 10_400, new: 10_660, metric: .peakMemoryResident, shown: ["10", "11", "1", "-2"]),
    ])
    func comparisonShowsTheImprovementOfTheExactValues(_ comparison: Comparison) throws {
        let table = try comparisonTable(
            base: result(comparison.metric, [comparison.base]),
            new: result(comparison.metric, [comparison.new])
        )

        for column in 1...7 {
            #expect(table.rows.map { $0[column] } == comparison.shown, "\(table.header[column])")
        }
    }

    @Test
    func comparisonShowsEachPercentileInItsColumn() throws {
        let table = try comparisonTable(
            base: result(.mallocCountTotal, Array(1...100)),
            new: result(.mallocCountTotal, Array(11...110))
        )

        #expect(Array(table.header.dropFirst()) == ["p0", "p25", "p50", "p75", "p90", "p99", "p100", "Samples"])
        #expect(
            table.rows == [
                ["base", "1", "25", "50", "75", "90", "99", "100", "100"],
                ["new", "11", "35", "60", "85", "100", "109", "110", "100"],
                ["Δ", "10", "10", "10", "10", "10", "10", "10", "0"],
                ["Improvement %", "-1000", "-40", "-20", "-13", "-11", "-10", "-10", "0"],
            ]
        )
    }

    @Test
    func comparisonOfDifferentScalingFactorsUsesTheExactValues() throws {
        // 1.5 ns and 1 ns per iteration
        let time = try comparisonTable(
            base: result(.wallClock, [1_500], scalingFactor: .kilo),
            new: result(.wallClock, [1])
        )
        #expect(time.header[0] == "Time (wall clock) (ns) *")
        #expect(time.rows.map { $0[3] } == ["2", "1", "-1", "33"])

        // 10,000 and 10,660 iterations per second
        let throughput = try comparisonTable(
            base: result(.throughput, [10], scalingFactor: .kilo),
            new: result(.throughput, [10_660])
        )
        #expect(throughput.header[0] == "Throughput (# / s) (K)")
        #expect(throughput.rows.map { $0[3] } == ["10", "11", "1", "7"])
    }

    @Test(arguments: [false, true])
    func scaleOnlyChangesTheUnitOfAComparison(scale: Bool) throws {
        let table = try comparisonTable(
            base: result(.wallClock, [10_400], scalingFactor: .kilo),
            new: result(.wallClock, [10_660], scalingFactor: .kilo),
            scale: scale
        )

        #expect(table.header[0] == (scale ? "Time (wall clock) (μs)" : "Time (wall clock) (ns) *"))
        #expect(table.rows.map { $0[3] } == ["10", "11", "1", "-2"])
    }

    @Test
    func finerTimeUnitsShowMoreDigits() throws {
        let table = try comparisonTable(
            base: result(.wallClock, [10_400_000], timeUnits: .microseconds),
            new: result(.wallClock, [10_660_000], timeUnits: .microseconds)
        )

        #expect(table.header[0].contains("μs"))
        let shown = table.rows.map { Int($0[3]) ?? 0 }
        // Histograms keep three significant digits.
        #expect((10_400...10_410).contains(shown[0]))
        #expect((10_660...10_671).contains(shown[1]))
        #expect(shown[2] == shown[1] - shown[0])
        #expect(shown[3] == -2)
    }

    @Test
    func textAndMarkdownShowTheSameComparison() throws {
        let base = result(.wallClock, [10_400_000])
        let new = result(.wallClock, [10_660_000])

        #expect(
            try comparisonTable(base: base, new: new, format: "text").rows
                == comparisonTable(base: base, new: new, format: "markdown").rows
        )
    }

    @Test(arguments: [
        (10_400, "10", "(K) *"), (9_999, "9999", "*"), (0, "0", "*"), (10_600_000, "11", "(M) *"),
    ])
    func resultsShowRoundedValuesWithTheirUnit(value: Int, shown: String, unit: String) throws {
        let table = try resultTable(result(.mallocCountTotal, [value]))

        let row = try #require(table.rows.first)
        #expect(row[0] == "Malloc (total) \(unit)")
        #expect(row[1...7].allSatisfy { $0 == shown }, "\(row)")
    }

    @Test
    func largeNumbersAreShownInScientificNotation() throws {
        let table = try resultTable(result(.wallClock, [20_000_000], timeUnits: .nanoseconds))

        #expect(try #require(table.rows.first)[1] == "2.00e+07")
    }

    @Test(arguments: [(1_029, nil), (1_031, "3.1")] as [(Int, String?)])
    func thresholdDeviationsShowTheDecimalsOfTheDifference(new: Int, difference: String?) throws {
        let thresholds = BenchmarkThresholds(relative: [.p90: 3.0])
        let regressions = result(.wallClock, [new])
            .deviationsComparedWith(result(.wallClock, [1_000]), thresholds: thresholds, name: "Benchmark", target: "Target")
            .regressions

        guard let difference else {
            #expect(regressions.isEmpty)
            return
        }
        let table = try render(format: "markdown") {
            $0.prettyPrintDeviation(baselineName: "base", comparingBaselineName: "new", deviationResults: regressions)
        }
        let row = try #require(table.rows.first)
        #expect(Array(row.dropFirst()) == ["1000", "1031", difference, "3.0"], "\(table.header) \(row)")
    }
}

extension DisplayedValuesTests {
    private struct Table {
        var header: [String]
        var rows: [[String]]
    }

    private func comparisonTable(
        base: BenchmarkResult,
        new: BenchmarkResult,
        format: String = "markdown",
        scale: Bool = false
    ) throws -> Table {
        try render(format: format, scale: scale) {
            $0.prettyPrintDelta(currentBaseline: baseline("base", base), baseline: baseline("new", new))
        }
    }

    private func resultTable(_ result: BenchmarkResult) throws -> Table {
        try render(format: "markdown") {
            $0.prettyPrint(baseline("base", result), header: "Results")
        }
    }

    private func render(format: String, scale: Bool = false, _ body: (BenchmarkTool) -> Void) throws -> Table {
        let arguments = [
            "--command", "baseline", "--format", format, "--baseline-storage-path", ".", "--grouping", "benchmark",
        ]
        let tool = try BenchmarkTool.parse(arguments + (scale ? ["--scale"] : []))
        let buffer = ReportBuffer()
        ReportOutput.$buffer.withValue(buffer) { body(tool) }

        let rows = buffer.contents.split(separator: "\n")
            .filter { ($0.hasPrefix("|") || $0.hasPrefix("│")) && $0.contains("---") == false }
            .map { line in
                line.split(whereSeparator: { $0 == "|" || $0 == "│" })
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { $0.isEmpty == false }
            }
        return Table(header: try #require(rows.first), rows: Array(rows.dropFirst()))
    }

    private func result(
        _ metric: BenchmarkMetric,
        _ values: [Int],
        scalingFactor: BenchmarkScalingFactor = .one,
        timeUnits: BenchmarkTimeUnits = .automatic
    ) -> BenchmarkResult {
        let statistics = Statistics(units: Statistics.Units(timeUnits), prefersLarger: metric.polarity == .prefersLarger)
        values.forEach { statistics.add($0) }
        return BenchmarkResult(
            metric: metric,
            timeUnits: timeUnits,
            scalingFactor: scalingFactor,
            warmupIterations: 0,
            statistics: statistics
        )
    }

    private func baseline(_ name: String, _ result: BenchmarkResult) -> BenchmarkBaseline {
        let machine = BenchmarkMachine(hostname: "host", processors: 1, processorType: "arm64", memory: 1, kernelVersion: "1")
        return BenchmarkBaseline(
            baselineName: name,
            machine: machine,
            results: [BenchmarkIdentifier(target: "Target", name: "Benchmark"): [result]]
        )
    }
}
#endif
