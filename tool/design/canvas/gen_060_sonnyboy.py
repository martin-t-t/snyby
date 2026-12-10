"""0.6.0 'Sonny Boy night' artboards for the SnyBy design canvas."""
import os, random, urllib.parse
import gen_overhaul as gen
from gen_overhaul import icon as _icon, write, TRACKS, ALBUMS, PLAYLISTS, PINK, BLUE, ORANGE, NAVY

def icon(name, size=18, color='currentColor', sw=1.8):
    extra = {
        'upload': '<path d="M12 16V5"/><path d="M7 9.5l5-5 5 5"/><path d="M5 20h14"/>',
        'back': '<path d="M15 5l-7 7 7 7"/>',
        'chev': '<path d="M9 5l7 7-7 7"/>',
        'pc': '<rect x="3" y="4.5" width="18" height="12" rx="2"/><path d="M9 20h6M12 16.5V20"/>',
        'x': '<path d="M6 6l12 12M18 6L6 18"/>',
    }
    if name in extra:
        return (f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" '
                f'stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" '
                f'style="display:block;flex:none">{extra[name]}</svg>')
    return _icon(name, size, color, sw)


FONTS6 = ('<link rel="stylesheet" href="https://fonts.googleapis.com/css2?'
          'family=Inter:wght@400;500;600;700&amp;family=Cormorant+Garamond:ital,wght@0,300;0,400;0,500;1,300;1,400&amp;display=swap">')
gen.FONTS = FONTS6
page = gen.page
SERIF = "'Cormorant Garamond',Georgia,serif"


def hx(c):
    c = c.lstrip('#')
    return tuple(int(c[i:i + 2], 16) for i in (0, 2, 4))


def tohex(t):
    return '#%02X%02X%02X' % tuple(max(0, min(255, round(v))) for v in t)


def mul(a, b):
    """Overprint: two inks printed on each other (multiply)."""
    return tohex(x * y / 255 for x, y in zip(hx(a), hx(b)))


def dim(c, k):
    return tohex(v * k for v in hx(c))


INKS = [PINK, BLUE, ORANGE]
# Cover sets: (ground ink, ink 1, ink 2)
SETS = [(BLUE, ORANGE, PINK), (ORANGE, BLUE, PINK), (PINK, BLUE, ORANGE),
        (BLUE, PINK, ORANGE), (ORANGE, PINK, BLUE), (PINK, ORANGE, BLUE),
        ('#4FB3A9', PINK, ORANGE)]

_u = [0]


def uid(p):
    _u[0] += 1
    return f'{p}{_u[0]}'


def texture(color='#FFFFFF', opacity=0.05, seed=1, w=220, h=96):
    """Micro-text texture: rows of tiny letters, as on the covers."""
    rnd = random.Random(seed)
    words = ('sonny boy snyby night ink paper drift sparkle veil unravel days '
             'shine game kaikai kitan dawn smile magic dream sky hole school').split()
    lines = []
    for y in range(6, h, 6):
        s = ' '.join(rnd.choice(words) for _ in range(30))
        lines.append(f'<text x="-{rnd.randint(0, 40)}" y="{y}">{s}</text>')
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}">'
           f'<g font-family="Georgia,serif" font-size="4.6" fill="{color}" fill-opacity="{opacity}" '
           f'letter-spacing=".4">{"".join(lines)}</g></svg>')
    return 'url("data:image/svg+xml,' + urllib.parse.quote(svg) + '")'


def figure(x, w, h, top, rx=None):
    """An abstract standing figure: a tall pill (head) + body block."""
    rx = rx if rx is not None else w / 2
    return f'M{x},{top + rx} a{rx},{rx} 0 0 1 {w},0 V{h} H{x} Z'


def sb_art(size, i, *, radius=0, shadows=True, k_ground=0.38):
    """Generated cover, Sonny Boy style: an ink ground, two flat figures
    whose overlap prints a third colour, and darker shadow figures."""
    g, a, b = SETS[i % len(SETS)]
    rnd = random.Random(i * 7 + 3)
    ground = dim(g, k_ground)
    shade = dim(g, k_ground * 0.72)
    clip, ca = uid('c'), uid('a')
    x1 = 22 + rnd.randint(-6, 6)
    x2 = x1 + 20 + rnd.randint(-4, 8)
    w1, w2 = 30 + rnd.randint(-4, 6), 28 + rnd.randint(-4, 6)
    t1, t2 = 26 + rnd.randint(-6, 8), 34 + rnd.randint(-6, 8)
    pa, pb = figure(x1, w1, 100, t1), figure(x2, w2, 100, t2)
    sh = ''
    if shadows:
        sh = (f'<path d="{figure(2, 22, 100, 14)}" fill="{shade}"/>'
              f'<path d="{figure(76, 24, 100, 20)}" fill="{shade}"/>')
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 100 100" xmlns="http://www.w3.org/2000/svg" '
            f'aria-hidden="true" style="display:block;flex:none">'
            f'<defs><clipPath id="{clip}"><rect width="100" height="100" rx="{radius}"/></clipPath>'
            f'<clipPath id="{ca}"><path d="{pa}"/></clipPath></defs>'
            f'<g clip-path="url(#{clip})"><rect width="100" height="100" fill="{ground}"/>{sh}'
            f'<path d="{pa}" fill="{dim(a, .92)}"/><path d="{pb}" fill="{dim(b, .92)}"/>'
            f'<path d="{pb}" clip-path="url(#{ca})" fill="{mul(dim(a, .92), dim(b, .92))}"/></g></svg>')


