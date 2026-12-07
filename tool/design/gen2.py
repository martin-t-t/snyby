# Five violet directions derived from 02 Graphite. Reuses gen.py's data and
# small helpers, and redefines the pieces that change.
import json, os, sys
SRC = open(os.path.join(os.path.dirname(__file__), "gen.py"), encoding="utf-8").read()
ns = {"__file__": __file__}
sys_argv = sys.argv
exec(SRC.split("os.makedirs(")[0], ns)   # helpers only, no file writes
g = ns
ROOT = sys_argv[1]
W, H, TRACKS, e, ic, lab, progress, search, tabs, rad = (g[k] for k in
    ["W", "H", "TRACKS", "e", "ic", "lab", "progress", "search", "tabs", "rad"])

PAL = [("#3B2A66", "#A78BFA"), ("#5B3FA8", "#E9D5FF"), ("#241D3D", "#7C5CFF"), ("#6D28D9", "#C4B5FD"),
       ("#2C2142", "#B794F6"), ("#4C1D95", "#F0ABFC"), ("#312E81", "#A5B4FC"), ("#581C87", "#D8B4FE"),
       ("#3F2C70", "#FDE68A")]
ELL = "white-space:nowrap;overflow:hidden;text-overflow:ellipsis"

def cover(t, size, r=None, idx=0):
    bg, sh = PAL[idx % len(PAL)]
    rr = min(r if r is not None else rad(t, 14), size // 4)
    d = int(size * 0.56)
    off = [(0.22, 0.22), (0.40, 0.12), (0.12, 0.38), (0.30, 0.30)][idx % 4]
    return (f'<div aria-hidden="true" style="width:{size}px;height:{size}px;flex:none;position:relative;overflow:hidden;'
            f'border-radius:{rr}px;background:{bg}"><div style="position:absolute;left:{int(size*off[0])}px;top:{int(size*off[1])}px;'
            f'width:{d}px;height:{d}px;border-radius:50%;background:{sh}"></div></div>')
g["cover"] = cover

def eq(c, s=14):
    return (f'<svg width="{s}" height="{s}" viewBox="0 0 14 14" aria-hidden="true"><rect x="1" y="5" width="3" height="8" rx="1" fill="{c}"></rect>'
            f'<rect x="5.5" y="1" width="3" height="12" rx="1" fill="{c}"></rect><rect x="10" y="7" width="3" height="6" rx="1" fill="{c}"></rect></svg>')

def btn(t, kind, label, size, filled=False):
    bg = t["ac"] if filled else "transparent"
    c = t["at"] if filled else t["tx"]
    s = int(size * 0.42) if filled else 22
    return (f'<button aria-label="{label}" style="width:{size}px;height:{size}px;border:0;padding:0;display:flex;align-items:center;'
            f'justify-content:center;cursor:pointer;border-radius:999px;background:{bg}">{ic(kind, c, s)}</button>')

def controls(t, big=False):
    s = 64 if big else 40
    return (f'<div style="display:flex;align-items:center;gap:{20 if big else 12}px">{btn(t, "prev", "Previous", 44)}'
            f'{btn(t, "pause", "Pause", s, True)}{btn(t, "next", "Next", 44)}</div>')

def times(t, d, h=4):
    return (f'<div style="display:flex;align-items:center;gap:10px;width:100%;font-size:12px;color:{t["mu"]};font-variant-numeric:tabular-nums">'
            f'<span>1:54</span>{progress(t, 38, h)}<span>{d}</span></div>')

def title(t, s, size, extra=""):
    return f'<h1 style="margin:0;font-family:\'{t["head"]}\';font-size:{size}px;font-weight:{t["fw"]};letter-spacing:{t.get("ls","-0.02em")};line-height:1;color:{t["tx"]};{extra}">{s}</h1>'

def table(t, n=8, album=True):
    cols = "28px minmax(0,2fr) minmax(0,1.3fr) " + ("minmax(0,1.5fr) " if album else "") + "48px"
    hd = ["#", "Title", "Artist"] + (["Album"] if album else []) + ["Time"]
    head = "".join(f'<div style="{"text-align:right" if h == "Time" else ""}">{h}</div>' for h in hd)
    rows = [f'<div style="display:grid;grid-template-columns:{cols};gap:16px;padding:0 12px;height:32px;align-items:center;'
            f'font-size:12px;font-weight:600;color:{t["mu"]};border-bottom:1px solid {t["ln"]}">{head}</div>']
    for i, (ti, ar, al, d) in enumerate(TRACKS[:n]):
        act = i == 0
        num = eq(t["ai"]) if act else str(i + 1)
        cells = [f'<div style="color:{t["mu"]};display:flex;align-items:center">{num}</div>',
                 f'<div style="display:flex;align-items:center;gap:12px;min-width:0">{cover(t, 36, 8, i)}'
                 f'<div style="font-weight:{600 if act else 500};color:{t["ai"] if act else t["tx"]};{ELL}">{e(ti)}</div></div>',
                 f'<div style="color:{t["mu"]};{ELL}">{e(ar)}</div>']
        if album:
            cells.append(f'<div style="color:{t["mu"]};{ELL}">{e(al)}</div>')
        cells.append(f'<div style="color:{t["mu"]};text-align:right;font-variant-numeric:tabular-nums">{d}</div>')
        rows.append(f'<div style="display:grid;grid-template-columns:{cols};gap:16px;padding:0 12px;height:{t["row"]}px;align-items:center;'
                    f'font-size:14px;background:{t["sf2"] if act else "transparent"};border-radius:{rad(t, 10)}px">{"".join(cells)}</div>')
    return f'<div role="table" aria-label="Tracks" style="display:flex;flex-direction:column;gap:2px">{"".join(rows)}</div>'

def tiles(t, n=6, size=140):
    items = "".join(f'<a href="#" style="text-decoration:none;width:{size}px;flex:none;display:flex;flex-direction:column;gap:8px">{cover(t, size, None, i)}'
                    f'<div><div style="font-size:13px;font-weight:600;color:{t["tx"]};{ELL}">{e(TRACKS[i][2])}</div>'
                    f'<div style="font-size:12px;color:{t["mu"]};{ELL}">{e(TRACKS[i][1])}</div></div></a>' for i in range(n))
    return f'<div style="display:flex;flex-direction:column;gap:10px">{lab(t, "Recently added")}<div style="display:flex;gap:18px">{items}</div></div>'

def sidebar(t, w=220):
    nav = "".join(f'<a href="#" style="text-decoration:none;display:flex;align-items:center;height:40px;padding:0 12px;border-radius:{rad(t, 12)}px;'
                  f'font-size:14px;font-weight:{600 if i == 0 else 500};color:{t["ai"] if i == 0 else t["mu"]};background:{t["sf2"] if i == 0 else "transparent"}">{n}</a>'
                  for i, n in enumerate(["Library", "Import", "Downloads", "Sync", "Settings"]))
    pls = "".join(f'<a href="#" style="text-decoration:none;display:flex;align-items:center;gap:10px;padding:6px 12px;font-size:14px;color:{t["tx"]}">'
                  f'{cover(t, 24, 6, i + 2)}{p}</a>' for i, p in enumerate(["Late night", "Focus", "Piano", "Road trip"]))
    brand = (f'<div style="display:flex;align-items:center;gap:10px;padding:4px 12px 18px"><div aria-hidden="true" style="width:22px;height:22px;border-radius:50%;'
             f'background:{t["ac"]}"></div><div style="font-family:\'{t["head"]}\';font-size:20px;font-weight:{t["fw"]};color:{t["tx"]}">SnyBy</div></div>')
    return (f'<aside style="width:{w}px;flex:none;box-sizing:border-box;padding:20px 12px;background:{t["sf"]};border-right:1px solid {t["ln"]};'
            f'display:flex;flex-direction:column;gap:4px">{brand}<nav aria-label="Main" style="display:flex;flex-direction:column;gap:2px">{nav}</nav>'
            f'<div style="height:20px"></div><div style="padding:0 12px 4px">{lab(t, "Playlists")}</div>{pls}</aside>')

def playerbar(t):
    ti, ar, _, d = TRACKS[0]
    return (f'<div style="height:84px;flex:none;box-sizing:border-box;padding:0 24px;border-top:1px solid {t["ln"]};background:{t["sf"]};'
            f'display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.4fr) minmax(0,1fr);gap:24px;align-items:center">'
            f'<div style="display:flex;align-items:center;gap:12px;min-width:0">{cover(t, 52)}<div style="min-width:0">'
            f'<div style="font-size:14px;font-weight:600;color:{t["tx"]}">{e(ti)}</div><div style="font-size:13px;color:{t["mu"]}">{e(ar)}</div></div></div>'
            f'<div style="display:flex;flex-direction:column;align-items:center;gap:4px">{controls(t)}{times(t, d)}</div>'
            f'<div style="display:flex;justify-content:flex-end;align-items:center;gap:10px;font-size:12px;color:{t["mu"]}">'
            f'<span>Volume</span><div style="width:120px;display:flex">{progress(t, 70)}</div></div></div>')

def nowpanel(t, w=340, cov=292):
    ti, ar, al, d = TRACKS[0]
    nxt = "".join(f'<div style="display:flex;align-items:center;gap:10px;padding:4px 0">{cover(t, 36, 8, i + 1)}<div style="min-width:0">'
                  f'<div style="font-size:13px;font-weight:500;color:{t["tx"]}">{e(a)}</div><div style="font-size:12px;color:{t["mu"]}">{e(b)}</div></div></div>'
                  for i, (a, b, _, _) in enumerate(TRACKS[1:4]))
    return (f'<aside aria-label="Now playing" style="width:{w}px;flex:none;box-sizing:border-box;padding:24px;border-left:1px solid {t["ln"]};'
            f'background:{t["sf"]};display:flex;flex-direction:column;gap:14px">{lab(t, "Now playing")}{cover(t, cov, 16)}'
            f'<div><div style="font-family:\'{t["head"]}\';font-size:22px;font-weight:{t["fw"]};color:{t["tx"]}">{e(ti)}</div>'
            f'<div style="font-size:14px;color:{t["mu"]};margin-top:2px">{e(ar)} · {e(al)}</div></div>{times(t, d)}'
            f'<div style="display:flex;justify-content:center">{controls(t)}</div>{lab(t, "Up next")}{nxt}</aside>')

def desktop(t):
    L = t["layout"]
    frame = (f'width:1280px;height:844px;flex:none;box-sizing:border-box;border:1px solid {t["ln"]};border-radius:14px;'
             f'overflow:hidden;background:{t["bg"]};display:flex;flex-direction:column')
    hdr = lambda size, sw: (f'<div style="display:flex;align-items:center;justify-content:space-between;gap:16px">{title(t, "Library", size)}{search(t, sw)}</div>')
    if L == "standard":
        body = (f'<div style="flex:1;display:flex;min-height:0">{sidebar(t)}<main style="flex:1;min-width:0;padding:24px 28px;display:flex;'
                f'flex-direction:column;gap:18px">{hdr(28, "320px")}{tiles(t)}{tabs(t)}{table(t, 5)}</main></div>{playerbar(t)}')
    elif L == "topnav":
        links = "".join(f'<a href="#" style="text-decoration:none;font-size:14px;font-weight:{600 if i == 0 else 500};color:{t["ai"] if i == 0 else t["mu"]}">{n}</a>'
                        for i, n in enumerate(["Library", "Import", "Downloads", "Sync", "Settings"]))
        body = (f'<header style="display:flex;align-items:center;justify-content:space-between;padding:18px 40px;border-bottom:1px solid {t["ln"]}">'
                f'<div style="display:flex;align-items:center;gap:10px"><div aria-hidden="true" style="width:22px;height:22px;border-radius:50%;background:{t["ac"]}"></div>'
                f'<div style="font-size:18px;font-weight:600;color:{t["tx"]}">SnyBy</div></div><nav aria-label="Main" style="display:flex;gap:28px">{links}</nav>{search(t, "280px")}</header>'
                f'<main style="flex:1;min-height:0;padding:32px 40px;display:flex;flex-direction:column;gap:20px">'
                f'<div style="display:flex;align-items:flex-end;justify-content:space-between;gap:24px">{title(t, "Your library", 76)}'
                f'<div style="font-size:14px;color:{t["mu"]};padding-bottom:8px">Sorted by recently added</div></div>{tiles(t, 7, 136)}{tabs(t)}{table(t, 3)}</main>{playerbar(t)}')
    elif L == "split":
        body = (f'<div style="flex:1;display:flex;min-height:0">{sidebar(t, 200)}<main style="flex:1;min-width:0;padding:24px;display:flex;'
                f'flex-direction:column;gap:16px">{hdr(26, "240px")}{tabs(t)}{table(t, 9, album=False)}</main>{nowpanel(t)}</div>')
    else:  # focus
        ti, ar, al, d = TRACKS[0]
        links = "".join(f'<a href="#" style="text-decoration:none;font-size:14px;font-weight:{600 if i == 0 else 500};color:{t["ai"] if i == 0 else t["mu"]}">{n}</a>'
                        for i, n in enumerate(["Now playing", "Library", "Import", "Downloads", "Sync", "Settings"]))
        q = "".join(f'<div style="display:flex;align-items:center;gap:12px;height:{t["row"]}px">{cover(t, 40, 10, i + 1)}<div style="flex:1;min-width:0">'
                    f'<div style="font-size:14px;font-weight:500;color:{t["tx"]};{ELL}">{e(a)}</div><div style="font-size:12px;color:{t["mu"]}">{e(b)}</div></div>'
                    f'<div style="font-size:13px;color:{t["mu"]};font-variant-numeric:tabular-nums">{dd}</div></div>'
                    for i, (a, b, _, dd) in enumerate(TRACKS[1:9]))
        body = (f'<header style="display:flex;align-items:center;gap:32px;padding:18px 36px;border-bottom:1px solid {t["ln"]}">'
                f'<div style="font-family:\'{t["head"]}\';font-size:20px;font-weight:700;color:{t["tx"]}">SnyBy</div>'
                f'<nav aria-label="Main" style="display:flex;gap:24px;flex:1">{links}</nav>{search(t, "260px")}</header>'
                f'<div style="flex:1;display:flex;min-height:0"><main style="flex:1;min-width:0;display:flex;align-items:center;gap:48px;padding:40px 48px">'
                f'{cover(t, 400, 28)}<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:20px">{lab(t, "Now playing")}'
                f'{title(t, e(ti), 56)}<div style="font-size:18px;color:{t["mu"]}">{e(ar)} · {e(al)}</div>{times(t, d, 6)}{controls(t, True)}</div></main>'
                f'<aside aria-label="Up next" style="width:340px;flex:none;box-sizing:border-box;padding:28px;background:{t["sf"]};border-left:1px solid {t["ln"]};'
                f'display:flex;flex-direction:column;gap:6px">{lab(t, "Up next")}{q}</aside></div>')
    return f'<section aria-label="Desktop" style="{frame}">{body}</section>'

def phone(t):
    frame = (f'width:390px;height:844px;flex:none;box-sizing:border-box;border:1px solid {t["ln"]};border-radius:44px;'
             f'overflow:hidden;background:{t["bg"]};display:flex;flex-direction:column')
    navi = "".join(f'<a href="#" style="text-decoration:none;flex:1;display:flex;align-items:center;justify-content:center;height:56px;font-size:12px;'
                   f'font-weight:{700 if i == 0 else 500};color:{t["ai"] if i == 0 else t["mu"]}">{n}</a>'
                   for i, n in enumerate(["Library", "Import", "Sync", "Settings"]))
    bnav = f'<nav aria-label="Main" style="display:flex;flex:none;border-top:1px solid {t["ln"]};padding-bottom:20px;background:{t["sf"]}">{navi}</nav>'
    ti, ar, al, d = TRACKS[0]
    if t["phone"] == "library":
        pills = "".join(f'<a href="#" style="text-decoration:none;flex:none;padding:8px 14px;border-radius:999px;font-size:13px;font-weight:600;'
                        f'color:{t["ai"] if i == 0 else t["mu"]};background:{t["sf2"] if i == 0 else "transparent"};border:1px solid {t["sf2"] if i == 0 else t["ln"]}">{n}</a>'
                        for i, n in enumerate(["Tracks", "Albums", "Artists", "Playlists"]))
        rows = "".join(f'<div style="display:flex;align-items:center;gap:12px;height:60px">{cover(t, 44, 10, i)}'
                       f'<div style="flex:1;min-width:0"><div style="font-size:15px;font-weight:{600 if i == 0 else 500};color:{t["ai"] if i == 0 else t["tx"]};{ELL}">{e(a)}</div>'
                       f'<div style="font-size:13px;color:{t["mu"]};margin-top:2px">{e(b)}</div></div>'
                       f'<div style="font-size:13px;color:{t["mu"]};font-variant-numeric:tabular-nums">{dd}</div></div>'
                       for i, (a, b, _, dd) in enumerate(TRACKS[:7]))
        mini = (f'<div style="flex:none;margin:8px 12px;padding:8px 8px 8px 8px;display:flex;align-items:center;gap:10px;background:{t["sf2"]};'
                f'border-radius:18px">{cover(t, 44, 10)}<div style="flex:1;min-width:0">'
                f'<div style="font-size:14px;font-weight:600;color:{t["tx"]};{ELL}">{e(ti)}</div><div style="font-size:12px;color:{t["mu"]}">{e(ar)}</div></div>'
                f'{btn(t, "pause", "Pause", 44, True)}</div>')
        body = (f'<div style="flex:1;min-height:0;padding:56px 20px 0;display:flex;flex-direction:column;gap:14px;overflow:hidden">'
                f'{title(t, "Library", 34)}{search(t, "100%")}'
                f'<nav aria-label="Library sections" style="display:flex;gap:8px">{pills}</nav><div style="display:flex;flex-direction:column;gap:4px">{rows}</div></div>{mini}{bnav}')
    else:
        body = (f'<div style="flex:1;min-height:0;padding:56px 32px 0;display:flex;flex-direction:column;gap:20px">'
                f'<div style="display:flex;align-items:center;justify-content:space-between">{lab(t, "Now playing")}'
                f'<a href="#" style="text-decoration:none;font-size:13px;font-weight:600;color:{t["ai"]}">Queue</a></div>{cover(t, 326, 24)}'
                f'<div><div style="font-family:\'{t["head"]}\';font-size:28px;font-weight:{t["fw"]};letter-spacing:{t.get("ls","-0.02em")};line-height:1.1;color:{t["tx"]}">{e(ti)}</div>'
                f'<div style="font-size:15px;color:{t["mu"]};margin-top:6px">{e(ar)} · {e(al)}</div></div>'
                f'<div style="display:flex;flex-direction:column;gap:6px">{progress(t, 38, 5)}<div style="display:flex;justify-content:space-between;'
                f'font-size:12px;color:{t["mu"]};font-variant-numeric:tabular-nums"><span>1:54</span><span>{d}</span></div></div>'
                f'<div style="display:flex;justify-content:center">{controls(t, True)}</div>'
                f'<div style="display:flex;align-items:center;gap:12px;padding:10px;border-radius:16px;background:{t["sf"]}">{cover(t, 40, 10, 1)}'
                f'<div style="flex:1;min-width:0"><div style="font-size:12px;color:{t["mu"]}">Next</div><div style="font-size:14px;color:{t["tx"]};{ELL}">{e(TRACKS[1][0])} — {e(TRACKS[1][1])}</div></div></div></div>{bnav}')
    return f'<section aria-label="Phone" style="{frame}">{body}</section>'

for k, v in dict(cover=cover, btn=btn, controls=controls, desktop=desktop, phone=phone).items():
    g[k] = v

T = [
 dict(file="GraphiteViolet.dc.html", name="11 Graphite violet", board="#070707", bg="#131313", sf="#1C1C1E", sf2="#2A2340", tx="#F4F4F5", mu="#A1A1AA", ln="#2A2A2E", ac="#A78BFA", at="#140F24", ai="#C4B5FD", font="Inter", head="Inter", fw=700, r=10, row=52, layout="standard", phone="library", caps=False, gf="Inter:wght@400;500;600;700"),
 dict(file="Amethyst.dc.html", name="12 Amethyst", board="#0A0710", bg="#120E1A", sf="#1B1526", sf2="#2C2142", tx="#F3EEFF", mu="#B3A8C9", ln="#2A2238", ac="#B794F6", at="#1A1030", ai="#D6C4FF", font="Manrope", head="Manrope", fw=800, r=16, row=52, layout="standard", phone="nowplaying", caps=False, gf="Manrope:wght@400;500;600;700;800"),
 dict(file="Ultraviolet.dc.html", name="13 Ultraviolet", board="#060607", bg="#0F0F11", sf="#18181B", sf2="#241D3D", tx="#FAFAFA", mu="#A1A1AA", ln="#27272A", ac="#7C5CFF", at="#FFFFFF", ai="#A994FF", font="Inter", head="Sora", fw=600, r=8, row=52, layout="split", phone="library", caps=False, gf="Inter:wght@400;500;600&family=Sora:wght@600"),
 dict(file="Lilac.dc.html", name="14 Lilac focus", board="#0D0912", bg="#17111F", sf="#211830", sf2="#2E2342", tx="#F5F0FA", mu="#B9AEC8", ln="#2E2540", ac="#D8B4FE", at="#1E0F2E", ai="#E9D5FF", font="Inter", head="Space Grotesk", fw=700, r=999, row=56, layout="focus", phone="nowplaying", caps=False, gf="Inter:wght@400;500;600&family=Space+Grotesk:wght@500;700"),
 dict(file="VioletEditorial.dc.html", name="15 Violet editorial", board="#08080A", bg="#101012", sf="#18181C", sf2="#221B33", tx="#F2F0F7", mu="#A7A3B3", ln="#26252B", ac="#7C3AED", at="#FFFFFF", ai="#B69CFF", font="Inter", head="Instrument Serif", fw=400, ls="-0.01em", r=6, row=52, layout="topnav", phone="library", caps=False, gf="Inter:wght@400;500;600&family=Instrument+Serif"),
]

canvas = json.load(open(os.path.join(ROOT, "project", "canvas.json"), encoding="utf-8"))
top = 5 * (H + 120) + 300
for i, t in enumerate(T):
    with open(os.path.join(ROOT, "project", t["file"]), "w", encoding="utf-8", newline="\n") as f:
        f.write(g["page"](t))
    canvas["boards"][t["file"]] = {"x": (i % 2) * (W + 80), "y": top + (i // 2) * (H + 120), "w": W, "h": H, "title": t["name"]}
    if t["file"] not in canvas["order"]:
        canvas["order"].append(t["file"])
canvas["notes"]["violet"] = {"x": 0, "y": top - 300, "kind": "title1", "maxW": 2 * W + 80, "text": "Violet directions, from 02 Graphite"}
with open(os.path.join(ROOT, "project", "canvas.json"), "w", encoding="utf-8", newline="\n") as f:
    json.dump(canvas, f, indent=1, ensure_ascii=False)
for t in T:
    print(t["file"], os.path.getsize(os.path.join(ROOT, "project", t["file"])))
