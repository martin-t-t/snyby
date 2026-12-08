"""Generates the M3 Ultraviolet mockups (search, downloads, import) in the
same inline-style HTML format as the existing ones."""
import os, sys

OUT = sys.argv[1]

BG, SURF, TINT, BORDER = '#0F0F11', '#18181B', '#241D3D', '#27272A'
TEXT, MUTED, ACC, ACCT = '#FAFAFA', '#A1A1AA', '#7C5CFF', '#A994FF'
OK, WARN, ERR = '#4ADE80', '#FBBF24', '#F87171'

ICONS = {
    'library': '<path d="M4 19V5M9 19V5M14 19l-3-14M19 19l-3-14"></path>',
    'search': '<circle cx="11" cy="11" r="7"></circle><path d="M20 20l-3.5-3.5"></path>',
    'import': '<path d="M12 3v12"></path><path d="M7 10l5 5 5-5"></path><path d="M5 21h14"></path>',
    'downloads': '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"></path><path d="M7 10l5 5 5-5"></path><path d="M12 15V3"></path>',
    'sync': '<path d="M21 2v6h-6"></path><path d="M3 12a9 9 0 0 1 15-6.7L21 8"></path><path d="M3 22v-6h6"></path><path d="M21 12a9 9 0 0 1-15 6.7L3 16"></path>',
    'settings': '<circle cx="12" cy="12" r="3"></circle><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"></path>',
    'plus': '<path d="M12 5v14M5 12h14"></path>',
    'check': '<path d="M5 12l5 5 9-10"></path>',
    'more': '<circle cx="5" cy="12" r="1"></circle><circle cx="12" cy="12" r="1"></circle><circle cx="19" cy="12" r="1"></circle>',
    'close': '<path d="M6 6l12 12M18 6L6 18"></path>',
    'clock': '<circle cx="12" cy="12" r="9"></circle><path d="M12 7v5l3 2"></path>',
    'alert': '<path d="M12 3l10 18H2z"></path><path d="M12 10v4M12 18h.01"></path>',
    'link': '<path d="M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-1 1"></path><path d="M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l1-1"></path>',
    'up': '<path d="M12 19V5"></path><path d="M5 12l7-7 7 7"></path>',
    'pause': '<path d="M8 5v14M16 5v14"></path>',
    'back': '<path d="M15 18l-6-6 6-6"></path>',
    'pc': '<rect x="2" y="3" width="20" height="14" rx="2"></rect><path d="M8 21h16M12 17v4"></path>',
    'phone': '<rect x="6" y="2" width="12" height="20" rx="2"></rect><path d="M11 18h2"></path>',
    'play': '<path d="M7 4l13 8-13 8z"></path>',
    'refresh': '<path d="M21 2v6h-6"></path><path d="M21 13a9 9 0 1 1-3-7.7L21 8"></path>',
    'next': '<path d="M6 6l8 6-8 6z"></path><path d="M18 6v12"></path>',
    'music': '<path d="M9 18V5l12-2v13"></path><circle cx="6" cy="18" r="3"></circle><circle cx="18" cy="16" r="3"></circle>',
}

def icon(name, size=18, color=MUTED, sw=2):
    return (f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" aria-hidden="true" fill="none" '
            f'stroke="{color}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round">{ICONS[name]}</svg>')

COVERS = [('#3B2A66', '#A78BFA', 9, 9), ('#6D28D9', '#C4B5FD', 14, 6), ('#2C2142', '#B794F6', 5, 12),
          ('#4C1D95', '#F0ABFC', 16, 3), ('#1E1B4B', '#818CF8', 3, 15), ('#312E81', '#F9A8D4', 12, 14),
          ('#3F1D38', '#FDBA74', 7, 4), ('#0F2A2E', '#5EEAD4', 10, 10)]

def cover(i, size=44, radius=10, circle=False):
    bg, dot, l, t = COVERS[i % len(COVERS)]
    k = size / 44
    r = '50%' if circle else f'{radius}px'
    return (f'<div aria-hidden="true" style="width:{size}px;height:{size}px;flex:none;position:relative;overflow:hidden;'
            f'border-radius:{r};background:{bg}"><div style="position:absolute;left:{l*k:.0f}px;top:{t*k:.0f}px;'
            f'width:{24*k:.0f}px;height:{24*k:.0f}px;border-radius:50%;background:{dot}"></div></div>')

def h1(t, size=28):
    return (f'<h1 style="margin:0;font-family:\'Sora\';font-size:{size}px;font-weight:600;letter-spacing:-0.02em;'
            f'line-height:1.1;color:{TEXT}">{t}</h1>')

def h2(t, extra=''):
    return f'<h2 style="margin:0;font-family:\'Sora\';font-size:16px;font-weight:600;color:{TEXT}{extra}">{t}</h2>'

def btn(label, kind='primary', ic=None, small=False, href=None):
    h = 36 if small else 40
    pad = '0 14px' if small else '0 18px'
    if kind == 'primary':
        st, c = f'background:{ACC};color:#FFFFFF;border:0', '#FFFFFF'
    elif kind == 'tint':
        st, c = f'background:{TINT};color:{TEXT};border:0', TEXT
    elif kind == 'danger':
        st, c = f'background:transparent;color:{ERR};border:1px solid {BORDER}', ERR
    else:
        st, c = f'background:transparent;color:{TEXT};border:1px solid {BORDER}', TEXT
    i = icon(ic, 16 if small else 18, c) if ic else ''
    tag = 'a' if href else 'button'
    hr = f' href="{href}"' if href else ''
    return (f'<{tag}{hr} style="height:{h}px;box-sizing:border-box;padding:{pad};display:inline-flex;align-items:center;'
            f'gap:8px;flex:none;border-radius:999px;font-family:inherit;font-size:{13 if small else 14}px;font-weight:600;'
            f'cursor:pointer;text-decoration:none;white-space:nowrap;{st}">{i}{label}</{tag}>')

def ibtn(name, label, bg='transparent', color=MUTED, size=36, isize=20):
    return (f'<button aria-label="{label}" style="width:{size}px;height:{size}px;flex:none;border:0;padding:0;display:flex;'
            f'align-items:center;justify-content:center;cursor:pointer;border-radius:999px;background:{bg}">'
            f'{icon(name, isize, color)}</button>')

def addbtn(label='Add'):
    return (f'<button aria-label="{label}" style="width:32px;height:32px;flex:none;border:1px solid {BORDER};padding:0;'
            f'display:flex;align-items:center;justify-content:center;cursor:pointer;border-radius:999px;background:transparent">'
            f'{icon("plus", 16, TEXT)}</button>')

def card(inner, gap=14, pad=20, extra=''):
    return (f'<div style="background:{SURF};border:1px solid {BORDER};border-radius:14px;padding:{pad}px;display:flex;'
            f'flex-direction:column;gap:{gap}px;{extra}">{inner}</div>')

