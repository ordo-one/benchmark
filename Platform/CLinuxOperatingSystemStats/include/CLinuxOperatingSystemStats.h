//
// Copyright (c) 2022 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

#ifndef CLinuxOperatingSystemStats_h
#define CLinuxOperatingSystemStats_h

struct ioStats {
    long long readSyscalls;
    long long writeSyscalls;
    long long readBytesLogical;
    long long writeBytesLogical;
    long long readBytesPhysical;
    long long writeBytesPhysical;
} ioStats;

void CLinuxIOStats(const char *s, struct ioStats *ioStats);

struct processStats {
    long threads;
    long peakMemoryVirtual;
    long peakMemoryResident;
} processStats;

void CLinuxProcessStats(const char *s, struct processStats *processStats);

struct cpuTimeStats {
    long long cpuUser;
    long long cpuSystem;
    long long cpuTotal;
} cpuTimeStats;

void CLinuxCPUTimeStats(struct cpuTimeStats *cpuTimeStats);

struct performanceCounter {
    unsigned long long value;
    unsigned long long timeEnabled; // ns the counters were enabled (largest of them)
    unsigned long long timeRunning; // ns the counters were counting (sum of them)
};

struct performanceCounters {
    struct performanceCounter instructions;
    struct performanceCounter cycles;
} performanceCounters;

#define CLinuxPerformanceCounterInstructions 1
#define CLinuxPerformanceCounterCycles 2

unsigned int CLinuxPerformanceCountersSupported(void);
unsigned int CLinuxPerformanceCountersCurrent(unsigned int counters, struct performanceCounters *performanceCounters);
void CLinuxPerformanceCountersEnable(unsigned int counters);
void CLinuxPerformanceCountersDisable(unsigned int counters);
void CLinuxPerformanceCountersReset(unsigned int counters);

#endif /* CLinuxOperatingSystemStats_h */
