"""Generates the 'Overhaul · Overprint' artboards for the SnyBy design canvas."""
import json, math, os, sys

ROOT = os.environ.get('SNYBY_CANVAS_OUT', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'out'))
os.makedirs(ROOT, exist_ok=True)

PINK, BLUE, ORANGE = '#EC9CC6', '#5A6FD8', '#F28C3B'
GOLD, TEAL, LILAC = '#F2C14E', '#4FB3A9', '#9B7BE8'
NAVY = '#1A1838'

PALS = [
    (PINK, BLUE, ORANGE),
    (GOLD, BLUE, PINK),
    (TEAL, PINK, ORANGE),
    (BLUE, LILAC, GOLD),
    (ORANGE, TEAL, BLUE),
    (PINK, GOLD, TEAL),
    (LILAC, ORANGE, PINK),
]
LAYOUTS = [
    [(37, 41, 23), (63, 41, 23), (50, 63, 23)],
    [(34, 50, 26), (66, 50, 26), (50, 50, 14)],
    [(40, 38, 28), (62, 62, 24), (30, 70, 14)],
    [(50, 34, 22), (36, 62, 22), (64, 62, 22)],
    [(30, 40, 20), (55, 52, 30), (74, 32, 14)],
    [(45, 45, 32), (68, 68, 18), (28, 74, 12)],
    [(50, 50, 30), (50, 50, 18), (50, 50, 7)],
]

_uid = [0]


def uid(p):
    _uid[0] += 1
    return f'{p}{_uid[0]}'


def art(size, i, *, bg=NAVY, blend='screen', radius=0, grain=False,
        offset=0, opacity=0.9, round_=False):
    """An overprint cover: three ink circles on a ground."""
    pal = PALS[i % len(PALS)]
    lay = LAYOUTS[i % len(LAYOUTS)]
    clip = uid('c')
    parts = [f'<svg width="{size}" height="{size}" viewBox="0 0 100 100" '
             f'xmlns="http://www.w3.org/2000/svg" aria-hidden="true" '
             f'style="display:block;flex:none">']
    shape = (f'<circle cx="50" cy="50" r="50"/>' if round_ else
             f'<rect width="100" height="100" rx="{radius}"/>')
    parts.append(f'<defs><clipPath id="{clip}">{shape}</clipPath>')
    if grain:
        f = uid('g')
        parts.append(f'<filter id="{f}"><feTurbulence type="fractalNoise" '
                     f'baseFrequency="1.1" numOctaves="2" seed="4"/>'
                     f'<feColorMatrix values="0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  '
                     f'0 0 0 .5 0"/></filter>')
    parts.append('</defs>')
    parts.append(f'<g clip-path="url(#{clip})"><rect width="100" height="100" fill="{bg}"/>')
    parts.append('<g style="isolation:isolate">')
    for k, ((cx, cy, r), col) in enumerate(zip(lay, pal)):
        dx = offset if k == 0 else (-offset if k == 1 else 0)
        parts.append(f'<circle cx="{cx + dx}" cy="{cy}" r="{r}" fill="{col}" '
                     f'style="mix-blend-mode:{blend}" opacity="{opacity}"/>')
    parts.append('</g>')
    if grain:
        parts.append(f'<rect width="100" height="100" filter="url(#{f})" opacity="0.14"/>')
    parts.append('</g></svg>')
    return ''.join(parts)


def logo(size, bg=NAVY, blend='screen'):
    return art(size, 0, bg=bg, blend=blend, radius=22.5, grain=size >= 40)


# ---- icons (stroke) -------------------------------------------------------
def icon(name, size=18, color='currentColor', sw=1.8):
    p = {
        'library': '<path d="M4 5v14M8 5v14"/><path d="M12 5.5l4-1 3.5 14-4 1z"/>',
        'search': '<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>',
        'download': '<path d="M12 4v11"/><path d="M7 10.5l5 5 5-5"/><path d="M5 20h14"/>',
        'sync': '<path d="M4.5 12a7.5 7.5 0 0 1 13-5.1L20 9"/><path d="M20 4v5h-5"/><path d="M19.5 12a7.5 7.5 0 0 1-13 5.1L4 15"/><path d="M4 20v-5h5"/>',
        'settings': '<circle cx="12" cy="12" r="3"/><path d="M12 2.8v2.4M12 18.8v2.4M2.8 12h2.4M18.8 12h2.4M5.5 5.5l1.7 1.7M16.8 16.8l1.7 1.7M5.5 18.5l1.7-1.7M16.8 7.2l1.7-1.7"/>',
        'stats': '<path d="M5 20V11M12 20V4M19 20v-6"/>',
        'play': '<path d="M8 5.5v13l10.5-6.5z" fill="COLOR" stroke="none"/>',
        'pause': '<path d="M8 5h3v14H8zM13 5h3v14h-3z" fill="COLOR" stroke="none"/>',
        'prev': '<path d="M18 6v12l-8.5-6z" fill="COLOR" stroke="none"/><path d="M6.5 6v12"/>',
        'next': '<path d="M6 6v12l8.5-6z" fill="COLOR" stroke="none"/><path d="M17.5 6v12"/>',
        'shuffle': '<path d="M4 7h3.5c4 0 5 10 9 10H20"/><path d="M4 17h3.5c1.6 0 2.6-1.6 3.4-3.4M13.1 10.4C13.9 8.6 14.9 7 16.5 7H20"/><path d="M17.5 4.5L20 7l-2.5 2.5M17.5 14.5L20 17l-2.5 2.5"/>',
        'repeat': '<path d="M5 11V9a2 2 0 0 1 2-2h12"/><path d="M16 4l3 3-3 3"/><path d="M19 13v2a2 2 0 0 1-2 2H5"/><path d="M8 20l-3-3 3-3"/>',
        'heart': '<path d="M12 19.5s-7.5-4.4-7.5-10A4.3 4.3 0 0 1 12 7a4.3 4.3 0 0 1 7.5 2.5c0 5.6-7.5 10-7.5 10z"/>',
        'heartfill': '<path d="M12 19.5s-7.5-4.4-7.5-10A4.3 4.3 0 0 1 12 7a4.3 4.3 0 0 1 7.5 2.5c0 5.6-7.5 10-7.5 10z" fill="COLOR"/>',
        'queue': '<path d="M4 6h12M4 12h12M4 18h8"/><path d="M17 15v6l4-3z" fill="COLOR" stroke="none"/>',
        'volume': '<path d="M4 9.5h3.5L12 6v12l-4.5-3.5H4z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/>',
        'eq': '<path d="M6 4v16M12 4v16M18 4v16"/><circle cx="6" cy="14" r="2" fill="COLOR"/><circle cx="12" cy="8" r="2" fill="COLOR"/><circle cx="18" cy="16" r="2" fill="COLOR"/>',
        'chevdown': '<path d="M6 9.5l6 6 6-6"/>',
        'more': '<circle cx="5.5" cy="12" r="1.4" fill="COLOR" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="COLOR" stroke="none"/><circle cx="18.5" cy="12" r="1.4" fill="COLOR" stroke="none"/>',
        'device': '<rect x="7" y="3" width="10" height="18" rx="2.5"/><path d="M11 17.5h2"/>',
        'lyrics': '<path d="M5 6h14M5 11h14M5 16h9"/>',
        'wave': '<path d="M5 15v-6M9 18V6M13 15V9M17 17V7"/>',
        'plus': '<path d="M12 5v14M5 12h14"/>',
        'moon': '<path d="M19.5 14.5A7.5 7.5 0 0 1 9.5 4.5a7.5 7.5 0 1 0 10 10z"/>',
    }[name].replace('COLOR', color)
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" '
            f'stroke="{color}" stroke-width="{sw}" stroke-linecap="round" '
            f'stroke-linejoin="round" aria-hidden="true" style="display:block;flex:none">{p}</svg>')


