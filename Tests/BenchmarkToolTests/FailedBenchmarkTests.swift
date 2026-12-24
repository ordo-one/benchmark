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
import Testing

@testable import BenchmarkTool

/// A benchmark that fails with an error must fail the check or update it is part of (#289).
@Suite
struct FailedBenchmarkTests {
    @Test(arguments: ["check", "update"])
    func failedBenchmarkAbortsThresholdsOperation(_ operation: String) throws {
        #expect(try Self.tool(["--command", "thresholds", "--thresholds-operation", operation]).abortsOnFailedBenchmark)
    }

    @Test(arguments: ["compare", "check", "update"])
    func failedBenchmarkAbortsBaselineOperation(_ operation: String) throws {
        #expect(try Self.tool(["--command", "baseline", "--baseline-operation", operation]).abortsOnFailedBenchmark)
    }

    @Test
    func failedBenchmarkIsListedAfterARun() throws {
        var tool = try Self.tool(["--command", "run"])
        tool.failBenchmark("boom", exitCode: .benchmarkJobFailed, "Target/Benchmark")
        #expect(tool.failedBenchmarkList == ["Target/Benchmark"])
    }

    private static func tool(_ arguments: [String]) throws -> BenchmarkTool {
        try BenchmarkTool.parse(arguments + ["--format", "text", "--baseline-storage-path", ".", "--grouping", "benchmark"])
    }
}
#endif
