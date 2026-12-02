# WI-0001: Epub importer

Status: verified (2026-12-02, 0a208da)

## Goal

`bookshelf import <file.epub>` writes a book into the library in the layout of `DESIGN.md`, driven by the rules of `doc/configuration.md`.

## Scope

- Project scaffolding after kroken (`~/dev/kroken`): `scripts/setup-toolchain.sh` with the same pinned Odin release, `scripts/check.sh`, `scripts/build.sh`, `scripts/install.sh`, CI workflow, packages imported through a `bookshelf` collection.
- `src/config/`: discovery, layering and merge of SJSON files, defaults, validation, the dump for `bookshelf config`. kroken's `src/config/` is the model.
- `src/zip/`: read the central directory of a zip archive and extract entries (stored and deflated).
- `src/xhtml/`: turn XHTML into a tree or token stream. Whitespace inside code blocks must survive exactly.
- `src/markdown/`: rule matching, role handling, Markdown emission (tables included), table of contents and anchor collection, link rewriting.
- `src/markdown/testdata/`: the golden file harness of `DESIGN.md`. One test walks the case directories and compares the output for each `input.xhtml` with its `expected.md`, naming the case and showing the first differing line on failure.
- `src/epub/`: container and package document (title, manifest, spine), chapter order, image list.
- `src/cli/`: `import [--name <slug>]`, `list`, `config`, `help`, `--version`. Owns all file system access.
- `examples/config.d/50-odin-book.sjson`: the rules for the Odin book.

## Specification

- Chapters follow the spine and are concatenated into `book.md`. The navigation document (manifest item with `properties="nav"`) is not a chapter. A chapter's document name is its source file name without the extension.
- A link whose target is in the book is rewritten to `#<id>` by the anchor rules of `DESIGN.md` (qualified ids on collision, `<document name>/` for a link without a fragment). Links to other targets are kept as they are. A link target that resolves to nothing in the book is reported as a warning.
- An element with an `id` adds a row to `anchors.tsv` for the line of the next block that starts. This holds for transparent elements too.
- Images referenced by a chapter are extracted to `images/`. Other archive entries are ignored.
- Inline text collapses runs of whitespace to one space. Inline content outside any block role forms a paragraph of its own.
- After an import the tool prints the book directory, the chapter count, and the selectors it met that have no rule, with counts.
- `bookshelf list` prints one line per directory in the library that has a `book.sjson`: slug, directory, title, tab separated.
- Errors go to stderr with a non zero exit status: unreadable or malformed archive, a configuration error, a library directory entry in the way that bookshelf does not own.

## Verify

- `scripts/check.sh` passes: tests for every package with `-vet -strict-style -warnings-as-errors`, then the build.
- Tests use synthetic fixtures only. No text from a real book is in the repository.
- Golden cases exist for every role, and for tables at least these: header cells, no header cells, `thead`/`tbody`/`tfoot`, a caption, column span, row span, rows of unequal length, a `|` in a cell, inline markup in a cell, block content in a cell, a table inside a cell, cells with characters wider than one column.
- Importing the Odin book with the example rules gives one `book.md` with 33 chapters, margin notes as notes, fenced code with exact indentation, and no warnings about unresolved links.
- `bookshelf config` shows the example rules when the example file is in place.
