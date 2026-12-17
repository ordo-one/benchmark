//
// Copyright (c) 2022 Ordo One AB.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
//
// You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0
//

#include <stdio.h>
#include "CLinuxOperatingSystemStats.h"
#include <linux/perf_event.h>    /* Definition of PERF_* constants */
#include <linux/hw_breakpoint.h> /* Definition of HW_* constants */
#include <stdlib.h>
#include <sys/syscall.h>         /* Definition of SYS_* constants */
#include <unistd.h>
#include <string.h> // memset
#include <sys/ioctl.h>
#include <sys/resource.h>

static void CLinuxPerformanceCountersInit();
static void CLinuxPerformanceCountersDeinit();

// We need to run constructors/destructors to be able to enable performance counters
// before the GCD thread pool is initizlied, as Linux doesn't have the capability
// to measure pre-existing thread under PMU for some reason. The perf interface
// need each CPU to be tracked idependently and can only track the calling thread
// and it's descendants (if set up properly), so we need to do this as early as possible.

__attribute__((constructor))
void startPerformanceCounters(void) {
    CLinuxPerformanceCountersInit();
}

__attribute__((destructor))
void myDestructor(void) {
    CLinuxPerformanceCountersDeinit();
}

/// @brief Per-CPU file descriptors for each available performance counter.
static struct performance_counters_context {
    int cpuCount;
    int *instructionsFDs;
    int *cyclesFDs;
} performanceCountersContext;

/// @brief Reads CPU identifiers from /proc/cpuinfo.
/// @param cpu_array Array to store the CPU identifiers.
/// @param max_cpus Maximum number of CPUs to read.
/// @return Number of CPU identifiers stored, or -1 if /proc/cpuinfo could not be opened.
int get_cpu_identifiers(int *cpu_array, int max_cpus) {
    FILE *file = fopen("/proc/cpuinfo", "r");
    char line[256];
    int cpu_count = 0;

    if (!file) {
        perror("Failed to open /proc/cpuinfo");
        return -1;
    }

    while (fgets(line, sizeof(line), file)) {
        if (strncmp(line, "processor", 9) == 0) {
            int cpu_id;
            if (sscanf(line, "processor : %d", &cpu_id) == 1) {
                if (cpu_count < max_cpus) {
                    cpu_array[cpu_count++] = cpu_id;
                } else {
                    fprintf(stderr, "Maximum CPU count reached (%d)\n", max_cpus);
                    break;
                }
            }
        }
    }
    fclose(file);
    return cpu_count;
}

/// @brief Closes the first cpuCount file descriptors and frees the array.
/// @param fds Array of file descriptors, or NULL.
/// @param cpuCount Number of descriptors successfully opened.
static void closePerformanceCounterFDs(int *fds, int cpuCount) {
    if (fds) {
        for (int cpu = 0; cpu < cpuCount; cpu++) {
            close(fds[cpu]);
        }
        free(fds);
    }
}

/// @brief Opens one disabled performance counter per CPU for the calling thread.
/// @param cpus Array of CPU identifiers.
/// @param cpuCount Number of CPUs.
/// @param config Hardware event to count.
/// @return File descriptors in the same order as cpus, or NULL on failure.
static int *openPerformanceCounter(const int *cpus, int cpuCount, unsigned long long config) {
    int *fds = calloc(cpuCount, sizeof(int));
    if (!fds) {
        return NULL;
    }

    struct perf_event_attr pe;
    memset(&pe, 0, sizeof(pe));
    pe.type = PERF_TYPE_HARDWARE;
    pe.size = sizeof(pe);
    pe.config = config;
    pe.disabled = 1;
    pe.exclude_kernel = 1;
    pe.exclude_hv = 1;
    pe.inherit = 1;
//    pe.inherit_thread = 1; // Disabled for now as Linux 5.13 is not in widespread use yet
    pe.inherit_stat = 1;
    pe.pinned = 1;

    for (int cpu = 0; cpu < cpuCount; cpu++) {
        fds[cpu] = syscall(SYS_perf_event_open, &pe, 0, cpus[cpu], -1, 0);
        if (fds[cpu] == -1) {
            closePerformanceCounterFDs(fds, cpu);
            return NULL;
        }
    }
    return fds;
}

