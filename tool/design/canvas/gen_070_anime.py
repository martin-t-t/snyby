"""0.7.0 / 0.7.1 'Parts & Anime' artboards for the SnyBy design canvas (spec 2026-12-11-snyby-anime.md;
0.7.1 adds episodes on the PC: plan 2026-12-11-snyby-0.7.1-episodes.md).

All shows are fictional; covers are abstract ink figures, as SnyBy draws them.
"""
import gen_overhaul as gen
from gen_overhaul import write, PINK, BLUE, ORANGE, NAVY
from gen_060_sonnyboy import (PAPER, SERIF, page, icon, texture, figure, sb_art, trio,
                              mark, dim, mul, uid)

T = dict(PAPER, acc=BLUE, on_acc='#F4F2FF', link='#93A3F7')  # Anime's ink is blue (D8)
TEXT, MUTED, LINE, SURF, SIDE, BG = T['text'], T['muted'], T['line'], T['surf'], T['side'], T['bg']
GREEN = '#7BC8A4'

SHOWS = [
    # title, romaji, progress, episodes, aired, next (ep, when), state, ink set
    ('Tidewater Signal', 'Shiosai no Shingou', 5, 12, 7, (8, 'in 2 days'), 'ready', 0),
    ('Paper Moon Club', 'Kami no Tsuki-bu', 9, 24, 11, (12, 'in 5 days'), 'available', 1),
    ('The Ninth Lantern', 'Kokonotsume no Tourou', 2, 13, 13, None, 'downloading', 2),
    ('Orbit Bakery', 'Kidou Bakery', 11, 12, 11, (12, 'tomorrow'), 'not_aired', 3),
    ('Saltwind Academy', 'Shiokaze Gakuen', 0, 25, 3, (4, 'in 6 days'), 'nothing', 4),
    ('A Garden of Glass', 'Garasu no Niwa', 20, 22, 22, None, 'ready', 5),
]
CHIP = {
    'ready': ('Ready', GREEN), 'available': ('Available', '#93A3F7'), 'downloading': ('Downloading 42 %', ORANGE),
    'not_aired': ('Not aired yet', MUTED), 'nothing': ('Nothing found', MUTED),
}
SETS = [(BLUE, ORANGE, PINK), (PINK, BLUE, ORANGE), (ORANGE, BLUE, PINK), (BLUE, PINK, ORANGE),
        ('#4FB3A9', PINK, ORANGE), (PINK, ORANGE, BLUE)]


def serif(text, size, *, w=300, ls=.14, italic=False, color=None):
    it = 'font-style:italic;' if italic else ''
    return (f'<span style="font-family:{SERIF};font-weight:{w};{it}font-size:{size}px;line-height:1.05;'
            f'letter-spacing:{ls}em;color:{color or TEXT}">{text}</span>')


def sub(text, size=18, color=None):
    return serif(text.lower(), size, w=400, ls=.04, italic=True, color=color or MUTED)


def pill(text, primary=False, small=False):
    h = 30 if small else 36
    st = (f'background:{T["acc"]};color:{T["on_acc"]};' if primary else f'border:1px solid {LINE};color:{TEXT};')
    return (f'<span style="display:inline-flex;align-items:center;height:{h}px;padding:0 {12 if small else 16}px;'
            f'border-radius:{h // 2}px;{st}font-size:{12.5 if small else 13.5}px;font-weight:600;white-space:nowrap">{text}</span>')


def chip(state):
    lab, col = CHIP[state]
    return (f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:11.5px;font-weight:600;white-space:nowrap;color:{col}">'
            f'<span style="width:6px;height:6px;border-radius:3px;background:{col}"></span>{lab}</span>')


def later(text='later'):
    return (f'<span style="font-size:10px;font-weight:700;letter-spacing:.1em;text-transform:uppercase;padding:3px 8px;'
            f'border-radius:9px;border:1px solid {ORANGE};color:{ORANGE}">{text}</span>')


