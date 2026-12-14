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

/// `--format markdown --path <dir>` writes the report to `<baseline>.md` instead of stdout (#371).
@Suite
struct MarkdownReportTests {
    @Test
    func markdownWithPathGoesToAFile() throws {
        #expect(try tool(format: "markdown", path: "/tmp/reports").markdownReportToFile)
        #expect(try tool(format: "markdown", path: nil).markdownReportToFile == false)
        #expect(try tool(format: "markdown", path: "stdout").markdownReportToFile == false)
        #expect(try tool(format: "text", path: "/tmp/reports").markdownReportToFile == false)
    }

    @Test
    func writesTheMarkdownReportToBaselineNameDotMd() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "MarkdownReportTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try tool(format: "markdown", path: directory.path).exportResults(baseline: baseline())

        let report = try String(contentsOf: directory.appending(path: "Current_run.md"), encoding: .utf8)
        #expect(report.contains("## Baseline 'Current_run'"))
        #expect(report.contains("## Target"))
        #expect(report.contains("### Benchmark"))
        #expect(report.contains("| Metric"))
    }

    private func tool(format: String, path: String?) throws -> BenchmarkTool {
        var arguments = ["--command", "baseline", "--format", format, "--baseline-storage-path", ".", "--grouping", "benchmark"]
        if let path {
            arguments += ["--path", path]
        }
        return try BenchmarkTool.parse(arguments)
    }

    private func baseline() -> BenchmarkBaseline {
        let statistics = Statistics()
        for value in 1...10 {
            statistics.add(value)
        }
        let result = BenchmarkResult(
            metric: .mallocCountTotal,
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
