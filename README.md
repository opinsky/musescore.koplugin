<p align="center">
  <img src="docs/logo.svg" alt="musescore.koplugin logo: an e-reader showing a lead sheet" width="160">
</p>

<h1 align="center">musescore.koplugin</h1>

<p align="center"><b>MuseScore reader for <a href="https://github.com/koreader/koreader">KOReader</a></b></p>

<p align="center">
  <a href="https://github.com/opinsky/musescore.koplugin/releases/latest"><img src="https://img.shields.io/github/v/release/opinsky/musescore.koplugin?label=release&color=b5523b" alt="Latest release"></a>
  <a href="https://github.com/opinsky/musescore.koplugin/releases"><img src="https://img.shields.io/github/downloads/opinsky/musescore.koplugin/total?color=2b2d31" alt="Downloads"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-blue" alt="License: AGPL-3.0"></a>
  <img src="https://img.shields.io/badge/KOReader-plugin-2b2d31" alt="KOReader plugin">
  <img src="https://img.shields.io/badge/tested%20on-Kindle%20Scribe-555" alt="Tested on Kindle Scribe">
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#settings-panel-at-the-bottom">Settings</a> ·
  <a href="#desktop-tools-need-luajit-previews-need-python-with-pillow">Desktop tools</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="https://github.com/opinsky/musescore.koplugin/issues">Report a problem</a>
</p>

A KOReader plugin that opens MuseScore files (`.mscz`, `.mscx`) and engraves them for the e-reader screen. Built for single-instrument lead sheets with chord symbols (choro and similar), tested on a Kindle Scribe.

## Features

- **Opens `.mscz` / `.mscx` directly**: no PDF export; the score is laid out for your screen and orientation.
- **Fits the page**: the whole piece on one page, on two pages, or one section per page, with lines balanced and spread to fill the screen.
- **Transposition for your instrument**: concert, B♭ or E♭, plus a change of concert key, spelled without double sharps or flats.
- **Chord symbols in concert pitch** if you like, for playing with guitar, cavaquinho or piano.
- **Clef and octave changes**: treble, bass, alto, tenor, soprano; notes moved up to two octaves either way.
- **Navigation by section**: rehearsal marks (A, B, C…) are the table of contents; repeats, voltas, D.S./D.C. and codas are drawn, and the form (`A A B B A C C A`) is worked out.
- **Fast**: each layout is cached, so reopening a score or switching back to a view is instant.

<p align="center">
  <img src="docs/escorregando-portrait.png" width="45%" alt="Escorregando (Ernesto Nazareth) for B♭ clarinet in portrait, with the settings panel open on the Transposition tab">
  <img src="docs/escorregando-landscape.png" width="52%" alt="The same score in landscape">
</p>

*Escorregando* (Ernesto Nazareth, public domain) for B♭ instruments, fitted on one page of a Kindle Scribe in portrait and landscape: chord symbols, sections (A, B, ponte, C), repeats, voltas, D.S. al Coda and the coda after a gap, as laid out by the plugin. In portrait the settings panel is open on the Transposition tab: instrument, concert key (the original marked •) and chord symbols.

## Install

### From a plugin store (AppStore or Storefront)

