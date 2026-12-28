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

/// `thresholds update` and `thresholds check` must agree on the file name when a benchmark name has `/` or spaces (#373).
@Suite
struct P90ThresholdsFileNameTests {
    private let identifier = BenchmarkIdentifier(target: "MyBenchmarks", name: "Decode/COSE key")
    private let thresholds: [BenchmarkMetric: BenchmarkThreshold] = [.mallocCountTotal: .absolute(42)]

    @Test
    func fileNameReplacesSlashesAndSpaces() {
        #expect(BenchmarkTool.p90ThresholdsFileName(for: identifier) == "MyBenchmarks.Decode_COSE_key.p90.json")
    }

    @Test(arguments: [
        ("Parse (size: 10)", "T.Parse_(size__10).p90.json"),
        (#"a\b*c?d"e<f>g|h"#, "T.a_b_c_d_e_f_g_h.p90.json"),
        ("tab\tnewline\n", "T.tab_newline_.p90.json"),
        ("Größe-1.0 ✅", "T.Größe-1.0_✅.p90.json"),
    ])
    func fileNameIsValidOnWindows(name: String, fileName: String) {
        #expect(BenchmarkTool.p90ThresholdsFileName(for: .init(target: "T", name: name)) == fileName)
    }

    @Test
    func readsTheFileThatEarlierVersionsWrote() throws {
        let identifier = BenchmarkIdentifier(target: "MyBenchmarks", name: "Parse (size: 10)")
        try withThresholdsDirectory { directory in
            try write(to: directory.appending(path: "MyBenchmarks.Parse_(size:_10).p90.json"))

            let read = BenchmarkTool.makeBenchmarkThresholds(path: directory.path, benchmarkIdentifier: identifier)

            #expect(isStoredThreshold(read))
        }
    }

    @Test
    func findsBenchmarksSharingAFile() {
        let identifiers = ["a b", "a/b", "a:b", "c"].map { BenchmarkIdentifier(target: "T", name: $0) }
        let otherTarget = BenchmarkIdentifier(target: "U", name: "a b")

        let shared = BenchmarkTool.benchmarksSharingThresholdsFile(identifiers + identifiers + [otherTarget])

        #expect(shared.map(\.fileName) == ["T.a_b.p90.json"])
        #expect(shared.first?.names == ["a b", "a/b", "a:b"])
    }

    @Test
    func readsTheFileThatUpdateWrites() throws {
        try withThresholdsDirectory { directory in
            try write(to: directory.appending(path: BenchmarkTool.p90ThresholdsFileName(for: identifier)))

            let read = BenchmarkTool.makeBenchmarkThresholds(path: directory.path, benchmarkIdentifier: identifier)

            #expect(isStoredThreshold(read))
        }
    }

    @Test
    func readsTheUnslugifiedLayout() throws {
        try withThresholdsDirectory { directory in
            let subdirectory = directory.appending(path: "MyBenchmarks.Decode")
            try FileManager.default.createDirectory(at: subdirectory, withIntermediateDirectories: true)
            try write(to: subdirectory.appending(path: "COSE key.p90.json"))

            let read = BenchmarkTool.makeBenchmarkThresholds(path: directory.path, benchmarkIdentifier: identifier)

            #expect(isStoredThreshold(read))
        }
    }

    @Test
    func returnsNilWhenThereIsNoFile() throws {
        try withThresholdsDirectory { directory in
            #expect(BenchmarkTool.makeBenchmarkThresholds(path: directory.path, benchmarkIdentifier: identifier) == nil)
        }
    }

    private func isStoredThreshold(_ read: [BenchmarkMetric: BenchmarkThreshold]?) -> Bool {
        guard let read, read.count == 1, case .absolute(42) = read[.mallocCountTotal] else {
            return false
        }
        return true
    }

    private func write(to url: URL) throws {
        try JSONEncoder().encode(thresholds).write(to: url)
    }

    private func withThresholdsDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "P90ThresholdsFileNameTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
#endif
