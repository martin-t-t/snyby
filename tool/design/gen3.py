# Ultraviolet: every screen of SnyBy, desktop + iPhone, as linked artboards.
import json, os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = sys.argv[1]
src2 = open(os.path.join(HERE, "gen2.py"), encoding="utf-8").read().split("\nfor k, v in dict(")[0]
ns = {"__file__": os.path.join(HERE, "gen2.py")}
exec(src2, ns)
e, ic, rad, progress, cover, eq, lab = (ns[k] for k in ["e", "ic", "rad", "progress", "cover", "eq", "lab"])
TRACKS = ns["TRACKS"]
ELL = "white-space:nowrap;overflow:hidden;text-overflow:ellipsis"

t = dict(bg="#0F0F11", sf="#18181B", sf2="#241D3D", tx="#FAFAFA", mu="#A1A1AA", ln="#27272A", ac="#7C5CFF", at="#FFFFFF",
         ai="#A994FF", head="Sora", fw=600, r=8, row=52, caps=False, ok="#4ADE80", warn="#FBBF24", bad="#F87171")
TX, MU, LN, SF, SF2, AC, AI, BG = t["tx"], t["mu"], t["ln"], t["sf"], t["sf2"], t["ac"], t["ai"], t["bg"]
NUM = "font-variant-numeric:tabular-nums"

ALBUMS = [(al, ar) for _, ar, al, _ in TRACKS]
ARTISTS = [(ar, n) for (_, ar, _, _), n in zip(TRACKS, [3, 1, 4, 2, 2, 1, 2, 1, 1])]
PLAYLISTS = [("Late night", 14, "58 min"), ("Focus", 32, "2 h 10 min"), ("Piano", 21, "1 h 24 min"), ("Road trip", 40, "2 h 45 min"), ("Favorites", 57, "4 h 02 min")]

# ---------- icons ----------
P = {
    "plus": '<path d="M12 5v14M5 12h14"></path>',
    "shuffle": '<path d="M16 3h5v5"></path><path d="M4 20L21 3"></path><path d="M21 16v5h-5"></path><path d="M15 15l6 6"></path><path d="M4 4l5 5"></path>',
    "repeat": '<path d="M17 1l4 4-4 4"></path><path d="M3 11V9a4 4 0 0 1 4-4h14"></path><path d="M7 23l-4-4 4-4"></path><path d="M21 13v2a4 4 0 0 1-4 4H3"></path>',
    "heart": '<path d="M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1-1.1a5.5 5.5 0 0 0-7.8 7.8L12 21.2l8.8-8.8a5.5 5.5 0 0 0 0-7.8z"></path>',
    "more": '<circle cx="5" cy="12" r="1"></circle><circle cx="12" cy="12" r="1"></circle><circle cx="19" cy="12" r="1"></circle>',
    "drag": '<path d="M8 6h.01M8 12h.01M8 18h.01M16 6h.01M16 12h.01M16 18h.01"></path>',
    "x": '<path d="M18 6L6 18M6 6l12 12"></path>',
    "back": '<path d="M15 18l-6-6 6-6"></path>',
    "down": '<path d="M6 9l6 6 6-6"></path>',
    "chev": '<path d="M9 18l6-6-6-6"></path>',
    "library": '<path d="M4 19V5M9 19V5M14 19l-3-14M19 19l-3-14"></path>',
    "import": '<path d="M12 3v12"></path><path d="M7 10l5 5 5-5"></path><path d="M5 21h14"></path>',
    "download": '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"></path><path d="M7 10l5 5 5-5"></path><path d="M12 15V3"></path>',
    "sync": '<path d="M21 2v6h-6"></path><path d="M3 12a9 9 0 0 1 15-6.7L21 8"></path><path d="M3 22v-6h6"></path><path d="M21 12a9 9 0 0 1-15 6.7L3 16"></path>',
    "settings": '<circle cx="12" cy="12" r="3"></circle><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"></path>',
    "folder": '<path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"></path>',
    "refresh": '<path d="M23 4v6h-6"></path><path d="M20.5 15a9 9 0 1 1-2.1-9.4L23 10"></path>',
    "phone": '<rect x="6" y="2" width="12" height="20" rx="2"></rect><path d="M11 18h2"></path>',
    "laptop": '<rect x="4" y="4" width="16" height="11" rx="1"></rect><path d="M2 19h20"></path>',
    "desktop": '<rect x="2" y="3" width="20" height="14" rx="2"></rect><path d="M8 21h8M12 17v4"></path>',
    "qr": '<rect x="3" y="3" width="7" height="7"></rect><rect x="14" y="3" width="7" height="7"></rect><rect x="3" y="14" width="7" height="7"></rect><path d="M14 14h3v3h-3zM20 14v.01M14 20h.01M17 17h4v4"></path>',
    "check": '<path d="M20 6L9 17l-5-5"></path>',
    "pause2": '<path d="M10 5v14M16 5v14"></path>',
    "edit": '<path d="M12 20h9"></path><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"></path>',
    "link": '<path d="M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7"></path><path d="M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7"></path>',
    "trash": '<path d="M3 6h18"></path><path d="M19 6l-1 14H6L5 6"></path><path d="M10 11v6M14 11v6"></path><path d="M9 6V4h6v2"></path>',
    "queue": '<path d="M3 6h13M3 12h13M3 18h9"></path><path d="M19 15v6M16 18h6"></path>',
    "next2": '<path d="M5 12h14M13 6l6 6-6 6"></path>',
}
def i2(kind, c=None, s=20, sw=2):
    if kind in ("play", "pause", "prev", "next", "search", "note"):
        return ic(kind, c or TX, s)
    return (f'<svg width="{s}" height="{s}" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="{c or TX}" stroke-width="{sw}" '
            f'stroke-linecap="round" stroke-linejoin="round">{P[kind]}</svg>')

# ---------- primitives ----------
def ib(kind, label, size=40, c=None, bg="transparent", href=None, border=False):
    st = (f'width:{size}px;height:{size}px;flex:none;border:{"1px solid " + LN if border else "0"};padding:0;display:flex;align-items:center;'
          f'justify-content:center;cursor:pointer;border-radius:999px;background:{bg};text-decoration:none;box-sizing:border-box')
    inner = i2(kind, c or TX, 20 if size < 56 else 26)
    if href:
        return f'<a href="{href}" aria-label="{label}" style="{st}">{inner}</a>'
    return f'<button aria-label="{label}" style="{st}">{inner}</button>'
def play_btn(size=40, href=None, kind="pause", label="Pause"):
    st = (f'width:{size}px;height:{size}px;flex:none;border:0;padding:0;display:flex;align-items:center;justify-content:center;'
          f'cursor:pointer;border-radius:999px;background:{AC};text-decoration:none')
    inner = ic(kind, "#FFFFFF", int(size * 0.42))
    return f'<a href="{href}" aria-label="{label}" style="{st}">{inner}</a>' if href else f'<button aria-label="{label}" style="{st}">{inner}</button>'
def pill(text, kind=None, primary=True, href=None, h=40, small=False):
    fs = 13 if small else 14
    st = (f'height:{h}px;box-sizing:border-box;padding:0 {14 if small else 18}px;display:inline-flex;align-items:center;gap:8px;flex:none;'
          f'border-radius:999px;font-family:inherit;font-size:{fs}px;font-weight:600;cursor:pointer;text-decoration:none;white-space:nowrap;'
          + (f'background:{AC};color:#FFFFFF;border:0' if primary else f'background:transparent;color:{TX};border:1px solid {LN}'))
    inner = (i2(kind, "#FFFFFF" if primary else TX, 18) if kind else "") + text
    return f'<a href="{href}" style="{st}">{inner}</a>' if href else f'<button style="{st}">{inner}</button>'
def toggle(on=True, label=""):
    return (f'<button role="switch" aria-checked="{"true" if on else "false"}" aria-label="{label}" style="width:44px;height:26px;flex:none;border:0;padding:3px;'
            f'border-radius:999px;cursor:pointer;background:{AC if on else LN};display:flex;justify-content:{"flex-end" if on else "flex-start"}">'
            f'<span style="width:20px;height:20px;border-radius:50%;background:#FFFFFF;display:block"></span></button>')
