"""0.6.0 Task 1: the remaining screens in S1 Black paper (desktop and iPhone)."""
import gen_overhaul as gen
from gen_overhaul import write, ALBUMS, PLAYLISTS, PINK, BLUE, ORANGE, NAVY
from gen_060_sonnyboy import (PAPER, SERIF, CHANGES, page, icon, texture, figure, sb_art, trio,
                              pen_line, mark, bars, dim, mul, uid)

T = PAPER
ALBUM_TRACKS = [(1, 'Dream Lantern', '2:12'), (2, 'Zenzenzense (movie ver.)', '4:46'), (3, 'Sparkle', '8:54'),
                (4, 'Date', '1:40'), (5, 'Itomori High School', '2:30'), (6, 'Nandemonaiya', '5:44'),
                (7, 'Katawaredoki', '3:21'), (8, 'Yume no Tsuzuki', '2:03')]


def serif(text, size, *, w=300, ls=.14, italic=False, color=None):
    c = color or T['text']
    it = 'font-style:italic;' if italic else ''
    return (f'<span style="font-family:{SERIF};font-weight:{w};{it}font-size:{size}px;line-height:1.05;'
            f'letter-spacing:{ls}em;color:{c}">{text}</span>')


def sub(text, size=18):
    return serif(text.lower(), size, w=400, ls=.04, italic=True, color=T['muted'])


def pill(text, primary=False):
    if primary:
        st = f'background:{T["acc"]};color:{T["on_acc"]};'
    else:
        st = f'border:1px solid {T["line"]};color:{T["text"]};'
    return (f'<span style="display:inline-flex;align-items:center;height:36px;padding:0 16px;border-radius:18px;'
            f'{st}font-size:13.5px;font-weight:600;white-space:nowrap">{text}</span>')


def switch(on=True):
    bgc = T['acc'] if on else T['line']
    pos = 'right:3px' if on else 'left:3px'
    return (f'<span role="switch" aria-checked="{str(on).lower()}" style="position:relative;width:40px;height:22px;'
            f'border-radius:11px;background:{bgc};flex:none"><span style="position:absolute;top:3px;{pos};'
            f'width:16px;height:16px;border-radius:8px;background:#fff"></span></span>')


# ---- desktop --------------------------------------------------------------
def d_sidebar(active):
    text, muted, surf, line, side = T['text'], T['muted'], T['surf'], T['line'], T['side']
    nav = [('library', 'Library'), ('search', 'Search'), ('upload', 'Import'), ('download', 'Downloads'),
           ('stats', 'Stats'), ('sync', 'Sync'), ('settings', 'Settings')]
    navh = []
    for ic, lab in nav:
        on = lab == active
        col = text if on else muted
        bgc = f'background:{surf};' if on else ''
        m = f'<span style="margin-left:auto">{mark(16)}</span>' if on else ''
        navh.append(f'<a href="#" style="display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;'
                    f'border-radius:10px;font-size:14px;font-weight:500;color:{col};{bgc}">'
                    f'{icon(ic, 18, col, 1.5)}<span>{lab}</span>{m}</a>')
    pls = ''.join(
        f'<a href="#" style="display:flex;align-items:center;gap:10px;height:34px;padding:0 12px;border-radius:8px;'
        f'font-size:13.5px;color:{muted}">{sb_art(22, i + 2, radius=5, shadows=False)}<span>{n}</span></a>'
        for i, n in enumerate(PLAYLISTS))
    return f'''<nav aria-label="Main" style="width:232px;flex:none;box-sizing:border-box;padding:22px 14px;background:{side};border-right:1px solid {line};display:flex;flex-direction:column;gap:4px">
<div style="display:flex;align-items:center;gap:12px;padding:0 10px 20px">{gen.logo(30)}<span style="font-family:{SERIF};font-weight:500;font-size:22px;letter-spacing:.22em;color:{text}">SnyBy</span></div>
{''.join(navh)}
<div style="font-family:{SERIF};font-style:italic;font-size:15px;color:{muted};padding:22px 12px 6px">playlists</div>
{pls}
<a href="#" style="margin-top:auto;padding:12px;font-family:{SERIF};font-size:14px;letter-spacing:.08em;color:{muted}">version 0.6.0 <span style="font-style:italic;color:{T['link']}">· what's new</span></a>
</nav>'''


