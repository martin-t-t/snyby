import json, os, sys, html
ROOT = sys.argv[1]
W, H = 1790, 924
TRACKS = [
 ("Clair de Lune","Claude Debussy","Suite bergamasque","5:02"),
 ("Gymnopédie No. 1","Erik Satie","Gymnopédies","3:05"),
 ("Nocturne Op. 9 No. 2","Frédéric Chopin","Nocturnes","4:33"),
 ("Air on the G String","J. S. Bach","Orchestral Suite No. 3","5:21"),
 ("Spring: Allegro","Antonio Vivaldi","The Four Seasons","3:29"),
 ("Méditation","Jules Massenet","Thaïs","5:40"),
 ("Pavane, Op. 50","Gabriel Fauré","Pavane","6:12"),
 ("The Swan","Camille Saint-Saëns","Carnival of the Animals","3:01"),
 ("Canon in D","Johann Pachelbel","Canon and Gigue","4:55"),
]
T = [
 dict(file="Main.dc.html", name="01 Paper", board="#E8E8E6", bg="#FFFFFF", sf="#F5F5F4", tx="#111111", mu="#5E5E5E", ln="#E7E7E5", ac="#111111", at="#FFFFFF", ai="#111111", font="Inter", head="Inter", fw=600, r=6, row=44, layout="standard", phone="library", caps=False, gf="Inter:wght@400;500;600;700"),
 dict(file="Graphite.dc.html", name="02 Graphite", board="#060606", bg="#121212", sf="#1B1B1B", tx="#F2F2F2", mu="#A3A3A3", ln="#2A2A2A", ac="#3DDC84", at="#0B0B0B", ai="#3DDC84", font="Inter", head="Inter", fw=600, r=8, row=48, layout="standard", phone="nowplaying", caps=False, gf="Inter:wght@400;500;600;700"),
 dict(file="Mono.dc.html", name="03 Mono grid", board="#DCDCD6", bg="#F4F4F0", sf="#FFFFFF", tx="#0F0F0F", mu="#4F4F4A", ln="#0F0F0F", ac="#0F0F0F", at="#F4F4F0", ai="#0F0F0F", font="JetBrains Mono", head="JetBrains Mono", fw=700, r=0, row=40, layout="standard", phone="library", caps=True, gf="JetBrains+Mono:wght@400;500;700"),
 dict(file="Swiss.dc.html", name="04 Swiss", board="#E6E6E6", bg="#FFFFFF", sf="#FFFFFF", tx="#111111", mu="#595959", ln="#111111", ac="#E2231A", at="#FFFFFF", ai="#D21E15", font="Inter Tight", head="Inter Tight", fw=800, r=0, row=46, layout="topnav", phone="library", caps=False, gf="Inter+Tight:wght@400;500;700;800"),
 dict(file="Sand.dc.html", name="05 Sand", board="#E3DDD2", bg="#F6F3EE", sf="#ECE7DF", tx="#22201C", mu="#5F5A52", ln="#E0D9CE", ac="#4F6B3A", at="#FFFFFF", ai="#4F6B3A", font="DM Sans", head="DM Sans", fw=700, r=14, row=52, layout="standard", phone="nowplaying", caps=False, gf="DM+Sans:wght@400;500;700"),
 dict(file="Cobalt.dc.html", name="06 Cobalt", board="#E4E9F2", bg="#FFFFFF", sf="#F3F6FB", tx="#0E1525", mu="#556070", ln="#E3E8F0", ac="#2453FF", at="#FFFFFF", ai="#2453FF", font="Manrope", head="Manrope", fw=800, r=8, row=44, layout="standard", phone="library", caps=False, gf="Manrope:wght@400;500;700;800"),
 dict(file="NightTeal.dc.html", name="07 Night teal", board="#081014", bg="#0E1A20", sf="#15252D", tx="#E8F1F2", mu="#9DB3B8", ln="#20343D", ac="#2EC4B6", at="#06201D", ai="#2EC4B6", font="Inter", head="Inter", fw=600, r=10, row=48, layout="split", phone="nowplaying", caps=False, gf="Inter:wght@400;500;600;700"),
 dict(file="Focus.dc.html", name="08 Focus", board="#E5E5E5", bg="#FAFAFA", sf="#EFEFEF", tx="#141414", mu="#5C5C5C", ln="#E3E3E3", ac="#FF5A1F", at="#141414", ai="#141414", font="Inter", head="Space Grotesk", fw=700, r=999, row=52, layout="focus", phone="nowplaying", caps=False, gf="Inter:wght@400;500;600&family=Space+Grotesk:wght@500;700"),
 dict(file="Split.dc.html", name="09 Three-pane", board="#DEDEDE", bg="#F2F2F2", sf="#FFFFFF", tx="#161616", mu="#5A5A5A", ln="#E0E0E0", ac="#6B4EFF", at="#FFFFFF", ai="#5B3DF5", font="IBM Plex Sans", head="IBM Plex Sans", fw=600, r=6, row=44, layout="split", phone="library", caps=False, gf="IBM+Plex+Sans:wght@400;500;600"),
 dict(file="Contrast.dc.html", name="10 High contrast", board="#2B2B2B", bg="#000000", sf="#141414", tx="#FFFFFF", mu="#D0D0D0", ln="#3C3C3C", ac="#FFD400", at="#000000", ai="#FFD400", font="Atkinson Hyperlegible", head="Atkinson Hyperlegible", fw=700, r=4, row=56, layout="standard", phone="library", caps=False, gf="Atkinson+Hyperlegible:wght@400;700"),
]