TRACKS = [
    # n, title, artist, album, added, time, cover
    (4506, 'Sparkle', 'RADWIMPS', 'Your Name.', 'Today', '8:54', 0),
    (4507, 'Brave Shine', 'Aimer', 'DAWN', 'Today', '4:00', 1),
    (4508, 'This game', 'Konomi Suzuki', 'This game', 'Yesterday', '4:11', 2),
    (4509, 'veil', 'Keina Suda', 'veil', 'Yesterday', '3:42', 3),
    (4510, 'Great Days', 'Karen Aoki & Daisuke Hasegawa', 'Great Days', '8 Dec', '4:37', 4),
    (4511, 'Kaikai Kitan', 'Eve', 'Kaikai Kitan', '8 Dec', '3:41', 5),
    (4512, 'unravel', 'TK from Ling tosite sigure', 'Fantastic Magic', '7 Dec', '3:59', 6),
]
ALBUMS = [
    ('Your Name.', 'RADWIMPS', 0), ('DAWN', 'Aimer', 1), ('Smile', 'Eve', 5),
    ('Fantastic Magic', 'TK from Ling tosite sigure', 6), ('veil', 'Keina Suda', 3),
]
PLAYLISTS = ['Late night', 'Anime openings', 'Focus', 'Road trip']

FONTS = ('<link rel="stylesheet" href="https://fonts.googleapis.com/css2?'
         'family=Inter:wght@400;500;600;700&amp;family=Sora:wght@400;600;700&amp;display=swap">')


def page(title, body, w, h, extra_css=''):
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>{title}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
{FONTS}
<style>
body{{margin:0}}
a{{color:inherit;text-decoration:none}}a:hover{{opacity:.85}}
button{{font:inherit;cursor:pointer}}
{extra_css}
</style>
</helmet>
{body}
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{w},"height":{h}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''


def write(name, html):
    with open(os.path.join(ROOT, name), 'w', encoding='utf-8', newline='\n') as f:
        f.write(html)
    print(name, len(html))


# =========================================================================
# A · Overprint Night
# =========================================================================
NIGHT = dict(bg='#07061A', side='#0A0920', surf='#131130', line='#1E1C40',
             text='#ECE9FF', muted='#8F8BB5', blue='#8496EE', prim=PINK,
             glow='box-shadow:0 0 0 6px rgba(236,156,198,.10),0 0 28px rgba(236,156,198,.45);',
             halo='box-shadow:0 0 70px rgba(90,111,216,.30);', op=0.78, artbg='#0D0B26',
             barglow='box-shadow:0 0 10px rgba(236,156,198,.7);')
EVENING = dict(bg='#12112A', side='#17153A', surf='#1F1C47', line='#2B2858',
               text='#F5F3FF', muted='#A9A6C9', blue='#93A3F7', prim=ORANGE,
               glow='', halo='', op=0.9, artbg=NAVY, barglow='')


