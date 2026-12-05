# Scope Rust v1 minting to one shared generator

Rust v1 targets one shared generator per process rather than coordinating independent generators. This covers the initial ECS use case without requiring node assignments or a coordination service. A process restart or a second process starts a separate minting sequence; cross-generator and restart-safe uniqueness are deferred design topics, not v1 guarantees.

Automatic minting requires a counter and guarantees unique IDs and strictly increasing `(timestamp, counter)` pairs within the generator, not strict UUID order across all layouts. An application field before the counter can change UUID order within a millisecond. Counterless formats remain usable for explicit encoding and decoding.

The Bevy-oriented generator borrows logical time rather than waiting for wall time when its counter fills, and keeps its logical timestamp from going backward if the wall clock retreats. The decoded timestamp can lead wall time; it is not an authoritative event timestamp. If logical time exceeds the format's range, return an error rather than wrap. A wall-time-constrained minting strategy is out of scope for v1.

Expose single-ID minting first. Use a representative Bevy spawn burst to measure throughput, contention, and how far the encoded timestamp leads wall time before committing to a public batch interface or an allocation-free guarantee.
