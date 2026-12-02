# Configuration

Configuration files are SJSON (Bitsquid simplified JSON: implicit root object, optional commas, bare keys, `=` instead of `:`, comments). `bookshelf config` lists the files that were found and prints the effective values with the defaults filled in.

## Files

Lowest precedence first:

1. `config.sjson` in `bookshelf/` under each entry of `$XDG_CONFIG_DIRS`, the first entry winning.
2. `$XDG_CONFIG_HOME/bookshelf/config.sjson` (`~/.config` when the variable is unset).
3. `$XDG_CONFIG_HOME/bookshelf/config.d/*.sjson`, sorted by file name.

Objects merge key by key. Every other value, arrays included, replaces the value from the layer below: arrays do not append. Unknown keys and wrong types are errors.

## Keys

### `library`

Directory that holds the imported books. Default: `$XDG_DATA_HOME/bookshelf`, which is `~/.local/share/bookshelf` when the variable is unset. A leading `~/` is expanded.

### `importers`

Maps a source file extension (without the dot, lower case) to the importer that reads it. Default:

```
importers = {
    epub = "epub"
}
```

`epub` is the only importer so far.

### `elements`

Maps a selector to a role. A selector is `tag`, `.class` or `tag.class`. For one element, `tag.class` wins over `.class`, which wins over `tag`. An element that no selector matches is transparent.

Roles:

| Role | Output |
|---|---|
| `skip` | nothing, children included |
| `transparent` | the children, as if the element were not there |
| `heading_1` to `heading_6` | a heading of that level |
| `heading_prefix` | its text goes in front of the next heading, joined with `: ` |
| `paragraph` | a paragraph |
| `code_block` | a fenced code block |
| `code` | inline code |
| `emphasis`, `strong` | `*text*`, `**text**` |
| `label` | `**text**` and a space, for a label that the source glues to the text it introduces |
| `unordered_list`, `ordered_list`, `list_item` | a list |
| `link` | `[text](target)` |
| `image` | `![alt](images/file)` |
| `caption` | an italic paragraph |
| `quote` | a block quote |
| `note` | a block quote that starts with `**Note:**` |
| `line_break` | a line break inside a paragraph |
| `rule` | a horizontal rule |
| `table`, `table_row`, `table_header_cell`, `table_cell` | a pipe table, see below |

The defaults map the standard HTML elements (`h1` to `h6`, `p`, `pre`, `code`, `em`, `i`, `strong`, `b`, `ul`, `ol`, `li`, `a`, `img`, `figcaption`, `blockquote`, `br`, `hr`, `table`, `tr`, `th`, `td`, and `caption` as `caption`) and skip `head`, `script`, `style` and `button`. Run `bookshelf config` for the exact table.

#### Tables

A table becomes a pipe table whose columns are padded to equal width, so it reads as text without a renderer:

```
| Type  | Size    |
|-------|---------|
| `int` | 8 bytes |
```

- The first row is the header row, whether its cells are header cells or not.
- A cell holds inline content only. Blocks inside a cell are joined with a space, and a `|` in a cell is written as `\|`.
- A cell that spans columns or rows leaves empty cells in the other positions it covers. Short rows are filled with empty cells.
- A table inside a cell is flattened to its text.
- A table's caption becomes an italic paragraph above it.

### `code_languages`

An ordered list. Each entry names a `language` and up to two tests. The first entry whose tests all hold gives the code block its fence language. A block that no entry matches gets a fence without a language.

- `has_class`: some element inside the code block has this class.
- `contains`: the text of the code block contains at least one of these strings.

An entry without tests always matches, which makes it a default when it comes last. Default: an empty list.

### `books`

Overrides for one source. The key is the book's slug, which names its directory in the library.

- `match`: file name globs (`*` and `?`). The entry applies when one of them fits the name of the source file. Two entries that fit the same file are an error.
- `elements`: merged over the top level `elements`.
- `code_languages`: replaces the top level `code_languages`.

A source that no entry matches is imported with the top level rules, and its slug comes from its title. `bookshelf import --name <slug>` sets the slug in either case.

## Example

`examples/config.d/50-odin-book.sjson` holds the rules for the book "Understanding the Odin Programming Language". Copy it to `~/.config/bookshelf/config.d/`.
