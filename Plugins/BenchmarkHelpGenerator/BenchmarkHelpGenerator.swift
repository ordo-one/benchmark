//
// Copyright (c) 2022 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

// Just a dummy target that helps us generate the help output for the plugin
// instead of writing it by hand

import ArgumentParser
import BenchmarkShared

let availableMetrics = [
    "cpuUser",
    "cpuSystem",
    "cpuTotal",
    "wallClock",
    "throughput",
    "peakMemoryResident",
    "peakMemoryResidentDelta",
    "peakMemoryVirtual",
    "mallocCountSmall",
    "mallocCountLarge",
    "mallocCountTotal",
    "freeCountTotal",
    "mallocBytesCount",
    "mallocFreeDelta",
    "allocatedResidentMemory",
    "memoryLeaked",
    "memoryLeakedBytes",
    "syscalls",
    "contextSwitches",
    "threads",
    "threadsRunning",
    "readSyscalls",
    "writeSyscalls",
    "readBytesLogical",
    "writeBytesLogical",
    "readBytesPhysical",
    "writeBytesPhysical",
    "instructions",
    "cycles",
    "retainCount",
    "releaseCount",
    "retainReleaseDelta",
    "custom",
]

extension Command: ExpressibleByArgument {}
extension Grouping: ExpressibleByArgument {}
extension OutputFormat: ExpressibleByArgument {}
extension BaselineOperation: ExpressibleByArgument {}
extension TimeUnits: ExpressibleByArgument {}

