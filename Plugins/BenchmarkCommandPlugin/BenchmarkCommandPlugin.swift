//
// Copyright (c) 2022 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

// 'Benchmark' plugin that is responsible for gathering command line arguments and then
// Running the `BenchmarkTool` for each benchmark target.

@preconcurrency import Foundation
import PackagePlugin

#if canImport(Darwin)
@preconcurrency import Darwin
#elseif canImport(Glibc)
@preconcurrency import Glibc
#elseif canImport(Musl)
@preconcurrency import Musl
#else
#error("Unsupported Platform")
#endif

@available(macOS 13.0, *)
@main struct BenchmarkCommandPlugin: CommandPlugin {
    func writeToStderr(_ message: String) {
        message.withCString { pointer in
            _ = write(STDERR_FILENO, pointer, strlen(pointer))
        }
    }

    func withCStrings(_ strings: [String], scoped: ([UnsafeMutablePointer<CChar>?]) throws -> Void) rethrows {
        let cStrings = strings.map { strdup($0) }
        try scoped(cStrings + [nil])
        cStrings.forEach { free($0) }
    }

    /// Whether a target with this name can share its build directory with the `Benchmark` library, which happens on
    /// case-insensitive file systems.
    func clashesWithBenchmarkLibrary(_ targetName: String) -> Bool {
        targetName.lowercased() == "benchmark"
    }

    /// Explains a failed build that a target named like the `Benchmark` library may have caused.
    func printLibraryNameClashHint(for package: Package) {
        // This package's own library is the only target that can be named exactly `Benchmark`.
        guard
            let target = package.targets.first(where: {
                $0.name != "Benchmark" && clashesWithBenchmarkLibrary($0.name)
            })
        else {
            return
        }
        print("The target '\(target.name)' has the same name as the 'Benchmark' library, which can cause link errors on macOS.")
        print("Try renaming the target.")
    }

    /// Whether the plugin may print warnings. SwiftPM forwards a command plugin's stderr to its own stdout, so a
    /// warning would end up in a report or export that goes to stdout, e.g. `--format markdown > report.md`.
    func shouldEmitWarnings(outputFormat: OutputFormat, exportPath: String, pathSpecified: Bool) -> Bool {
        switch outputFormat {
        case .text:
            return true
        case .markdown:
            // Markdown goes to stdout unless --path names a directory to write it to.
            return pathSpecified && exportPath != "stdout"
        default:
            return exportPath != "stdout"
        }
    }