# ---- the three circles (icon) ----------------------------------------------
def circles(size, active=None, dim_tv=True, labels=False, outline_others=False):
    """Music (pink), Anime (blue), TV & Series (orange): the icon's circles,
    overlaps printed. active: 0/1/2 fills that one, others outlined."""
    s = size
    pos = [(.37, .41), (.63, .41), (.50, .63)]
    r = .23 * s
    inks = [PINK, BLUE, ORANGE]
    if dim_tv:
        inks[2] = dim(ORANGE, .42)
    ids = [uid('pc') for _ in range(3)]
    defs = ''.join(f'<clipPath id="{ids[i]}"><circle cx="{x * s}" cy="{y * s}" r="{r}"/></clipPath>'
                   for i, (x, y) in enumerate(pos))
    out = []
    for i, (x, y) in enumerate(pos):
        if outline_others and active is not None and i != active:
            out.append(f'<circle cx="{x * s}" cy="{y * s}" r="{r - .75}" fill="none" stroke="{inks[i]}" stroke-width="1.5"/>')
        else:
            out.append(f'<circle cx="{x * s}" cy="{y * s}" r="{r}" fill="{inks[i]}"/>')
    if not outline_others:
        for a, b in [(0, 1), (1, 2), (0, 2)]:
            bx, by = pos[b]
            out.append(f'<g clip-path="url(#{ids[a]})"><circle cx="{bx * s}" cy="{by * s}" r="{r}" fill="{mul(inks[a], inks[b])}"/></g>')
        out.append(f'<g clip-path="url(#{ids[0]})"><g clip-path="url(#{ids[1]})"><circle cx="{pos[2][0] * s}" cy="{pos[2][1] * s}" '
                   f'r="{r}" fill="{mul(mul(inks[0], inks[1]), inks[2])}"/></g></g>')
    lab = ''
    if labels:
        names = [('music', 0), ('anime', 1), ('tv &amp; series', 2)]
        anchors = [(.16, .30, 'end'), (.84, .30, 'start'), (.5, .97, 'middle')]
        for (n, i), (lx, ly, an) in zip(names, anchors):
            col = MUTED if i == 2 and dim_tv else TEXT
            lab += (f'<text x="{lx * s}" y="{ly * s}" text-anchor="{an}" font-family="Cormorant Garamond,Georgia,serif" '
                    f'font-weight="300" font-size="{s * .055}" letter-spacing="{s * .008}" fill="{col}">{n}</text>')
        lab += (f'<text x="{.5 * s}" y="{.97 * s + s * .045}" text-anchor="middle" font-family="Cormorant Garamond,Georgia,serif" '
                f'font-style="italic" font-size="{s * .032}" fill="{MUTED}">coming later</text>')
    h = s * 1.06 if labels else s
    return (f'<svg width="{s}" height="{h}" viewBox="0 0 {s} {h}" xmlns="http://www.w3.org/2000/svg" aria-hidden="true" '
            f'style="display:block;flex:none;overflow:visible"><defs>{defs}</defs>{"".join(out)}{lab}</svg>')


def poster(w, h, i, *, radius=3, k=.38):
    """A show cover (2:3): ink ground in the show's AniList colour, two figures, shadows."""
    g, a, b = SETS[i % len(SETS)]
    ground, shade = dim(g, k), dim(g, k * .7)
    clip, ca = uid('p'), uid('pa')
    pa = figure(w * .22, w * .34, h, h * .32)
    pb = figure(w * .42, w * .32, h, h * .44)
    return (f'<svg width="{w}" height="{h}" viewBox="0 0 {w} {h}" aria-hidden="true" style="display:block;flex:none">'
            f'<defs><clipPath id="{clip}"><rect width="{w}" height="{h}" rx="{radius}"/></clipPath>'
            f'<clipPath id="{ca}"><path d="{pa}"/></clipPath></defs><g clip-path="url(#{clip})">'
            f'<rect width="{w}" height="{h}" fill="{ground}"/>'
            f'<path d="{figure(-w * .06, w * .26, h, h * .2)}" fill="{shade}"/><path d="{figure(w * .8, w * .28, h, h * .26)}" fill="{shade}"/>'
            f'<path d="{pa}" fill="{dim(a, .92)}"/><path d="{pb}" fill="{dim(b, .92)}"/>'
            f'<path d="{pb}" clip-path="url(#{ca})" fill="{mul(dim(a, .92), dim(b, .92))}"/></g></svg>')


def ordered():
    return sorted(SHOWS, key=lambda s: (s[4] - s[2] <= 0,))


def blue_trio(w, h):
    return trio(w, h, .72, anim=True)


def bar(frac, w='100%', col=None):
    return (f'<div style="width:{w};height:3px;border-radius:2px;background:{LINE}"><div style="width:{frac * 100:.0f}%;'
            f'height:3px;border-radius:2px;background:{col or T["acc"]}"></div></div>')


# ---- desktop shell -----------------------------------------------------------
def d_sidebar(part='anime', active='Watching'):
    nav = ([('library', 'Library'), ('search', 'Search'), ('upload', 'Import'), ('download', 'Downloads'), ('stats', 'Stats')]
           if part == 'music' else [('library', 'Watching')])
    navh = []
    for ic, lab in nav + [('sync', 'Sync'), ('settings', 'Settings')]:
        on = lab == active
        col = TEXT if on else MUTED
        bgc = f'background:{SURF};' if on else ''
        navh.append(f'<a href="#" style="display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;border-radius:10px;'
                    f'font-size:14px;font-weight:500;color:{col};{bgc}">{icon(ic, 18, col, 1.5)}<span>{lab}</span></a>')
    if part == 'anime':
        on = active == 'Downloads'
        col = TEXT if on else MUTED
        bgc = f'background:{SURF};' if on else ''
        navh.insert(1, f'<a href="#" style="display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;border-radius:10px;font-size:14px;font-weight:500;color:{col};{bgc}">'
                       f'{icon("download", 18, col, 1.5)}<span>Downloads</span><span style="margin-left:auto;font-size:11.5px;color:{ORANGE}">1</span></a>')
        navh.insert(-2, '<div style="flex:1"></div>')
    else:
        navh.insert(-2, '<div style="flex:1"></div>')
    sw = circles(44, active=1 if part == 'anime' else 0, outline_others=True, dim_tv=True)
    name = 'Anime' if part == 'anime' else 'Music'
    return f'''<nav aria-label="Main" style="width:232px;flex:none;box-sizing:border-box;padding:18px 14px;background:{SIDE};border-right:1px solid {LINE};display:flex;flex-direction:column;gap:4px">
<a href="#" title="Switch part (Ctrl+1 Music, Ctrl+2 Anime)" style="display:flex;align-items:center;gap:10px;padding:0 6px 18px">{sw}<span style="display:flex;flex-direction:column">{serif('SnyBy', 20, w=500, ls=.2)}{sub(name.lower(), 14)}</span></a>
{''.join(navh)}
</nav>'''