def d_player():
    text, muted, line, side, acc = T['text'], T['muted'], T['line'], T['side'], T['acc']
    return f'''<footer style="height:80px;flex:none;box-sizing:border-box;padding:0 24px;background:{side};border-top:1px solid {line};display:flex;align-items:center;gap:24px">
<div style="display:flex;align-items:center;gap:12px;width:300px">{sb_art(50, 0, radius=3)}<div style="display:flex;flex-direction:column;min-width:0">{serif('Sparkle', 21, w=400, ls=.06)}{sub('radwimps · your name.', 14.5)}</div></div>
<div style="flex:1;display:flex;flex-direction:column;align-items:center;gap:8px">
<div style="display:flex;align-items:center;gap:20px">{icon('shuffle', 18, muted, 1.5)}{icon('prev', 20, text, 1.5)}
<span style="width:40px;height:40px;border-radius:20px;background:{acc};display:flex;align-items:center;justify-content:center">{icon('pause', 18, T['on_acc'])}</span>
{icon('next', 20, text, 1.5)}{icon('repeat', 18, muted, 1.5)}</div>
<div style="display:flex;align-items:center;gap:10px;width:100%;max-width:520px;font-size:11.5px;color:{muted};font-variant-numeric:tabular-nums">3:12<div style="position:relative;flex:1;height:2px;background:{line}"><div style="position:absolute;left:0;top:0;bottom:0;width:36%;background:{acc}"></div><div style="position:absolute;left:36%;top:-4px;width:10px;height:10px;margin-left:-5px;border-radius:5px;background:{text}"></div></div>8:54</div>
</div>
<div style="width:300px;display:flex;align-items:center;justify-content:flex-end;gap:14px">{icon('eq', 18, muted, 1.5)}{icon('queue', 18, muted, 1.5)}{icon('volume', 18, muted, 1.5)}<div style="width:90px;height:2px;background:{line}"><div style="width:70%;height:2px;background:{muted}"></div></div></div>
</footer>'''


def d_page(name, title, active, main):
    tex = texture('#FFFFFF', T['tex'], seed=3)
    body = f'''<div style="width:1280px;height:844px;display:flex;flex-direction:column;background:{T['bg']};font-family:Inter,system-ui,sans-serif;color:{T['text']};overflow:hidden">
<div style="flex:1;min-height:0;display:flex">{d_sidebar(active)}<main style="flex:1;min-width:0;display:flex;flex-direction:column;background-color:{T['bg']};background-image:{tex}">{main}</main></div>{d_player()}</div>'''
    css = '.t6{border-collapse:separate;border-spacing:0 2px}.t6 td{padding:0 12px 0 0}'
    write(name, page(f'SnyBy 0.6.0 S1 · {title}', body, 1280, 844, css))


def d_header(title, subtitle, h=176, right=None):
    right = trio(260, h - 24, .72, anim=True) if right is None else right
    return f'''<section aria-label="{title}" style="position:relative;height:{h}px;flex:none;border-bottom:1px solid {T['line']};overflow:hidden">
<div style="position:absolute;right:36px;bottom:0">{right}</div>
<div style="position:absolute;left:36px;bottom:28px;display:flex;flex-direction:column;gap:6px"><h1 style="margin:0">{serif(title, 54)}</h1>{sub(subtitle, 19)}</div></section>'''


def card(title, rows):
    line, surf, muted = T['line'], T['surf'], T['muted']
    inner = []
    for i, (lab, sb, right) in enumerate(rows):
        top = f'border-top:1px solid {line};' if i else ''
        s = f'<div style="font-size:12.5px;color:{muted};margin-top:2px">{sb}</div>' if sb else ''
        inner.append(f'<div style="display:flex;align-items:center;gap:16px;padding:14px 18px;{top}">'
                     f'<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:500">{lab}</div>{s}</div>{right}</div>')
    return (f'<section style="display:flex;flex-direction:column;gap:8px"><h2 style="margin:0">{serif(title, 22, w=400, ls=.08)}</h2>'
            f'<div style="border:1px solid {line};border-radius:8px;background:{surf}">{"".join(inner)}</div></section>')


