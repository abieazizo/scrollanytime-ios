# THE TAB BAR IN EVERY FRAME OF A RECORDING (the owner, 2026-12-08: "The bar must not move by a single pixel. Overlay
# first and last frames and report the bar's top edge coordinate in both").
#
# The Simulator walk's bar pass (ship/demo/nu-safearea.js ?nubar=1) records the phone's own screen while real fingers
# drag, flick and pull each page (safe-<phone>-bar-<page>.mp4) and writes where the page says the bar is
# (safe-<phone>-done-bar.json: `feedBar`, in points). A web view that drags its pinned things along with a scroll or a
# bounce does it where the page cannot see, so the page's word is not the proof: this reads the PICTURES.
#
#   python3 ship/demo/nu-barframes.py <dir with the record> [--phone notch] [--out <dir>] [--small] [--drop]
#   (on the walk's own runner, right after the pass — walk-safearea.sh — because a phone's screen recorded at its
#   full size is hundreds of MB a minute: the walk of 12-08 19:19Z left 1.5 GB that could not be brought back. With
#   --small a copy a third the size at half the frames is kept for a person to watch; --drop removes the big one.
#   On the laptop: py -3.12 -I ship/demo/nu-barframes.py <dir>.)
#
# How the bar is found: its icons and words are sharp, and whatever scrolls behind its glass is blurred, so the bar's
# own EDGES (a Sobel picture of its box) are the same in every frame. The box of the first frame is the pattern; in
# every other frame the pattern is looked for from 70 points above its place to 30 below (matchTemplate on the edge
# pictures). Its best place is the bar's place in that frame.
# For each recording: frames read, the bar's top edge (points) in the first and the last frame, the largest move in any
# frame, the weakest match (a bar that left the picture, or faded, matches weakly: said, never hidden), and the
# pictures: first, last, the two laid over each other, and the frame of the largest move if there was one.
# Exit 1 when the bar moved by a device pixel or more in any frame of any recording, or a recording could not be read.
import json
import os
import re
import sys
import time

import cv2
import numpy as np


