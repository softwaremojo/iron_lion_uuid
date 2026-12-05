# Share the format contract, not the runtime

Rust v1 accepts the versioned format JSON as its only format input, whether authored directly or exported from Ruby. This lets a Rust application deploy without Ruby while keeping one cross-back-end contract instead of a second DSL. The caller supplies application values, including numeric model IDs; Rust does not reproduce Ruby's application-specific lookup and resolver behavior.
