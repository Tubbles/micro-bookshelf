# WI-0002: Reader plugin for micro

Status: verified (2026-12-02, 87f9a8c)

Depends on WI-0001 and on `micro.OpenPicker` from the `lua-picker-api` branch of `Tubbles/micro`.

## Goal

Read imported books inside micro: one command lists the books, a picker jumps through a book's table of contents, Enter follows links.

## Scope

- `bookshelf.lua` and `repo.json` at the repository root, so a clone of the repository into micro's `plug/bookshelf` is the installed plugin.
- `syntax/bookshelf.yaml`: Markdown plus fenced code regions highlighted by language.
- `help/bookshelf.md`: the help page.

## Specification

- `> bookshelf` runs `bookshelf list` and opens a picker of the books by title. Choosing one opens a picker of its `toc.tsv`, entries indented by depth. Choosing an entry opens `book.md` with that heading's line at the top of the view, except on the last page of the book, where the view stops at the end as micro's own jumps do.
- `> bookshelf toc` opens the table of contents picker for the book of the current buffer, and says so when the buffer is not part of a book.
- A book opens in the current pane when that pane already shows a book buffer, otherwise in a new tab.
- Enter in a book buffer (`preInsertNewline`) follows the Markdown link under the cursor. A `#<id>` target is resolved through `anchors.tsv` and is a jump inside the buffer. An image, any other file of the book, or a web address goes to `xdg-open`. Enter anywhere else in a book buffer does nothing.
- A buffer whose path is under a book directory is set read only, `softwrap` and `wordwrap` on and `autoclose` off for that buffer, filetype `bookshelf`. The book directories are the ones `bookshelf list` prints, asked once and cached.
- When the `bookshelf` binary is missing or `micro.OpenPicker` does not exist, the commands say what is missing instead of failing with a Lua error.
- Jumps made by the plugin are recorded in the fork's jump list when it offers a way to do that from Lua.

## Verify

- With the Odin book imported: `> bookshelf` lists it, the table of contents jumps to the right lines, a cross reference to another chapter lands on its heading, Ctrl-f finds text from any chapter, typing does not change the buffer, and scrolling and searching the whole book stay responsive.
- Fenced Odin code is highlighted as Odin, prose as Markdown.
- `> help bookshelf` shows the help page.
