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
import Testing

@testable import BenchmarkTool

@Suite
struct BenchmarkFilterTests {
    private static let all = ["Encode", "Sized (size: 1)", "Sized (size: 2)"]

    private static let benchmarks: [Benchmark] = {
        let encode = Benchmark("Encode", closure: { _ in })
        let sized = ["1", "2"].map { size in
            Benchmark("Sized", configuration: .init(tags: ["size": size]), closure: { _ in })
        }
        return ([encode] + sized).compactMap { $0 }
    }()

    @Test(arguments: [
        ([], all),
        (["--filter", "Encode"], ["Encode"]),
        (["--filter", "Sized"], ["Sized (size: 1)", "Sized (size: 2)"]),
        (["--filter", "Sized.*"], ["Sized (size: 1)", "Sized (size: 2)"]),
        (["--filter", #"Sized \(size: 1\)"#], ["Sized (size: 1)"]),
        (["--filter", "Size"], []),
        (["--skip", "Sized"], ["Encode"]),
        (["--skip", ".*size: 1.*"], ["Encode", "Sized (size: 2)"]),
        (["--filter", "Sized", "--skip", ".*size: 1.*"], ["Sized (size: 2)"]),
        (["--filter", "Encode", "--filter", ".*size: 2.*"], ["Encode", "Sized (size: 2)"]),
    ])
    func selectsBenchmarksByNameWithOrWithoutTags(options: [String], expected: [String]) throws {
        let tool = try BenchmarkTool.parse(
            ["--command", "run", "--format", "text", "--baseline-storage-path", ".", "--grouping", "benchmark"] + options
        )
        #expect(try Self.benchmarks.filter(tool.shouldIncludeBenchmark).map(\.name) == expected)
    }
}
#endif
