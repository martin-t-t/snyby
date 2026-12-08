"""Generates the M4 Ultraviolet mockups (sound, tag editor, stats, updates)
in the same inline-style HTML format as the M3 ones, reusing its helpers.

    python tool/design/gen_m4_mockups.py docs/design/ultraviolet
"""
import os, sys

# The M3 generator's helpers (colors, icons, buttons, desktop and iPhone
# frames), without running its page list.
_m3 = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'gen_m3_mockups.py')
with open(_m3, encoding='utf-8') as f:
    _src = f.read()
exec(_src[:_src.index('\nFILES = {')])

ICONS.update({
    'stats': '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"></path>',
    'sliders': '<path d="M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M1 14h6M9 8h6M17 16h6"></path>',
    'image': '<rect x="3" y="3" width="18" height="18" rx="2"></rect><circle cx="9" cy="9" r="2"></circle><path d="M21 15l-5-5L5 21"></path>',
    'info': '<circle cx="12" cy="12" r="9"></circle><path d="M12 11v6M12 7h.01"></path>',
    'down': '<path d="M6 9l6 6 6-6"></path>',
    'pencil': '<path d="M4 20h4L19 9l-4-4L4 16z"></path>',
    'heart': '<path d="M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z"></path>',
    'shuffle': '<path d="M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5"></path>',
    'repeat': '<path d="M17 1l4 4-4 4"></path><path d="M3 11V9a4 4 0 0 1 4-4h14"></path><path d="M7 23l-4-4 4-4"></path><path d="M21 13v2a4 4 0 0 1-4 4H3"></path>',
    'prev': '<path d="M18 6l-8 6 8 6z"></path><path d="M6 6v12"></path>',
})

# Stats joins the desktop sidebar (decision D9).
D_NAV = [('library', 'Library', 'UV-D-Tracks.html'), ('search', 'Search', 'UV-D-Search.html'),
         ('import', 'Import', 'UV-D-Import.html'), ('downloads', 'Downloads', 'UV-D-Downloads.html'),
         ('stats', 'Stats', 'UV-D-Stats.html'), ('sync', 'Sync', 'UV-D-Sync.html'),
         ('settings', 'Settings', 'UV-D-Settings.html')]

BANDS = ['31', '62', '125', '250', '500', '1k', '2k', '4k', '8k', '16k']
BASS_BOOST = [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]


def note(text, ic='info', color=MUTED):
    return (f'<div style="display:flex;gap:8px;align-items:flex-start;font-size:12px;color:{color};line-height:1.45">'
            f'<span style="flex:none;margin-top:1px">{icon(ic, 14, color)}</span><span>{text}</span></div>')


def dropdown(value, label, width=None):
    w = f'width:{width}px;' if width else ''
    return (f'<button aria-label="{label}" style="{w}height:36px;box-sizing:border-box;padding:0 12px 0 14px;display:inline-flex;'
            f'align-items:center;justify-content:space-between;gap:10px;border:1px solid {BORDER};border-radius:10px;background:{BG};'
            f'color:{TEXT};font:inherit;font-size:14px;cursor:pointer">{value}{icon("down", 16)}</button>')


def slider(pct, label, w='100%'):
    return (f'<div role="slider" aria-label="{label}" style="position:relative;height:20px;width:{w};display:flex;align-items:center">'
            f'<div style="flex:1;height:4px;border-radius:4px;background:{BORDER}"><div style="width:{pct}%;height:4px;border-radius:4px;background:{ACC}"></div></div>'
            f'<span style="position:absolute;left:calc({pct}% - 8px);width:16px;height:16px;border-radius:50%;background:#FFFFFF"></span></div>')


def setting_row(label, sub, right, top=True):
    return (f'<div style="display:flex;align-items:center;gap:16px;padding:12px 0;{"border-top:1px solid " + BORDER if top else ""}">'
            f'<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:500">{label}</div>'
            + (f'<div style="font-size:12px;color:{MUTED};margin-top:2px;line-height:1.4">{sub}</div>' if sub else '')
            + f'</div><div style="flex:none;display:flex;align-items:center;gap:10px">{right}</div></div>')


