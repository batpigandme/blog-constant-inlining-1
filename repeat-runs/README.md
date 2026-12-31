# `repeat-runs`

> Every benchmark again, five separate processes each, to show how much a result moves from one process to the next.

The files in each variant's `results/` come from one process per engine. Here, each engine and variant ran in five, on macOS arm64, 30 December 2026. Within a cell, the five differ by at most `0.06 ns`, except on Bun `1.4.5` and `1.5.0`, where a process now and then runs about 2.4× slower.

## What was run

[`repeat.mjs`](./repeat.mjs) runs the unchanged `benchmark.*` files: five passes over all 54 cells, one process at a time, in a shuffled order within each pass. It checks every engine's version first, and every checksum.

- **Machine:** Apple M1 Pro, macOS 26.7.3, AC power, unpinned, with other programs open.
- **Engines:** the same versions as `run.sh`, plus V8 `16.2.97` with `--no-turbolev`.

## What the results show

Median of the five processes' `Best`, in ns per iteration:

| Runtime | `0-hardcoded` | `1-file-scoped` | `2-imported-esm` | `3-imported-cjs` | `4-aliased-esm` |
| :--- | ---: | ---: | ---: | ---: | ---: |
| Node.js `18.20.8` | `1.63` | `1.63` | **`3.10`** (`1.90×`) | `1.63` | `1.63` |
| Node.js `24.24.0` | `1.44` | `1.44` | **`2.63`** (`1.83×`) | `1.45` | `1.45` |
| Node.js `26.15.1` | `1.57` | `1.57` | **`2.71`** (`1.73×`) | `1.57` | `1.57` |
| V8 `16.2.97` | `3.28` | `3.28` | `3.30` (`1.01×`) | — | `3.28` |
| V8 `16.2.97` (`--no-turbolev`) | `1.55` | `1.55` | **`2.79`** (`1.80×`) | — | `1.55` |
| Bun `1.3.14` | `5.00` | `5.00` | `5.00` | `4.49` | `5.00` |
| Bun `1.4.5` | `1.84` | `1.84` | `1.84` | `1.84` | `1.84` |
| Bun `1.5.0` | `1.84` | `1.84` | `1.84` | `1.84` | `1.84` |
| SpiderMonkey `161.0.1` (default) | `7.17` | `8.99` | `8.90` | — | `8.99` |
| SpiderMonkey `161.0.1` (`--small-function-length=300`) | `3.43` | **`4.62`** (`1.35×`) | **`4.63`** (`1.35×`) | — | **`4.62`** (`1.35×`) |
| SpiderMonkey `162.0` (default) | `7.17` | `7.18` | `7.18` | — | `7.15` |
| SpiderMonkey `162.0` (`--small-function-length=300`) | `3.41` | `3.42` | `3.42` | — | `3.43` |

Ratios use the same baselines as the [top-level README](../README.md): `1-file-scoped`, or `0-hardcoded` for SpiderMonkey.

**Bun `1.4.5` and `1.5.0` have a slower state.** Two of their 50 processes were slow: `4.42 ns` on `1.4.5` (`2-imported-esm`) and `4.30 ns` on `1.5.0` (`1-file-scoped`). The other 48 took `1.84 ns`.

**The Bun disassembly was taken in slow runs.** Each file in `disasm/darwin-arm64/` for those two versions ends with that run's own timing, and all ten are between `3.95` and `4.42 ns`. So the code they show may not be the code behind the `1.84 ns` results. This folder doesn't show why.

## Files

| File | What it is |
| --- | --- |
| [`2026-12-30-macos-arm64-repeat-runs.results.txt`](./2026-12-30-macos-arm64-repeat-runs.results.txt) | Every process's `Best`, with the median, minimum, and maximum for each cell. |
| [`repeat.mjs`](./repeat.mjs) | The script. It needs the same engines as `run.sh`, resolving Node.js via `fnm`, `nvm`, or `PATH`. |

To run it again, from the repository root:

```bash
node repeat-runs/repeat.mjs 5 > repeat-runs/YYYY-MM-DD-HOST-repeat-runs.results.txt
```