def d_player():
    return f'''<footer style="height:72px;flex:none;box-sizing:border-box;padding:0 24px;background:{SIDE};border-top:1px solid {LINE};display:flex;align-items:center;gap:18px">
{sb_art(44, 0, radius=3)}<div style="display:flex;flex-direction:column">{serif('Sparkle', 19, w=400, ls=.06)}{sub('radwimps · music', 13.5)}</div>
<div style="flex:1"></div>{icon('prev', 18, TEXT, 1.5)}<span style="width:36px;height:36px;border-radius:18px;background:{PINK};display:flex;align-items:center;justify-content:center">{icon('play', 16, NAVY)}</span>{icon('next', 18, TEXT, 1.5)}
<div style="flex:1"></div><span style="font-size:12px;color:{MUTED}">music keeps its bar in Anime</span></footer>'''


def d_page(name, title, main, part='anime', active='Watching', player=True, ver='0.7.1'):
    tex = texture('#FFFFFF', T['tex'], seed=7)
    body = f'''<div style="width:1280px;height:844px;display:flex;flex-direction:column;background:{BG};font-family:Inter,system-ui,sans-serif;color:{TEXT};overflow:hidden">
<div style="flex:1;min-height:0;display:flex">{d_sidebar(part, active)}<main style="flex:1;min-width:0;display:flex;flex-direction:column;background-color:{BG};background-image:{tex}">{main}</main></div>{d_player() if player else ''}</div>'''
    write(name, page(f'SnyBy {ver} · {title}', body, 1280, 844))


def d_header(title, subtitle, right_extra='', h=168):
    return f'''<section aria-label="{title}" style="position:relative;height:{h}px;flex:none;border-bottom:1px solid {LINE};overflow:hidden">
<div style="position:absolute;right:36px;bottom:0;display:flex;align-items:flex-end;gap:20px"><div style="padding-bottom:26px;display:flex;gap:10px">{right_extra}</div>{blue_trio(230, h - 26)}</div>
<div style="position:absolute;left:36px;bottom:26px;display:flex;flex-direction:column;gap:6px"><h1 style="margin:0">{serif(title, 52)}</h1>{sub(subtitle, 19)}</div></section>'''


# ---- boards ------------------------------------------------------------------
def picker_pc():
    tex = texture('#FFFFFF', .05, seed=21)
    body = f'''<div style="position:relative;width:1280px;height:844px;background-color:{BG};background-image:{tex};font-family:Inter,system-ui,sans-serif;color:{TEXT};overflow:hidden;display:flex;flex-direction:column;align-items:center;padding-top:70px;box-sizing:border-box">
<div style="display:flex;flex-direction:column;align-items:center;gap:6px">{serif('S n y B y', 46, ls=.1)}{sub('choose a part · you can switch any time', 19)}</div>
<div style="margin-top:30px;width:100%;display:flex;justify-content:center">{circles(520, labels=True)}</div>
<div style="position:absolute;left:0;right:0;bottom:26px;text-align:center;font-size:12.5px;color:{MUTED}">Click a circle · Ctrl+1 Music · Ctrl+2 Anime · SnyBy remembers your choice on this device</div>
</div>'''
    write('AN-Picker-PC.dc.html', page('SnyBy 0.7.0 · Part picker (PC)', body, 1280, 844))


def picker_phone():
    tex = texture('#FFFFFF', .055, seed=22)
    body = f'''<div style="position:relative;width:390px;height:844px;background-color:{BG};background-image:{tex};font-family:Inter,system-ui,sans-serif;color:{TEXT};overflow:hidden;display:flex;flex-direction:column;align-items:center;padding-top:110px;box-sizing:border-box">
<div style="display:flex;flex-direction:column;align-items:center;gap:6px">{serif('S n y B y', 36, ls=.1)}{sub('choose a part', 17)}</div>
<div style="margin-top:46px;width:100%;display:flex;justify-content:center">{circles(340, labels=True)}</div>
<div style="position:absolute;left:30px;right:30px;bottom:40px;text-align:center;font-size:12.5px;line-height:1.5;color:{MUTED}">Tap a circle. Switch later with the circles at the top of each part.</div>
</div>'''
    write('AN-Picker-Phone.dc.html', page('SnyBy 0.7.0 · Part picker (iPhone)', body, 390, 844))


