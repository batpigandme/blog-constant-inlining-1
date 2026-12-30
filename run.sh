#!/usr/bin/env bash
set -euo pipefail

# Regenerates benchmark results and JIT disassembly for the current platform
# under <variant>/results/<os>-<arch>/ and <variant>/disasm/<os>-<arch>/.
#
# Usage:
#   ./run.sh                         # run everything available
#   ./run.sh --only=node,bun         # subset of: node, bun, sm, v8, disasm
#   ./run.sh --dry-run               # print detected platform & versions only
#
# Optional environment overrides:
#   NODE_VERSIONS="18.20.8 24.24.0 26.15.1"
#   BUN_VERSIONS="1.3.14 1.4.5 1.5.0"
#   SM_VERSIONS="161.0.1 162.0"
#   CPU_NOTE="unpinned"              # appended in parentheses to the CPU header line

NODE_VERSIONS="${NODE_VERSIONS:-18.20.8 24.24.0 26.15.1}"
BUN_VERSIONS="${BUN_VERSIONS:-1.3.14 1.4.5 1.5.0}"
SM_VERSIONS="${SM_VERSIONS:-161.0.1 162.0}"
CPU_NOTE="${CPU_NOTE:-}"

VARIANTS=(
	"0-hardcoded:benchmark.mjs:esm"
	"1-file-scoped:benchmark.mjs:esm"
	"2-imported-esm:benchmark.mjs:esm"
	"3-imported-cjs:benchmark.cjs:cjs"
	"4-aliased-esm:benchmark.mjs:esm"
)

ONLY="node,bun,sm,v8,disasm"
DRY_RUN=0

for arg in "$@"; do
	case "$arg" in
		--only=*) ONLY="${arg#--only=}" ;;
		--dry-run) DRY_RUN=1 ;;
		-h|--help)
			sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*)
			echo "Unknown option: $arg" >&2
			exit 2
			;;
	esac
done

want() {
	[[ ",$ONLY," == *",$1,"* ]]
}

# --- Detect platform metadata ---
DATE="$(date +%Y-%m-%d)"
UNAME_S="$(uname -s)"
RAW_ARCH="$(uname -m)"

case "$UNAME_S" in
	Linux)
		OS_ID="linux"
		OS_PRETTY="$(uname -sr)"
		CPU_MODEL="$(lscpu 2>/dev/null | awk -F: '/^Model name:/ {sub(/^[ \t]+/, "", $2); print $2; exit}')"
		CPU_MODEL="${CPU_MODEL:-unknown}"
		;;
	Darwin)
		OS_ID="darwin"
		OS_PRETTY="macOS $(sw_vers -productVersion)"
		CPU_MODEL="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo unknown)"
		CPU_NOTE="${CPU_NOTE:-unpinned}"
		;;
	*)
		echo "Unsupported OS: $UNAME_S" >&2
		exit 1
		;;
esac

case "$RAW_ARCH" in
	x86_64|amd64) ARCH_ID="x64" ;;
	arm64|aarch64) ARCH_ID="arm64" ;;
	*) ARCH_ID="$RAW_ARCH" ;;
esac

PLATFORM="${OS_ID}-${ARCH_ID}"
if [[ -n "$CPU_NOTE" ]]; then
	CPU_HEADER="${CPU_MODEL} (${CPU_NOTE})"
else
	CPU_HEADER="${CPU_MODEL}"
fi

write_header() {
	local runtime="$1"
	local cmd="$2"
	printf '# Runtime: %s\n' "$runtime"
	printf '# Date:    %s\n' "$DATE"
	printf '# OS:      %s\n' "$OS_PRETTY"
	printf '# Arch:    %s\n' "$RAW_ARCH"
	printf '# CPU:     %s\n' "$CPU_HEADER"
	printf '# Command: %s\n\n' "$cmd"
}

# Strip bun x install/download chatter while keeping benchmark and JIT dump output.
trim_bun_output() {
	grep -vE '^(Resolving dependencies|Resolved, downloaded and extracted|Saved lockfile|[[:space:]]*(🔍|🚚|⚙️|🔒))' || true
}