def eq(gains, height=150, compact=False):
    """Ten vertical sliders (±12 dB) with the response curve drawn over them."""
    n = len(gains)
    w = 100 / n
    pts = ' '.join(f'{(i + .5) * w:.1f},{50 - g / 12 * 42:.1f}' for i, g in enumerate(gains))
    curve = (f'<svg viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true" style="position:absolute;inset:0;width:100%;height:100%">'
             f'<line x1="0" y1="50" x2="100" y2="50" stroke="{BORDER}" stroke-width="0.6" vector-effect="non-scaling-stroke"></line>'
             f'<polyline points="{pts}" fill="none" stroke="{ACCT}" stroke-width="2" vector-effect="non-scaling-stroke" '
             f'stroke-linejoin="round" stroke-linecap="round" opacity=".55"></polyline></svg>')
    cols = ''
    for b, g in zip(BANDS, gains):
        top = 50 - g / 12 * 42
        fill_top, fill_h = (top, 50 - top) if g >= 0 else (50, top - 50)
        cols += (f'<div role="slider" aria-label="{b} Hz" aria-valuenow="{g}" style="flex:1;position:relative;height:100%">'
                 f'<div style="position:absolute;left:50%;top:8%;bottom:8%;width:4px;margin-left:-2px;border-radius:4px;background:{BORDER}"></div>'
                 f'<div style="position:absolute;left:50%;top:{fill_top}%;height:{fill_h}%;width:4px;margin-left:-2px;background:{ACC}"></div>'
                 f'<span style="position:absolute;left:50%;top:{top}%;width:{12 if compact else 14}px;height:{12 if compact else 14}px;'
                 f'margin:-{6 if compact else 7}px 0 0 -{6 if compact else 7}px;border-radius:50%;background:#FFFFFF"></span></div>')
    labels = ''.join(f'<div style="flex:1;text-align:center;font-size:{10 if compact else 11}px;color:{MUTED}">{b}</div>' for b in BANDS)
    scale = (f'<div style="width:34px;flex:none;display:flex;flex-direction:column;justify-content:space-between;font-size:10px;color:{MUTED};'
             f'padding:2px 0">{"<span>+12</span><span>0 dB</span><span>−12</span>"}</div>') if not compact else ''
    return (f'<div style="display:flex;flex-direction:column;gap:6px"><div style="display:flex;gap:6px">{scale}'
            f'<div style="flex:1;position:relative;height:{height}px;display:flex">{curve}{cols}</div></div>'
            f'<div style="display:flex;gap:6px">{"<div style=\"width:34px;flex:none\"></div>" if not compact else ""}'
            f'<div style="flex:1;display:flex">{labels}</div></div></div>')


def field(label, value='', ph='', w=None, several=False):
    st = f'width:{w}px;flex:none' if w else 'flex:1;min-width:0'
    placeholder = '(several values)' if several else ph
    return (f'<label style="{st};display:flex;flex-direction:column;gap:6px;font-size:12px;font-weight:500;color:{MUTED}">{label}'
            f'<input value="{value}" placeholder="{placeholder}" style="height:40px;box-sizing:border-box;padding:0 12px;border:1px solid {BORDER};'
            f'border-radius:10px;background:{BG};color:{TEXT};font:inherit;font-size:14px;outline:0;{"font-style:italic;" if several else ""}"></label>')


def mb_match(title, sub, score, best=False):
    return (f'<div style="display:flex;align-items:center;gap:12px;padding:10px 12px;border-radius:10px;'
            f'{"background:" + TINT + ";" if best else "border:1px solid " + BORDER + ";"}">'
            f'<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{title}</div>'
            f'<div style="font-size:12px;color:{MUTED};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{sub}</div></div>'
            f'<div style="font-size:13px;font-weight:600;color:{OK if score >= 90 else MUTED}">{score}%</div>'
            f'{btn("Apply", "primary" if best else "secondary", small=True)}</div>')


# ------------------------------------------------------------------ sound

def sound_card(width=None):
    head = (f'<div style="display:flex;align-items:center;justify-content:space-between">'
            f'<div style="display:flex;align-items:center;gap:10px">{h2("Equalizer")}{switch(True, "Equalizer")}</div>'
            f'<div style="display:flex;gap:8px">{dropdown("Bass boost", "Preset", 170)}{btn("Save as…", "secondary", small=True)}</div></div>')
    body = (head + eq(BASS_BOOST)
            + note('Volume is lowered by 6 dB to make room for the boost, so the sound never distorts. '
                   'Turning the equalizer off keeps your curve.'))
    return card(body, gap=16, extra=f'width:{width}px;box-sizing:border-box' if width else '')


