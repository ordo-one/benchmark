//
// Copyright (c) 2023 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

import Benchmark
import Foundation
import SystemPackage

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#else
#error("Unsupported Platform")
#endif

extension BenchmarkTool {
    /// `makeBenchmarkThresholds` is a convenience function for reading p90 static thresholds that previously have been exported with `metricP90AbsoluteThresholds`
    ///
    /// - Parameters:
    ///   - path: The path where the `Thresholds` directory should be located, containing static thresholds files using the naming pattern:
    ///   `moduleName.benchmarkName.p90.json`
    ///   - moduleName: The name of the benchmark module, can be extracted in the benchmark using:
    ///   `String("\(#fileID)".prefix(while: { $0 != "/" }))`
    ///   - benchmarkName: The name of the benchmark
    /// - Returns: A dictionary with static benchmark thresholds per metric or nil if the file could not be found or read
    static func makeBenchmarkThresholds(
        path: String,
        benchmarkIdentifier: BenchmarkIdentifier
    ) -> [BenchmarkMetric: BenchmarkThreshold]? {
        var directory = FilePath(path)
        if !directory.isAbsolute {
            var cwdPath = FilePath(FileManager.default.currentDirectoryPath)
            cwdPath.append(directory.components)
            directory = cwdPath
        }

        // `thresholds update` writes the slugified file name. Fall back to the one that earlier versions wrote, and to
        // the unslugified one, where a `/` in the benchmark name is a subdirectory, so thresholds laid out that way to
        // work around #373 still load.
        let fileNames = [
            p90ThresholdsFileName(for: benchmarkIdentifier),
            legacyP90ThresholdsFileName(for: benchmarkIdentifier),
            "\(benchmarkIdentifier.target).\(benchmarkIdentifier.name).p90.json",
        ]
        for fileName in fileNames {
            var path = directory
            path.append(fileName)
            if let thresholds = makeBenchmarkThresholds(path: path, benchmarkIdentifier: benchmarkIdentifier) {
                return thresholds
            }
        }
        return nil
    }

    /// The name of the p90 thresholds file for a benchmark, as `thresholds update` writes it and `thresholds check` reads it:
    /// `target.benchmarkName.p90.json`, with spaces and the characters that Windows doesn't allow replaced by `_`.
    static func p90ThresholdsFileName(for benchmarkIdentifier: BenchmarkIdentifier) -> String {
        cleanupStringForShellSafety("\(benchmarkIdentifier.target).\(benchmarkIdentifier.name).p90.json")
    }

    /// The name that earlier versions gave the p90 thresholds file, which can be invalid on Windows (#308).
    static func legacyP90ThresholdsFileName(for benchmarkIdentifier: BenchmarkIdentifier) -> String {
        "\(benchmarkIdentifier.target).\(benchmarkIdentifier.name).p90.json"
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
    }

    /// `makeBenchmarkThresholds` is a convenience function for reading p90 static thresholds that previously have been exported with `metricP90AbsoluteThresholds`
    ///
    /// - Parameters:
    ///   - path: The path where the `Thresholds` directory should be located, containing static thresholds files using the naming pattern:
    ///   `moduleName.benchmarkName.p90.json`
    ///   - moduleName: The name of the benchmark module, can be extracted in the benchmark using:
    ///   `String("\(#fileID)".prefix(while: { $0 != "/" }))`
    ///   - benchmarkName: The name of the benchmark
    /// - Returns: A dictionary with static benchmark thresholds per metric or nil if the file could not be found or read
    static func makeBenchmarkThresholds(
        path: FilePath,
        benchmarkIdentifier: BenchmarkIdentifier
    ) -> [BenchmarkMetric: BenchmarkThreshold]? {
        var p90Thresholds: [BenchmarkMetric: BenchmarkThreshold] = [:]

        do {
            let fileDescriptor = try FileDescriptor.open(path, .readOnly, options: [], permissions: .ownerRead)

            do {
                try fileDescriptor.closeAfter {
                    do {
                        var readBytes = [UInt8]()
                        let bufferSize = 16 * 1_024 * 1_024

                        while true {
                            let nextBytes = try [UInt8](unsafeUninitializedCapacity: bufferSize) { buf, count in
                                count = try fileDescriptor.read(into: UnsafeMutableRawBufferPointer(buf))
                            }
                            if nextBytes.isEmpty {
                                break
                            }
                            readBytes.append(contentsOf: nextBytes)
                        }

                        p90Thresholds = try JSONDecoder()
                            .decode(
                                [BenchmarkMetric: BenchmarkThreshold].self,
                                from: Data(readBytes)
                            )
                    } catch {
                        print(
                            "Failed to read file at \(path) [\(String(reflecting: error))] \(Errno(rawValue: errno).description)"
                        )
                    }
                }
            } catch {
                print("Failed to close fd for \(path) after reading.")
            }
        } catch {
            if errno != ENOENT { // file not found is ok, e.g. no thresholds found, then silently return nil
                print("Failed to open file \(path), errno = [\(errno)] \(Errno(rawValue: errno).description)")
            }
        }
        return p90Thresholds.isEmpty ? nil : p90Thresholds
    }
}
