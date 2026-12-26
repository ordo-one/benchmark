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

/// `histogramPercentiles` writes tabs and `histogramPercentilesCSV` writes commas (#108).
@Suite
struct PercentilesExportTests {
    @Test(arguments: [("histogramPercentiles", "tsv", "\t"), ("histogramPercentilesCSV", "csv", ",")])
    func writesAHeaderAndEveryPercentile(format: String, fileExtension: String, separator: String) throws {
        let (fileName, contents) = try export(format: format, metric: .mallocCountTotal)

        #expect(fileName.hasSuffix(".histogram.percentiles.\(fileExtension)"))
        #expect(contents.hasSuffix("\n"))

        let lines = contents.split(separator: "\n").map(String.init)
        #expect(lines.count == 102)
        #expect(lines.first == "Percentile\(separator)Malloc (total) *")
        #expect(lines[1] == "0\(separator)1")
        #expect(lines[51] == "50\(separator)50")
        #expect(lines.last == "100\(separator)100")
    }

    @Test(arguments: [
        ("Hits, misses", "\"Hits, misses *\""),
        ("The \"hot\" path", "\"The \"\"hot\"\" path *\""),
        ("Two\nlines", "\"Two\nlines *\""),
        ("Cache hits", "Cache hits *"),
    ])
    func quotesCustomMetricNamesInCSV(name: String, field: String) throws {
        let (fileName, contents) = try export(format: "histogramPercentilesCSV", metric: .custom(name))

        #expect(contents.hasPrefix("Percentile,\(field)\n0,1\n"))
        #expect(fileName.contains(where: { $0 == "\"" || $0.isNewline }) == false)
    }

    @Test
    func leavesCustomMetricNamesUnquotedInTSV() throws {
        let (_, contents) = try export(format: "histogramPercentiles", metric: .custom("Hits, misses"))

        #expect(contents.hasPrefix("Percentile\tHits, misses *\n0\t1\n"))
    }

    /// Exports the values 1...100 and returns the only file written.
    private func export(format: String, metric: BenchmarkMetric) throws -> (fileName: String, contents: String) {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PercentilesExportTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let tool = try BenchmarkTool.parse([
            "--command", "baseline", "--format", format, "--baseline-storage-path", ".", "--grouping", "benchmark",
            "--path", directory.path,
        ])
        try tool.exportResults(baseline: baseline(metric: metric))

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let file = try #require(files.first)
        return (file.lastPathComponent, try String(contentsOf: file, encoding: .utf8))
    }

    private func baseline(metric: BenchmarkMetric) -> BenchmarkBaseline {
        let statistics = Statistics()
        for value in 1...100 {
            statistics.add(value)
        }
        let result = BenchmarkResult(
            metric: metric,
            timeUnits: .nanoseconds,
            scalingFactor: .one,
            warmupIterations: 0,
            thresholds: nil,
            statistics: statistics
        )
        let machine = BenchmarkMachine(hostname: "host", processors: 1, processorType: "arm64", memory: 1, kernelVersion: "1")
        return BenchmarkBaseline(
            baselineName: "Current_run",
            machine: machine,
            results: [BenchmarkIdentifier(target: "Target", name: "Benchmark"): [result]]
        )
    }
}
#endif