def a_desktop(th=EVENING, name='OV-A-Library.dc.html', label='A'):
    bg, side, surf, line = th['bg'], th['side'], th['surf'], th['line']
    text, muted, blue = th['text'], th['muted'], th['blue']
    prim, glow, halo, op, artbg, barglow = th['prim'], th['glow'], th['halo'], th['op'], th['artbg'], th['barglow']
    night = th is NIGHT
    nav = [('library', 'Library', True, ''), ('search', 'Search', False, ''),
           ('download', 'Downloads', False, '3'), ('stats', 'Stats', False, ''),
           ('sync', 'Sync', False, ''), ('settings', 'Settings', False, '')]
    navh = []
    for ic, lab, active, badge in nav:
        st = (f'background:{surf};color:{text};' if active else f'color:{muted};')
        b = (f'<span style="margin-left:auto;min-width:20px;height:20px;border-radius:10px;'
             f'background:{prim};color:{NAVY};font-size:11px;font-weight:700;display:flex;'
             f'align-items:center;justify-content:center">{badge}</span>') if badge else ''
        bar = (f'<span style="position:absolute;left:0;top:10px;bottom:10px;width:3px;'
               f'border-radius:2px;background:{PINK}"></span>') if active else ''
        navh.append(f'<a href="#" style="position:relative;display:flex;align-items:center;gap:12px;'
                    f'height:40px;padding:0 12px;border-radius:10px;font-size:14px;font-weight:500;{st}">'
                    f'{bar}{icon(ic, 18)}<span>{lab}</span>{b}</a>')
    pls = ''.join(
        f'<a href="#" style="display:flex;align-items:center;gap:10px;height:34px;padding:0 12px;'
        f'border-radius:8px;font-size:13.5px;color:{muted}">{art(22, i + 2, radius=6, opacity=op, bg=artbg)}'
        f'<span>{n}</span></a>' for i, n in enumerate(PLAYLISTS))
    sidebar = f'''<nav aria-label="Main" style="width:232px;flex:none;box-sizing:border-box;padding:22px 14px;background:{side};border-right:1px solid {line};display:flex;flex-direction:column;gap:4px">
<div style="display:flex;align-items:center;gap:10px;padding:0 10px 18px">{logo(30)}<span style="font-family:Sora;font-weight:600;font-size:19px;color:{text}">SnyBy</span></div>
{''.join(navh)}
<div style="font-size:11px;font-weight:600;letter-spacing:.08em;text-transform:uppercase;color:{muted};padding:22px 12px 8px">Playlists</div>
{pls}
<div style="margin-top:auto;display:flex;align-items:center;gap:10px;padding:12px;border-radius:10px;background:{surf};font-size:12.5px;color:{muted}"><span style="width:8px;height:8px;border-radius:4px;background:{PINK}"></span>Synced · 2 devices</div>
</nav>'''

    recents = ''.join(
        f'<a href="#" style="display:flex;flex-direction:column;gap:8px;width:132px">'
        f'<span style="display:block;border-radius:12px;{halo}">{art(132, c, radius=12, grain=True, opacity=op, bg=artbg)}</span>'
        f'<span style="font-size:13.5px;font-weight:600;color:{text};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{t}</span>'
        f'<span style="font-size:12px;color:{muted};margin-top:-6px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{a}</span></a>'
        for t, a, c in ALBUMS)

    rows = []
    for k, (n, t, a, al, ad, tm, c) in enumerate(TRACKS):
        playing = k == 0
        tc = PINK if playing else text
        num = (f'<span style="display:flex">{icon("wave", 16, PINK, 2.2)}</span>' if playing
               else f'<span style="font-variant-numeric:tabular-nums">{n}</span>')
        rowbg = f'background:{surf};' if playing else ''
        rows.append(f'''<tr>
<td style="{rowbg}color:{muted};font-size:13px;padding:0 0 0 14px;height:46px;border-radius:10px 0 0 10px">{num}</td>
<td style="{rowbg}"><div style="display:flex;align-items:center;gap:12px">{art(34, c, radius=7, opacity=op, bg=artbg)}<span style="font-size:14px;font-weight:{600 if playing else 500};color:{tc}">{t}</span></div></td>
<td style="{rowbg}font-size:13.5px;color:{muted}">{a}</td>
<td style="{rowbg}font-size:13.5px;color:{muted}">{al}</td>
<td style="{rowbg}font-size:13px;color:{muted}">{ad}</td>
<td style="{rowbg}font-size:13px;color:{muted};text-align:right;padding-right:14px;font-variant-numeric:tabular-nums;border-radius:0 10px 10px 0">{tm}</td>
</tr>''')
    th = f'font-size:11.5px;font-weight:600;letter-spacing:.06em;text-transform:uppercase;color:{muted};text-align:left;height:32px;border-bottom:1px solid {line}'
    table = f'''<table class="tA" style="width:100%">
<thead><tr>
<th scope="col" style="width:7%;{th};padding-left:14px">#</th>
<th scope="col" style="width:30%;{th}">Title</th>
<th scope="col" style="width:25%;{th}">Artist</th>
<th scope="col" style="width:19%;{th}">Album</th>
<th scope="col" style="width:11%;{th}">Added</th>
<th scope="col" style="width:8%;{th};text-align:right;padding-right:14px">Time</th>
</tr></thead>
<tbody>
{''.join(rows)}
</tbody>
</table>'''

    tabs = ''.join(
        f'<a href="#" style="font-size:14px;font-weight:{600 if i == 0 else 500};padding:8px 2px;'
        f'color:{text if i == 0 else muted};border-bottom:2px solid {prim if i == 0 else "transparent"}">{t}</a>'
        for i, t in enumerate(['Tracks', 'Albums', 'Artists', 'Playlists']))
    main = f'''<main style="flex:1;min-width:0;box-sizing:border-box;padding:26px 36px 16px;display:flex;flex-direction:column;gap:18px">
<div style="display:flex;align-items:center;gap:16px">
<h1 style="margin:0;font-family:Sora;font-weight:600;font-size:32px;color:{text};letter-spacing:-.01em">Library</h1>
<span style="font-size:13px;color:{muted};margin-top:8px">4,512 songs · 312 albums</span>
<label style="margin-left:auto;display:flex;align-items:center;gap:8px;width:260px;height:40px;padding:0 14px;box-sizing:border-box;border-radius:20px;background:{surf};border:1px solid {line};color:{muted}">{icon('search', 16)}<input aria-label="Search the library" placeholder="Search the library" style="flex:1;min-width:0;background:none;border:0;outline:0;color:{text};font:14px Inter"></label>
<button style="display:flex;align-items:center;gap:8px;height:40px;padding:0 18px;border:0;border-radius:20px;background:{prim};{glow}color:{NAVY};font-size:14px;font-weight:600">{icon('shuffle', 16, NAVY, 2)}Shuffle all</button>
</div>
<div style="display:flex;gap:26px;border-bottom:1px solid {line}">{tabs}</div>
<section aria-label="Recently added" style="display:flex;flex-direction:column;gap:12px">
<div style="display:flex;align-items:baseline;gap:10px"><h2 style="margin:0;font-family:Sora;font-weight:600;font-size:17px;color:{text}">Recently added</h2><a href="#" style="font-size:12.5px;color:{blue}">See all</a></div>
<div style="display:flex;gap:22px">{recents}</div>
</section>
{table}
</main>'''

    sleep_d = (f'<button aria-label="Sleep timer, 30 minutes left" style="display:flex;align-items:center;gap:6px;height:30px;padding:0 10px;border:0;border-radius:15px;background:{surf};color:{PINK};font-size:12px;font-weight:600">{icon("moon", 15, PINK)}30 min</button>' if night else '')
    bar = f'''<footer style="height:84px;flex:none;box-sizing:border-box;padding:0 24px;background:{side};border-top:1px solid {line};display:flex;align-items:center;gap:24px">
<div style="display:flex;align-items:center;gap:12px;width:300px"><span style="display:block;border-radius:10px;{halo}">{art(52, 0, radius=10, grain=True, opacity=op, bg=artbg)}</span><div style="display:flex;flex-direction:column;gap:3px;min-width:0"><span style="font-size:14px;font-weight:600;color:{text}">Sparkle</span><span style="font-size:12.5px;color:{muted}">RADWIMPS · Your Name.</span></div><button aria-label="Favourite" style="margin-left:6px;background:none;border:0;padding:6px;color:{PINK}">{icon('heartfill', 18, PINK)}</button></div>
<div style="flex:1;display:flex;flex-direction:column;align-items:center;gap:8px">
<div style="display:flex;align-items:center;gap:18px;color:{muted}">
<button aria-label="Shuffle" style="background:none;border:0;padding:4px;color:{blue}">{icon('shuffle', 18, blue)}</button>
<button aria-label="Previous" style="background:none;border:0;padding:4px;color:{text}">{icon('prev', 20, text)}</button>
<button aria-label="Pause" style="width:42px;height:42px;border-radius:21px;border:0;background:{prim};{glow}display:flex;align-items:center;justify-content:center">{icon('pause', 20, NAVY)}</button>
<button aria-label="Next" style="background:none;border:0;padding:4px;color:{text}">{icon('next', 20, text)}</button>
<button aria-label="Repeat" style="background:none;border:0;padding:4px;color:{muted}">{icon('repeat', 18, muted)}</button>
</div>
<div style="display:flex;align-items:center;gap:10px;width:100%;max-width:520px;font-size:11.5px;color:{muted};font-variant-numeric:tabular-nums">3:12<div style="position:relative;flex:1;height:4px;border-radius:2px;background:{line}"><div style="position:absolute;left:0;top:0;bottom:0;width:36%;border-radius:2px;background:{PINK};{barglow}"></div><div style="position:absolute;left:36%;top:-4px;width:12px;height:12px;margin-left:-6px;border-radius:6px;background:{text}"></div></div>8:54</div>
</div>
<div style="width:300px;display:flex;align-items:center;justify-content:flex-end;gap:14px;color:{muted}">
<button aria-label="Equalizer" style="background:none;border:0;padding:4px;color:{muted}">{icon('eq', 18, muted)}</button>
<button aria-label="Queue" style="background:none;border:0;padding:4px;color:{muted}">{icon('queue', 18, muted)}</button>
{sleep_d}{icon('volume', 18, muted)}<div style="width:90px;height:4px;border-radius:2px;background:{line}"><div style="width:70%;height:4px;border-radius:2px;background:{muted}"></div></div>
</div>
</footer>'''

    body = f'''<div style="width:1280px;height:844px;display:flex;flex-direction:column;background:{bg};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden">
<div style="flex:1;min-height:0;display:flex">{sidebar}{main}</div>
{bar}
</div>'''
    css = ('.tA{border-collapse:separate;border-spacing:0 2px;overflow:clip}'
           '.tA td{padding:0 12px 0 0}')
    write(name, page(f'SnyBy overhaul {label} · Library (desktop)', body, 1280, 844, css))