@main
struct Benchmark: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run benchmarks or update, compare or check performance baselines",
        usage: """
            swift package benchmark <command>

            swift package benchmark [run] <options>
            swift package benchmark init <benchmarkTargetName>
            swift package benchmark list
            swift package benchmark baseline list
            swift package benchmark baseline read <baseline> [<baseline2> ... <baselineN>] [<options>]
            swift package benchmark baseline update <baseline> [<options>]
            swift package benchmark baseline delete <baseline> [<baseline2> ... <baselineN>] [<options>]
            swift package benchmark baseline check <baseline> [<otherBaseline>] [<options>]
            swift package benchmark baseline compare <baseline> [<otherBaseline>] [<options>]
            swift package benchmark thresholds read [<options>]
            swift package benchmark thresholds update [<baseline>] [<options>]
            swift package benchmark thresholds check [<baseline>] [<options>]
            swift package benchmark help
            """,
        discussion: """
            Performs operations on benchmarks (running or listing them), as well as storing, comparing baselines as well as checking them for threshold deviations.

            The init command will create a skeleton benchmark suite for you and add it to Package.swift.

            The `thresholds` commands reads/updates/checks benchmark runs vs. static thresholds.

            For the 'text' default format, the output is implicitly 'stdout' unless otherwise specified.
            For all other formats, the output is to a file in either the current working directory, or
            the directory specified by the '--path' option, unless the special 'stdout' path is specified
            in which case output will go to stdout (useful for e.g. baseline 'tsv' format export piped to youplot).

            The --filter, --skip, --target and --skip-target options take a Swift regular expression that must
            match the whole name, and can be used more than once:
            --filter "Encode"          only the benchmark named 'Encode'
            --filter "Encode.*"        names that start with 'Encode'
            --filter ".*JSON.*"        names that contain 'JSON'
            --filter "JSON \\(large\\)"  special characters need a backslash

            To allow writing to the package directory, you may need to pass the appropriate option to swift package:
            swift package --allow-writing-to-package-directory benchmark <command> <options>
            """
    )

    @Argument(help: "The benchmark command to perform. If not specified, 'run' is implied.")
    var command: Command

    @Option(name: .long, help: "Benchmarks matching the regexp filter that should be run")
    var filter: [String] = []

    @Option(name: .long, help: "Benchmarks matching the regexp filter that should be skipped")
    var skip: [String] = []

    @Option(name: .long, help: "Benchmark targets matching the regexp filter that should be run")
    var target: [String] = []

    @Option(name: .long, help: "Benchmark targets matching the regexp filter that should be skipped")
    var skipTarget: [String] = []

    @Option(name: .long, help: "The output format to use, default is '\(OutputFormat.text.rawValue)'")
    var format: OutputFormat

    @Option(
        name: .long,
        help:
            "Specifies that the benchmark run should use one or more specific metrics instead of the ones defined by the benchmarks. (values: \(availableMetrics.joined(separator: ", ")))"
    )
    var metric: [String] = []

    @Option(
        name: .long,
        help:
            "The path to operate on for data export or threshold operations, default is the current directory (\".\") for exports and the (\"./Thresholds\") directory for thresholds. "
    )
    var path: String

    @Flag(
        name: .long,
        help: "Specifies that output should be suppressed (useful for if you just want to check return code)"
    )
    var quiet: Int

    @Flag(
        name: .long,
        help:
            "Specifies that thresholds check command should also print the comparisons that passed, after the ones that failed."
    )
    var verbose = false

    @Flag(
        name: .long,
        help:
            "Specifies that some of the text output should be scaled using the scalingFactor (denoted by '*' in output)"
    )
    var scale: Int

    @Option(name: .long, help: "Specifies that time related metrics output should be specified units")
    var timeUnits: TimeUnits?

    @Flag(
        name: .long,
        help:
            """
            <This is deprecated, use swift package benchmark thresholds updated/check/read instead>
            Set to true if thresholds should be checked against an absolute reference point rather than delta between baselines.
            This is used for CI workflows when you want to validate the thresholds vs. a persisted benchmark baseline
            rather than comparing PR vs main or vs a current run. This is useful to cut down the build matrix needed
            for those wanting to validate performance of e.g. toolchains or OS:s as well (or have other reasons for wanting
            a specific check against a given absolute reference.).
            If this is enabled, zero or one baselines should be specified for the check operation.
            By default, thresholds are checked comparing two baselines, or a baseline and a benchmark run.
            """
    )
    var checkAbsolute = false

    @Flag(
        name: .customLong("skip-loading-benchmark-targets"),
        help: """
            Specifies that thresholds check command should skip loading benchmark targets.
            Use this flag to skip unnecessary building of benchmark targets and loading of benchmark results, to save time.
            This flag is specially useful when combined with static threshold files that contain the newly supported relative or range thresholds.
            With such a set up, you'll save the time needed to build the benchmark targets and the thresholds check operation
            will only read the threshold tolerance values from the static files.
            Requires a stored baseline to check, since no benchmarks are built to run.
            """
    )
    var skipLoadingBenchmarks = false

    @Option(
        name: .long,
        help: """
            The number of times to run each benchmark in thresholds update operation.
            This is only valid when --relative or --range are also specified.
            When combined with --relative or --range flags, this option will run the benchmarks multiple times to calculate
            relative or range thresholds, and each time it'll widen the threshold tolerances according to the new result.
            Defaults to 5.
            """
    )
    var runCount: Int?

    @Flag(
        name: .long,
        help: "Specifies that thresholds update command should output relative thresholds to the static files."
    )
    var relative = false

    @Flag(
        name: .long,
        help: "Specifies that thresholds update command should output min-max range thresholds to the static files."
    )
    var range = false

    @Option(
        name: .long,
        help:
            """
            The path from which p90 thresholds will be loaded for absolute threshold checks.
            This implicitly sets --check-absolute to true as well.
            """
    )
    var checkAbsolutePath: String?

    @Flag(name: .long, help: "Specifies that benchmark progress information should not be displayed")
    var noProgress: Int

    @Option(
        name: .long,
        help:
            "The grouping to use, one of: \((Grouping.allCases).map { String(describing: $0) }). default is '\(Grouping.benchmark.rawValue)'"
    )
    var grouping: Grouping

    @Flag(
        name: .long,
        help:
            """
            Record the stack trace of every allocation in the measured region and print the unique stacks, sorted
            by allocation count (highest first). Recording slows allocations down, so only the malloc count and
            bytes metrics are measured; only valid for the 'run' command. Requires a toolchain and OS providing
            the Swift Runtime module (macOS 26+ or Linux).
            """
    )
    var allocationStacks = false

    @Flag(
        name: .long,
        help:
            """
            Record and export allocation stacks; implies --allocation-stacks.
            Writes to --allocation-stacks-export-path (default: current directory).
            """
    )
    var exportAllocationStacks = false

    @Option(name: .long, help: "The allocation stack export format: folded or json (default: folded). Requires --export-allocation-stacks.")
    var allocationStacksExportFormat: String?

    @Option(
        name: .long,
        help:
            """
            The allocation stack export directory, default is the current directory (".").
            Use stdout to print only the exported data. Requires --export-allocation-stacks.
            """
    )
    var allocationStacksExportPath: String?

    @Option(name: .long, help: "The maximum number of frames captured per allocation stack trace, default is 64")
    var allocationStackDepth: Int?

    @Option(name: .long, help: "The maximum number of allocation stacks printed per benchmark, 0 for all, default is 20")
    var allocationStackLimit: Int?

    @Option(name: .long, help: "Pass an argument to the Swift compiler when building the benchmark")
    var Xswiftc: String

    mutating func run() async throws {}
}