def chip(t, on=False):
    st = f'background:{TINT};color:{ACCT};border:1px solid {TINT}' if on else f'background:transparent;color:{MUTED};border:1px solid {BORDER}'
    return (f'<span style="height:32px;box-sizing:border-box;padding:0 14px;display:inline-flex;align-items:center;'
            f'border-radius:999px;font-size:13px;font-weight:{600 if on else 500};{st}">{t}</span>')

def bar(pct, h=4, w='100%'):
    return (f'<div style="height:{h}px;width:{w};background:{BORDER};border-radius:{h}px;overflow:hidden">'
            f'<div style="width:{pct}%;height:{h}px;background:{ACC};border-radius:{h}px"></div></div>')

def state(kind, text=None):
    """Small status label used on search results and pending songs."""
    if kind == 'in':
        return f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{OK};white-space:nowrap">{icon("check", 14, OK)}{text or "In library"}</span>'
    if kind == 'dl':
        return f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{ACCT};white-space:nowrap">{icon("downloads", 14, ACCT)}{text}</span>'
    if kind == 'wait':
        return f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{MUTED};white-space:nowrap">{icon("clock", 14, MUTED)}{text or "Waiting for a device"}</span>'
    if kind == 'nf':
        return f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{WARN};white-space:nowrap">{icon("alert", 14, WARN)}{text or "Not found"}</span>'
    if kind == 'up':
        return f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{ACCT};white-space:nowrap">{icon("up", 14, ACCT)}{text}</span>'
    return ''

def switch(on=True, label=''):
    bg = ACC if on else BORDER
    j = 'flex-end' if on else 'flex-start'
    return (f'<button role="switch" aria-checked="{"true" if on else "false"}" aria-label="{label}" style="width:44px;height:26px;'
            f'flex:none;border:0;padding:3px;border-radius:999px;cursor:pointer;background:{bg};display:flex;justify-content:{j}">'
            f'<span style="width:20px;height:20px;border-radius:50%;background:#FFFFFF;display:block"></span></button>')

def segmented(options, active):
    items = ''.join(
        f'<span style="flex:1;text-align:center;padding:8px 0;border-radius:8px;font-size:13px;font-weight:{600 if o == active else 500};'
        f'color:{ACCT if o == active else MUTED};background:{TINT if o == active else "transparent"}">{o}</span>' for o in options)
    return f'<div role="radiogroup" style="display:flex;gap:4px;padding:4px;border:1px solid {BORDER};border-radius:10px">{items}</div>'

def search_field(value, ph='Songs, albums, artists, or paste a link', h=48):
    return (f'<label style="display:flex;align-items:center;gap:10px;height:{h}px;box-sizing:border-box;padding:0 16px;'
            f'border:1px solid {ACC};border-radius:999px;background:{SURF}">{icon("search", 20, MUTED)}'
            f'<input value="{value}" placeholder="{ph}" aria-label="Search" style="flex:1;min-width:0;border:0;outline:0;'
            f'background:transparent;color:{TEXT};font:inherit;font-size:15px">'
            f'{icon("close", 18, MUTED) if value else ""}</label>')

LEGAL = (f'<div style="font-size:11px;color:{MUTED}">Downloads use YouTube Music and Soulseek. Downloading copyrighted music '
         f'without permission may be illegal where you live; you are responsible for what you download.</div>')

def page(title, body):
    return ('<!doctype html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n'
            f'<title>SnyBy — {title}</title>\n</head>\n<body>\n'
            '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&amp;family=Sora:wght@600&amp;display=swap">\n'
            '<style>\nbody{margin:0;background:#0F0F11}\na{color:#A994FF}a:hover{color:#FAFAFA}\ninput::placeholder{color:#A1A1AA}\n</style>\n'
            f'{body}\n</body>\n</html>\n')

# ------------------------------------------------------------------ desktop

D_NAV = [('library', 'Library', 'UV-D-Tracks.html'), ('search', 'Search', 'UV-D-Search.html'),
         ('import', 'Import', 'UV-D-Import.html'), ('downloads', 'Downloads', 'UV-D-Downloads.html'),
         ('sync', 'Sync', 'UV-D-Sync.html'), ('settings', 'Settings', 'UV-D-Settings.html')]

def desktop(active, main, badge=None):
    nav = ''
    for key, label, href in D_NAV:
        on = key == active
        c = ACCT if on else MUTED
        b = ''
        if key == 'downloads' and badge:
            b = (f'<span style="margin-left:auto;min-width:20px;height:20px;padding:0 6px;box-sizing:border-box;border-radius:999px;'
                 f'background:{ACC};color:#FFF;font-size:11px;font-weight:700;display:flex;align-items:center;justify-content:center">{badge}</span>')
        nav += (f'<a href="{href}" style="text-decoration:none;display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;'
                f'border-radius:10px;font-size:14px;font-weight:{600 if on else 500};color:{c};background:{TINT if on else "transparent"}">'
                f'{icon(key, 18, c)}{label}{b}</a>')
    pls = ''
    for i, name in enumerate(['Late night', 'Focus', 'Piano', 'Road trip', 'Chill Vibes (2)']):
        pls += (f'<a href="UV-D-PlaylistImport.html" style="text-decoration:none;display:flex;align-items:center;gap:10px;padding:6px 12px;'
                f'font-size:14px;color:{TEXT}">{cover(i, 24, 6)}{name}</a>')
    aside = (f'<aside style="width:220px;flex:none;box-sizing:border-box;padding:20px 12px;background:{SURF};border-right:1px solid {BORDER};'
             f'display:flex;flex-direction:column;gap:4px"><div style="display:flex;align-items:center;gap:10px;padding:4px 12px 18px">'
             f'<div aria-hidden="true" style="width:22px;height:22px;border-radius:50%;background:{ACC}"></div>'
             f'<div style="font-family:\'Sora\';font-size:19px;font-weight:600;color:{TEXT}">SnyBy</div></div>'
             f'<nav aria-label="Main" style="display:flex;flex-direction:column;gap:2px">{nav}</nav><div style="height:20px"></div>'
             f'<div style="display:flex;align-items:center;justify-content:space-between;padding:0 4px 4px 12px">'
             f'<div style="font-size:12px;font-weight:600;color:{MUTED}">Playlists</div>'
             f'<a href="UV-D-Playlists.html" aria-label="All playlists" style="display:flex">{icon("plus", 16)}</a></div>{pls}'
             f'<div style="flex:1"></div><a href="UV-D-Sync.html" style="text-decoration:none;display:flex;align-items:center;gap:8px;'
             f'padding:10px 12px;border-radius:10px;border:1px solid {BORDER};font-size:12px;color:{MUTED}">'
             f'<span aria-hidden="true" style="width:8px;height:8px;border-radius:50%;background:{OK};display:inline-block;flex:none"></span>'
             f'Synced · 2 devices</a></aside>')
    return (f'<div style="width:1280px;height:844px;box-sizing:border-box;overflow:hidden;background:{BG};display:flex;flex-direction:column;'
            f'font-family:\'Inter\',system-ui,sans-serif;color:{TEXT}"><div style="flex:1;display:flex;min-height:0">{aside}'
            f'<main style="flex:1;min-width:0;box-sizing:border-box;padding:24px 28px;display:flex;flex-direction:column;gap:18px;'
            f'overflow:hidden;position:relative">{main}</main></div></div>')