def d_album():
    text, muted, surf, line, acc = T['text'], T['muted'], T['surf'], T['line'], T['acc']
    sh = (f'<svg width="1048" height="300" viewBox="0 0 1048 300" aria-hidden="true" style="position:absolute;left:0;top:0">'
          f'<path d="{figure(680, 130, 300, 40)}" fill="{dim(PINK, .22)}"/><path d="{figure(800, 150, 300, 10)}" fill="{dim(ORANGE, .22)}"/>'
          f'<path d="{figure(915, 133, 300, 60)}" fill="{dim(BLUE, .3)}"/></svg>')
    head = f'''<section style="position:relative;height:300px;flex:none;border-bottom:1px solid {line};overflow:hidden">{sh}
<div style="position:absolute;left:36px;top:22px">{icon('back', 22, muted, 1.5)}</div>
<div style="position:absolute;left:36px;bottom:30px;display:flex;align-items:flex-end;gap:30px">
<div style="box-shadow:0 20px 50px rgba(0,0,0,.6)">{sb_art(200, 0, radius=2)}</div>
<div style="display:flex;flex-direction:column;gap:8px;padding-bottom:4px">{sub('album', 16)}<h1 style="margin:0">{serif('Your Name.', 60)}</h1>{sub('radwimps · 2016 · 27 songs · 1 h 2 min', 19)}
<div style="display:flex;gap:10px;margin-top:10px">{pill('▶ Play', True)}{pill('Shuffle')}{pill('···')}</div></div></div></section>'''
    rows = []
    for n, t, tm in ALBUM_TRACKS:
        on = t == 'Sparkle'
        rb = f'background:{surf};' if on else ''
        num = bars(size=16) if on else str(n)
        rows.append(f'<tr><td style="{rb}color:{muted};font-size:13px;padding-left:14px;height:40px;border-radius:6px 0 0 6px;width:40px">{num}</td>'
                    f'<td style="{rb}font-size:14px;font-weight:{600 if on else 500};color:{acc if on else text}">{t}</td>'
                    f'<td style="{rb}font-size:13.5px;color:{muted}">RADWIMPS</td>'
                    f'<td style="{rb}font-size:13px;color:{muted};text-align:right;padding-right:14px;font-variant-numeric:tabular-nums;border-radius:0 6px 6px 0">{tm}</td></tr>')
    table = f'<table class="t6" style="width:100%"><tbody>{"".join(rows)}</tbody></table>'
    d_page('SB-D-Album.dc.html', 'Album (desktop)', 'Library',
           head + f'<div style="flex:1;min-height:0;overflow:hidden;padding:12px 36px 0">{table}</div>')


def d_settings():
    muted = T['muted']
    about = card('About', [
        ('Version', f'<a href="#" style="color:{T["link"]};font-family:{SERIF};font-style:italic;font-size:15px">0.6.0 · see what’s new</a>', pill('Check now')),
        ('Automatic update check', 'Once a day at most, on GitHub. Nothing about you is sent.', switch(True)),
    ])
    look = card('Appearance', [
        ('Animations', 'Slow ink shapes in headers, Now playing and empty pages. Also off when Windows asks for less motion.', switch(True)),
    ])
    sound = card('Sound', [
        ('Equalizer', 'Late night', f'<span style="display:flex;align-items:center;gap:6px;color:{muted};font-size:13px">Off {icon("chev", 16, muted, 1.5)}</span>'),
        ('Crossfade', 'Off', switch(False)),
    ])
    lib = card('Library', [
        ('Music folder', 'D:\\Music', pill('Change')),
        ('Also write tags into files in my folders', '', switch(False)),
    ])
    main = d_header('Settings', 'this pc · synced with 1 device') + (
        f'<div style="flex:1;min-height:0;overflow:hidden;padding:22px 36px 0;display:grid;grid-template-columns:1fr 1fr;gap:22px 28px;align-content:start">'
        f'{look}{about}{sound}{lib}</div>')
    d_page('SB-D-Settings.dc.html', 'Settings (desktop)', 'Settings', main)