def a_phone(th=EVENING, name='OV-A-NowPlaying.dc.html', label='A'):
    bg, surf, line = th['bg'], th['surf'], th['line']
    text, muted, blue = th['text'], th['muted'], th['blue']
    prim, glow, halo, op, artbg, barglow = th['prim'], th['glow'], th['halo'], th['op'], th['artbg'], th['barglow']
    night = th is NIGHT
    if night:
        chip = (f'<button aria-label="Sleep timer, 30 minutes left" style="display:flex;align-items:center;gap:8px;height:34px;padding:0 14px;border:0;border-radius:17px;background:{surf};color:{text};font-size:12.5px">{icon("moon", 16, PINK)}Sleep in 30 min</button>')
        stars = ('.stars{background-color:#07061A;background-image:'
                 'radial-gradient(1px 1px at 12% 8%,#ffffff99 50%,transparent 51%),'
                 'radial-gradient(1px 1px at 78% 5%,#ffffffaa 50%,transparent 51%),'
                 'radial-gradient(1.5px 1.5px at 90% 14%,#EC9CC6aa 50%,transparent 51%),'
                 'radial-gradient(1px 1px at 33% 3%,#ffffff77 50%,transparent 51%),'
                 'radial-gradient(1px 1px at 55% 11%,#93A3F7aa 50%,transparent 51%),'
                 'radial-gradient(1px 1px at 6% 52%,#ffffff66 50%,transparent 51%),'
                 'radial-gradient(1px 1px at 96% 60%,#ffffff77 50%,transparent 51%),'
                 'radial-gradient(1.5px 1.5px at 4% 88%,#F28C3B88 50%,transparent 51%),'
                 'radial-gradient(1px 1px at 92% 92%,#ffffff66 50%,transparent 51%)}')
    else:
        chip = f'<div style="display:flex;align-items:center;gap:8px;height:34px;padding:0 14px;border-radius:17px;background:{surf};font-size:12.5px;color:{text}">{icon("device", 16, PINK)}This iPhone</div>'
        stars = ''
    body = f'''<div class="{'stars' if night else ''}" style="width:390px;height:844px;box-sizing:border-box;padding:56px 24px 34px;{'' if night else 'background:' + bg + ';'}font-family:Inter,system-ui,sans-serif;color:{text};display:flex;flex-direction:column;gap:22px;overflow:hidden">
<div style="display:flex;align-items:center;justify-content:space-between">
<button aria-label="Close" style="width:44px;height:44px;border:0;border-radius:22px;background:{surf};display:flex;align-items:center;justify-content:center">{icon('chevdown', 20, text)}</button>
<div style="text-align:center"><div style="font-size:11px;font-weight:600;letter-spacing:.08em;text-transform:uppercase;color:{muted}">Playing from</div><div style="font-size:14px;font-weight:600;margin-top:2px">Anime openings</div></div>
<button aria-label="More" style="width:44px;height:44px;border:0;border-radius:22px;background:{surf};display:flex;align-items:center;justify-content:center">{icon('more', 20, text)}</button>
</div>
<div style="border-radius:22px;overflow:hidden;margin-top:6px;{halo}">{art(342, 0, radius=0, grain=True, opacity=op, bg=artbg)}</div>
<div style="display:flex;align-items:flex-start;gap:12px;margin-top:4px">
<div style="flex:1;min-width:0"><h1 style="margin:0;font-family:Sora;font-weight:600;font-size:26px;letter-spacing:-.01em">Sparkle</h1><div style="font-size:15px;color:{muted};margin-top:4px">RADWIMPS · Your Name.</div></div>
<button aria-label="Favourite" style="width:44px;height:44px;border:0;border-radius:22px;background:{surf};display:flex;align-items:center;justify-content:center">{icon('heartfill', 20, PINK)}</button>
</div>
<div style="display:flex;flex-direction:column;gap:8px">
<div style="position:relative;height:5px;border-radius:3px;background:{line}"><div style="position:absolute;left:0;top:0;bottom:0;width:36%;border-radius:3px;background:{PINK};{barglow}"></div><div style="position:absolute;left:36%;top:-5px;width:15px;height:15px;margin-left:-7px;border-radius:8px;background:{text}"></div></div>
<div style="display:flex;justify-content:space-between;font-size:12px;color:{muted};font-variant-numeric:tabular-nums"><span>3:12</span><span>8:54</span></div>
</div>
<div style="display:flex;align-items:center;justify-content:space-between">
<button aria-label="Shuffle" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('shuffle', 22, blue)}</button>
<button aria-label="Previous" style="width:52px;height:52px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('prev', 30, text)}</button>
<button aria-label="Pause" style="width:76px;height:76px;border:0;border-radius:38px;background:{prim};{glow}display:flex;align-items:center;justify-content:center">{icon('pause', 32, NAVY)}</button>
<button aria-label="Next" style="width:52px;height:52px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('next', 30, text)}</button>
<button aria-label="Repeat" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('repeat', 22, muted)}</button>
</div>
<div style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;color:{muted}">
<button aria-label="Equalizer" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('eq', 20, muted)}</button>
{chip}
<button aria-label="Queue" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('queue', 20, muted)}</button>
</div>
</div>'''
    write(name, page(f'SnyBy overhaul {label} · Now playing (iPhone)', body, 390, 844, stars))


# =========================================================================
# B · Riso Paper (light, printed)
# =========================================================================
PAPER = '#F4EFE6'


