# Constant Inlining Benchmarks

Companion repository with standalone benchmarks, raw results, and JIT disassembly for the five `mulwide` constant-handling variants (`32×32 → 64`-bit unsigned wide multiplication):

- [`0-hardcoded/`](./0-hardcoded/README.md) — `0xffff` written inline inside `mulwide`
- [`1-file-scoped/`](./1-file-scoped/README.md) — `const LOW_16 = 0xffff` at the top of `mulwide.mjs`
- [`2-imported-esm/`](./2-imported-esm/README.md) — `import { LOW_16 } from './low_16.mjs'` (ESM live binding)
- [`3-imported-cjs/`](./3-imported-cjs/README.md) — `const { LOW_16 } = require('./low_16.cjs')` (CommonJS)
- [`4-aliased-esm/`](./4-aliased-esm/README.md) — `import { LOW_16 as _LOW_16 } ...; const LOW_16 = _LOW_16;`

Every `benchmark.*` file is intentionally duplicated inside its variant directory so nothing shared can affect JIT inlining. All runs produce the identical checksum **`f04cd0ad`**.

## Summary — `linux-x64` (`best` ns/iter)

Hardware: `Intel(R) Core(TM) i5-8350U CPU @ 1.70GHz`, `Linux 7.4.0-6-cachyos`, clock locked to `1000 MHz` and pinned to core `2`.

| Runtime | `0-hardcoded` | `1-file-scoped` | `2-imported-esm` | `3-imported-cjs` | `4-aliased-esm` |
| :--- | ---: | ---: | ---: | ---: | ---: |
| Node.js `18.20.8` | `13.14 ns` | `13.13 ns` | **`30.30 ns`** (`2.31×`) | `11.41 ns` | `13.14 ns` |
| Node.js `24.24.0` | `12.11 ns` | `12.12 ns` | **`22.07 ns`** (`1.82×`) | `11.86 ns` | `12.12 ns` |
| Node.js `26.15.1` | `12.11 ns` | `12.11 ns` | **`22.21 ns`** (`1.83×`) | `11.85 ns` | `12.11 ns` |
| V8 `16.2.97` (`jsvu`)* | `37.05 ns` | `36.55 ns` | `38.85 ns` (`1.06×`) | — | `37.48 ns` |
| Bun `1.3.14` | `59.44 ns` | `59.14 ns` | `59.12 ns` (`1.00×`) | `56.90 ns` | `59.02 ns` |
| Bun `1.4.5` | `13.12 ns` | `13.11 ns` | `13.11 ns` (`1.00×`) | `13.12 ns` | `13.12 ns` |
| Bun `1.5.0` | `12.62 ns` | `12.35 ns` | `12.39 ns` (`1.00×`) | `13.12 ns` | `13.12 ns` |
| SpiderMonkey `161.0.1` (default) | `56.69 ns` | `68.87 ns` | `65.69 ns` | — | `68.77 ns` |
| SpiderMonkey `161.0.1` (`--small-function-length=300`) | `37.33 ns` | **`48.84 ns`** (`1.31×`) | **`48.87 ns`** (`1.31×`) | — | **`48.72 ns`** (`1.31×`) |
| SpiderMonkey `162.0` (default) | `55.52 ns` | `58.37 ns` | `58.87 ns` | — | `58.42 ns` |
| SpiderMonkey `162.0` (`--small-function-length=300`) | `37.33 ns` | `37.41 ns` (`1.00×`) | `37.19 ns` (`1.00×`) | — | `38.45 ns` (`1.03×`) |

## Summary — `darwin-arm64` (`best` ns/iter)

Hardware: `Apple M1 Pro`, `macOS 26.7.3`, AC power (unpinned — compare ratios rather than absolute times across machines).

| Runtime | `0-hardcoded` | `1-file-scoped` | `2-imported-esm` | `3-imported-cjs` | `4-aliased-esm` |
| :--- | ---: | ---: | ---: | ---: | ---: |
| Node.js `24.22.3` | `1.45 ns` | `1.44 ns` | **`2.63 ns`** (`1.83×`) | `1.44 ns` | `1.44 ns` |
| Bun `1.3.14` | `5.00 ns` | `5.00 ns` | `5.00 ns` (`1.00×`) | `4.49 ns` | `5.00 ns` |

## Notes

- **Missing cells (`—`):** Standalone `v8` and `spidermonkey` shells do not implement CommonJS `require()`, so `3-imported-cjs` only runs in Node.js and Bun.
- **\*V8 `16.2.97` (`jsvu`):** Enables **Turbolev** by default, which ran ~2.7× slower across *all* four ESM variants on this kernel (`36.6–38.9 ns` locked, `15.1–16.2 ns` unlocked) and masked the import cliff. Passing `--no-turbolev` (classic TurboFan) restores the same ~1.8× cliff (`5.82 ns` on `1-`/`4-` vs `10.33 ns` on `2-` unlocked). `jsvu`'s release `v8` build is also compiled without `--print-opt-code`.
- **SpiderMonkey `161.0.1` → `162.0`:** Mozilla [Bug 2091780](https://bugzilla.mozilla.org/show_bug.cgi?id=2091780) (landed in `162`) fixed immutable module `const` and `const` import baking in Warp, dropping `1-`, `2-`, and `4-` from `~48.8 ns` (`1.31×`) down to `~37.3–38.5 ns` (`1.00–1.03×`, matching `0-hardcoded`). Default flags do not inline `mulwide` because its SpiderMonkey bytecode exceeds `smallFunctionMaxBytecodeLength = 140`.
- **SpiderMonkey disassembly:** Release `jsvu` builds omit `IONFLAGS` / `dis()`; prebuilt debug shells are available via `fuzzfetch --target js --debug`.

## Reproducing

Run [`./run.sh`](./run.sh) from the repository root. It detects your OS and architecture, writes results to `<variant>/results/<os>-<arch>/` and disassembly to `<variant>/disasm/<os>-<arch>/`, and skips any runtime version that isn't installed:

```bash
./run.sh --dry-run            # check detected platform & runtimes
./run.sh                      # run everything available
./run.sh --only=node,bun      # subset of: node, bun, sm, v8, disasm
```

Optional environment overrides: `NODE_VERSIONS`, `BUN_VERSIONS`, `SM_VERSIONS`, and `CPU_NOTE` (for example, `CPU_NOTE="AC power, unpinned"`).

## License

See [LICENSE](./LICENSE).