def song_row(i, title, sub, dur, right, n=None, dim=False, top=True):
    num = (f'<div style="width:22px;flex:none;text-align:right;font-size:13px;color:{MUTED}">{n}</div>' if n is not None else '')
    op = 'opacity:.55;' if dim else ''
    return (f'<div style="display:flex;align-items:center;gap:12px;padding:8px 0;{"border-top:1px solid " + BORDER if top else ""}">'
            f'{num}<div style="{op}display:flex;align-items:center;gap:12px;flex:1;min-width:0">'
            f'{cover(i, 40, 8) if n is None else ""}<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600;'
            f'white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{title}</div><div style="font-size:12px;color:{MUTED};'
            f'white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{sub}</div></div></div>'
            f'<div style="width:44px;flex:none;text-align:right;font-size:12px;color:{MUTED}">{dur}</div>'
            f'<div style="width:170px;flex:none;display:flex;justify-content:flex-end;align-items:center;gap:8px">{right}</div></div>')

def album_tile(i, title, sub, size=150, extra=''):
    return (f'<div style="width:{size}px;flex:none;display:flex;flex-direction:column;gap:8px">'
            f'<div style="position:relative">{cover(i, size, 12)}<div style="position:absolute;right:8px;bottom:8px">'
            f'<button aria-label="Download album" style="width:36px;height:36px;border:0;border-radius:999px;background:{ACC};'
            f'display:flex;align-items:center;justify-content:center">{icon("plus", 18, "#FFFFFF")}</button></div></div>'
            f'<div style="font-size:14px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{title}</div>'
            f'<div style="font-size:12px;color:{MUTED}">{sub}</div>{extra}</div>')

def d_search():
    head = (f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Search")}'
            f'{btn("Downloads · 3", "secondary", "downloads", href="UV-D-Downloads.html")}</div>')
    field = (f'<div style="display:flex;flex-direction:column;gap:8px">{search_field("daft punk")}'
             f'<div style="display:flex;align-items:center;gap:8px;font-size:12px;color:{MUTED};padding-left:16px">{icon("link", 14)}'
             f'Paste a link from Spotify, Deezer, YouTube Music, Bandcamp or SoundCloud to import it. '
             f'<a href="UV-D-ImportLink.html">Example</a></div></div>')
    chips = f'<div style="display:flex;gap:8px">{chip("All", True)}{chip("Songs")}{chip("Albums")}{chip("Artists")}</div>'
    top = card(
        f'<div style="font-size:12px;font-weight:600;color:{MUTED}">Top result</div>{cover(4, 96, 0, True)}'
        f'<div><div style="font-family:\'Sora\';font-size:24px;font-weight:600">Daft Punk</div>'
        f'<div style="font-size:13px;color:{MUTED}">Artist · 142 songs · 12 albums</div></div>'
        f'<div style="display:flex;gap:8px">{btn("Open", "tint", small=True, href="UV-D-SearchArtist.html")}{btn("Add all", "secondary", "plus", small=True)}</div>',
        gap=12, extra='width:300px;flex:none;box-sizing:border-box')
    songs = (h2('Songs')
             + song_row(0, 'One More Time', 'Daft Punk · Discovery', '5:20', state('in'), top=False)
             + song_row(1, 'Get Lucky (feat. Pharrell Williams)', 'Daft Punk · Random Access Memories', '6:09',
                        f'<div style="width:110px">{bar(62)}</div>{state("dl", "62%")}')
             + song_row(2, 'Harder, Better, Faster, Stronger', 'Daft Punk · Discovery', '3:44',
                        addbtn('Add Harder, Better, Faster, Stronger'))
             + song_row(3, 'Around the World', 'Daft Punk · Homework', '7:09', state('wait', 'Queued'))
             + song_row(5, 'Instant Crush (feat. Julian Casablancas)', 'Daft Punk · Random Access Memories', '5:37', addbtn()))
    songs = card(songs, gap=0, extra='flex:1;min-width:0')
    albums = ''.join(album_tile(i, t, s, 120) for i, (t, s) in enumerate([
        ('Discovery', 'Album · 2001'), ('Random Access Memories', 'Album · 2013'), ('Homework', 'Album · 1997'),
        ('Human After All', 'Album · 2005'), ('Alive 2007', 'Live album · 2007'), ('TRON: Legacy', 'Soundtrack · 2010')], start=1))
    albums = (f'<div style="display:flex;flex-direction:column;gap:10px"><div style="display:flex;justify-content:space-between">'
              f'{h2("Albums")}<a href="UV-D-SearchAlbum.html" style="font-size:13px">See all</a></div>'
              f'<div style="display:flex;gap:16px">{albums}</div></div>')
    popover = (f'<div role="dialog" aria-label="Add to" style="position:absolute;right:40px;top:408px;width:240px;background:{SURF};'
               f'border:1px solid {BORDER};border-radius:14px;padding:8px;box-shadow:0 16px 40px rgba(0,0,0,.5);display:flex;flex-direction:column">'
               f'<div style="padding:8px 10px;font-size:12px;font-weight:600;color:{MUTED}">Add to</div>'
               + ''.join(f'<div style="display:flex;align-items:center;gap:10px;padding:8px 10px;border-radius:8px;font-size:14px;'
                         f'{"background:" + TINT if i == 0 else ""}">{ic}{t}</div>'
                         for i, (ic, t) in enumerate([(icon('library', 16, ACCT), 'Library only'),
                                                      (cover(0, 20, 5), 'Late night'), (cover(1, 20, 5), 'Focus'),
                                                      (cover(3, 20, 5), 'Road trip'), (icon('plus', 16), 'New playlist…')]))
               + f'<div style="padding:8px 10px 4px;font-size:11px;color:{MUTED};border-top:1px solid {BORDER};margin-top:4px">'
                 f'Downloads on this PC in FLAC</div></div>')
    main = (head + field + chips + f'<div style="display:flex;gap:20px">{top}{songs}</div>' + albums
            + f'<div style="flex:1"></div>{LEGAL}' + popover)
    return page('Desktop · Search', desktop('search', main, 3))