def edges(img):
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY) if img.ndim == 3 else img
    g = cv2.GaussianBlur(g, (3, 3), 0)
    sx = cv2.Sobel(g, cv2.CV_32F, 1, 0, ksize=3)
    sy = cv2.Sobel(g, cv2.CV_32F, 0, 1, ksize=3)
    return cv2.magnitude(sx, sy)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    if not args:
        print(__doc__ or 'usage: barframes.py <dir>')
        return 2
    src = args[0]
    opt = lambda n, d=None: (sys.argv[sys.argv.index(n) + 1] if n in sys.argv else d)
    only = opt('--phone')
    out = opt('--out', os.path.join(src, 'barframes'))
    small, drop = '--small' in sys.argv, '--drop' in sys.argv
    # the runner has minutes, not hours: at most this many frames of a recording are read (evenly spread over all of
    # it), for at most this many seconds (the walk of 12-08 22:06Z ran out its job reading every frame of ten minutes)
    max_frames, max_seconds = int(opt('--max-frames', '1500')), float(opt('--seconds', '600'))
    os.makedirs(out, exist_ok=True)
    found = []
    for root, _dirs, files in os.walk(src):
        for f in files:
            m = re.match(r'^safe-([a-z0-9]+)-bar-([a-z]+)\.mp4$', f)
            if m and (not only or m.group(1) == only):
                found.append((m.group(1), m.group(2), os.path.join(root, f)))
    if not found:
        print('no recording of the bar pass here (safe-<phone>-bar-<page>.mp4)')
        return 2
    bad = 0
    report = []
    for phone, page, path in sorted(found):
        done = None
        for root, _dirs, files in os.walk(src):
            if f'safe-{phone}-done-bar.json' in files:
                done = json.load(open(os.path.join(root, f'safe-{phone}-done-bar.json'), encoding='utf-8'))
        if not done or not done.get('feedBar') or not done.get('screen'):
            print(f'{phone} {page}: no record of where the page says the bar is (safe-{phone}-done-bar.json)')
            bad += 1
            continue
        l, t, r, b = done['feedBar']
        sw, sh = done['screen']
        cap = cv2.VideoCapture(path)
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
        step = max(1, -(-total // max_frames)) if total else 1
        started = time.time()
        ok, first = cap.read()
        if not ok:
            print(f'{phone} {page}: the recording could not be read ({path})')
            bad += 1
            continue
        H, W = first.shape[:2]
        k = H / float(sh)  # device pixels a point
        # the pattern: the bar's own box, a little inside its rounded ends
        x0, x1 = int(round((l + 22) * k)), int(round((r - 22) * k))
        y0, y1 = int(round(t * k)), int(round(b * k))
        up, down = int(round(70 * k)), int(round(30 * k))
        ya, yb = max(0, y0 - up), min(H, y1 + down)
        pat = edges(first[y0:y1, x0:x1])
        n = 0
        worst = (0, 1.0, 0, None)  # |dy| px, score, frame, picture
        # the copy a person can watch: a third the size, every second frame
        writer = None
        if small:
            sw2, sh2 = (W // 3) // 2 * 2, (H // 3) // 2 * 2
            fps = max(2.0, (cap.get(cv2.CAP_PROP_FPS) or 60) / (2 * step))
            for four in ('avc1', 'mp4v'):
                writer = cv2.VideoWriter(os.path.join(out, f'safe-{phone}-bar-{page}-small.mp4'), cv2.VideoWriter_fourcc(*four), fps, (sw2, sh2))
                if writer.isOpened():
                    break
                writer = None
        weakest = (1.0, 0)
        last = first
        moves = []
        frame = first
        cut = False
        while True:
            win = edges(frame[ya:yb, x0:x1])
            res = cv2.matchTemplate(win, pat, cv2.TM_CCOEFF_NORMED)
            _mn, mx, _mnl, mxl = cv2.minMaxLoc(res)
            dy = (ya + mxl[1]) - y0
            moves.append(dy)
            if mx < weakest[0]:
                weakest = (mx, n)
            if abs(dy) > worst[0] and mx > 0.35:
                worst = (abs(dy), mx, n, frame.copy())
            if writer is not None and n % 2 == 0:
                writer.write(cv2.resize(frame, (sw2, sh2), interpolation=cv2.INTER_AREA))
            last = frame
            n += 1
            if time.time() - started > max_seconds:
                cut = True
                break
            # the frames between two that are read are passed over without being turned into pictures
            gone = False
            for _ in range(step - 1):
                if not cap.grab():
                    gone = True
                    break
            if gone:
                break
            ok, nxt = cap.read()
            if not ok:
                break
            frame = nxt
        cap.release()
        if writer is not None:
            writer.release()
        if drop:
            try:
                os.remove(path)
            except OSError:
                pass
        moves = np.array(moves)
        top_first = round((y0 + moves[0]) / k, 1)
        top_last = round((y0 + moves[-1]) / k, 1)
        moved = int(np.max(np.abs(moves)))
        stem = os.path.join(out, f'safe-{phone}-bar-{page}')
        line = lambda img: cv2.line(img.copy(), (0, y0), (W, y0), (0, 255, 255), 2)
        cv2.imwrite(stem + '-first.jpg', line(first), [cv2.IMWRITE_JPEG_QUALITY, 82])
        cv2.imwrite(stem + '-last.jpg', line(last), [cv2.IMWRITE_JPEG_QUALITY, 82])
        cv2.imwrite(stem + '-overlay.jpg', line(cv2.addWeighted(first, 0.5, last, 0.5, 0)), [cv2.IMWRITE_JPEG_QUALITY, 82])
        if worst[3] is not None and worst[0] >= 1:
            cv2.imwrite(stem + f'-moved-frame{worst[2]}.jpg', line(worst[3]), [cv2.IMWRITE_JPEG_QUALITY, 82])
        verdict = 'STILL' if moved < 1 else 'MOVED'
        if moved >= 1:
            bad += 1
        print(f"{phone} {page}: {verdict} — {n} frames read (every {step}{'th' if step > 1 else 'st'} of {total}{', stopped at its time limit' if cut else ''}) at {W}x{H} ({round(k, 2)} px a point); the bar's top edge {top_first} pt in the first frame, {top_last} pt in the last (the page says {t}); largest move in any frame {moved} px = {round(moved / k, 1)} pt" + (f" (frame {worst[2]})" if moved >= 1 else '') + f"; weakest match {round(weakest[0], 2)} at frame {weakest[1]}; frames off their place: {int(np.sum(np.abs(moves) >= 1))}")
        report.append({'phone': phone, 'page': page, 'frames': n, 'video': [W, H], 'px_per_pt': round(k, 3), 'bar_top_pt_page': t, 'bar_top_pt_first': top_first, 'bar_top_pt_last': top_last, 'largest_move_px': moved, 'frames_moved': int(np.sum(np.abs(moves) >= 1)), 'weakest_match': round(float(weakest[0]), 3)})
    for ph in sorted(set(r['phone'] for r in report)):
        json.dump([r for r in report if r['phone'] == ph], open(os.path.join(out, f'safe-{ph}-barframes.json'), 'w', encoding='utf-8'), indent=1)
    print(f'-> {out}')
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
