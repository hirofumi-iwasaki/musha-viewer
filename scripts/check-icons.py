#!/usr/bin/env python3
"""Check generated launcher icon dimensions and iOS opacity, without dependencies."""
import json
import struct
import sys
from decimal import Decimal
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
errors = []


def png(path, expected, opaque=False):
    try:
        data = path.read_bytes()
        if data[:8] != b'\x89PNG\r\n\x1a\n':
            raise ValueError('not a PNG')
        pos, dimensions, color, ended, has_data = 8, None, None, False, False
        while pos + 12 <= len(data):
            length = struct.unpack_from('>I', data, pos)[0]
            kind = data[pos + 4:pos + 8]
            end = pos + 12 + length
            if end > len(data):
                raise ValueError('truncated PNG chunk')
            if kind == b'IHDR':
                if pos != 8 or length != 13:
                    raise ValueError('invalid IHDR')
                width, height, _, color = struct.unpack_from('>IIBB', data, pos + 8)
                dimensions = (width, height)
            if opaque and (kind == b'tRNS' or (kind == b'IHDR' and color in (4, 6))):
                raise ValueError('contains alpha or transparency')
            has_data |= kind == b'IDAT'
            if kind == b'IEND':
                ended = True
                break
            pos = end
        if not ended or not has_data or dimensions is None:
            raise ValueError('incomplete PNG')
        if dimensions != expected:
            raise ValueError('expected %s, found %s' % (expected, dimensions))
    except (OSError, ValueError, struct.error) as exc:
        errors.append('%s: %s' % (path.relative_to(ROOT), exc))


def asset_catalog(platform):
    directory = ROOT / platform / 'Runner/Assets.xcassets/AppIcon.appiconset'
    try:
        entries = json.loads((directory / 'Contents.json').read_text(encoding='utf-8'))['images']
        for entry in entries:
            filename = entry['filename']
            size = entry['size'].split('x')
            scale = Decimal(entry['scale'].removesuffix('x'))
            pixels = tuple(Decimal(value) * scale for value in size)
            if len(pixels) != 2 or any(value != int(value) or value <= 0 for value in pixels):
                raise ValueError('invalid icon size')
            png(directory / filename, tuple(map(int, pixels)), platform == 'ios')
    except (OSError, ValueError, KeyError, TypeError, ArithmeticError) as exc:
        errors.append('%s Contents.json: %s' % (platform, exc))


def ico(path):
    try:
        data = path.read_bytes()
        reserved, kind, count = struct.unpack_from('<HHH', data)
        if reserved != 0 or kind != 1 or len(data) < 6 + 16 * count:
            raise ValueError('invalid ICO directory')
        sizes = set()
        for i in range(count):
            w, h, _, _, _, _, length, offset = struct.unpack_from('<BBBBHHII', data, 6 + 16 * i)
            if not length or offset < 6 + 16 * count or offset + length > len(data):
                raise ValueError('invalid ICO image bounds')
            sizes.add((w or 256, h or 256))
        required = {(n, n) for n in (16, 24, 32, 48, 64, 128, 256)}
        if not required <= sizes:
            raise ValueError('missing sizes: %s' % sorted(required - sizes))
    except (OSError, ValueError, struct.error) as exc:
        errors.append('%s: %s' % (path.relative_to(ROOT), exc))


def main():
    for platform in ('macos', 'ios'):
        asset_catalog(platform)
    for dpi, size in (('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)):
        png(ROOT / ('android/app/src/main/res/mipmap-%s/ic_launcher.png' % dpi), (size, size))
    png(ROOT / 'android/app/src/main/res/drawable-xxxhdpi/ic_launcher_foreground.png', (432, 432))
    ico(ROOT / 'windows/runner/resources/app_icon.ico')
    if errors:
        print('\n'.join(errors), file=sys.stderr)
        return 1
    print('Launcher icons passed validation.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