def d_downloads_empty():
    muted = T['muted']
    main = d_header('Downloads', 'nothing downloading', right='') + f'''<div style="flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:16px;padding-bottom:40px">
{trio(240, 150, .62, anim=True)}{serif('nothing here yet', 30, w=400, ls=.06, italic=True, color=muted)}
<div style="font-size:14px;color:{muted};max-width:380px;text-align:center;line-height:1.5">Search for a song or an album, then choose Download. It shows here while it comes in.</div>
{pill('Go to Search', True)}</div>'''
    d_page('SB-D-Downloads-Empty.dc.html', 'Downloads, empty (desktop)', 'Downloads', main)


def meet_svg(w=360, h=200):
    c = uid('s')
    a = ('<animate attributeName="cx" values="{0};{1};{0}" dur="3.2s" repeatCount="indefinite" '
         'calcMode="spline" keySplines=".45 0 .55 1;.45 0 .55 1"/>')
    r = h * .3
    l0, l1, r0, r1 = w / 2 - r * .9, w / 2 - r * .45, w / 2 + r * .9, w / 2 + r * .45
    return (f'<svg width="{w}" height="{h}" viewBox="0 0 {w} {h}" aria-hidden="true"><defs>'
            f'<circle id="{c}a" cx="{l0}" cy="{h / 2}" r="{r}">{a.format(l0, l1)}</circle><clipPath id="{c}c"><use href="#{c}a"/></clipPath></defs>'
            f'<use href="#{c}a" fill="{PINK}"/><circle cx="{r0}" cy="{h / 2}" r="{r}" fill="{BLUE}">{a.format(r0, r1)}</circle>'
            f'<g clip-path="url(#{c}c)"><circle cx="{r0}" cy="{h / 2}" r="{r}" fill="{mul(PINK, BLUE)}">{a.format(r0, r1)}</circle></g></svg>')


def d_sync():
    text, muted, surf, line = T['text'], T['muted'], T['surf'], T['line']

    def dev(ic, n, s):
        return (f'<div style="display:flex;flex-direction:column;align-items:center;gap:6px;width:160px">{icon(ic, 30, text, 1.4)}'
                f'{serif(n, 24, w=400, ls=.06)}{sub(s, 15)}</div>')
    main = d_header('Sync', 'connected · last sync 2 min ago', right='') + f'''<div style="flex:1;display:flex;flex-direction:column;align-items:center;gap:26px;padding-top:30px">
<div style="display:flex;align-items:center;gap:10px">{dev('pc', 'This PC', 'windows')}{meet_svg()}{dev('device', 'iPhone', 'ios · same wi-fi')}</div>
<div style="display:flex;gap:12px">{pill('Sync now', True)}{pill('Pair a device')}</div>
<div style="width:620px;border:1px solid {line};border-radius:8px;background:{surf};font-size:13.5px">
<div style="display:flex;justify-content:space-between;padding:12px 18px"><span>Songs on the iPhone</span><span style="color:{muted}">1,204 of 4,512 · 7.9 GB</span></div>
<div style="display:flex;justify-content:space-between;padding:12px 18px;border-top:1px solid {line}"><span>Last change sent</span><span style="color:{muted}">Playlist “Late night”, 2 min ago</span></div></div></div>'''
    d_page('SB-D-Sync.dc.html', 'Sync (desktop)', 'Sync', main)