# Resolve a Node.js version command prefix into NODE_CMD array, or return 1.
resolve_node() {
	local ver="$1"
	NODE_CMD=()
	if command -v fnm >/dev/null 2>&1 && fnm list 2>/dev/null | grep -F "v${ver}" >/dev/null; then
		NODE_CMD=(fnm exec "--using=v${ver}" node)
		return 0
	fi
	if [[ -s "${NVM_DIR:-$HOME/.nvm}/nvm.sh" ]]; then
		local nvm_node="${NVM_DIR:-$HOME/.nvm}/versions/node/v${ver}/bin/node"
		if [[ -x "$nvm_node" ]]; then
			NODE_CMD=("$nvm_node")
			return 0
		fi
	fi
	if command -v node >/dev/null 2>&1; then
		local cur
		cur="$(node -v)"
		if [[ "$cur" == "v${ver}" ]]; then
			NODE_CMD=(node)
			return 0
		fi
	fi
	return 1
}

# Resolve a Bun version command prefix into BUN_CMD array, or return 1.
resolve_bun() {
	local ver="$1"
	BUN_CMD=()
	if ! command -v bun >/dev/null 2>&1; then
		return 1
	fi
	local cur
	cur="$(bun --version)"
	if [[ "$cur" == "$ver" ]]; then
		BUN_CMD=(bun)
	else
		BUN_CMD=(bun x "bun@${ver}")
	fi
	return 0
}

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

echo "Platform: ${PLATFORM}"
echo "OS:       ${OS_PRETTY}"
echo "Arch:     ${RAW_ARCH}"
echo "CPU:      ${CPU_HEADER}"
echo "Only:     ${ONLY}"
echo

if (( DRY_RUN )); then
	for ver in $NODE_VERSIONS; do
		if resolve_node "$ver"; then
			echo "[node] v${ver}: ${NODE_CMD[*]}"
		else
			echo "[node] v${ver}: MISSING (install via fnm/nvm)"
		fi
	done
	for ver in $BUN_VERSIONS; do
		if resolve_bun "$ver"; then
			echo "[bun]  ${ver}: ${BUN_CMD[*]}"
		else
			echo "[bun]  ${ver}: MISSING (install bun)"
		fi
	done
	for ver in $SM_VERSIONS; do
		if [[ -x "$HOME/.jsvu/bin/spidermonkey-${ver}" ]]; then
			echo "[sm]   ${ver}: $HOME/.jsvu/bin/spidermonkey-${ver}"
		else
			echo "[sm]   ${ver}: MISSING (jsvu spidermonkey@${ver})"
		fi
	done
	if [[ -x "$HOME/.jsvu/bin/v8" ]]; then
		v8_ver="$("$HOME/.jsvu/bin/v8" -e 'print(version())' 2>/dev/null)"
		echo "[v8]   ${v8_ver}: $HOME/.jsvu/bin/v8"
	else
		echo "[v8]   MISSING (jsvu --engines=v8)"
	fi
	exit 0
fi

# --- Pre-warm bun x versions so install chatter doesn't pollute timings ---
if (want bun || want disasm) && command -v bun >/dev/null 2>&1; then
	for ver in $BUN_VERSIONS; do
		if resolve_bun "$ver" && [[ "${BUN_CMD[0]}" == "bun" && "${#BUN_CMD[@]}" -gt 1 ]]; then
			"${BUN_CMD[@]}" --version >/dev/null 2>&1 || true
		fi
	done
fi

# --- Node.js benchmarks + disassembly ---
if want node || want disasm; then
	for ver in $NODE_VERSIONS; do
		if ! resolve_node "$ver"; then
			echo "[skip] Node.js v${ver} not installed (try: fnm install ${ver})" >&2
			continue
		fi
		v8_ver="$("${NODE_CMD[@]}" -p 'process.versions.v8')"
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry _ <<< "$spec"
			if want node; then
				out_file="${vdir}/results/${PLATFORM}/node-${ver}.txt"
				mkdir -p "$(dirname "$out_file")"
				{
					write_header "Node.js v${ver} (V8 ${v8_ver})" "node ${entry}"
					"${NODE_CMD[@]}" "${vdir}/${entry}"
				} > "$out_file"
				echo "[ok] ${out_file}"
			fi
			if want disasm; then
				for fn in mulwide runRound; do
					fn_lower="$(printf '%s' "$fn" | tr 'A-Z' 'a-z')"
					out_file="${vdir}/disasm/${PLATFORM}/node-${ver}-${fn_lower}.txt"
					mkdir -p "$(dirname "$out_file")"
					{
						write_header "Node.js v${ver} (V8 ${v8_ver}, TurboFan)" "node --print-opt-code --print-opt-code-filter=${fn} ${entry}"
						"${NODE_CMD[@]}" --print-opt-code --print-opt-code-filter="$fn" "${vdir}/${entry}"
					} > "$out_file"
					echo "[ok] ${out_file}"
				done
			fi
		done
	done
fi