def crossfade_card():
    rows = (setting_row('Crossfade', 'Songs overlap and fade into each other.', switch(True, 'Crossfade'), top=False)
            + f'<div style="display:flex;align-items:center;gap:14px;padding:4px 0 12px">'
              f'<span style="font-size:12px;color:{MUTED};white-space:nowrap">1 s</span>{slider(45, "Crossfade length")}'
              f'<span style="font-size:12px;color:{MUTED};white-space:nowrap">12 s</span><span style="width:40px;text-align:right;font-size:14px;font-weight:600">6 s</span></div>'
            + setting_row('Keep albums gapless', 'Songs in a row from the same album play without a fade: live albums, DJ mixes, classical.',
                          switch(True, 'Keep albums gapless'))
            + note('Skipping or picking a song fades quickly. Repeat one never crossfades. These settings are for this device only.'))
    return card(h2('Crossfade') + rows, gap=6)


def d_settings():
    library = card(
        h2('Library')
        + setting_row('Library folder', 'C:\\Users\\you\\Music\\SnyBy', btn('Change…', 'secondary', small=True), top=False)
        + setting_row('Write library tags into files', 'Updates the files whose tags differ from your library, '
                      'for example after an edit on your iPhone. 14 files differ.', btn('Write 14 files', 'secondary', small=True))
        + setting_row('Also write tags into files in my folders', 'Folders you added with “Add a folder”. Off: only your library changes, '
                      'and other apps see the files as they were.', switch(False, 'Also write tags into files in my folders')),
        gap=2)
    about = card(
        h2('About')
        + setting_row('SnyBy 0.5.0', 'Free and open source · no account, no server', btn('Check now', 'secondary', small=True), top=False)
        + setting_row('Automatic update check', 'Once a day, when SnyBy starts. Asks before installing.', switch(True, 'Automatic update check')),
        gap=2)
    main = (h1('Settings')
            + f'<div style="display:flex;gap:20px;align-items:flex-start">'
              f'<div style="flex:6;display:flex;flex-direction:column;gap:20px;min-width:0">'
              f'<div style="font-size:12px;font-weight:600;color:{MUTED};text-transform:uppercase;letter-spacing:.06em">Sound</div>'
              f'{sound_card()}{crossfade_card()}</div>'
              f'<div style="flex:5;display:flex;flex-direction:column;gap:20px;min-width:0;padding-top:30px">{library}{about}</div></div>')
    return page('Desktop · Settings · Sound (M4)', desktop('settings', main))


def m_sound():
    head = (f'<div style="display:flex;align-items:center;gap:10px"><a href="UV-M-Settings.html" aria-label="Back" style="display:flex">'
            f'{icon("back", 22, ACCT)}</a>{h1("Sound", 30)}</div>')
    eqc = card(f'<div style="display:flex;align-items:center;justify-content:space-between">{h2("Equalizer")}{switch(True, "Equalizer")}</div>'
               + f'<div style="display:flex;gap:8px">{dropdown("Bass boost", "Preset")}{btn("Save as…", "secondary", small=True)}</div>'
               + eq(BASS_BOOST, 130, compact=True)
               + note('Volume is lowered by 6 dB so the boost never distorts.'), gap=14, pad=16)
    xf = card(setting_row('Crossfade', None, switch(True, 'Crossfade'), top=False)
              + f'<div style="display:flex;align-items:center;gap:12px;padding:0 0 10px">{slider(45, "Crossfade length")}'
                f'<span style="font-size:14px;font-weight:600;width:28px;text-align:right">6 s</span></div>'
              + setting_row('Keep albums gapless', 'No fade between songs in a row from the same album.', switch(True, 'Keep albums gapless')),
              gap=4, pad=16)
    tail = note('For this iPhone only: headphones and speakers need different settings.')
    return page('iPhone · Settings · Sound (M4)', mobile('settings', head + eqc + xf + tail))


