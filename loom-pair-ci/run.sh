#!/usr/bin/env bash
set -euo pipefail
usage='Usage: run.sh LOOM_CHECKOUT NEW_RESULTS_DIR [RUNS=5]'; [[ $# -ge 2 && $# -le 3 ]] || { echo "$usage" >&2; exit 64; }
script=$(cd "$(dirname "$0")" && pwd)
root=$(realpath "$1"); out=$(realpath -m "$2"); runs=${3:-5}
expected=${LOOM_PAIR_REF:-8403af3ca2214e2462ada7dd118a46b96290b755}
actual=$(git -C "$root" rev-parse HEAD)
[[ $expected =~ ^[0-9a-f]{40}$ && $actual == "$expected" ]] || { echo "Wrong baseline: $actual; expected $expected" >&2; exit 1; }
[[ $runs =~ ^[1-7]$ ]] || { echo 'Runs must be between 1 and 7 (5 recommended).' >&2; exit 64; }
[[ $(git -C "$root" status --porcelain --untracked-files=no) == '' ]] || { echo 'Use a clean checkout.' >&2; exit 1; }
mkdir -p "$out"
[[ -z $(ls -A "$out") ]] || { echo 'Results directory must be empty.' >&2; exit 1; }
for c in realpath git python3 timeout xvfb-run Xvfb xauth xdotool xdpyinfo import identify ffmpeg; do command -v "$c" >/dev/null || { echo "Missing $c" >&2; exit 127; }; done
# Both scenes use the same explicitly X11 + Mesa software Vulkan environment.
unset DISPLAY WAYLAND_DISPLAY WAYLAND_SOCKET LOOM_DESKTOP ARENA_HOME ARENA_SANDBOX LOOM_HOST_TRACE LOOM_PAIR_CLIP_TRACE
export LOOM_HOST_CAPTURE=1 XDG_SESSION_TYPE=x11 LIBGL_ALWAYS_SOFTWARE=1
shopt -s nullglob
icds=(/usr/share/vulkan/icd.d/lvp_icd.*.json /usr/share/vulkan/icd.d/lvp_icd.json)
((${#icds[@]})) || { echo 'Mesa lavapipe Vulkan ICD not installed.' >&2; exit 1; }
export VK_DRIVER_FILES=${icds[0]}
unset VK_ICD_FILENAMES
work=$(mktemp -d "${RUNNER_TEMP:-$(dirname "$out")}/loom-pair.XXXXXXXX")
probe_worktree=''
cleanup() {
  if [[ -n "$probe_worktree" && -d "$probe_worktree" ]]; then git -C "$root" worktree remove --force "$probe_worktree" || :; fi
}
trap cleanup EXIT
mkdir -p "$work/tmp" "$work/runtime"
chmod 700 "$work/runtime"
export TMPDIR="$work/tmp" XDG_RUNTIME_DIR="$work/runtime"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$work/cargo}"
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}" LOOM_SWIFT_FLAGS="${LOOM_SWIFT_FLAGS:--j 2}"
benches=(sticker-grid-fling gift-grid-live)
{
  printf 'Loom commit: %s\nProfile: Release, desktop/capture, x11, %s, runs/scene=%s\n' "$actual" "$VK_DRIVER_FILES" "$runs"
  uname -a; cat /etc/os-release; git --version
  ffmpeg -version | sed -n '1p'
  if [[ -z ${LOOM_PAIR_PACKAGED_DIR:-} ]]; then swift --version; (cd "$root/Devkit/gpui" && rustc --version && cargo --version); fi
  echo 'Fixed benchmark source identities:'
  git -C "$root" ls-tree HEAD -- Benchmarks/LoomLayoutBench tools/arena Devkit/desktop/Sources/LoomDesktop/Bench.swift
} | tee "$out/environment.txt"
if [[ -n ${LOOM_PAIR_PACKAGED_DIR:-} ]]; then
  [[ ${LOOM_PAIR_PACKAGED_REF:-} == "$actual" ]] || { echo 'Prebuilt smoke requires matching artifact commit via LOOM_PAIR_PACKAGED_REF.' >&2; exit 1; }
  packaged=$(realpath "$LOOM_PAIR_PACKAGED_DIR")
  echo 'Using supplied artifact; provenance must be verified externally, no Release rebuild performed.' | tee -a "$out/environment.txt"
else
  command -v swift >/dev/null && command -v cargo >/dev/null
  (cd "$root" && timeout --kill-after=20s 44m bash Devkit/desktop/package.sh) 2>&1 | tee "$out/build.log"
  packaged="$root/Devkit/desktop/dist/LoomDesktop"
fi
binary="$packaged/LoomDesktop"; library="$packaged/libloom_gpui.so"
test -x "$binary"; test -r "$library"
sha256sum "$binary" "$library" > "$out/release-sha256.txt"
# One virtual display and one runner, no competing benchmarks. Capture is a separate pass.
xvfb-run -a -e "$out/xvfb.log" -s '-screen 0 1920x1440x24 -nolisten tcp' \
  timeout --kill-after=10s 26m python3 -B "$script/evidence.py" baseline "$root" "$out" "$binary" "$runs" "${benches[@]}" 2>&1 | tee "$out/measure.log"
if [[ ${LOOM_PAIR_PROBE:-1} == 1 ]]; then
  if [[ -n ${LOOM_PAIR_PACKAGED_DIR:-} ]]; then echo 'Skip disposable probe when running a prebuilt smoke; set LOOM_PAIR_PROBE=0.' >&2; exit 64; fi
  probe_worktree="$work/probe-worktree"
  git -C "$root" worktree add --detach "$probe_worktree" "$actual"
  python3 -B "$script/probe.py" "$probe_worktree"
  git -C "$probe_worktree" --no-pager diff --check
  git -C "$probe_worktree" --no-pager diff --binary > "$out/diagnostic-only.diff"
  libdir=$(cd "$probe_worktree/Devkit/gpui" && timeout --kill-after=20s 22m cargo rustc --release --locked --lib --crate-type cdylib \
    --features capture --message-format=json-render-diagnostics -- -C link-arg=-Wl,-soname,libloom_gpui.so \
    | python3 ../desktop/package-library.py libloom_gpui.so)
  probe_package="$work/probe-desktop"
  cp -a "$packaged" "$probe_package"
  cp "$libdir/libloom_gpui.so" "$probe_package/libloom_gpui.so"
  cmp "$binary" "$probe_package/LoomDesktop"
  if cmp -s "$library" "$probe_package/libloom_gpui.so"; then echo "Probe library identical to control" >&2; exit 1; fi
  sha256sum "$probe_package/LoomDesktop" "$probe_package/libloom_gpui.so" > "$out/probe-sha256.txt"
  # Never time or compare the instrumented build. Its logs are sampled as counters only.
  xvfb-run -a -e "$out/probe-xvfb.log" -s '-screen 0 1920x1440x24 -nolisten tcp' \
    timeout --kill-after=10s 12m python3 -B "$script/evidence.py" probe "$root" "$out" "$probe_package/LoomDesktop" "$runs" "${benches[@]}" 2>&1 | tee "$out/probe.log"
fi
