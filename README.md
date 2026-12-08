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

**Technicalities**

Technically, this could work inside any terminal that can render images with the Kitty
image protocol, such as Kitty and Ghostty. However the ``--companion`` popout splits etc
rely on the ability to do that in rex.

## Why

Terminals can only approximate Markdown. `# heading` becomes bold text, `*italics*`
becomes ASCII art, tables turn into noise. Because Rex draws images at the exact
cell grid, a rendered page can use the real typography: proportional text,
heading sizes, syntax colour, proper tables.

## Install

```sh
swift build -c release
mkdir -p ~/.local/bin
ln -sf "$PWD/.build/release/rexmd" ~/.local/bin/rexmd
```

Requires macOS 12 or later and Swift 5.9 or later (Xcode command line tools).
There are no external package dependencies. The Markdown parser and syntax
highlighter are local SwiftPM resources; rendering needs no CDN.

For a development build, run directly with:

```sh
swift run rexmd --view README.md
```

SwiftPM builds into `.build`, not the old `bin` directory. The symlink above
leaves the executable beside its resource bundle. If distributing or copying
the executable elsewhere, copy `rexmd_rexmd.bundle` from the same build directory
alongside it too; the executable alone is no longer self-contained.

## Usage

```
rexmd [options] [FILE]
rexmd [options] -        (read Markdown from stdin)

  -w, --width COLS    Render at this many columns (default: the pane width)
  -s, --scale N       Scale text by N, e.g. 1.1 for slightly larger type
  -t, --theme NAME    auto (default), dark, or light
  -o, --out DIR       Write page-001.png, page-002.png, ... into DIR
      --text          Print the document as plain text instead of images
      --view          Pager: t toggles text; n/p page; r refresh; q quit
      --companion     Open selectable text in a Rex split
      --copy          Copy text to the macOS clipboard
      --section TITLE Select an exact heading (--copy/--text)
      --code N        Select code block N, numbered from 1 (--copy/--text)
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
Press `r` after editing the file or resizing the pane: it re-reads the file and
renders at the current pane size, starting at page one. Piped input is retained
for re-rendering; refresh does not open another companion pane.
Use Rex's normal selection gesture in text mode. The default invocation still
prints images into scrollback and exits.

### Companion text pane

`rexmd --companion README.md` opens a text snapshot in a split to the right,
without taking focus. Select and copy text normally in that pane; use `/` to
search in `less`, and `q` to close it. Works with `--view` and piped input too.
Requires running inside Rex. The snapshot is removed when `less` exits normally;
it does not track subsequent document edits.
The pane is identified by Rex's `REX_BLOCK`; `REX_SESSION` is not required.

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
  Breaks prefer gaps between blocks, then gaps between text lines for oversized
  blocks. Oversized images or lines may still be split. Page heights are padded
  to whole terminal rows; short viewer pages keep their original proportions.
* If Rex is unavailable, `rexmd` falls back to the pty size and the
  `CSI 16 t` cell-size query, then to 80x24 at 8x16 pixels.
* `--text` and `--out` work anywhere, without a terminal.
* Piped input uses the output pane's tty for graphics/colour queries, leaving the input intact.
* `--max-pages` bounds pagination work and warns if output is truncated.

## Development checks

```sh
swift build
swift test
python3 Tests/smoke.py
```

`swift test` covers pagination and bundled JavaScript loading. The Python smoke
tests cover text extraction, export, a simulated Kitty terminal,
rendered/text navigation, refresh after resize and edits, piped input, and Rex
companion arguments via a stub CLI. Actual Rex mouse selection is a manual check.
To check an optimized build, use `swift build -c release` followed by
`python3 Tests/smoke.py --configuration release`.

## Security

Only render documents you trust. Raw HTML and JavaScript can run in WebKit,
local image files can be read, and remote assets can make network requests.
rexmd does not sanitize HTML or isolate network access.

## Third-party software

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the vendored Markdown
parser's license. That license applies to Marked, not to rexmd's own code.

## Files

| Path | Purpose |
| --- | --- |
| `Package.swift` | Executable, resources, frameworks, and test target |
| `Sources/Assets.swift` | Loads bundled JavaScript through `Bundle.module` |
| `Sources/main.swift` | CLI, rendering and output |
| `Sources/Pagination.swift` | Block/line-aware page boundaries |
| `Sources/Viewer.swift` | In-pane rendered/text pager |
| `Sources/Companion.swift` | Rex text split |
| `Sources/Terminal.swift` | size/colour probing, Kitty graphics, program status |
| `Sources/Renderer.swift` | offscreen WebKit rendering and page snapshots |
| `Sources/HTML.swift` | Markdown → HTML, typography and palette |
| `Sources/Resources/marked.min.js` | Markdown parser (MIT) |
| `Sources/Resources/highlight.js` | small syntax highlighter |