def m_eq_sheet():
    """Now Playing with the EQ sheet open (the EQ button, decision D3)."""
    behind = (f'<div style="display:flex;justify-content:center;padding-top:8px">{cover(0, 300, 20)}</div>'
              f'<div><div style="font-family:\'Sora\';font-size:24px;font-weight:600">Clair de Lune</div>'
              f'<div style="font-size:14px;color:{MUTED}">Claude Debussy · Suite bergamasque</div></div>')
    content = (f'<div style="position:absolute;inset:0;padding:56px 20px;display:flex;flex-direction:column;gap:18px;opacity:.35">{behind}</div>')
    presets = ''.join(chip(p, p == 'Late night') for p in ['Flat', 'Bass boost', 'Vocal', 'Late night', 'Rock', 'Jazz'])
    sheet = (f'<div role="dialog" aria-label="Equalizer" style="position:absolute;left:0;right:0;bottom:0;background:{SURF};border-top:1px solid {BORDER};'
             f'border-radius:22px 22px 0 0;padding:10px 20px 34px;display:flex;flex-direction:column;gap:14px">'
             f'<div style="width:40px;height:4px;border-radius:4px;background:{BORDER};margin:0 auto 4px"></div>'
             f'<div style="display:flex;align-items:center;justify-content:space-between">{h2("Equalizer")}{switch(True, "Equalizer")}</div>'
             f'<div style="display:flex;gap:8px;flex-wrap:wrap">{presets}</div>'
             f'{eq([-3, -2, -1, 0, 0, 0, 0, -1, -2, -3], 120, compact=True)}'
             f'<div style="display:flex;justify-content:space-between;align-items:center;font-size:13px;color:{MUTED}">'
             f'Crossfade 6 s · albums gapless<a href="UV-M-Sound.html" style="font-size:13px">Sound settings</a></div></div>')
    np = (f'<div style="width:390px;height:844px;box-sizing:border-box;overflow:hidden;position:relative;background:{BG};'
          f'font-family:\'Inter\',system-ui,sans-serif;color:{TEXT}">'
          f'<div style="position:absolute;top:56px;left:20px;right:20px;display:flex;justify-content:space-between;align-items:center;opacity:.35">'
          f'{icon("down", 24, TEXT)}<span style="font-size:12px;font-weight:600;letter-spacing:.1em;color:{MUTED}">NOW PLAYING</span>'
          f'{icon("sliders", 22, TEXT)}</div>{content}<div style="position:absolute;inset:0;background:rgba(0,0,0,.35)"></div>{sheet}</div>')
    return page('iPhone · Now playing · Equalizer (M4)', np)


# ------------------------------------------------------------------ tag editor

def d_edit_track():
    back = f'<a href="UV-D-Tracks.html" style="display:flex;align-items:center;gap:4px;font-size:13px;text-decoration:none">{icon("back", 16, ACCT)}Library</a>'
    head = (f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Edit tags")}'
            f'<div style="display:flex;gap:10px">{btn("Cancel", "secondary")}{btn("Save", "primary")}</div></div>')
    art = (f'<div style="width:220px;flex:none;display:flex;flex-direction:column;gap:10px">{cover(0, 220, 14)}'
           f'<div style="display:flex;gap:8px">{btn("Change cover…", "secondary", "image", small=True)}</div>'
           f'<div style="font-size:12px;color:{MUTED};line-height:1.5">FLAC · 44.1 kHz · 32 MB<br>'
           f'<span style="word-break:break-all">C:\\Users\\you\\Music\\SnyBy\\objects\\3f\\3fa2….flac</span></div></div>')
    fields = (f'<div style="display:flex;flex-direction:column;gap:14px;flex:1;min-width:0">'
              f'<div style="display:flex;gap:12px">{field("Title", "Clair de Lune")}</div>'
              f'<div style="display:flex;gap:12px">{field("Artist", "Claude Debussy")}{field("Album artist", "Claude Debussy")}</div>'
              f'<div style="display:flex;gap:12px">{field("Album", "Suite bergamasque")}</div>'
              f'<div style="display:flex;gap:12px">{field("Track", "3", w=90)}{field("Disc", "1", w=90)}{field("Year", "", "Year", w=110)}{field("Genre", "Classical")}</div>'
              + note('Saved in your library and synced to your other devices. On this PC the tags and cover are also written into the file; '
                     'the song keeps its playlists, favorite and play count.', 'check', MUTED)
              + '{MB}</div>')
    mb = card(f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("Find on MusicBrainz")}'
              f'{btn("Search again", "secondary", "search", small=True)}</div>'
              + mb_match('Clair de Lune', 'Suite bergamasque · Claude Debussy · 1905 · 5:02', 98, True)
              + mb_match('Clair de lune (arr.)', 'Piano Favourites · Various artists · 2003 · 4:58', 81)
              + mb_match('Clair de Lune', 'Debussy: Piano Works · Walter Gieseking · 1990 · 5:10', 77)
              + note('Apply fills the empty fields (here: Year) and asks before replacing yours. It can also take the cover from the Cover Art Archive.'),
              gap=10, extra='margin-top:6px')
    main = back + head + f'<div style="display:flex;gap:24px;align-items:flex-start">{art}{fields.replace("{MB}", mb)}</div>'
    return page('Desktop · Edit tags (M4)', desktop('library', main))


