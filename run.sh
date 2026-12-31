#!/usr/bin/env bash
set -euo pipefail

# Regenerates benchmark results and JIT disassembly for the current platform
# under <variant>/results/<os>-<arch>/ and <variant>/disasm/<os>-<arch>/.
#
# Usage:
#   ./run.sh                         # run everything available
#   ./run.sh --strict                # fail before running if any requested version is missing/mismatched
#   ./run.sh --only=node,bun         # subset of: node, bun, sm, v8, disasm
#   ./run.sh --dry-run               # print detected platform & versions only
#
# Optional environment overrides:
#   NODE_VERSIONS="18.20.8 24.24.0 26.15.1"
#   BUN_VERSIONS="1.3.14 1.4.5 1.5.0"
#   SM_VERSIONS="161.0.1 162.0"
#   V8_VERSION="16.2.97"
#   CPU_NOTE="unpinned"              # appended in parentheses to the CPU header line

NODE_VERSIONS="${NODE_VERSIONS-18.20.8 24.24.0 26.15.1}"
BUN_VERSIONS="${BUN_VERSIONS-1.3.14 1.4.5 1.5.0}"
SM_VERSIONS="${SM_VERSIONS-161.0.1 162.0}"
V8_VERSION="${V8_VERSION-16.2.97}"
CPU_NOTE="${CPU_NOTE-}"
EXPECTED_CHECKSUM="f04cd0ad"

VARIANTS=(
	"0-hardcoded:benchmark.mjs:esm"
	"1-file-scoped:benchmark.mjs:esm"
	"2-imported-esm:benchmark.mjs:esm"
	"3-imported-cjs:benchmark.cjs:cjs"
	"4-aliased-esm:benchmark.mjs:esm"
)

ONLY="node,bun,sm,v8,disasm"
DRY_RUN=0
STRICT=0
ISSUES=()
CURRENT_TMP=""

cleanup_tmp() {
	if [[ -n "$CURRENT_TMP" && -f "$CURRENT_TMP" ]]; then
		rm -f "$CURRENT_TMP"
	fi
	CURRENT_TMP=""
}
trap cleanup_tmp EXIT

for arg in "$@"; do
	case "$arg" in
		--only=*) ONLY="${arg#--only=}" ;;
		--dry-run) DRY_RUN=1 ;;
		--strict) STRICT=1 ;;
		-h|--help)
			sed -n '4,18p' "$0" | sed 's/^# \{0,1\}//'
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

begin_out() {
	local out_file="$1"
	mkdir -p "$(dirname "$out_file")"
	CURRENT_TMP="$(mktemp "${out_file}.XXXXXX")"
}

verify_checksum() {
	local file="$1"
	local expected_count="$2"
	local label="$3"
	awk -v want_chk="$EXPECTED_CHECKSUM" -v want_n="$expected_count" '
		/^Checksum:[[:space:]]+/ {
			n++
			if ($2 != want_chk) {
				bad = $2
			}
		}
		END {
			if (bad != "") {
				exit 2
			}
			if (n != want_n) {
				exit 3
			}
		}
	' "$file" || {
		local rc=$?
		echo "[error] ${label}: checksum check failed (expected ${expected_count}x '${EXPECTED_CHECKSUM}', status ${rc})" >&2
		cleanup_tmp
		exit 1
	}
}

commit_out() {
	local out_file="$1"
	mv -f "$CURRENT_TMP" "$out_file"
	CURRENT_TMP=""
	echo "[ok] ${out_file}"
}

# Strip bun x install/download chatter while keeping benchmark and JIT dump output.
trim_bun_output() {
	grep -vE '^(Resolving dependencies|Resolved, downloaded and extracted|Saved lockfile|[[:space:]]*(🔍|🚚|⚙️|🔒))' || true
}

