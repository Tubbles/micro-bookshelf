# bookshelf

Read documentation inside the [micro](https://micro-editor.github.io) editor. `bookshelf` converts a book to Markdown once, and a micro plugin opens the result: a picker for your books and their tables of contents, links you can follow with Enter, code blocks highlighted by language.

Epub is the only source format so far.

## Parts

- `bookshelf`, a command line tool written in Odin. `bookshelf import book.epub` writes the book to `~/.local/share/bookshelf/<name>/book.md`, one Markdown file for the whole book so that one search covers all of it.
- The micro plugin (`bookshelf.lua` and its modules in this repository's root).

The plugin uses `micro.OpenPicker`, a Lua function that exists in the [Tubbles/micro](https://github.com/Tubbles/micro) fork and not in upstream micro.

## Install

Linux amd64 only for now.

```
scripts/setup-toolchain.sh    # once per clone: the pinned Odin release, into toolchain/
scripts/install.sh            # builds and copies the binary to ~/.local/bin/bookshelf
```

For the plugin, clone this repository into micro's plugin directory:

```
git clone https://github.com/Tubbles/micro-bookshelf ~/.config/micro/plug/bookshelf
```

## Use

```
bookshelf import ~/Downloads/some-book.epub
bookshelf list
bookshelf config
```

In micro:

- `> bookshelf` lists the imported books. Choose one, then choose a heading.
- `> bookshelf toc` shows the table of contents of the book you are reading.
- Enter on a link follows it: within the book, or to `xdg-open` for images, other files of the book and web addresses.

Book buffers are ordinary read only buffers, so search and every other navigation key work as usual. `> help bookshelf` has the details.

## Rules

How an element of the source becomes Markdown is decided by rules in the configuration, not by code. `bookshelf config` prints the rules in effect. A book with its own markup (margin notes, wrapped headings) gets an entry of its own. See [doc/configuration.md](doc/configuration.md) and the example in [examples/config.d/](examples/config.d/).

## License

AGPL-3.0-only. See [LICENSE](LICENSE).