def d_album():
    hero = (f'<div style="display:flex;gap:24px;align-items:flex-end">{cover(1, 200, 16)}<div style="display:flex;flex-direction:column;gap:10px">'
            f'<div style="font-size:12px;font-weight:600;color:{MUTED};text-transform:uppercase;letter-spacing:.06em">Album · 2001</div>'
            f'{h1("Discovery", 40)}<div style="font-size:14px;color:{MUTED}">Daft Punk · 14 songs · 61 min · 3 already in your library</div>'
            f'<div style="display:flex;gap:10px;margin-top:6px">{btn("Download album", "primary", "downloads")}'
            f'{btn("Add to playlist", "secondary", "plus")}</div></div></div>')
    back = f'<a href="UV-D-Search.html" style="display:flex;align-items:center;gap:4px;font-size:13px;text-decoration:none">{icon("back", 16, ACCT)}Search</a>'
    rows = [('One More Time', '5:20', state('in')), ('Aerodynamic', '3:27', state('in')),
            ('Digital Love', '4:58', state('in')), ('Harder, Better, Faster, Stronger', '3:44', addbtn()),
            ('Crescendolls', '3:31', addbtn()), ('Nightvision', '1:44', addbtn()),
            ('Superheroes', '3:57', addbtn()), ('High Life', '3:21', addbtn()), ('Something About Us', '3:51', addbtn())]
    lst = ''.join(song_row(0, t, 'Daft Punk', d, r, n=k + 1, top=k > 0) for k, (t, d, r) in enumerate(rows))
    lst = card(lst, gap=0, pad=16)
    main = back + hero + lst + LEGAL
    return page('Desktop · Search · Album', desktop('search', main, 3))

def d_artist():
    back = f'<a href="UV-D-Search.html" style="display:flex;align-items:center;gap:4px;font-size:13px;text-decoration:none">{icon("back", 16, ACCT)}Search</a>'
    hero = (f'<div style="display:flex;gap:24px;align-items:center">{cover(4, 150, 0, True)}<div style="display:flex;flex-direction:column;gap:10px">'
            f'<div style="font-size:12px;font-weight:600;color:{MUTED};text-transform:uppercase;letter-spacing:.06em">Artist</div>'
            f'{h1("Daft Punk", 40)}<div style="font-size:14px;color:{MUTED}">142 songs · 12 albums · 9 in your library</div>'
            f'<div style="display:flex;gap:10px">{btn("Add all 142 songs", "secondary", "plus")}</div></div></div>')
    top = (h2('Top songs') + song_row(0, 'One More Time', 'Discovery', '5:20', state('in'), top=False)
           + song_row(1, 'Get Lucky (feat. Pharrell Williams)', 'Random Access Memories', '6:09', state('dl', 'Downloading 62%'))
           + song_row(2, 'Harder, Better, Faster, Stronger', 'Discovery', '3:44', addbtn())
           + song_row(5, 'Instant Crush (feat. Julian Casablancas)', 'Random Access Memories', '5:37', addbtn()))
    top = card(top, gap=0, extra='flex:1;min-width:0')
    confirm = card(
        f'{h2("Add all 142 songs?")}<div style="font-size:13px;color:{MUTED}">Every Daft Punk song SnyBy found (12 albums, singles '
        f'and live albums) goes into your library and downloads on this PC. About 1.4 GB in MP3 320, 4.5 GB in FLAC.</div>'
        f'<div style="display:flex;gap:8px;justify-content:flex-end">{btn("Cancel", "secondary", small=True)}{btn("Add 142 songs", "primary", small=True)}</div>',
        extra='width:340px;flex:none;box-sizing:border-box;border-color:#3F3F46')
    albums = ''.join(album_tile(i, t, s, 130) for i, (t, s) in enumerate([
        ('Discovery', '2001 · 3 of 14 in library'), ('Random Access Memories', '2013'), ('Homework', '1997'),
        ('Human After All', '2005'), ('Alive 2007', '2007'), ('TRON: Legacy', '2010')], start=1))
    main = (back + hero + f'<div style="display:flex;gap:20px;align-items:flex-start">{top}{confirm}</div>'
            + f'<div style="display:flex;flex-direction:column;gap:12px">{h2("Albums")}<div style="display:flex;gap:16px">{albums}</div></div>')
    return page('Desktop · Search · Artist', desktop('search', main, 3))

def dl_row(i, title, sub, right_top, progress=None, right=''):
    p = f'<div style="margin-top:6px">{bar(progress)}</div>' if progress is not None else ''
    return (f'<div style="display:flex;align-items:center;gap:12px;padding:10px 0;border-top:1px solid {BORDER}">{cover(i, 40, 8)}'
            f'<div style="flex:1;min-width:0"><div style="display:flex;justify-content:space-between;gap:12px">'
            f'<div style="font-size:14px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{title}</div>'
            f'<div style="font-size:12px;color:{MUTED};white-space:nowrap">{right_top}</div></div>'
            f'<div style="font-size:12px;color:{MUTED}">{sub}</div>{p}</div>{right}</div>')

def d_downloads():
    head = (f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Downloads")}'
            f'<div style="display:flex;gap:8px">{btn("Pause all", "secondary", "pause")}</div></div>')
    stats = ''.join(card(f'<div style="font-size:12px;color:{MUTED}">{l}</div><div style="font-family:\'Sora\';font-size:24px;font-weight:600;color:{c}">{n}</div>',
                         gap=4, pad=14, extra='flex:1')
                    for l, n, c in [('Downloading', '2', ACCT), ('Queued', '37', TEXT), ('Upgrading to FLAC', '4', ACCT), ('Not found', '2', WARN)])
    imp = card(
        f'<div style="display:flex;align-items:center;gap:14px">{cover(5, 52, 10)}<div style="flex:1;min-width:0">'
        f'<div style="font-size:15px;font-weight:600">Importing “Chill Vibes” from Spotify</div>'
        f'<div style="font-size:12px;color:{MUTED}">163 of 212 songs · 77% · 49 left · about 25 min</div></div>'
        f'{btn("Open playlist", "tint", small=True, href="UV-D-PlaylistImport.html")}</div>{bar(77, 6)}'
        f'<div style="display:flex;align-items:center;gap:8px;font-size:12px;color:{WARN}">{icon("clock", 14, WARN)}'
        f'YouTube asked SnyBy to slow down. Downloads resume by themselves in 8 min.</div>', gap=12)
    active = card(
        f'{h2("Now")}'
        + dl_row(1, 'Get Lucky (feat. Pharrell Williams)', 'Daft Punk · YouTube Music', '62% · 1.8 MB/s', 62)
        + dl_row(6, 'Teardrop', 'Massive Attack · YouTube Music · requested from iPhone', '18% · 2.1 MB/s', 18)
        + dl_row(2, 'Digital Love', 'Daft Punk · upgrading to FLAC 16-bit · Soulseek', 'In queue · position 3', None,
                 '')
        + dl_row(7, 'Breathe', 'Télépopmusik · upgrading to FLAC · Soulseek', '41% · 640 KB/s', 41),
        gap=0, extra='flex:1;min-width:0')
    side = card(
        f'{h2("Not found")}'
        + dl_row(3, 'Untitled (Demo 1998)', 'Unknown artist · from Chill Vibes', '', None,
                 f'<div style="display:flex;gap:6px">{btn("Search", "tint", small=True)}{ibtn("close", "Remove", size=32, isize=16)}</div>')
        + dl_row(4, 'Sunset Lover (Radio Edit)', 'Petit Biscuit · no version with the right length', '', None,
                 f'<div style="display:flex;gap:6px">{btn("Search", "tint", small=True)}{ibtn("close", "Remove", size=32, isize=16)}</div>')
        + f'<div style="height:8px"></div>{h2("Finished today")}'
        + dl_row(0, 'One More Time', 'Daft Punk · FLAC 16-bit · Soulseek', '10:42', None, state('in', ''))
        + dl_row(5, 'Midnight City', 'M83 · MP3 320 · Soulseek', '10:31', None, state('in', ''))
        + dl_row(2, 'Intro', 'The xx · Opus 160 kbps · YouTube Music (no better copy yet)', '10:12', None, state('in', '')),
        gap=0, extra='width:440px;flex:none;box-sizing:border-box')
    main = head + f'<div style="display:flex;gap:14px">{stats}</div>' + imp + f'<div style="display:flex;gap:20px;align-items:flex-start">{active}{side}</div>' + LEGAL
    return page('Desktop · Downloads', desktop('downloads', main, 3))