def trio(w, h, k=0.8, ground=None, anim=False):
    """Three overlapping figures (cover 1), overlaps printed."""
    p, b, o = dim(PINK, k), dim(BLUE, k), dim(ORANGE, k)
    f1 = figure(w * .06, w * .34, h, h * .22)
    f2 = figure(w * .28, w * .34, h, h * .06)
    f3 = figure(w * .52, w * .36, h, h * .16)
    c1, c2, c3 = uid('t'), uid('t'), uid('t')

    def sway(dx, dur):
        if not anim:
            return ''
        return (f'<animateTransform attributeName="transform" type="translate" '
                f'values="0 0;{dx} 0;0 0" dur="{dur}s" repeatCount="indefinite" '
                f'calcMode="spline" keySplines=".45 0 .55 1;.45 0 .55 1"/>')
    g1 = f'<path id="{c1}g" d="{f1}">{sway(w * .05, 14)}</path>'
    g2 = f'<path id="{c2}g" d="{f2}">{sway(-w * .04, 17)}</path>'
    g3 = f'<path id="{c3}g" d="{f3}">{sway(w * .03, 11)}</path>'
    bg = f'<rect width="{w}" height="{h}" fill="{ground}"/>' if ground else ''
    return (f'<svg width="{w}" height="{h}" viewBox="0 0 {w} {h}" xmlns="http://www.w3.org/2000/svg" aria-hidden="true" style="display:block">'
            f'<defs>{g1}{g2}{g3}<clipPath id="{c1}"><use href="#{c1}g"/></clipPath>'
            f'<clipPath id="{c3}"><use href="#{c3}g"/></clipPath></defs>{bg}'
            f'<use href="#{c1}g" fill="{p}"/><use href="#{c2}g" fill="{b}"/><use href="#{c3}g" fill="{o}"/>'
            f'<g clip-path="url(#{c1})"><use href="#{c2}g" fill="{mul(p, b)}"/></g>'
            f'<g clip-path="url(#{c3})"><use href="#{c2}g" fill="{mul(b, o)}"/></g></svg>')


def pen_line(w, color, sw=2):
    """A hand-drawn underline."""
    return (f'<svg width="{w}" height="8" viewBox="0 0 {w} 8" aria-hidden="true" style="display:block">'
            f'<path d="M1 5 C {w * .25} 2.5, {w * .5} 6.5, {w * .75} 4 S {w - 6} 3, {w - 1} 4.5" '
            f'fill="none" stroke="{color}" stroke-width="{sw}" stroke-linecap="round"/></svg>')


def mark(size=14):
    """Active marker: two overlapping inks."""
    p, b = PINK, BLUE
    r = size * .32
    c = uid('m')
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 {size} {size}" aria-hidden="true" style="display:block;flex:none">'
            f'<defs><clipPath id="{c}"><circle cx="{size * .36}" cy="{size / 2}" r="{r}"/></clipPath></defs>'
            f'<circle cx="{size * .36}" cy="{size / 2}" r="{r}" fill="{p}"/><circle cx="{size * .64}" cy="{size / 2}" r="{r}" fill="{b}"/>'
            f'<circle cx="{size * .64}" cy="{size / 2}" r="{r}" fill="{mul(p, b)}" clip-path="url(#{c})"/></svg>')


def bars(color_a=PINK, color_b=BLUE, color_c=ORANGE, size=16, anim=True):
    """Playing marker: three ink bars that overlap and breathe."""
    out = [f'<svg width="{size}" height="{size}" viewBox="0 0 16 16" aria-hidden="true" style="display:block;flex:none">']
    for k, (x, col, d) in enumerate([(2, color_a, 1.1), (6.5, color_b, .9), (11, color_c, 1.3)]):
        a = (f'<animate attributeName="height" values="5;13;7;11;5" dur="{d}s" repeatCount="indefinite"/>'
             f'<animate attributeName="y" values="11;3;9;5;11" dur="{d}s" repeatCount="indefinite"/>') if anim else ''
        out.append(f'<rect x="{x}" y="5" width="4" height="11" rx="1" fill="{col}" opacity=".9">{a}</rect>')
    out.append('</svg>')
    return ''.join(out)