# ---- iPhone ---------------------------------------------------------------
def p_tabbar(active):
    text, muted, line, side = T['text'], T['muted'], T['line'], T['side']
    tabs = [('library', 'Library'), ('search', 'Search'), ('upload', 'Import'), ('sync', 'Sync'), ('settings', 'Settings')]
    items = []
    for ic, lab in tabs:
        on = lab == active
        col = text if on else muted
        m = mark(10) if on else '<span style="height:10px"></span>'
        items.append(f'<a href="#" style="flex:1;display:flex;flex-direction:column;align-items:center;gap:4px;font-size:10.5px;'
                     f'font-weight:{700 if on else 500};color:{col}">{icon(ic, 22, col, 1.5)}{lab}{m}</a>')
    return (f'<nav aria-label="Tabs" style="flex:none;display:flex;padding:8px 6px 22px;background:{side};'
            f'border-top:1px solid {line}">{"".join(items)}</nav>')


def p_mini():
    return f'''<div style="flex:none;margin:0 10px 8px;display:flex;align-items:center;gap:10px;padding:8px;border-radius:8px;background:{T['surf']};border:1px solid {T['line']}">
{sb_art(40, 0, radius=2, shadows=False)}<div style="flex:1;min-width:0;display:flex;flex-direction:column">{serif('Sparkle', 18, w=400, ls=.06)}{sub('radwimps', 13.5)}</div>
<span style="width:36px;height:36px;border-radius:18px;background:{T['acc']};display:flex;align-items:center;justify-content:center">{icon('pause', 16, T['on_acc'])}</span></div>'''


def p_page(name, title, active, content):
    body = f'''<div style="position:relative;width:390px;height:844px;display:flex;flex-direction:column;background:{T['bg']};font-family:Inter,system-ui,sans-serif;color:{T['text']};overflow:hidden">
<div style="flex:1;min-height:0;display:flex;flex-direction:column;overflow:hidden">{content}</div>{p_mini()}{p_tabbar(active)}</div>'''
    write(name, page(f'SnyBy 0.6.0 S1 · {title}', body, 390, 844))


def p_header(title, subtitle, h=170):
    tex = texture('#FFFFFF', T['tex'] + .01, seed=11)
    return f'''<section style="position:relative;height:{h}px;flex:none;background-image:{tex};border-bottom:1px solid {T['line']};overflow:hidden">
<div style="position:absolute;right:16px;bottom:0">{trio(130, 100, .7, anim=True)}</div>
<div style="position:absolute;left:20px;bottom:20px;display:flex;flex-direction:column;gap:4px"><h1 style="margin:0">{serif(title, 40)}</h1>{sub(subtitle, 16)}</div></section>'''


def p_library():
    text, muted, acc = T['text'], T['muted'], T['acc']
    tabs = []
    for i, t in enumerate(['Tracks', 'Albums', 'Artists', 'Playlists']):
        on = i == 1
        u = pen_line(len(t) * 8 + 4, acc) if on else '<span style="height:8px"></span>'
        tabs.append(f'<a href="#" style="display:flex;flex-direction:column;gap:2px;font-size:14px;font-weight:{600 if on else 500};'
                    f'padding-top:10px;color:{text if on else muted}">{t}{u}</a>')
    grid = ''.join(
        f'<a href="#" style="display:flex;flex-direction:column;gap:5px">{sb_art(166, c, radius=3)}'
        f'<span style="font-size:13.5px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{t}</span>'
        f'<span style="margin-top:-4px">{sub(a, 14)}</span></a>' for t, a, c in ALBUMS[:4])
    content = (p_header('Library', '4,512 songs · 312 albums') +
               f'<div style="display:flex;gap:22px;padding:0 20px;border-bottom:1px solid {T["line"]}">{"".join(tabs)}</div>'
               f'<div style="display:grid;grid-template-columns:1fr 1fr;gap:18px;padding:16px 20px;overflow:hidden">{grid}</div>')
    p_page('SB-P-Library.dc.html', 'Library (iPhone)', 'Library', content)