def field(label, value="", ph="", w="100%"):
    return (f'<label style="display:flex;flex-direction:column;gap:6px;width:{w};font-size:12px;font-weight:600;color:{MU}">{label}'
            f'<input value="{e(value)}" placeholder="{e(ph)}" style="height:40px;box-sizing:border-box;padding:0 12px;border:1px solid {LN};border-radius:8px;'
            f'background:{BG};color:{TX};font:inherit;font-size:14px;font-weight:400;outline:0"></label>')
def searchbox(w="100%", ph="Search title, artist, album"):
    return (f'<label style="display:flex;align-items:center;gap:8px;width:{w};box-sizing:border-box;height:40px;padding:0 12px;border:1px solid {LN};'
            f'border-radius:999px;background:{SF};color:{MU}">{ic("search", MU, 18)}<input aria-label="Search" placeholder="{ph}" style="border:0;outline:0;'
            f'background:transparent;font:inherit;font-size:14px;color:{TX};flex:1;min-width:0"></label>')
def h1(s, size=30):
    return f'<h1 style="margin:0;font-family:\'Sora\';font-size:{size}px;font-weight:600;letter-spacing:-0.02em;line-height:1.1;color:{TX}">{s}</h1>'
def h2(s, size=16):
    return f'<h2 style="margin:0;font-family:\'Sora\';font-size:{size}px;font-weight:600;color:{TX}">{s}</h2>'
def small(s, c=None, size=13):
    return f'<div style="font-size:{size}px;color:{c or MU}">{s}</div>'
def card(inner, pad=20, gap=14, extra=""):
    return f'<div style="background:{SF};border:1px solid {LN};border-radius:14px;padding:{pad}px;display:flex;flex-direction:column;gap:{gap}px;{extra}">{inner}</div>'
def bar(pct, h=4, c=None):
    return (f'<div style="height:{h}px;background:{LN};border-radius:{h}px;flex:1"><div style="width:{pct}%;height:{h}px;background:{c or AC};'
            f'border-radius:{h}px"></div></div>')
def backlink(text, href):
    return (f'<a href="{href}" style="display:inline-flex;align-items:center;gap:4px;text-decoration:none;font-size:14px;font-weight:500;color:{MU}">'
            f'{i2("back", MU, 18)}{text}</a>')
def avatar(size, idx):
    return f'<div style="border-radius:50%;overflow:hidden;width:{size}px;height:{size}px;flex:none">{cover(t, size, 0, idx)}</div>'
def dot(c):
    return f'<span aria-hidden="true" style="width:8px;height:8px;border-radius:50%;background:{c};display:inline-block;flex:none"></span>'

# ---------- links ----------
D = {k: f"UV-D-{k}.dc.html" for k in ["Tracks", "Albums", "Album", "Artists", "Artist", "Playlists", "Playlist", "NowPlaying", "Import", "Downloads", "Sync", "Settings", "EditTrack"]}
M = {k: f"UV-M-{k}.dc.html" for k in ["Tracks", "Albums", "Album", "Artists", "Artist", "Playlists", "Playlist", "NowPlaying", "Queue", "Actions", "Import", "Downloads", "Sync", "Settings", "EditTrack"]}

# ---------- desktop shell ----------
def sidebar(active):
    items = [("Library", "library", D["Tracks"]), ("Import", "import", D["Import"]), ("Downloads", "download", D["Downloads"]),
             ("Sync", "sync", D["Sync"]), ("Settings", "settings", D["Settings"])]
    nav = "".join(f'<a href="{h}" style="text-decoration:none;display:flex;align-items:center;gap:12px;height:40px;padding:0 12px;border-radius:10px;'
                  f'font-size:14px;font-weight:{600 if n == active else 500};color:{AI if n == active else MU};background:{SF2 if n == active else "transparent"}">'
                  f'{i2(k, AI if n == active else MU, 18)}{n}</a>' for n, k, h in items)
    pls = "".join(f'<a href="{D["Playlist"]}" style="text-decoration:none;display:flex;align-items:center;gap:10px;padding:6px 12px;font-size:14px;'
                  f'color:{TX if active != "pl" + p else AI}">{cover(t, 24, 6, i + 2)}{p}</a>' for i, (p, _, _) in enumerate(PLAYLISTS[:4]))
    brand = (f'<div style="display:flex;align-items:center;gap:10px;padding:4px 12px 18px"><div aria-hidden="true" style="width:22px;height:22px;'
             f'border-radius:50%;background:{AC}"></div><div style="font-family:\'Sora\';font-size:19px;font-weight:600;color:{TX}">SnyBy</div></div>')
    return (f'<aside style="width:220px;flex:none;box-sizing:border-box;padding:20px 12px;background:{SF};border-right:1px solid {LN};'
            f'display:flex;flex-direction:column;gap:4px">{brand}<nav aria-label="Main" style="display:flex;flex-direction:column;gap:2px">{nav}</nav>'
            f'<div style="height:20px"></div><div style="display:flex;align-items:center;justify-content:space-between;padding:0 4px 4px 12px">'
            f'{lab(t, "Playlists")}<a href="{D["Playlists"]}" aria-label="All playlists" style="color:{MU};display:flex">{i2("plus", MU, 16)}</a></div>{pls}'
            f'<div style="flex:1"></div><a href="{D["Sync"]}" style="text-decoration:none;display:flex;align-items:center;gap:8px;padding:10px 12px;'
            f'border-radius:10px;border:1px solid {LN};font-size:12px;color:{MU}">{dot(t["ok"])}Synced · 2 devices</a></aside>')
def playerbar():
    ti, ar, _, d = TRACKS[0]
    ctr = (f'<div style="display:flex;align-items:center;gap:10px">{ib("shuffle", "Shuffle", 36, MU)}{ib("prev", "Previous", 40)}'
           f'{play_btn(40)}{ib("next", "Next", 40)}{ib("repeat", "Repeat", 36, AI)}</div>')
    return (f'<div style="height:84px;flex:none;box-sizing:border-box;padding:0 20px;border-top:1px solid {LN};background:{SF};'
            f'display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.4fr) minmax(0,1fr);gap:24px;align-items:center">'
            f'<a href="{D["NowPlaying"]}" style="text-decoration:none;display:flex;align-items:center;gap:12px;min-width:0">{cover(t, 52)}<div style="min-width:0">'
            f'<div style="font-size:14px;font-weight:600;color:{TX};{ELL}">{e(ti)}</div><div style="font-size:13px;color:{MU}">{e(ar)}</div></div></a>'
            f'<div style="display:flex;flex-direction:column;align-items:center;gap:2px">{ctr}<div style="display:flex;align-items:center;gap:10px;width:100%;'
            f'font-size:12px;color:{MU};{NUM}"><span>1:54</span>{bar(38)}<span>{d}</span></div></div>'
            f'<div style="display:flex;justify-content:flex-end;align-items:center;gap:8px">{ib("heart", "Favorite", 36, AI)}'
            f'{ib("queue", "Queue", 36, MU, href=D["NowPlaying"])}<div style="width:110px;display:flex;align-items:center">{bar(70)}</div></div></div>')
def desk(title, active, content, player=True, pad="24px 28px", gap=18):
    body = (f'<div style="flex:1;display:flex;min-height:0">{sidebar(active)}<main style="flex:1;min-width:0;box-sizing:border-box;padding:{pad};'
            f'display:flex;flex-direction:column;gap:{gap}px;overflow:hidden">{content}</main></div>' + (playerbar() if player else ""))
    return title, 1280, 844, (f'<div style="width:1280px;height:844px;box-sizing:border-box;overflow:hidden;background:{BG};display:flex;flex-direction:column;'
                              f'font-family:\'Inter\',system-ui,sans-serif;color:{TX}">{body}</div>')
def libtabs(active, mobile=False):
    names = [("Tracks", "Tracks"), ("Albums", "Albums"), ("Artists", "Artists"), ("Playlists", "Playlists")]
    if mobile:
        return '<nav aria-label="Library sections" style="display:flex;gap:8px">' + "".join(
            f'<a href="{M[k]}" style="text-decoration:none;flex:none;padding:8px 14px;border-radius:999px;font-size:13px;font-weight:600;'
            f'color:{AI if k == active else MU};background:{SF2 if k == active else "transparent"};border:1px solid {SF2 if k == active else LN}">{n}</a>'
            for k, n in names) + '</nav>'
    return f'<nav aria-label="Library sections" style="display:flex;gap:24px;border-bottom:1px solid {LN}">' + "".join(
        f'<a href="{D[k]}" style="text-decoration:none;font-size:14px;font-weight:{600 if k == active else 500};color:{TX if k == active else MU};'
        f'padding:10px 0;border-bottom:2px solid {AC if k == active else "transparent"}">{n}</a>' for k, n in names) + '</nav>'