/// @brief Opens instruction and cycle counters independently so either can be used on its own.
static void CLinuxPerformanceCountersInit() {
    int cpuCount = (int)sysconf(_SC_NPROCESSORS_ONLN);
    if (cpuCount <= 0) {
        return;
    }

    int *cpus = calloc(cpuCount, sizeof(int));
    if (!cpus) {
        perror("Failed to allocate memory for CPUs");
        return;
    }

    int readCPUCount = get_cpu_identifiers(cpus, cpuCount);
    if (cpuCount != readCPUCount) {
        fprintf(stderr, "CLinuxPerformanceCountersInit, internal error in cpuCount %d != readCPUCount %d\n", cpuCount, readCPUCount);
        free(cpus);
        return;
    }

    performanceCountersContext.cpuCount = cpuCount;
    performanceCountersContext.instructionsFDs = openPerformanceCounter(cpus, cpuCount, PERF_COUNT_HW_INSTRUCTIONS);
    performanceCountersContext.cyclesFDs = openPerformanceCounter(cpus, cpuCount, PERF_COUNT_HW_CPU_CYCLES);
    free(cpus);
}

/// @brief Closes the counters and frees their file descriptor arrays.
static void CLinuxPerformanceCountersDeinit() {
    closePerformanceCounterFDs(performanceCountersContext.instructionsFDs, performanceCountersContext.cpuCount);
    closePerformanceCounterFDs(performanceCountersContext.cyclesFDs, performanceCountersContext.cpuCount);
}

/// @brief Reports which counters were opened successfully on every CPU.
/// @return Bitmask of available performance counters.
unsigned int CLinuxPerformanceCountersSupported(void) {
    return (performanceCountersContext.instructionsFDs ? CLinuxPerformanceCounterInstructions : 0)
        | (performanceCountersContext.cyclesFDs ? CLinuxPerformanceCounterCycles : 0);
}

/// @brief Sends an ioctl command to the selected counters on each CPU.
/// @param counters Bitmask of requested counters. Unavailable counters are ignored.
/// @param command PERF_EVENT_IOC_ENABLE, PERF_EVENT_IOC_DISABLE, or PERF_EVENT_IOC_RESET.
static void controlPerformanceCounters(unsigned int counters, unsigned long command) {
    counters &= CLinuxPerformanceCountersSupported();
    for (int cpu = 0; cpu < performanceCountersContext.cpuCount; cpu++) {
        if (counters & CLinuxPerformanceCounterInstructions) {
            ioctl(performanceCountersContext.instructionsFDs[cpu], command, 0);
        }
        if (counters & CLinuxPerformanceCounterCycles) {
            ioctl(performanceCountersContext.cyclesFDs[cpu], command, 0);
        }
    }
}

/// @brief Enables and resets the specified performance counters.
/// @param counters Bitmask of performance counters to enable.
void CLinuxPerformanceCountersEnable(unsigned int counters) {
    controlPerformanceCounters(counters, PERF_EVENT_IOC_ENABLE);
    controlPerformanceCounters(counters, PERF_EVENT_IOC_RESET);
}

/// @brief Disables the specified performance counters.
/// @param counters Bitmask of performance counters to disable.
void CLinuxPerformanceCountersDisable(unsigned int counters) {
    controlPerformanceCounters(counters, PERF_EVENT_IOC_DISABLE);
}

/// @brief Resets the specified performance counters.
/// @param counters Bitmask of performance counters to reset.
void CLinuxPerformanceCountersReset(unsigned int counters) {
    controlPerformanceCounters(counters, PERF_EVENT_IOC_RESET);
}

/// @brief Sums one performance counter across the specified CPUs.
/// @param fds Array of file descriptors for the performance counters.
/// @param cpuCount Number of CPUs (size of the fds array).
/// @param value Receives the sum only if every read succeeds.
/// @return 1 on success, or 0 if any read fails or is incomplete.
static int readPerformanceCounter(const int *fds, int cpuCount, unsigned long long *value) {
    unsigned long long total = 0;
    for (int cpu = 0; cpu < cpuCount; cpu++) {
        unsigned long long readCounter;
        ssize_t bytesRead = read(fds[cpu], &readCounter, sizeof(readCounter));
        if (bytesRead == 0) { // Pinned error state, should reenable the counters for this cpu
            ioctl(fds[cpu], PERF_EVENT_IOC_ENABLE, 0);
            ioctl(fds[cpu], PERF_EVENT_IOC_RESET, 0);
        }
        if (bytesRead != sizeof(readCounter)) {
            return 0;
        }
        total += readCounter;
    }
    *value = total;
    return 1;
}