def p_album():
    text, muted, surf, acc = T['text'], T['muted'], T['surf'], T['acc']
    sh = (f'<svg width="390" height="330" viewBox="0 0 390 330" aria-hidden="true" style="position:absolute;left:0;top:0">'
          f'<path d="{figure(-40, 100, 330, 90)}" fill="{dim(PINK, .24)}"/><path d="{figure(330, 100, 330, 60)}" fill="{dim(ORANGE, .24)}"/></svg>')
    rows = []
    for n, t, tm in ALBUM_TRACKS[:6]:
        on = t == 'Sparkle'
        rb = f'background:{surf};' if on else ''
        rows.append(f'<div style="display:flex;align-items:center;gap:14px;height:46px;padding:0 20px;{rb}">'
                    f'<span style="width:18px;color:{muted};font-size:13px">{bars(size=16) if on else n}</span>'
                    f'<span style="flex:1;font-size:14.5px;font-weight:{600 if on else 500};color:{acc if on else text}">{t}</span>'
                    f'<span style="font-size:12.5px;color:{muted};font-variant-numeric:tabular-nums">{tm}</span></div>')
    content = f'''<section style="position:relative;flex:none;padding:56px 20px 16px;display:flex;flex-direction:column;align-items:center;gap:8px;overflow:hidden">{sh}
<div style="position:absolute;left:14px;top:50px">{icon('back', 24, text, 1.5)}</div>
<div style="position:relative;box-shadow:0 20px 50px rgba(0,0,0,.6)">{sb_art(190, 0, radius=2)}</div>
<h1 style="position:relative;margin:12px 0 0;text-align:center">{serif('Your Name.', 38)}</h1>
<span style="position:relative">{sub('radwimps · 2016 · 27 songs', 16)}</span>
<div style="position:relative;display:flex;gap:10px;margin-top:8px">{pill('▶ Play', True)}{pill('Shuffle')}</div></section>
<div style="flex:1;overflow:hidden">{''.join(rows)}</div>'''
    p_page('SB-P-Album.dc.html', 'Album (iPhone)', 'Library', content)


def p_search():
    muted, surf, line = T['muted'], T['surf'], T['line']
    field = (f'<div style="margin:56px 20px 10px;display:flex;align-items:center;gap:10px;height:44px;padding:0 14px;border-radius:22px;background:{surf};border:1px solid {line}">'
             f'{icon("search", 18, muted, 1.5)}<span style="flex:1;font-size:15px">kai</span>{icon("x", 16, muted, 1.5)}</div>')
    songs = ''.join(
        f'<div style="display:flex;align-items:center;gap:12px;height:56px">{sb_art(42, c, radius=2, shadows=False)}'
        f'<div style="flex:1;min-width:0;display:flex;flex-direction:column"><span style="font-size:14.5px;font-weight:600">{t}</span>'
        f'<span style="font-size:12.5px"><a href="#" style="color:{T["link"]}">{a}</a> · <a href="#" style="color:{muted}">{al}</a></span></div>{icon("more", 18, muted)}</div>'
        for t, a, al, c in [('Kaikai Kitan', 'Eve', 'Kaikai Kitan', 5), ('Kaikai Kitan (TV size)', 'Eve', 'Smile', 4),
                            ('Kaiju no Hanauta', 'Vaundy', 'strobo', 2)])
    albums = ''.join(f'<div style="display:flex;flex-direction:column;gap:5px;width:110px">{sb_art(110, c, radius=3)}'
                     f'<span style="font-size:13px;font-weight:600">{t}</span></div>'
                     for t, c in [('Kaikai Kitan', 5), ('Smile', 4), ('strobo', 2)])
    content = (field +
               f'<div style="padding:4px 20px;overflow:hidden">{serif("Songs", 24, w=400, ls=.08)}{songs}'
               f'<div style="margin-top:14px">{serif("Albums", 24, w=400, ls=.08)}</div>'
               f'<div style="display:flex;gap:12px;margin-top:8px">{albums}</div></div>')
    p_page('SB-P-Search.dc.html', 'Search (iPhone)', 'Search', content)