def libheader(sub=None):
    return (f'<div style="display:flex;align-items:center;justify-content:space-between;gap:16px">{h1("Library", 28)}'
            f'<div style="display:flex;align-items:center;gap:10px">{searchbox("300px")}{pill("Import", "plus", True, D["Import"])}</div></div>')
def tracktable(rows, album=True, handles=False, cover_on=True, start=0):
    cols = ("24px " if handles else "") + "28px minmax(0,2fr) minmax(0,1.3fr) " + ("minmax(0,1.4fr) " if album else "") + "48px 36px"
    hd = ([""] if handles else []) + ["#", "Title", "Artist"] + (["Album"] if album else []) + ["Time", ""]
    head = "".join(f'<div style="{"text-align:right" if h == "Time" else ""}">{h}</div>' for h in hd)
    out = [f'<div style="display:grid;grid-template-columns:{cols};gap:14px;padding:0 12px;height:32px;align-items:center;font-size:12px;'
           f'font-weight:600;color:{MU};border-bottom:1px solid {LN}">{head}</div>']
    for i, (ti, ar, al, d) in enumerate(rows):
        act = i == 0 and start == 0
        cells = ([f'<div style="display:flex">{i2("drag", MU, 18)}</div>'] if handles else []) + [
            f'<div style="color:{MU};{NUM}">{eq(AI) if act else i + 1}</div>',
            f'<div style="display:flex;align-items:center;gap:12px;min-width:0">{cover(t, 36, 8, i + start) if cover_on else ""}'
            f'<div style="font-weight:{600 if act else 500};color:{AI if act else TX};{ELL}">{e(ti)}</div></div>',
            f'<div style="color:{MU};{ELL}">{e(ar)}</div>'] + ([f'<div style="color:{MU};{ELL}">{e(al)}</div>'] if album else []) + [
            f'<div style="color:{MU};text-align:right;{NUM}">{d}</div>',
            f'<div style="display:flex;justify-content:flex-end">{ib("more", "More actions", 32, MU, href=D["EditTrack"]) if i == 1 else ib("more", "More actions", 32, MU)}</div>']
        out.append(f'<div style="display:grid;grid-template-columns:{cols};gap:14px;padding:0 12px;height:52px;align-items:center;font-size:14px;'
                   f'background:{SF2 if act else "transparent"};border-radius:10px">{"".join(cells)}</div>')
    return f'<div role="table" aria-label="Tracks" style="display:flex;flex-direction:column;gap:2px">{"".join(out)}</div>'
def tile(title_, sub, idx, size, href, round_=False):
    cv = avatar(size, idx) if round_ else cover(t, size, 12, idx)
    return (f'<a href="{href}" style="text-decoration:none;width:{size}px;flex:none;display:flex;flex-direction:column;gap:8px">{cv}'
            f'<div style="min-width:0"><div style="font-size:14px;font-weight:600;color:{TX};{ELL}">{e(title_)}</div>'
            f'<div style="font-size:12px;color:{MU};{ELL}">{e(sub)}</div></div></a>')
def grid(items, cols, gap=20):
    return f'<div style="display:grid;grid-template-columns:repeat({cols}, minmax(0, 1fr));gap:{gap}px">{"".join(items)}</div>'
def hero(cv, kind, name, meta, extra_btns=""):
    return (f'<div style="display:flex;align-items:flex-end;gap:28px">{cv}<div style="display:flex;flex-direction:column;gap:10px;min-width:0">'
            f'{lab(t, kind)}{h1(e(name), 44)}{small(meta, MU, 14)}<div style="display:flex;align-items:center;gap:10px;margin-top:6px">'
            f'{pill("Play", "play")}{pill("Shuffle", "shuffle", False)}{extra_btns}{ib("heart", "Favorite", 40, MU, border=True)}{ib("more", "More", 40, MU, border=True)}</div></div></div>')

SUITE = [("Prélude", "Claude Debussy", "Suite bergamasque", "4:40"), ("Menuet", "Claude Debussy", "Suite bergamasque", "4:52"),
         ("Clair de Lune", "Claude Debussy", "Suite bergamasque", "5:02"), ("Passepied", "Claude Debussy", "Suite bergamasque", "3:44")]