def switcher():
    def side(part):
        sw = circles(44, active=1 if part == 'anime' else 0, outline_others=True)
        return (f'<div style="width:232px;padding:18px 14px;background:{SIDE};border:1px solid {LINE};border-radius:8px">'
                f'<div style="display:flex;align-items:center;gap:10px;padding:0 6px 4px">{sw}<span style="display:flex;flex-direction:column">'
                f'{serif("SnyBy", 20, w=500, ls=.2)}{sub(part, 14)}</span></div></div>')
    menu = (f'<div style="width:250px;padding:10px;background:{SURF};border:1px solid {LINE};border-radius:8px;box-shadow:0 18px 40px rgba(0,0,0,.5)">'
            + ''.join(f'<div style="display:flex;align-items:center;gap:12px;padding:9px 10px;border-radius:6px;{"background:" + SIDE + ";" if on else ""}'
                      f'color:{c}"><span style="width:14px;height:14px;border-radius:7px;background:{ink}"></span>'
                      f'<span style="flex:1;font-size:14px">{n}</span><span style="font-size:11.5px;color:{MUTED}">{k}</span></div>'
                      for n, ink, k, on, c in [('Music', PINK, 'Ctrl+1', False, TEXT), ('Anime', BLUE, 'Ctrl+2', True, TEXT),
                                               ('TV &amp; Series', dim(ORANGE, .42), 'coming later', False, MUTED)])
            + '</div>')
    body = f'''<div style="width:900px;height:420px;background:{BG};font-family:Inter,system-ui,sans-serif;color:{TEXT};padding:36px;box-sizing:border-box">
{serif('Switching part', 34)}<div style="margin-top:4px">{sub('the brand mark becomes the circles; the current part is full', 16)}</div>
<div style="display:flex;gap:28px;margin-top:26px;align-items:flex-start">
<div style="display:flex;flex-direction:column;gap:10px">{sub('in music', 14)}{side('music')}</div>
<div style="display:flex;flex-direction:column;gap:10px">{sub('in anime', 14)}{side('anime')}</div>
<div style="display:flex;flex-direction:column;gap:10px">{sub('click the circles', 14)}{menu}</div></div></div>'''
    write('AN-Switcher.dc.html', page('SnyBy 0.7.0 · Part switcher', body, 900, 420))


def chip070(prog, eps, aired, nxt, state=None):
    """0.7.1 states first (what the PC has or a feed offers), then what AniList tells."""
    behind = aired - prog
    if behind > 0 and state in ('ready', 'available', 'downloading'):
        lab, col = {'ready': (f'ep {prog + 1} ready', GREEN), 'available': (f'ep {prog + 1} available', '#93A3F7'),
                    'downloading': (f'ep {prog + 1} · 42 %', ORANGE)}[state]
        return chip_raw(lab, col)
    if behind > 0:
        return chip_raw(f'{behind} to watch' if behind > 1 else 'ep %d to watch' % (prog + 1), '#93A3F7')
    if nxt:
        return chip_raw('caught up', GREEN)
    return chip_raw('finished', MUTED)


def chip_raw(lab, col):
    return (f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:11.5px;font-weight:600;white-space:nowrap;color:{col}">'
            f'<span style="width:6px;height:6px;border-radius:3px;background:{col}"></span>{lab}</span>')


def action(prog, aired, state):
    """The card's one action: Watch when the PC has the next episode, Get when a feed offers it."""
    if aired <= prog:
        return icon('chev', 16, MUTED, 1.5)
    if state == 'ready':
        return pill(f'▶ Watch ep {prog + 1}', True, small=True)
    if state == 'available':
        return pill(f'Get ep {prog + 1}', small=True)
    return icon('chev', 16, MUTED, 1.5)


def show_card(s, w=310):
    title, romaji, prog, eps, aired, nxt, state, ink = s
    air = f'ep {nxt[0]} airs {nxt[1]}' if nxt else 'finished airing'
    return f'''<article style="display:flex;gap:14px;padding:12px;border:1px solid {LINE};border-radius:8px;background:{SURF};width:{w}px;box-sizing:border-box">
{poster(92, 138, ink)}
<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:5px">
<span style="font-size:15px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{title}</span>
{sub(romaji, 13.5)}
<span style="margin-top:4px;font-size:12.5px;color:{MUTED};font-variant-numeric:tabular-nums">ep {prog} / {eps} · {aired} aired</span>
{bar(prog / eps)}
<span style="font-size:12px;color:{MUTED}">{air}</span>
<div style="margin-top:auto;display:flex;align-items:center;justify-content:space-between;gap:8px">{chip070(prog, eps, aired, nxt, state)}{action(prog, aired, state)}</div>
</div></article>'''


