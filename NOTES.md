# OpenFeature Swift SDK 0.7.1 migration notes

These notes record the measurements for the move from OpenFeature Swift SDK 0.3.1 to 0.7.1.

## Environment

- Host: Apple M4 Max, macOS, `swift test` in debug mode.
- Toolchain: Apple Swift 6.4.4.
- The measurements use mock native clients. They do not include network or disk time.

## STALE-then-READY startup

Test: `StaleThenReadyTests` in `Tests/DatadogOpenFeatureProviderTests/StaleThenReadyTests.swift`.

The mock `FlagsClientProtocol` does these steps:

1. It sets the native state to `.stale` at once, in `setEvaluationContext`.
2. It serves cached assignments while it is stale.
3. After 200 ms, it installs fresh assignments, sets `.ready`, and calls the completion.

The test calls `OpenFeatureAPI.setProviderAndWait` and measures from that call. It runs 10 times.

| Measurement | p50 | max |
|---|---|---|
| Time to STALE (`api.observe()` delivers `.stale`) | 0.175 ms | 1.010 ms |
| Time to READY (`setProviderAndWait` returns) | 212.288 ms | 214.291 ms |
| Native `.ready` to `initialize()` resolved | 0.118 ms | 0.239 ms |

The test verifies these results:

- The OpenFeature status is `.stale` before the fetch completes.
- Evaluations while stale return cached values, or the default with `FLAG_NOT_FOUND`.
- `initialize()` resolves only after the native client sends `.ready`.
- After READY, evaluations return the fresh assignments.

On 0.3.1, this startup is not possible. OpenFeature 0.3.1 sets the status from the result of `initialize()`. Until `initialize()` returns, the status is `.notReady`, and the client returns defaults with `PROVIDER_NOT_READY`.

## Evaluation benchmark

Test: `EvaluationBenchmarkTests`. It runs 1,000 mixed evaluations (bool, string, int, double, object) through `OpenFeatureClient` after 200 warm-up evaluations. Each evaluation is timed separately.

| OpenFeature | Run | p50 | p95 | max |
|---|---|---|---|---|
| 0.3.1 (`develop`) | 1 | 2.50 µs | 3.83 µs | 10.67 µs |
| 0.3.1 (`develop`) | 2 | 2.71 µs | 4.17 µs | 4.54 µs |
| 0.3.1 (`develop`) | 3 | 2.67 µs | 4.00 µs | 4.21 µs |
| 0.7.1 | 1 | 2.67 µs | 3.96 µs | 20.00 µs |
| 0.7.1 | 2 | 2.67 µs | 3.88 µs | 5.83 µs |
| 0.7.1 | 3 | 2.21 µs | 3.25 µs | 4.83 µs |

The difference is in the run-to-run noise. The move to 0.7.1 has no measurable evaluation cost. The single max values of 10–20 µs are scheduler noise.

## Open question

Should the first `setEvaluationContext` completion fire at STALE or after the fetch?

- **After the fetch (current behavior).** `initialize()` resolves at READY. `setProviderAndWait` waits for fresh assignments, as before. Apps that want early values listen for `.stale` with `observe()`, or use `setProvider` without waiting. The provider status is already `.stale` early, and 0.7.1 does not gate evaluations on the status.
- **At STALE.** `setProviderAndWait` returns about 0.2 ms after the call instead of after the network fetch. The provider then sends `.ready` later as an event. This makes the early values the default for apps that wait, but `setProviderAndWait` no longer means "fresh assignments are installed".

The provider follows the native completion. A change needs a decision in the native DatadogFlags API first.
