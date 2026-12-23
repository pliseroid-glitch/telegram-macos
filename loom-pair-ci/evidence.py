#!/usr/bin/env python3
import argparse
import json
import math
import os
import statistics
import subprocess as sp
import sys
import time
from pathlib import Path


CASES = ('sticker-grid-fling', 'gift-grid-live')
CLASSES = ('stage_visible', 'fully_clipped', 'stage_cap_or_no_clip')
FIELDS = ('calls', 'decode_requests', 'cache_hits', 'neutral_prepare', 'tint_or_opacity_prepare', 'prepared_pixels', 'no_image_result')
FRAMES = 240


def dump(path, values):
    path.write_text(json.dumps(values, indent=2, sort_keys=True) + '\n')


def samples(track, name, runs):
    values = [value for batch in track.get(name, ()) for value in batch]
    if len(values) != runs or not all(isinstance(v, (int, float)) and math.isfinite(v) and v > 0 for v in values):
        raise ValueError(f'not {runs} finite nonzero {name} samples: {values!r}')
    return values


def summarize(report, ref, cases, runs):
    if report['commit'] != ref or report['platform'] != 'linux-x11':
        raise ValueError('Arena did not use the requested source or X11 backend')
    if set(report['benches']) != set(cases):
        raise ValueError(f'Arena did not return both cases: {list(report["benches"])}')
    summaries = {}
    for case in cases:
        bench = report['benches'][case]
        if bench.get('failed') or bench.get('unread') or not bench.get('tracks'):
            raise ValueError(f'{case} did not complete successfully: {bench}')
        tracks = bench['tracks']
        values = {
            'process_ms_per_frame': samples(tracks['time'], 'batches', runs),
            'layout_paint_p95_ms': samples(tracks['time'], 'p95', runs),
            'peak_mb': samples(tracks['memory'], 'batches', runs),
        }
        if 'settled-memory' in tracks:
            values['settled_peak_mb'] = samples(tracks['settled-memory'], 'batches', runs)
        summaries[case] = {key: {'median': statistics.median(v), 'samples': v} for key, v in values.items()}
        if 'growth' in bench:
            summaries[case]['settled_growth_mb'] = bench['growth']
    return summaries


def ensure_report(path, case):
    report = json.loads(path.read_text())
    if report['scenario'] != case or report['frames'] != FRAMES or report['painted'] <= 0 or len(report['frameMs']) != FRAMES:
        raise ValueError(f'{case}: expected genuine frames in report {path}')
    if report['peakMegabytes'] <= 0 or report['processMs'] <= 0 or not all(math.isfinite(x) and x >= 0 for x in report['frameMs']):
        raise ValueError(f'{case}: invalid frame/memory observations')
    return report


def log_tail(path):
    return '\n'.join(path.read_text(errors='replace').splitlines()[-16:])


def assert_png(path):
    w, h, colors = [int(x) for x in sp.check_output(['identify', '-format', '%w %h %k', str(path)], text=True, timeout=20).split()]
    if w < 300 or h < 300 or colors < 16:
        raise ValueError(f'blank or invalid PNG: {w}x{h}, {colors} colors')
    return {'width': w, 'height': h, 'colors': colors}


def native_run(binary, out, case, *, trace=False, snapshots=False):
    out.mkdir(exist_ok=True, parents=True)
    log = out / f'{case}.log'
    report = out / f'{case}.json'
    env = {**os.environ, **({'LOOM_PAIR_CLIP_TRACE': '1'} if trace else {})}
    cmd = [str(binary), '--bench', case, '--frames', str(FRAMES), '--json', str(report)]
    with log.open('wb') as stream, sp.Popen(cmd, cwd=binary.parent, stdout=stream, stderr=sp.STDOUT, env=env) as proc:
        try:
            if snapshots:
                photo = out / f'{case}-x11-window.png'
                deadline = time.monotonic() + 150
                last = 'not found'
                while time.monotonic() < deadline and proc.poll() is None:
                    windows = sp.run(['xdotool', 'search', '--onlyvisible', '--name', f'^{case}$'], capture_output=True, text=True, timeout=8)
                    for wid in windows.stdout.split():
                        try:
                            sp.run(['import', '-silent', '-window', hex(int(wid)), str(photo)], check=True, timeout=25, capture_output=True)
                            print(f'{case}: real X11 window {wid}, {assert_png(photo)}', flush=True)
                            break
                        except (ValueError, sp.SubprocessError) as err:
                            last = err
                    else:
                        time.sleep(0.35)
                        continue
                    break
                else:
                    raise RuntimeError(f'{case}: no nonblank visible benchmark window ({last}); log tail:\n{log_tail(log)}')
            status = proc.wait(timeout=240)
            if status:
                raise RuntimeError(f'{case}: exited {status}; log tail:\n{log_tail(log)}')
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except sp.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
    return log, ensure_report(report, case)