def match_row(src, dst, ok=True, note=''):
    l = (f'<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600;white-space:nowrap;overflow:hidden;'
         f'text-overflow:ellipsis">{src[0]}</div><div style="font-size:12px;color:{MUTED}">{src[1]} · {src[2]}</div></div>')
    if ok:
        r = (f'<div style="flex:1;min-width:0;display:flex;align-items:center;gap:10px">{icon("check", 16, OK)}<div style="min-width:0">'
             f'<div style="font-size:14px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{dst[0]}</div>'
             f'<div style="font-size:12px;color:{MUTED}">{dst[1]} · {dst[2]}{note}</div></div></div>'
             f'{ibtn("more", "Change match", size=32, isize=18)}')
    else:
        r = (f'<div style="flex:1;min-width:0;display:flex;align-items:center;gap:10px">{state("nf")}</div>'
             f'<div style="display:flex;gap:6px">{btn("Search", "tint", small=True)}{btn("Skip", "secondary", small=True)}</div>')
    return (f'<div style="display:flex;align-items:center;gap:16px;padding:9px 0;border-top:1px solid {BORDER}">{l}'
            f'<div style="flex:none">{icon("next", 14)}</div>{r}</div>')

def d_import_link():
    back = f'<a href="UV-D-Search.html" style="display:flex;align-items:center;gap:4px;font-size:13px;text-decoration:none">{icon("back", 16, ACCT)}Search</a>'
    head = (f'<div style="display:flex;gap:18px;align-items:center">{cover(5, 96, 12)}<div style="flex:1;display:flex;flex-direction:column;gap:6px">'
            f'<div style="font-size:12px;font-weight:600;color:{MUTED};text-transform:uppercase;letter-spacing:.06em">Import from Spotify</div>'
            f'{h1("Chill Vibes", 32)}<div style="font-size:13px;color:{MUTED}">Public playlist · 212 songs · read from the link</div></div>'
            f'<div style="display:flex;gap:10px">{btn("Cancel", "secondary")}{btn("Create playlist · download 198 songs", "primary", "downloads")}</div></div>')
    summary = (f'<div style="display:flex;gap:10px;align-items:center">{chip("All 212", True)}{chip("198 found")}{chip("12 already in library")}'
               f'<span style="height:32px;box-sizing:border-box;padding:0 14px;display:inline-flex;align-items:center;border-radius:999px;'
               f'font-size:13px;color:{WARN};border:1px solid {BORDER}">2 not found</span></div>')
    opts = card(
        f'{h2("Options")}'
        f'<label style="display:flex;flex-direction:column;gap:6px;font-size:12px;font-weight:600;color:{MUTED}">Playlist name'
        f'<input value="Chill Vibes (2)" style="height:40px;box-sizing:border-box;padding:0 12px;border:1px solid {BORDER};border-radius:8px;'
        f'background:{BG};color:{TEXT};font:inherit;font-size:14px;font-weight:400;outline:0"></label>'
        f'<div style="font-size:12px;color:{MUTED}">“Chill Vibes” already exists, so this one is named “Chill Vibes (2)”.</div>'
        f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px">Download on<span style="color:{MUTED}">This PC</span></div>'
        f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px">Quality<span style="color:{MUTED}">FLAC, else MP3 320</span></div>'
        f'<div style="font-size:12px;color:{MUTED}">About 1 h 30 min for 198 songs. You can keep using SnyBy, or close the window: '
        f'it keeps downloading from the system tray. “Update from Spotify” in the playlist menu adds new songs later.</div>',
        extra='width:330px;flex:none;box-sizing:border-box')
    rows = (f'<div style="display:flex;gap:16px;font-size:12px;font-weight:600;color:{MUTED};padding-bottom:6px">'
            f'<div style="flex:1">On Spotify</div><div style="width:14px"></div><div style="flex:1">Found on YouTube Music</div><div style="width:32px"></div></div>'
            + match_row(('Sunset Lover', 'Petit Biscuit', '3:57'), ('Sunset Lover', 'Petit Biscuit', '3:57'))
            + match_row(('Breathe', 'Télépopmusik', '4:40'), ('Breathe', 'Télépopmusik', '4:39'), note=' · in library')
            + match_row(('Untitled (Demo 1998)', 'Unknown artist', '2:12'), None, ok=False)
            + match_row(('Midnight City', 'M83', '4:03'), ('Midnight City', 'M83', '4:04'))
            + match_row(('Teardrop', 'Massive Attack', '5:29'), ('Teardrop', 'Massive Attack', '5:30'))
            + match_row(('Sunset Lover (Radio Edit)', 'Petit Biscuit', '3:12'), None, ok=False)
            + match_row(('Intro', 'The xx', '2:07'), ('Intro', 'The xx', '2:08')))
    rows = card(rows, gap=0, extra='flex:1;min-width:0')
    main = back + head + summary + f'<div style="display:flex;gap:20px;align-items:flex-start">{rows}{opts}</div>'
    return page('Desktop · Import from a link', desktop('search', main, 3))