# ---- themes --------------------------------------------------------------
PAPER = dict(key='S1', name='Black paper', bg='#0C0B10', side='#100F16', surf='#18171F', line='#25232E',
             text='#F1EDE6', muted='#9C97A6', acc=PINK, on_acc=NAVY, link='#93A3F7', tex=.045, field=None)
BLUEHOUR = dict(key='S2', name='Blue hour', bg='#0A0C22', side='#080919', surf='#151A3C', line='#232A55',
                text='#EEF0FF', muted='#8F96C6', acc=ORANGE, on_acc='#1A0F06', link='#F2A8CF', tex=.06,
                field='#111640')


def desktop(th, name):
    bg, side, surf, line, text, muted, acc = (th[k] for k in ('bg', 'side', 'surf', 'line', 'text', 'muted', 'acc'))
    tex = texture('#FFFFFF', th['tex'], seed=3)
    nav = [('library', 'Library', True), ('search', 'Search', False), ('upload', 'Import', False), ('download', 'Downloads', False),
           ('stats', 'Stats', False), ('sync', 'Sync', False), ('settings', 'Settings', False)]
    navh = ''.join(
        f'<a href="#" style="display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;border-radius:10px;'
        f'font-size:14px;font-weight:500;color:{text if on else muted};{f"background:{surf};" if on else ""}">'
        f'{icon(ic, 18, text if on else muted, 1.5)}<span>{lab}</span>'
        f'{f"<span style=margin-left:auto>{mark(16)}</span>" if on else ""}</a>' for ic, lab, on in nav)
    pls = ''.join(
        f'<a href="#" style="display:flex;align-items:center;gap:10px;height:34px;padding:0 12px;border-radius:8px;'
        f'font-size:13.5px;color:{muted}">{sb_art(22, i + 2, radius=5, shadows=False)}<span>{n}</span></a>'
        for i, n in enumerate(PLAYLISTS))
    sidebar = f'''<nav aria-label="Main" style="width:232px;flex:none;box-sizing:border-box;padding:22px 14px;background:{side};border-right:1px solid {line};display:flex;flex-direction:column;gap:4px">
<div style="display:flex;align-items:center;gap:12px;padding:0 10px 20px">{gen.logo(30)}<span style="font-family:{SERIF};font-weight:500;font-size:22px;letter-spacing:.22em;color:{text}">SnyBy</span></div>
{navh}
<div style="font-family:{SERIF};font-style:italic;font-size:15px;color:{muted};padding:22px 12px 6px">playlists</div>
{pls}
<a href="#" title="See what's new" style="margin-top:auto;padding:12px;font-family:{SERIF};font-size:14px;letter-spacing:.08em;color:{muted}">version 0.6.0 <span style="font-style:italic;color:{th['link']}">· what's new</span></a>
</nav>'''
    field = th['field']
    hero_bg = f'background:{field};' if field else ''
    hero = f'''<section aria-label="Library" style="position:relative;height:196px;flex:none;{hero_bg}border-bottom:1px solid {line};overflow:hidden">
<div style="position:absolute;right:36px;bottom:0">{trio(300, 176, .78 if field else .72, anim=True)}</div>
<div style="position:absolute;left:36px;bottom:30px;display:flex;flex-direction:column;gap:4px">
<h1 style="margin:0;font-family:{SERIF};font-weight:300;font-size:58px;line-height:1;letter-spacing:.14em;color:{text}">Library</h1>
<span style="font-family:{SERIF};font-style:italic;font-size:19px;letter-spacing:.04em;color:{muted}">4,512 songs · 312 albums</span>
</div>
<div style="position:absolute;left:36px;top:22px;display:flex;align-items:center;gap:12px">
<label style="display:flex;align-items:center;gap:8px;width:280px;height:38px;padding:0 14px;box-sizing:border-box;border-radius:19px;background:{surf};border:1px solid {line};color:{muted}">{icon('search', 16, muted, 1.5)}<input aria-label="Search the library" placeholder="Search the library" style="flex:1;min-width:0;background:none;border:0;outline:0;color:{text};font:14px Inter"></label>
<button style="display:flex;align-items:center;gap:8px;height:38px;padding:0 18px;border:0;border-radius:19px;background:{acc};color:{th['on_acc']};font-size:14px;font-weight:600">{icon('shuffle', 16, th['on_acc'], 2)}Shuffle all</button>
</div>
</section>'''
    tabs = ''.join(
        f'<a href="#" style="display:flex;flex-direction:column;gap:2px;font-size:14px;font-weight:{600 if i == 0 else 500};'
        f'padding-top:10px;color:{text if i == 0 else muted}">{t}'
        f'{pen_line(len(t) * 8 + 4, acc) if i == 0 else "<span style=height:8px></span>"}</a>'
        for i, t in enumerate(['Tracks', 'Albums', 'Artists', 'Playlists']))
    recents = ''.join(
        f'<a href="#" style="display:flex;flex-direction:column;gap:7px;width:122px">{sb_art(122, c, radius=4)}'
        f'<span style="font-size:13.5px;font-weight:600;color:{text};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{t}</span>'
        f'<span style="font-family:{SERIF};font-style:italic;font-size:14.5px;color:{muted};margin-top:-6px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{a.lower()}</span></a>'
        for t, a, c in ALBUMS)
    rows = []
    for k, (n, t, a, al, ad, tm, c) in enumerate(TRACKS[:5]):
        on = k == 0
        num = bars(size=16) if on else f'<span style="font-variant-numeric:tabular-nums">{n}</span>'
        rb = f'background:{surf};' if on else ''
        rows.append(f'''<tr>
<td style="{rb}color:{muted};font-size:13px;padding-left:14px;height:44px;border-radius:6px 0 0 6px">{num}</td>
<td style="{rb}"><div style="display:flex;align-items:center;gap:12px">{sb_art(32, c, radius=3, shadows=False)}<span style="font-size:14px;font-weight:{600 if on else 500};color:{acc if on else text}">{t}</span></div></td>
<td style="{rb}font-size:13.5px;color:{muted}">{a}</td>
<td style="{rb}font-size:13.5px;color:{muted}">{al}</td>
<td style="{rb}font-size:13px;color:{muted};text-align:right;padding-right:14px;font-variant-numeric:tabular-nums;border-radius:0 6px 6px 0">{tm}</td>
</tr>''')
    ths = f'font-size:11px;font-weight:600;letter-spacing:.08em;text-transform:uppercase;color:{muted};text-align:left;height:30px;border-bottom:1px solid {line}'
    table = f'''<table class="t6" style="width:100%"><thead><tr>
<th scope="col" style="width:7%;{ths};padding-left:14px">#</th><th scope="col" style="width:34%;{ths}">Title</th>
<th scope="col" style="width:27%;{ths}">Artist</th><th scope="col" style="width:24%;{ths}">Album</th>
<th scope="col" style="width:8%;{ths};text-align:right;padding-right:14px">Time</th></tr></thead>
<tbody>{''.join(rows)}</tbody></table>'''
    main = f'''<main style="flex:1;min-width:0;display:flex;flex-direction:column;background-color:{bg};background-image:{tex}">
{hero}
<div style="flex:1;min-height:0;box-sizing:border-box;padding:4px 36px 0;display:flex;flex-direction:column;gap:14px;overflow:hidden">
<div style="display:flex;gap:28px;border-bottom:1px solid {line}">{tabs}</div>
<div style="display:flex;align-items:baseline;gap:12px"><h2 style="margin:0;font-family:{SERIF};font-weight:400;font-size:24px;letter-spacing:.06em;color:{text}">Recently added</h2><a href="#" style="font-family:{SERIF};font-style:italic;font-size:15px;color:{th['link']}">see all</a></div>
<div style="display:flex;gap:20px">{recents}</div>
{table}
</div></main>'''
    bar = f'''<footer style="height:80px;flex:none;box-sizing:border-box;padding:0 24px;background:{side};border-top:1px solid {line};display:flex;align-items:center;gap:24px">
<div style="display:flex;align-items:center;gap:12px;width:300px">{sb_art(50, 0, radius=3)}<div style="display:flex;flex-direction:column;gap:0;min-width:0"><span style="font-family:{SERIF};font-size:21px;letter-spacing:.06em;color:{text}">Sparkle</span><span style="font-family:{SERIF};font-style:italic;font-size:14.5px;color:{muted}">radwimps · your name.</span></div></div>
<div style="flex:1;display:flex;flex-direction:column;align-items:center;gap:8px">
<div style="display:flex;align-items:center;gap:20px">
<button aria-label="Shuffle" style="background:none;border:0;padding:4px">{icon('shuffle', 18, muted, 1.5)}</button>
<button aria-label="Previous" style="background:none;border:0;padding:4px">{icon('prev', 20, text, 1.5)}</button>
<button aria-label="Pause" style="width:40px;height:40px;border-radius:20px;border:0;background:{acc};display:flex;align-items:center;justify-content:center">{icon('pause', 18, th['on_acc'])}</button>
<button aria-label="Next" style="background:none;border:0;padding:4px">{icon('next', 20, text, 1.5)}</button>
<button aria-label="Repeat" style="background:none;border:0;padding:4px">{icon('repeat', 18, muted, 1.5)}</button>
</div>
<div style="display:flex;align-items:center;gap:10px;width:100%;max-width:520px;font-size:11.5px;color:{muted};font-variant-numeric:tabular-nums">3:12<div style="position:relative;flex:1;height:2px;background:{line}"><div style="position:absolute;left:0;top:0;bottom:0;width:36%;background:{acc}"></div><div style="position:absolute;left:36%;top:-4px;width:10px;height:10px;margin-left:-5px;border-radius:5px;background:{text}"></div></div>8:54</div>
</div>
<div style="width:300px;display:flex;align-items:center;justify-content:flex-end;gap:14px">
{icon('eq', 18, muted, 1.5)}{icon('queue', 18, muted, 1.5)}{icon('volume', 18, muted, 1.5)}<div style="width:90px;height:2px;background:{line}"><div style="width:70%;height:2px;background:{muted}"></div></div>
</div></footer>'''
    body = f'''<div style="width:1280px;height:844px;display:flex;flex-direction:column;background:{bg};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden">
<div style="flex:1;min-height:0;display:flex">{sidebar}{main}</div>{bar}</div>'''
    css = '.t6{border-collapse:separate;border-spacing:0 2px}.t6 td{padding:0 12px 0 0}'
    write(name, page(f'SnyBy 0.6.0 {th["key"]} {th["name"]} · Library (desktop)', body, 1280, 844, css))


