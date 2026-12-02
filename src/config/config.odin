package config

// The typed configuration, its defaults, the conversion from the merged
// tree with strict validation, and the rule set for one book. The
// schema is documented in doc/configuration.md; keep both in sync.
// Results are allocated with the given allocator and meant to live in
// an arena or until the process ends.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

Role :: enum {
	Skip,
	Transparent,
	Heading_1,
	Heading_2,
	Heading_3,
	Heading_4,
	Heading_5,
	Heading_6,
	Heading_Prefix,
	Paragraph,
	Code_Block,
	Code,
	Emphasis,
	Strong,
	Label,
	Unordered_List,
	Ordered_List,
	List_Item,
	Link,
	Image,
	Caption,
	Quote,
	Note,
	Line_Break,
	Rule,
	Table,
	Table_Row,
	Table_Header_Cell,
	Table_Cell,
}

ROLE_NAMES := [Role]string {
	.Skip              = "skip",
	.Transparent       = "transparent",
	.Heading_1         = "heading_1",
	.Heading_2         = "heading_2",
	.Heading_3         = "heading_3",
	.Heading_4         = "heading_4",
	.Heading_5         = "heading_5",
	.Heading_6         = "heading_6",
	.Heading_Prefix    = "heading_prefix",
	.Paragraph         = "paragraph",
	.Code_Block        = "code_block",
	.Code              = "code",
	.Emphasis          = "emphasis",
	.Strong            = "strong",
	.Label             = "label",
	.Unordered_List    = "unordered_list",
	.Ordered_List      = "ordered_list",
	.List_Item         = "list_item",
	.Link              = "link",
	.Image             = "image",
	.Caption           = "caption",
	.Quote             = "quote",
	.Note              = "note",
	.Line_Break        = "line_break",
	.Rule              = "rule",
	.Table             = "table",
	.Table_Row         = "table_row",
	.Table_Header_Cell = "table_header_cell",
	.Table_Cell        = "table_cell",
}

// The importers this build has. `importers` values must name one.
KNOWN_IMPORTERS :: []string{"epub"}

// The built in rules: standard HTML only. Book specific rules belong in
// a `books` entry of a configuration file.
DEFAULTS :: `
importers = {
    epub = "epub"
}
elements = {
    h1 = "heading_1"
    h2 = "heading_2"
    h3 = "heading_3"
    h4 = "heading_4"
    h5 = "heading_5"
    h6 = "heading_6"
    p = "paragraph"
    pre = "code_block"
    code = "code"
    em = "emphasis"
    i = "emphasis"
    strong = "strong"
    b = "strong"
    ul = "unordered_list"
    ol = "ordered_list"
    li = "list_item"
    a = "link"
    img = "image"
    figcaption = "caption"
    caption = "caption"
    blockquote = "quote"
    br = "line_break"
    hr = "rule"
    table = "table"
    tr = "table_row"
    th = "table_header_cell"
    td = "table_cell"
    head = "skip"
    script = "skip"
    style = "skip"
    button = "skip"
}
code_languages = []
books = {}
`

Config :: struct {
	library:        string, // as configured with "~/" expanded, so a relative value stays relative to the working directory
	importers:      []Importer, // sorted by extension
	elements:       []Element_Rule, // sorted by selector
	code_languages: []Code_Language,
	books:          []Book, // sorted by slug
}

Importer :: struct {
	extension: string,
	importer:  string,
}

Element_Rule :: struct {
	selector: string,
	role:     Role,
}

Code_Language :: struct {
	language:  string,
	has_class: string, // "" when the entry has no class test
	contains:  []string, // empty when the entry has no text test
}

Book :: struct {
	slug:               string,
	match:              []string,
	elements:           []Element_Rule,
	code_languages:     []Code_Language,
	has_code_languages: bool, // the entry replaces the top level list
}

// The rules in effect for one source.
Rules :: struct {
	elements:       map[string]Role,
	code_languages: []Code_Language,
}

role_from_name :: proc(name: string) -> (role: Role, ok: bool) {
	for candidate in Role {
		if ROLE_NAMES[candidate] == name {
			return candidate, true
		}
	}
	return .Transparent, false
}