/// @brief Reads the current values of the specified performance counters.
/// @param counters Bitmask of performance counters to read.
/// @param performanceCounters Only the fields for successfully read counters are updated.
/// @return Bitmask of counters read successfully on every CPU.
unsigned int CLinuxPerformanceCountersCurrent(unsigned int counters, struct performanceCounters *performanceCounters) {
    counters &= CLinuxPerformanceCountersSupported();
    if ((counters & CLinuxPerformanceCounterInstructions)
        && !readPerformanceCounter(performanceCountersContext.instructionsFDs, performanceCountersContext.cpuCount, &performanceCounters->instructions)) {
        counters &= ~CLinuxPerformanceCounterInstructions;
    }
    if ((counters & CLinuxPerformanceCounterCycles)
        && !readPerformanceCounter(performanceCountersContext.cyclesFDs, performanceCountersContext.cpuCount, &performanceCounters->cycles)) {
        counters &= ~CLinuxPerformanceCounterCycles;
    }
    return counters;
}

/// @brief Parses I/O syscall and byte counts.
/// @param s String containing the I/O statistics (e.g., from /proc/self/io).
/// @param ioStats Pointer to the structure to store the parsed I/O statistics.
void CLinuxIOStats(const char *s, struct ioStats *ioStats) {
    sscanf(s, "rchar: %lld\nwchar: %lld\nsyscr: %lld\nsyscw: %lld\nread_bytes: %lld\nwrite_bytes: %lld\n%*s",
           &ioStats->readBytesLogical, &ioStats->writeBytesLogical,
           &ioStats->readSyscalls, &ioStats->writeSyscalls,
           &ioStats->readBytesPhysical, &ioStats->writeBytesPhysical);
    return;
}

/// @brief Parses the thread count and memory usage of a process.
/// @param s String containing the process statistics (e.g., from /proc/self/stat).
/// @param processStats Pointer to the structure to store the process statistics.
void CLinuxProcessStats(const char *s, struct processStats *processStats) {
    long threads;
    long peakMemoryVirtual;
    long peakMemoryResident;

    sscanf(s, "%*d %*s %*c %*d %*d %*d %*d %*d %*u %*lu %*lu %*lu %*lu %*lu %*lu %*ld %*ld %*ld %*ld %ld %*ld %*llu %lu %ld %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*d %*d %*u %*u %*llu %*lu %*ld %*lu %*lu %*lu %*lu %*lu %*lu %*lu %*d",
           &threads, &peakMemoryVirtual, &peakMemoryResident);

    processStats->threads = threads;
    processStats->peakMemoryVirtual = peakMemoryVirtual;
    processStats->peakMemoryResident = peakMemoryResident;
}

/// @brief Reads the calling process's user, system and total CPU time in nanoseconds.
/// getrusage() reports CPU time in microseconds, while /proc/self/stat reports clock ticks.
/// @param cpuTimeStats Receives the CPU times, or zeros if getrusage() fails.
void CLinuxCPUTimeStats(struct cpuTimeStats *cpuTimeStats) {
    struct rusage usage;

    if (getrusage(RUSAGE_SELF, &usage) != 0) {
        cpuTimeStats->cpuUser = 0;
        cpuTimeStats->cpuSystem = 0;
        cpuTimeStats->cpuTotal = 0;
        return;
    }

    long long cpuUser = (long long)usage.ru_utime.tv_sec * 1000000000LL + (long long)usage.ru_utime.tv_usec * 1000LL;
    long long cpuSystem = (long long)usage.ru_stime.tv_sec * 1000000000LL + (long long)usage.ru_stime.tv_usec * 1000LL;

    cpuTimeStats->cpuUser = cpuUser;
    cpuTimeStats->cpuSystem = cpuSystem;
    cpuTimeStats->cpuTotal = cpuUser + cpuSystem;
}