def b_desktop():
    bg, side, surf, line = PAPER, '#ECE5D8', '#E6DECF', '#D8CFBF'
    text, muted = NAVY, '#5A5677'
    pinkt = '#F7D4E5'
    navy_ink = NAVY
    nav = [('library', 'Library', True), ('search', 'Search', False), ('download', 'Downloads', False),
           ('stats', 'Stats', False), ('sync', 'Sync', False), ('settings', 'Settings', False)]
    navh = []
    for ic, lab, active in nav:
        st = (f'background:{navy_ink};color:{PAPER};' if active else f'color:{text};')
        navh.append(f'<a href="#" style="display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;'
                    f'border-radius:4px;font-size:14px;font-weight:500;{st}">{icon(ic, 18)}<span>{lab}</span></a>')
    pls = ''.join(
        f'<a href="#" style="display:flex;align-items:center;gap:10px;height:34px;padding:0 12px;font-size:13.5px;color:{text}">'
        f'{art(22, i + 2, bg=PAPER, blend="multiply", radius=2, opacity=0.85)}<span>{n}</span></a>'
        for i, n in enumerate(PLAYLISTS))
    sidebar = f'''<nav aria-label="Main" style="width:232px;flex:none;box-sizing:border-box;padding:22px 14px;background:{side};border-right:2px solid {navy_ink};display:flex;flex-direction:column;gap:4px">
<div style="display:flex;align-items:center;gap:10px;padding:0 10px 18px">{art(30, 0, bg=PAPER, blend='multiply', radius=6, opacity=0.9)}<span style="font-family:Sora;font-weight:700;font-size:19px;letter-spacing:.02em;color:{text};text-shadow:1.5px 1px 0 {PINK}">SnyBy</span></div>
{''.join(navh)}
<div style="font-family:Sora;font-size:11px;font-weight:700;letter-spacing:.14em;text-transform:uppercase;color:{muted};padding:22px 12px 8px">Playlists</div>
{pls}
<div style="margin-top:auto;padding:12px;border:1.5px dashed {navy_ink};border-radius:4px;font-size:12.5px;color:{text}">● Synced · 2 devices</div>
</nav>'''

    feature = f'''<section aria-label="Now spinning" style="display:flex;gap:24px;align-items:stretch;padding:18px;border:2px solid {navy_ink};border-radius:4px;background:{surf}">
<div style="flex:none">{art(150, 0, bg=PAPER, blend='multiply', radius=2, grain=True, offset=2, opacity=0.88)}</div>
<div style="display:flex;flex-direction:column;gap:8px;min-width:0;flex:1">
<div style="font-family:Sora;font-size:11px;font-weight:700;letter-spacing:.14em;text-transform:uppercase;color:{muted}">Album of the week · from your plays</div>
<h2 style="margin:0;font-family:Sora;font-weight:700;font-size:34px;letter-spacing:-.01em;color:{text};text-shadow:2px 1.5px 0 {PINK}">Your Name.</h2>
<div style="font-size:14px;color:{muted}">RADWIMPS · 2016 · 27 songs · 1 h 11 min</div>
<div style="display:flex;gap:10px;margin-top:auto">
<button style="display:flex;align-items:center;gap:8px;height:40px;padding:0 18px;border:0;border-radius:4px;background:{navy_ink};color:{PAPER};font-size:14px;font-weight:600">{icon('play', 16, PAPER)}Play</button>
<button style="display:flex;align-items:center;gap:8px;height:40px;padding:0 16px;border:2px solid {navy_ink};border-radius:4px;background:none;color:{text};font-size:14px;font-weight:600">{icon('shuffle', 16, NAVY)}Shuffle</button>
</div></div>
<div style="width:190px;flex:none;display:flex;flex-direction:column;gap:6px;border-left:1.5px dashed {navy_ink};padding-left:18px;font-size:12.5px;color:{muted}">
<div style="font-family:Sora;font-size:11px;font-weight:700;letter-spacing:.14em;text-transform:uppercase">Inks of this record</div>
<div style="display:flex;gap:6px;margin-top:4px"><span style="width:28px;height:28px;border-radius:14px;background:{PINK}"></span><span style="width:28px;height:28px;border-radius:14px;background:{BLUE}"></span><span style="width:28px;height:28px;border-radius:14px;background:{ORANGE}"></span></div>
<div style="margin-top:6px">Each album gets its own three-ink cover when it has no artwork.</div>
</div>
</section>'''

    rows = []
    for k, (n, t, a, al, ad, tm, c) in enumerate(TRACKS):
        playing = k == 0
        rb = f'background:{pinkt};' if playing else ''
        num = icon('wave', 16, NAVY, 2.2) if playing else f'<span style="font-variant-numeric:tabular-nums">{n}</span>'
        rows.append(f'''<tr>
<td style="{rb}color:{muted};font-size:13px;padding-left:12px;height:44px">{num}</td>
<td style="{rb}"><div style="display:flex;align-items:center;gap:12px">{art(32, c, bg=PAPER, blend='multiply', radius=2, opacity=0.88)}<span style="font-size:14px;font-weight:{700 if playing else 500};color:{text}">{t}</span></div></td>
<td style="{rb}font-size:13.5px;color:{muted}">{a}</td>
<td style="{rb}font-size:13.5px;color:{muted}">{al}</td>
<td style="{rb}font-size:13px;color:{muted}">{ad}</td>
<td style="{rb}font-size:13px;color:{muted};text-align:right;padding-right:12px;font-variant-numeric:tabular-nums">{tm}</td>
</tr>''')
    th = (f'font-family:Sora;font-size:11px;font-weight:700;letter-spacing:.12em;text-transform:uppercase;'
          f'color:{text};text-align:left;height:32px;border-bottom:2px solid {navy_ink}')
    table = f'''<table class="tB" style="width:100%">
<thead><tr>
<th scope="col" style="width:7%;{th};padding-left:12px">No.</th>
<th scope="col" style="width:30%;{th}">Title</th>
<th scope="col" style="width:25%;{th}">Artist</th>
<th scope="col" style="width:19%;{th}">Album</th>
<th scope="col" style="width:11%;{th}">Added</th>
<th scope="col" style="width:8%;{th};text-align:right;padding-right:12px">Time</th>
</tr></thead>
<tbody>
{''.join(rows)}
</tbody>
</table>'''
    tabs = ''.join(
        f'<a href="#" style="font-family:Sora;font-size:13px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;'
        f'padding:7px 12px;border-radius:4px;{"background:" + NAVY + ";color:" + PAPER if i == 0 else "color:" + text}">{t}</a>'
        for i, t in enumerate(['Tracks', 'Albums', 'Artists', 'Playlists']))
    main = f'''<main style="flex:1;min-width:0;box-sizing:border-box;padding:24px 34px 14px;display:flex;flex-direction:column;gap:16px">
<div style="display:flex;align-items:center;gap:14px">
<h1 style="margin:0;font-family:Sora;font-weight:700;font-size:30px;letter-spacing:.01em;color:{text};text-shadow:2px 1.5px 0 {BLUE}">LIBRARY</h1>
<div style="display:flex;gap:4px;margin-left:12px">{tabs}</div>
<label style="margin-left:auto;display:flex;align-items:center;gap:8px;width:240px;height:40px;padding:0 12px;box-sizing:border-box;border:2px solid {navy_ink};border-radius:4px;background:{PAPER};color:{muted}">{icon('search', 16, NAVY)}<input aria-label="Search the library" placeholder="Search 4,512 songs" style="flex:1;min-width:0;background:none;border:0;outline:0;color:{text};font:14px Inter"></label>
</div>
{feature}
{table}
</main>'''
    bar = f'''<footer style="height:84px;flex:none;box-sizing:border-box;padding:0 24px;background:{navy_ink};color:{PAPER};display:flex;align-items:center;gap:24px">
<div style="display:flex;align-items:center;gap:12px;width:300px">{art(52, 0, bg=PAPER, blend='multiply', radius=2, opacity=0.88)}<div style="display:flex;flex-direction:column;gap:3px"><span style="font-size:14px;font-weight:600">Sparkle</span><span style="font-size:12.5px;color:#C9C5E0">RADWIMPS · Your Name.</span></div><button aria-label="Favourite" style="margin-left:6px;background:none;border:0;padding:6px">{icon('heartfill', 18, PINK)}</button></div>
<div style="flex:1;display:flex;flex-direction:column;align-items:center;gap:8px">
<div style="display:flex;align-items:center;gap:18px">
<button aria-label="Shuffle" style="background:none;border:0;padding:4px">{icon('shuffle', 18, '#C9C5E0')}</button>
<button aria-label="Previous" style="background:none;border:0;padding:4px">{icon('prev', 20, PAPER)}</button>
<button aria-label="Pause" style="width:42px;height:42px;border-radius:4px;border:0;background:{PINK};display:flex;align-items:center;justify-content:center">{icon('pause', 20, NAVY)}</button>
<button aria-label="Next" style="background:none;border:0;padding:4px">{icon('next', 20, PAPER)}</button>
<button aria-label="Repeat" style="background:none;border:0;padding:4px">{icon('repeat', 18, '#C9C5E0')}</button>
</div>
<div style="display:flex;align-items:center;gap:10px;width:100%;max-width:520px;font-size:11.5px;color:#C9C5E0;font-variant-numeric:tabular-nums">3:12<div style="flex:1;height:6px;background:repeating-linear-gradient(90deg,#3A3766 0 3px,transparent 3px 5px)"><div style="width:36%;height:6px;background:repeating-linear-gradient(90deg,{PINK} 0 3px,transparent 3px 5px)"></div></div>8:54</div>
</div>
<div style="width:300px;display:flex;align-items:center;justify-content:flex-end;gap:14px">
<button aria-label="Equalizer" style="background:none;border:0;padding:4px">{icon('eq', 18, '#C9C5E0')}</button>
<button aria-label="Queue" style="background:none;border:0;padding:4px">{icon('queue', 18, '#C9C5E0')}</button>
{icon('volume', 18, '#C9C5E0')}<div style="width:90px;height:6px;background:repeating-linear-gradient(90deg,#3A3766 0 3px,transparent 3px 5px)"><div style="width:70%;height:6px;background:repeating-linear-gradient(90deg,{PAPER} 0 3px,transparent 3px 5px)"></div></div>
</div>
</footer>'''
    body = f'''<div style="width:1280px;height:844px;display:flex;flex-direction:column;background:{bg};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden">
<div style="flex:1;min-height:0;display:flex">{sidebar}{main}</div>
{bar}
</div>'''
    css = (f'.tB{{border-collapse:separate;border-spacing:0;overflow:clip}}'
           f'.tB td{{padding:0 12px 0 0;border-bottom:1px dashed {line}}}'
           f'.tB tbody tr:last-child td{{border-bottom:0}}')
    write('OV-B-Library.dc.html', page('SnyBy overhaul B · Library (desktop)', body, 1280, 844, css))