def m_edit_track():
    head = (f'<div style="display:flex;justify-content:space-between;align-items:center">'
            f'<a href="UV-M-Tracks.html" style="font-size:15px;color:{MUTED};text-decoration:none">Cancel</a>'
            f'<div style="font-size:16px;font-weight:600">Edit tags</div>'
            f'<a href="UV-M-Tracks.html" style="font-size:15px;font-weight:600;text-decoration:none">Save</a></div>')
    top = (f'<div style="display:flex;gap:14px;align-items:center">{cover(2, 72, 12)}'
           f'<div style="font-size:12px;color:{MUTED};line-height:1.45">Change the cover on your PC: it is stored in the music file.</div></div>')
    row = lambda x: f'<div style="display:flex;gap:10px">{x}</div>'
    fields = (row(field('Title', 'Pavane, Op. 50')) + row(field('Artist', 'Gabriel Fauré')) + row(field('Album', 'Pavane'))
              + f'<div style="display:flex;gap:10px">{field("Track", "1", w=80)}{field("Disc", "", "Disc", w=80)}{field("Year", "", "Year")}</div>')
    mb = (f'<div style="font-size:13px;font-weight:600;color:{MUTED}">Find on MusicBrainz</div>'
          + mb_match('Pavane, Op. 50', 'Fauré: Orchestral Works · 1887 · 6:21', 96, True))
    tail = note('Your library changes on every device. The file keeps its old tags until your PC writes them: '
                'Settings › Library › Write library tags into files.')
    return page('iPhone · Edit tags (M4)', f'<div style="width:390px;height:844px;box-sizing:border-box;overflow:hidden;background:{BG};'
                f'font-family:\'Inter\',system-ui,sans-serif;color:{TEXT};padding:56px 20px 34px;display:flex;flex-direction:column;gap:14px">'
                f'{head}{top}{fields}{mb}{tail}</div>')


def d_edit_tracks():
    """Several songs selected on the album page, then Edit tags (decision D5)."""
    rows = [('One More Time', '5:20'), ('Aerodynamic', '3:27'), ('Digital Love', '4:58'), ('Harder, Better, Faster, Stronger', '3:44'),
            ('Crescendolls', '3:31'), ('Nightvision', '1:44'), ('Superheroes', '3:57'), ('High Life', '3:21')]
    lst = ''
    for k, (t, d) in enumerate(rows):
        lst += (f'<div style="display:flex;align-items:center;gap:12px;padding:9px 8px;border-radius:8px;background:{TINT if k < 6 else "transparent"};'
                f'margin-top:2px"><span style="width:18px;height:18px;flex:none;border-radius:5px;display:flex;align-items:center;justify-content:center;'
                f'{"background:" + ACC if k < 6 else "border:1px solid " + MUTED}">{icon("check", 12, "#FFFFFF", 3) if k < 6 else ""}</span>'
                f'<span style="width:20px;text-align:right;font-size:13px;color:{MUTED}">{k + 1}</span>'
                f'<span style="flex:1;font-size:14px">{t}</span><span style="font-size:12px;color:{MUTED}">{d}</span></div>')
    bar_ = (f'<div style="display:flex;align-items:center;gap:10px;padding:8px 8px 8px 16px;background:{SURF};border:1px solid {BORDER};border-radius:999px">'
            f'<span style="font-size:14px;font-weight:600;flex:1">6 selected</span>{btn("Edit tags", "primary", "pencil", small=True)}'
            f'{btn("Add to playlist", "secondary", "plus", small=True)}{ibtn("close", "Clear selection")}</div>')
    left = (f'<div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:12px;opacity:.45">'
            f'<div style="display:flex;gap:18px;align-items:flex-end">{cover(1, 120, 12)}<div>{h1("Discovery", 32)}'
            f'<div style="font-size:13px;color:{MUTED};margin-top:6px">Daft Punk · 2001 · 14 songs</div></div></div>{bar_}<div>{lst}</div></div>')
    dialog = card(
        f'<div style="display:flex;justify-content:space-between;align-items:center">{h2("Edit 6 songs")}{ibtn("close", "Close")}</div>'
        + f'<div style="display:flex;gap:12px">{field("Album", "Discovery")}{field("Album artist", "Daft Punk")}</div>'
        + f'<div style="display:flex;gap:12px">{field("Artist", several=True)}</div>'
        + f'<div style="display:flex;gap:12px">{field("Year", several=True, w=150)}{field("Disc", "1", w=90)}{field("Genre", "Electronic")}</div>'
        + note('Fields showing “several values” stay as they are unless you type in them. Titles and track numbers are edited one song at a time.')
        + f'<div style="display:flex;justify-content:flex-end;gap:10px">{btn("Cancel", "secondary")}{btn("Save 6 songs", "primary")}</div>',
        gap=16, extra='width:470px;flex:none;box-sizing:border-box;box-shadow:0 20px 50px rgba(0,0,0,.55)')
    main = f'<div style="display:flex;gap:24px;align-items:flex-start;height:100%">{left}<div style="padding-top:60px">{dialog}</div></div>'
    return page('Desktop · Edit several songs (M4)', desktop('library', main))


