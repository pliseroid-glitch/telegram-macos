#!/usr/bin/env python3
import argparse
import subprocess as sp
from pathlib import Path


MEDIA = Path('Devkit/gpui/src/desktop/media.rs')
STAGE = Path('Devkit/gpui/src/desktop/stage.rs')
PIN = '8403af3ca2214e2462ada7dd118a46b96290b755'

COUNTERS = '''#[derive(Default)]
struct PairClipProbe {
    frame: u64,
    counts: [[u64; 7]; 3],
}

thread_local! {
    static PAIR_CLIP_PROBE: Option<RefCell<PairClipProbe>> =
        std::env::var_os("LOOM_PAIR_CLIP_TRACE").map(|_| RefCell::default());
}

fn pair_clip_add(kind: Option<usize>, counter: usize, n: u64) {
    if let Some(kind) = kind {
        PAIR_CLIP_PROBE.with(|probe| {
            if let Some(probe) = probe { probe.borrow_mut().counts[kind][counter] += n; }
        });
    }
}

pub(super) fn pair_clip_finish_frame() {
    PAIR_CLIP_PROBE.with(|probe| {
        if let Some(probe) = probe {
            let mut probe = probe.borrow_mut();
            probe.frame += 1;
            if probe.counts.iter().any(|row| row[0] != 0) {
                eprintln!("LOOM_PAIR_CLIP_V1 {} {:?}", probe.frame, probe.counts);
                probe.counts = [[0; 7]; 3];
            }
        }
    });
}

'''
CLIP_CLASSIFY = '''pub(super) fn pair_clip_kind(bounds: Bounds<Pixels>) -> usize {
    STAGE.with_borrow(|s| {
        let Some(clip) = s.clips.last() else { return 2 };
        if s.frame.items.len() >= MAX_ITEMS { return 2; }
        if clip.is_empty() || !bounds.intersects(clip) { return 1; }
        0
    })
}

'''


def replace_once(text, a, b):
    if text.count(a) != 1:
        raise ValueError(f'Unexpected source; needed exactly one match: {a[:100]!r}')
    return text.replace(a, b, 1)


def candidate(media, stage):
    boundary = '#[ffi_export]\npub fn loom_image_paint('
    if media.count(boundary) != 1:
        raise ValueError('paint boundary missing or ambiguous')
    before, paint = media.split(boundary)
    code, tests = paint.split('\n#[cfg(test)]\npub mod tests {', 1)
    code = replace_once(code, '    let data = STORE.with_borrow_mut(|s| {', '''    let bounds = rect(x, y, w, h);
    let profile = PAIR_CLIP_PROBE.with(|probe| probe.is_some()).then(|| stage::pair_clip_kind(bounds));
    pair_clip_add(profile, 0, 1);
    let data = STORE.with_borrow_mut(|s| {''')
    code = replace_once(code, '        if media.needs(tick) {\n', '        if media.needs(tick) {\n            pair_clip_add(profile, 1, 1);\n')
    code = replace_once(code, '        if let Some(image) = media.prepared.get(&key) {\n', '        if let Some(image) = media.prepared.get(&key) {\n            pair_clip_add(profile, 2, 1);\n')
    code = replace_once(code, '        let image = prepare(pixels, tint, key.1)?;', '''        let neutral = tint == 0 && key.1 == 255;
        pair_clip_add(profile, if neutral { 3 } else { 4 }, 1);
        if !neutral { pair_clip_add(profile, 5, pixels.width as u64 * pixels.height as u64); }
        let image = prepare(pixels, tint, key.1)?;''')
    code = replace_once(code, '    let Some(data) = data else { return false };', '    let Some(data) = data else { pair_clip_add(profile, 6, 1); return false };')
    code = replace_once(code, 'bounds: rect(x, y, w, h)', 'bounds')
    media = before + COUNTERS + boundary + code + '\n#[cfg(test)]\npub mod tests {' + tests
    stage = replace_once(stage, 'pub fn end() -> Scene {\n', 'pub fn end() -> Scene {\n    media::pair_clip_finish_frame();\n')
    stage = replace_once(stage, 'pub fn image(draw: media::Draw) {', CLIP_CLASSIFY + 'pub fn image(draw: media::Draw) {')
    return {MEDIA: media, STAGE: stage}


def main():
    parser = argparse.ArgumentParser(description='Instrument only GD-visible media draw counts. Never measure performance with this build.')
    parser.add_argument('checkout', type=Path)
    parser.add_argument('--check', action='store_true', help='Validate exact source anchors without writing')
    args = parser.parse_args()
    root = args.checkout.resolve()
    rev = sp.check_output(['git', 'rev-parse', 'HEAD'], cwd=root, text=True).strip()
    if rev != PIN:
        raise ValueError(f'Probe is intentionally tied to {PIN}; observed {rev}')
    originals = [(root / p).read_text() for p in (MEDIA, STAGE)]
    changes = candidate(*originals)
    if not args.check:
        # Refuse to modify any source tree except the specifically named disposable worktree.
        if root.name != 'probe-worktree' or not (root / '.git').is_file():
            raise ValueError('Use a detached, disposable git worktree named probe-worktree')
        for path, contents in changes.items():
            (root / path).write_text(contents)
    print(f'Validated probe anchors at {rev}; ' + ('no files changed.' if args.check else 'two Rust diagnostics files changed in the disposable worktree only.'))


if __name__ == '__main__':
    main()