    func performCommand(context: PluginContext, arguments: [String]) throws {
        // Get specific target(s) to run benchmarks for if specified on command line
        var argumentExtractor = ArgumentExtractor(arguments)
        let filterSpecified = argumentExtractor.extractOption(named: "filter")
        let skipSpecified = argumentExtractor.extractOption(named: "skip")
        let specifiedTargets = try argumentExtractor.extractSpecifiedTargets(in: context.package, withOption: "target")
        let skipTargets = try argumentExtractor.extractSpecifiedTargets(in: context.package, withOption: "skip-target")
        let outputFormats = argumentExtractor.extractOption(named: "format")
        let pathSpecified = argumentExtractor.extractOption(named: "path") // export path
        var quietRunning = argumentExtractor.extractFlag(named: "quiet")
        let verbose = argumentExtractor.extractFlag(named: "verbose")
        let noProgress = argumentExtractor.extractFlag(named: "no-progress")
        let checkAbsoluteThresholdsPath = argumentExtractor.extractOption(named: "check-absolute-path")
        let skipLoadingBenchmarks = argumentExtractor.extractFlag(named: "skip-loading-benchmark-targets")
        let checkAbsoluteThresholds =
            checkAbsoluteThresholdsPath.count > 0 ? 1 : argumentExtractor.extractFlag(named: "check-absolute")
        let runCount = argumentExtractor.extractOption(named: "run-count")
        let relative = argumentExtractor.extractFlag(named: "relative")
        let range = argumentExtractor.extractFlag(named: "range")
        let ignoreThresholdUpdatesWithinTolerance = argumentExtractor.extractFlag(named: "ignore-threshold-updates-within-tolerance")
        let groupingToUse = argumentExtractor.extractOption(named: "grouping")
        let metricsToUse = argumentExtractor.extractOption(named: "metric")
        let timeUnits = argumentExtractor.extractOption(named: "time-units")
        let benchmarkBuildConfiguration = argumentExtractor.extractOption(named: "benchmark-build-configuration")
        let debug = argumentExtractor.extractFlag(named: "debug")
        let scale = argumentExtractor.extractFlag(named: "scale")
        let helpRequested = argumentExtractor.extractFlag(named: "help")
        let otherSwiftFlagsSpecified = argumentExtractor.extractOption(named: "Xswiftc")
        let allocationStacks = argumentExtractor.extractFlag(named: "allocation-stacks")
        let exportAllocationStacks = argumentExtractor.extractFlag(named: "export-allocation-stacks")
        let allocationStacksExportFormat = argumentExtractor.extractOption(named: "allocation-stacks-export-format")
        let allocationStacksExportPath = argumentExtractor.extractOption(named: "allocation-stacks-export-path")
        let allocationStackDepth = argumentExtractor.extractOption(named: "allocation-stack-depth")
        let allocationStackLimit = argumentExtractor.extractOption(named: "allocation-stack-limit")
        var outputFormat: OutputFormat = .text
        var grouping = "benchmark"
        var exportPath = "."

        // Flush stdout so we see any failures clearly
        setbuf(stdout, nil)

        if helpRequested > 0 {
            print("")
            print(help)
            print("")
            return
        }

        if argumentExtractor.unextractedOptionsOrFlags.count > 0 {
            print("Unknown option/flag specfied: \(argumentExtractor.unextractedOptionsOrFlags)")
            throw MyError.invalidArgument
        }

        // Remaining positional arguments are various action verbs for the plugin
        var positionalArguments = argumentExtractor.remainingArguments

        let commandString = positionalArguments.count > 0 ? positionalArguments.removeFirst() : Command.run.rawValue

        guard let commandToPerform = Command(rawValue: commandString), commandToPerform != .help else {
            if commandString != "help" {
                print("")
                print("Unknown command '\(commandString)'.")
                print("")
                print(help)
                print("")
                throw MyError.invalidArgument
            }
            print("")
            print(help)
            print("")
            print("Please visit https://github.com/ordo-one/benchmark for more in-depth documentation")
            print("")
            exit(0)
        }

        var allocationStackArgs: [String] = []
        if allocationStacks > 0 || exportAllocationStacks > 0 {
            // Recording stacks slows every allocation down, so the results must not end up in
            // baselines or threshold checks.
            guard commandToPerform == .run, checkAbsoluteThresholds == 0 else {
                print("--allocation-stacks and --export-allocation-stacks can only be used with the 'run' command.")
                throw MyError.invalidArgument
            }
            allocationStackArgs.append("--allocation-stacks")
            for (option, values) in [
                ("allocation-stack-depth", allocationStackDepth), ("allocation-stack-limit", allocationStackLimit),
            ] {
                guard let value = values.first else {
                    continue
                }
                guard let number = Int(value), number >= 0, option != "allocation-stack-depth" || number > 0 else {
                    print("Invalid value '\(value)' for --\(option).")
                    throw MyError.invalidArgument
                }
                allocationStackArgs.append(contentsOf: ["--\(option)", String(number)])
            }
        } else if allocationStackDepth.isEmpty == false || allocationStackLimit.isEmpty == false {
            print("--allocation-stack-depth and --allocation-stack-limit require --allocation-stacks or --export-allocation-stacks.")
            throw MyError.invalidArgument
        }

        if exportAllocationStacks > 0 {
            allocationStackArgs.append("--export-allocation-stacks")
        }
        if allocationStacksExportFormat.isEmpty == false {
            guard exportAllocationStacks > 0 else {
                print("--allocation-stacks-export-format requires --export-allocation-stacks.")
                throw MyError.invalidArgument
            }
            guard allocationStacksExportFormat.count == 1,
                let exportFormat = allocationStacksExportFormat.first,
                ["folded", "json"].contains(exportFormat)
            else {
                print("Specify one --allocation-stacks-export-format: folded or json.")
                throw MyError.invalidArgument
            }
            allocationStackArgs.append(contentsOf: ["--allocation-stacks-export-format", exportFormat])
        }
        if allocationStacksExportPath.isEmpty == false {
            guard exportAllocationStacks > 0 else {
                print("--allocation-stacks-export-path requires --export-allocation-stacks.")
                throw MyError.invalidArgument
            }
            guard allocationStacksExportPath.count == 1, let stackExportPath = allocationStacksExportPath.first else {
                print("Specify only one --allocation-stacks-export-path.")
                throw MyError.invalidArgument
            }
            allocationStackArgs.append(contentsOf: ["--allocation-stacks-export-path", stackExportPath])
        }

        if pathSpecified.count > 0 {
            exportPath = pathSpecified.first!
            if pathSpecified.count > 1 {
                print("Only a single path may be specified, will use the first one specified '\(exportPath)'")
            }
        }

        if exportAllocationStacks > 0, allocationStacksExportPath.first == "stdout" {
            quietRunning = max(quietRunning, 1)
        }

        if outputFormats.count > 0 {
            guard let format = OutputFormat(rawValue: outputFormats.first!) else {
                print("Unknown output format '\(outputFormats.first!)'")
                throw MyError.invalidArgument
            }
            outputFormat = format
            if outputFormats.count > 1 {
                print(
                    "Only a single output format may be specified, will use the first one specified '\(outputFormat)'"
                )
            }
        }

        if groupingToUse.count > 0 {
            guard let group = Grouping(rawValue: groupingToUse.first!) else {
                print("Unknown grouping '\(groupingToUse.first!)', valid groupings are 'metric' and 'benchmark'")
                throw MyError.invalidArgument
            }
            grouping = group.rawValue
            if groupingToUse.count > 1 {
                print("Only a single grouping may be specified, will use the first one specified '\(grouping)'")
            }
        }

        var targetName = "Invalid"

        if commandToPerform == .`init` {
            guard positionalArguments.count == 1 else {
                print("Must specify exactly one benchmark target name to create, e.g.:")
                print("swift package --allow-writing-to-package-directory benchmark init MyBenchmarkName")
                throw MyError.invalidArgument
            }
            targetName = positionalArguments.removeFirst()
            guard clashesWithBenchmarkLibrary(targetName) == false else {
                print("Can't create a benchmark target named '\(targetName)', the name clashes with the 'Benchmark' library.")
                print("Please choose another name, e.g. 'MyBenchmark'.")
                throw MyError.invalidArgument
            }
            do {
                let targets = try context.package.targets(named: [targetName])
                if targets.isEmpty == false {
                    print(
                        "Can't create benchmark executable target named \(targetName), a target with that name already exists."
                    )
                    throw MyError.invalidArgument
                }
            } catch { // We will throw if we can use the target name (it's unused!)
            }
        }

        let swiftSourceModuleTargets: [SwiftSourceModuleTarget]
        var shouldBuildTargets = true // We don't rebuild the targets when we dont need to execute them, e.g. baseline read/compare

        // Accept both the new ("benchmark") and the legacy ("package-benchmark") package
        // identifiers so consumers that still pin via the old GitHub URL continue to work.
        let packageBenchmarkIdentifiers: Set<String> = ["benchmark", "package-benchmark"]
        let benchmarkToolName = "BenchmarkTool"
        let benchmarkTool: String // = try context.tool(named: benchmarkToolName)
        let interposerLib: String

        // Resolve which identifier this consumer actually has the benchmark package under,
        // so generated boilerplate matches what SPM sees (depends on whether they pinned
        // the old "package-benchmark" URL or the new "benchmark" URL).
        let resolvedBenchmarkPackageIdentifier: String = {
            if packageBenchmarkIdentifiers.contains(context.package.id) {
                return context.package.id
            }
            if let dep = context.package.dependencies.first(where: {
                packageBenchmarkIdentifiers.contains($0.package.id)
            }) {
                return dep.package.id
            }
            return "benchmark"
        }()

        let emitWarnings = shouldEmitWarnings(
            outputFormat: outputFormat,
            exportPath: exportPath,
            pathSpecified: !pathSpecified.isEmpty
        )

        if emitWarnings, resolvedBenchmarkPackageIdentifier == "package-benchmark" {
            print("")
            print("\u{001B}[33mWarning: this project depends on the benchmark package using its legacy")
            print("identifier 'package-benchmark'. The repository has been renamed; please update")
            print("your Package.swift to use the new URL and identifier:")
            print("")
            print("  .package(url: \"https://github.com/ordo-one/benchmark\", ...)")
            print("  .product(name: \"Benchmark\", package: \"benchmark\"),")
            print("  .plugin(name: \"BenchmarkPlugin\", package: \"benchmark\"),")
            print("")
            print("Support for the legacy 'package-benchmark' identifier will be removed in a")
            print("future release.\u{001B}[0m")
            print("")
        }

        let packageDirectory = context.package.directoryURL.path(percentEncoded: false)

        var args: [String] = [
            benchmarkToolName,
            "--command", commandToPerform.rawValue,
            "--baseline-storage-path", packageDirectory,
            "--format", outputFormat.rawValue,
            "--grouping", grouping,
            "--benchmark-package-identifier", resolvedBenchmarkPackageIdentifier,
        ]

        metricsToUse.forEach { metric in
            args.append(contentsOf: ["--metrics", metric.description])
        }

        if let firstValue = timeUnits.first {
            guard let unit = TimeUnits(rawValue: firstValue) else {
                print(
                    "Unknown time unit specified '\(firstValue)', valid units are: \(TimeUnits.allCases.map {$0.rawValue}.joined(separator: ", "))"
                )
                throw MyError.invalidArgument
            }
            args.append(contentsOf: ["--time-units", unit.rawValue])
            if timeUnits.count > 1 {
                print("Only a single time unit may be specified, will use the first one specified '\(unit.rawValue)'")
            }
        }

        if outputFormat == .text {
            if quietRunning == 0 {
                print("Build complete!")
            }
        }

        if quietRunning > 0 {
            args.append(contentsOf: ["--quiet"])
        }

        if noProgress > 0 {
            args.append(contentsOf: ["--no-progress"])
        }

        if checkAbsoluteThresholds > 0 {
            print(
                "Using --check-absolute is deprecated. Please use swift package benchmark threshold and related operations instead."
            )
            print("This option will be removed in a future release.")

            if checkAbsoluteThresholdsPath.count > 1 {
                print(
                    "Only a single path for static thresholds can be specified, got \(checkAbsoluteThresholdsPath.count)."
                )
                throw MyError.invalidArgument
            }
            args.append(contentsOf: ["--check-absolute"])
            if let path = checkAbsoluteThresholdsPath.first {
                args.append(contentsOf: ["--check-absolute-path", path])
            }
        }

        if scale > 0 {
            args.append(contentsOf: ["--scale"])
        }

        args.append(contentsOf: allocationStackArgs)

        filterSpecified.forEach { filter in
            args.append(contentsOf: ["--filter", filter])
        }

        skipSpecified.forEach { skip in
            args.append(contentsOf: ["--skip", skip])
        }

        if pathSpecified.count > 0 {
            args.append(contentsOf: ["--path", exportPath])
        }

        if commandToPerform == .`init` {
            args.append(contentsOf: ["--benchmark-executable-paths", "/tmp/\(targetName)"])
            args.append(contentsOf: ["--target-name", targetName])
        }

        if commandToPerform == .run, positionalArguments.count > 0 {
            print("Can't specify baselines for normal run operation, superfluous arguments [\(positionalArguments)]")
            throw MyError.invalidArgument
        }

        var totalRunCount = 1
        var skipLoadingBenchmarksFlagIsValid = skipLoadingBenchmarks == 0
        var verboseFlagIsValid = verbose == 0
        if commandToPerform == .thresholds {
            guard positionalArguments.count > 0,
                let thresholdsOperation = ThresholdsOperation(rawValue: positionalArguments.removeFirst())
            else {
                print("")
                print(
                    "A valid threshold command must be specified, one of: '\(ThresholdsOperation.allCases.description)'."
                )
                print("")
                print(help)
                print("")
                print("Please visit https://github.com/ordo-one/benchmark for more in-depth documentation")
                print("")
                throw MyError.invalidArgument
            }

            args.append(contentsOf: ["--thresholds-operation", thresholdsOperation.rawValue])

            switch thresholdsOperation {
            case .read:
                break
            case .update:
                let validRange = 0...1
                guard validRange.contains(positionalArguments.count) else {
                    print(
                        "Must specify exactly zero or one baselines for update of absolute thresholds, got: \(positionalArguments)"
                    )
                    throw MyError.invalidArgument
                }
                let usesExistingBaseline = positionalArguments.count > 0
                if usesExistingBaseline {
                    shouldBuildTargets = false
                }
                if ignoreThresholdUpdatesWithinTolerance > 0 {
                    // The tolerances are set in the benchmarks' code, so they must be built and run,
                    // and a relative or range threshold has its own way of absorbing variation.
                    guard !usesExistingBaseline, relative == 0, range == 0 else {
                        print(
                            "--ignore-threshold-updates-within-tolerance cannot be combined with a stored baseline, --relative or --range."
                        )
                        throw MyError.invalidArgument
                    }
                    args.append("--ignore-threshold-updates-within-tolerance")
                }
                let requestedRunCount = runCount.first.flatMap { Int($0) } ?? 1
                /// These update the run count to 5 by default if it's set to 1.
                /// Using relative/range flags doesn't mean anything if we're not running multiple times.
                /// The benchmarks will need to be run multiple times in order to be able to calculate a
                /// relative/range of thresholds which satisfy all benchmark runs.
                if relative > 0 {
                    args.append("--wants-relative-thresholds")
                    if !usesExistingBaseline {
                        totalRunCount = requestedRunCount < 2 ? 5 : requestedRunCount
                    }
                }
                if range > 0 {
                    args.append("--wants-range-thresholds")
                    if !usesExistingBaseline {
                        totalRunCount = requestedRunCount < 2 ? 5 : requestedRunCount
                    }
                }
            case .check:
                skipLoadingBenchmarksFlagIsValid = true
                verboseFlagIsValid = true
                if verbose > 0 {
                    args.append("--verbose")
                }
                shouldBuildTargets = skipLoadingBenchmarks == 0
                let validRange = 0...1
                guard validRange.contains(positionalArguments.count) else {
                    print(
                        "Must specify exactly zero or one baseline for check against absolute thresholds, got: \(positionalArguments)"
                    )
                    throw MyError.invalidArgument
                }
            }

            positionalArguments.forEach { baseline in
                args.append(contentsOf: ["--baseline", baseline])
            }
        }

        if !skipLoadingBenchmarksFlagIsValid {
            print("")
            print(
                "Flag --skip-loading-benchmark-targets is only valid for 'thresholds check' operations."
            )
            print("")
            print(help)
            print("")
            print("Please visit https://github.com/ordo-one/package-benchmark for more in-depth documentation")
            print("")
            throw MyError.invalidArgument
        }

        if !verboseFlagIsValid {
            print("Flag --verbose is only valid for 'thresholds check' operations.")
            throw MyError.invalidArgument
        }

        if commandToPerform == .baseline {
            guard positionalArguments.count > 0,
                let baselineOperation = BaselineOperation(rawValue: positionalArguments.removeFirst())
            else {
                print("")
                print(
                    "A valid baseline command must be specified, one of: '\(BaselineOperation.allCases.description)'."
                )
                print("")
                print(help)
                print("")
                print("Please visit https://github.com/ordo-one/benchmark for more in-depth documentation")
                print("")
                throw MyError.invalidArgument
            }

            args.append(contentsOf: ["--baseline-operation", baselineOperation.rawValue])

            // Check valid number of baselines specified per baseline operation
            switch baselineOperation {
            case .update:
                guard positionalArguments.count == 1 else {
                    print("A single baseline must be specified for update operations, got: \(positionalArguments)")
                    throw MyError.invalidArgument
                }
            case .compare, .check:
                if checkAbsoluteThresholds > 0 {
                    let validRange = 0...1
                    guard validRange.contains(positionalArguments.count) else {
                        print(
                            "Must specify exactly zero or one baseline for check against absolute thresholds, got: \(positionalArguments)"
                        )
                        throw MyError.invalidArgument
                    }
                } else {
                    let validRange = 1...2
                    guard validRange.contains(positionalArguments.count) else {
                        print(
                            "Must specify exactly one or two baselines for comparisons or threshold violation checks, got: \(positionalArguments)"
                        )
                        throw MyError.invalidArgument
                    }
                }
                if positionalArguments.count == 2 {
                    shouldBuildTargets = false
                }
            case .read, .list, .delete:
                shouldBuildTargets = false
            }

            positionalArguments.forEach { baseline in
                args.append(contentsOf: ["--baseline", baseline])
            }
        }

        // don't build any targets if we don't need to run it for the operation, otherwise specified targets
        if commandToPerform == .`init` {
            swiftSourceModuleTargets = []
        } else {
            if specifiedTargets.isEmpty {
                swiftSourceModuleTargets = context.package.targets(ofType: SwiftSourceModuleTarget.self)
            } else {
                swiftSourceModuleTargets = specifiedTargets
            }
        }

        let benchmarkToolModuleTargets: [SwiftSourceModuleTarget]
        if packageBenchmarkIdentifiers.contains(context.package.id) {
            benchmarkToolModuleTargets = context.package.targets(ofType: SwiftSourceModuleTarget.self)
        } else {
            guard
                let benchmarkPackage = context.package.dependencies.first(where: {
                    packageBenchmarkIdentifiers.contains($0.package.id)
                })
            else {
                print("Benchmark failed to find the benchmark module.")
                throw MyError.buildFailed
            }
            benchmarkToolModuleTargets = benchmarkPackage.package.targets(ofType: SwiftSourceModuleTarget.self)
        }

        // Build the BenchmarkTool manually in release mode to work around https://github.com/apple/swift-package-manager/issues/7210
        guard let benchmarkToolModule = benchmarkToolModuleTargets.first(where: { $0.kind == .executable && $0.name == benchmarkToolName })
        else {
            print("Benchmark failed to find the BenchmarkTool target.")
            throw MyError.buildFailed
        }
        if outputFormat == .text {
            if quietRunning == 0 {
                print("Building \(benchmarkToolModule.name) in release mode...")
            }
        }

        var buildParameters = PackageManager.BuildParameters(configuration: .release)

        buildParameters.otherSwiftcFlags.append(contentsOf: otherSwiftFlagsSpecified.map { "-\($0)" })

        let buildResult = try packageManager.build(
            .product(benchmarkToolModule.name),
            parameters: buildParameters
        )

        guard buildResult.succeeded else {
            print(buildResult.logText)
            print("Benchmark failed to build the BenchmarkTool in release mode.")
            printLibraryNameClashHint(for: context.package)
            throw MyError.buildFailed
        }

        let tool = buildResult.builtArtifacts.first(where: {
            return $0.kind == .executable && $0.url.lastPathComponent == benchmarkToolName
        })

        guard let tool else {
            throw MyError.buildFailed
        }

        let toolDirectory = tool.url.deletingLastPathComponent()
        benchmarkTool = tool.url.path(percentEncoded: false)
        interposerLib = toolDirectory.appending(path: "libMallocInterposerSwift.so").path(percentEncoded: false)
        #if os(Linux) && compiler(>=6.3) && compiler(<6.4)
        let swiftRuntimeInterposerLib = toolDirectory
            .appending(path: "libSwiftRuntimeInterposerSwift.so").path(percentEncoded: false)
        #endif

        let filteredTargets =
            swiftSourceModuleTargets
            .filter { $0.kind == .executable }
            .filter { benchmark in
                return benchmark.directoryURL.deletingLastPathComponent().lastPathComponent == "Benchmarks"
            }
            .filter { benchmark in
                swiftSourceModuleTargets.first(where: { $0.name == benchmark.name }) != nil ? true : false
            }
            .filter { benchmark in
                skipTargets.first(where: { $0.name == benchmark.name }) == nil ? true : false
            }



        let mode: PackageManager.BuildConfiguration = switch benchmarkBuildConfiguration.first {
        case "debug": .debug
        case "release", nil: .release
        default: throw MyError.invalidArgument
        }

        // Build the targets
        if outputFormat == .text {
            if quietRunning == 0 && shouldBuildTargets {
                print("Building benchmark targets in \(mode) mode for benchmark run...")
            }
        }

        // Build targets
        for target in filteredTargets {
            args.append(contentsOf: ["--targets", target.name])
        }

        if shouldBuildTargets && !filteredTargets.isEmpty {
            // One build call per invocation when no targets were named: every
            // PackageManager.build call re-plans the whole package, so building
            // each benchmark target separately multiplies that fixed cost by N.
            let subsets: [PackageManager.BuildSubset] =
                specifiedTargets.isEmpty && skipTargets.isEmpty
                ? [.all(includingTests: false)]
                : filteredTargets.map { .product($0.name) }

            var executablePathsByName: [String: String] = [:]
            for subset in subsets {
                if outputFormat == .text, quietRunning == 0, case .product(let name) = subset {
                    print("Building \(name)")
                }

                let buildResult = try packageManager.build(subset, parameters: .init(configuration: mode))

                guard buildResult.succeeded else {
                    print(buildResult.logText)
                    print("Benchmark failed to run due to build error.")
                    printLibraryNameClashHint(for: context.package)
                    throw MyError.buildFailed
                }

                for artifact in buildResult.builtArtifacts where artifact.kind == .executable {
                    executablePathsByName[artifact.url.lastPathComponent] = artifact.url.path(percentEncoded: false)
                }
            }

            // Keep the package's target order, not the order the build reports artifacts in.
            let executablePaths = filteredTargets.compactMap { executablePathsByName[$0.name] }

            if executablePaths.isEmpty {
                throw ArgumentParsingError.noMatchingTargetsForRegex
            }

            for path in executablePaths {
                args.append(contentsOf: ["--benchmark-executable-paths", path])
            }
        }

        var failedBenchmarkCount = 0

        var allFailureCount = 0
        let results: [Result<Void, Error>] = (0..<max(totalRunCount, 1))
            .map { runIdx in
                // If we're running multiple times, we need to add the run count to the arguments
                var args = args
                if totalRunCount > 1 {
                    args += ["--run-number", "\(runIdx + 1)"]
                    if quietRunning == 0 {
                        print(
                            """

                            Running the command multiple times, round \(runIdx + 1) of \(totalRunCount)...
                            """
                        )
                    }
                }

                return Result<Void, Error> {
                    try withCStrings(args) { cArgs in
                        if debug > 0 {
                            print("To debug, start \(benchmarkToolName) in LLDB using:")
                            print("lldb \(benchmarkTool)")
                            print("")
                            print("Then launch \(benchmarkToolName) with:")
                            print("run \(args.dropFirst().joined(separator: " "))")
                            print("")
                            return
                        }

                        /// We'll decrement this in the success and failed-benchmark-job paths
                        allFailureCount += 1

                        var pid: pid_t = 0

                        // On Linux we need to set LD_PRELOAD to get the malloc interposer working
                        // while on Darwin this is done with DYLD interpose mechanism
                        #if os(Linux) && compiler(>=6.3)
                        #if compiler(<6.4)
                        if emitWarnings {
                            writeToStderr(
                                "\u{001B}[33mWarning: running with the Swift runtime interposer on Linux to avoid the Swift 6.3 runtime hook crash. See https://github.com/ordo-one/benchmark/issues/349\u{001B}[0m\n"
                            )
                        }
                        let libraries = [swiftRuntimeInterposerLib, interposerLib]
                        #else
                        let libraries = [interposerLib]
                        #endif

                        var environment = ProcessInfo.processInfo.environment
                        // Only preload libraries that were actually built. With the
                        // MallocInterposer trait disabled, libMallocInterposerSwift.so won't
                        // exist; preloading a missing path makes ld.so fail every benchmark,
                        // so skip (and note) absent entries instead.
                        var preloadLibraries: [String] = []
                        for library in libraries {
                            if FileManager.default.fileExists(atPath: library) {
                                preloadLibraries.append(library)
                            } else {
                                writeToStderr("Note: skipping LD_PRELOAD of \(library) (not built)\n")
                            }
                        }
                        if let existingPreload = environment["LD_PRELOAD"], existingPreload.isEmpty == false {
                            preloadLibraries.append(existingPreload)
                        }
                        if preloadLibraries.isEmpty == false {
                            environment["LD_PRELOAD"] = preloadLibraries.joined(separator: ":")
                        }

                        let envp = environment.map { "\($0.key)=\($0.value)" }.compactMap { $0.withCString(strdup) } + [nil]
                        defer {
                            for i in 0..<envp.count - 1 {
                                free(envp[i])
                            }
                        }

                        var status = posix_spawn(&pid, benchmarkTool, nil, nil, cArgs, envp)
                        #else
                        var status = posix_spawn(&pid, benchmarkTool, nil, nil, cArgs, environ)
                        #endif

                        if status == 0 {
                            if waitpid(pid, &status, 0) != -1 {
                                // The exit code is 0 when a signal terminated the process, which must not count as success.
                                let signal = status & 0x7F
                                guard signal == 0 else {
                                    print("\(benchmarkToolName) was terminated by signal \(signal) (\(String(cString: strsignal(signal)))).")
                                    throw MyError.benchmarkCrashed
                                }
                                // Ok, this sucks, but there is no way to get a C support target for plugins and
                                // the way the status is extracted portably is with macros - so we just need to
                                // reimplement the logic here in Swift according to the waitpid man page to
                                // get some nicer feedback on failure reason.
                                guard let waitStatus = ExitCode(rawValue: (status & 0xFF00) >> 8) else {
                                    print("One or more benchmarks returned an unexpected return code \(status)")
                                    throw MyError.benchmarkUnexpectedReturnCode
                                }
                                switch waitStatus {
                                case .success:
                                    allFailureCount -= 1
                                case .baselineNotFound:
                                    throw MyError.baselineNotFound
                                case .genericFailure:
                                    print("One or more benchmark suites crashed during runtime.")
                                    throw MyError.benchmarkCrashed
                                case .thresholdRegression:
                                    throw MyError.benchmarkThresholdRegression
                                case .thresholdImprovement:
                                    throw MyError.benchmarkThresholdImprovement
                                case .benchmarkJobFailed:
                                    allFailureCount -= 1
                                    failedBenchmarkCount += 1
                                case .noPermissions:
                                    throw MyError.noPermissions
                                }
                            } else {
                                print(
                                    "waitpid() for pid \(pid) returned a non-zero exit code \(status), errno = \(errno)"
                                )
                                exit(errno)
                            }
                        } else {
                            print("Failed to run BenchmarkTool, posix_spawn() returned [\(status)]")
                        }
                    }
                }
            }

        switch results.count {
        case ...0:
            throw MyError.unknownFailure
        case 1:
            try results[0].get()
        default:
            if allFailureCount > 0 {
                print(
                    """
                    Ran BenchmarkTool \(results.count) times, but it failed \(allFailureCount) times.
                    Will exit with the first failure.

                    """
                )
                guard
                    let failure = results.first(where: { result in
                        switch result {
                        case .failure:
                            return true
                        case .success:
                            return false
                        }
                    })
                else {
                    throw MyError.unknownFailure
                }
                try failure.get()
            }
        }

        if failedBenchmarkCount > 0 {
            print("\(failedBenchmarkCount) benchmark job(s) failed during runtime.")
            throw MyError.benchmarkCrashed
        }
    }
}

enum MyError: Int32, Error {
    case successs = 0
    case benchmarkUnexpectedReturnCode = 1
    case benchmarkThresholdRegression = 2
    case benchmarkCrashed = 3
    case benchmarkThresholdImprovement = 4
    case baselineNotFound = 5
    case noPermissions = 6
    case invalidArgument = 101
    case buildFailed = 102
    case unknownFailure = 103
}
