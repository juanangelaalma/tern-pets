#!/usr/bin/env python3
"""Validate a Codex package and render a contact sheet and exact-timing previews."""

from __future__ import annotations

import argparse
import base64
import hashlib
import io
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parent / 'plugin' / 'tools'))

from pack import PackError, import_pack
from codex_atlas import CELL_SIZE, ROWS


def review(package: Path, destination: Path) -> dict:
    from PIL import Image, ImageDraw

    pet = import_pack(package)
    if pet['schema_version'] != 2:
        raise PackError('Choose a Codex pet.json or a Codex-based .ternpet pack.')

    width, height = (side // 2 for side in CELL_SIZE)
    header = 20
    sheet = Image.new('RGB', (8 * width, len(ROWS) * (header + height)), '#242a32')
    draw = ImageDraw.Draw(sheet)
    checker = Image.new('RGB', (width, height), '#dde3e8')
    squares = ImageDraw.Draw(checker)
    for y in range(0, height, 8):
        for x in range(0, width, 8):
            if (x // 8 + y // 8) % 2:
                squares.rectangle((x, y, x + 7, y + 7), fill='#b8c2cd')
    destination.mkdir(parents=True, exist_ok=False)
    report = {'ok': True, 'name': pet['name'], 'rows': {}, 'warnings': []}
    for row, (state, durations) in enumerate(ROWS.items()):
        y = row * (header + height)
        draw.text((6, y + 5), f'{state}  |  {len(durations)} frames  |  {sum(durations)} ms', fill='white')
        encoded = base64.b64decode(pet['images'][state]['motion'])
        (destination / (state + '.webp')).write_bytes(encoded)
        fingerprints, bounds = set(), []
        with Image.open(io.BytesIO(encoded)) as loop:
            for column in range(len(durations)):
                loop.seek(column)
                frame = loop.convert('RGBA')
                bbox = frame.getchannel('A').getbbox()
                bounds.append(bbox)
                if bbox and (min(bbox[:2]) < 2 or bbox[2] > CELL_SIZE[0] - 2 or bbox[3] > CELL_SIZE[1] - 2):
                    report['warnings'].append(f'{state} frame {column + 1} approaches the cell edge.')
                fingerprints.add(hashlib.sha256(frame.tobytes()).digest())
                thumb = frame.resize((width, height), Image.Resampling.LANCZOS)
                x = column * width
                sheet.paste(checker, (x, y + header))
                sheet.paste(thumb, (x, y + header), thumb)
        if len(fingerprints) == 1:
            report['warnings'].append(f'{state} has no visible motion.')
        report['rows'][state] = {'durations_ms': durations, 'bounds': bounds, 'distinct_frames': len(fingerprints)}
    sheet.save(destination / 'contact-sheet.png')
    (destination / 'validation.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('package', type=Path, help='Codex pet.json or a Codex-based .ternpet')
    parser.add_argument('--output-dir', type=Path, required=True, help='new directory for QA artifacts')
    args = parser.parse_args()
    try:
        report = review(args.package, args.output_dir)
    except (PackError, ImportError, OSError) as error:
        parser.exit(1, f'Tern Pets: {error}\n')
    print(f'Validated {len(report["rows"])} rows. Review the contact sheet and WebP loops in {args.output_dir}.')
    for warning in report['warnings']:
        print(warning, file=sys.stderr)
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
