# bookshelf

Documentation reader for the micro editor: an importer written in Odin that converts sources (epub so far) to Markdown, and a Lua plugin that reads the result. Read `DESIGN.md` before changing behaviour and `doc/README.md` for the documentation index.

## Build and test

- `scripts/setup-toolchain.sh` installs the pinned Odin release into `toolchain/` (git ignored). Run once per clone.
- `scripts/check.sh` is the quality gate: `odin test` for every package under `src/` with `-vet -strict-style -warnings-as-errors`, then the plugin's specs with busted, then `scripts/build.sh`.
- `scripts/build.sh` builds `build/bookshelf`. `scripts/install.sh [prefix]` builds and copies it to `<prefix>/bin` (default `~/.local`).
- CI (`.github/workflows/ci.yml`) runs setup and check.
- The plugin's specs are `spec/*_spec.lua`, run with `busted spec/` from the repository root. micro's Lua is 5.1, so busted has to be the Lua 5.1 one: `luarocks --lua-version 5.1 --local install busted` (on Fedora the interpreter is the `compat-lua` package). `scripts/check.sh` finds it on PATH or in `~/.luarocks/bin` and fails when it is missing.
- Never bump the Odin version casually. Odin is pre-1.0 and monthly releases break things. Bumping means updating tag and sha256 in `scripts/setup-toolchain.sh` and running the full check.

## Layout

- The repository root is the micro plugin: `bookshelf.lua`, the pure modules `library.lua` and `links.lua`, `repo.json`, `help/`, `syntax/`. A clone into micro's `plug/bookshelf` must work as is, so these stay at the root. micro loads every top level `.lua` file into the plugin, so only plugin code lives there. `bookshelf.lua` is the only file that uses micro's API, the header of `library.lua` explains how one file loads both in micro and in busted.
- `src/cli/` is the `main` package: argument parsing, exit codes, and every file system access.
- `src/config/` discovers, layers and merges SJSON configuration files and produces the typed config and its dump. `core:encoding/json` in SJSON mode is the parser; never hand write one.
- `src/zip/`, `src/xhtml/`, `src/epub/`, `src/markdown/` are pure: bytes or strings in, data out.
- Packages are imported through the `bookshelf` collection: `import "bookshelf:config"`.
- `doc/` holds the living documentation, `doc/log/` write-once decision logs by date, `doc/work/` work items.
- `tmp/`, `work/`, `build/`, `toolchain/` are git ignored.

## Conventions

- Odin style: snake_case procedures and variables, Ada_Case types, SCREAMING_CASE constants. Never abbreviate identifiers (`index`, not `i`; `error`, not `err`).
- Small pure procedures, structs as data carriers. Side effects live in `src/cli/`.
- Lua follows the same naming (snake_case, full words). micro's callbacks (`init`, `preInsertNewline`, `onBufferOpen`) keep the spelling micro requires.
- Every package has tests next to the code (`*_test.odin`). Tests need no network and no file outside the repository.
- Conversion behaviour is pinned by golden cases under `src/markdown/testdata/<case>/` (`input.xhtml`, optional `config.sjson`, `expected.md`). Add or change a case before changing the converter.
- Test fixtures are written for the tests. Never put text, markup or images from a real book into the repository, a commit message or an issue. Imported books live in the user's library only.
- Anything the importer guesses is a rule in the configuration with a visible default (`bookshelf config`). Do not hard code a heuristic.
- `DESIGN.md` defines the library layout, which is the contract between importer and plugin. Change both sides and the document in one commit.
- Keep `README.md`, `DESIGN.md`, `doc/configuration.md` and `help/bookshelf.md` in sync with behaviour changes in the same commit.
- Markdown: one paragraph per line, never reflow.