// Converts a merged tree into a typed config. Unknown keys and wrong
// types are errors so typos surface instead of being ignored. Strings
// borrow from `root`, which must outlive the config.
from_object :: proc(root: json.Object, environment: Environment, allocator := context.allocator) -> (config: Config, message: string, ok: bool) {
	reader := Reader {
		allocator = allocator,
	}
	check_known_keys(&reader, root, "", {"library", "importers", "elements", "code_languages", "books"})
	config.library = read_library(&reader, root, environment)
	config.importers = read_importers(&reader, root)
	config.elements = read_elements(&reader, root, "elements")
	config.code_languages, _ = read_code_languages(&reader, root, "code_languages")
	config.books = read_books(&reader, root)
	if reader.failed {
		return {}, reader.message, false
	}
	return config, "", true
}

// Collects the first error while the typed fields are filled in, so the
// readers below stay short.
@(private)
Reader :: struct {
	allocator: runtime.Allocator,
	message:   string,
	failed:    bool,
}

@(private)
fail :: proc(reader: ^Reader, format: string, arguments: ..any) {
	if reader.failed {
		return
	}
	reader.failed = true
	reader.message = fmt.aprintf(format, ..arguments, allocator = reader.allocator)
}

@(private)
check_known_keys :: proc(reader: ^Reader, object: json.Object, prefix: string, known: []string) {
	for key in sorted_keys(object, reader.allocator) {
		if !slice.contains(known, key) {
			fail(reader, "unknown key %s%s", prefix, key)
			return
		}
	}
}

@(private)
read_library :: proc(reader: ^Reader, root: json.Object, environment: Environment) -> string {
	value, present := root["library"]
	if !present {
		joined, _ := strings.concatenate({environment.data_home, "/bookshelf"}, reader.allocator)
		return joined
	}
	text, is_string := value.(json.String)
	if !is_string || text == "" {
		fail(reader, "library must be a non-empty string")
		return ""
	}
	return expand_home(string(text), environment.home, reader.allocator)
}

// Expands a leading "~/" (or a lone "~") to the home directory.
expand_home :: proc(path: string, home: string, allocator := context.allocator) -> string {
	if path == "~" {
		return strings.clone(home, allocator)
	}
	if strings.has_prefix(path, "~/") {
		joined, _ := strings.concatenate({home, path[1:]}, allocator)
		return joined
	}
	return path
}

@(private)
read_object :: proc(reader: ^Reader, object: json.Object, key: string, path: string) -> (result: json.Object, present: bool) {
	value, found := object[key]
	if !found {
		return nil, false
	}
	table, is_object := value.(json.Object)
	if !is_object {
		fail(reader, "%s must be an object", path)
		return nil, false
	}
	return table, true
}

@(private)
read_importers :: proc(reader: ^Reader, root: json.Object) -> []Importer {
	table, present := read_object(reader, root, "importers", "importers")
	if !present {
		return nil
	}
	keys := sorted_keys(table, reader.allocator)
	importers := make([]Importer, len(keys), reader.allocator)
	for extension, index in keys {
		name, is_string := table[extension].(json.String)
		if !is_string {
			fail(reader, "importers.%s must be a string", extension)
			return nil
		}
		if strings.contains_rune(extension, '.') || strings.to_lower(extension, reader.allocator) != extension {
			fail(reader, "importers: the extension %q must be lower case and without a dot", extension)
			return nil
		}
		if !slice.contains(KNOWN_IMPORTERS, string(name)) {
			fail(reader, "importers.%s: unknown importer %q, known importers: %s", extension, string(name), strings.join(KNOWN_IMPORTERS, ", ", reader.allocator))
			return nil
		}
		importers[index] = Importer{extension = extension, importer = string(name)}
	}
	return importers
}

@(private)
read_elements :: proc(reader: ^Reader, object: json.Object, path: string) -> []Element_Rule {
	table, present := read_object(reader, object, "elements", path)
	if !present {
		return nil
	}
	selectors := sorted_keys(table, reader.allocator)
	rules := make([]Element_Rule, len(selectors), reader.allocator)
	for selector, index in selectors {
		name, is_string := table[selector].(json.String)
		if !is_string {
			fail(reader, "%s.%s must be a role name", path, selector)
			return nil
		}
		if !valid_selector(selector) {
			fail(reader, "%s: invalid selector %q, use tag, .class or tag.class", path, selector)
			return nil
		}
		role, known := role_from_name(string(name))
		if !known {
			fail(reader, "%s.%s: unknown role %q", path, selector, string(name))
			return nil
		}
		rules[index] = Element_Rule{selector = selector, role = role}
	}
	return rules
}

