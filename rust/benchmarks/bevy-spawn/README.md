# Headless Bevy spawn-burst benchmark

From the repository root, build with Rust 1.95 or newer:

```sh
cargo build --release --locked --manifest-path rust/benchmarks/bevy-spawn/Cargo.toml
bench=rust/benchmarks/bevy-spawn/target/release/ironlion-bevy-spawn
for repeat in 1 2 3 4 5; do
  for workers in 1 4; do
    "$bench" "$workers" 131072 || exit 1
  done
done
```

The arguments are the number of Bevy compute-pool workers and the number of
entities per burst. This standalone crate uses Bevy ECS and Tasks 0.20.1, with no
window, rendering, or GPU. The core crate does not depend on Bevy.

Each process warms up with one burst of the same size, despawns the warm-up
entities, then starts the measured burst with a fresh generator. Bevy spawns the
entities in one batch. In the same burst a system queries the new entities with
`par_iter_mut`, using 256-entity task chunks in parallel mode. Each entity gets
one UUID from the same public `Generator::mint` resource. The non-spatial layout
is 48-bit Unix milliseconds, a 66-bit numeric tenant (always `7`), and an 8-bit
counter. The counter can issue 256 IDs per logical millisecond; its width is
small enough to expose logical-time borrowing under burst load. No random field
or OS entropy draw is part of this workload.

- **Throughput:** entities divided by elapsed time for ECS spawning, scheduled
  minting, and capture of per-entity samples. Pool startup, warm-up, decoding,
  uniqueness checks, and reporting are outside the timed interval.
- **Contention proxy:** nearest-rank p50/p95/p99 elapsed time around each public
  `mint` call. It includes work inside `mint`, scheduler/preemption effects and
  timer overhead; it is not direct mutex-wait time. Per-call timing, wall-clock
  sampling, and thread tagging also add overhead to burst throughput.
- **Timestamp lead:** nearest-rank p95 and maximum of `max(0, decoded Unix ms −
  wall-clock Unix ms sampled just after mint returns)`, across all measured IDs.
  This is lead at return, not when the generator sampled the clock internally.
- **Correctness:** after timing, verify the exact entity count, successful and
  unique UUID assignment, and that the UUIDs decode to the supplied tenant. All
  findings are per burst and per generator; runs are not checked against one
  another for uniqueness. No speed, latency, or lead threshold is enforced.

## Measured results

December 5, 2026 (AEST), Apple M4 Max (12 performance + 4 efficiency cores),
macOS 27.0.1 (26A434), `aarch64-apple-darwin`, `rustc 1.95.0` (`59807616e`),
Cargo 1.95.0 (`f2d3ce0bd`), default optimized release profile. Ten separate
processes, alternating 1 and 4 configured workers. Each measured burst verified
131,072 unique IDs (1,310,720 checked across the ten bursts). With one configured
worker Bevy's query runs on the calling thread; with four, the calling thread
also participated, so all five runs observed five minting threads.

| Run | Pool workers | Minting threads | Burst (ms) | IDs/s | Mint p50 (ns) | Mint p95 (ns) | Mint p99 (ns) | Lead p95 (ms) | Lead max (ms) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 1 | 26.978 | 4,858,402 | 166 | 167 | 250 | 462 | 486 |
| 1 | 4 | 5 | 43.517 | 3,011,961 | 291 | 8,084 | 14,709 | 445 | 469 |
| 2 | 1 | 1 | 24.673 | 5,312,357 | 125 | 167 | 167 | 464 | 487 |
| 2 | 4 | 5 | 47.999 | 2,730,724 | 250 | 8,833 | 17,250 | 441 | 464 |
| 3 | 1 | 1 | 26.553 | 4,936,256 | 166 | 167 | 209 | 462 | 485 |
| 3 | 4 | 5 | 47.965 | 2,732,640 | 250 | 8,791 | 16,375 | 441 | 464 |
| 4 | 1 | 1 | 24.629 | 5,321,793 | 125 | 167 | 208 | 464 | 488 |
| 4 | 4 | 5 | 49.885 | 2,627,474 | 250 | 9,084 | 17,625 | 440 | 463 |
| 5 | 1 | 1 | 24.797 | 5,285,765 | 125 | 167 | 208 | 464 | 488 |
| 5 | 4 | 5 | 49.520 | 2,646,876 | 291 | 8,875 | 16,416 | 440 | 462 |
| Median | 1 | 1 | 24.797 | 5,285,765 | 125 | 167 | 208 | 464 | 487 |
| Median | 4 | 5 | 47.999 | 2,730,724 | 250 | 8,833 | 16,416 | 441 | 464 |

On this workload, the four-worker pool delivered 52% of the single-worker
throughput, and median run p95 mint latency was about 53× higher. That is
consistent with contention at the shared generator, but the run does not
separate mutex wait from other costs. The slower burst also gives wall time more
time to catch up; maximum lead fell from 488 ms to 469 ms across runs. These are
observations for this format and host, not a frame budget or a performance promise.

To check behavior without benchmarking, run:

```sh
cargo test --release --locked --manifest-path rust/benchmarks/bevy-spawn/Cargo.toml
```