def d_screens():
    S = {}
    S["Tracks"] = desk("Library · Tracks", "Library", libheader() + libtabs("Tracks") + tracktable(TRACKS[:9]))
    S["Albums"] = desk("Library · Albums", "Library", libheader() + libtabs("Albums") + grid(
        [tile(al, ar, i, 176, D["Album"]) for i, (al, ar) in enumerate(ALBUMS[:10] + ALBUMS[:1])][:10], 5))
    S["Album"] = desk("Album", "Library", backlink("Albums", D["Albums"]) + hero(cover(t, 220, 16, 0), "Album", "Suite bergamasque",
        "Claude Debussy · 1905 · 4 tracks · 18 min") + tracktable([(a, b, c, d) for a, b, c, d in SUITE], album=False, cover_on=False, start=1))
    rows = "".join(f'<a href="{D["Artist"]}" style="text-decoration:none;display:flex;align-items:center;gap:14px;height:56px;padding:0 12px;border-radius:10px;'
                   f'background:{SF2 if i == 0 else "transparent"}">{avatar(40, i)}<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600;color:{TX}">{e(a)}</div>'
                   f'<div style="font-size:12px;color:{MU}">{n} album{"s" if n > 1 else ""}</div></div>{i2("chev", MU, 18)}</a>' for i, (a, n) in enumerate(ARTISTS))
    S["Artists"] = desk("Library · Artists", "Library", libheader() + libtabs("Artists") + f'<div style="display:flex;flex-direction:column;gap:2px">{rows}</div>')
    S["Artist"] = desk("Artist", "Library", backlink("Artists", D["Artists"]) + hero(avatar(180, 0), "Artist", "Claude Debussy", "3 albums · 12 tracks")
        + f'<div style="display:grid;grid-template-columns:minmax(0,1.2fr) minmax(0,1fr);gap:32px"><div style="display:flex;flex-direction:column;gap:8px">{h2("Popular")}'
        + tracktable([("Clair de Lune",) + TRACKS[0][1:], ("Rêverie", "Claude Debussy", "Rêverie", "4:28"), ("Arabesque No. 1", "Claude Debussy", "Deux arabesques", "4:21"),
                      ("La fille aux cheveux de lin", "Claude Debussy", "Préludes, Book 1", "2:41")], album=False)
        + f'</div><div style="display:flex;flex-direction:column;gap:12px">{h2("Albums")}<div style="display:flex;gap:18px">'
        + tile("Suite bergamasque", "1905", 0, 140, D["Album"]) + tile("Préludes, Book 1", "1910", 3, 140, D["Album"]) + tile("Deux arabesques", "1891", 6, 140, D["Album"])
        + '</div></div></div>')
    S["Playlists"] = desk("Library · Playlists", "Library", libheader() + libtabs("Playlists") + grid(
        [tile(n, f"{c} tracks · {d}", i + 2, 176, D["Playlist"]) for i, (n, c, d) in enumerate(PLAYLISTS)]
        + [f'<a href="#" style="text-decoration:none;display:flex;flex-direction:column;gap:8px"><div style="width:176px;height:176px;box-sizing:border-box;border:1px dashed {LN};'
           f'border-radius:12px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:8px;color:{MU};font-size:14px">{i2("plus", MU, 24)}New playlist</div></a>'], 5))
    S["Playlist"] = desk("Playlist", "plLate night", backlink("Playlists", D["Playlists"]) + hero(cover(t, 200, 16, 2), "Playlist", "Late night",
        f'14 tracks · 58 min · on 3 devices', pill("Rename", "edit", False)) + tracktable(TRACKS[2:8], handles=True, start=2))
    # Now playing (full window)
    ti, ar, al, d = TRACKS[0]
    q = "".join(f'<div style="display:flex;align-items:center;gap:12px;height:56px">{i2("drag", MU, 18)}{cover(t, 40, 10, i + 1)}<div style="flex:1;min-width:0">'
                f'<div style="font-size:14px;font-weight:500;color:{TX};{ELL}">{e(a)}</div><div style="font-size:12px;color:{MU}">{e(b)}</div></div>'
                f'<div style="font-size:13px;color:{MU};{NUM}">{dd}</div>{ib("x", "Remove from queue", 32, MU)}</div>' for i, (a, b, _, dd) in enumerate(TRACKS[1:9]))
    np = (f'<div style="width:1280px;height:844px;box-sizing:border-box;overflow:hidden;background:{BG};display:flex;flex-direction:column;font-family:\'Inter\',system-ui,sans-serif;color:{TX}">'
          f'<header style="display:flex;align-items:center;justify-content:space-between;padding:16px 28px;border-bottom:1px solid {LN}">{backlink("Library", D["Tracks"])}'
          f'<div style="display:flex;align-items:center;gap:8px;font-size:13px;color:{MU}">{dot(t["ok"])}Playing on Desktop PC</div></header>'
          f'<div style="flex:1;display:flex;min-height:0"><main style="flex:1;min-width:0;display:flex;align-items:center;gap:56px;padding:40px 56px">{cover(t, 420, 24)}'
          f'<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:18px">{lab(t, "Now playing")}{h1(e(ti), 52)}'
          f'<div style="font-size:18px;color:{MU}">{e(ar)} · <a href="{D["Album"]}" style="color:{MU}">{e(al)}</a></div>'
          f'<div style="display:flex;flex-direction:column;gap:6px;margin-top:8px">{bar(38, 6)}<div style="display:flex;justify-content:space-between;font-size:13px;color:{MU};{NUM}"><span>1:54</span><span>{d}</span></div></div>'
          f'<div style="display:flex;align-items:center;gap:18px">{ib("shuffle", "Shuffle", 44, MU)}{ib("prev", "Previous", 52)}{play_btn(72)}{ib("next", "Next", 52)}{ib("repeat", "Repeat: all", 44, AI)}</div>'
          f'<div style="display:flex;align-items:center;gap:12px">{ib("heart", "Favorite", 40, AI, border=True)}{pill("EQ: Warm", "settings", False, D["Settings"], 40, True)}'
          f'<div style="display:flex;align-items:center;gap:10px;width:200px;font-size:12px;color:{MU}">Volume{bar(70)}</div></div></div></main>'
          f'<aside aria-label="Queue" style="width:380px;flex:none;box-sizing:border-box;padding:24px;background:{SF};border-left:1px solid {LN};display:flex;flex-direction:column;gap:4px">'
          f'<div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:8px">{h2("Up next")}<button style="border:0;background:transparent;color:{MU};font:inherit;font-size:13px;cursor:pointer">Clear</button></div>{q}</aside></div></div>')
    S["NowPlaying"] = ("Now playing", 1280, 844, np)
    # Import
    roots = [("D:\\Music\\Classical", "1,030 tracks", "Scanned 5 min ago"), ("E:\\Rips\\Piano", "214 tracks", "Scanned yesterday"), ("\\\\NAS\\music\\Jazz", "Unavailable", "Folder not found")]
    rr = "".join(f'<div style="display:flex;align-items:center;gap:14px;padding:12px 0;border-top:1px solid {LN}">{i2("folder", MU, 20)}<div style="flex:1;min-width:0">'
                 f'<div style="font-size:14px;font-weight:500;color:{TX};{ELL}">{e(p)}</div><div style="font-size:12px;color:{t["bad"] if n == "Unavailable" else MU}">{n} · {s}</div></div>'
                 f'{pill("Rescan", "refresh", False, None, 36, True)}{ib("x", "Stop watching this folder", 36, MU)}</div>' for p, n, s in roots)
    fails = "".join(f'<div style="display:flex;justify-content:space-between;gap:12px;font-size:13px;padding:6px 0"><span style="color:{TX};{ELL}">{e(a)}</span><span style="color:{t["bad"]};flex:none">{b}</span></div>'
                    for a, b in [("Satie - 07 - Gnossienne 3.wma", "Unsupported format"), ("bach_bwv1068_air.flac", "File is damaged")])
    imp = (h1("Import", 28) + f'<div style="display:grid;grid-template-columns:repeat(2, minmax(0, 1fr));gap:16px">'
           + card(f'{i2("folder", AI, 24)}{h2("Add a folder")}{small("Files stay where they are. SnyBy watches the folder and picks up changes when you rescan.")}<div>{pill("Choose folder", "plus")}</div>')
           + card(f'{i2("import", AI, 24)}{h2("Copy into library")}{small("Files are copied into Music › SnyBy, so they sync to your other devices even if the original folder moves.")}<div>{pill("Choose folder", "plus", False)}</div>')
           + '</div>' + card(f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("Importing D:\\Music\\Classical")}{small("412 / 1,030", MU)}</div>{bar(40, 6)}'
           f'<div style="display:flex;gap:24px;font-size:13px;color:{MU}"><span><b style="color:{TX}">398</b> imported</span><span><b style="color:{TX}">12</b> duplicates</span><span><b style="color:{TX}">0</b> skipped</span><span><b style="color:{t["bad"]}">2</b> failed</span></div>{fails}', 20, 10)
           + f'<div>{h2("Referenced folders")}<div style="height:8px"></div>{rr}</div>')
    S["Import"] = desk("Import", "Import", imp, gap=16)
    # Downloads
    seg = "".join(f'<button style="height:32px;padding:0 14px;border:0;border-radius:999px;font:inherit;font-size:13px;font-weight:600;cursor:pointer;'
                  f'background:{SF2 if i == 0 else "transparent"};color:{AI if i == 0 else MU}">{s}</button>' for i, s in enumerate(["Auto", "YouTube", "Torrent", "Direct URL"]))
    def dl(name, src, pct, status, c=None, acts=True):
        return (f'<div style="display:flex;align-items:center;gap:16px;padding:12px 0;border-top:1px solid {LN}">{cover(t, 44, 10, len(name) % 9)}<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:6px">'
                f'<div style="display:flex;justify-content:space-between;gap:12px"><span style="font-size:14px;font-weight:500;color:{TX};{ELL}">{e(name)}</span>'
                f'<span style="font-size:12px;color:{c or MU};flex:none;{NUM}">{status}</span></div><div style="display:flex;align-items:center;gap:10px">'
                f'<span style="font-size:12px;color:{MU};width:64px;flex:none">{src}</span>{bar(pct, 4, c)}</div></div>'
                + (f'{ib("pause2", "Pause", 36, MU)}{ib("x", "Cancel", 36, MU)}' if acts else f'{ib("check", "Done", 36, t["ok"])}<a href="{D["Tracks"]}" style="font-size:13px;color:{AI}">Show</a>') + '</div>')
    req = "".join(f'<div style="display:flex;align-items:center;gap:14px;padding:12px 0;border-top:1px solid {LN}">{i2("phone", MU, 20)}<div style="flex:1;min-width:0">'
                  f'<div style="font-size:14px;font-weight:500;color:{TX};{ELL}">{e(a)}</div><div style="font-size:12px;color:{MU}">{b}</div></div>'
                  f'{pill("Download", "download", True, None, 36, True)}{pill("Dismiss", None, False, None, 36, True)}</div>'
                  for a, b in [("youtube.com/watch?v=… · Satie: Gnossiennes (Musopen)", "Sent from iPhone · 8 min ago"), ("archive.org/details/… · Bach: Goldberg Variations", "Sent from iPhone · yesterday")])
    dls = (h1("Downloads", 28) + card(
        f'<div style="display:flex;gap:10px"><label style="flex:1;display:flex;align-items:center;gap:10px;height:44px;box-sizing:border-box;padding:0 14px;border:1px solid {LN};border-radius:999px;background:{BG}">'
        f'{i2("link", MU, 18)}<input aria-label="Link" placeholder="Paste a YouTube link, magnet link or direct URL" style="border:0;outline:0;background:transparent;font:inherit;font-size:14px;color:{TX};flex:1"></label>'
        f'{pill("Download", "download", True, None, 44)}</div><div style="display:flex;justify-content:space-between;align-items:center"><div style="display:flex;gap:4px">{seg}</div>'
        f'<div style="font-size:13px;color:{MU}">Save as <b style="color:{TX}">Opus 160k</b> · Import into library <b style="color:{TX}">On</b></div></div>', 16, 12)
        + f'<div style="display:grid;grid-template-columns:minmax(0,1.3fr) minmax(0,1fr);gap:28px"><div>{h2("Active")}<div style="height:8px"></div>'
        + dl("Musopen — Chopin Nocturnes (FLAC)", "Torrent", 64, "64% · 3.1 MB/s · 2 min") + dl("Debussy: Préludes, Book 1", "YouTube", 22, "22% · converting")
        + dl("Fauré: Requiem (Musopen)", "Direct URL", 100, "Added to library", t["ok"], False)
        + f'</div><div>{h2("Requests from iPhone")}<div style="height:8px"></div>{req}</div></div>'
        + small("Downloads use yt-dlp and aria2. Downloading from YouTube breaks YouTube\'s Terms of Service; you are responsible for respecting copyright.", MU, 12))
    S["Downloads"] = desk("Downloads", "Downloads", dls, gap=18)
    # Sync
    devs = [("phone", "iPhone", "Synced 2 min ago · 1,244 tracks · 18 GB", t["ok"], "Up to date", True), ("laptop", "Laptop", "Last seen yesterday", MU, "Offline", True)]
    dv = "".join(f'<div style="display:flex;align-items:center;gap:14px;padding:14px 0;border-top:1px solid {LN}"><div style="width:44px;height:44px;border-radius:12px;background:{SF2};display:flex;align-items:center;justify-content:center">{i2(k, AI, 22)}</div>'
                 f'<div style="flex:1;min-width:0"><div style="display:flex;align-items:center;gap:8px;font-size:15px;font-weight:600;color:{TX}">{n}<span style="display:inline-flex;align-items:center;gap:6px;font-size:12px;font-weight:500;color:{c}">{dot(c)}{st}</span></div>'
                 f'<div style="font-size:12px;color:{MU};margin-top:2px">{m}</div></div><div style="display:flex;align-items:center;gap:10px;font-size:13px;color:{MU}">Sync music {toggle(on, "Sync music with " + n)}</div>'
                 f'{ib("more", "Device options", 36, MU)}</div>' for k, n, m, c, st, on in devs)
    act = "".join(f'<div style="display:flex;justify-content:space-between;gap:16px;font-size:13px;padding:8px 0;border-top:1px solid {LN}"><span style="color:{TX}">{a}</span><span style="color:{MU};flex:none">{b}</span></div>'
                  for a, b in [("Sent 24 new tracks to iPhone", "2 min ago"), ("Received playlist edits from Laptop", "Yesterday"), ("Deleted 3 tracks on all devices", "Yesterday"), ("Paired with iPhone", "Dec 2")])
    qr = (f'<div aria-label="Pairing QR code" role="img" style="width:180px;height:180px;flex:none;background:#FFFFFF;border-radius:12px;display:flex;align-items:center;justify-content:center">'
          f'{i2("qr", "#0F0F11", 120, 1.5)}</div>')
    syn = (f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Sync", 28)}{pill("Sync now", "sync")}</div>'
           + f'<div style="display:grid;grid-template-columns:minmax(0,1.4fr) minmax(0,1fr);gap:20px">'
           + card(f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("Paired devices")}{small("Same Wi-Fi network, no server", MU, 12)}</div>{dv}', 20, 4)
           + card(f'{h2("Pair a new device")}<div style="display:flex;gap:16px;align-items:center">{qr}{small("On the other device open SnyBy › Sync › Scan QR code. The code is valid for 5 minutes.", MU, 13)}</div>', 20, 14)
           + '</div><div style="display:grid;grid-template-columns:minmax(0,1.4fr) minmax(0,1fr);gap:20px">'
           + card(f'{h2("Recent activity")}{act}', 20, 6)
           + card(f'{h2("This device")}{field("Device name", "Desktop PC")}<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px">Keep a full copy of all music{toggle(True, "Keep a full copy")}</div>'
                  f'<div style="display:flex;flex-direction:column;gap:6px"><div style="display:flex;justify-content:space-between;font-size:12px;color:{MU}"><span>Library 18 GB</span><span>412 GB free</span></div>{bar(8, 6)}</div>', 20, 14)
           + '</div>')
    S["Sync"] = desk("Sync", "Sync", syn, player=False, gap=18)
    # Settings
    bands = [("31", 55), ("62", 62), ("125", 58), ("250", 50), ("500", 46), ("1k", 50), ("2k", 54), ("4k", 60), ("8k", 64), ("16k", 58)]
    eqv = "".join(f'<div style="display:flex;flex-direction:column;align-items:center;gap:8px;flex:1"><div style="width:6px;height:120px;background:{LN};border-radius:6px;position:relative">'
                  f'<div style="position:absolute;bottom:0;left:0;width:6px;height:{v}%;background:{AC};border-radius:6px"></div><div style="position:absolute;left:-5px;bottom:calc({v}% - 8px);width:16px;height:16px;border-radius:50%;background:#FFFFFF"></div></div>'
                  f'<span style="font-size:11px;color:{MU}">{f}</span></div>' for f, v in bands)
    presets = "".join(f'<button style="height:32px;padding:0 14px;border-radius:999px;font:inherit;font-size:13px;font-weight:600;cursor:pointer;border:1px solid {SF2 if p == "Warm" else LN};'
                      f'background:{SF2 if p == "Warm" else "transparent"};color:{AI if p == "Warm" else MU}">{p}</button>' for p in ["Flat", "Warm", "Bass", "Vocal", "Custom"])
    def row(label, right, sub=None):
        return (f'<div style="display:flex;justify-content:space-between;align-items:center;gap:16px;padding:12px 0;border-top:1px solid {LN}"><div>'
                f'<div style="font-size:14px;color:{TX}">{label}</div>{small(sub, MU, 12) if sub else ""}</div>{right}</div>')
    xf = (f'<div style="display:flex;align-items:center;gap:10px;width:220px;font-size:13px;color:{MU};{NUM}">{bar(33, 4)}<span style="color:{TX}">4 s</span></div>')
    st = (h1("Settings", 28) + '<div style="display:grid;grid-template-columns:minmax(0,1.2fr) minmax(0,1fr);gap:20px">'
          + card(f'{h2("Playback")}' + row("Gapless playback", toggle(True, "Gapless playback"), "No silence between tracks of the same album")
                 + row("Crossfade", xf, "Off for albums played in order") + row("Volume normalisation", toggle(False, "Volume normalisation"))
                 + f'<div style="display:flex;justify-content:space-between;align-items:center;padding-top:12px;border-top:1px solid {LN}"><div style="font-size:14px">Equalizer</div>{toggle(True, "Equalizer")}</div>'
                 + f'<div style="display:flex;gap:6px">{presets}</div><div style="display:flex;gap:4px;padding:8px 0">{eqv}</div>', 20, 6)
          + '<div style="display:flex;flex-direction:column;gap:20px">'
          + card(f'{h2("Library")}' + row("Library folder", pill("Change", None, False, None, 36, True), "C:\\Users\\you\\Music\\SnyBy")
                 + row("Look up metadata online", toggle(True, "Look up metadata"), "MusicBrainz, when you edit a track"), 20, 4)
          + card(f'{h2("Logs")}' + row("View logs", ib("chev", "View logs", 32, MU)) + row("Export logs", pill("Export", "download", False, None, 36, True), "Passwords and keys are removed"), 20, 4)
          + card(f'{h2("About")}' + small("SnyBy 0.1.0 · free and open source · no account, no server", MU, 13), 20, 8)
          + '</div></div>')
    S["Settings"] = desk("Settings", "Settings", st, gap=18)
    # Edit track
    form = (f'<div style="display:grid;grid-template-columns:repeat(2, minmax(0, 1fr));gap:14px">{field("Title", "Clair de Lune")}{field("Artist", "Claude Debussy")}'
            f'{field("Album", "Suite bergamasque")}{field("Album artist", "Claude Debussy")}{field("Track number", "3")}{field("Disc number", "1")}{field("Year", "1905")}{field("Genre", "Classical")}</div>')
    def mb(title_, sub, score, best=False):
        return (f'<div style="display:flex;align-items:center;gap:12px;padding:12px;border-radius:12px;border:1px solid {SF2 if best else LN};background:{SF2 if best else "transparent"}">'
                f'{cover(t, 44, 10, 0 if best else 4)}<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600;color:{TX};{ELL}">{e(title_)}</div>'
                f'<div style="font-size:12px;color:{MU};{ELL}">{e(sub)}</div></div><span style="font-size:12px;color:{AI if best else MU};{NUM}">{score}%</span>'
                f'{pill("Apply", None, best, None, 36, True)}</div>')
    ed = (backlink("Library", D["Tracks"]) + f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Edit track", 28)}'
          f'<div style="display:flex;gap:10px">{pill("Cancel", None, False, D["Tracks"])}{pill("Save", "check", True, D["Tracks"])}</div></div>'
          + f'<div style="display:grid;grid-template-columns:minmax(0,1.3fr) minmax(0,1fr);gap:24px;align-items:start">'
          + card(f'<div style="display:flex;gap:16px;align-items:center">{cover(t, 96, 12, 0)}<div>{small("FLAC · 44.1 kHz · 32 MB", MU, 12)}{small("D:\\Music\\Classical\\Debussy\\03 Clair de Lune.flac", MU, 12)}'
                 f'<div style="margin-top:8px">{pill("Change cover", None, False, None, 32, True)}</div></div></div>{form}', 20, 18)
          + card(f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("MusicBrainz matches")}{pill("Search again", "refresh", False, None, 32, True)}</div>'
                 + mb("Clair de Lune", "Suite bergamasque · Claude Debussy · 1905", 98, True) + mb("Clair de lune (arr.)", "Piano Favourites · Various", 81) + mb("Clair de Lune", "Debussy: Piano Works · 1990", 77)
                 + small("Applying fills the empty fields and asks before replacing yours. Changes sync to your other devices.", MU, 12), 20, 10)
          + '</div>')
    S["EditTrack"] = desk("Edit track", "Library", ed, player=False, gap=16)
    return S

