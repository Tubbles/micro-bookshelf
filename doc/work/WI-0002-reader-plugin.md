# WI-0002: Reader plugin for micro

Status: todo (2026-12-02)

Depends on WI-0001 and on `micro.OpenPicker` from the `lua-picker-api` branch of `Tubbles/micro`.

## Goal

Read imported books inside micro: one command lists the books, a picker jumps through a book's table of contents, Enter follows links.

## Scope

- `bookshelf.lua` and `repo.json` at the repository root, so a clone of the repository into micro's `plug/bookshelf` is the installed plugin.
- `syntax/bookshelf.yaml`: Markdown plus fenced code regions highlighted by language.
- `help/bookshelf.md`: the help page.

## Specification

- `> bookshelf` runs `bookshelf list` and opens a picker of the books by title. Choosing one opens a picker of its `toc.tsv`, entries indented by depth. Choosing an entry opens the chapter with that heading's line at the top of the view.
- `> bookshelf toc` opens the table of contents picker for the book of the current buffer, and says so when the buffer is not part of a book.
- A chapter opens in the current pane when that pane already shows a book buffer, otherwise in a new tab.
- Enter in a book buffer (`preInsertNewline`) follows the Markdown link under the cursor. A target inside the book is resolved through `anchors.tsv`. An image or a web address goes to `xdg-open`. Enter anywhere else in a book buffer does nothing.
- A buffer whose path is under the library is set read only, `softwrap` and `wordwrap` on for that buffer, filetype `bookshelf`. The library path comes from the directories `bookshelf list` prints, asked once and cached.
- When the `bookshelf` binary is missing or `micro.OpenPicker` does not exist, the commands say what is missing instead of failing with a Lua error.
- Jumps made by the plugin are recorded in the fork's jump list when it offers a way to do that from Lua.

## Verify

- With the Odin book imported: `> bookshelf` lists it, the table of contents jumps to the right lines, a cross reference to another chapter lands on its heading, Ctrl-f search works in a chapter, typing does not change the buffer.
- Fenced Odin code is highlighted as Odin, prose as Markdown.
- `> help bookshelf` shows the help page.