def phone(th, name):
    bg, surf, line, text, muted, acc = (th[k] for k in ('bg', 'surf', 'line', 'text', 'muted', 'acc'))
    field = th['field'] or bg
    tex = texture('#FFFFFF', th['tex'] + .01, seed=9)
    # Shadow figures behind the cover (covers 2 and 3).
    g = SETS[0][0]
    sh1, sh2 = dim(PINK, .30), dim(ORANGE, .30)
    fade = uid('f')
    shadows = (f'<svg width="390" height="748" viewBox="0 0 390 748" aria-hidden="true" style="position:absolute;left:0;top:96px">'
               f'<defs><linearGradient id="{fade}" x1="0" y1="0" x2="0" y2="1"><stop offset=".45" stop-color="#fff"/><stop offset=".85" stop-color="#fff" stop-opacity="0"/></linearGradient>'
               f'<mask id="{fade}m"><rect width="390" height="748" fill="url(#{fade})"/></mask></defs><g mask="url(#{fade}m)">'
               f'<g><path d="{figure(-10, 120, 748, 40)}" fill="{sh1}"/>'
               f'<animateTransform attributeName="transform" type="translate" values="0 0;8 0;0 0" dur="16s" repeatCount="indefinite"/></g>'
               f'<g><path d="{figure(272, 128, 748, 10)}" fill="{sh2}"/>'
               f'<animateTransform attributeName="transform" type="translate" values="0 0;-10 0;0 0" dur="19s" repeatCount="indefinite"/></g></g></svg>')
    body = f'''<div style="position:relative;width:390px;height:844px;box-sizing:border-box;padding:56px 24px 34px;background-color:{field};background-image:{tex};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden;display:flex;flex-direction:column">
{shadows}
<div style="position:relative;display:flex;align-items:center;justify-content:space-between">
<button aria-label="Close" style="width:40px;height:40px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('chevdown', 22, text, 1.5)}</button>
<span style="font-family:{SERIF};font-style:italic;font-size:16px;letter-spacing:.1em;color:{muted}">now playing</span>
<button aria-label="More" style="width:40px;height:40px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('more', 22, text)}</button>
</div>
<div style="position:relative;align-self:center;width:286px;height:286px;margin-top:46px;box-shadow:0 24px 60px rgba(0,0,0,.55)">{sb_art(286, 0, radius=2)}</div>
<div style="position:relative;margin-top:34px;text-align:center;display:flex;flex-direction:column;gap:2px">
<h1 style="margin:0;font-family:{SERIF};font-weight:300;font-size:44px;line-height:1.05;letter-spacing:.16em;color:{text}">Sparkle</h1>
<span style="font-family:{SERIF};font-style:italic;font-size:19px;letter-spacing:.05em;color:{muted}">radwimps · your name.</span>
</div>
<div style="position:relative;margin-top:26px;display:flex;flex-direction:column;gap:8px">
<div style="position:relative;height:2px;background:{line}"><div style="position:absolute;left:0;top:0;bottom:0;width:36%;background:{acc}"></div><div style="position:absolute;left:36%;top:-5px;width:12px;height:12px;margin-left:-6px;border-radius:6px;background:{text}"></div></div>
<div style="display:flex;justify-content:space-between;font-size:12px;color:{muted};font-variant-numeric:tabular-nums"><span>3:12</span><span>8:54</span></div>
</div>
<div style="position:relative;margin-top:14px;display:flex;align-items:center;justify-content:space-between;padding:0 6px">
<button aria-label="Shuffle" style="background:none;border:0;padding:6px">{icon('shuffle', 22, muted, 1.5)}</button>
<button aria-label="Previous" style="background:none;border:0;padding:6px">{icon('prev', 30, text, 1.5)}</button>
<button aria-label="Pause" style="width:72px;height:72px;border-radius:36px;border:0;background:{acc};display:flex;align-items:center;justify-content:center">{icon('pause', 30, th['on_acc'])}</button>
<button aria-label="Next" style="background:none;border:0;padding:6px">{icon('next', 30, text, 1.5)}</button>
<button aria-label="Repeat" style="background:none;border:0;padding:6px">{icon('repeat', 22, muted, 1.5)}</button>
</div>
<div style="position:relative;margin-top:auto;display:flex;align-items:center;justify-content:space-between">
<button aria-label="Favourite" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('heartfill', 21, PINK)}</button>
<span style="font-family:{SERIF};font-size:14px;letter-spacing:.12em;color:{muted}">this iphone</span>
<button aria-label="Queue" style="width:44px;height:44px;border:0;background:none;display:flex;align-items:center;justify-content:center">{icon('queue', 21, muted, 1.5)}</button>
</div></div>'''
    write(name, page(f'SnyBy 0.6.0 {th["key"]} {th["name"]} · Now playing (iPhone)', body, 390, 844))