# ---------- phone ----------
def bnav(active):
    items = [("Library", "library", M["Tracks"]), ("Downloads", "download", M["Downloads"]), ("Sync", "sync", M["Sync"]), ("Settings", "settings", M["Settings"])]
    return (f'<nav aria-label="Main" style="display:flex;flex:none;border-top:1px solid {LN};padding-bottom:20px;background:{SF}">' + "".join(
        f'<a href="{h}" style="text-decoration:none;flex:1;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:4px;height:60px;font-size:11px;'
        f'font-weight:{700 if n == active else 500};color:{AI if n == active else MU}">{i2(k, AI if n == active else MU, 22)}{n}</a>' for n, k, h in items) + '</nav>')
def mini():
    ti, ar, _, _ = TRACKS[0]
    return (f'<div style="flex:none;margin:8px 12px;padding:8px;display:flex;align-items:center;gap:10px;background:{SF2};border-radius:18px">'
            f'<a href="{M["NowPlaying"]}" style="text-decoration:none;display:flex;align-items:center;gap:10px;flex:1;min-width:0">{cover(t, 44, 10)}<div style="flex:1;min-width:0">'
            f'<div style="font-size:14px;font-weight:600;color:{TX};{ELL}">{e(ti)}</div><div style="font-size:12px;color:{MU}">{e(ar)}</div></div></a>'
            f'{ib("next", "Next", 44)}{play_btn(44)}</div>')