If you have [AppStore](https://github.com/omer-faruq/appstore.koplugin) or [Storefront](https://github.com/ultimatejimmy/storefront.koplugin) installed in KOReader (see their READMEs for setup):

1. Open the store and go to its plugin list.
2. Search for **mscz** or **MuseScore** and pick *musescore.koplugin* (MuseScore reader).
3. Choose **Install**, then restart KOReader.

Updates show up in the store when a new release is published here.

### From a release

Download `musescore.koplugin.zip` from the [latest release](https://github.com/opinsky/musescore.koplugin/releases/latest), unzip it, and copy the `musescore.koplugin` folder into `koreader/plugins/` on the device. Put your scores anywhere on the device, then restart KOReader.

### Over SSH (for development)

With KOReader's SSH server enabled on the device and an SSH key installed, copy the settings file and fill in your device's address and your scores folder:

```sh
cp tools/deploy.conf.example tools/deploy.conf   # not tracked by git
tools/deploy_kindle.sh                 # plugin + every .mscz in $SCORES_DIR
tools/deploy_kindle.sh --plugin-only   # plugin only
tools/deploy_kindle.sh ~/other/folder  # plugin + scores from another folder
```

The plugin goes to `/mnt/us/koreader/plugins/musescore.koplugin` (mirrored), scores to `/mnt/us/documents/MuseScore/` (added, never deleted; hidden folders such as `.mscbackup` are skipped). `KINDLE_HOST`, `KINDLE_PORT`, `KINDLE_USER`, `KINDLE_KOREADER`, `KINDLE_SCORES` and `SCORES_DIR` can be set in `tools/deploy.conf` or the environment. Needs `rclone`. A dry run is shown first. Restart KOReader afterwards.

## Title and composer

KOReader shows the title and composer written in the score (title frame, or the score properties), not the file name: in book info, history, the reader's title bar, and the file browser in a cover/detailed display mode. When the file name is the title plus extra words, those words are added so variants stay apart: `Flor do Abacate contra.mscz` → "Flor do Abacate (contra)". Composer text is split into authors at line breaks, "e", "&" and commas; lines in parentheses or with a colon (arrangement credits such as "(versão: Jacob)") are not authors and are left out, as they are from the page header.

## Settings panel at the bottom

As in KOReader's PDF reader, **tap the bottom of the screen** (or swipe up from it, following KOReader's *Activate menu* setting) to open a panel with tabs along the bottom and rows of choices above them. A long press anywhere on the score, or a tap on the transposition label at the top left, opens it too.

| Tab | Rows |
|---|---|
| Rotation | Orientation: Portrait · Landscape |
| Layout | Pages: 1 page · 2 pages · 1 section / page; Go to section (A, B, C…) when the sections are on more than one page |
| Transposition (♭ ♯) | Instrument: Concert (C) · B♭ · E♭; Concert key (the original one marked •); Chord symbols: Transposed · In concert |
| Staff (clef) | Clef: Auto · Treble · Bass · Alto · Tenor · Soprano; Octave: −2 · −1 · 0 · +1 · +2 |
| Settings | Use these settings for new scores; Prepare all views · Clear cache; About this score |

The current choices are highlighted. A change lays the score out again and the panel comes back on the same tab; tap the page above it to close it. Hold a choice (pages, instrument, chords, clef, octave) to make it the default for new scores. The tab icons are drawn from Leland by `tools/gen_icons.py`.

## Options (top menu → Typeset tab → **Score**)

| Option | Choices |
|---|---|
| Switch to landscape / portrait | Rotates the screen; the score is laid out again (turning the Scribe also works when KOReader's accelerometer rotation is on) |
| Layout | Fit on one page · Fit on two pages (split at a section where possible) · One section per page |
| Transposition | Concert · B♭ · E♭ |
| Key change | The concert key to play the piece in (D♭ … F♯, each shown with its relative minor), or the original key. Your instrument's transposition is added: Abelardo, in F concert (G for B♭), moved to C reads in C at concert pitch and in D for B♭. The piece moves by the shorter way (at most a tritone); use Staff → octave if it lands too low or high. Transposed notes and chords are spelled without double sharps or flats (F𝄪 → G). Not saved by "Use these settings for new scores" |
| Keep chords in concert pitch | Notes for your instrument, chord symbols at concert pitch for guitar/cavaquinho/piano |
| Staff | Automatic · Treble · Bass · Alto (viola) · Tenor · Soprano, plus an octave shift from −2 to +2 |
| Use these settings for new scores | Saves the current choices as defaults |
| Prepare all views | Lays out this score in advance for both orientations, all three layout modes, concert/B♭/E♭ and both chord options (30 views) |
| Clear cached layouts | Deletes every cached layout |

Each score remembers its own settings (in KOReader's sidecar file). Rotating the device lays the score out again for the new orientation.

**Caching:** every layout is saved in `koreader/cache/mscz-layouts/`, one file per combination of score, screen orientation, layout mode, transposition, chord option, clef and octave, so no combination replaces another. Reopening a score or switching back to a view you have used loads it without parsing or laying out the score again. Editing the `.mscz` file invalidates its entries; the oldest entries are removed past 2000 files (about 70 KB each). When changing layout or drawing code, bump `VERSION` in `msczlib/cache.lua`.

**Sections:** rehearsal marks (A, B, C…) become the table of contents, so the TOC and next/previous-chapter gestures jump between sections. In the fit modes lines are balanced over the whole score, so a section can start mid-line as in MuseScore, and the page is filled: every line, the last included, reaches the right edge and the lines spread down to the bottom (except for a short piece already at the largest music size); "One section per page" starts each section on its own page. The form worked out from the repeats, voltas, D.S./D.C. and codas (e.g. `A A B B A C C A`) is in the book description.

**Page:** small margins and a one-line header: on the left the transposition and the concert key ("B♭ instruments - Concert key: D minor", plus "Chords in concert" when set; "Concert pitch - Key: D minor" at concert pitch), the title in the middle, composers on the right. Major or relative minor is worked out from part A (the measures before the second rehearsal mark): tonic chords and their quality, dominant sevenths, the first and last chords, and the last melody note. A horizontal frame before a coda in the score (or a jump to a coda without one) leaves a gap in the staff, which restarts with clef and key signature.

Chord symbols are shown as the arranger wrote them; only the root and bass are transposed.

## Desktop tools (need `luajit`; previews need Python with Pillow)

```sh
luajit tools/inspect.lua score.mscz                    # model, sections, play order, first bars
luajit tools/render.lua score.mscz /tmp/p.json mode=fit2 transposition=Eb chordsConcert=1
python3 tools/render.py /tmp/p.json /tmp/score                  # -> /tmp/score-1.png ...
luajit tools/raster_test.lua score.mscz /tmp/p.pgm      # device renderer with a mock Blitbuffer
luajit tools/render.lua score.mscz /tmp/p.json cache=/tmp/msczcache   # through the layout cache
```

The tab icons and the logo are generated from the bundled fonts: `python3 tools/gen_icons.py`, `python3 tools/gen_logo.py` (need `fonttools`).

`render.lua` options: `width`, `height` (pixels, default Kindle Scribe 1860×2480), `mode`, `transposition`, `semitones`, `chordsConcert`, `clef`, `octave`.

## Layout of the code

| File | Role |
|---|---|
| `main.lua` | Plugin: registers the document provider, Score menu, re-layout on rotation |
| `msczdocument.lua` | KOReader `Document` for scores: page size = screen, TOC, rendering into tiles |
| `msczlib/xml.lua` | Small XML parser |
| `msczlib/mscz.lua` | Reads the zip (libarchive on device, `unzip` on desktop) |
| `msczlib/score.lua` | Score model from `.mscx` |
| `msczlib/transpose.lua`, `pitch.lua` | Transposition on the line of fifths |
| `msczlib/roadmap.lua` | Sections, play order, form |
| `msczlib/engrave.lua` | Staff positions, accidentals, stems, beam groups |
| `msczlib/layout.lua` | Spacing, line breaking, fitting to 1/2 pages or one page per section |
| `msczlib/draw.lua` | Drawing operations (staff, notes, beams, ties, chord symbols, marks) |
| `msczlib/bbcanvas.lua` | Draws operations into a KOReader Blitbuffer |
| `msczlib/cache.lua` | Disk cache of layouts, keyed by every setting and the screen size |
| `msczlib/chords.lua` | Chord symbol parser and normalizer (not used by default) |
| `msczlib/smufl.lua`, `metrics.lua` | Generated by `tools/gen_smufl.py` and `tools/gen_metrics.py` |

## Fonts

Leland (music) and Edwin (text) by MuseScore BVBA, SIL Open Font License 1.1; licence texts are in `musescore.koplugin/fonts/`.

## Contributing

Bug reports and ideas are welcome in the [issues](https://github.com/opinsky/musescore.koplugin/issues): say which device and versions you use, and attach the score (zipped) if you can share it. Pull requests are welcome too; the desktop tools above let you check a layout without a device. Changes are listed in the [changelog](CHANGELOG.md).

## License

AGPL-3.0 (see `LICENSE`), like KOReader. The bundled fonts keep their own licence (SIL Open Font License 1.1, see above).
