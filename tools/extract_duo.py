"""
Prepares the two-cat interaction sheets (both cats drawn in every frame).

Usage:
  python tools/extract_duo.py SRC OUT [--scale 2.75]

  SRC   raw sheet, 8 rows x 8 frames (e.g. 1088x704, 136x88 cells)
  OUT   cleaned grid for the app: 8x8 cells of CELL_W x CELL_H, e.g. assets/duo/a.png

--scale resamples the sheet so the cats match the size of the single-cat
sprites (a sitting cat is ~48px tall in the raw duo sheets and 138px in the
cleaned single sheets, so 2.75 by default).

Within each row the frames are aligned on the row's baseline (lowest foot
pixel) so the pair's feet sit exactly on the floor, like the single sprites.
The horizontal placement inside each cell is kept: the cell centre is the
anchor point of the pair.

The app's sheets are produced with:
  python tools/extract_duo.py assets/duo_a_raw.png assets/duo/a.png
  python tools/extract_duo.py assets/duo_b_raw.png assets/duo/b.png
"""
import argparse
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROWS = COLS = 8
CELL_W, CELL_H = 374, 250
PAD_BOTTOM = 4  # same as the single-cat cells


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("out")
    ap.add_argument("--scale", type=float, default=2.75)
    args = ap.parse_args()

    im = Image.open(args.src).convert("RGBA")
    tw, th = round(im.width * args.scale), round(im.height * args.scale)
    # hard-pixel blow-up first, then a smooth resample to the exact size
    k = int(np.ceil(args.scale)) + 1
    im = im.resize((im.width * k, im.height * k), Image.NEAREST).resize((tw, th), Image.LANCZOS)
    img = np.array(im)
    gw, gh = tw / COLS, th / ROWS

    sheet = np.zeros((ROWS * CELL_H, COLS * CELL_W, 4), np.uint8)
    for r in range(ROWS):
        y0, y1 = int(round(r * gh)), int(round((r + 1) * gh))
        cells = []
        for c in range(COLS):
            x0, x1 = int(round(c * gw)), int(round((c + 1) * gw))
            cell = img[y0:y1, x0:x1].copy()
            cell[cell[:, :, 3] < 24] = 0  # resampling fringe
            cells.append(cell)
        rows_with_ink = [np.nonzero((cl[:, :, 3] > 0).any(1))[0] for cl in cells]
        if any(len(ys) == 0 for ys in rows_with_ink):
            sys.exit(f"empty frame in row {r}")
        baseline = max(ys.max() for ys in rows_with_ink) + 1
        for c, cell in enumerate(cells):
            top = max(0, baseline - (CELL_H - PAD_BOTTOM))
            if (cell[:top, :, 3] > 0).any():
                sys.exit(f"cell r{r}c{c} is too tall for CELL_H")
            cell = cell[top:baseline]
            ch, cw = cell.shape[:2]
            oy = CELL_H - PAD_BOTTOM - ch
            ox = (CELL_W - cw) // 2
            if oy < 0 or ox < 0:
                sys.exit(f"cell r{r}c{c} does not fit ({cw}x{ch}, oy={oy})")
            sheet[r * CELL_H + oy: r * CELL_H + oy + ch, c * CELL_W + ox: c * CELL_W + ox + cw] = cell

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(sheet).save(out, optimize=True)
    print(f"wrote {out} ({sheet.shape[1]}x{sheet.shape[0]})")


if __name__ == "__main__":
    main()
