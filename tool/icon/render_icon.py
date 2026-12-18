"""Renders the SnyBy app icon ("Overprint · night") at every size the app
ships, with no dependency beyond the Python standard library.

    python tool/icon/render_icon.py

Writes the iOS AppIcon set, the Android launcher icons, windows/runner/resources/app_icon.ico (also the
installer's icon) and assets/tray/tray_icon.ico. The same drawing is in
lib/ui/widgets/app_logo.dart for the logo inside the app.
"""
import os
import random
import re
import struct
import zlib

ROOT = os.path.normpath(os.path.join(os.path.dirname(__file__), '..', '..'))

NAVY = (0x1A, 0x18, 0x38)
# (cx, cy, r, colour) in a 100 x 100 box; each lights the navy like a
# projector (screen blend) at 90 %.
CIRCLES = [
    (37, 41, 23, (0xEC, 0x9C, 0xC6)),
    (63, 41, 23, (0x5A, 0x6F, 0xD8)),
    (50, 63, 23, (0xF2, 0x8C, 0x3B)),
]
OPACITY = 0.9
RADIUS = 22.5  # rounded corners, out of 100 (none for iOS: it masks itself)


def _screen(base, c):
    return tuple(1 - (1 - b) * (1 - x) for b, x in zip(base, c))


def _colour_at(x, y):
    col = tuple(v / 255 for v in NAVY)
    for cx, cy, r, c in CIRCLES:
        if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
            s = _screen(col, tuple(v / 255 for v in c))
            col = tuple(a + (b - a) * OPACITY for a, b in zip(col, s))
    return col


def _inside_rounded(x, y, rad):
    if rad <= 0:
        return True
    dx = max(rad - x, 0, x - (100 - rad))
    dy = max(rad - y, 0, y - (100 - rad))
    return dx * dx + dy * dy <= rad * rad


def render(size, rounded=True, grain=True):
    """RGBA rows of the icon at [size] px, supersampled."""
    ss = 4 if size <= 64 else (3 if size <= 256 else 2)
    rad = RADIUS if rounded else 0
    rnd = random.Random(7)
    step = 100 / (size * ss)
    rows = []
    for py in range(size):
        row = bytearray()
        for px in range(size):
            r = g = b = a = 0.0
            for sy in range(ss):
                y = (py * ss + sy + 0.5) * step
                for sx in range(ss):
                    x = (px * ss + sx + 0.5) * step
                    if not _inside_rounded(x, y, rad):
                        continue
                    c = _colour_at(x, y)
                    r += c[0]; g += c[1]; b += c[2]; a += 1
            n = ss * ss
            if a:
                r, g, b = r / a, g / a, b / a
                if grain and size >= 64:
                    k = 1 - rnd.random() * 0.06  # a little paper grain
                    r, g, b = r * k, g * k, b * k
            row += bytes((round(r * 255), round(g * 255), round(b * 255),
                          round(a / n * 255)))
        rows.append(bytes(row))
    return rows


def png(rows, size, alpha=True):
    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data +
                struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff))
    raw = bytearray()
    for row in rows:
        raw.append(0)
        if alpha:
            raw += row
        else:
            for i in range(0, len(row), 4):
                raw += row[i:i + 3]
    ihdr = struct.pack('>IIBBBBB', size, size, 8, 6 if alpha else 2, 0, 0, 0)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) +
            chunk(b'IDAT', zlib.compress(bytes(raw), 9)) + chunk(b'IEND', b''))


def ico(sizes, grain=True):
    """An .ico holding one PNG per size (Windows Vista and later)."""
    images = [png(render(s, grain=grain), s) for s in sizes]
    head = struct.pack('<HHH', 0, 1, len(sizes))
    offset = 6 + 16 * len(sizes)
    entries = b''
    for s, data in zip(sizes, images):
        entries += struct.pack('<BBBBHHII', s % 256, s % 256, 0, 0, 1, 32,
                               len(data), offset)
        offset += len(data)
    return head + entries + b''.join(images)


def write(path, data):
    path = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'wb') as f:
        f.write(data)
    print(path, len(data))


def main():
    iconset = 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    done = {}
    for name in sorted(os.listdir(os.path.join(ROOT, iconset))):
        m = re.fullmatch(r'Icon-App-([\d.]+)x[\d.]+@(\d)x\.png', name)
        if not m:
            continue
        size = round(float(m.group(1)) * int(m.group(2)))
        if size not in done:
            # iOS wants a full, opaque square: it rounds the corners itself.
            done[size] = png(render(size, rounded=False), size, alpha=False)
        write(f'{iconset}/{name}', done[size])
    # Android: the rounded icon itself (no adaptive layers), one per density.
    for density, size in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96),
                          ('xxhdpi', 144), ('xxxhdpi', 192)]:
        write(f'android/app/src/main/res/mipmap-{density}/ic_launcher.png',
              png(render(size), size))
    write('windows/runner/resources/app_icon.ico',
          ico([16, 20, 24, 32, 40, 48, 64, 128, 256]))
    # The tray is tiny: no grain, so the three colours stay clean.
    write('assets/tray/tray_icon.ico', ico([16, 20, 24, 32, 48], grain=False))


if __name__ == '__main__':
    main()