# ------------------------------------------------------------------ stats

def tile(label, value, sub):
    return card(f'<div style="font-size:12px;font-weight:600;color:{MUTED}">{label}</div>'
                f'<div style="font-family:\'Sora\';font-size:30px;font-weight:600;letter-spacing:-.02em">{value}</div>'
                f'<div style="font-size:12px;color:{MUTED}">{sub}</div>', gap=4, pad=16, extra='flex:1;min-width:0')


def rank_row(n, i, title, sub, count, circle=False, top=True, cover_size=40):
    return (f'<div style="display:flex;align-items:center;gap:12px;padding:7px 0;{"border-top:1px solid " + BORDER if top else ""}">'
            f'<span style="width:18px;flex:none;text-align:right;font-size:13px;font-weight:600;color:{ACCT if n == 1 else MUTED}">{n}</span>'
            f'{cover(i, cover_size, 8, circle)}<div style="flex:1;min-width:0"><div style="font-size:14px;font-weight:600;white-space:nowrap;'
            f'overflow:hidden;text-overflow:ellipsis">{title}</div><div style="font-size:12px;color:{MUTED};white-space:nowrap;overflow:hidden;'
            f'text-overflow:ellipsis">{sub}</div></div><span style="flex:none;font-size:12px;color:{MUTED}">{count}</span></div>')


TOP_SONGS = [('Midnight City', 'M83', '14 plays'), ('Get Lucky', 'Daft Punk, Pharrell Williams', '11 plays'),
             ('Teardrop', 'Massive Attack', '9 plays'), ('Clair de Lune', 'Claude Debussy', '8 plays'), ('Digital Love', 'Daft Punk', '7 plays')]
TOP_ARTISTS = [('Daft Punk', '1 h 52 min'), ('M83', '58 min'), ('Massive Attack', '41 min'), ('Claude Debussy', '33 min')]
TOP_ALBUMS = [('Discovery', 'Daft Punk', 31), ('Hurry Up, We’re Dreaming', 'M83', 22), ('Mezzanine', 'Massive Attack', 15),
              ('Random Access Memories', 'Daft Punk', 12)]
RECENT = [('Midnight City', 'M83', 'iPhone · 18 min ago'), ('Digital Love', 'Daft Punk', 'iPhone · 24 min ago'),
          ('Teardrop', 'Massive Attack', 'This PC · yesterday 22:41'), ('Clair de Lune', 'Claude Debussy', 'This PC · yesterday 22:36'),
          ('Get Lucky', 'Daft Punk, Pharrell Williams', 'This PC · yesterday 22:30')]
FOOT = 'Weeks start on Monday. Periods count plays since SnyBy 0.5.0; All time also includes the play counts from before.'