def d_playlist_import():
    hero = (f'<div style="display:flex;gap:24px;align-items:flex-end">{cover(5, 180, 16)}<div style="flex:1;display:flex;flex-direction:column;gap:10px">'
            f'<div style="font-size:12px;font-weight:600;color:{MUTED};text-transform:uppercase;letter-spacing:.06em">Playlist · from Spotify</div>'
            f'{h1("Chill Vibes (2)", 40)}<div style="font-size:14px;color:{MUTED}">212 songs · 163 downloaded · 47 downloading or queued · 2 not found</div>'
            f'<div style="width:420px">{bar(77, 6)}</div>'
            f'<div style="display:flex;gap:10px;margin-top:4px">{btn("Play", "primary", "play")}{btn("Update from Spotify", "secondary", "refresh")}'
            f'{ibtn("more", "Playlist options", size=40)}</div></div></div>')
    rows = [('Sunset Lover', 'Petit Biscuit', '3:57', '', False), ('Breathe', 'Télépopmusik', '4:40', '', False),
            ('Midnight City', 'M83', '4:04', state('up', 'Upgrading to FLAC'), False),
            ('Teardrop', 'Massive Attack', '5:30', f'<div style="width:90px">{bar(18)}</div>{state("dl", "18%")}', True),
            ('Intro', 'The xx', '2:08', state('wait', 'Queued'), True),
            ('Untitled (Demo 1998)', 'Unknown artist', '2:12', f'{state("nf")}{btn("Search", "tint", small=True)}', True),
            ('Innerbloom', 'RÜFÜS DU SOL', '9:38', state('wait', 'Queued'), True)]
    lst = ''.join(song_row(k, t, a, d, r, n=k + 1, dim=dim, top=k > 0) for k, (t, a, d, r, dim) in enumerate(rows))
    note = (f'<div style="font-size:12px;color:{MUTED}">Songs still downloading are greyed and can\'t be played yet. '
            f'Removing one cancels its download.</div>')
    main = hero + card(lst, gap=0, pad=16) + note
    return page('Desktop · Imported playlist', desktop('library', main, 3))

def d_track_info():
    cands = ''.join(
        f'<div style="display:flex;align-items:center;gap:12px;padding:10px 0;border-top:1px solid {BORDER}">{cover(k, 36, 8)}'
        f'<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600">{t}</div><div style="font-size:12px;color:{MUTED}">{s}</div></div>'
        f'<div style="font-size:12px;color:{MUTED};width:40px;text-align:right">{d}</div>{r}</div>'
        for k, (t, s, d, r) in enumerate([
            ('Midnight City', 'M83 · Hurry Up, We\'re Dreaming · current', '4:04', state('in', 'Current')),
            ('Midnight City (Live at KEXP)', 'M83 · Live', '4:31', btn('Use this', 'tint', small=True)),
            ('Midnight City (Eric Prydz Remix)', 'M83, Eric Prydz · Single', '7:12', btn('Use this', 'tint', small=True)),
            ('Midnight City (Official Video)', 'M83 · video version', '4:28', btn('Use this', 'tint', small=True))]))
    dialog = card(
        f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("Song info")}{ibtn("close", "Close", size=32)}</div>'
        f'<div style="display:flex;gap:14px;align-items:center">{cover(5, 64, 10)}<div><div style="font-size:16px;font-weight:600">Midnight City</div>'
        f'<div style="font-size:13px;color:{MUTED}">M83 · Hurry Up, We\'re Dreaming · 2011</div></div></div>'
        f'<div style="display:grid;grid-template-columns:120px 1fr;gap:8px 12px;font-size:13px">'
        f'<span style="color:{MUTED}">Source</span><span>YouTube Music · Opus 160 kbps</span>'
        f'<span style="color:{MUTED}">Better copy</span><span style="color:{ACCT}">Searching Soulseek for FLAC… (try 1 of today)</span>'
        f'<span style="color:{MUTED}">In playlists</span><span>Chill Vibes (2), Late night</span>'
        f'<span style="color:{MUTED}">Played</span><span>14 times · favorite</span></div>'
        f'<div style="display:flex;flex-direction:column;gap:2px"><div style="font-size:14px;font-weight:600;margin-top:4px">Wrong version? Pick another</div>'
        f'<div style="font-size:12px;color:{MUTED};margin-bottom:6px">The new file replaces this one. Playlists, favorite and play count stay.</div>{cands}</div>',
        extra=f'width:560px;box-sizing:border-box;box-shadow:0 24px 60px rgba(0,0,0,.6)')
    main = (f'<div style="position:absolute;inset:0;background:rgba(15,15,17,.72);display:flex;align-items:center;justify-content:center">{dialog}</div>'
            + f'<div style="opacity:.35">{h1("Chill Vibes (2)", 40)}</div>')
    return page('Desktop · Song info and versions', desktop('library', main, 3))

def d_settings_downloads():
    head = f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Settings")}</div>'
    tabs = f'<div style="display:flex;gap:8px">{chip("General")}{chip("Downloads", True)}{chip("Logs")}{chip("About")}</div>'
    q = card(
        f'{h2("Quality on this PC")}{segmented(["FLAC", "MP3 320", "Off"], "FLAC")}'
        f'<div style="font-size:12px;color:{MUTED}">Songs download from YouTube Music first (Opus, about 160 kbps), then SnyBy looks for a FLAC '
        f'copy on Soulseek and swaps it in when it is the same song. “Off” keeps YouTube quality. Each device has its own setting.</div>')
    s = card(
        f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("Soulseek")}'
        f'<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:{OK}"><span style="width:8px;height:8px;border-radius:50%;background:{OK}"></span>Connected</span></div>'
        f'<div style="display:grid;grid-template-columns:130px 1fr;gap:8px 12px;font-size:13px">'
        f'<span style="color:{MUTED}">Account</span><span>snyby-7f3k2q · created automatically</span>'
        f'<span style="color:{MUTED}">Sharing</span><span>Nothing shared</span>'
        f'<span style="color:{MUTED}">Port</span><span>2234 · opened on your router (UPnP)</span></div>'
        f'<div style="display:flex;gap:8px">{btn("Use my own account", "secondary", small=True)}</div>')
    t = card(
        f'{h2("Tools")}'
        + ''.join(f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:13px;padding:6px 0;border-top:1px solid {BORDER}">'
                  f'<div><div style="font-size:14px">{n}</div><div style="font-size:12px;color:{MUTED}">{v}</div></div>{r}</div>'
                  for n, v, r in [('yt-dlp', '2026.11.30 · verified', btn('Update', 'secondary', small=True)),
                                  ('Deno', '2.6.1 · 98 MB · verified', ''), ('ffmpeg', '7.1 · verified', ''),
                                  ('slskd', '0.24.1 · running', '')]), gap=4)
    b = card(
        f'{h2("Background")}'
        f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px;gap:16px">'
        f'<div>Keep running in the system tray<div style="font-size:12px;color:{MUTED}">Closing the window keeps downloads and sync going.</div></div>{switch(True, "Keep running in the system tray")}</div>'
        f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px;gap:16px">'
        f'<div>Download songs added on other devices<div style="font-size:12px;color:{MUTED}">When your iPhone can\'t download a song, this PC does.</div></div>{switch(True, "Download for other devices")}</div>')
    main = (head + tabs + f'<div style="display:grid;grid-template-columns:1fr 1fr;gap:20px;align-items:start">'
            f'<div style="display:flex;flex-direction:column;gap:20px">{q}{s}</div><div style="display:flex;flex-direction:column;gap:20px">{b}{t}</div></div>' + LEGAL)
    return page('Desktop · Settings · Downloads', desktop('settings', main, 3))

