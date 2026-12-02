# Suggestions

Ideas noticed during work that nobody asked for yet.

- `> bookshelf next` and `> bookshelf previous` to move between chapters.
- `> bookshelf import <file>` from inside micro, running the importer as a job.
- Other importers: a directory of Markdown files (needs only `toc.tsv` and `anchors.tsv`), man pages, the single page HTML form of a book.

From the review of WI-0001, below the bar for a fix at the time:

- Images inside `<svg>` (`<image xlink:href="...">`, common on epub cover pages) cannot be imported: `convert_image` in `src/markdown/convert.odin` reads only `src`. Deferred as a new capability.
- An import that dies between the two renames of the swap in `write_book` (`src/cli/main.odin`) leaves no book directory and a hidden `.<slug>.previous-<pid>` holding the old version. Later imports with another process id never clean it up. Deferred because recovery means deciding when deleting or restoring a leftover is safe.
- Between the lstat and the remove or rename in `write_book`, another process could swap an entry of the library. Closing that fully needs removal through `openat` and `unlinkat`.
- Emphasis inside an italic caption, or inside an element whose emphasis was carried into a block, nests `*` markers (`src/markdown/inline.odin`).
- A note whose only content is an empty list or quote leaves a lone `> **Note:**` line.
- `<li>a<li>b` (unclosed items, not valid XHTML) nests the second item inside the first (`src/xhtml/xhtml.odin`).
- `has_attribute` in `src/xhtml/xhtml.odin` is a linear scan, so an unclosed tag that swallows a long text is quadratic.
- `every_truncation_is_an_error` in `src/zip/zip_test.odin` asserts only that nothing crashes, not that every truncation is reported.
- The example rules could map `div.code_wrapper`, `div.extra_content`, `div.c` and `figure` to `transparent` to shorten the report of selectors without a rule. The output would not change.

From the work on WI-0002 and its review:

- The Lua specs are not run by `scripts/check.sh` or CI, because busted is not installed on the development machine and was not added to the CI image.
- In the `Tubbles/micro` fork, an Odin line inside a fenced block loses its keyword colours before a string or comment on the same line. The fork's `pkg/highlight/highlighter.go` lacks four upstream commits from November 2026 about nested regions (`d6e0e381`, `8debef1d`, `7d1fc82a`, `d2eb9a3e` on upstream master). Whether they cure this symptom was not tested. A fix belongs in the fork, not here.
- A fence of four or more backticks is shown without language highlighting, and one of five or more still closes on an inner line of four (`syntax/bookshelf.yaml`). micro's patterns cannot match a closing fence to the length of its opener.
- `open_book` in `bookshelf.lua` replaces the buffer of a book pane without asking. Edits are lost only if the user first switched off `readonly` for the book and changed it.
- With several cursors, Enter follows only the first cursor's link and the view moves while the active cursor stays (`preInsertNewline` in `bookshelf.lua`).
- A heading put at the top of the view sits inside micro's `scrollmargin`, so the first cursor move scrolls the view back a few lines.
- `> bookshelf` could switch to a tab that already shows the chosen book instead of opening a second one.
- Tab completion for `> bookshelf toc`.
