# Getting Started

Before creating your own benchmarks, you must install the required prerequisites and add a dependency on Benchmark to your package.

## Overview

There are three steps that needs to be performed to get up and running with your own benchmarks:

* Install prerequisite dependencies if needed (only on Swift 6.2 and earlier, where the malloc-statistics backend is `jemalloc`; on Swift 6.3+ the default backend is the `malloc-interposer` package and there is nothing to install)
* Add a dependency on Benchmark to your `Package.swift` file
* Add one or more benchmark executable targets to the top level `Benchmarks/` directory for auto discovery

After having done those, running your benchmarks are as simple as running `swift package benchmark`.

### Installing Prerequisites and Platform Support

Benchmark supports the three most recent Swift minor releases (currently 6.2, 6.3 and 6.4) and the three most recent Apple platform releases (currently macOS 15 and iOS 18 or later). It runs on most Linux distributions supported by those toolchains.

On Swift 6.3+ Benchmark by default depends on and uses a custom malloc interposer (the [malloc-interposer](https://github.com/ordo-one/malloc-interposer) package) to capture memory allocation statistics. This is controlled via a Swift Package Manager trait named `MallocInterposer`, which is **enabled by default** and requires no system installation — it is fetched as a package dependency.

On Linux with Swift 6.3, Benchmark also uses a Swift runtime interposer for ARC statistics to work around a runtime hook crash. Swift 6.4 and newer use the native runtime hooks and do not depend on or preload the runtime interposer.

On Swift 6.2 and 5.x toolchains the backend is instead the [jemalloc](https://jemalloc.net) memory allocation library, controlled via a trait named `Jemalloc` (also enabled by default).

On Swift 6.2 toolchains the Benchmark package requires you to install jemalloc on any machine used for benchmarking if you want malloc statistics (see below). On Swift 6.3+ no installation is needed.

#### Disabling the malloc backend

For platforms where the malloc backend isn't available or wanted (e.g. musl/static SDK builds, sanitizer builds, or Xcode profiling), disable the relevant default trait by passing `--disable-default-traits` to the Swift build, test, or package command. This drops the `MallocInterposer` trait on Swift 6.3+ and the `Jemalloc` trait on Swift 6.2:

```bash
swift build --disable-default-traits
swift test --disable-default-traits
swift package --disable-default-traits benchmark
```

If you depend on `benchmark` in your own package and want to disable the malloc backend, you can opt out of the default traits in your `Package.swift`:

```swift
.package(url: "https://github.com/ordo-one/benchmark.git", from: "...", traits: [])
```

On Swift 6.3+ you can equivalently set the `BENCHMARK_DISABLE_MALLOC_INTERPOSER` environment variable (the older `BENCHMARK_DISABLE_JEMALLOC` is still honored as an alias).

#### Disabling jemalloc (Swift 6.2)

When using a Swift 6.2 toolchain (which uses the `Package@swift-6.2.swift` manifest), jemalloc can be disabled via the `BENCHMARK_DISABLE_JEMALLOC` environment variable:

```bash
BENCHMARK_DISABLE_JEMALLOC=true swift package benchmark
```

If you want to avoid adding the `jemalloc` dependency to your main project while still getting malloc statistics when benchmarking, the recommended approach is to embed a separate Swift project in a subdirectory that uses your project, then the dependency on `jemalloc` is contained to that subproject only.

> The `jemalloc` installation steps below are only required on Swift 6.2 and earlier. On Swift 6.3+ the default `malloc-interposer` backend needs no system installation.

#### Installing `jemalloc` on macOS

```
brew install jemalloc
````

#### Installing `jemalloc` on Ubuntu

```
sudo apt-get install -y libjemalloc-dev
```

#### Installing `jemalloc` on Amazon Linux 2 
For Amazon Linux 2 users have reported that the following works:

Docker file configuration
```dockerfile
RUN sudo yum -y install bzip2 make
RUN curl https://github.com/jemalloc/jemalloc/releases/download/5.3.0/jemalloc-5.3.0.tar.bz2 -L -o jemalloc-5.3.0.tar.bz2
RUN tar -xf jemalloc-5.3.0.tar.bz2
RUN cd jemalloc-5.3.0 && ./configure && make && sudo make install
```

`make install` installs the libraries in `/usr/local/lib`, which the plugin can’t find, so you also have to do:

```
$ sudo ldconfig /usr/local/lib
```

Alternatively:
```
echo /usr/local/lib > /etc/ld.so.conf.d/local_lib.conf && ldconfig
```

### Choosing where to put your benchmarks

We recommend keeping benchmarks in a package of their own, in a `Benchmarks` directory with a separate `Package.swift`. Benchmark and any other dependencies that only your benchmarks need then stay out of your main package, and out of the packages that depend on it.

```
MyPackage
├── Package.swift
├── Sources
│   └── MyLibrary
└── Benchmarks
    ├── Package.swift
    └── Benchmarks
        └── MyBenchmark
            └── MyBenchmark.swift
```

The benchmark package depends on both your main package and Benchmark:

```swift
// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Benchmarks",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(path: "../"),
        .package(url: "https://github.com/ordo-one/benchmark", .upToNextMajor(from: "1.0.0")),
    ],
    targets: [
        .executableTarget(
            name: "MyBenchmark",
            dependencies: [
                .product(name: "Benchmark", package: "benchmark"),
                .product(name: "MyLibrary", package: "MyPackage"),
            ],
            path: "Benchmarks/MyBenchmark",
            plugins: [
                .plugin(name: "BenchmarkPlugin", package: "benchmark")
            ]
        )
    ]
)
```

Your main package must declare `MyLibrary` as a library product, and `MyPackage` is the name of the directory that contains it. Run the commands in this documentation from the `Benchmarks` directory, or pass `--package-path` to run them from the root of your main package:

```bash
swift package --package-path Benchmarks benchmark
```

You can also add the benchmark targets to your main `Package.swift`. This is simpler to set up, but makes Benchmark a dependency of your main package.

```
MyPackage
├── Package.swift
├── Sources
│   └── MyLibrary
└── Benchmarks
    └── MyBenchmark
        └── MyBenchmark.swift
```

With either structure, each benchmark target needs a directory of its own *directly* inside a directory named `Benchmarks`. The plugin skips other targets without a message, so if a benchmark is missing from `swift package benchmark list`, check the `path` of its target:

| Target path | Found |
| --- | --- |
| `Benchmarks/MyBenchmark` | Yes |
| `Benchmarks` | No |
| `Benchmarks/Group/MyBenchmark` | No |

### Adding dependencies

To add the dependency on Benchmark, add a dependency to the package that contains your benchmarks:

```swift
.package(url: "https://github.com/ordo-one/benchmark", .upToNextMajor(from: "1.0.0")),
```

### Add benchmark exectuable targets using `benchmark init`
The absolutely easiest way to add new benchmark executable targets to your project is by using:
```bash
swift package --allow-writing-to-package-directory benchmark init MyNewBenchmarkTarget
```

This will perform the following steps for you:

* Create a `Benchmarks/MyNewBenchmarkTarget` directory
* Create a `Benchmarks/MyNewBenchmarkTarget/MyNewBenchmarkTarget.swift` benchmark target with the required boilerplate
* Add a new executable target for the benchmark to the end of your `Package.swift` file

The `init` command validates that the name you specify isn't used by any existing target and will not overwrite any existing file with that name in the Benchmarks/ location. 

Don't name a benchmark target `benchmark`, in any capitalization: it clashes with the `Benchmark` library and can fail to link on macOS.

After you've created the new target, you can directly run it with e.g.:
```bash
swift package benchmark --target MyNewBenchmarkTarget
```

### Add benchmark exectuable targets manually
Optionally if you don't want the plugin to modify your project for you, you can do those steps manually.

First create an executable target in `Package.swift` for each benchmark suite you want to measure.

The source for each benchmark target *must reside in its own directory, directly inside a directory named `Benchmarks`*, in the root of the package that contains your benchmarks. See <doc:GettingStarted#Choosing-where-to-put-your-benchmarks> for examples.

The benchmark plugin uses this directory combined with the executable target information to automatically discover and run your benchmarks.

For each executable target, include dependencies on both `Benchmark` (supporting framework) and `BenchmarkPlugin` (boilerplate generator) from `benchmark`.

The following example shows an benchmark suite named `My-Benchmark` with the required dependency on `Benchmark` and the source files for the benchmark that reside in the directory `Benchmarks/My-Benchmark`:

```
.executableTarget(
    name: "My-Benchmark",
    dependencies: [
        .product(name: "Benchmark", package: "benchmark"),
        .product(name: "BenchmarkPlugin", package: "benchmark"),
    ],
    path: "Benchmarks/My-Benchmark"
),
```

### Run benchmark plugin in release mode
If you find that the runtime for e.g. baseline processing is long, it's recommended to try running the benchmark
plugin in release mode configuration, e.g.

```
swift package -c release benchmark baseline read myBaseLine
```

### Dedicated GitHub runner instances

For reproducible and good comparable results, it is *highly* recommended to set up a private GitHub runner that is completely dedicated for performance benchmark runs, as the standard GitHub CI runners are deployed on a shared infrastructure the deviations between runs can be significant and difficult to assess.

### Sample Project

There's a [sample project](https://github.com/ordo-one/package-benchmark-samples) showing usage of the basic API which can be a good starting point if you want to look at how a project can be setup.
