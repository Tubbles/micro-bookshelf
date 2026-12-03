# Design

Bookshelf has two halves that only share a directory layout. The importer (`bookshelf`, an Odin command line tool) converts a documentation source into Markdown once. The reader (a Lua plugin for the micro editor) opens what the importer wrote. Neither knows the other's internals: the library layout below is the whole contract.

## Why import once to Markdown

A terminal editor shows text. Converting at import time leaves plain files on disk that grep, any editor and any Markdown renderer can use, and it makes converter mistakes visible in the output instead of hidden behind a viewer. One paragraph per line lets the editor's soft wrap reflow the text to any pane width.

The importer is not an HTML renderer. It tokenizes XHTML and maps elements to a small set of roles. Layout and CSS are ignored.

## Library layout

The library is `$XDG_DATA_HOME/bookshelf` (`~/.local/share/bookshelf` when the variable is unset), or the `library` configuration key. Each book is one directory named by its slug.

```
<library>/<slug>/
    book.sjson      title, source path, import time. Its presence marks the directory as owned by bookshelf.
    book.md         the whole book, chapters in reading order
    toc.tsv         one line per heading
    anchors.tsv     one line per link target
    images/         images referenced by the book
```

The book is one file so that one search covers all of it.

`toc.tsv` columns, tab separated: `depth`, `line`, `title`. `depth` is the heading level (1 to 6), `line` is the 1 based line in `book.md`. The title is last and never contains a tab or a newline.

`anchors.tsv` columns: `line`, `id`. Every element of the source that carries an `id` gets a row pointing at the line of the block it starts. Links inside the book are rewritten to `#<id>`, so a reader resolves a link by looking up `id` here.

A source that is split into several documents (the chapters of an epub) can use the same `id` in two of them. Such an id is written as `<document name>/<id>`, in `anchors.tsv` and in every link to it. Ids that are unique in the book stay as they are. Each document also gets the anchor `<document name>/` on its first line, which is where a link to the document without a fragment goes. A document name is the source file name without its extension. When two documents in different directories share a name, the later one gets `-2`, `-3` and so on.

A new import of a book replaces its directory as a whole: the importer writes a sibling temporary directory and swaps it in. It refuses to replace a directory that has no `book.sjson`, and any entry that is not a real directory, a symbolic link included. The temporary directories start with a dot, and a slug never does, so readers skip library entries whose name starts with a dot.

## Markdown conventions

- One paragraph per line, one blank line between blocks.
- Headings use `#` by level.
- Code blocks are fenced, with the language from the `code_languages` rules. The content is the source text verbatim (entities decoded, markup stripped). As in HTML, a newline right after `<pre>` is dropped, and the newline before `</pre>` is the one the closing fence supplies. A fence is longer than any run of backticks in the code.
- Notes (margin notes, asides) are block quotes that start with `**Note:**`. When a note starts with anything but text, the label is a line of its own.
- Images become `![alt text](images/<file>)`, a caption becomes an italic paragraph below. Two images with the same file name from different directories get `-2`, `-3` and so on before the extension.
- Tables are pipe tables with columns padded to equal width, so they read as text.
- Lists put their items on consecutive lines. Blocks inside one item are separated by a blank line and indented by the width of the item's marker.
- A line break inside a paragraph is a backslash at the end of the line (a Markdown hard break). Elsewhere it is a space.
- A link target with a space or a parenthesis is written in angle brackets: `[text](<target>)`.
- Text is not escaped for Markdown. The output is meant to be read as text, and backslashes in prose would hurt that more than a stray `*` does.

## Rules live in the configuration

Everything the importer guesses is a rule in the configuration, and `bookshelf config` prints the effective rules with the defaults filled in. See `doc/configuration.md` for the keys.

- `importers` maps a source file extension to an importer.
- `elements` maps a selector (`tag`, `.class` or `tag.class`) to a role. `tag.class` wins over `.class`, which wins over `tag`. An element no rule matches is transparent: its children are converted as if it were not there. The importer reports the selectors it met without a rule, so a new source shows what it needs.
- `code_languages` is an ordered list of tests for the language of a code block. The first match wins.
- `books` holds per source overrides. An entry applies when one of its `match` globs fits the source file name, and its key is the book's slug. Its `elements` and `code_languages` are merged over the top level ones.

The built in defaults only cover standard HTML elements. Anything specific to one book belongs in a `books` entry in a configuration file.

## Importer structure

Side effects (reading the configuration files and the archive, writing the library) sit in `src/cli`. Everything between is pure and tested with synthetic fixtures: zip directory parsing, XHTML tokenizing, rule matching, Markdown emission, table of contents and anchor collection.

`src/zip` has its own deflate decoder and `src/xhtml` its own tokenizer, because the core versions fail on this input: `core:compress/zlib` crashes or runs away on a truncated stream, and `core:encoding/xml` trims the whitespace around text runs. The comments at the top of both files have the details.

The conversion walks each document twice: once to collect the ids of every document, so links can be written with the anchor rules above, then once to emit Markdown. One emitter writes the whole book and counts lines as it goes, which makes the line numbers in `toc.tsv` and `anchors.tsv` exact.

The conversion is tested through golden files: each directory under `src/markdown/testdata/` is one case with an `input.xhtml`, an optional `config.sjson` with rules, and the `expected.md` the converter must produce. A new construct or a bug gets a case there first.

Test fixtures are written for the tests. Text from real books never goes into the repository.

## Reader

The plugin asks `bookshelf list` for the imported books (tab separated `slug`, `directory`, `title`) and reads `toc.tsv` and `anchors.tsv` itself. It never parses configuration and never computes the library path.

- `> bookshelf` opens a picker with all imported books. Choosing a book opens a picker with its table of contents, and choosing an entry opens the book at that heading.
- `> bookshelf toc` opens the table of contents of the book in the current pane.
- Enter on a link follows it: to another place in the book, or to the system viewer (`xdg-open`) for an image, another file of the book or a web address.
- Buffers under a book directory are read only, soft wrapped by word, and use the `bookshelf` syntax, which is Markdown plus highlighting of fenced code by language, and which names tree-sitter's Markdown grammar for the `treesitter` option of the Tubbles/micro fork.

A buffer belongs to a book when its path lies under one of the directories `bookshelf list` printed. The list is asked once per session, the first time a file is opened, and again on every `> bookshelf`, so opening files costs no process while a book imported meanwhile is still found. Directories are compared after resolving symbolic links, as micro does for buffer paths.

A book opens in the current pane when that pane shows a book, otherwise in a new tab, so reading never replaces the file being edited. Book buffer options are set for the buffer only, never globally.

`bookshelf.lua` is the only file that uses micro's API. Parsing (`bookshelf list`, `toc.tsv`, `anchors.tsv`) lives in `library.lua`, finding and classifying the link under the cursor in `links.lua`. Both are pure, loaded by micro as sibling files of the plugin and by busted as modules, and tested by the specs under `spec/`.

The pickers use the `micro.OpenPicker` Lua function, which exists in the `Tubbles/micro` fork (branch `lua-picker-api`), not in upstream micro. On upstream micro the commands report that, while book buffers and links need nothing from the fork. The fork's jump list is reached through `BufPane.PushJump` and `Cursor.GotoLocBare`: a jump records its origin explicitly and moves without a second, automatic record, so `JumpBack` returns to where the reader was. Opening a book in a new tab needs no record of its own, since switching tabs records the origin.

`xdg-open` runs as a background job with its output sent to `/dev/null`. micro never waits for it, the screen stays clean, and the job ends when `xdg-open` does instead of when the viewer it started closes.