// `tag`, `.class` or `tag.class`, with lower case tag names as the
// parser produces them.
valid_selector :: proc(selector: string) -> bool {
	dot := strings.index_byte(selector, '.')
	if dot < 0 {
		return valid_tag(selector) && selector != ""
	}
	tag := selector[:dot]
	class := selector[dot + 1:]
	if class == "" || strings.index_any(class, ". \t\n") >= 0 {
		return false
	}
	return valid_tag(tag)
}

@(private)
valid_tag :: proc(tag: string) -> bool {
	for character in tag {
		switch character {
		case 'a' ..= 'z', '0' ..= '9', '-', '_', ':':
		case:
			return false
		}
	}
	return true
}

@(private)
read_code_languages :: proc(reader: ^Reader, object: json.Object, path: string) -> (languages: []Code_Language, present: bool) {
	value, found := object["code_languages"]
	if !found {
		return nil, false
	}
	array, is_array := value.(json.Array)
	if !is_array {
		fail(reader, "%s must be an array of objects", path)
		return nil, false
	}
	languages = make([]Code_Language, len(array), reader.allocator)
	for item, index in array {
		entry, is_object := item.(json.Object)
		if !is_object {
			fail(reader, "%s[%d] must be an object", path, index)
			return nil, false
		}
		languages[index] = read_code_language(reader, entry, fmt.aprintf("%s[%d]", path, index, allocator = reader.allocator))
	}
	return languages, true
}

@(private)
read_code_language :: proc(reader: ^Reader, entry: json.Object, path: string) -> (language: Code_Language) {
	check_known_keys(reader, entry, fmt.aprintf("%s.", path, allocator = reader.allocator), {"language", "has_class", "contains"})
	name, has_name := entry["language"].(json.String)
	if !has_name || name == "" {
		fail(reader, "%s.language must be a non-empty string", path)
		return {}
	}
	language.language = string(name)
	if value, present := entry["has_class"]; present {
		class, is_string := value.(json.String)
		if !is_string || class == "" {
			fail(reader, "%s.has_class must be a non-empty string", path)
			return {}
		}
		language.has_class = string(class)
	}
	if value, present := entry["contains"]; present {
		language.contains = read_string_list(reader, value, fmt.aprintf("%s.contains", path, allocator = reader.allocator))
		if len(language.contains) == 0 {
			fail(reader, "%s.contains must list at least one string", path)
		}
	}
	return language
}

@(private)
read_string_list :: proc(reader: ^Reader, value: json.Value, path: string) -> []string {
	array, is_array := value.(json.Array)
	if !is_array {
		fail(reader, "%s must be an array of strings", path)
		return nil
	}
	items := make([]string, len(array), reader.allocator)
	for item, index in array {
		text, is_string := item.(json.String)
		if !is_string {
			fail(reader, "%s must be an array of strings", path)
			return nil
		}
		items[index] = string(text)
	}
	return items
}

@(private)
read_books :: proc(reader: ^Reader, root: json.Object) -> []Book {
	table, present := read_object(reader, root, "books", "books")
	if !present {
		return nil
	}
	slugs := sorted_keys(table, reader.allocator)
	books := make([]Book, len(slugs), reader.allocator)
	for slug, index in slugs {
		path := fmt.aprintf("books.%s", slug, allocator = reader.allocator)
		entry, is_object := table[slug].(json.Object)
		if !is_object {
			fail(reader, "%s must be an object", path)
			return nil
		}
		if !valid_slug(slug) {
			fail(reader, "books: %q is not a usable directory name", slug)
			return nil
		}
		check_known_keys(reader, entry, fmt.aprintf("%s.", path, allocator = reader.allocator), {"match", "elements", "code_languages"})
		book := Book {
			slug = slug,
		}
		if value, has_match := entry["match"]; has_match {
			book.match = read_string_list(reader, value, fmt.aprintf("%s.match", path, allocator = reader.allocator))
		}
		book.elements = read_elements(reader, entry, fmt.aprintf("%s.elements", path, allocator = reader.allocator))
		book.code_languages, book.has_code_languages = read_code_languages(reader, entry, fmt.aprintf("%s.code_languages", path, allocator = reader.allocator))
		books[index] = book
	}
	return books
}