def watching_pc():
    cards = ''.join(show_card(s) for s in ordered())
    main = (d_header('Anime', 'watching · 6 shows · updated 3 min ago',
                     right_extra=pill('↻ Refresh')) +
            f'<div style="padding:22px 36px;display:grid;grid-template-columns:repeat(3,310px);gap:18px;overflow:hidden">{cards}</div>'
            f'<div style="padding:0 36px;font-size:12px;color:{MUTED}">Sorted: episodes to watch first, then by last updated on AniList. Click a show for its episodes.</div>')
    d_page('AN-Watching-PC.dc.html', 'Watching (PC)', main)


def p_top(title, subtitle):
    tex = texture('#FFFFFF', T['tex'] + .01, seed=13)
    return f'''<section style="position:relative;height:178px;flex:none;background-image:{tex};border-bottom:1px solid {LINE};overflow:hidden">
<div style="position:absolute;left:16px;top:50px">{circles(38, active=1, outline_others=True)}</div>
<div style="position:absolute;right:16px;bottom:0">{blue_trio(120, 96)}</div>
<div style="position:absolute;left:20px;bottom:18px;display:flex;flex-direction:column;gap:4px"><h1 style="margin:0">{serif(title, 40)}</h1>{sub(subtitle, 15.5)}</div></section>'''


def p_tabbar(active='Watching'):
    items = []
    for ic, lab in [('library', 'Watching'), ('sync', 'Sync'), ('settings', 'Settings')]:
        on = lab == active
        col = TEXT if on else MUTED
        m = mark(10) if on else '<span style="height:10px"></span>'
        items.append(f'<a href="#" style="flex:1;display:flex;flex-direction:column;align-items:center;gap:4px;font-size:10.5px;'
                     f'font-weight:{700 if on else 500};color:{col}">{icon(ic, 22, col, 1.5)}{lab}{m}</a>')
    return f'<nav style="flex:none;display:flex;padding:8px 6px 22px;background:{SIDE};border-top:1px solid {LINE}">{"".join(items)}</nav>'


def p_page(name, title, content, active='Watching'):
    body = f'''<div style="position:relative;width:390px;height:844px;display:flex;flex-direction:column;background:{BG};font-family:Inter,system-ui,sans-serif;color:{TEXT};overflow:hidden">
<div style="flex:1;min-height:0;display:flex;flex-direction:column;overflow:hidden">{content}</div>{p_tabbar(active)}</div>'''
    write(name, page(f'SnyBy 0.7.1 · {title}', body, 390, 844))


def watching_phone():
    rows = []
    for s in ordered()[:5]:
        title, romaji, prog, eps, aired, nxt, state, ink = s
        rows.append(f'''<div style="display:flex;gap:12px;padding:12px 20px;border-bottom:1px solid {LINE}">{poster(56, 84, ink)}
<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:4px"><span style="font-size:14.5px;font-weight:600">{title}</span>
<span style="font-size:12px;color:{MUTED}">ep {prog} / {eps}{' · ep ' + str(nxt[0]) + ' ' + nxt[1] if nxt else ''}</span>{bar(prog / eps)}
<div style="margin-top:2px">{chip070(prog, eps, aired, nxt, state)}</div></div></div>''')
    p_page('AN-Watching-Phone.dc.html', 'Watching (iPhone)', p_top('Anime', 'watching · 6 shows') + ''.join(rows))


def ep_rows(prog, aired, eps, wide=True, n=9):
    """0.7.1: the next episode is on the PC (Play), the one after is downloading, then a feed offers one."""
    out = []
    for e in range(1, min(eps, n) + 1):
        if e <= prog:
            st, col, right = 'watched', MUTED, f'<span style="color:{GREEN}">✓ watched on AniList</span>'
        elif e == prog + 1:
            st, col = 'next', TEXT
            right = (f'<span style="display:inline-flex;align-items:center;gap:12px"><span style="color:{MUTED}">1.4 GB · 1080p</span>{pill("▶ Play", True, small=True)}</span>'
                     if wide else f'<span style="color:{T["link"]};font-weight:600">on your PC · 1.4 GB</span>')
        elif e == prog + 2 and e <= aired:
            st, col = 'aired', TEXT
            right = (f'<span style="display:inline-flex;align-items:center;gap:10px;color:{ORANGE}">downloading · 42 %<span style="width:80px">{bar(.42, "80px", ORANGE)}</span></span>'
                     if wide else f'<span style="color:{ORANGE}">downloading on your PC · 42 %</span>')
        elif e <= aired:
            st, col = 'aired', TEXT
            right = (f'<span style="display:inline-flex;align-items:center;gap:12px"><span style="color:{MUTED}">My feed · 1080p · 1.3 GB</span>{pill("Download", small=True)}</span>'
                     if wide else f'<span style="color:{MUTED}">available · get it on your PC</span>')
        else:
            st, col, right = 'soon', dim(MUTED, .7), f'<span style="color:{dim(MUTED, .7)}">airs in 2 days</span>' if e == aired + 1 else f'<span style="color:{dim(MUTED, .7)}">not aired yet</span>'
        bg = f'background:{SURF};border-left:2px solid {T["acc"]};' if st == 'next' else 'border-left:2px solid transparent;'
        pad = '0 18px' if wide else '0 20px'
        out.append(f'<div style="display:flex;align-items:center;gap:16px;height:{46 if wide else 50}px;padding:{pad};{bg}border-bottom:1px solid {LINE}">'
                   f'<span style="width:30px;font-family:{SERIF};font-size:20px;color:{col}">{e}</span>'
                   f'<span style="flex:1;font-size:14px;color:{col}">Episode {e}</span><span style="font-size:12.5px">{right}</span></div>')
    return ''.join(out)


