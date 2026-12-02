# WI-0003: Editable books

Status: cancelled (2026-12-02, the user decided against editable books)

Follows WI-0001 and WI-0002.

## Goal

Take notes directly in a book: `book.md` is an ordinary editable buffer, and the table of contents and the links inside the book keep landing on the right lines whatever was added or removed, and whatever program saved the file.

## Decisions (user, 2026-12-02)

- Enter always inserts a newline. Links are followed with a command the user binds to a key.
- A new import refuses to replace an edited book unless forced.
- Jumps stay exact: the importer recomputes the line numbers from an untouched copy of the import.

## Specification

Library layout:

- An import also writes `<slug>/original/` with copies of `book.md`, `toc.tsv` and `anchors.tsv` as imported. Nothing but the importer writes there.
- `toc.tsv` and `anchors.tsv` next to `book.md` hold line numbers of the current `book.md`.

Importer:

- A pure package computes, from the lines of the original and of the current `book.md`, the current line of every original line (a line diff, common prefix and suffix cut off first). Inside a replaced run, original line `first + n` maps to the nth replacing line, or the last of them when there are fewer. A deleted line maps to the line that now stands in its place, or the last line of the book.
- `bookshelf reindex [<slug>...]` (every book when none is named) rewrites `toc.tsv` and `anchors.tsv` from `original/` through that map. It recomputes every time and writes a file only when its content changes, through a temporary file and a rename. An unknown slug is an error.
- A book without `original/` was imported before this item and could not be edited: `reindex` creates `original/` from its current three files.
- `bookshelf import` refuses to replace a book whose `book.md` differs from `original/book.md`, naming the book and `--force`. With `--force` it replaces as before. A book without `original/` is replaced as before.

Plugin:

- A buffer under `<book>/original/` is read only. Every other book buffer is editable, and keeps `softwrap`, `wordwrap` and the `bookshelf` filetype. The `autoclose` override and `preInsertNewline` go away.
- `> bookshelf follow` follows the link under the cursor, as Enter did, and says so when there is none. The completer offers it, so the palette lists it. The help page shows how to bind it.
- Before it reads `toc.tsv` or `anchors.tsv` of a book, the plugin runs `bookshelf reindex <slug>` and reports a failure in the infobar instead of jumping.
- The index describes the saved file. When the buffer the jump would move in or replace has unsaved changes, the plugin jumps nowhere and says to save first. This also closes the loss of unsaved edits when a book pane opened another book.

## Verify

- `scripts/check.sh`.
- In micro, with a book imported before this item: type a note of several lines above a heading and save. `> bookshelf toc` puts that heading at the top of the view, and a link to a target below the note lands on its target. The same after the note is removed again, and after a line is added with another editor.
- With unsaved changes, `> bookshelf toc` and `> bookshelf follow` ask to save and move nothing.
- `bookshelf import` of the edited book refuses, `--force` replaces it, and `original/` matches the new import.
- Enter inserts a newline in a book, on a link too.
