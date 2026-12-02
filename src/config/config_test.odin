package config

import "core:mem/virtual"
import "core:strings"
import "core:testing"

@(private = "file")
EXAMPLE :: #load("../../examples/config.d/50-odin-book.sjson", string)

@(private = "file")
test_environment :: proc() -> Environment {
	directories := make([]string, 2)
	directories[0] = "/etc/first"
	directories[1] = "/etc/second"
	return Environment{home = "/home/reader", config_home = "/home/reader/.config", config_directories = directories, data_home = "/home/reader/.local/share"}
}

@(private = "file")
begin_arena :: proc(t: ^testing.T, arena: ^virtual.Arena) {
	testing.expect_value(t, virtual.arena_init_growing(arena), nil)
}

@(private = "file")
resolve_text :: proc(t: ^testing.T, documents: ..string) -> (resolved: Resolved, message: string, ok: bool) {
	loaded := make([]Loaded_Source, len(documents))
	for document, index in documents {
		loaded[index] = Loaded_Source{Source{"layer", .User_Drop_In}, document}
	}
	return resolve(loaded, test_environment())
}

@(test)
defaults_map_standard_html :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	resolved, message, ok := resolve_text(t)
	testing.expectf(t, ok, "resolve failed: %s", message)
	config := resolved.config
	testing.expect_value(t, config.library, "/home/reader/.local/share/bookshelf")
	testing.expect_value(t, len(config.importers), 1)
	importer, found := importer_for(config, "epub")
	testing.expect(t, found)
	testing.expect_value(t, importer, "epub")
	rules := rules_for(config, {}, false)
	testing.expect_value(t, rules.elements["pre"], Role.Code_Block)
	testing.expect_value(t, rules.elements["caption"], Role.Caption)
	testing.expect_value(t, rules.elements["button"], Role.Skip)
	testing.expect_value(t, len(rules.elements), 31)
	testing.expect_value(t, len(rules.code_languages), 0)
}

@(test)
example_file_loads_and_applies :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	resolved, message, ok := resolve_text(t, EXAMPLE)
	testing.expectf(t, ok, "resolve failed: %s", message)
	config := resolved.config
	book, found, find_message, find_ok := find_book(config, "odin_book_1_10.epub")
	testing.expectf(t, find_ok, "find_book failed: %s", find_message)
	testing.expect(t, found)
	testing.expect_value(t, book.slug, "odin-book")
	_, other_found, _, _ := find_book(config, "another.epub")
	testing.expect(t, !other_found)

	rules := rules_for(config, book, true)
	testing.expect_value(t, rules.elements["div.side-bubble"], Role.Note)
	testing.expect_value(t, rules.elements["a.h2-link"], Role.Transparent)
	testing.expect_value(t, rules.elements["p"], Role.Paragraph)
	testing.expect_value(t, len(rules.code_languages), 2)
	testing.expect_value(t, rules.code_languages[0].language, "c")
	testing.expect_value(t, len(rules.code_languages[0].contains), 2)
	testing.expect_value(t, rules.code_languages[1].has_class, "highlight")
}

@(test)
layers_merge_objects_and_replace_arrays :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	first := `
library = "~/books"
elements = { "div.aside" = "note" }
code_languages = [ { language = "odin" } ]
`
	second := `
elements = { p = "transparent" }
code_languages = [ { language = "c", contains = ["#include"] } ]
`
	resolved, message, ok := resolve_text(t, first, second)
	testing.expectf(t, ok, "resolve failed: %s", message)
	config := resolved.config
	testing.expect_value(t, config.library, "/home/reader/books")
	rules := rules_for(config, {}, false)
	testing.expect_value(t, rules.elements["div.aside"], Role.Note)
	testing.expect_value(t, rules.elements["p"], Role.Transparent)
	testing.expect_value(t, rules.elements["h1"], Role.Heading_1)
	testing.expect_value(t, len(rules.code_languages), 1)
	testing.expect_value(t, rules.code_languages[0].language, "c")
}