def d_stats():
    head = f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Stats")}<div style="width:420px">' \
           f'{segmented(["This week", "This month", "This year", "All time"], "This week")}</div></div>'
    tiles = (f'<div style="display:flex;gap:16px">{tile("Listening time", "6 h 42 min", "↑ 1 h 10 min on last week")}'
             f'{tile("Plays", "128", "on 2 devices")}{tile("Songs", "74", "12 new to you")}{tile("Artists", "31", "")}</div>')
    songs = card(h2('Top songs') + ''.join(rank_row(k + 1, k, t, s, c, top=k > 0) for k, (t, s, c) in enumerate(TOP_SONGS[:4])),
                 gap=6, pad=16, extra='flex:1;min-width:0')
    artists = card(h2('Top artists') + ''.join(rank_row(k + 1, k + 3, t, '', c, circle=True, top=k > 0) for k, (t, c) in enumerate(TOP_ARTISTS)),
                   gap=6, pad=16, extra='flex:1;min-width:0')
    recent = card(f'<div style="display:flex;justify-content:space-between">{h2("Recently played")}</div>'
                  + ''.join(rank_row('', k + 2, t, f'{a} · {w}', '', top=k > 0, cover_size=36).replace(
                      f'<span style="width:18px;flex:none;text-align:right;font-size:13px;font-weight:600;color:{MUTED}"></span>', '')
                      for k, (t, a, w) in enumerate(RECENT[:3])),
                  gap=4, pad=16, extra='flex:1;min-width:0')
    albums = ''.join(
        f'<div style="width:104px;flex:none;display:flex;flex-direction:column;gap:6px">{cover(k + 1, 104, 12)}'
        f'<div style="font-size:13px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{t}</div>'
        f'<div style="font-size:12px;color:{MUTED};white-space:nowrap;overflow:hidden;text-overflow:ellipsis">{a} · {n} plays</div></div>'
        for k, (t, a, n) in enumerate(TOP_ALBUMS))
    albums = card(h2('Top albums') + f'<div style="display:flex;gap:14px;overflow:hidden">{albums}</div>', gap=12, pad=16,
                  extra='flex:1;min-width:0;overflow:hidden')
    main = (head + tiles + f'<div style="display:flex;gap:16px">{songs}{artists}</div>'
            + f'<div style="display:flex;gap:16px">{albums}{recent}</div>'
            + f'<div style="font-size:11px;color:{MUTED}">{FOOT}</div>')
    return page('Desktop · Stats (M4)', desktop('stats', main))


def m_stats():
    head = (f'<div style="display:flex;align-items:center;gap:10px"><a href="UV-M-Tracks.html" aria-label="Back to Library" style="display:flex">'
            f'{icon("back", 22, ACCT)}</a>{h1("Stats", 30)}</div>')
    seg = segmented(['Week', 'Month', 'Year', 'All time'], 'Week')
    tiles = f'<div style="display:flex;gap:10px">{tile("Listening time", "6 h 42", "this week")}{tile("Plays", "128", "2 devices")}</div>'
    songs = (f'<div style="font-size:13px;font-weight:600;color:{MUTED}">Top songs</div>'
             + ''.join(rank_row(k + 1, k, t, s, c.replace(' plays', ''), top=k > 0, cover_size=36) for k, (t, s, c) in enumerate(TOP_SONGS[:3])))
    artists = ''.join(f'<div style="width:72px;flex:none;display:flex;flex-direction:column;align-items:center;gap:6px">{cover(k + 3, 56, 0, True)}'
                      f'<div style="font-size:12px;font-weight:600;text-align:center;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;width:72px">{t}</div></div>'
                      for k, (t, _) in enumerate(TOP_ARTISTS))
    artists = f'<div style="font-size:13px;font-weight:600;color:{MUTED}">Top artists</div><div style="display:flex;gap:12px">{artists}</div>'
    recent = (f'<div style="font-size:13px;font-weight:600;color:{MUTED}">Recently played</div>'
              + ''.join(m_row(k + 2, t, w, '', top=k > 0) for k, (t, a, w) in enumerate(RECENT[:1])))
    return page('iPhone · Stats (M4)', mobile('library', head + seg + tiles + songs + artists + recent))


def m_library_stats_button():
    """The iPhone Library tab with its Stats button (decision D9)."""
    head = (f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Library", 34)}'
            f'<div style="display:flex;gap:8px"><a href="UV-M-Stats.html" aria-label="Stats" style="width:40px;height:40px;border-radius:999px;'
            f'border:1px solid {BORDER};display:flex;align-items:center;justify-content:center">{icon("stats", 20, TEXT)}</a>'
            f'<span style="width:40px;height:40px;border-radius:999px;border:1px solid {BORDER};display:flex;align-items:center;'
            f'justify-content:center">{icon("plus", 20, TEXT)}</span></div></div>')
    chips = f'<div style="display:flex;gap:8px">{chip("Tracks", True)}{chip("Albums")}{chip("Artists")}{chip("Playlists")}</div>'
    rows = ''.join(m_row(k, t, s, '', top=k > 0) for k, (t, s, _) in enumerate(
        TOP_SONGS + [('One More Time', 'Daft Punk', ''), ('Wait', 'M83', '')]))
    return page('iPhone · Library with Stats (M4)', mobile('library', head + chips + rows))


# ------------------------------------------------------------------ updates

