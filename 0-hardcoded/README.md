# `0-hardcoded`

Hardcodes `0xffff` directly inside `mulwide`.

## Run

```bash
node benchmark.mjs
bun benchmark.mjs
spidermonkey-162.0 --module benchmark.mjs   # or with --small-function-length=300
v8 --module benchmark.mjs
```

Or regenerate everything from the repo root with `../run.sh`.

## Results — `linux-x64` (`1000 MHz`, core `2`, `Checksum: f04cd0ad`)

| Runtime | Best | Median |
| :--- | ---: | ---: |
| [Node.js `18.20.8`](./results/linux-x64/node-18.20.8.txt) | `13.14 ns (76.13 M iter/s)` | `13.31 ns (75.10 M iter/s)` |
| [Node.js `24.24.0`](./results/linux-x64/node-24.24.0.txt) | `12.11 ns (82.54 M iter/s)` | `12.40 ns (80.65 M iter/s)` |
| [Node.js `26.15.1`](./results/linux-x64/node-26.15.1.txt) | `12.11 ns (82.57 M iter/s)` | `12.26 ns (81.59 M iter/s)` |
| [V8 `16.2.97` (`jsvu`*)](./results/linux-x64/v8-16.2.97.txt) | `37.05 ns (26.99 M iter/s)` | `38.88 ns (25.72 M iter/s)` |
| [Bun `1.3.14`](./results/linux-x64/bun-1.3.14.txt) | `59.44 ns (16.82 M iter/s)` | `60.48 ns (16.53 M iter/s)` |
| [Bun `1.4.5`](./results/linux-x64/bun-1.4.5.txt) | `13.12 ns (76.22 M iter/s)` | `13.43 ns (74.48 M iter/s)` |
| [Bun `1.5.0`](./results/linux-x64/bun-1.5.0.txt) | `12.62 ns (79.22 M iter/s)` | `12.87 ns (77.70 M iter/s)` |
| [SpiderMonkey `161.0.1` (default)](./results/linux-x64/spidermonkey-161.0.1.txt) | `56.69 ns (17.64 M iter/s)` | `57.56 ns (17.37 M iter/s)` |
| [SpiderMonkey `161.0.1` (`--small-function-length=300`)](./results/linux-x64/spidermonkey-161.0.1.txt) | `37.33 ns (26.79 M iter/s)` | `39.06 ns (25.60 M iter/s)` |
| [SpiderMonkey `162.0` (default)](./results/linux-x64/spidermonkey-162.0.txt) | `55.52 ns (18.01 M iter/s)` | `56.93 ns (17.57 M iter/s)` |
| [SpiderMonkey `162.0` (`--small-function-length=300`)](./results/linux-x64/spidermonkey-162.0.txt) | `37.33 ns (26.79 M iter/s)` | `39.35 ns (25.41 M iter/s)` |

## Results — `darwin-arm64` (Apple M1 Pro, unpinned, `Checksum: f04cd0ad`)

| Runtime | Best | Median |
| :--- | ---: | ---: |
| [Node.js `24.22.3`](./results/darwin-arm64/node-24.22.3.txt) | `1.45 ns (691.60 M iter/s)` | `1.45 ns (690.63 M iter/s)` |
| [Bun `1.3.14`](./results/darwin-arm64/bun-1.3.14.txt) | `5.00 ns (200.17 M iter/s)` | `5.06 ns (197.62 M iter/s)` |

## Disassembly

### `linux-x64`
- [bun-1.3.14-ftl.txt](./disasm/linux-x64/bun-1.3.14-ftl.txt) — `runRound` bytecode `112` (x86-64 asm), `mulwide` bytecode `225` (asm span `671` B)
- [bun-1.4.5-ftl.txt](./disasm/linux-x64/bun-1.4.5-ftl.txt) — `mulwide` bytecode `235`, `runRound` bytecode `112` (DFG/B3/Air IR only, no asm)
- [bun-1.5.0-ftl.txt](./disasm/linux-x64/bun-1.5.0-ftl.txt) — `mulwide` bytecode `235`, `runRound` bytecode `112` (DFG/B3/Air IR only, no asm)
- [node-18.20.8-mulwide.txt](./disasm/linux-x64/node-18.20.8-mulwide.txt) — `524` bytes
- [node-18.20.8-runround.txt](./disasm/linux-x64/node-18.20.8-runround.txt) — `1068` bytes
- [node-24.24.0-mulwide.txt](./disasm/linux-x64/node-24.24.0-mulwide.txt) — `480` bytes
- [node-24.24.0-runround.txt](./disasm/linux-x64/node-24.24.0-runround.txt) — `1060` bytes
- [node-26.15.1-mulwide.txt](./disasm/linux-x64/node-26.15.1-mulwide.txt) — `480` bytes
- [node-26.15.1-runround.txt](./disasm/linux-x64/node-26.15.1-runround.txt) — `1056` bytes

### `darwin-arm64`
- [node-24.22.3-mulwide.txt](./disasm/darwin-arm64/node-24.22.3-mulwide.txt) — `396` bytes
- [node-24.22.3-runround.txt](./disasm/darwin-arm64/node-24.22.3-runround.txt) — `928` bytes

<sub>*`jsvu`'s standalone V8 `16.2.97` build enables Turbolev by default (slower overall on this kernel, masking the import cliff; `--no-turbolev` reproduces the same ~1.8× cliff) and is compiled without `--print-opt-code`.</sub>
