# Running Benchmarks

Use the SwiftPM package plugin `benchmark` to run your benchmarks

## Overview

The most straightforward way to just run all benchmarks is simply:

```
swift package benchmark
```

To perform additional operations a command verb and/or additional options can be specified:

```
swift package benchmark <command verb> [<options>]
```

### Command verbs

- term `run`: run the benchmarks - default action if none specified
- term `init`: Create a benchmark target, create boilerplate and adds a target to Package.swift
- term `list`: list available benchmarks that can be run per benchmark target
- term `baseline list`: Lists the available baselines stored per benchmark target
- term `baseline read|update|delete|compare|check`: perform the specified subaction on one or more specified benchmark baselines
- term `help`: Display usage help to the terminal

### Options 

- term `--filter <filter>`: Benchmarks matching the regexp filter that should be run
- term `--skip <skip>`: Benchmarks matching the regexp filter that should be skipped
- term `--target <target>`: Benchmark targets matching the regexp filter that should be run
- term `--skip-target <skip-target>`: Benchmark targets matching the regexp filter that should be skipped
- term `--format <format>`: The output format to use, one of: ["text", "markdown", "influx", "percentiles", "tsv", "jmh"], default is 'text'
- term `--metric <metric>`: Specified one or more metrics that should be used instead of the benchmark defined ones. Valid values are string representation of ``BenchmarkMetric``

- term `--path <path>`: The path where exported data is stored, default is the current directory ("."). 
- term `--quiet`: Specifies that output should be suppressed (useful for if you just want to check return code)
- term `--verbose`: Specifies that `thresholds check` should also print the comparisons that passed, after the ones that failed.
- term `--scale`: Show the metrics in the scale of the outer loop only (without applying the inner loop scalingFactor to the output)
- term `--metric`: Specifies that the benchmark run should use a specific metric instead of the ones defined by the benchmarks
- term `--no-progress`: Specifies that benchmark progress information should not be displayed
- term `--check-absolute`: Set to true if thresholds should be checked against an absolute reference point rather than delta between baselines.
- term `--relative`: Ensure `thresholds update` writes relative thresholds (`base` and `tolerancePercentage`) to the static threshold files, see <doc:ComparingBenchmarksCI>.
- term `--range`: Ensure `thresholds update` writes range thresholds (`min` and `max`) to the static threshold files, see <doc:ComparingBenchmarksCI>.
- term `--run-count <count>`: The number of times `thresholds update` repeatedly runs the benchmarks, with `--relative` or `--range` widening the thresholds after each run. Default is 5.
- term `--skip-loading-benchmark-targets`: Skip building the benchmark targets when `thresholds check` checks a stored baseline. `Benchmark.Configuration.thresholds` tolerances set in code won't be loaded.
- term `--grouping <grouping>`: The grouping to use, one of: ["metric", "benchmark"]. default is 'benchmark'
- term `--benchmark-build-configuration <configuration>`: Build configuration to build the benchmark targets with, one of: ["debug", "release"]. Default is "release".
- term `--allocation-stacks`: Record the stack trace of every allocation in the measured region and print the unique stacks sorted by allocation count, see <doc:AllocationStacks>.
- term `--export-allocation-stacks`: Record and export allocation stacks to `--allocation-stacks-export-path` (default: current directory). Implies `--allocation-stacks`.
- term `--allocation-stacks-export-format <folded|json>`: Choose the allocation stack export format, default is `folded`. Requires `--export-allocation-stacks`.
- term `--allocation-stacks-export-path <path>`: The allocation stack export directory, default is the current directory ("."). Use `stdout` to print only the exported data. Requires `--export-allocation-stacks`.
- term `--allocation-stack-depth <depth>`: The maximum number of frames captured per allocation stack trace, default is 64.
- term `--allocation-stack-limit <limit>`: The maximum number of allocation stacks printed per benchmark, `0` for all, default is 20.