@(test)
a_book_without_code_languages_keeps_the_top_level_list :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	resolved, message, ok := resolve_text(t, `
code_languages = [ { language = "text" } ]
books = { manual = { match = ["manual-?.epub"], elements = { p = "quote" } } }
`)
	testing.expectf(t, ok, "resolve failed: %s", message)
	book, found, _, _ := find_book(resolved.config, "manual-2.epub")
	testing.expect(t, found)
	rules := rules_for(resolved.config, book, true)
	testing.expect_value(t, rules.code_languages[0].language, "text")
	testing.expect_value(t, rules.elements["p"], Role.Quote)
	_, two_digit, _, _ := find_book(resolved.config, "manual-10.epub")
	testing.expect(t, !two_digit)
}

@(test)
two_matching_books_are_an_error :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	resolved, _, ok := resolve_text(t, `books = { a = { match = ["*.epub"] }, b = { match = ["x*"] } }`)
	testing.expect(t, ok)
	_, _, message, find_ok := find_book(resolved.config, "x.epub")
	testing.expect(t, !find_ok)
	testing.expect_value(t, message, `x.epub matches the books entries "a" and "b", only one may match`)
}

@(test)
rejects_unknown_keys_and_wrong_values :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	cases := [][2]string {
		{"stray = 1", "unknown key stray"},
		{"library = 3", "library must be a non-empty string"},
		{"elements = { p = \"para\" }", "elements.p: unknown role \"para\""},
		{"elements = { \"div.a.b\" = \"note\" }", "elements: invalid selector \"div.a.b\", use tag, .class or tag.class"},
		{"elements = { \"DIV\" = \"note\" }", "elements: invalid selector \"DIV\", use tag, .class or tag.class"},
		{"elements = { p = 1 }", "elements.p must be a role name"},
		{"importers = { epub = \"pdf\" }", "importers.epub: unknown importer \"pdf\", known importers: epub"},
		{"importers = { \".epub\" = \"epub\" }", "importers: the extension \".epub\" must be lower case and without a dot"},
		{"code_languages = { language = \"c\" }", "code_languages must be an array of objects"},
		{"code_languages = [ { has_class = \"x\" } ]", "code_languages[0].language must be a non-empty string"},
		{"code_languages = [ { language = \"c\", contains = [] } ]", "code_languages[0].contains must list at least one string"},
		{"code_languages = [ { language = \"c\", colour = \"x\" } ]", "unknown key code_languages[0].colour"},
		{"books = { b = { match = \"*.epub\" } }", "books.b.match must be an array of strings"},
		{"books = { b = { matches = [] } }", "unknown key books.b.matches"},
		{"books = { \"../up\" = { match = [] } }", "books: \"../up\" is not a usable directory name"},
		{"books = { b = { elements = { p = \"bad\" } } }", "books.b.elements.p: unknown role \"bad\""},
	}
	for test_case in cases {
		_, message, ok := resolve_text(t, test_case[0])
		testing.expectf(t, !ok, "%q resolved but should not have", test_case[0])
		testing.expect_value(t, message, test_case[1])
	}
}

@(test)
parse_errors_name_the_file_and_position :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	loaded := []Loaded_Source{{Source{"/c/config.sjson", .User}, "a = \"open\nb = 1\n"}}
	_, message, ok := resolve(loaded, test_environment())
	testing.expect(t, !ok)
	testing.expect_value(t, message, "/c/config.sjson:1:5: unterminated string")
	empty, empty_error, empty_ok := parse_document("// only a comment\n")
	testing.expectf(t, empty_ok, "comment-only document failed: %s", empty_error.message)
	testing.expect_value(t, len(empty), 0)
}