# Resolve a Node.js version command prefix into NODE_CMD array, or return 1.
resolve_node() {
	local ver="$1"
	NODE_CMD=()
	if command -v fnm >/dev/null 2>&1 && fnm list 2>/dev/null | awk -v target="v${ver}" '{for (i = 1; i <= NF; i++) if ($i == target) found = 1} END {exit !found}'; then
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

# Resolve a Bun version command prefix into BUN_CMD array and actual version into BUN_ACTUAL.
# Return codes: 0 = exact match, 1 = bun missing, 2 = bun x failed or version mismatch.
resolve_bun() {
	local ver="$1"
	BUN_CMD=()
	BUN_ACTUAL=""
	if ! command -v bun >/dev/null 2>&1; then
		return 1
	fi
	local cur
	cur="$(bun --version)"
	if [[ "$cur" == "$ver" ]]; then
		BUN_CMD=(bun)
		BUN_ACTUAL="$cur"
		return 0
	fi
	BUN_CMD=(bun x "bun@${ver}")
	BUN_ACTUAL="$("${BUN_CMD[@]}" --version 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)"
	if [[ "$BUN_ACTUAL" == "$ver" ]]; then
		return 0
	fi
	return 2
}

# Resolve standalone V8 (jsvu) binary into V8_BIN and its version into V8_ACTUAL.
resolve_v8() {
	V8_BIN=""
	V8_ACTUAL=""
	if [[ -x "$HOME/.jsvu/bin/v8-${V8_VERSION}" ]]; then
		V8_BIN="$HOME/.jsvu/bin/v8-${V8_VERSION}"
	elif [[ -x "$HOME/.jsvu/bin/v8" ]]; then
		V8_BIN="$HOME/.jsvu/bin/v8"
	else
		return 1
	fi
	V8_ACTUAL="$("$V8_BIN" -e 'print(version())' 2>/dev/null || echo unknown)"
	return 0
}

# Check all requested runtimes (filtered by ONLY) before running anything.
preflight() {
	local verbose="$1"
	local rc
	ISSUES=()

	if want node || want disasm; then
		for ver in $NODE_VERSIONS; do
			if resolve_node "$ver"; then
				if (( verbose )); then echo "[node] v${ver}: ${NODE_CMD[*]}"; fi
			else
				if (( verbose )); then echo "[node] v${ver}: MISSING (fnm install ${ver} / nvm install ${ver})"; fi
				ISSUES+=("Node.js v${ver} missing (try: fnm install ${ver})")
			fi
		done
	fi

	if want bun || want disasm; then
		for ver in $BUN_VERSIONS; do
			rc=0
			resolve_bun "$ver" || rc=$?
			if (( rc == 0 )); then
				if (( verbose )); then
					if [[ "${#BUN_CMD[@]}" -gt 1 ]]; then
						echo "[bun]  ${ver}: ${BUN_CMD[*]} (verified ${BUN_ACTUAL})"
					else
						echo "[bun]  ${ver}: ${BUN_CMD[*]}"
					fi
				fi
			elif (( rc == 1 )); then
				if (( verbose )); then echo "[bun]  ${ver}: MISSING (install bun)"; fi
				ISSUES+=("Bun ${ver} missing (install Bun)")
			else
				if (( verbose )); then echo "[bun]  ${ver}: MISMATCH/FAILED (${BUN_CMD[*]} reported '${BUN_ACTUAL:-nothing}')"; fi
				ISSUES+=("Bun ${ver} unavailable via bun x (reported '${BUN_ACTUAL:-nothing}')")
			fi
		done
	fi

	if want sm; then
		for ver in $SM_VERSIONS; do
			if [[ -x "$HOME/.jsvu/bin/spidermonkey-${ver}" ]]; then
				if (( verbose )); then echo "[sm]   ${ver}: $HOME/.jsvu/bin/spidermonkey-${ver}"; fi
			else
				if (( verbose )); then echo "[sm]   ${ver}: MISSING (jsvu spidermonkey@${ver})"; fi
				ISSUES+=("SpiderMonkey ${ver} missing (try: jsvu spidermonkey@${ver})")
			fi
		done
	fi

	if want v8 || want disasm; then
		if [[ -z "$V8_VERSION" ]]; then
			:
		elif resolve_v8; then
			if [[ "$V8_ACTUAL" == "$V8_VERSION" ]]; then
				if (( verbose )); then echo "[v8]   ${V8_ACTUAL}: ${V8_BIN}"; fi
			else
				if (( verbose )); then echo "[v8]   ${V8_ACTUAL}: ${V8_BIN} (WARNING: expected ${V8_VERSION}; run: jsvu v8@${V8_VERSION})"; fi
				ISSUES+=("V8 version mismatch: found ${V8_ACTUAL}, expected ${V8_VERSION}")
			fi
		else
			if (( verbose )); then echo "[v8]   ${V8_VERSION}: MISSING (jsvu v8@${V8_VERSION})"; fi
			ISSUES+=("V8 ${V8_VERSION} missing (try: jsvu v8@${V8_VERSION})")
		fi
	fi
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
	preflight 1
	if (( STRICT && ${#ISSUES[@]} > 0 )); then
		echo >&2
		echo "Strict check failed (${#ISSUES[@]} issue(s))." >&2
		exit 1
	fi
	exit 0
fi

# Always preflight before running anything under --strict (and pre-warm bun x regardless).
if (( STRICT )); then
	preflight 0
	if (( ${#ISSUES[@]} > 0 )); then
		echo "Strict preflight failed (${#ISSUES[@]} issue(s)):" >&2
		for issue in "${ISSUES[@]}"; do
			echo "  - ${issue}" >&2
		done
		exit 1
	fi
fi

# Reset non-strict issue tracking for the actual run loop.
ISSUES=()

# --- Node.js benchmarks + disassembly ---
if want node || want disasm; then
	for ver in $NODE_VERSIONS; do
		if ! resolve_node "$ver"; then
			echo "[skip] Node.js v${ver} not installed (try: fnm install ${ver})" >&2
			ISSUES+=("Node.js v${ver} missing (try: fnm install ${ver})")
			continue
		fi
		v8_ver="$("${NODE_CMD[@]}" -p 'process.versions.v8')"
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry _ <<< "$spec"
			if want node; then
				out_file="${vdir}/results/${PLATFORM}/node-${ver}.txt"
				begin_out "$out_file"
				{
					write_header "Node.js v${ver} (V8 ${v8_ver})" "node ${entry}"
					"${NODE_CMD[@]}" "${vdir}/${entry}"
				} > "$CURRENT_TMP"
				verify_checksum "$CURRENT_TMP" 1 "$out_file"
				commit_out "$out_file"
			fi
			if want disasm; then
				for fn in mulwide runRound; do
					fn_lower="$(printf '%s' "$fn" | tr '[:upper:]' '[:lower:]')"
					out_file="${vdir}/disasm/${PLATFORM}/node-${ver}-${fn_lower}.txt"
					begin_out "$out_file"
					{
						write_header "Node.js v${ver} (V8 ${v8_ver}, TurboFan)" "node --print-opt-code --print-opt-code-filter=${fn} ${entry}"
						"${NODE_CMD[@]}" --print-opt-code --print-opt-code-filter="$fn" "${vdir}/${entry}"
					} > "$CURRENT_TMP"
					verify_checksum "$CURRENT_TMP" 1 "$out_file"
					commit_out "$out_file"
				done
			fi
		done
	done
fi

# --- Standalone V8 (jsvu, ESM only) benchmarks + disassembly ---
if (want v8 || want disasm) && [[ -n "$V8_VERSION" ]]; then
	if resolve_v8; then
		v8_ver="$V8_ACTUAL"
		if [[ "$v8_ver" != "$V8_VERSION" ]]; then
			echo "[warn] jsvu v8 is ${v8_ver}, expected ${V8_VERSION} (try: jsvu v8@${V8_VERSION})" >&2
			ISSUES+=("V8 version mismatch: found ${v8_ver}, expected ${V8_VERSION}")
		fi
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry kind <<< "$spec"
			[[ "$kind" == "esm" ]] || continue
			if want v8; then
				out_file="${vdir}/results/${PLATFORM}/v8-${v8_ver}.txt"
				begin_out "$out_file"
				{
					write_header "V8 ${v8_ver} (jsvu d8)" "v8 --module ${entry}"
					"$V8_BIN" --module "${vdir}/${entry}"
				} > "$CURRENT_TMP"
				verify_checksum "$CURRENT_TMP" 1 "$out_file"
				commit_out "$out_file"
			fi
			if want disasm; then
				if "$V8_BIN" --print-opt-code -e '' >/dev/null 2>&1; then
					for fn in mulwide runRound; do
						fn_lower="$(printf '%s' "$fn" | tr '[:upper:]' '[:lower:]')"
						out_file="${vdir}/disasm/${PLATFORM}/v8-${v8_ver}-${fn_lower}.txt"
						begin_out "$out_file"
						{
							write_header "V8 ${v8_ver} (jsvu d8, TurboFan)" "v8 --print-opt-code --print-opt-code-filter=${fn} --module ${entry}"
							"$V8_BIN" --print-opt-code --print-opt-code-filter="$fn" --module "${vdir}/${entry}"
						} > "$CURRENT_TMP"
						verify_checksum "$CURRENT_TMP" 1 "$out_file"
						commit_out "$out_file"
					done
				elif [[ "$vdir" == "0-hardcoded" ]]; then
					echo "[skip] jsvu v8 ${v8_ver} was built without --print-opt-code support" >&2
				fi
			fi
		done
	else
		echo "[skip] jsvu v8 ${V8_VERSION} not found (try: jsvu v8@${V8_VERSION})" >&2
		ISSUES+=("V8 ${V8_VERSION} missing (try: jsvu v8@${V8_VERSION})")
	fi
fi

# --- Bun (JSC) benchmarks + FTL disassembly ---
if want bun || want disasm; then
	for ver in $BUN_VERSIONS; do
		if ! resolve_bun "$ver"; then
			echo "[skip] Bun ${ver} unavailable (reported '${BUN_ACTUAL:-nothing}')" >&2
			ISSUES+=("Bun ${ver} unavailable (reported '${BUN_ACTUAL:-nothing}')")
			continue
		fi
		cmd_disp="${BUN_CMD[*]}"
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry _ <<< "$spec"
			if want bun; then
				out_file="${vdir}/results/${PLATFORM}/bun-${ver}.txt"
				begin_out "$out_file"
				{
					write_header "Bun ${ver}" "${cmd_disp} ${entry}"
					"${BUN_CMD[@]}" "${vdir}/${entry}" 2>&1 | trim_bun_output
				} > "$CURRENT_TMP"
				verify_checksum "$CURRENT_TMP" 1 "$out_file"
				commit_out "$out_file"
			fi
			if want disasm; then
				out_file="${vdir}/disasm/${PLATFORM}/bun-${ver}-ftl.txt"
				begin_out "$out_file"
				{
					write_header "Bun ${ver} (JavaScriptCore FTL, non-concurrent)" "BUN_JSC_useConcurrentJIT=false BUN_JSC_dumpFTLDisassembly=true ${cmd_disp} ${entry}"
					BUN_JSC_useConcurrentJIT=false BUN_JSC_dumpFTLDisassembly=true "${BUN_CMD[@]}" "${vdir}/${entry}" 2>&1 | trim_bun_output
				} > "$CURRENT_TMP"
				verify_checksum "$CURRENT_TMP" 1 "$out_file"
				commit_out "$out_file"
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
			ISSUES+=("SpiderMonkey ${ver} missing (try: jsvu spidermonkey@${ver})")
			continue
		fi
		for spec in "${VARIANTS[@]}"; do
			IFS=: read -r vdir entry kind <<< "$spec"
			[[ "$kind" == "esm" ]] || continue
			out_file="${vdir}/results/${PLATFORM}/spidermonkey-${ver}.txt"
			begin_out "$out_file"
			{
				write_header "SpiderMonkey ${ver} (jsvu)" "spidermonkey-${ver} --module ${entry}"
				printf '# --- Default flags (mulwide not inlined into runRound) ---\n\n'
				"$sm_bin" --module "${vdir}/${entry}"
				printf '\n# --- With --small-function-length=300 (mulwide inlined into runRound) ---\n'
				printf '# Command: spidermonkey-%s --small-function-length=300 --module %s\n\n' "$ver" "$entry"
				"$sm_bin" --small-function-length=300 --module "${vdir}/${entry}"
			} > "$CURRENT_TMP"
			verify_checksum "$CURRENT_TMP" 2 "$out_file"
			commit_out "$out_file"
		done
	done
fi

if (( ${#ISSUES[@]} > 0 )); then
	echo >&2
	echo "Completed with ${#ISSUES[@]} missing/mismatched runtime(s):" >&2
	for issue in "${ISSUES[@]}"; do
		echo "  - ${issue}" >&2
	done
fi