def show_pc():
    title, romaji, prog, eps, aired, nxt, state, ink = SHOWS[0]
    g = SETS[ink][0]
    sh = (f'<svg width="1048" height="300" viewBox="0 0 1048 300" aria-hidden="true" style="position:absolute;left:0;top:0">'
          f'<rect width="1048" height="300" fill="{dim(g, .16)}"/>'
          f'<path d="{figure(700, 130, 300, 40)}" fill="{dim(g, .26)}"/><path d="{figure(830, 150, 300, 10)}" fill="{dim(g, .3)}"/></svg>')
    head = f'''<section style="position:relative;height:300px;flex:none;border-bottom:1px solid {LINE};overflow:hidden">{sh}
<div style="position:absolute;left:36px;top:22px">{icon('back', 22, MUTED, 1.5)}</div>
<div style="position:absolute;left:36px;bottom:28px;display:flex;align-items:flex-end;gap:28px">
<div style="box-shadow:0 20px 50px rgba(0,0,0,.6)">{poster(150, 225, ink)}</div>
<div style="display:flex;flex-direction:column;gap:8px;padding-bottom:4px">{sub('tv · spring 2026 · 12 episodes', 16)}<h1 style="margin:0">{serif(title, 54)}</h1>{sub(romaji, 19)}
<div style="display:flex;align-items:center;gap:14px;margin-top:8px"><span style="font-size:13px;color:{MUTED}">ep {prog} / {eps}</span><div style="width:200px">{bar(prog / eps)}</div><span style="font-size:13px;color:{MUTED}">ep 8 airs in 2 days</span></div></div></div></section>'''
    side = f'''<aside style="width:280px;flex:none;padding:20px 0 0 22px;display:flex;flex-direction:column;gap:14px">
<div style="border:1px solid {LINE};border-radius:8px;background:{SURF};padding:14px 16px;display:flex;flex-direction:column;gap:10px">
{serif('This show', 21, w=400, ls=.08)}
<div style="font-size:13px;color:{MUTED}">Progress comes from AniList. Update it there; SnyBy reads it.</div>
{pill('Open on AniList ↗')}</div>
<div style="border:1px solid {LINE};border-radius:8px;background:{SURF};padding:14px 16px;display:flex;flex-direction:column;gap:10px">
{serif('Getting episodes', 21, w=400, ls=.08)}
<div style="font-size:13px;line-height:1.55;color:{MUTED}">Quality 1080p · group: the last one picked<br>From your feeds, your folders and links you add.</div>
{pill('＋ Add a link')}</div>
<div style="border:1px dashed {LINE};border-radius:8px;padding:12px 16px;display:flex;justify-content:space-between;align-items:center;font-size:12.5px;color:{dim(MUTED, .8)}">Keep on iPhone: next 3{later('later')}</div></aside>'''
    main = head + f'<div style="flex:1;min-height:0;display:flex;padding:0 36px 0 36px;overflow:hidden"><div style="flex:1;min-width:0;padding-top:12px">{ep_rows(prog, aired, eps)}</div>{side}</div>'
    d_page('AN-Show-PC.dc.html', 'Show page (PC)', main, player=False)


def show_phone():
    title, romaji, prog, eps, aired, nxt, state, ink = SHOWS[0]
    g = SETS[ink][0]
    content = f'''<section style="position:relative;flex:none;padding:54px 20px 18px;display:flex;gap:16px;align-items:flex-end;background:{dim(g, .16)};border-bottom:1px solid {LINE}">
<div style="position:absolute;left:14px;top:14px">{icon('back', 24, TEXT, 1.5)}</div>
{poster(96, 144, ink)}<div style="display:flex;flex-direction:column;gap:6px">{serif(title, 28)}{sub(romaji, 14.5)}
<span style="font-size:12px;color:{MUTED}">ep {prog} / {eps} · ep 8 in 2 days</span>{bar(prog / eps, '170px')}</div></section>
<div style="flex:1;overflow:hidden">{ep_rows(prog, aired, eps, wide=False, n=10)}</div>'''
    content += f'<div style="flex:none;padding:10px 20px 12px;font-size:12px;color:{MUTED};border-top:1px solid {LINE}">Episodes play on your PC for now; the iPhone shows where they are.</div>'
    p_page('AN-Show-Phone.dc.html', 'Show page (iPhone)', content)


