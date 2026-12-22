//
// Copyright (c) 2022 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

#if os(Linux)

import CLinuxOperatingSystemStats
import Dispatch
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Synchronization
import SystemPackage

final class OperatingSystemStatsProducer: Sendable {
    let pageSize: Int

    let semaphore = DispatchSemaphore(value: 0)
    /// Written by the sampling thread, read by the benchmark thread.
    let sampling = Mutex(SamplingState())

    private var performanceCounterMask: CUnsignedInt {
        get { performanceCounterMaskStorage.load(ordering: .relaxed) }
        set { performanceCounterMaskStorage.store(newValue, ordering: .relaxed) }
    }

    private let performanceCounterMaskStorage = Atomic<CUnsignedInt>(0)

    enum RunState {
        case running
        case shuttingDown
        case done
    }

    struct SamplingState {
        var peakThreads: Int = 0
        var peakThreadsRunning: Int = 0
        var peakMemoryResident: Int = 0
        var peakMemoryVirtual: Int = 0
        var sampleRate: Int = 10_000
        var metrics: Set<BenchmarkMetric>?
        var runState: RunState = .running
    }

    init() {
        pageSize = sysconf(Int32(_SC_PAGESIZE))
    }

    deinit {}

    // We should cache the open file(s) and just read from file offset 0 to reduce overhead
    func read(path: FilePath) -> String {
        var string = ""
        let maxReadBuffer = 8_192

        do {
            let fileDescriptor = try FileDescriptor.open(path, .readOnly, options: [], permissions: .ownerRead)
            do {
                try fileDescriptor.closeAfter {
                    do {
                        let fileData = try [UInt8](unsafeUninitializedCapacity: maxReadBuffer) { buf, count in
                            count = try fileDescriptor.read(into: UnsafeMutableRawBufferPointer(buf))
                            // Add null byte to end of read data as it's used as the cString initializer below.
                            buf.initializeElement(at: min(count, maxReadBuffer - 1), to: 0)
                            precondition(
                                count < maxReadBuffer,
                                "\(#function) read unexpectedly filled the buffer completely"
                            )
                        }

                        fileData.withUnsafeBufferPointer {
                            string = String(cString: $0.baseAddress!)
                        }
                    } catch {
                        print("Failed to open file for reading \(path)")
                    }
                }
            } catch {
                print("Failed to close fileDescriptor for \(path) after reading.")
            }
        } catch {
            if errno != ENOENT { // file not found is ok, e.g. when no baselines exist
                print("Failed to open file \(path), errno = [\(errno)]")
            }
        }

        return string
    }

    func readIOStats() -> ioStats {
        let stats = read(path: FilePath("/proc/self/io"))
        var ioStats: ioStats = .init()
        CLinuxIOStats(stats, &ioStats)
        return ioStats
    }

    func readProcessStats() -> processStats {
        let statsRead = read(path: FilePath("/proc/self/stat"))

        var stats: processStats = .init()
        CLinuxProcessStats(statsRead, &stats)
        stats.peakMemoryResident *= pageSize

        return stats
    }

    func readCPUTimeStats() -> cpuTimeStats {
        var stats: cpuTimeStats = .init()
        CLinuxCPUTimeStats(&stats)
        return stats
    }

    func configureMetrics(_ metrics: Set<BenchmarkMetric>) {
        var mask: CUnsignedInt = 0
        if metrics.contains(.instructions) {
            mask |= CUnsignedInt(CLinuxPerformanceCounterInstructions)
        }
        if metrics.contains(.cycles) {
            mask |= CUnsignedInt(CLinuxPerformanceCounterCycles)
        }
        performanceCounterMask = mask
        sampling.withLock { $0.metrics = metrics }
    }