# --- Standalone V8 (jsvu, ESM only) benchmarks + disassembly ---
if want v8 || want disasm; then
	V8_BIN="$HOME/.jsvu/bin/v8"
	if [[ -x "$V8_BIN" ]]; then
		v8_ver="$("$V8_BIN" -e 'print(version())' 2>/dev/null)"
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry kind <<< "$spec"
			[[ "$kind" == "esm" ]] || continue
			if want v8; then
				out_file="${vdir}/results/${PLATFORM}/v8-${v8_ver}.txt"
				mkdir -p "$(dirname "$out_file")"
				{
					write_header "V8 ${v8_ver} (jsvu d8)" "v8 --module ${entry}"
					"$V8_BIN" --module "${vdir}/${entry}"
				} > "$out_file"
				echo "[ok] ${out_file}"
			fi
			if want disasm; then
				if "$V8_BIN" --print-opt-code -e '' >/dev/null 2>&1; then
					for fn in mulwide runRound; do
						fn_lower="$(printf '%s' "$fn" | tr 'A-Z' 'a-z')"
						out_file="${vdir}/disasm/${PLATFORM}/v8-${v8_ver}-${fn_lower}.txt"
						mkdir -p "$(dirname "$out_file")"
						{
							write_header "V8 ${v8_ver} (jsvu d8, TurboFan)" "v8 --print-opt-code --print-opt-code-filter=${fn} --module ${entry}"
							"$V8_BIN" --print-opt-code --print-opt-code-filter="$fn" --module "${vdir}/${entry}"
						} > "$out_file"
						echo "[ok] ${out_file}"
					done
				elif [[ "$vdir" == "0-hardcoded" ]]; then
					echo "[skip] jsvu v8 ${v8_ver} was built without --print-opt-code support" >&2
				fi
			fi
		done
	else
		echo "[skip] jsvu v8 not found (try: jsvu --engines=v8)" >&2
	fi
fi

# --- Bun (JSC) benchmarks + FTL disassembly ---
if want bun || want disasm; then
	for ver in $BUN_VERSIONS; do
		if ! resolve_bun "$ver"; then
			echo "[skip] Bun ${ver} not available (install Bun)" >&2
			continue
		fi
		cmd_disp="${BUN_CMD[*]}"
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry _ <<< "$spec"
			if want bun; then
				out_file="${vdir}/results/${PLATFORM}/bun-${ver}.txt"
				mkdir -p "$(dirname "$out_file")"
				{
					write_header "Bun ${ver}" "${cmd_disp} ${entry}"
					"${BUN_CMD[@]}" "${vdir}/${entry}" 2>&1 | trim_bun_output
				} > "$out_file"
				echo "[ok] ${out_file}"
			fi
			if want disasm; then
				out_file="${vdir}/disasm/${PLATFORM}/bun-${ver}-ftl.txt"
				mkdir -p "$(dirname "$out_file")"
				{
					write_header "Bun ${ver} (JavaScriptCore FTL)" "BUN_JSC_dumpFTLDisassembly=true ${cmd_disp} ${entry}"
					BUN_JSC_dumpFTLDisassembly=true "${BUN_CMD[@]}" "${vdir}/${entry}" 2>&1 | trim_bun_output
				} > "$out_file"
				echo "[ok] ${out_file}"
			fi
		done
	done
fi

# --- SpiderMonkey (jsvu, ESM only) benchmarks ---
if want sm; then
	for ver in $SM_VERSIONS; do
		sm_bin="$HOME/.jsvu/bin/spidermonkey-${ver}"
		if [[ ! -x "$sm_bin" ]]; then
			echo "[skip] SpiderMonkey ${ver} not found (try: jsvu spidermonkey@${ver})" >&2
			continue
		fi
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry kind <<< "$spec"
			[[ "$kind" == "esm" ]] || continue
			out_file="${vdir}/results/${PLATFORM}/spidermonkey-${ver}.txt"
			mkdir -p "$(dirname "$out_file")"
			{
				write_header "SpiderMonkey ${ver} (jsvu)" "spidermonkey-${ver} --module ${entry}"
				printf '# --- Default flags (mulwide not inlined into runRound) ---\n\n'
				"$sm_bin" --module "${vdir}/${entry}"
				printf '\n# --- With --small-function-length=300 (mulwide inlined into runRound) ---\n'
				printf '# Command: spidermonkey-%s --small-function-length=300 --module %s\n\n' "$ver" "$entry"
				"$sm_bin" --small-function-length=300 --module "${vdir}/${entry}"
			} > "$out_file"
			echo "[ok] ${out_file}"
		done
	done
fi