def connect_pc():
    field = (f'<div style="display:flex;align-items:center;gap:10px;width:360px;height:44px;padding:0 16px;border-radius:22px;'
             f'background:{SURF};border:1px solid {LINE};font-size:15px;color:{MUTED}">your AniList username</div>')
    err = (f'<div style="display:flex;gap:10px;align-items:flex-start;width:520px;padding:12px 14px;border-radius:8px;'
           f'border:1px solid {dim(ORANGE, .6)};background:{dim(ORANGE, .12)};font-size:13px;line-height:1.5">'
           f'<span style="color:{ORANGE};font-weight:700">!</span><span>This list is private or doesn’t exist. Make it public in '
           f'<b>AniList › Settings › Lists</b>, or check the username.</span></div>')
    main = (d_header('Anime', 'your anilist watching list') +
            f'''<div style="flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;padding-bottom:40px">
{circles(120, active=1, outline_others=True)}
{serif('Connect AniList', 34)}
<div style="max-width:520px;text-align:center;font-size:14px;line-height:1.55;color:{MUTED}">Type your AniList username. SnyBy reads your public “Watching” list and your progress. It never writes to AniList and needs no password.</div>
<div style="display:flex;gap:10px;align-items:center">{field}{pill('Connect', True)}</div>
<div style="margin-top:14px">{sub('if the list is private', 14)}</div>{err}</div>''')
    d_page('AN-Connect-PC.dc.html', 'Connect AniList (PC)', main)


# ---- episodes on the PC (0.7.1; file names kept from when they were 'later') ----
def player_pc():
    vid = (f'<svg width="1280" height="720" viewBox="0 0 1280 720" aria-hidden="true" style="position:absolute;left:0;top:0">'
           f'<rect width="1280" height="720" fill="{dim(BLUE, .2)}"/><path d="{figure(420, 260, 720, 160)}" fill="{dim(PINK, .55)}"/>'
           f'<path d="{figure(600, 240, 720, 220)}" fill="{dim(ORANGE, .55)}"/></svg>')
    ctrl = f'''<div style="position:absolute;left:0;right:0;bottom:0;padding:60px 36px 24px;background:linear-gradient(transparent,rgba(0,0,0,.75))">
<div style="display:flex;align-items:center;gap:10px;font-size:12px;color:{MUTED};font-variant-numeric:tabular-nums">9:41<div style="position:relative;flex:1;height:3px;background:rgba(255,255,255,.2)">
<div style="position:absolute;left:0;top:0;bottom:0;width:41%;background:{BLUE}"></div>
<span style="position:absolute;left:6%;top:-3px;width:2px;height:9px;background:#fff8"></span><span style="position:absolute;left:92%;top:-3px;width:2px;height:9px;background:#fff8"></span></div>23:40</div>
<div style="display:flex;align-items:center;gap:20px;margin-top:14px">{icon('prev', 20, TEXT, 1.5)}<span style="width:44px;height:44px;border-radius:22px;background:{BLUE};display:flex;align-items:center;justify-content:center">{icon('pause', 18, '#fff')}</span>{icon('next', 20, TEXT, 1.5)}
<span style="font-size:13px">−10 s · +10 s</span><div style="flex:1;display:flex;flex-direction:column">{serif('Tidewater Signal', 20, w=400, ls=.06)}{sub('episode 6', 14)}</div>
<span style="font-size:13px;padding:6px 10px;border:1px solid {LINE};border-radius:6px">CC English (Full) · 日本語</span>{icon('volume', 18, TEXT, 1.5)}<span style="font-size:13px">⛶</span></div></div>'''
    skip = f'<div style="position:absolute;right:36px;bottom:140px">{pill("Skip opening ›")}</div>'
    tag = f'<div style="position:absolute;left:24px;top:20px;display:flex;gap:10px;align-items:center">{icon("back", 20, TEXT, 1.5)}<span style="font-size:12px;color:{MUTED}">F full screen · ← → 10 s · stops at the end</span></div>'
    subline = (f'<div style="position:absolute;left:0;right:0;bottom:160px;text-align:center;font-size:30px;font-weight:600;'
               f'text-shadow:0 2px 4px #000,0 0 2px #000">The tide is turning — can you hear it?</div>')
    body = (f'<div style="position:relative;width:1280px;height:720px;background:#000;font-family:Inter,system-ui,sans-serif;color:{TEXT};overflow:hidden">'
            f'{vid}{subline}{skip}{ctrl}{tag}</div>')
    write('AN-Later-Player-PC.dc.html', page('SnyBy 0.7.1 · Player (PC)', body, 1280, 720))