@(test)
candidate_sources_follow_precedence :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	sources := candidate_sources(test_environment(), {"90-local.sjson", "notes.txt", "10-shared.sjson"})
	expected := []string {
		"/etc/second/bookshelf/config.sjson",
		"/etc/first/bookshelf/config.sjson",
		"/home/reader/.config/bookshelf/config.sjson",
		"/home/reader/.config/bookshelf/config.d/10-shared.sjson",
		"/home/reader/.config/bookshelf/config.d/90-local.sjson",
	}
	testing.expect_value(t, len(sources), len(expected))
	for source, index in sources {
		if index < len(expected) {
			testing.expect_value(t, source.path, expected[index])
		}
	}
	testing.expect_value(t, sources[0].kind, Source_Kind.System)
	testing.expect_value(t, sources[2].kind, Source_Kind.User)
	testing.expect_value(t, sources[4].kind, Source_Kind.User_Drop_In)
}

@(test)
dump_round_trips :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	resolved, message, ok := resolve_text(t, EXAMPLE, `code_languages = [ { language = "q\"uote", has_class = "x" } ]`)
	testing.expectf(t, ok, "resolve failed: %s", message)
	written := dump(resolved.config)
	testing.expect(t, strings.contains(written, "    \"odin-book\" = {\n        match = [\"odin_book_*.epub\"]\n"))
	testing.expect(t, strings.contains(written, "            \"a.h1-link\" = \"transparent\"\n"))
	testing.expect(t, strings.contains(written, "            { language = \"c\", contains = [\"#include\", \"typedef \"] }\n"))
	testing.expect(t, strings.contains(written, "    pre = \"code_block\"\n"))

	reparsed, reparse_message, reparse_ok := resolve_text(t, written)
	testing.expectf(t, reparse_ok, "dump did not resolve: %s\n%s", reparse_message, written)
	testing.expect_value(t, dump(reparsed.config), written)
	testing.expect_value(t, reparsed.config.code_languages[0].language, "q\"uote")
}

@(test)
dump_quotes_keys_that_read_as_literals :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	for literal in ([]string{"null", "true", "false", "Infinity", "NaN"}) {
		testing.expectf(t, !is_bare_key(literal), "%s must be quoted", literal)
	}
	resolved, message, ok := resolve_text(t, `elements = { "null" = "skip", "true" = "skip" }
books = { "false" = { match = ["f.epub"] } }`)
	testing.expectf(t, ok, "resolve failed: %s", message)
	written := dump(resolved.config)
	_, reparse_message, reparse_ok := resolve_text(t, written)
	testing.expectf(t, reparse_ok, "dump did not resolve: %s\n%s", reparse_message, written)
}

@(test)
matches_globs :: proc(t: ^testing.T) {
	testing.expect(t, glob_match("odin_book_*.epub", "odin_book_1_10.epub"))
	testing.expect(t, glob_match("*", ""))
	testing.expect(t, glob_match("a?c", "abc"))
	testing.expect(t, glob_match("a?c", "aéc"))
	testing.expect(t, glob_match("*.epub", ".epub"))
	testing.expect(t, glob_match("*a*b", "xxaxxb"))
	testing.expect(t, !glob_match("*a*b", "xxaxxbx"))
	testing.expect(t, !glob_match("a?c", "ac"))
	testing.expect(t, !glob_match("book.epub", "Book.epub"))
}

@(test)
makes_slugs_from_titles :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, slug_from_title("A Synthetic Book: Second Edition!"), "a-synthetic-book-second-edition")
	testing.expect_value(t, slug_from_title("  Über Bücher  "), "über-bücher")
	testing.expect_value(t, slug_from_title("!!!"), "book")
	testing.expect(t, len(slug_from_title(strings.repeat("word ", 100))) <= 100)
	testing.expect(t, valid_slug("odin-book"))
	testing.expect(t, !valid_slug(".hidden"))
	testing.expect(t, !valid_slug("a/b"))
	testing.expect(t, !valid_slug(""))
}

@(test)
selectors_are_validated :: proc(t: ^testing.T) {
	testing.expect(t, valid_selector("div"))
	testing.expect(t, valid_selector(".note"))
	testing.expect(t, valid_selector("div.side-bubble"))
	testing.expect(t, valid_selector("epub:switch"))
	testing.expect(t, !valid_selector(""))
	testing.expect(t, !valid_selector("."))
	testing.expect(t, !valid_selector("div."))
	testing.expect(t, !valid_selector("div p"))
}