def e(s): return html.escape(s, quote=True)
def rad(t, cap=999):
    return min(t["r"], cap)
def edge(t):  # frame border colour
    return t["ln"]

def ic(kind, c, s=20):
    a = f'width="{s}" height="{s}" viewBox="0 0 24 24" aria-hidden="true"'
    st = f'fill="none" stroke="{c}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"'
    if kind == "play": return f'<svg {a}><path d="M8 5l11 7-11 7z" fill="{c}"></path></svg>'
    if kind == "pause": return f'<svg {a}><rect x="6" y="5" width="4" height="14" fill="{c}"></rect><rect x="14" y="5" width="4" height="14" fill="{c}"></rect></svg>'
    if kind == "prev": return f'<svg {a} {st}><path d="M18 6l-8 6 8 6z"></path><path d="M6 6v12"></path></svg>'
    if kind == "next": return f'<svg {a} {st}><path d="M6 6l8 6-8 6z"></path><path d="M18 6v12"></path></svg>'
    if kind == "search": return f'<svg {a} {st}><circle cx="11" cy="11" r="7"></circle><path d="M20 20l-4-4"></path></svg>'
    if kind == "note": return f'<svg {a} {st}><path d="M9 18V5l11-2v13"></path><circle cx="6" cy="18" r="3"></circle><circle cx="17" cy="16" r="3"></circle></svg>'

def btn(t, kind, label, size, filled=False):
    bg = t["ac"] if filled else "transparent"
    c = t["at"] if filled else t["tx"]
    s = int(size * 0.42) if filled else 22
    return (f'<button aria-label="{label}" style="width:{size}px;height:{size}px;border:0;padding:0;display:flex;'
            f'align-items:center;justify-content:center;cursor:pointer;border-radius:{rad(t, size)}px;background:{bg}">{ic(kind, c, s)}</button>')

def lab(t, s):
    tr = "text-transform:uppercase;letter-spacing:0.06em;" if t["caps"] else ""
    return f'<div style="font-size:12px;font-weight:600;color:{t["mu"]};{tr}">{s}</div>'

