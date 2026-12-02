# WI-0001: Epub importer

Status: todo (2026-12-02)

## Goal

`bookshelf import <file.epub>` writes a book into the library in the layout of `DESIGN.md`, driven by the rules of `doc/configuration.md`.

## Scope

- Project scaffolding after kroken (`~/dev/kroken`): `scripts/setup-toolchain.sh` with the same pinned Odin release, `scripts/check.sh`, `scripts/build.sh`, `scripts/install.sh`, CI workflow, packages imported through a `bookshelf` collection.
- `src/config/`: discovery, layering and merge of SJSON files, defaults, validation, the dump for `bookshelf config`. kroken's `src/config/` is the model.
- `src/zip/`: read the central directory of a zip archive and extract entries (stored and deflated).
- `src/xhtml/`: turn XHTML into a tree or token stream. Whitespace inside code blocks must survive exactly.
- `src/markdown/`: rule matching, role handling, Markdown emission, table of contents and anchor collection, link rewriting.
- `src/epub/`: container and package document (title, manifest, spine), chapter order, image list.
- `src/cli/`: `import [--name <slug>]`, `list`, `config`, `help`, `--version`. Owns all file system access.
- `examples/config.d/50-odin-book.sjson`: the rules for the Odin book.

## Specification

- Chapters follow the spine. The navigation document (manifest item with `properties="nav"`) is not a chapter. Chapter files are named `NN-<source file name without extension>.md`.
- A link whose target is another chapter of the book is rewritten to that chapter's Markdown file, keeping the fragment. Links to other targets are kept as they are. A link target that resolves to nothing in the book is reported as a warning.
- An element with an `id` adds a row to `anchors.tsv` for the line of the next block that starts. This holds for transparent elements too.
- Images referenced by a chapter are extracted to `images/`. Other archive entries are ignored.
- Inline text collapses runs of whitespace to one space. Inline content outside any block role forms a paragraph of its own.
- `index.md` holds the title as a level 1 heading, then the table of contents as a nested list of links.
- After an import the tool prints the book directory, the chapter count, and the selectors it met that have no rule, with counts.
- `bookshelf list` prints one line per directory in the library that has a `book.sjson`: slug, directory, title, tab separated.
- Errors go to stderr with a non zero exit status: unreadable or malformed archive, a configuration error, a library directory entry in the way that bookshelf does not own.

## Verify

- `scripts/check.sh` passes: tests for every package with `-vet -strict-style -warnings-as-errors`, then the build.
- Tests use synthetic fixtures only. No text from a real book is in the repository.
- Importing the Odin book with the example rules gives 33 chapter files, margin notes as notes, fenced code with exact indentation, and no warnings about unresolved links.
- `bookshelf config` shows the example rules when the example file is in place.
