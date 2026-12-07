# rexmd

**Render Markdown properly inside [Rex](https://www.superlogical.com/rex)** — real `h1`/`h2`/`h3`
sizes, true italics, tables, code blocks and task lists — by drawing each page
with the Kitty graphics protocol.

Rex already renders images in a terminal pane. `rexmd` turns Markdown into
page-sized PNGs with WebKit and hands them to Rex, so the document lands in the
pane's normal scrollback: scroll with the trackpad, `Page Up`, or Rex's copy
mode like any other output.

```
rexmd README.md
```

## Why

Terminals can only approximate Markdown. `# heading` becomes bold text, `*italics*`
becomes ASCII art, tables turn into noise. Because Rex draws images at the exact
cell grid, a rendered page can use the real typography: proportional text,
heading sizes, syntax colour, proper tables.

## Install

```sh
./build.sh
ln -sf "$PWD/bin/rexmd" ~/.local/bin/rexmd
```

Requires macOS with the Xcode command line tools (`swiftc`). The binary is
self-contained: the Markdown parser and the syntax highlighter are embedded.

## Usage

```
rexmd [options] [FILE]
rexmd [options] -        (read Markdown from stdin)

  -w, --width COLS    Render at this many columns (default: the pane width)
  -s, --scale N       Scale text by N, e.g. 1.1 for slightly larger type
  -t, --theme NAME    auto (default), dark, or light
  -o, --out DIR       Write page-001.png, page-002.png, ... into DIR
      --text          Print the document as plain text instead of images
      --max-pages N   Stop after N pages (default 400)
  -v, --verbose       Report what is happening on stderr
  -h, --help          Print help
```

The theme follows the terminal's own colours (OSC 10 / OSC 11), so the page
blends into the pane instead of sitting in a coloured box.

## Notes

### In-pane viewer

`rexmd --view README.md` opens a pager inside Rex. Press `t` to switch
between rendered pages and selectable terminal text, `n`/`p` to change pages,
and `q` to return to your shell. Each mode remembers its own page.
Use Rex's normal selection gesture in text mode. The default invocation still
prints images into scrollback and exits.

### Companion text pane

`rexmd --companion README.md` opens a text snapshot in a split to the right,
without taking focus. Select and copy text normally in that pane; use `/` to
search in `less`, and `q` to close it. Works with `--view` and piped input too.
Requires running inside Rex. The snapshot is removed when `less` exits normally;
it does not track subsequent document edits.

### Copy without selecting pixels

```sh
rexmd --copy README.md                  # whole rendered text
rexmd --copy --section "Usage" README.md # heading + section, including subsections
rexmd --copy --code 1 README.md          # first fenced/indented code block
rexmd --text --section "Usage" README.md # inspect a selection without copying
```

Heading titles are exact and case-sensitive; duplicate titles are rejected.
Code is copied without syntax markup. Clipboard commands write to the macOS
clipboard on the machine running rexmd (not a remote Rex client's clipboard).

* Rex reports the pane's exact cell size, so text is rendered at the same
  physical size as the terminal font. `--scale` nudges it.
* Long documents are split into viewport-sized pages; each page is placed in the
  scrollback, so the whole document scrolls naturally.
* If Rex is unavailable, `rexmd` falls back to the pty size and the
  `CSI 16 t` cell-size query, then to 80x24 at 8x16 pixels.
* `--text` and `--out` work anywhere, without a terminal.

## Files

| Path | Purpose |
| --- | --- |
| `Sources/main.swift` | CLI, pagination, output |
| `Sources/Terminal.swift` | size/colour probing, Kitty graphics, program status |
| `Sources/Renderer.swift` | offscreen WebKit rendering and page snapshots |
| `Sources/HTML.swift` | Markdown → HTML, typography and palette |
| `assets/marked.min.js` | Markdown parser (MIT) |
| `assets/highlight.js` | small syntax highlighter |