// A slug names a directory in the library. Names starting with a dot
// are reserved for the importer's temporary directories.
valid_slug :: proc(slug: string) -> bool {
	if slug == "" || len(slug) > 200 || slug[0] == '.' {
		return false
	}
	for character in slug {
		if character == '/' || character == '\\' || character < ' ' || character == utf8.RUNE_ERROR {
			return false
		}
	}
	return true
}

// The books entry whose `match` fits the source file name. found=false
// with ok=true when none fits. Two fitting entries are an error.
find_book :: proc(config: Config, file_name: string, allocator := context.allocator) -> (book: Book, found: bool, message: string, ok: bool) {
	for candidate in config.books {
		if !matches_any(candidate.match, file_name) {
			continue
		}
		if found {
			return {}, false, fmt.aprintf("%s matches the books entries %q and %q, only one may match", file_name, book.slug, candidate.slug, allocator = allocator), false
		}
		book = candidate
		found = true
	}
	return book, found, "", true
}

@(private)
matches_any :: proc(patterns: []string, name: string) -> bool {
	for pattern in patterns {
		if glob_match(pattern, name) {
			return true
		}
	}
	return false
}

// `*` matches any run of characters, `?` any one character.
glob_match :: proc(pattern: string, name: string) -> bool {
	pattern_index, name_index := 0, 0
	star_pattern, star_name := -1, 0
	for name_index < len(name) {
		if pattern_index < len(pattern) && pattern[pattern_index] == '*' {
			star_pattern = pattern_index
			star_name = name_index
			pattern_index += 1
			continue
		}
		if pattern_index < len(pattern) {
			wanted, wanted_width := utf8.decode_rune_in_string(pattern[pattern_index:])
			actual, actual_width := utf8.decode_rune_in_string(name[name_index:])
			if wanted == '?' || wanted == actual {
				pattern_index += wanted_width
				name_index += actual_width
				continue
			}
		}
		if star_pattern < 0 {
			return false
		}
		_, skipped_width := utf8.decode_rune_in_string(name[star_name:])
		star_name += skipped_width
		name_index = star_name
		pattern_index = star_pattern + 1
	}
	for pattern_index < len(pattern) && pattern[pattern_index] == '*' {
		pattern_index += 1
	}
	return pattern_index == len(pattern)
}

// The rules for a source: the top level elements with the book's merged
// over them, and the book's code_languages when it has its own.
rules_for :: proc(config: Config, book: Book, has_book: bool, allocator := context.allocator) -> Rules {
	rules := Rules {
		elements       = make(map[string]Role, allocator),
		code_languages = config.code_languages,
	}
	for rule in config.elements {
		rules.elements[rule.selector] = rule.role
	}
	if !has_book {
		return rules
	}
	for rule in book.elements {
		rules.elements[rule.selector] = rule.role
	}
	if book.has_code_languages {
		rules.code_languages = book.code_languages
	}
	return rules
}

@(private)
MAX_SLUG_LENGTH :: 100

// Lower case letters and digits, every other run of characters becomes
// one dash. "book" when nothing is left.
slug_from_title :: proc(title: string, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	pending_dash := false
	for character in title {
		if !unicode.is_letter(character) && !unicode.is_digit(character) {
			pending_dash = true
			continue
		}
		if strings.builder_len(builder) + 5 > MAX_SLUG_LENGTH {
			break
		}
		if pending_dash && strings.builder_len(builder) > 0 {
			strings.write_byte(&builder, '-')
		}
		pending_dash = false
		strings.write_rune(&builder, unicode.to_lower(character))
	}
	if strings.builder_len(builder) == 0 {
		return "book"
	}
	return strings.to_string(builder)
}

importer_for :: proc(config: Config, extension: string) -> (importer: string, found: bool) {
	for entry in config.importers {
		if entry.extension == extension {
			return entry.importer, true
		}
	}
	return "", false
}