def b_phone():
    text, muted, line = NAVY, '#5A5677', '#D8CFBF'
    body = f'''<div style="width:390px;height:844px;box-sizing:border-box;padding:56px 24px 34px;background:{PAPER};font-family:Inter,system-ui,sans-serif;color:{text};display:flex;flex-direction:column;gap:20px;overflow:hidden">
<div style="display:flex;align-items:center;justify-content:space-between">
<button aria-label="Close" style="width:44px;height:44px;border:2px solid {NAVY};border-radius:4px;background:none;display:flex;align-items:center;justify-content:center">{icon('chevdown', 20, NAVY)}</button>
<div style="text-align:center;font-family:Sora;font-size:11px;font-weight:700;letter-spacing:.14em;text-transform:uppercase">Side A · Anime openings</div>
<button aria-label="More" style="width:44px;height:44px;border:2px solid {NAVY};border-radius:4px;background:none;display:flex;align-items:center;justify-content:center">{icon('more', 20, NAVY)}</button>
</div>
<div style="padding:12px;border:2px solid {NAVY};border-radius:4px;background:#ECE5D8">{art(300, 0, bg=PAPER, blend='multiply', radius=0, grain=True, offset=2.5, opacity=0.88)}</div>
<div>
<div style="font-family:Sora;font-size:11px;font-weight:700;letter-spacing:.14em;text-transform:uppercase;color:{muted}">Track 01 of 27</div>
<h1 style="margin:4px 0 0;font-family:Sora;font-weight:700;font-size:34px;letter-spacing:-.01em;text-shadow:2px 1.5px 0 {PINK}">Sparkle</h1>
<div style="display:flex;align-items:center;justify-content:space-between;margin-top:2px"><span style="font-size:15px;color:{muted}">RADWIMPS · Your Name.</span><button aria-label="Favourite" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('heartfill', 22, '#D6589A')}</button></div>
</div>
<div style="display:flex;flex-direction:column;gap:8px">
<div style="height:8px;background:repeating-linear-gradient(90deg,{line} 0 4px,transparent 4px 7px)"><div style="width:36%;height:8px;background:repeating-linear-gradient(90deg,{NAVY} 0 4px,transparent 4px 7px)"></div></div>
<div style="display:flex;justify-content:space-between;font-size:12px;color:{muted};font-variant-numeric:tabular-nums"><span>3:12</span><span>8:54</span></div>
</div>
<div style="display:flex;align-items:center;justify-content:space-between">
<button aria-label="Shuffle" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('shuffle', 22, NAVY)}</button>
<button aria-label="Previous" style="width:52px;height:52px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('prev', 30, NAVY)}</button>
<button aria-label="Pause" style="width:76px;height:76px;border:0;border-radius:4px;background:{NAVY};box-shadow:4px 4px 0 {PINK};display:flex;align-items:center;justify-content:center">{icon('pause', 32, PAPER)}</button>
<button aria-label="Next" style="width:52px;height:52px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('next', 30, NAVY)}</button>
<button aria-label="Repeat" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('repeat', 22, muted)}</button>
</div>
<div style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;border-top:1.5px dashed {NAVY};padding-top:10px">
<button aria-label="Equalizer" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('eq', 20, NAVY)}</button>
<span style="display:flex;align-items:center;gap:8px;font-size:12.5px;font-weight:600">{icon('device', 16, NAVY)}This iPhone</span>
<button aria-label="Queue" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('queue', 20, NAVY)}</button>
</div>
</div>'''
    write('OV-B-NowPlaying.dc.html', page('SnyBy overhaul B · Now playing (iPhone)', body, 390, 844))