def downloads_pc():
    rows = [('Tidewater Signal · ep 6', '1080p · 1.4 GB', 'Downloading · 42 % · 6.1 MB/s · 38 peers', .42),
            ('Paper Moon Club · ep 10–11', 'batch · 2 of 12 files · 2.6 GB', 'Queued', 0),
            ('Orbit Bakery · ep 11', '1080p · 1.2 GB', 'Done · moved to library', 1)]
    rh = ''.join(f'<div style="display:flex;align-items:center;gap:16px;padding:14px 18px;border-top:1px solid {LINE}">'
                 f'<div style="flex:1;display:flex;flex-direction:column;gap:6px"><span style="font-size:14.5px;font-weight:600">{t}</span>'
                 f'<span style="font-size:12.5px;color:{MUTED}">{d} · {s}</span>{bar(f) if 0 < f < 1 else ""}</div>{icon("more", 18, MUTED)}</div>'
                 for t, d, s, f in rows)
    offer = (f'<div style="display:flex;align-items:center;gap:14px;padding:14px 18px;border:1px solid {LINE};border-radius:8px;background:{SURF}">'
             f'{poster(40, 60, 1)}<div style="flex:1;display:flex;flex-direction:column;gap:4px"><span style="font-size:14px;font-weight:600">Paper Moon Club · episode 10 available</span>'
             f'<span style="font-size:12.5px;color:{MUTED}">from your feed “My feed” · 1080p · GroupName · 1.3 GB · matched “Kami no Tsuki-bu - 10”</span></div>'
             f'{pill("Download", True)}{pill("Not this one")}</div>')
    main = (d_header('Downloads', 'anime · torrents run on this pc', right_extra=pill('＋ Add a link')) +
            f'<div style="padding:20px 36px;display:flex;flex-direction:column;gap:18px;overflow:hidden">'
            f'<div style="display:flex;align-items:center;gap:12px">{serif("Offers", 24, w=400, ls=.08)}</div>{offer}'
            f'{serif("Torrents", 24, w=400, ls=.08)}<div style="border:1px solid {LINE};border-radius:8px;background:{SURF}">{rh}</div>'
            f'<div style="font-size:12px;color:{MUTED};line-height:1.5">SnyBy downloads only from sources you add. Downloading copyrighted episodes without permission may be illegal where you live; you are responsible for what you download.</div></div>')
    d_page('AN-Later-Downloads-PC.dc.html', 'Downloads (PC)', main, active='Downloads')


def sources_pc():
    feeds = [('My feed', 'https://…/rss?…', 'checked 12 min ago · 3 matches'), ('Second feed', 'https://…', 'checked 12 min ago · 0 matches')]
    fh = ''.join(f'<div style="display:flex;align-items:center;gap:16px;padding:14px 18px;border-top:1px solid {LINE}">'
                 f'<div style="flex:1"><div style="font-size:14.5px;font-weight:600">{n}</div><div style="font-size:12.5px;color:{MUTED}">{u} · {s}</div></div>'
                 f'<span style="font-size:12.5px;color:{MUTED}">on</span></div>' for n, u, s in feeds)
    prefs = [('Resolution', '1080p'), ('Release group', 'the last one picked per show'), ('Seeding', 'off once done'),
             ('Speed limits', 'none'), ('Torrents at once', '2'), ('Folders you have', 'D:\\Anime (412 files, 9 unmatched)')]
    ph = ''.join(f'<div style="display:flex;align-items:center;gap:16px;padding:13px 18px;border-top:1px solid {LINE}">'
                 f'<span style="flex:1;font-size:14px">{a}</span><span style="font-size:13px;color:{MUTED}">{b}</span></div>' for a, b in prefs)
    main = (d_header('Sources', 'feeds and links you add', right_extra=pill('＋ Add a feed', True)) +
            f'<div style="padding:20px 36px;display:grid;grid-template-columns:1fr 1fr;gap:22px;overflow:hidden">'
            f'<div style="display:flex;flex-direction:column;gap:8px"><div style="display:flex;gap:12px;align-items:center">{serif("Release feeds", 24, w=400, ls=.08)}</div>'
            f'<div style="border:1px solid {LINE};border-radius:8px;background:{SURF}">{fh}</div>'
            f'<div style="font-size:12.5px;color:{MUTED};line-height:1.5">SnyBy comes with no source. Add RSS feeds whose items carry magnet or .torrent links; it offers the items that match a show you’re watching, and downloads only when you confirm.</div></div>'
            f'<div style="display:flex;flex-direction:column;gap:8px">{serif("Download preferences", 24, w=400, ls=.08)}'
            f'<div style="border:1px solid {LINE};border-radius:8px;background:{SURF}">{ph}</div></div></div>')
    d_page('AN-Later-Sources-PC.dc.html', 'Sources (PC)', main, active='Settings')


BOARDS = [picker_pc, picker_phone, switcher, watching_pc, watching_phone, show_pc, show_phone, connect_pc,
          player_pc, downloads_pc, sources_pc]

if __name__ == '__main__':
    for f in BOARDS:
        f()