def snapshot_initial_day(binary, out, case):
    png = out / f'{case}-initial-day.png'
    log = out / f'{case}-initial-day.log'
    with log.open('wb') as stream:
        sp.run([str(binary), '--bench', case, '--frames', str(FRAMES), '--json', str(out / f'{case}-unused-shot-report.json'), '--shot', str(png), '--scale', '1'],
               cwd=binary.parent, stdout=stream, stderr=sp.STDOUT, check=True, timeout=150)
    print(f'{case}: seeded Day capture {assert_png(png)} (not a timed run)', flush=True)


def probe_stats(text):
    previous = 0
    rows = 0
    buckets = [[0] * len(FIELDS) for _ in CLASSES]
    for line in text.splitlines():
        if not line.startswith('LOOM_PAIR_CLIP_V1 '):
            continue
        _, frame, cells = line.split(' ', 2)
        frame = int(frame)
        counts = json.loads(cells)
        if frame <= previous or len(counts) != len(CLASSES) or any(len(row) != len(FIELDS) or not all(type(v) is int and v >= 0 for v in row) for row in counts):
            raise ValueError(f'invalid trace row at frame {frame}')
        previous = frame
        for i, row in enumerate(counts):
            calls, requests, hits, neutral, color, pixels, missing = row
            if max(requests, missing) > calls or hits + neutral + color > calls or (color == 0) != (pixels == 0):
                raise ValueError(f'inconsistent call classification at frame {frame}: {row}')
            buckets[i] = [a + b for a, b in zip(buckets[i], row)]
        rows += 1
    if rows < 30 or not buckets[0][0]:
        raise ValueError(f'No valid native media trace: rows={rows}, visible calls={buckets[0][0]}')
    totals = {name: dict(zip(FIELDS, bucket)) for name, bucket in zip(CLASSES, buckets)}
    visible, clipped = totals['stage_visible'], totals['fully_clipped']
    return {'frames_with_paint_calls': rows, 'last_traced_stage_frame': previous,
            'totals': totals,
            'clipped_call_fraction': clipped['calls'] / (visible['calls'] + clipped['calls']),
            'clipped_expensive_prepare_fraction': clipped['tint_or_opacity_prepare'] / max(1, visible['tint_or_opacity_prepare'] + clipped['tint_or_opacity_prepare'])}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('mode', choices=['baseline', 'probe'])
    parser.add_argument('checkout', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('binary', type=Path)
    parser.add_argument('runs', type=int)
    parser.add_argument('cases', nargs=2, choices=CASES)
    args = parser.parse_args()
    if args.cases != list(CASES):
        parser.error('both scenes must run in declared order')
    if sys.platform != 'linux' or not os.environ.get('DISPLAY') or os.environ.get('WAYLAND_DISPLAY') or os.environ.get('XDG_SESSION_TYPE') != 'x11':
        parser.error('run through the recipe inside the same dedicated X11 Xvfb display')
    root, out, binary = (p.resolve() for p in (args.checkout, args.output, args.binary))
    info = sp.check_output(['xdpyinfo'], text=True, timeout=10)
    (out / f'{args.mode}-x-display.txt').write_text(info)
    if '1920x1440' not in info:
        raise ValueError('Xvfb must use a 1920x1440 screen')
    if args.mode == 'baseline':
        report = out / 'arena.json'
        env = {**os.environ, 'LOOM_DESKTOP': str(binary)}
        sha = sp.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
        with (out / 'arena.log').open('wb') as stream:
            sp.run([sys.executable, '-B', str(root / 'tools/arena/arena'), 'run', '--backend', 'desktop', '--runs', str(args.runs),
                    '--root', str(root), '--json', str(report), *args.cases], env=env, cwd=root, stdout=stream, stderr=sp.STDOUT, check=True)
        summary = summarize(json.loads(report.read_text()), sha, args.cases, args.runs)
        dump(out / 'summary.json', summary)
        print(json.dumps(summary, indent=2), flush=True)
        pictures = out / 'snapshots'
        for case in args.cases:
            native_run(binary, pictures, case, snapshots=True)
            # This distinct test exercises the same seed/images in capture mode. No Night switch in --bench.
            if os.environ.get('LOOM_PAIR_INITIAL_SHOTS') == '1':
                snapshot_initial_day(binary, pictures, case)
    else:
        trace = {}
        for case in args.cases:
            log, report = native_run(binary, out / 'probe', case, trace=True)
            (out / 'probe' / f'{case}.json').rename(out / 'probe' / f'{case}-runtime-NOT-TIMING.json')
            trace[case] = probe_stats(log.read_text(errors='replace'))
        dump(out / 'clip-counters.json', trace)
        print(json.dumps(trace, indent=2), flush=True)


if __name__ == '__main__':
    main()