    func makeOperatingSystemStats() -> OperatingSystemStats {
        let state = sampling.withLock { $0 }
        guard let metrics = state.metrics else {
            return .init()
        }

        var ioStats: ioStats = .init()
        var cpuTimeStats: cpuTimeStats = .init()

        if metrics.contains(.readSyscalls) || metrics.contains(.writeSyscalls)
            || metrics.contains(.readBytesLogical) || metrics.contains(.writeBytesLogical)
            || metrics.contains(.readBytesPhysical) || metrics.contains(.writeBytesPhysical)
        {
            ioStats = readIOStats()
        }

        if metrics.contains(.cpuUser) || metrics.contains(.cpuSystem) || metrics.contains(.cpuTotal) {
            cpuTimeStats = readCPUTimeStats()
        }

        var threads = 0
        var threadsRunning = 0
        var peakResident = 0
        var peakVirtual = 0

        if metrics.contains(.threads) || metrics.contains(.threadsRunning) || metrics.contains(.peakMemoryResident)
            || metrics.contains(.peakMemoryResidentDelta) || metrics.contains(.peakMemoryVirtual)
        {
            threads = state.peakThreads
            threadsRunning = state.peakThreadsRunning
            peakResident = state.peakMemoryResident
            peakVirtual = state.peakMemoryVirtual
        }

        return OperatingSystemStats(
            cpuUser: Int(cpuTimeStats.cpuUser),
            cpuSystem: Int(cpuTimeStats.cpuSystem),
            cpuTotal: Int(cpuTimeStats.cpuTotal),
            peakMemoryResident: peakResident,
            peakMemoryVirtual: peakVirtual,
            syscalls: 0,
            contextSwitches: 0,
            threads: threads,
            threadsRunning: threadsRunning, // we can go dig in /proc/self/task/ later if want this
            readSyscalls: Int(ioStats.readSyscalls),
            writeSyscalls: Int(ioStats.writeSyscalls),
            readBytesLogical: Int(ioStats.readBytesLogical),
            writeBytesLogical: Int(ioStats.writeBytesLogical),
            readBytesPhysical: Int(ioStats.readBytesPhysical),
            writeBytesPhysical: Int(ioStats.writeBytesPhysical)
        )
    }

    func metricSupported(_ metric: BenchmarkMetric) -> Bool {
        switch metric {
        case .instructions:
            return CLinuxPerformanceCountersSupported() & CUnsignedInt(CLinuxPerformanceCounterInstructions) != 0
        case .cycles:
            return CLinuxPerformanceCountersSupported() & CUnsignedInt(CLinuxPerformanceCounterCycles) != 0
        case .syscalls:
            return false
        case .contextSwitches:
            return false
        case .threadsRunning:
            return false
        default:
            return true
        }
    }

    func startSampling(_: Int = 10_000) { // sample rate in microseconds
        let sampleSemaphore = DispatchSemaphore(value: 0)

        DispatchQueue.global(qos: .userInitiated)
            .async {
                let rate = self.sampling.withLock { state in
                    state.peakThreads = 0
                    state.peakMemoryResident = 0
                    state.peakMemoryVirtual = 0
                    state.runState = .running
                    return state.sampleRate
                }
                var firstEventSampled = false

                while true {
                    let processStats = self.readProcessStats()

                    let quit = self.sampling.withLock { state in
                        if processStats.threads > state.peakThreads {
                            state.peakThreads = processStats.threads
                        }

                        if processStats.peakMemoryResident > state.peakMemoryResident {
                            state.peakMemoryResident = processStats.peakMemoryResident
                        }

                        if processStats.peakMemoryVirtual > state.peakMemoryVirtual {
                            state.peakMemoryVirtual = processStats.peakMemoryVirtual
                        }

                        if state.runState == .shuttingDown {
                            state.runState = .done
                            self.semaphore.signal()
                        }

                        return state.runState
                    }

                    if firstEventSampled == false { // allow calling thread to continue when we have captured a sample
                        firstEventSampled = true
                        sampleSemaphore.signal()
                    }

                    if quit == .done {
                        return
                    }

                    usleep(UInt32.random(in: UInt32(Double(rate) * 0.9)...UInt32(Double(rate) * 1.1)))
                }
            }
        // We'll need to wait for a single sample from the so we don't get 0 samples
        sampleSemaphore.wait()
    }

    func stopSampling() {
        sampling.withLock { state in
            state.runState = .shuttingDown
        }

        semaphore.wait()
    }

    func enablePerformanceCounters() {
        CLinuxPerformanceCountersEnable(performanceCounterMask)
    }

    func disablePerformanceCounters() {
        CLinuxPerformanceCountersDisable(performanceCounterMask)
    }

    func resetPerformanceCounters() {
        CLinuxPerformanceCountersReset(performanceCounterMask)
    }

    func makePerformanceCounters() -> PerformanceCounters {
        var performanceCounters: performanceCounters = .init()
        let counters = CLinuxPerformanceCountersCurrent(performanceCounterMask, &performanceCounters)
        return .init(
            instructions: .init(
                value: counters & CUnsignedInt(CLinuxPerformanceCounterInstructions) != 0 ? performanceCounters.instructions.value : nil,
                timeEnabled: performanceCounters.instructions.timeEnabled,
                timeRunning: performanceCounters.instructions.timeRunning
            ),
            cycles: .init(
                value: counters & CUnsignedInt(CLinuxPerformanceCounterCycles) != 0 ? performanceCounters.cycles.value : nil,
                timeEnabled: performanceCounters.cycles.timeEnabled,
                timeRunning: performanceCounters.cycles.timeRunning
            )
        )
    }
}
#endif