def p_settings():
    muted, line, surf = T['muted'], T['line'], T['surf']

    def group(title, rows):
        inner = []
        for i, (lab, s, r) in enumerate(rows):
            top = f'border-top:1px solid {line};' if i else ''
            sd = f'<div style="font-size:12px;color:{muted};margin-top:2px">{s}</div>' if s else ''
            inner.append(f'<div style="display:flex;align-items:center;gap:12px;padding:13px 16px;{top}">'
                         f'<div style="flex:1;min-width:0"><div style="font-size:14.5px">{lab}</div>{sd}</div>{r}</div>')
        return (f'<div style="padding:0 16px;margin-top:16px">{sub(title, 16)}'
                f'<div style="margin-top:6px;border:1px solid {line};border-radius:8px;background:{surf}">{"".join(inner)}</div></div>')
    content = (p_header('Settings', 'this iphone · synced with this pc') +
               group('appearance', [('Animations', 'Also off when iOS asks for less motion.', switch(True))]) +
               group('sound', [('Equalizer', 'Off', icon('chev', 16, muted, 1.5)), ('Crossfade', 'Off', switch(False))]) +
               group('about', [('Version', f'<span style="color:{T["link"]}">0.6.0 · see what’s new</span>', icon('chev', 16, muted, 1.5))]))
    p_page('SB-P-Settings.dc.html', 'Settings (iPhone)', 'Settings', content)


def p_whats_new():
    text, line, side, acc = T['text'], T['line'], T['side'], T['acc']
    tex = texture('#FFFFFF', T['tex'], seed=5)
    entries = []
    for k, (v, d, items) in enumerate(CHANGES[:3]):
        tag = (f'<span style="margin-left:auto;font-size:10px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;'
               f'padding:3px 7px;border-radius:9px;background:{acc};color:{NAVY}">You have this</span>') if k == 0 else ''
        li = ''.join(f'<li style="margin-bottom:4px">{t}</li>' for t in items)
        entries.append(f'<section style="padding:12px 0;border-top:1px solid {line}"><div style="display:flex;align-items:baseline;gap:10px">'
                       f'{serif(v, 24, w=400, ls=.08)}{sub(d, 14)}{tag}</div>'
                       f'<ul style="margin:6px 0 0;padding-left:18px;font-size:13.5px;line-height:1.5">{li}</ul></section>')
    body = f'''<div style="position:relative;width:390px;height:844px;background:{T['bg']};font-family:Inter,system-ui,sans-serif;color:{text};overflow:hidden">
<div style="position:absolute;inset:0;opacity:.3;padding:60px 20px">{serif('Settings', 40)}</div>
<div style="position:absolute;inset:0;background:rgba(4,3,10,.55)"></div>
<div role="dialog" aria-label="What's new in SnyBy" style="position:absolute;left:0;right:0;bottom:0;top:70px;border-radius:14px 14px 0 0;border-top:1px solid {line};background-color:{side};background-image:{tex};display:flex;flex-direction:column;overflow:hidden">
<div style="align-self:center;width:40px;height:4px;border-radius:2px;background:{line};margin-top:8px"></div>
<div style="position:relative;height:150px;flex:none;border-bottom:1px solid {line};overflow:hidden">
<div style="position:absolute;right:14px;bottom:0">{trio(104, 84, .78, anim=True)}</div>
<div style="position:absolute;left:20px;bottom:20px;display:flex;flex-direction:column;gap:4px">{serif('What’s new', 34)}{sub('snyby · version 0.6.0', 16)}</div></div>
<div style="flex:1;min-height:0;overflow:hidden;padding:0 20px">{''.join(entries)}</div>
<div style="flex:none;padding:12px 20px 30px;display:flex;justify-content:space-between;align-items:center;border-top:1px solid {line}">
<a href="#" style="font-family:{SERIF};font-style:italic;font-size:15px;color:{T['link']}">all releases</a>{pill('Got it', True)}</div></div></div>'''
    write('SB-P-WhatsNew.dc.html', page("SnyBy 0.6.0 S1 · What's new (iPhone)", body, 390, 844))


SCREENS = [d_album, d_settings, d_downloads_empty, d_sync, p_library, p_album, p_search, p_settings, p_whats_new]

if __name__ == '__main__':
    for f in SCREENS:
        f()