# ------------------------------------------------------------------ iPhone

M_NAV = [('library', 'Library', 'UV-M-Tracks.html'), ('search', 'Search', 'UV-M-Search.html'),
         ('import', 'Import', 'UV-M-Import.html'), ('sync', 'Sync', 'UV-M-Sync.html'), ('settings', 'Settings', 'UV-M-Settings.html')]

def mobile(active, content, overlay=''):
    nav = ''
    for key, label, href in M_NAV:
        on = key == active
        c = ACCT if on else MUTED
        nav += (f'<a href="{href}" style="text-decoration:none;flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;'
                f'gap:4px;height:60px;font-size:11px;font-weight:{700 if on else 500};color:{c}">{icon(key, 22, c)}{label}</a>')
    mini = (f'<div style="flex:none;margin:8px 12px;padding:8px;display:flex;align-items:center;gap:10px;background:{TINT};border-radius:18px">'
            f'{cover(0, 44, 10)}<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600">Clair de Lune</div>'
            f'<div style="font-size:12px;color:{MUTED}">Claude Debussy</div></div>{ibtn("next", "Next", size=44, color=TEXT)}'
            f'<button aria-label="Pause" style="width:44px;height:44px;flex:none;border:0;border-radius:999px;background:{ACC};display:flex;'
            f'align-items:center;justify-content:center">{icon("pause", 18, "#FFFFFF", 3)}</button></div>')
    return (f'<div style="width:390px;height:844px;box-sizing:border-box;overflow:hidden;position:relative;background:{BG};display:flex;'
            f'flex-direction:column;font-family:\'Inter\',system-ui,sans-serif;color:{TEXT}"><div style="flex:1;min-height:0;box-sizing:border-box;'
            f'padding:56px 20px 0;display:flex;flex-direction:column;gap:14px;overflow:hidden">{content}</div>{mini}'
            f'<nav aria-label="Main" style="display:flex;flex:none;border-top:1px solid {BORDER};padding-bottom:20px;background:{SURF}">{nav}</nav>{overlay}</div>')

def m_row(i, title, sub, right, dim=False, top=True, n=None):
    lead = (f'<div style="width:20px;flex:none;text-align:right;font-size:13px;color:{MUTED}">{n}</div>' if n is not None else cover(i, 44, 8))
    return (f'<div style="display:flex;align-items:center;gap:12px;padding:8px 0;{"border-top:1px solid " + BORDER if top else ""}">{lead}'
            f'<div style="flex:1;min-width:0;{"opacity:.55" if dim else ""}"><div style="font-size:15px;font-weight:600;white-space:nowrap;overflow:hidden;'
            f'text-overflow:ellipsis">{title}</div><div style="font-size:12px;color:{MUTED};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{sub}</div></div>'
            f'<div style="flex:none;display:flex;align-items:center;gap:6px">{right}</div></div>')

def m_dl_button(n):
    return (f'<a href="UV-M-Downloads.html" aria-label="Downloads, {n} active" style="position:relative;width:40px;height:40px;border-radius:999px;'
            f'background:{TINT};display:flex;align-items:center;justify-content:center;text-decoration:none">{icon("downloads", 20, TEXT)}'
            f'<span style="position:absolute;top:-2px;right:-2px;min-width:18px;height:18px;padding:0 5px;box-sizing:border-box;border-radius:999px;'
            f'background:{ACC};color:#FFF;font-size:11px;font-weight:700;display:flex;align-items:center;justify-content:center">{n}</span></a>')

def m_search_content():
    head = f'<div style="display:flex;align-items:center;justify-content:space-between">{h1("Search", 30)}{m_dl_button(3)}</div>'
    chips = f'<div style="display:flex;gap:8px">{chip("All", True)}{chip("Songs")}{chip("Albums")}{chip("Artists")}</div>'
    top = (f'<a href="UV-M-SearchAlbum.html" style="text-decoration:none;color:inherit;display:flex;align-items:center;gap:12px;padding:12px;'
           f'background:{SURF};border:1px solid {BORDER};border-radius:14px">{cover(4, 64, 0, True)}<div style="flex:1"><div style="font-size:17px;font-weight:600">Daft Punk</div>'
           f'<div style="font-size:12px;color:{MUTED}">Artist · 142 songs</div></div>{icon("next", 16)}</a>')
    songs = (f'<div style="font-size:13px;font-weight:600;color:{MUTED}">Songs</div>'
             + m_row(0, 'One More Time', 'Daft Punk · Discovery', state('in', ''), top=False)
             + m_row(1, 'Get Lucky', 'Daft Punk · Downloading on this iPhone · 62%', f'<div style="width:44px">{bar(62)}</div>')
             + m_row(2, 'Harder, Better, Faster, Stronger', 'Daft Punk · Discovery', addbtn())
             + m_row(3, 'Around the World', 'Daft Punk · Waiting for your PC', state('wait', ''))
             + m_row(5, 'Instant Crush', 'Daft Punk · Random Access Memories', addbtn()))
    albums = (f'<div style="font-size:13px;font-weight:600;color:{MUTED}">Albums</div><div style="display:flex;gap:12px">'
              + ''.join(f'<a href="UV-M-SearchAlbum.html" style="text-decoration:none;color:inherit;width:110px;flex:none">{cover(i, 110, 10)}'
                        f'<div style="font-size:13px;font-weight:600;margin-top:6px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{t}</div>'
                        f'<div style="font-size:11px;color:{MUTED}">{y}</div></a>'
                        for i, (t, y) in enumerate([('Discovery', '2001'), ('Random Access…', '2013'), ('Homework', '1997')], start=1)) + '</div>')
    return head + search_field('daft punk', 'Search or paste a link', 44) + chips + top + songs + albums

def m_search():
    return page('iPhone · Search', mobile('search', m_search_content()))