# =========================================================================
# C · Three rooms (circles, one ink per section)
# =========================================================================
def c_desktop():
    bg, rail, surf, line = '#0E0D22', '#141231', '#1C1A40', '#2A2756'
    text, muted, bluet = '#F5F3FF', '#A9A6C9', '#93A3F7'
    rooms = [('library', 'Library', BLUE, True), ('search', 'Search', ORANGE, False),
             ('download', 'Downloads', ORANGE, False), ('stats', 'Stats', PINK, False),
             ('sync', 'Sync', PINK, False), ('settings', 'Settings', None, False)]
    railh = []
    for ic, lab, ink, active in rooms:
        if active:
            st = f'background:{ink};'
            col = '#FFFFFF'
        else:
            st = f'border:1.5px solid {line};'
            col = muted
        dot = (f'<span style="position:absolute;right:2px;top:2px;width:9px;height:9px;border-radius:5px;background:{ink};border:2px solid {rail}"></span>'
               if ink and not active else '')
        railh.append(f'<a href="#" aria-label="{lab}" style="display:flex;flex-direction:column;align-items:center;gap:5px;font-size:10.5px;color:{text if active else muted}">'
                     f'<span style="position:relative;width:44px;height:44px;border-radius:22px;box-sizing:border-box;display:flex;align-items:center;justify-content:center;{st}">{icon(ic, 19, col)}{dot}</span>{lab}</a>')
    sidebar = f'''<nav aria-label="Main" style="width:84px;flex:none;box-sizing:border-box;padding:20px 0;background:{rail};border-right:1px solid {line};display:flex;flex-direction:column;align-items:center;gap:16px">
<div style="padding-bottom:8px">{logo(38)}</div>
{''.join(railh)}
</nav>'''

    records = ''.join(
        f'''<a href="#" style="display:flex;flex-direction:column;align-items:center;gap:8px;width:136px">
<span style="position:relative;width:136px;height:136px;border-radius:68px;background:#08071A;display:flex;align-items:center;justify-content:center;box-shadow:inset 0 0 0 1px {line}">
<span style="position:absolute;inset:8px;border-radius:60px;box-shadow:inset 0 0 0 1px #1E1C3E,inset 0 0 0 10px #0B0A20,inset 0 0 0 11px #1E1C3E,inset 0 0 0 22px #0B0A20,inset 0 0 0 23px #1E1C3E"></span>
<span style="position:relative">{art(70, c, round_=True)}</span></span>
<span style="font-size:13.5px;font-weight:600;color:{text};max-width:136px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{t}</span>
<span style="font-size:12px;color:{muted};margin-top:-6px;max-width:136px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{a}</span></a>'''
        for t, a, c in ALBUMS)

    rows = []
    for k, (n, t, a, al, ad, tm, c) in enumerate(TRACKS):
        playing = k == 0
        num = icon('wave', 16, PINK, 2.2) if playing else f'<span style="font-variant-numeric:tabular-nums">{n}</span>'
        rows.append(f'''<tr>
<td style="color:{muted};font-size:13px;padding-left:14px;height:44px">{num}</td>
<td><div style="display:flex;align-items:center;gap:12px">{art(32, c, round_=True)}<span style="font-size:14px;font-weight:{600 if playing else 500};color:{PINK if playing else text}">{t}</span></div></td>
<td style="font-size:13.5px;color:{muted}">{a}</td>
<td style="font-size:13.5px;color:{muted}">{al}</td>
<td style="font-size:13px;color:{muted};text-align:right;padding-right:14px;font-variant-numeric:tabular-nums">{tm}</td>
</tr>''')
    th = f'font-size:11.5px;font-weight:600;letter-spacing:.06em;text-transform:uppercase;color:{muted};text-align:left;height:30px;border-bottom:1px solid {line}'
    table = f'''<table class="tC" style="width:100%">
<thead><tr>
<th scope="col" style="width:8%;{th};padding-left:14px">#</th>
<th scope="col" style="width:34%;{th}">Title</th>
<th scope="col" style="width:28%;{th}">Artist</th>
<th scope="col" style="width:21%;{th}">Album</th>
<th scope="col" style="width:9%;{th};text-align:right;padding-right:14px">Time</th>
</tr></thead>
<tbody>
{''.join(rows)}
</tbody>
</table>'''
    chips = ''.join(
        f'<a href="#" style="height:34px;padding:0 16px;display:flex;align-items:center;border-radius:17px;font-size:13.5px;font-weight:600;'
        f'{"background:" + BLUE + ";color:#FFFFFF" if i == 0 else "border:1.5px solid " + line + ";color:" + muted}">{t}</a>'
        for i, t in enumerate(['Albums', 'Tracks', 'Artists', 'Playlists']))
    main = f'''<main style="flex:1;min-width:0;box-sizing:border-box;padding:28px 40px 16px;display:flex;flex-direction:column;gap:20px">
<div style="display:flex;align-items:center;gap:14px">
<span style="width:14px;height:14px;border-radius:7px;background:{BLUE}"></span>
<h1 style="margin:0;font-family:Sora;font-weight:700;font-size:40px;letter-spacing:-.02em;color:{text}">Library</h1>
<div style="display:flex;gap:8px;margin-left:18px">{chips}</div>
<label style="margin-left:auto;display:flex;align-items:center;gap:8px;width:250px;height:42px;padding:0 16px;box-sizing:border-box;border-radius:21px;background:{surf};color:{muted}">{icon('search', 16)}<input aria-label="Search the library" placeholder="Search 4,512 songs" style="flex:1;min-width:0;background:none;border:0;outline:0;color:{text};font:14px Inter"></label>
</div>
<div style="display:flex;gap:26px">{records}</div>
<div style="display:flex;align-items:baseline;gap:10px;margin-top:2px"><h2 style="margin:0;font-family:Sora;font-weight:600;font-size:17px">Recently added songs</h2><a href="#" style="font-size:12.5px;color:{bluet}">See all 4,512</a></div>
{table}
</main>'''

    # circular progress around the play button
    r = 27
    circ = 2 * 3.14159 * r
    ring = f'''<span style="position:relative;width:64px;height:64px;display:flex;align-items:center;justify-content:center">
<svg width="64" height="64" viewBox="0 0 64 64" aria-hidden="true" style="position:absolute;inset:0"><circle cx="32" cy="32" r="{r}" fill="none" stroke="{line}" stroke-width="4"/><circle cx="32" cy="32" r="{r}" fill="none" stroke="{PINK}" stroke-width="4" stroke-linecap="round" stroke-dasharray="{circ * 0.36:.1f} {circ:.1f}" transform="rotate(-90 32 32)"/></svg>
<button aria-label="Pause" style="position:relative;width:46px;height:46px;border-radius:23px;border:0;background:{text};display:flex;align-items:center;justify-content:center">{icon('pause', 20, NAVY)}</button></span>'''
    bar = f'''<footer style="height:88px;flex:none;box-sizing:border-box;padding:0 28px 0 24px;background:{rail};border-top:1px solid {line};display:flex;align-items:center;gap:22px">
<span style="display:flex">{art(56, 0, round_=True, grain=True)}</span>
<div style="display:flex;flex-direction:column;gap:3px;width:220px"><span style="font-size:14.5px;font-weight:600;color:{text}">Sparkle</span><span style="font-size:12.5px;color:{muted}">RADWIMPS · 3:12 of 8:54</span></div>
<div style="display:flex;align-items:center;gap:14px;margin-left:auto;margin-right:auto">
<button aria-label="Shuffle" style="width:40px;height:40px;border-radius:20px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('shuffle', 17, bluet)}</button>
<button aria-label="Previous" style="width:40px;height:40px;border-radius:20px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('prev', 18, text)}</button>
{ring}
<button aria-label="Next" style="width:40px;height:40px;border-radius:20px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('next', 18, text)}</button>
<button aria-label="Repeat" style="width:40px;height:40px;border-radius:20px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('repeat', 17, muted)}</button>
</div>
<div style="width:268px;display:flex;align-items:center;justify-content:flex-end;gap:10px">
<button aria-label="Favourite" style="width:40px;height:40px;border-radius:20px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('heartfill', 17, PINK)}</button>
<button aria-label="Equalizer" style="width:40px;height:40px;border-radius:20px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('eq', 17, muted)}</button>
<button aria-label="Queue" style="width:40px;height:40px;border-radius:20px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('queue', 17, muted)}</button>
<button aria-label="Volume" style="width:40px;height:40px;border-radius:20px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('volume', 17, muted)}</button>
</div>
</footer>'''
    body = f'''<div style="width:1280px;height:844px;display:flex;flex-direction:column;background:{bg};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden">
<div style="flex:1;min-height:0;display:flex">{sidebar}{main}</div>
{bar}
</div>'''
    css = ('.tC{border-collapse:separate;border-spacing:0;overflow:clip}'
           '.tC td{padding:0 12px 0 0;border-bottom:1px solid #1F1D45}'
           '.tC tbody tr:last-child td{border-bottom:0}')
    write('OV-C-Library.dc.html', page('SnyBy overhaul C · Library (desktop)', body, 1280, 844, css))