CHANGES = [
    ('0.6.0', 'December 2026', ['A new look, after the Sonny Boy soundtrack covers: night inks, printed overlaps, serif titles.',
                                'What’s new: click the version to read this.', 'Small animations, which stop when Windows or iOS asks for less motion.']),
    ('0.5.9', '10 December 2026', ['A Night look, from the app icon: deep navy, pink accent, three-circle covers for music without art.']),
    ('0.5.8', '10 December 2026', ['In search, click a song’s artist or album to open its page.',
                                   'Soulseek: the login check works with slskd 0.26.',
                                   'Track numbers over 999 no longer wrap.']),
    ('0.5.7', '10 December 2026', ['Library: click a column header to sort.',
                                   'iPhone: SideStore gets each release from GitHub directly.']),
    ('0.5.6', '9 December 2026', ['New app icon: Overprint · night.']),
]


def whats_new(th, name):
    bg, side, surf, line, text, muted, acc = (th[k] for k in ('bg', 'side', 'surf', 'line', 'text', 'muted', 'acc'))
    tex = texture('#FFFFFF', th['tex'], seed=5)
    entries = []
    for k, (v, d, items) in enumerate(CHANGES[:4]):
        li = ''.join(f'<li style="margin:0 0 6px">{t}</li>' for t in items)
        new = (f'<span style="font-size:11px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;'
               f'padding:3px 8px;border-radius:10px;background:{acc};color:{th["on_acc"]}">You have this</span>') if k == 0 else ''
        entries.append(f'''<section style="display:grid;grid-template-columns:120px 1fr;gap:18px;padding:12px 0;border-top:1px solid {line}">
<div><div style="font-family:{SERIF};font-size:26px;letter-spacing:.08em;color:{text}">{v}</div><div style="font-family:{SERIF};font-style:italic;font-size:14.5px;color:{muted}">{d.lower()}</div></div>
<div style="display:flex;flex-direction:column;gap:8px;align-items:flex-start">{new}<ul style="margin:0;padding-left:18px;font-size:14px;line-height:1.5;color:{text}">{li}</ul></div>
</section>''')
    body = f'''<div style="position:relative;width:1280px;height:844px;background:{bg};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden">
<div style="position:absolute;inset:0;display:flex;opacity:.35">
<div style="width:232px;background:{side};border-right:1px solid {line}"></div>
<div style="flex:1;padding:40px 48px;display:flex;flex-direction:column;gap:14px">
<div style="font-family:{SERIF};font-weight:300;font-size:52px;letter-spacing:.14em">Settings</div>
<div style="height:64px;border-radius:12px;background:{surf}"></div><div style="height:180px;border-radius:12px;background:{surf}"></div><div style="height:120px;border-radius:12px;background:{surf}"></div></div></div>
<div style="position:absolute;inset:0;background:rgba(4,3,10,.55)"></div>
<div role="dialog" aria-label="What's new in SnyBy" style="position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);width:640px;height:700px;box-sizing:border-box;border-radius:6px;border:1px solid {line};background-color:{side};background-image:{tex};box-shadow:0 30px 90px rgba(0,0,0,.6);display:flex;flex-direction:column;overflow:hidden">
<div style="position:relative;height:160px;flex:none;overflow:hidden;border-bottom:1px solid {line}">
<div style="position:absolute;right:28px;bottom:0">{trio(200, 136, .78, anim=True)}</div>
<div style="position:absolute;left:36px;bottom:28px"><div style="font-family:{SERIF};font-weight:300;font-size:48px;line-height:1;letter-spacing:.16em">What’s new</div>
<div style="font-family:{SERIF};font-style:italic;font-size:18px;color:{muted};margin-top:6px">snyby · version 0.6.0</div></div>
<button aria-label="Close" style="position:absolute;right:14px;top:14px;width:36px;height:36px;border:0;border-radius:18px;background:{surf};color:{text};font-size:18px">×</button>
</div>
<div style="flex:1;min-height:0;overflow:hidden;padding:4px 36px 0">{''.join(entries)}</div>
<div style="flex:none;display:flex;align-items:center;justify-content:space-between;padding:14px 36px;border-top:1px solid {line}">
<a href="#" style="font-family:{SERIF};font-style:italic;font-size:15px;color:{th['link']}">all releases on github</a>
<button style="height:38px;padding:0 20px;border:0;border-radius:19px;background:{acc};color:{th['on_acc']};font-size:14px;font-weight:600">Got it</button>
</div></div></div>'''
    write(name, page("SnyBy 0.6.0 · What's new (desktop)", body, 1280, 844))