def d_update():
    banner = (f'<div role="status" style="display:flex;align-items:center;gap:14px;padding:12px 12px 12px 16px;background:{TINT};'
              f'border:1px solid {ACC};border-radius:14px">{icon("downloads", 20, ACCT)}'
              f'<div style="flex:1"><div style="font-size:14px;font-weight:600">SnyBy 0.5.1 is available</div>'
              f'<div style="font-size:12px;color:{MUTED}">You have 0.5.0. Installing takes a few seconds, then SnyBy restarts with your queue as it was.</div></div>'
              f'<a href="#" style="font-size:13px">What’s new</a>{btn("Install", "primary", small=True)}{ibtn("close", "Not now")}</div>')
    head = f'<div style="display:flex;justify-content:space-between;align-items:center">{h1("Library")}{btn("Import", "secondary", "import", small=True)}</div>'
    chips = f'<div style="display:flex;gap:8px">{chip("Tracks", True)}{chip("Albums")}{chip("Artists")}{chip("Playlists")}</div>'
    rows = ''.join(song_row(k, t, s, d, '', top=k > 0) for k, (t, s, d) in enumerate([
        ('Clair de Lune', 'Claude Debussy · Suite bergamasque', '5:02'), ('Digital Love', 'Daft Punk · Discovery', '4:58'),
        ('Get Lucky', 'Daft Punk, Pharrell Williams · Random Access Memories', '6:09'), ('Midnight City', 'M83 · Hurry Up, We’re Dreaming', '4:03'),
        ('One More Time', 'Daft Punk · Discovery', '5:20'), ('Teardrop', 'Massive Attack · Mezzanine', '5:29')]))
    installing = card(
        f'<div style="display:flex;align-items:center;justify-content:space-between">{h2("Installing SnyBy 0.5.1")}'
        f'<span style="font-size:12px;color:{MUTED}">12.4 of 18.0 MB</span></div>{bar(69)}'
        + note('Checked against the release’s SHA-256 sums before it runs. If anything fails, the download is deleted and SnyBy says so.', 'check'),
        gap=12, pad=16, extra='position:absolute;right:28px;bottom:24px;width:420px;box-sizing:border-box;box-shadow:0 16px 40px rgba(0,0,0,.5)')
    main = banner + head + chips + card(rows, gap=0, pad=16) + installing
    return page('Desktop · Update available (M4)', desktop('library', main))


FILES = {
    'UV-D-Sound.html': d_settings, 'UV-M-Sound.html': m_sound, 'UV-M-EQSheet.html': m_eq_sheet,
    'UV-D-EditTrack.html': d_edit_track, 'UV-M-EditTrack.html': m_edit_track, 'UV-D-EditTracks.html': d_edit_tracks,
    'UV-D-Stats.html': d_stats, 'UV-M-Stats.html': m_stats, 'UV-M-LibraryStats.html': m_library_stats_button,
    'UV-D-Update.html': d_update,
}

TITLES = {
    'UV-D-Sound.html': 'Desktop · Settings · Sound, library tags, updates (M4)',
    'UV-D-EditTrack.html': 'Desktop · Edit tags (M4)', 'UV-D-EditTracks.html': 'Desktop · Edit several songs (M4)',
    'UV-D-Stats.html': 'Desktop · Stats (M4)', 'UV-D-Update.html': 'Desktop · Update available (M4)',
    'UV-M-Sound.html': 'iPhone · Settings · Sound (M4)', 'UV-M-EQSheet.html': 'iPhone · Now playing · Equalizer (M4)',
    'UV-M-EditTrack.html': 'iPhone · Edit tags (M4)', 'UV-M-Stats.html': 'iPhone · Stats (M4)',
    'UV-M-LibraryStats.html': 'iPhone · Library with Stats button (M4)',
}

if __name__ == '__main__':
    for name, fn in FILES.items():
        with open(os.path.join(OUT, name), 'w', encoding='utf-8', newline='\n') as f:
            f.write(fn())
        print('wrote', name)
    # Index: the M4 screens get their own section; earlier Edit track entries
    # now point at the M4 versions.
    idx = os.path.join(OUT, 'index.html')
    with open(idx, encoding='utf-8') as f:
        s = f.read()
    s = s.replace('<li><a href="UV-D-EditTrack.html">Desktop · Edit track</a></li>', '')
    s = s.replace('<li><a href="UV-M-EditTrack.html">iPhone · Edit track</a></li>', '')
    start = s.find('<h2>M4</h2>')
    if start >= 0:
        s = s[:start] + s[s.index('</ul>', start) + 5:]
    items = ''.join(f'<li><a href="{n}">{t}</a></li>' for n, t in TITLES.items())
    s = s.replace('</body>', f'<h2>M4</h2><ul>{items}</ul></body>')
    with open(idx, 'w', encoding='utf-8', newline='\n') as f:
        f.write(s)
    print('updated index.html')