def c_phone():
    bg, surf, line = '#0E0D22', '#1C1A40', '#2A2756'
    text, muted, bluet = '#F5F3FF', '#A9A6C9', '#93A3F7'
    r = 158
    circ = 2 * 3.14159 * r
    disc = f'''<div style="position:relative;width:342px;height:342px;margin:0 auto">
<svg width="342" height="342" viewBox="0 0 342 342" aria-hidden="true" style="position:absolute;inset:0"><circle cx="171" cy="171" r="{r}" fill="none" stroke="{line}" stroke-width="6"/><circle cx="171" cy="171" r="{r}" fill="none" stroke="{PINK}" stroke-width="6" stroke-linecap="round" stroke-dasharray="{circ * 0.36:.1f} {circ:.1f}" transform="rotate(-90 171 171)"/></svg>
<div style="position:absolute;left:{171 + r * math.sin(math.radians(129.6)) - 9:.0f}px;top:{171 - r * math.cos(math.radians(129.6)) - 9:.0f}px;width:18px;height:18px;border-radius:9px;background:{text}"></div>
<div style="position:absolute;inset:26px;border-radius:50%;background:#08071A;box-shadow:inset 0 0 0 1px #1E1C3E,inset 0 0 0 18px #0B0A20,inset 0 0 0 19px #1E1C3E,inset 0 0 0 38px #0B0A20,inset 0 0 0 39px #1E1C3E;display:flex;align-items:center;justify-content:center">{art(170, 0, round_=True, grain=True)}</div>
</div>'''
    body = f'''<div style="width:390px;height:844px;box-sizing:border-box;padding:56px 24px 34px;background:{bg};font-family:Inter,system-ui,sans-serif;color:{text};display:flex;flex-direction:column;gap:22px;overflow:hidden">
<div style="display:flex;align-items:center;justify-content:space-between">
<button aria-label="Close" style="width:44px;height:44px;border:1.5px solid {line};border-radius:22px;background:none;display:flex;align-items:center;justify-content:center">{icon('chevdown', 20, text)}</button>
<div style="display:flex;align-items:center;gap:8px;height:34px;padding:0 14px;border-radius:17px;background:{surf};font-size:12.5px;font-weight:600"><span style="width:8px;height:8px;border-radius:4px;background:{PINK}"></span>Anime openings</div>
<button aria-label="More" style="width:44px;height:44px;border:1.5px solid {line};border-radius:22px;background:none;display:flex;align-items:center;justify-content:center">{icon('more', 20, text)}</button>
</div>
{disc}
<div style="text-align:center">
<h1 style="margin:0;font-family:Sora;font-weight:700;font-size:30px;letter-spacing:-.02em">Sparkle</h1>
<div style="font-size:15px;color:{muted};margin-top:4px">RADWIMPS · Your Name.</div>
<div style="font-size:12.5px;color:{muted};margin-top:8px;font-variant-numeric:tabular-nums"><span style="color:{PINK};font-weight:600">3:12</span> / 8:54</div>
</div>
<div style="display:flex;align-items:center;justify-content:space-between">
<button aria-label="Shuffle" style="width:48px;height:48px;border-radius:24px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('shuffle', 20, bluet)}</button>
<button aria-label="Previous" style="width:56px;height:56px;border-radius:28px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('prev', 24, text)}</button>
<button aria-label="Pause" style="width:80px;height:80px;border-radius:40px;border:0;background:{text};display:flex;align-items:center;justify-content:center">{icon('pause', 32, NAVY)}</button>
<button aria-label="Next" style="width:56px;height:56px;border-radius:28px;border:1.5px solid {line};background:none;display:flex;align-items:center;justify-content:center">{icon('next', 24, text)}</button>
<button aria-label="Favourite" style="width:48px;height:48px;border-radius:24px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('heartfill', 20, PINK)}</button>
</div>
<div style="margin-top:auto;display:flex;align-items:center;justify-content:center;gap:12px">
<button aria-label="Equalizer" style="width:44px;height:44px;border-radius:22px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('eq', 19, muted)}</button>
<div style="display:flex;align-items:center;gap:8px;height:44px;padding:0 16px;border-radius:22px;background:{surf};font-size:12.5px">{icon('device', 16, PINK)}This iPhone</div>
<button aria-label="Queue" style="width:44px;height:44px;border-radius:22px;border:0;background:{surf};display:flex;align-items:center;justify-content:center">{icon('queue', 19, muted)}</button>
</div>
</div>'''
    write('OV-C-NowPlaying.dc.html', page('SnyBy overhaul C · Now playing (iPhone)', body, 390, 844))


if __name__ == '__main__':
    only = sys.argv[1:]
    if only == ['night']:
        a_desktop(NIGHT, 'OV-N-Library.dc.html', 'A Night')
        a_phone(NIGHT, 'OV-N-NowPlaying.dc.html', 'A Night')
    else:
        for f in (a_desktop, a_phone, b_desktop, b_phone, c_desktop, c_phone):
            f()