def ph(title, content, active="Library", with_mini=True, nav=True, pad="56px 20px 0", gap=14, overlay=""):
    body = (f'<div style="flex:1;min-height:0;box-sizing:border-box;padding:{pad};display:flex;flex-direction:column;gap:{gap}px;overflow:hidden">{content}</div>'
            + (mini() if with_mini else "") + (bnav(active) if nav else ""))
    return title, 390, 844, (f'<div style="width:390px;height:844px;box-sizing:border-box;overflow:hidden;position:relative;background:{BG};display:flex;flex-direction:column;'
                             f'font-family:\'Inter\',system-ui,sans-serif;color:{TX}">{body}{overlay}</div>')
def mrow(title_, sub, idx, right="", act=False, href=None, round_=False, lead=""):
    cv = avatar(44, idx) if round_ else cover(t, 44, 10, idx)
    tag = "a" if href else "div"
    hr = f' href="{href}"' if href else ""
    return (f'<{tag}{hr} style="text-decoration:none;display:flex;align-items:center;gap:12px;min-height:60px">{lead}{cv}<div style="flex:1;min-width:0">'
            f'<div style="font-size:15px;font-weight:{600 if act else 500};color:{AI if act else TX};{ELL}">{e(title_)}</div>'
            f'<div style="font-size:13px;color:{MU};margin-top:2px;{ELL}">{e(sub)}</div></div>{right}</{tag}>')
def mhead(title_, right=""):
    return f'<div style="display:flex;align-items:center;justify-content:space-between">{h1(title_, 30)}<div style="display:flex;gap:8px">{right}</div></div>'
def mhero(cv, kind, name, meta):
    return (f'<div style="display:flex;flex-direction:column;align-items:center;gap:10px;text-align:center">{cv}{lab(t, kind)}{h1(e(name), 26)}{small(meta, MU, 13)}'
            f'<div style="display:flex;gap:10px;margin-top:4px">{pill("Play", "play")}{pill("Shuffle", "shuffle", False)}{ib("heart", "Favorite", 40, MU, border=True)}</div></div>')
def more(i=None, href=None):
    return ib("more", "More actions", 36, MU, href=href)