def m_add_sheet():
    opts = ''.join(f'<div style="display:flex;align-items:center;gap:12px;padding:12px 4px;border-top:1px solid {BORDER};font-size:15px">{ic}{t}</div>'
                   for ic, t in [(icon('library', 20, ACCT), 'Library only'), (cover(0, 28, 6), 'Late night'),
                                 (cover(1, 28, 6), 'Focus'), (cover(3, 28, 6), 'Road trip'), (icon('plus', 20), 'New playlist…')])
    sheet = (f'<div style="position:absolute;inset:0;background:rgba(15,15,17,.7);display:flex;flex-direction:column;justify-content:flex-end">'
             f'<div role="dialog" aria-label="Add to" style="background:{SURF};border-top-left-radius:20px;border-top-right-radius:20px;padding:10px 20px 34px;'
             f'display:flex;flex-direction:column"><div style="width:40px;height:5px;border-radius:3px;background:{BORDER};align-self:center;margin-bottom:14px"></div>'
             f'<div style="display:flex;align-items:center;gap:12px;margin-bottom:8px">{cover(2, 48, 8)}<div><div style="font-size:16px;font-weight:600">'
             f'Harder, Better, Faster, Stronger</div><div style="font-size:12px;color:{MUTED}">Daft Punk · Discovery · 3:44</div></div></div>{opts}'
             f'<div style="margin-top:10px;padding:12px;border-radius:12px;background:{TINT};font-size:12px;color:{TEXT}">'
             f'Downloads on this iPhone now in MP3 320. If it can\'t, your PC downloads it next time it\'s on.</div></div></div>')
    return page('iPhone · Add to', mobile('search', m_search_content(), sheet))

def m_album():
    back = f'<a href="UV-M-Search.html" style="display:flex;align-items:center;gap:4px;font-size:14px;text-decoration:none">{icon("back", 18, ACCT)}Search</a>'
    hero = (f'<div style="display:flex;gap:14px;align-items:flex-end">{cover(1, 120, 12)}<div style="display:flex;flex-direction:column;gap:4px">'
            f'<div style="font-size:11px;font-weight:600;color:{MUTED};text-transform:uppercase;letter-spacing:.06em">Album · 2001</div>'
            f'<div style="font-family:\'Sora\';font-size:24px;font-weight:600">Discovery</div><div style="font-size:13px;color:{MUTED}">Daft Punk · 14 songs · 3 in library</div></div></div>')
    acts = f'<div style="display:flex;gap:8px">{btn("Download album", "primary", "downloads", small=True)}{btn("Add to playlist", "secondary", "plus", small=True)}</div>'
    rows = ''.join(m_row(0, t, d, r, top=k > 0, n=k + 1) for k, (t, d, r) in enumerate([
        ('One More Time', '5:20', state('in', '')), ('Aerodynamic', '3:27', state('in', '')), ('Digital Love', '4:58', state('in', '')),
        ('Harder, Better, Faster, Stronger', '3:44', addbtn()), ('Crescendolls', '3:31', addbtn()), ('Nightvision', '1:44', addbtn()),
        ('Superheroes', '3:57', addbtn())]))
    return page('iPhone · Search · Album', mobile('search', back + hero + acts + rows))

def m_downloads():
    head = (f'<div style="display:flex;align-items:center;gap:10px"><a href="UV-M-Search.html" aria-label="Back" style="display:flex">{icon("back", 22, ACCT)}</a>'
            f'{h1("Downloads", 30)}</div>')
    net = (f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px;padding:12px 14px;background:{SURF};'
           f'border:1px solid {BORDER};border-radius:12px">Wi-Fi only{switch(False, "Download on Wi-Fi only")}</div>')
    now = (f'<div style="font-size:13px;font-weight:600;color:{MUTED}">On this iPhone</div>'
           + m_row(1, 'Get Lucky', 'YouTube Music · 62% · 1.2 MB/s', '', top=False)
           + f'<div style="margin:-4px 0 4px 56px">{bar(62)}</div>'
           + m_row(7, 'Breathe', 'Upgrading to MP3 320 · Soulseek · 41%', state('up', '')))
    wait = (f'<div style="font-size:13px;font-weight:600;color:{MUTED};margin-top:4px">Waiting for your PC · offline</div>'
            + m_row(3, 'Around the World', 'Couldn\'t download here · YouTube asked to slow down', state('wait', ''), top=False)
            + m_row(6, 'Teardrop', 'Added from “Chill Vibes (2)” · big import, sent to PC', state('wait', '')))
    nf = (f'<div style="font-size:13px;font-weight:600;color:{MUTED};margin-top:4px">Not found</div>'
          + m_row(4, 'Sunset Lover (Radio Edit)', 'Petit Biscuit · no matching version', btn('Search', 'tint', small=True), top=False))
    return page('iPhone · Downloads', mobile('search', head + net + now + wait + nf))

def m_import_link():
    head = (f'<div style="display:flex;align-items:center;gap:10px"><a href="UV-M-Search.html" aria-label="Back" style="display:flex">{icon("back", 22, ACCT)}</a>'
            f'<div style="font-size:13px;color:{MUTED}">Import from Spotify</div></div>')
    hero = (f'<div style="display:flex;gap:14px;align-items:center">{cover(5, 72, 10)}<div><div style="font-family:\'Sora\';font-size:22px;font-weight:600">Chill Vibes</div>'
            f'<div style="font-size:12px;color:{MUTED}">212 songs · 198 found · 12 in library · <span style="color:{WARN}">2 not found</span></div></div></div>')
    rows = (m_row(0, 'Sunset Lover', 'Petit Biscuit · 3:57 → found', state('in', ''), top=False)
            + m_row(1, 'Untitled (Demo 1998)', 'Unknown artist · 2:12', state('nf', ''))
            + m_row(2, 'Midnight City', 'M83 · 4:03 → found', state('in', ''))
            + m_row(3, 'Teardrop', 'Massive Attack · 5:29 → found', state('in', '')))
    where = (f'<div style="display:flex;flex-direction:column;gap:10px;padding:14px;background:{SURF};border:1px solid {BORDER};border-radius:12px">'
             f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px">Download on this iPhone{switch(False, "Download on this iPhone")}</div>'
             f'<div style="font-size:12px;color:{MUTED}">Off: your PC downloads these 198 songs (about 1 h 30 min) and they sync here. '
             f'On: this iPhone downloads them while SnyBy stays open.</div></div>')
    cta = f'<div>{btn("Create “Chill Vibes (2)” · 198 songs", "primary", "downloads")}</div>'
    return page('iPhone · Import from a link', mobile('import', head + hero + where + rows + cta))

FILES = {
    'UV-D-Search.html': d_search, 'UV-D-SearchAlbum.html': d_album, 'UV-D-SearchArtist.html': d_artist,
    'UV-D-Downloads.html': d_downloads, 'UV-D-ImportLink.html': d_import_link, 'UV-D-PlaylistImport.html': d_playlist_import,
    'UV-D-TrackInfo.html': d_track_info, 'UV-D-SettingsDownloads.html': d_settings_downloads,
    'UV-M-Search.html': m_search, 'UV-M-AddTo.html': m_add_sheet, 'UV-M-SearchAlbum.html': m_album,
    'UV-M-Downloads.html': m_downloads, 'UV-M-ImportLink.html': m_import_link,
}

for name, fn in FILES.items():
    with open(os.path.join(OUT, name), 'w', encoding='utf-8', newline='\n') as f:
        f.write(fn())
    print('wrote', name)