def cover(t, size, r=None):
    rr = min(r if r is not None else rad(t, 16), size // 4)
    return (f'<div aria-hidden="true" style="width:{size}px;height:{size}px;flex:none;box-sizing:border-box;border-radius:{rr}px;'
            f'background:{t["sf"]};border:1px solid {t["ln"]};display:flex;align-items:center;justify-content:center">{ic("note", t["mu"], max(16, size // 4))}</div>')

def progress(t, pct=38, h=4):
    return (f'<div style="height:{h}px;background:{t["ln"]};border-radius:{h}px;flex:1">'
            f'<div style="width:{pct}%;height:{h}px;background:{t["ac"]};border-radius:{h}px"></div></div>')

def search(t, w):
    return (f'<label style="display:flex;align-items:center;gap:8px;width:{w};box-sizing:border-box;height:40px;padding:0 12px;'
            f'border:1px solid {t["ln"]};border-radius:{rad(t)}px;background:{t["bg"]};color:{t["mu"]}">{ic("search", t["mu"], 18)}'
            f'<input aria-label="Search" placeholder="Search title, artist, album" style="border:0;outline:0;background:transparent;'
            f'font:inherit;font-size:14px;color:{t["tx"]};flex:1;min-width:0"></label>')

def tabs(t, size=14):
    out = []
    for i, n in enumerate(["Tracks", "Albums", "Artists", "Playlists"]):
        act = i == 0
        out.append(f'<a href="#" style="text-decoration:none;font-size:{size}px;font-weight:{600 if act else 500};'
                   f'color:{t["tx"] if act else t["mu"]};padding:10px 0;border-bottom:2px solid {t["ac"] if act else "transparent"}">{n}</a>')
    return f'<nav aria-label="Library sections" style="display:flex;gap:24px;border-bottom:1px solid {t["ln"]}">{"".join(out)}</nav>'

def table(t, n=8, album=True):
    tr = "text-transform:uppercase;letter-spacing:0.06em;" if t["caps"] else ""
    cols = "32px minmax(0,2fr) minmax(0,1.3fr) " + ("minmax(0,1.5fr) " if album else "") + "48px"
    hd = ["#", "Title", "Artist"] + (["Album"] if album else []) + ["Time"]
    head = "".join(f'<div style="{"text-align:right" if h == "Time" else ""}">{h}</div>' for h in hd)
    rows = [f'<div style="display:grid;grid-template-columns:{cols};gap:16px;padding:0 12px;height:36px;align-items:center;'
            f'font-size:12px;font-weight:600;color:{t["mu"]};{tr}border-bottom:1px solid {t["ln"]}">{head}</div>']
    ell = "white-space:nowrap;overflow:hidden;text-overflow:ellipsis"
    for i, (ti, ar, al, d) in enumerate(TRACKS[:n]):
        act = i == 0
        num = ic("play", t["ai"], 14) if act else str(i + 1)
        cells = [f'<div style="color:{t["mu"]};display:flex;align-items:center">{num}</div>',
                 f'<div style="font-weight:{600 if act else 500};color:{t["ai"] if act else t["tx"]};{ell}">{e(ti)}</div>',
                 f'<div style="color:{t["mu"]};{ell}">{e(ar)}</div>']
        if album:
            cells.append(f'<div style="color:{t["mu"]};{ell}">{e(al)}</div>')
        cells.append(f'<div style="color:{t["mu"]};text-align:right;font-variant-numeric:tabular-nums">{d}</div>')
        line = t["ln"] if t["caps"] else "transparent"
        rows.append(f'<div style="display:grid;grid-template-columns:{cols};gap:16px;padding:0 12px;height:{t["row"]}px;align-items:center;'
                    f'font-size:14px;background:{t["sf"] if act else "transparent"};border-radius:{rad(t, 10)}px;border-bottom:1px solid {line}">{"".join(cells)}</div>')
    return f'<div role="table" aria-label="Tracks" style="display:flex;flex-direction:column;gap:2px">{"".join(rows)}</div>'

def sidebar(t, w=220):
    nav = []
    for i, n in enumerate(["Library", "Import", "Downloads", "Sync", "Settings"]):
        act = i == 0
        nav.append(f'<a href="#" style="text-decoration:none;display:flex;align-items:center;height:40px;padding:0 12px;border-radius:{rad(t)}px;'
                   f'font-size:14px;font-weight:{600 if act else 500};color:{t["at"] if act else t["tx"]};background:{t["ac"] if act else "transparent"}">{n}</a>')
    pls = "".join(f'<a href="#" style="text-decoration:none;display:block;padding:8px 12px;font-size:14px;color:{t["mu"]}">{p}</a>'
                  for p in ["Late night", "Focus", "Piano", "Road trip"])
    brand = f'<div style="font-family:\'{t["head"]}\';font-size:20px;font-weight:{t["fw"]};color:{t["tx"]};padding:4px 12px 16px">SnyBy</div>'
    return (f'<aside style="width:{w}px;flex:none;box-sizing:border-box;padding:20px 12px;background:{t["sf"]};border-right:1px solid {t["ln"]};'
            f'display:flex;flex-direction:column;gap:4px">{brand}<nav aria-label="Main" style="display:flex;flex-direction:column;gap:2px">{"".join(nav)}</nav>'
            f'<div style="height:20px"></div><div style="padding:0 12px 4px">{lab(t, "Playlists")}</div>{pls}</aside>')

def controls(t, big=False):
    s = 64 if big else 40
    return (f'<div style="display:flex;align-items:center;gap:{20 if big else 12}px">{btn(t, "prev", "Previous", 44)}'
            f'{btn(t, "pause", "Pause", s, True)}{btn(t, "next", "Next", 44)}</div>')

def times(t, d, h=4):
    return (f'<div style="display:flex;align-items:center;gap:10px;width:100%;font-size:12px;color:{t["mu"]};font-variant-numeric:tabular-nums">'
            f'<span>1:54</span>{progress(t, 38, h)}<span>{d}</span></div>')

def playerbar(t):
    ti, ar, _, d = TRACKS[0]
    return (f'<div style="height:84px;flex:none;box-sizing:border-box;padding:0 24px;border-top:1px solid {t["ln"]};background:{t["bg"]};'
            f'display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.4fr) minmax(0,1fr);gap:24px;align-items:center">'
            f'<div style="display:flex;align-items:center;gap:12px;min-width:0">{cover(t, 48)}<div style="min-width:0">'
            f'<div style="font-size:14px;font-weight:600;color:{t["tx"]}">{e(ti)}</div><div style="font-size:13px;color:{t["mu"]}">{e(ar)}</div></div></div>'
            f'<div style="display:flex;flex-direction:column;align-items:center;gap:4px">{controls(t)}{times(t, d)}</div>'
            f'<div style="display:flex;justify-content:flex-end;align-items:center;gap:10px;font-size:12px;color:{t["mu"]}">'
            f'<span>Volume</span><div style="width:120px;display:flex">{progress(t, 70)}</div></div></div>')

def header(t, size=24, sw="320px"):
    tr = "text-transform:uppercase;" if t["caps"] else ""
    return (f'<div style="display:flex;align-items:center;justify-content:space-between;gap:16px"><h1 style="margin:0;font-family:\'{t["head"]}\';'
            f'font-size:{size}px;font-weight:{t["fw"]};{tr}color:{t["tx"]}">Library</h1>{search(t, sw)}</div>')

def nowpanel(t, w=340, cov=292):
    ti, ar, al, d = TRACKS[0]
    nxt = "".join(f'<div style="display:flex;align-items:center;gap:10px;padding:4px 0">{cover(t, 36)}<div style="min-width:0">'
                  f'<div style="font-size:13px;font-weight:500;color:{t["tx"]}">{e(a)}</div><div style="font-size:12px;color:{t["mu"]}">{e(b)}</div></div></div>'
                  for a, b, _, _ in TRACKS[1:4])
    return (f'<aside aria-label="Now playing" style="width:{w}px;flex:none;box-sizing:border-box;padding:24px;border-left:1px solid {t["ln"]};'
            f'background:{t["sf"]};display:flex;flex-direction:column;gap:14px">{lab(t, "Now playing")}{cover(t, cov)}'
            f'<div><div style="font-family:\'{t["head"]}\';font-size:20px;font-weight:{t["fw"]};color:{t["tx"]}">{e(ti)}</div>'
            f'<div style="font-size:14px;color:{t["mu"]};margin-top:2px">{e(ar)} · {e(al)}</div></div>{times(t, d)}'
            f'<div style="display:flex;justify-content:center">{controls(t)}</div>{lab(t, "Up next")}{nxt}</aside>')

def desktop(t):
    L = t["layout"]
    frame = (f'width:1280px;height:844px;flex:none;box-sizing:border-box;border:1px solid {edge(t)};border-radius:{12 if t["r"] else 0}px;'
             f'overflow:hidden;background:{t["bg"]};display:flex;flex-direction:column')
    if L == "standard":
        body = (f'<div style="flex:1;display:flex;min-height:0">{sidebar(t)}<main style="flex:1;min-width:0;padding:24px 28px;display:flex;'
                f'flex-direction:column;gap:16px">{header(t)}{tabs(t)}{table(t)}</main></div>{playerbar(t)}')
    elif L == "topnav":
        links = "".join(f'<a href="#" style="text-decoration:none;font-size:15px;font-weight:{700 if i == 0 else 500};color:{t["ai"] if i == 0 else t["tx"]}">{n}</a>'
                        for i, n in enumerate(["Library", "Import", "Downloads", "Sync", "Settings"]))
        body = (f'<header style="display:flex;align-items:center;justify-content:space-between;padding:20px 40px;border-bottom:2px solid {t["tx"]}">'
                f'<div style="font-size:22px;font-weight:800;letter-spacing:-0.02em;color:{t["tx"]}">SnyBy</div><nav aria-label="Main" style="display:flex;gap:28px">{links}</nav></header>'
                f'<main style="flex:1;min-height:0;padding:28px 40px;display:flex;flex-direction:column;gap:18px">'
                f'<div style="display:flex;align-items:flex-end;justify-content:space-between;gap:16px"><h1 style="margin:0;font-size:72px;line-height:0.9;'
                f'font-weight:800;letter-spacing:-0.04em;color:{t["tx"]}">Library</h1>{search(t, "320px")}</div>{tabs(t, 15)}{table(t, 7)}</main>{playerbar(t)}')
    elif L == "split":
        body = (f'<div style="flex:1;display:flex;min-height:0">{sidebar(t, 200)}<main style="flex:1;min-width:0;padding:24px;display:flex;'
                f'flex-direction:column;gap:16px">{header(t, 22, "240px")}{tabs(t)}{table(t, 9, album=False)}</main>{nowpanel(t)}</div>')
    else:  # focus
        ti, ar, al, d = TRACKS[0]
        links = "".join(f'<a href="#" style="text-decoration:none;font-size:14px;font-weight:{600 if i == 0 else 500};color:{t["tx"] if i == 0 else t["mu"]}">{n}</a>'
                        for i, n in enumerate(["Now playing", "Library", "Import", "Downloads", "Sync", "Settings"]))
        q = "".join(f'<div style="display:flex;align-items:center;gap:12px;height:{t["row"]}px;border-bottom:1px solid {t["ln"]}">'
                    f'<div style="width:20px;font-size:13px;color:{t["mu"]}">{i + 2}</div><div style="flex:1;min-width:0">'
                    f'<div style="font-size:14px;font-weight:500;color:{t["tx"]}">{e(a)}</div><div style="font-size:12px;color:{t["mu"]}">{e(b)}</div></div>'
                    f'<div style="font-size:13px;color:{t["mu"]};font-variant-numeric:tabular-nums">{dd}</div></div>'
                    for i, (a, b, _, dd) in enumerate(TRACKS[1:9]))
        body = (f'<header style="display:flex;align-items:center;gap:32px;padding:18px 36px;border-bottom:1px solid {t["ln"]}">'
                f'<div style="font-family:\'{t["head"]}\';font-size:20px;font-weight:700;color:{t["tx"]}">SnyBy</div>'
                f'<nav aria-label="Main" style="display:flex;gap:24px;flex:1">{links}</nav>{search(t, "260px")}</header>'
                f'<div style="flex:1;display:flex;min-height:0"><main style="flex:1;min-width:0;display:flex;align-items:center;gap:48px;padding:40px 48px">'
                f'{cover(t, 400, 24)}<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:20px">{lab(t, "Now playing")}'
                f'<h1 style="margin:0;font-family:\'{t["head"]}\';font-size:48px;line-height:1.05;font-weight:700;letter-spacing:-0.02em;color:{t["tx"]}">{e(ti)}</h1>'
                f'<div style="font-size:18px;color:{t["mu"]}">{e(ar)} · {e(al)}</div>{times(t, d, 6)}{controls(t, True)}</div></main>'
                f'<aside aria-label="Up next" style="width:340px;flex:none;box-sizing:border-box;padding:28px;border-left:1px solid {t["ln"]};'
                f'display:flex;flex-direction:column;gap:6px">{lab(t, "Up next")}{q}</aside></div>')
    return f'<section aria-label="Desktop" style="{frame}">{body}</section>'

def phone(t):
    frame = (f'width:390px;height:844px;flex:none;box-sizing:border-box;border:1px solid {edge(t)};border-radius:{44 if t["r"] else 0}px;'
             f'overflow:hidden;background:{t["bg"]};display:flex;flex-direction:column')
    navi = "".join(f'<a href="#" style="text-decoration:none;flex:1;display:flex;align-items:center;justify-content:center;height:56px;font-size:12px;'
                   f'font-weight:{700 if i == 0 else 500};color:{t["ai"] if i == 0 else t["mu"]}">{n}</a>'
                   for i, n in enumerate(["Library", "Import", "Sync", "Settings"]))
    bnav = f'<nav aria-label="Main" style="display:flex;flex:none;border-top:1px solid {t["ln"]};padding-bottom:20px;background:{t["bg"]}">{navi}</nav>'
    ti, ar, al, d = TRACKS[0]
    tr = "text-transform:uppercase;" if t["caps"] else ""
    ell = "white-space:nowrap;overflow:hidden;text-overflow:ellipsis"
    if t["phone"] == "library":
        pills = "".join(f'<a href="#" style="text-decoration:none;flex:none;padding:8px 14px;border-radius:{rad(t)}px;font-size:13px;font-weight:600;'
                        f'color:{t["at"] if i == 0 else t["tx"]};background:{t["ac"] if i == 0 else t["sf"]};border:1px solid {t["ac"] if i == 0 else t["ln"]}">{n}</a>'
                        for i, n in enumerate(["Tracks", "Albums", "Artists", "Playlists"]))
        rows = "".join(f'<div style="display:flex;align-items:center;gap:12px;min-height:{max(56, t["row"] + 8)}px;border-bottom:1px solid {t["ln"]}">'
                       f'<div style="flex:1;min-width:0"><div style="font-size:15px;font-weight:{600 if i == 0 else 500};color:{t["ai"] if i == 0 else t["tx"]};{ell}">{e(a)}</div>'
                       f'<div style="font-size:13px;color:{t["mu"]};margin-top:2px">{e(b)}</div></div>'
                       f'<div style="font-size:13px;color:{t["mu"]};font-variant-numeric:tabular-nums">{dd}</div></div>'
                       for i, (a, b, _, dd) in enumerate(TRACKS[:7]))
        mini = (f'<div style="flex:none;margin:8px 12px;padding:8px 8px 8px 10px;display:flex;align-items:center;gap:10px;background:{t["sf"]};'
                f'border:1px solid {t["ln"]};border-radius:{rad(t, 16)}px">{cover(t, 40)}<div style="flex:1;min-width:0">'
                f'<div style="font-size:14px;font-weight:600;color:{t["tx"]};{ell}">{e(ti)}</div><div style="font-size:12px;color:{t["mu"]}">{e(ar)}</div></div>'
                f'{btn(t, "pause", "Pause", 44, True)}</div>')
        body = (f'<div style="flex:1;min-height:0;padding:56px 20px 0;display:flex;flex-direction:column;gap:14px;overflow:hidden">'
                f'<h1 style="margin:0;font-family:\'{t["head"]}\';font-size:30px;font-weight:{t["fw"]};{tr}color:{t["tx"]}">Library</h1>{search(t, "100%")}'
                f'<nav aria-label="Library sections" style="display:flex;gap:8px">{pills}</nav><div style="display:flex;flex-direction:column">{rows}</div></div>{mini}{bnav}')
    else:
        body = (f'<div style="flex:1;min-height:0;padding:56px 32px 0;display:flex;flex-direction:column;gap:20px">'
                f'<div style="display:flex;align-items:center;justify-content:space-between">{lab(t, "Now playing")}'
                f'<a href="#" style="text-decoration:none;font-size:13px;font-weight:600;color:{t["ai"]}">Queue</a></div>{cover(t, 326, 24)}'
                f'<div><div style="font-family:\'{t["head"]}\';font-size:26px;font-weight:{t["fw"]};line-height:1.15;color:{t["tx"]}">{e(ti)}</div>'
                f'<div style="font-size:15px;color:{t["mu"]};margin-top:4px">{e(ar)} · {e(al)}</div></div>'
                f'<div style="display:flex;flex-direction:column;gap:6px">{progress(t, 38, 5)}<div style="display:flex;justify-content:space-between;'
                f'font-size:12px;color:{t["mu"]};font-variant-numeric:tabular-nums"><span>1:54</span><span>{d}</span></div></div>'
                f'<div style="display:flex;justify-content:center">{controls(t, True)}</div>'
                f'<div style="display:flex;align-items:center;gap:12px;padding-top:12px;border-top:1px solid {t["ln"]}">{lab(t, "Next")}'
                f'<div style="font-size:14px;color:{t["tx"]};{ell}">{e(TRACKS[1][0])} — {e(TRACKS[1][1])}</div></div></div>{bnav}')
    return f'<section aria-label="Phone" style="{frame}">{body}</section>'

def page(t):
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>SnyBy — {t["name"][3:]}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family={t["gf"]}&amp;display=swap">
<style>
body{{margin:0}}
a{{color:{t["tx"]}}}a:hover{{color:{t["mu"]}}}
input::placeholder{{color:{t["mu"]}}}
</style>
</helmet>
<div style="width:{W}px;height:{H}px;box-sizing:border-box;padding:40px;background:{t["board"]};display:flex;gap:40px;align-items:flex-start;font-family:'{t["font"]}',system-ui,sans-serif;color:{t["tx"]}">
{desktop(t)}
{phone(t)}
</div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{W},"height":{H}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''

os.makedirs(os.path.join(ROOT, "project"), exist_ok=True)
boards, order = {}, []
for i, t in enumerate(T):
    with open(os.path.join(ROOT, "project", t["file"]), "w", encoding="utf-8", newline="\n") as f:
        f.write(page(t))
    col, rowi = i % 2, i // 2
    boards[t["file"]] = {"x": col * (W + 80), "y": rowi * (H + 120), "w": W, "h": H, "title": t["name"]}
    order.append(t["file"])
canvas = {"v": 3, "createdOnFiles": {"v": 1, "at": "2026-12-07T16:30:00Z"}, "title": "SnyBy — 10 design directions",
          "launch": {"view": "canvas"}, "pages": [], "boards": boards, "order": order,
          "notes": {"intro": {"x": 0, "y": -340, "w": 900, "fill": "gray", "size": "m",
                              "text": "SnyBy: 10 minimalist, flat directions\nEach artboard shows the desktop app (Windows / web) at 1280×844 and the iPhone app at 390×844 with the same content, so they compare side by side.\nPick one, or mix: for example the layout of 09 with the colours of 06."}},
          "designSystems": []}
with open(os.path.join(ROOT, "project", "canvas.json"), "w", encoding="utf-8", newline="\n") as f:
    json.dump(canvas, f, indent=1, ensure_ascii=False)
for t in T:
    print(t["file"], os.path.getsize(os.path.join(ROOT, "project", t["file"])))