def m_screens():
    S = {}
    imp_btn = ib("plus", "Import", 40, TX, SF2, M["Import"])
    S["Tracks"] = ph("Library · Tracks", mhead("Library", imp_btn) + searchbox() + libtabs("Tracks", True) + '<div style="display:flex;flex-direction:column">'
                     + "".join(mrow(a, b, i, f'<span style="font-size:13px;color:{MU};{NUM}">{d}</span>' if i else eq(AI), i == 0) for i, (a, b, _, d) in enumerate(TRACKS[:6]))
                     + mrow(TRACKS[6][0], TRACKS[6][1], 6, more(href=M["Actions"])) + '</div>')
    S["Albums"] = ph("Library · Albums", mhead("Library", imp_btn) + searchbox() + libtabs("Albums", True)
                     + grid([tile(al, ar, i, 165, M["Album"]) for i, (al, ar) in enumerate(ALBUMS[:4])], 2, 16))
    S["Album"] = ph("Album", backlink("Albums", M["Albums"]) + mhero(cover(t, 180, 16, 0), "Album", "Suite bergamasque", "Claude Debussy · 1905 · 18 min")
                    + "".join(f'<div style="display:flex;align-items:center;gap:14px;height:52px;border-bottom:1px solid {LN}"><span style="width:16px;font-size:13px;color:{MU};{NUM}">{i + 1}</span>'
                              f'<span style="flex:1;font-size:15px;font-weight:{600 if i == 2 else 500};color:{AI if i == 2 else TX}">{a}</span><span style="font-size:13px;color:{MU};{NUM}">{d}</span></div>'
                              for i, (a, _, _, d) in enumerate(SUITE)), pad="52px 20px 0", gap=12)
    S["Artists"] = ph("Library · Artists", mhead("Library", imp_btn) + searchbox() + libtabs("Artists", True) + '<div style="display:flex;flex-direction:column">'
                      + "".join(mrow(a, f'{n} album{"s" if n > 1 else ""}', i, i2("chev", MU, 18), href=M["Artist"], round_=True) for i, (a, n) in enumerate(ARTISTS[:7])) + '</div>')
    S["Artist"] = ph("Artist", backlink("Artists", M["Artists"]) + mhero(avatar(140, 0), "Artist", "Claude Debussy", "3 albums · 12 tracks") + h2("Popular")
                     + mrow("Clair de Lune", "Suite bergamasque", 0, more()) + h2("Albums")
                     + f'<div style="display:flex;gap:16px">{tile("Suite bergamasque", "1905", 0, 120, M["Album"])}{tile("Préludes, Book 1", "1910", 3, 120, M["Album"])}</div>', pad="52px 20px 0", gap=12)
    S["Playlists"] = ph("Library · Playlists", mhead("Library", imp_btn) + searchbox() + libtabs("Playlists", True) + '<div style="display:flex;flex-direction:column">'
                        + f'<a href="#" style="text-decoration:none;display:flex;align-items:center;gap:12px;min-height:60px"><div style="width:44px;height:44px;border-radius:10px;border:1px dashed {LN};box-sizing:border-box;display:flex;align-items:center;justify-content:center">{i2("plus", AI, 20)}</div><span style="font-size:15px;font-weight:600;color:{AI}">New playlist</span></a>'
                        + "".join(mrow(n, f"{c} tracks · {d}", i + 2, i2("chev", MU, 18), href=M["Playlist"]) for i, (n, c, d) in enumerate(PLAYLISTS)) + '</div>')
    S["Playlist"] = ph("Playlist", f'<div style="display:flex;justify-content:space-between;align-items:center">{backlink("Playlists", M["Playlists"])}{ib("edit", "Rename playlist", 36, MU)}</div>'
                       + mhero(cover(t, 150, 16, 2), "Playlist", "Late night", "14 tracks · 58 min")
                       + '<div style="display:flex;flex-direction:column">' + "".join(mrow(a, b, i + 2, i2("drag", MU, 20)) for i, (a, b, _, _) in enumerate(TRACKS[2:6])) + '</div>', pad="52px 20px 0", gap=12)
    ti, ar, al, d = TRACKS[0]
    S["NowPlaying"] = ph("Now playing", f'<div style="display:flex;align-items:center;justify-content:space-between">{ib("down", "Close", 40, TX, href=M["Tracks"])}{lab(t, "Now playing")}{ib("more", "More", 40, TX, href=M["Actions"])}</div>'
                         + cover(t, 326, 24) + f'<div style="display:flex;align-items:flex-start;justify-content:space-between;gap:12px"><div style="min-width:0">{h1(e(ti), 26)}{small(e(ar) + " · " + e(al), MU, 15)}</div>{ib("heart", "Favorite", 40, AI)}</div>'
                         + f'<div style="display:flex;flex-direction:column;gap:6px">{bar(38, 5)}<div style="display:flex;justify-content:space-between;font-size:12px;color:{MU};{NUM}"><span>1:54</span><span>{d}</span></div></div>'
                         + f'<div style="display:flex;align-items:center;justify-content:space-between">{ib("shuffle", "Shuffle", 44, MU)}{ib("prev", "Previous", 52)}{play_btn(72)}{ib("next", "Next", 52)}{ib("repeat", "Repeat: all", 44, AI)}</div>'
                         + f'<div style="display:flex;justify-content:space-between;align-items:center">{pill("EQ: Warm", "settings", False, M["Settings"], 36, True)}<a href="{M["Queue"]}" style="display:flex;align-items:center;gap:6px;text-decoration:none;font-size:14px;font-weight:600;color:{AI}">{i2("queue", AI, 18)}Queue</a></div>',
                         with_mini=False, nav=False, pad="52px 32px 32px", gap=20)
    S["Queue"] = ph("Queue", f'<div style="display:flex;align-items:center;justify-content:space-between">{h1("Queue", 30)}{ib("x", "Close", 40, TX, href=M["NowPlaying"])}</div>'
                    + lab(t, "Now playing") + mrow(ti, ar, 0, eq(AI), True) + f'<div style="display:flex;justify-content:space-between;align-items:center">{lab(t, "Up next")}<button style="border:0;background:transparent;color:{MU};font:inherit;font-size:13px;cursor:pointer">Clear</button></div>'
                    + '<div style="display:flex;flex-direction:column">' + "".join(mrow(a, b, i + 1, ib("x", "Remove", 36, MU), lead=i2("drag", MU, 20)) for i, (a, b, _, _) in enumerate(TRACKS[1:8])) + '</div>', with_mini=False, nav=False, gap=12)
    acts = [("next2", "Play next"), ("queue", "Add to queue"), ("plus", "Add to playlist…"), ("heart", "Favorite"), ("edit", "Edit info"), ("trash", "Delete from all devices")]
    sheet = (f'<div style="position:absolute;inset:0;background:rgba(0,0,0,0.6)"></div><div role="dialog" aria-label="Track actions" style="position:absolute;left:0;right:0;bottom:0;background:{SF};border-radius:24px 24px 0 0;'
             f'padding:12px 20px 36px;display:flex;flex-direction:column;gap:4px"><div style="width:40px;height:4px;border-radius:4px;background:{LN};align-self:center;margin-bottom:10px"></div>'
             + mrow(TRACKS[6][0], TRACKS[6][1] + " · " + TRACKS[6][2], 6) + f'<div style="height:1px;background:{LN};margin:6px 0"></div>'
             + "".join(f'<a href="{M["EditTrack"] if n == "Edit info" else "#"}" style="text-decoration:none;display:flex;align-items:center;gap:16px;height:52px;font-size:16px;color:{t["bad"] if k == "trash" else TX}">'
                       f'{i2(k, t["bad"] if k == "trash" else MU, 22)}{n}</a>' for k, n in acts) + '</div>')
    S["Actions"] = ph("Track actions", mhead("Library", imp_btn) + searchbox() + libtabs("Tracks", True) + '<div style="display:flex;flex-direction:column">'
                      + "".join(mrow(a, b, i) for i, (a, b, _, _) in enumerate(TRACKS[:7])) + '</div>', overlay=sheet)
    S["Import"] = ph("Import", backlink("Library", M["Tracks"]) + h1("Import", 30)
                     + card(f'{i2("import", AI, 24)}{h2("From the Files app")}{small("Pick songs from iCloud Drive, On My iPhone or a USB drive. They are copied into SnyBy.")}<div>{pill("Choose files", "plus")}</div>', 18, 10)
                     + card(f'{i2("folder", AI, 24)}{h2("Inbox folder")}{small("Drop files into Files › On My iPhone › SnyBy › Inbox, then scan.")}<div>{pill("Scan inbox", "refresh", False)}</div>', 18, 10)
                     + card(f'<div style="display:flex;justify-content:space-between">{h2("Importing")}{small("14 / 20", MU)}</div>{bar(70, 6)}{small("12 imported · 2 duplicates · 0 failed", MU, 13)}', 18, 10),
                     with_mini=False, pad="52px 20px 20px")
    reqs = [("Satie: Gnossiennes (Musopen)", "Queued · PC is offline", MU, 0), ("Debussy: Préludes, Book 1", "Downloading on PC · 45%", AI, 45),
            ("Fauré: Requiem", "On this iPhone", t["ok"], 100), ("Bach: Goldberg Variations", "Failed · link expired", t["bad"], 0)]
    S["Downloads"] = ph("Downloads", h1("Downloads", 30) + small("Your PC does the downloading. Send it a link, and the music syncs here when it's done.", MU, 14)
                        + f'<label style="display:flex;align-items:center;gap:10px;height:44px;box-sizing:border-box;padding:0 14px;border:1px solid {LN};border-radius:999px;background:{SF}">{i2("link", MU, 18)}'
                        f'<input aria-label="Link" placeholder="Paste a YouTube, magnet or file link" style="border:0;outline:0;background:transparent;font:inherit;font-size:14px;color:{TX};flex:1;min-width:0"></label>'
                        + f'<div>{pill("Send to Desktop PC", "download")}</div>' + h2("Requests")
                        + "".join(f'<div style="display:flex;flex-direction:column;gap:8px;padding:12px 0;border-top:1px solid {LN}"><div style="display:flex;justify-content:space-between;gap:10px">'
                                  f'<span style="font-size:15px;font-weight:500;color:{TX};{ELL}">{e(a)}</span>{ib("x", "Remove request", 32, MU)}</div>'
                                  f'<div style="display:flex;align-items:center;gap:8px;font-size:13px;color:{c}">{dot(c)}{s}</div>' + (bar(p, 4) if 0 < p < 100 else "") + '</div>' for a, s, c, p in reqs),
                        active="Downloads")
    S["Sync"] = ph("Sync", mhead("Sync", ib("sync", "Sync now", 40, TX, SF2))
                   + card(f'<div style="display:flex;align-items:center;gap:12px"><div style="width:44px;height:44px;border-radius:12px;background:{SF2};display:flex;align-items:center;justify-content:center">{i2("desktop", AI, 22)}</div>'
                          f'<div style="flex:1"><div style="font-size:15px;font-weight:600">Desktop PC</div><div style="display:flex;align-items:center;gap:6px;font-size:12px;color:{t["ok"]}">{dot(t["ok"])}Up to date · 2 min ago</div></div></div>'
                          f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px">Sync music{toggle(True, "Sync music with Desktop PC")}</div>', 16, 12)
                   + card(f'<div style="display:flex;align-items:center;gap:12px"><div style="width:44px;height:44px;border-radius:12px;background:{SF2};display:flex;align-items:center;justify-content:center">{i2("laptop", AI, 22)}</div>'
                          f'<div style="flex:1"><div style="font-size:15px;font-weight:600">Laptop</div><div style="display:flex;align-items:center;gap:6px;font-size:12px;color:{MU}">{dot(MU)}Offline · last seen yesterday</div></div></div>', 16, 12)
                   + f'<div>{pill("Scan QR code to pair", "qr")}</div>'
                   + card(f'{h2("On this iPhone")}<div style="display:flex;justify-content:space-between;align-items:center;font-size:14px">Keep all music offline{toggle(True, "Keep all music offline")}</div>'
                          f'<div style="display:flex;flex-direction:column;gap:6px"><div style="display:flex;justify-content:space-between;font-size:12px;color:{MU}"><span>SnyBy 18 GB</span><span>41 GB free</span></div>{bar(30, 6)}</div>', 16, 12),
                   active="Sync")
    def srow(label, right, sub=None):
        return (f'<div style="display:flex;justify-content:space-between;align-items:center;gap:12px;min-height:52px;border-top:1px solid {LN}"><div>'
                f'<div style="font-size:15px;color:{TX}">{label}</div>{small(sub, MU, 12) if sub else ""}</div>{right}</div>')
    eqm = "".join(f'<div style="flex:1;display:flex;flex-direction:column;align-items:center;gap:6px"><div style="width:5px;height:64px;background:{LN};border-radius:5px;position:relative">'
                  f'<div style="position:absolute;bottom:0;width:5px;height:{v}%;background:{AC};border-radius:5px"></div></div><span style="font-size:10px;color:{MU}">{f}</span></div>'
                  for f, v in [("60", 62), ("150", 58), ("400", 48), ("1k", 50), ("2.4k", 56), ("6k", 62), ("15k", 58)])
    S["Settings"] = ph("Settings", h1("Settings", 30) + lab(t, "Playback")
                       + srow("Gapless playback", toggle(True, "Gapless playback")) + srow("Crossfade", f'<span style="font-size:14px;color:{MU}">4 s</span>')
                       + srow("Equalizer", f'<span style="font-size:14px;color:{AI}">Warm</span>') + f'<div style="display:flex;gap:2px">{eqm}</div>'
                       + lab(t, "Device") + srow("Device name", f'<span style="font-size:14px;color:{MU}">iPhone</span>')
                       + srow("Export logs", ib("chev", "Export logs", 32, MU), "Passwords and keys are removed") + srow("About SnyBy", f'<span style="font-size:14px;color:{MU}">0.1.0</span>'),
                       active="Settings", with_mini=False, gap=6)
    S["EditTrack"] = ph("Edit track", f'<div style="display:flex;justify-content:space-between;align-items:center"><a href="{M["Tracks"]}" style="font-size:15px;color:{MU};text-decoration:none">Cancel</a>'
                        f'{h2("Edit info", 17)}<a href="{M["Tracks"]}" style="font-size:15px;font-weight:600;color:{AI};text-decoration:none">Save</a></div>'
                        + f'<div style="display:flex;justify-content:center">{cover(t, 110, 14, 6)}</div>'
                        + field("Title", "Pavane, Op. 50") + field("Artist", "Gabriel Fauré") + field("Album", "Pavane")
                        + f'<div style="display:flex;gap:12px">{field("Track", "1", w="50%")}{field("Year", "", "Year", "50%")}</div>'
                        + card(f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("MusicBrainz", 15)}{small("Best match 96%", AI, 12)}</div>'
                               f'{small("Pavane, Op. 50 · Fauré: Orchestral Works · 1887", TX, 13)}<div>{pill("Apply match", "check", True, None, 36, True)}</div>', 14, 10),
                        with_mini=False, nav=False, pad="52px 20px 20px", gap=12)
    return S