def motion(th, name):
    bg, side, surf, line, text, muted, acc = (th[k] for k in ('bg', 'side', 'surf', 'line', 'text', 'muted', 'acc'))
    tex = texture('#FFFFFF', th['tex'], seed=7)
    P, B, O = PINK, BLUE, ORANGE

    def tile(title, where, svg):
        return (f'<figure style="margin:0;display:flex;flex-direction:column;gap:10px">'
                f'<div style="height:250px;border-radius:4px;border:1px solid {line};background:{side};overflow:hidden;display:flex;align-items:center;justify-content:center">{svg}</div>'
                f'<figcaption><div style="font-family:{SERIF};font-size:22px;letter-spacing:.06em;color:{text}">{title}</div>'
                f'<div style="font-size:13px;line-height:1.45;color:{muted}">{where}</div></figcaption></figure>')

    # 2. gather: three circles meet into the icon, then part.
    cg = uid('g')
    anim = lambda cx, cy, sx, sy: (
        f'<animate attributeName="cx" values="{sx};{cx};{cx};{sx}" keyTimes="0;.35;.75;1" dur="4s" repeatCount="indefinite" calcMode="spline" keySplines=".4 0 .2 1;0 0 1 1;.4 0 .2 1"/>'
        f'<animate attributeName="cy" values="{sy};{cy};{cy};{sy}" keyTimes="0;.35;.75;1" dur="4s" repeatCount="indefinite" calcMode="spline" keySplines=".4 0 .2 1;0 0 1 1;.4 0 .2 1"/>')
    pts = [(40, 44, 14, 30, P), (60, 44, 86, 30, B), (50, 61, 50, 92, O)]
    ids = [uid('k') for _ in pts]
    defs = ''.join(f'<circle id="{i}" cx="{cx}" cy="{cy}" r="16">{anim(cx, cy, sx, sy)}</circle><clipPath id="{i}c"><use href="#{i}"/></clipPath>'
                   for i, (cx, cy, sx, sy, _) in zip(ids, pts))
    base = ''.join(f'<use href="#{i}" fill="{col}"/>' for i, (*_, col) in zip(ids, pts))
    over = (f'<g clip-path="url(#{ids[0]}c)"><use href="#{ids[1]}" fill="{mul(P, B)}"/><use href="#{ids[2]}" fill="{mul(P, O)}"/></g>'
            f'<g clip-path="url(#{ids[1]}c)"><use href="#{ids[2]}" fill="{mul(B, O)}"/></g>'
            f'<g clip-path="url(#{ids[0]}c)"><g clip-path="url(#{ids[1]}c)"><use href="#{ids[2]}" fill="{mul(mul(P, B), O)}"/></g></g>')
    gather = f'<svg width="200" height="200" viewBox="0 0 100 100" aria-hidden="true"><defs>{defs}</defs>{base}{over}</svg>'
    # 4. wipe: an ink band crosses between pages.
    wipe = (f'<svg width="300" height="200" viewBox="0 0 300 200" aria-hidden="true">'
            f'<rect width="300" height="200" fill="{surf}"/>'
            f'<g><rect x="-140" y="0" width="120" height="200" fill="{dim(B, .8)}"/><rect x="-80" y="0" width="120" height="200" fill="{dim(P, .85)}"/>'
            f'<rect x="-80" y="0" width="60" height="200" fill="{mul(dim(B, .8), dim(P, .85))}"/>'
            f'<animateTransform attributeName="transform" type="translate" values="0 0;460 0" dur="2.6s" repeatCount="indefinite" calcMode="spline" keySplines=".6 0 .3 1"/></g>'
            f'<text x="150" y="108" text-anchor="middle" font-family="Cormorant Garamond,Georgia,serif" font-size="30" letter-spacing="5" fill="{text}">Albums</text></svg>')
    # 5. sync: two discs orbit and overlap when connected.
    c5 = uid('s')
    sync = (f'<svg width="220" height="200" viewBox="0 0 110 100" aria-hidden="true">'
            f'<defs><circle id="{c5}a" cx="40" cy="50" r="22"><animate attributeName="cx" values="30;44;30" dur="3.2s" repeatCount="indefinite" calcMode="spline" keySplines=".45 0 .55 1;.45 0 .55 1"/></circle>'
            f'<clipPath id="{c5}c"><use href="#{c5}a"/></clipPath></defs>'
            f'<use href="#{c5}a" fill="{P}"/><circle id="{c5}b" cx="70" cy="50" r="22" fill="{B}"><animate attributeName="cx" values="80;66;80" dur="3.2s" repeatCount="indefinite" calcMode="spline" keySplines=".45 0 .55 1;.45 0 .55 1"/></circle>'
            f'<g clip-path="url(#{c5}c)"><circle cx="70" cy="50" r="22" fill="{mul(P, B)}"><animate attributeName="cx" values="80;66;80" dur="3.2s" repeatCount="indefinite" calcMode="spline" keySplines=".45 0 .55 1;.45 0 .55 1"/></circle></g></svg>')
    # 6. empty: figures waiting, one turns away.
    empty = (f'<div style="display:flex;flex-direction:column;align-items:center;gap:12px">{trio(200, 130, .7, anim=True)}'
             f'<div style="font-family:{SERIF};font-style:italic;font-size:18px;color:{muted}">nothing here yet</div></div>')
    playing = (f'<div style="display:flex;align-items:center;gap:16px">{bars(size=64)}'
               f'<div><div style="font-size:15px;font-weight:600;color:{acc}">Sparkle</div><div style="font-size:13px;color:{muted}">RADWIMPS</div></div></div>')
    tiles = [
        tile('Drift', 'Now playing, What’s new, page headers. The figures sway a few pixels over 11–19 s, never in step. Only while music plays.', trio(300, 200, .8, anim=True)),
        tile('Gather', 'Starting up, scanning, syncing a big batch. The icon’s three inks meet, print their overlap, part again.', gather),
        tile('Playing', 'The row of the song that plays (replaces the wave icon). Three ink bars, out of step.', playing),
        tile('Turn the page', 'Switching Library tabs and opening a page: an ink band crosses in 350 ms. Off on the iPhone’s back swipe.', wipe),
        tile('Meet', 'Sync and pairing: two devices as two inks; they overlap while connected, part when the link drops.', sync),
        tile('Waiting', 'Empty states (no downloads, empty playlist, no results). The figures stand still, then one shifts.', empty),
    ]
    body = f'''<div style="width:1280px;height:844px;box-sizing:border-box;padding:34px 48px;background-color:{bg};background-image:{tex};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden;display:flex;flex-direction:column;gap:22px">
<div style="display:flex;align-items:baseline;gap:18px"><h1 style="margin:0;color:{text};font-family:{SERIF};font-weight:300;font-size:46px;letter-spacing:.14em">Motion</h1>
<span style="font-family:{SERIF};font-style:italic;font-size:18px;color:{muted}">abstract forms · flat inks · slow</span>
<span style="margin-left:auto;font-size:12.5px;color:{muted};max-width:420px;text-align:right">All of them stop when Windows or iOS is set to reduce motion, and when SnyBy is hidden or in the tray.</span></div>
<div style="display:grid;grid-template-columns:repeat(3,1fr);gap:26px 28px">{''.join(tiles)}</div></div>'''
    write(name, page('SnyBy 0.6.0 · Motion', body, 1280, 844))


if __name__ == '__main__':
    desktop(PAPER, 'SB-1-Library.dc.html')
    phone(PAPER, 'SB-1-NowPlaying.dc.html')
    desktop(BLUEHOUR, 'SB-2-Library.dc.html')
    phone(BLUEHOUR, 'SB-2-NowPlaying.dc.html')
    whats_new(PAPER, 'SB-WhatsNew.dc.html')
    motion(PAPER, 'SB-Motion.dc.html')