### Filtering with regular expressions

`--filter` and `--skip` match the names of benchmarks, and `--target` and `--skip-target` match the names of benchmark targets. All four take a [Swift regular expression](https://developer.apple.com/documentation/swift/regex) that must match the **whole** name, so use `.*` to match a part of it. Put the expression in quotes to keep the shell from expanding it.

| Option | Selects |
|---|---|
| `--filter Encode` | Only the benchmark named `Encode` |
| `--filter "Encode.*"` | Names that start with `Encode`, such as `Encode` and `Encode JSON` |
| `--filter ".*JSON.*"` | Names that contain `JSON`, such as `Encode JSON` and `Decode JSON` |
| `--filter "(?i)encode.*"` | Names that start with `encode` in any capitalization |
| `--filter "JSON \(large\)"` | The benchmark named `JSON (large)`; special characters such as `(`, `)` and `.` need a backslash |
| `--target ".*Time"` | Benchmark targets with a name that ends with `Time` |

Each option can be used more than once; a name then has to match only one of the expressions. `--skip` and `--skip-target` take precedence over `--filter` and `--target`:

```
swift package benchmark --filter "Encode.*" --filter "Decode.*" --skip ".*JSON.*"
```

If a benchmark has tags, the name matches with or without them. For example, `--filter Sized` selects both `Sized (size: 1)` and `Sized (size: 2)`, and `--filter "Sized \(size: 1\)"` selects only the first one. With `--skip-loading-benchmark-targets`, only the name with the tags matches, so use `--filter "Sized.*"` to select both.

`list` always lists all benchmarks of the selected targets, regardless of `--filter` and `--skip`.

## Usage

`swift package benchmark help` provides usage notes

```
OVERVIEW: Run benchmarks or update, compare or check performance baselines

Performs operations on benchmarks (running or listing them), as well as storing, comparing baselines as well as checking them for threshold deviations.

The init command will create a skeleton benchmark suite for you and add it to Package.swift.

The `thresholds` commands reads/updates/checks benchmark runs vs. static thresholds.

For the 'text' default format, the output is implicitly 'stdout' unless otherwise specified.
For all other formats, the output is to a file in either the current working directory, or
the directory specified by the '--path' option, unless the special 'stdout' path is specified
in which case output will go to stdout (useful for e.g. baseline 'tsv' format export piped to youplot).

To allow writing to the package directory, you may need to pass the appropriate option to swift package:
swift package --allow-writing-to-package-directory benchmark <command> <options>

USAGE: swift package benchmark <command>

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

ARGUMENTS:
<command>               The benchmark command to perform. If not specified, 'run' is implied. (values: run, list, baseline, thresholds, help, init)

OPTIONS:
--filter <filter>       Benchmarks matching the regexp filter that should be run
--skip <skip>           Benchmarks matching the regexp filter that should be skipped
--target <target>       Benchmark targets matching the regexp filter that should be run
--skip-target <skip-target>
Benchmark targets matching the regexp filter that should be skipped
--format <format>       The output format to use, default is 'text' (values: text, markdown, influx, jmh, histogramEncoded, histogram, histogramSamples, histogramPercentiles, histogramPercentilesCSV, metricP90AbsoluteThresholds)
--metric <metric>       Specifies that the benchmark run should use one or more specific metrics instead of the ones defined by the benchmarks. (values: cpuUser, cpuSystem, cpuTotal, wallClock, throughput,
peakMemoryResident, peakMemoryResidentDelta, peakMemoryVirtual, mallocCountSmall, mallocCountLarge, mallocCountTotal, freeCountTotal, mallocBytesCount, mallocFreeDelta, allocatedResidentMemory,
memoryLeaked, memoryLeakedBytes, syscalls, contextSwitches, threads, threadsRunning, readSyscalls, writeSyscalls, readBytesLogical, writeBytesLogical, readBytesPhysical, writeBytesPhysical, instructions,
cycles, retainCount, releaseCount, retainReleaseDelta, custom)
--path <path>           The path to operate on for data export or threshold operations, default is the current directory (".") for exports and the ("./Thresholds") directory for thresholds. 
--quiet                 Specifies that output should be suppressed (useful for if you just want to check return code)
--verbose               Specifies that thresholds check command should also print the comparisons that passed, after the ones that failed.
--scale                 Specifies that some of the text output should be scaled using the scalingFactor (denoted by '*' in output)
--time-units <time-units>
Specifies that time related metrics output should be specified units (values: nanoseconds, microseconds, milliseconds, seconds, kiloseconds, megaseconds)
--check-absolute        <This is deprecated, use swift package benchmark thresholds updated/check/read instead>
Set to true if thresholds should be checked against an absolute reference point rather than delta between baselines.
This is used for CI workflows when you want to validate the thresholds vs. a persisted benchmark baseline
rather than comparing PR vs main or vs a current run. This is useful to cut down the build matrix needed
for those wanting to validate performance of e.g. toolchains or OS:s as well (or have other reasons for wanting
a specific check against a given absolute reference.).
If this is enabled, zero or one baselines should be specified for the check operation.
By default, thresholds are checked comparing two baselines, or a baseline and a benchmark run.
--check-absolute-path <check-absolute-path>
The path from which p90 thresholds will be loaded for absolute threshold checks.
This implicitly sets --check-absolute to true as well.
--no-progress           Specifies that benchmark progress information should not be displayed
--grouping <grouping>   The grouping to use, one of: ["metric", "benchmark"]. default is 'benchmark' (values: metric, benchmark)
--xswiftc <xswiftc>     Pass an argument to the Swift compiler when building the benchmark
-h, --help              Show help information.
```

## Running benchmarks in Xcode and using Instruments for profiling benchmarks

Profiling benchmarks or building the benchmarks in release mode in Xcode with the malloc-statistics backend is currently not supported (Xcode doesn't support interposing the malloc library) and requires disabling that backend — the `MallocInterposer` trait on Swift 6.3+, or jemalloc on Swift 6.2.

The malloc backend is controlled via a Swift Package Manager trait. To open Xcode with it disabled, make sure Xcode is closed and then open it from the CLI passing the matching environment variable — `BENCHMARK_DISABLE_MALLOC_INTERPOSER` on Swift 6.3+, or `BENCHMARK_DISABLE_JEMALLOC` on the Swift 6.2 `Package@swift-6.2.swift` manifest (also honored as an alias on 6.3+):

```bash
open --env BENCHMARK_DISABLE_MALLOC_INTERPOSER=true Package.swift
```

From the command line, use `--disable-default-traits` when building or testing from the command line instead:

```bash
swift build --disable-default-traits
swift test --disable-default-traits
```

This will disable the active malloc backend (the interposer on Swift 6.3+, jemalloc on Swift 6.2) and you can simply build in Xcode for profiling and use Instruments as normal - including signpost information for the benchmark run.

## Troubleshooting problems
If you have a benchmark that crashes, it's possible to run that specific benchmark in the debugger easily.

E.g. for the target `BenchmarkDateTime`, you can run it manually with
```
.build/arm64-apple-macosx/release/BenchmarkDateTime
```

There are some additional options too that can be displayed with `--help`:
```
hassila@max ~/G/benchmark (various-fixes)> .build/arm64-apple-macosx/release/BenchmarkDateTime --help
USAGE: benchmark-runner [--quiet <quiet>] [--input-fd <input-fd>] [--output-fd <output-fd>] [--filter <filter> ...] [--skip <skip> ...] [--check-absolute]

OPTIONS:
-q, --quiet <quiet>     Whether to suppress progress output. (default: false)
-i, --input-fd <input-fd>
The input pipe filedescriptor used for communication with host process.
-o, --output-fd <output-fd>
The output pipe filedescriptor used for communication with host process.
--filter <filter>       Benchmarks matching the regexp filter that should be run
--skip <skip>           Benchmarks matching the regexp filter that should be skipped
--check-absolute        Set to true if thresholds should be checked against an absolute reference point rather than delta between baselines.
This is used for CI workflows when you want to validate the thresholds vs. a persisted benchmark baseline
rather than comparing PR vs main or vs a current run. This is useful to cut down the build matrix needed
for those wanting to validate performance of e.g. toolchains or OS:s as well (or have other reasons for wanting
a specific check against a given absolute reference.).
If this is enabled, zero or one baselines should be specified for the check operation.
By default, thresholds are checked comparing two baselines, or a baseline and a benchmark run.
-h, --help              Show help information.
```

So to run a specific troubling benchmark target you can run it with:
```
.build/arm64-apple-macosx/release/BenchmarkDateTime --filter Foundation-Date
```

And use standard troubleshooting tools like LLDB etc on that binary, it simply runs the benchmark code.

Additionally, if there would be any internal failure in the benchmark plugin, please run your failed
command and append `--debug` to the end for instructions on how to run it with a debugger to generate
a backtrace for a bug report. E.g:
```
> swift package benchmark --debug
...
To debug, start BenchmarkTool in LLDB using:
lldb /Users/hassila/GitHub/benchmark/.build/arm64-apple-macosx/debug/BenchmarkTool

Then launch BenchmarkTool with:
run --command run --baseline-storage-path /Users/hassila/GitHub/benchmark --format text --grouping benchmark --benchmark-executable-paths /Users/hassila/GitHub/benchmark/.build/arm64-apple-macosx/release/HistogramBenchmark --benchmark-executable-paths /Users/hassila/GitHub/benchmark/.build/arm64-apple-macosx/release/BenchmarkDateTime --benchmark-executable-paths /Users/hassila/GitHub/benchmark/.build/arm64-apple-macosx/release/Basic
```


## Network or disk permissions failures

We've seen one instance of strange permissioning failures for disk writes for tests that use LMDB (where only the lock file can be created, but the actual data file fails - even when specifying `--allow-writing-to-package-directory`).

To workaround such issues if needed, disable running in the sandbox with:

```
swift package --disable-sandbox benchmark
```

This is also required for e.g. benchmarks that uses the network.

## Specifying specific flags to swiftc

It is possible to pass arbitrary flags to swiftc using the `Xswiftc` option, e.g.:

```
swift package benchmark --Xswiftc lto=llvm-full --Xswiftc experimental-hermetic-seal-at-link
```

## Sample usage

### Run all benchmark targets:
```
swift package benchmark
```

### Run all benchmark targets, but display by metric instead of by test:
```
swift package benchmark --grouping metric
```

### Run targets / benchmarks with regex matching
```
swift package benchmark --target ".*Time" --filter ".*Clock.*" --skip ".*UTC.*"
```

### List available benchmark targets:
```
swift package benchmark list
```

### Run specific benchmark target:
```
swift package benchmark run --target Frostflake
```

### Compare a stored baseline with a benchmark run
```
swift package benchmark baseline compare baseline1
```

### Compare two named baselines
```
swift package benchmark baseline compare alpha beta
```

### Check a stored baseline with a benchmark run for deviations
```
swift package benchmark baseline check baseline1
```

### Check two name baselines for deviations
```
swift package benchmark baseline check alpha beta
```

### Update a named benchmark baseline for all targets
```
swift package --allow-writing-to-package-directory benchmark baseline update alpha
```

### Update benchmark baseline for a specific target
```
swift package --allow-writing-to-package-directory benchmark baseline update --target Frostflake-Benchmark
```

### Export benchmark data
```
swift package --allow-writing-to-package-directory benchmark --format jmh 
```

### Export benchmark data to a specific location
```
swift package --allow-writing-to-package-directory benchmark --format jmh --path xyz
```