def page(name, title_, w, h, inner):
    return f'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>SnyBy — {title_}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&amp;family=Sora:wght@600&amp;display=swap">
<style>
body{{margin:0;background:{BG}}}
a{{color:{AI}}}a:hover{{color:{TX}}}
input::placeholder{{color:{MU}}}
</style>
</helmet>
{inner}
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

DS, MS = d_screens(), m_screens()
canvas = json.load(open(os.path.join(ROOT, "project", "canvas.json"), encoding="utf-8"))
canvas["pages"] = [{"id": "directions", "name": "Directions"}, {"id": "ultraviolet", "name": "Ultraviolet · all screens"}]
for k in canvas["boards"]:
    canvas["boards"][k].setdefault("page", "directions")
for k in canvas["notes"]:
    canvas["notes"][k].setdefault("page", "directions")
written = []
for i, (k, (tt, w, h, inner)) in enumerate(DS.items()):
    f = D[k]
    open(os.path.join(ROOT, "project", f), "w", encoding="utf-8", newline="\n").write(page(f, "Desktop · " + tt, w, h, inner))
    canvas["boards"][f] = {"x": (i % 4) * (1280 + 80), "y": (i // 4) * (844 + 120), "w": w, "h": h, "title": f"Desktop · {tt}", "page": "ultraviolet", "is_interactive": True}
    written.append(f)
ytop = 4 * (844 + 120) + 300
for i, (k, (tt, w, h, inner)) in enumerate(MS.items()):
    f = M[k]
    open(os.path.join(ROOT, "project", f), "w", encoding="utf-8", newline="\n").write(page(f, "iPhone · " + tt, w, h, inner))
    canvas["boards"][f] = {"x": (i % 8) * (390 + 80), "y": ytop + (i // 8) * (844 + 120), "w": w, "h": h, "title": f"iPhone · {tt}", "page": "ultraviolet", "is_interactive": True}
    written.append(f)
for f in written:
    if f not in canvas["order"]:
        canvas["order"].append(f)
canvas["notes"]["uv-desktop"] = {"x": 0, "y": -300, "kind": "title1", "maxW": 4 * 1280 + 3 * 80, "text": "Desktop (Windows / web) · 13 screens", "page": "ultraviolet"}
canvas["notes"]["uv-phone"] = {"x": 0, "y": ytop - 300, "kind": "title1", "maxW": 8 * 390 + 7 * 80, "text": "iPhone · 15 screens", "page": "ultraviolet"}
canvas["notes"]["uv-help"] = {"x": 4 * 1360 + 40, "y": 0, "w": 520, "fill": "purple", "size": "m", "page": "ultraviolet",
                              "text": "Ultraviolet, every screen\nPress Play on any screen to click through: the menu, tabs, albums, artists, playlists, the player bar and the More buttons all link to their screens.\nM2 = Sync, M3 = Downloads, M4 = equalizer, crossfade and MusicBrainz editing."}
canvas["launch"] = {"view": "canvas", "page": "ultraviolet"}
with open(os.path.join(ROOT, "project", "canvas.json"), "w", encoding="utf-8", newline="\n") as fh:
    json.dump(canvas, fh, indent=1, ensure_ascii=False)
PREV = os.path.join(ROOT, "preview"); os.makedirs(PREV, exist_ok=True)
def plain(title_, inner):
    return (f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>SnyBy — {title_}</title>'
            f'<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&amp;family=Sora:wght@600&amp;display=swap">'
            f'<style>body{{margin:0;background:{BG}}}a{{color:{AI}}}input::placeholder{{color:{MU}}}</style></head><body>{inner.replace('.dc.html"', '.html"')}</body></html>')
links = []
for grp, src, keys in (("Desktop", DS, D), ("iPhone", MS, M)):
    for k, (tt, w, h, inner) in src.items():
        fn = keys[k].replace(".dc.html", ".html")
        open(os.path.join(PREV, fn), "w", encoding="utf-8", newline=chr(10)).write(plain(grp + " · " + tt, inner))
        links.append((grp, tt, fn))
idx = "".join(f'<li><a href="{fn}">{g} · {tt}</a></li>' for g, tt, fn in links)
open(os.path.join(PREV, "index.html"), "w", encoding="utf-8", newline=chr(10)).write(
    f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>SnyBy — Ultraviolet screens</title><style>body{{font-family:system-ui;background:{BG};color:{TX};padding:40px}}a{{color:{AI}}}li{{margin:6px 0}}</style></head>'
    f'<body><h1>SnyBy — Ultraviolet screens</h1><p>Open a screen; links inside each screen move between them.</p><ul>{idx}</ul></body></html>')
for f in written:
    print(f, os.path.getsize(os.path.join(ROOT, "project", f)))