/*
 Actual sample file contents:
 ubuntu@swift:~/package-benchmark-samples$ cat /proc/self/io
 rchar: 5071
 wchar: 0
 syscr: 9
 syscw: 0
 read_bytes: 0
 write_bytes: 0
 cancelled_write_bytes: 0
 ubuntu@swift:~/package-benchmark-samples$ cat /proc/self/stat
 32278 (cat) R 12805 32278 12805 34816 32278 4194304 127 0 0 0 0 0 0 0 20 0 1 0 61793627 6967296 111 18446744073709551615 187651047260160 187651047289984 281474505371040 0 0 0 0 0 0 0 0 0 17 1 0 0 0 0 0 187651047356928 187651047358736 187651659358208 281474505373509 281474505373529 281474505373529 281474505375723 0
 ubuntu@swift:~/package-benchmark-samples$ cat /proc/self/statm
 1701 110 94 8 0 110 0


 Man page documentation:
 -------------------------------------------------------------
 /proc/[pid]/io (since kernel 2.6.20)
 This file contains I/O statistics for the process, for
 example:

 # cat /proc/3828/io
 rchar: 323934931
 wchar: 323929600
 syscr: 632687
 syscw: 632675
 read_bytes: 0
 write_bytes: 323932160
 cancelled_write_bytes: 0

 The fields are as follows:

 rchar: characters read
 The number of bytes which this task has caused to
 be read from storage.  This is simply the sum of
 bytes which this process passed to read(2) and
 similar system calls.  It includes things such as
 terminal I/O and is unaffected by whether or not
 actual physical disk I/O was required (the read
 might have been satisfied from pagecache).

 wchar: characters written
 The number of bytes which this task has caused, or
 shall cause to be written to disk.  Similar caveats
 apply here as with rchar.

 syscr: read syscalls
 Attempt to count the number of read I/O operations—
 that is, system calls such as read(2) and pread(2).

 syscw: write syscalls
 Attempt to count the number of write I/O
 operations—that is, system calls such as write(2)
 and pwrite(2).

 read_bytes: bytes read
 Attempt to count the number of bytes which this
 process really did cause to be fetched from the
 storage layer.  This is accurate for block-backed
 filesystems.

 write_bytes: bytes written
 Attempt to count the number of bytes which this
 process caused to be sent to the storage layer.

 cancelled_write_bytes:
 The big inaccuracy here is truncate.  If a process
 writes 1 MB to a file and then deletes the file, it
 will in fact perform no writeout.  But it will have
 been accounted as having caused 1 MB of write.  In
 other words: this field represents the number of
 bytes which this process caused to not happen, by
 truncating pagecache.  A task can cause "negative"
 I/O too.  If this task truncates some dirty
 pagecache, some I/O which another task has been
 accounted for (in its write_bytes) will not be
 happening.

 Note: In the current implementation, things are a bit racy
 on 32-bit systems: if process A reads process B's
 /proc/[pid]/io while process B is updating one of these
 64-bit counters, process A could see an intermediate
 result.

 Permission to access this file is governed by a ptrace
 access mode PTRACE_MODE_READ_FSCREDS check; see ptrace(2).


 -------------------------------------------------------------


 /proc/[pid]/stat
 Status information about the process.  This is used by
 ps(1).  It is defined in the kernel source file
 fs/proc/array.c.

 The fields, in order, with their proper scanf(3) format
 specifiers, are listed below.  Whether or not certain of
 these fields display valid information is governed by a
 ptrace access mode PTRACE_MODE_READ_FSCREDS |
 PTRACE_MODE_NOAUDIT check (refer to ptrace(2)).  If the
 check denies access, then the field value is displayed as
 0.  The affected fields are indicated with the marking
 [PT].

 (1) pid  %d
 The process ID.

 (2) comm  %s
 The filename of the executable, in parentheses.
 Strings longer than TASK_COMM_LEN (16) characters
 (including the terminating null byte) are silently
 truncated.  This is visible whether or not the
 executable is swapped out.

 (3) state  %c
 One of the following characters, indicating process
 state:

 R  Running

 S  Sleeping in an interruptible wait

 D  Waiting in uninterruptible disk sleep

 Z  Zombie

 T  Stopped (on a signal) or (before Linux 2.6.33)
 trace stopped

 t  Tracing stop (Linux 2.6.33 onward)

 W  Paging (only before Linux 2.6.0)

 X  Dead (from Linux 2.6.0 onward)

 x  Dead (Linux 2.6.33 to 3.13 only)

 K  Wakekill (Linux 2.6.33 to 3.13 only)

 W  Waking (Linux 2.6.33 to 3.13 only)

 P  Parked (Linux 3.9 to 3.13 only)

 (4) ppid  %d
 The PID of the parent of this process.

 (5) pgrp  %d
 The process group ID of the process.

 (6) session  %d
 The session ID of the process.

 (7) tty_nr  %d
 The controlling terminal of the process.  (The
 minor device number is contained in the combination
 of bits 31 to 20 and 7 to 0; the major device
 number is in bits 15 to 8.)

 (8) tpgid  %d
 The ID of the foreground process group of the
 controlling terminal of the process.

 (9) flags  %u
 The kernel flags word of the process.  For bit
 meanings, see the PF_* defines in the Linux kernel
 source file include/linux/sched.h.  Details depend
 on the kernel version.

 The format for this field was %lu before Linux 2.6.

 (10) minflt  %lu
 The number of minor faults the process has made
 which have not required loading a memory page from
 disk.

 (11) cminflt  %lu
 The number of minor faults that the process's
 waited-for children have made.

 (12) majflt  %lu
 The number of major faults the process has made
 which have required loading a memory page from
 disk.

 (13) cmajflt  %lu
 The number of major faults that the process's
 waited-for children have made.

 (14) utime  %lu
 Amount of time that this process has been scheduled
 in user mode, measured in clock ticks (divide by
 sysconf(_SC_CLK_TCK)).  This includes guest time,
 guest_time (time spent running a virtual CPU, see
 below), so that applications that are not aware of
 the guest time field do not lose that time from
 their calculations.

 (15) stime  %lu
 Amount of time that this process has been scheduled
 in kernel mode, measured in clock ticks (divide by
 sysconf(_SC_CLK_TCK)).

 (16) cutime  %ld
 Amount of time that this process's waited-for
 children have been scheduled in user mode, measured
 in clock ticks (divide by sysconf(_SC_CLK_TCK)).
 (See also times(2).)  This includes guest time,
 cguest_time (time spent running a virtual CPU, see
 below).

 (17) cstime  %ld
 Amount of time that this process's waited-for
 children have been scheduled in kernel mode,
 measured in clock ticks (divide by
 sysconf(_SC_CLK_TCK)).

 (18) priority  %ld
 (Explanation for Linux 2.6) For processes running a
 real-time scheduling policy (policy below; see
 sched_setscheduler(2)), this is the negated
 scheduling priority, minus one; that is, a number
 in the range -2 to -100, corresponding to real-time
 priorities 1 to 99.  For processes running under a
 non-real-time scheduling policy, this is the raw
 nice value (setpriority(2)) as represented in the
 kernel.  The kernel stores nice values as numbers
 in the range 0 (high) to 39 (low), corresponding to
 the user-visible nice range of -20 to 19.

 Before Linux 2.6, this was a scaled value based on
 the scheduler weighting given to this process.

 (19) nice  %ld
 The nice value (see setpriority(2)), a value in the
 range 19 (low priority) to -20 (high priority).

 (20) num_threads  %ld
 Number of threads in this process (since Linux
 2.6).  Before kernel 2.6, this field was hard coded
 to 0 as a placeholder for an earlier removed field.

 (21) itrealvalue  %ld
 The time in jiffies before the next SIGALRM is sent
 to the process due to an interval timer.  Since
 kernel 2.6.17, this field is no longer maintained,
 and is hard coded as 0.

 (22) starttime  %llu
 The time the process started after system boot.  In
 kernels before Linux 2.6, this value was expressed
 in jiffies.  Since Linux 2.6, the value is
 expressed in clock ticks (divide by
 sysconf(_SC_CLK_TCK)).

 The format for this field was %lu before Linux 2.6.

 (23) vsize  %lu
 Virtual memory size in bytes.

 (24) rss  %ld
 Resident Set Size: number of pages the process has
 in real memory.  This is just the pages which count
 toward text, data, or stack space.  This does not
 include pages which have not been demand-loaded in,
 or which are swapped out.  This value is
 inaccurate; see /proc/[pid]/statm below.

 (25) rsslim  %lu
 Current soft limit in bytes on the rss of the
 process; see the description of RLIMIT_RSS in
 getrlimit(2).

 (26) startcode  %lu  [PT]
 The address above which program text can run.

 (27) endcode  %lu  [PT]
 The address below which program text can run.

 (28) startstack  %lu  [PT]
 The address of the start (i.e., bottom) of the
 stack.

 (29) kstkesp  %lu  [PT]
 The current value of ESP (stack pointer), as found
 in the kernel stack page for the process.

 (30) kstkeip  %lu  [PT]
 The current EIP (instruction pointer).

 (31) signal  %lu
 The bitmap of pending signals, displayed as a
 decimal number.  Obsolete, because it does not
 provide information on real-time signals; use
 /proc/[pid]/status instead.

 (32) blocked  %lu
 The bitmap of blocked signals, displayed as a
 decimal number.  Obsolete, because it does not
 provide information on real-time signals; use
 /proc/[pid]/status instead.

 (33) sigignore  %lu
 The bitmap of ignored signals, displayed as a
 decimal number.  Obsolete, because it does not
 provide information on real-time signals; use
 /proc/[pid]/status instead.

 (34) sigcatch  %lu
 The bitmap of caught signals, displayed as a
 decimal number.  Obsolete, because it does not
 provide information on real-time signals; use
 /proc/[pid]/status instead.

 (35) wchan  %lu  [PT]
 This is the "channel" in which the process is
 waiting.  It is the address of a location in the
 kernel where the process is sleeping.  The
 corresponding symbolic name can be found in
 /proc/[pid]/wchan.

 (36) nswap  %lu
 Number of pages swapped (not maintained).

 (37) cnswap  %lu
 Cumulative nswap for child processes (not
 maintained).

 (38) exit_signal  %d  (since Linux 2.1.22)
 Signal to be sent to parent when we die.

 (39) processor  %d  (since Linux 2.2.8)
 CPU number last executed on.

 (40) rt_priority  %u  (since Linux 2.5.19)
 Real-time scheduling priority, a number in the
 range 1 to 99 for processes scheduled under a real-
 time policy, or 0, for non-real-time processes (see
 sched_setscheduler(2)).

 (41) policy  %u  (since Linux 2.5.19)
 Scheduling policy (see sched_setscheduler(2)).
 Decode using the SCHED_* constants in
 linux/sched.h.

 The format for this field was %lu before Linux
 2.6.22.

 (42) delayacct_blkio_ticks  %llu  (since Linux 2.6.18)
 Aggregated block I/O delays, measured in clock
 ticks (centiseconds).

 (43) guest_time  %lu  (since Linux 2.6.24)
 Guest time of the process (time spent running a
 virtual CPU for a guest operating system), measured
 in clock ticks (divide by sysconf(_SC_CLK_TCK)).

 (44) cguest_time  %ld  (since Linux 2.6.24)
 Guest time of the process's children, measured in
 clock ticks (divide by sysconf(_SC_CLK_TCK)).

 (45) start_data  %lu  (since Linux 3.3)  [PT]
 Address above which program initialized and
 uninitialized (BSS) data are placed.

 (46) end_data  %lu  (since Linux 3.3)  [PT]
 Address below which program initialized and
 uninitialized (BSS) data are placed.

 (47) start_brk  %lu  (since Linux 3.3)  [PT]
 Address above which program heap can be expanded
 with brk(2).

 (48) arg_start  %lu  (since Linux 3.5)  [PT]
 Address above which program command-line arguments
 (argv) are placed.

 (49) arg_end  %lu  (since Linux 3.5)  [PT]
 Address below program command-line arguments (argv)
 are placed.

 (50) env_start  %lu  (since Linux 3.5)  [PT]
 Address above which program environment is placed.

 (51) env_end  %lu  (since Linux 3.5)  [PT]
 Address below which program environment is placed.

 (52) exit_code  %d  (since Linux 3.5)  [PT]
 The thread's exit status in the form reported by
 waitpid(2).



 */
