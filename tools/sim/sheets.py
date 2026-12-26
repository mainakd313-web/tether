"""Puts the pictures five to a sheet, with their names, small enough to look through quickly."""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

shots, out = Path(sys.argv[1]), Path(sys.argv[2])
pictures = sorted(shots.glob("*.png"))
by_prefix = {}
for p in pictures:
    prefix = p.stem.split("-0")[0].split("-1")[0]
    by_prefix.setdefault(prefix, []).append(p)
for prefix, files in by_prefix.items():
    for i in range(0, len(files), 5):
        part = files[i:i + 5]
        sheet = Image.new("RGB", (5 * 400 + 8, 890), "white")
        draw = ImageDraw.Draw(sheet)
        for j, p in enumerate(part):
            with Image.open(p) as im:
                small = im.convert("RGB").resize((393, round(im.height * 393 / im.width)), Image.LANCZOS)
            sheet.paste(small, (8 + j * 400, 30))
            draw.text((12 + j * 400, 9), p.stem, fill="black")
        sheet.save(out / f"sheet-{prefix}-{i // 5 + 1:02d}.jpg", quality=82)
print(len(pictures), "pictures")
