# bookshelf

Read books inside micro. The `bookshelf` program converts a book to Markdown once (`bookshelf import some-book.epub`), and this plugin opens the result: a picker for your books and their tables of contents, links you follow with Enter, code blocks highlighted by language.

The pickers use `micro.OpenPicker`, which exists in the Tubbles/micro fork of micro and not in upstream micro. On upstream micro the commands say so, while book buffers, links and highlighting need nothing from the fork.

## Commands

```
> bookshelf
> bookshelf toc
```

- `> bookshelf` lists the imported books by title. Choose one, then choose a heading from its table of contents. The book opens with that heading at the top of the view and the cursor on it.
- `> bookshelf toc` shows the table of contents of the book in the current pane.

A book opens in the current pane when that pane already shows a book, otherwise in a new tab. Near the end of a book the view stops at the last line, so a heading on the last page shows lower down.

## Reading

A book is one Markdown file, `book.md`, so search (`Ctrl-f`) and every other navigation key cover the whole book.

Enter follows the Markdown link under the cursor:

- A link to another place in the book (`#id`) jumps there, with the target at the top of the view.
- An image, another file next to the book, or a web address opens with `xdg-open`, in the background.

Enter anywhere else does nothing: books are read only. Text in code, inline or fenced, is never a link, however much it looks like one.

In the Tubbles/micro fork, the jumps the plugin makes are recorded in the jump list, so `JumpBack` returns to where you were. Bind it in `bindings.json`, for example `"Alt-Left": "JumpBack"`.

## Book buffers

A file under a book's directory in the library is opened read only, with `softwrap` and `wordwrap` on and the `autoclose` plugin off for that buffer, and with the `bookshelf` filetype: Markdown, with fenced code highlighted by the language of the fence. The languages are `odin`, `c`, `cpp`, `go`, `rust`, `zig`, `python`, `sh` (also `bash` and `shell`), `lua`, `json` and `javascript` (also `js`). Code under a fence without a language, or with another one, is shown as plain text, and so is code under a fence of four or more backticks.

In the Tubbles/micro fork, the `treesitter` option highlights a book buffer with tree-sitter's Markdown grammar instead, fenced code included: `setlocal treesitter true` in the buffer, or `"ft:bookshelf": {"treesitter": true}` in `settings.json`.

The plugin finds the library by running `bookshelf list` the first time a file is opened, and again on every `> bookshelf`, so a book imported while micro runs is recognized after the next `> bookshelf`.

## Messages

- "the bookshelf program is not installed or not on PATH": install the importer, see the project's README.
- "the library is empty": import a book with `bookshelf import <file>`.
- "this buffer is not part of a book": `> bookshelf toc` was run outside a book.
- "no anchor ... in this book": the link points at an id that `anchors.tsv` does not list.
- "xdg-open could not open ...": `xdg-open` is missing or has no program for that kind of file.
