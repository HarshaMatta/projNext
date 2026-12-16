# Synthetic repository benchmark

Run from the repository root using macOS and Xcode’s Swift toolchain. The executable creates and removes its own temporary SQLite workspace. The fixture contains no account, vault, provider, or device data. It never contacts a backend.

```sh
swift build -c release --package-path tools/benchmarks/next_repository
/usr/bin/time -l tools/benchmarks/next_repository/.build/release/Benchmark 300 150 7
/usr/bin/time -l tools/benchmarks/next_repository/.build/release/Benchmark 1000 500 7
/usr/bin/time -l tools/benchmarks/next_repository/.build/release/Benchmark 5000 5000 7
```

The arguments are task count, session count, and repetitions. Use the same values in each comparison. At least five times the repetitions plus ten tasks, and four times the repetitions in sessions, are required. Larger baselines can take several minutes. The 95th percentile uses nearest rank and equals the largest observation with fewer than 20 samples. Use 20 or more repetitions for a more informative tail. The program prints a deterministic SHA-256 over sorted entity payloads, ordered logical pending requests, and cursor state. It also prints a separate digest over exact queued request bytes and sorted snapshot coverage. Compare both hashes as well as timing.

To compare revisions without altering either checkout, extract each revision's NextStorage package from git and build with separate paths. Replace the two revisions if comparing a different change.

```sh
scratch=$(mktemp -d /private/tmp/next-repository-bench.XXXXXXXX)
for revision in 10ace10 5a0e0ca
do
  mkdir "$scratch/$revision"
  git archive --format=tar -o "$scratch/$revision/source.tar" "$revision" Next/NextStorage
  tar -xf "$scratch/$revision/source.tar" -C "$scratch/$revision"
  NEXT_BENCH_STORAGE="$scratch/$revision/Next/NextStorage" swift build \
    -c release --package-path tools/benchmarks/next_repository \
    --build-path "$scratch/$revision/build"
  /usr/bin/time -l "$scratch/$revision/build/release/Benchmark" 300 150 7
done
```

For Debug, use `-c debug` and run the executable under `debug`. Record the commit, Swift version, Mac model, sample count and configuration. Measure builds separately. Use a quiet machine for latency comparisons. If the sandbox blocks `time -l`, run the same commands with access to system resource counters.

The timings cover repository reopen and workspace snapshot, task and session staging, sync processing, workspace and project projections, production search matching, and the native planning solver. Reopen samples are existing SQLite stores with the OS file cache in its normal state. Project and search timings start from an existing snapshot. These timings precede SwiftUI layout and do not include process launch, display rendering, or network round trips. The sync case applies ten synthetic confirmed records per page. `time -l` reports whole-process peak RSS and footprint, including fixture construction and teardown, as context for repeated operations.
