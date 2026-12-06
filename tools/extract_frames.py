"""
Extracts and cleans the 8x8 cat animation frames from a raw sprite sheet.

Usage:
  python tools/extract_frames.py SRC OUT [--size PX] [--decontaminate]

  SRC   raw sheet, 8 rows x 8 frames, any resolution
  OUT   cleaned frame grid for the app (8x8 cells of CELL_W x CELL_H), e.g. assets/cats/white.png
  --size PX        resample the sheet to PX x PX first, so cats from sheets of
                   different resolutions end up the same size in the app (default 1254)
  --decontaminate  pull semi-transparent edge pixels towards grey (removes the
                   pink halo of the white cat sheet; don't use on coloured cats)

The app's sheets are produced with:
  python tools/extract_frames.py assets/spritesheet_raw.png assets/cats/white.png --decontaminate
  python tools/extract_frames.py assets/spritesheet_brown_raw.png assets/cats/brown.png --size 1600

Rows in the sheet:
  0 idle (sitting, facing viewer)   4 sleep (curled up)
  1 walk                             5 jump / pounce
  2 run                              6 play (on back)
  3 sit down (stand -> sit)          7 stretch

The background of the raw sheet is full of near-invisible garbage pixels
(alpha 1-20) plus a faint pink halo.  We keep only the main connected sprite in
each cell, drop low-alpha noise and decontaminate edge colours.

Alignment: the artist's placement inside the grid is preserved (horizontal
offset relative to the grid cell, vertical offset relative to the row's
baseline = lowest foot pixel in that row), so cycles don't jitter.
"""
import argparse
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

ROWS = COLS = 8
NOISE_ALPHA = 24      # anything below this is background garbage
CELL_W, CELL_H = 176, 160
PAD_BOTTOM = 4        # transparent rows under the feet in each output cell


def bands(profile, minv):
    out, start = [], None
    for i, v in enumerate(profile):
        if v >= minv and start is None:
            start = i
        elif v < minv and start is not None:
            out.append((start, i))
            start = None
    if start is not None:
        out.append((start, len(profile)))
    return out


def load(src, size):
    im = Image.open(src).convert("RGBA")
    if im.size != (size, size):
        if im.width * 2 <= size:
            # small pixel-art sheet: blow up with hard pixels first, then resample
            k = -(-size * 2 // im.width)
            im = im.resize((im.width * k, im.height * k), Image.NEAREST)
        im = im.resize((size, size), Image.LANCZOS)
    return np.array(im).astype(np.float32)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("out")
    ap.add_argument("--size", type=int, default=1254)
    ap.add_argument("--decontaminate", action="store_true")
    args = ap.parse_args()

    img = load(args.src, args.size)
    img[:, :, :3] = np.clip(img[:, :, :3], 0, 255)
    img[:, :, 3] = np.clip(img[:, :, 3], 0, 255)
    h, w = img.shape[:2]
    alpha = img[:, :, 3]
    solid = alpha >= NOISE_ALPHA

    row_bands = [b for b in bands(solid.sum(1), 3) if b[1] - b[0] > 40]
    if len(row_bands) != ROWS:
        sys.exit(f"expected {ROWS} rows, found {len(row_bands)}: {row_bands}")

    grid_w = w / COLS
    sheet = np.zeros((ROWS * CELL_H, COLS * CELL_W, 4), np.uint8)

    for r, (ry0, ry1) in enumerate(row_bands):
        # generous vertical window around the band
        wy0, wy1 = max(0, ry0 - 12), min(h, ry1 + 12)
        sprites = []
        for c in range(COLS):
            gx0 = int(round(c * grid_w))
            gx1 = int(round((c + 1) * grid_w))
            # window wider than the grid cell so slightly overlapping sprites aren't cut
            wx0, wx1 = max(0, gx0 - 10), min(w, gx1 + 10)
            win = img[wy0:wy1, wx0:wx1].copy()
            m = win[:, :, 3] >= NOISE_ALPHA

            # keep components whose centroid lies inside this grid cell
            lab, n = ndimage.label(m, structure=np.ones((3, 3)))
            keep = np.zeros_like(m)
            if n:
                sizes = ndimage.sum(m, lab, range(1, n + 1))
                coms = ndimage.center_of_mass(m, lab, range(1, n + 1))
                biggest = sizes.max()
                for i, (sz, (cy, cx)) in enumerate(zip(sizes, coms), start=1):
                    in_cell = gx0 <= cx + wx0 < gx1
                    if in_cell and sz >= max(30, biggest * 0.01):
                        keep |= lab == i
            # soft edge: allow slightly lower alpha right next to the body
            near = ndimage.binary_dilation(keep, iterations=1)
            a = win[:, :, 3]
            a = np.where(keep, a, np.where(near & (a >= 10), a * 0.6, 0))
            win[:, :, 3] = a

            # colour decontamination: semi-transparent edge pixels picked up a
            # pink/red cast from the halo -> pull them towards neutral grey-lavender
            if args.decontaminate:
                edge = (a > 0) & (a < 200)
                rgb = win[:, :, :3]
                lum = rgb.mean(axis=2, keepdims=True)
                rgb[edge] = (0.35 * rgb + 0.65 * lum)[edge]
                win[:, :, :3] = rgb

            ys, xs = np.nonzero(a > 0)
            if len(ys) == 0:
                sys.exit(f"empty frame at row {r} col {c}")
            bbox = (xs.min(), ys.min(), xs.max() + 1, ys.max() + 1)
            sprites.append((win, bbox, wx0, gx0, gx1))

        baseline = max(s[1][3] for s in sprites)  # lowest foot, window coords
        for c, (win, (bx0, by0, bx1, by1), wx0, gx0, gx1) in enumerate(sprites):
            crop = win[by0:by1, bx0:bx1]
            ch, cw = crop.shape[:2]
            # horizontal: keep offset relative to grid-cell centre
            grid_cx = (gx0 + gx1) / 2 - wx0
            ox = int(round(CELL_W / 2 + (bx0 - grid_cx)))
            # vertical: keep offset relative to the row baseline
            oy = CELL_H - PAD_BOTTOM - (baseline - by0)
            ox = min(max(ox, 0), CELL_W - cw)
            oy = min(max(oy, 0), CELL_H - ch)
            if cw > CELL_W or ch > CELL_H:
                sys.exit(f"frame r{r}c{c} {cw}x{ch} larger than cell")
            dst = sheet[r * CELL_H + oy: r * CELL_H + oy + ch,
                        c * CELL_W + ox: c * CELL_W + ox + cw]
            dst[:] = np.clip(crop, 0, 255).astype(np.uint8)

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(sheet).save(out, optimize=True)
    print(f"wrote {out} ({sheet.shape[1]}x{sheet.shape[0]})")

if __name__ == "__main__":
    main()
