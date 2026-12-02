package markdown

// Converts the documents of a source into one book: Markdown text,
// table of contents, anchors, the images to extract, and what the
// rules did not cover. Links need the ids of every document before any
// is written, so the ids are collected in a first pass over the trees.

import "base:runtime"
import "core:fmt"
import "core:slice"
import "core:strings"
import "bookshelf:config"
import "bookshelf:xhtml"

Chapter :: struct {
	document_name: string, // the source file name without its extension
	path:          string, // the archive path, for resolving relative links
	document:      xhtml.Document,
}

Image_Reference :: struct {
	source_path: string, // archive path
	file_name:   string, // the name under images/
}

Selector_Count :: struct {
	selector: string,
	count:    int,
}

Book :: struct {
	markdown:   string,
	line_count: int,
	toc:        []Toc_Entry,
	anchors:    []Anchor,
	images:     []Image_Reference, // in order of first use
	unmatched:  []Selector_Count, // most frequent first
	warnings:   []string,
}

@(private)
Link_Index :: struct {
	documents: map[string]string, // archive path to document name
	anchors:   map[string]string, // anchor_key(document name, id) to the id written in the book
}

@(private)
Book_State :: struct {
	links:       Link_Index,
	images:      [dynamic]Image_Reference,
	image_names: map[string]string, // archive path to file name
	used_names:  map[string]bool,
	unmatched:   map[string]int,
	warnings:    [dynamic]string,
}

convert_book :: proc(chapters: []Chapter, rules: config.Rules, allocator := context.allocator) -> Book {
	context.allocator = allocator
	rules := rules
	state := Book_State {
		links       = build_link_index(chapters),
		images      = make([dynamic]Image_Reference),
		image_names = make(map[string]string),
		used_names  = make(map[string]bool),
		unmatched   = make(map[string]int),
		warnings    = make([dynamic]string),
	}
	emitter := emitter_make()
	for &chapter in chapters {
		convert_chapter(&chapter, &rules, &emitter, &state, allocator)
	}
	last_line := max(emitter.line_count, 1)
	for id in emitter.pending_anchors {
		append(&emitter.anchors, Anchor{line = last_line, id = id})
	}
	return Book {
		markdown = strings.to_string(emitter.builder),
		line_count = emitter.line_count,
		toc = emitter.toc[:],
		anchors = emitter.anchors[:],
		images = state.images[:],
		unmatched = sorted_unmatched(state.unmatched),
		warnings = state.warnings[:],
	}
}

@(private)
convert_chapter :: proc(chapter: ^Chapter, rules: ^config.Rules, emitter: ^Emitter, state: ^Book_State, allocator: runtime.Allocator) {
	ambient := inline_make(.Paragraph, allocator)
	converter := Converter {
		allocator = allocator,
		rules     = rules,
		emitter   = emitter,
		book      = state,
		chapter   = chapter,
		document  = &chapter.document,
		inline    = &ambient,
		lists     = make([dynamic]List_State, allocator),
		seen_ids  = make(map[string]bool, allocator),
	}
	append(&emitter.pending_anchors, strings.concatenate({chapter.document_name, "/"}, allocator))
	walk_children(&converter, xhtml.ROOT)
	flush_inline(&converter)
	flush_heading_prefix(&converter)
}

@(private)
anchor_key :: proc(document_name: string, id: string, allocator := context.allocator) -> string {
	key, _ := strings.concatenate({document_name, "\x00", id}, allocator)
	return key
}

// An id that two documents share is qualified with the document name,
// everywhere it is written.
@(private)
build_link_index :: proc(chapters: []Chapter) -> Link_Index {
	index := Link_Index {
		documents = make(map[string]string),
		anchors   = make(map[string]string),
	}
	ids_per_chapter := make([][]string, len(chapters))
	usage := make(map[string]int)
	for chapter, chapter_index in chapters {
		index.documents[chapter.path] = chapter.document_name
		ids_per_chapter[chapter_index] = collect_ids(chapter.document)
		for id in ids_per_chapter[chapter_index] {
			usage[id] += 1
		}
	}
	for chapter, chapter_index in chapters {
		for id in ids_per_chapter[chapter_index] {
			written := id
			if usage[id] > 1 {
				written = strings.concatenate({chapter.document_name, "/", id})
			}
			index.anchors[anchor_key(chapter.document_name, id)] = written
		}
	}
	return index
}

// The distinct ids of a document.
@(private)
collect_ids :: proc(document: xhtml.Document) -> []string {
	seen := make(map[string]bool)
	ids := make([dynamic]string)
	for node in document.nodes {
		if node.kind != .Element {
			continue
		}
		id, found := xhtml.attribute(node, "id")
		if found && id != "" && !seen[id] {
			seen[id] = true
			append(&ids, id)
		}
	}
	return ids[:]
}

// Rewrites a link into the book to "#<id>". Other targets stay as they
// are; a target that should be in the book but is not gets a warning.
@(private)
resolve_link :: proc(converter: ^Converter, href: string) -> string {
	if is_external(href) {
		return href
	}
	links := &converter.book.links
	chapter := converter.chapter
	path, fragment := split_href(href)
	document_name := chapter.document_name
	if path != "" {
		archive_path := resolve_relative(directory_of(chapter.path), percent_decode(path, converter.allocator), converter.allocator)
		name, found := links.documents[archive_path]
		if !found {
			warn_unresolved(converter, href)
			return href
		}
		document_name = name
	}
	if fragment == "" {
		return strings.concatenate({"#", document_name, "/"}, converter.allocator)
	}
	id := percent_decode(fragment, converter.allocator)
	written, known := links.anchors[anchor_key(document_name, id, converter.allocator)]
	if !known {
		warn_unresolved(converter, href)
		return href
	}
	return strings.concatenate({"#", written}, converter.allocator)
}

@(private)
warn_unresolved :: proc(converter: ^Converter, href: string) {
	append(&converter.book.warnings, fmt.aprintf("%s: link target %q is not in the book", converter.chapter.document_name, href, allocator = converter.allocator))
}

// Images keep their file name; a second image with the same name from
// another directory gets a number.
@(private)
image_file_name :: proc(state: ^Book_State, archive_path: string) -> string {
	if name, found := state.image_names[archive_path]; found {
		return name
	}
	base := base_name(archive_path)
	if base == "" {
		base = "image"
	}
	candidate := base
	stem, extension := split_extension(base)
	for number := 2; state.used_names[candidate]; number += 1 {
		candidate = fmt.aprintf("%s-%d%s", stem, number, extension)
	}
	state.used_names[candidate] = true
	state.image_names[archive_path] = candidate
	append(&state.images, Image_Reference{source_path = archive_path, file_name = candidate})
	return candidate
}

@(private)
split_extension :: proc(name: string) -> (stem: string, extension: string) {
	dot := strings.last_index_byte(name, '.')
	if dot <= 0 {
		return name, ""
	}
	return name[:dot], name[dot:]
}

@(private)
add_unmatched :: proc(state: ^Book_State, selector: string) {
	if _, found := state.unmatched[selector]; !found {
		state.unmatched[strings.clone(selector)] = 0
	}
	state.unmatched[selector] += 1
}

@(private)
sorted_unmatched :: proc(counts: map[string]int) -> []Selector_Count {
	result := make([]Selector_Count, len(counts))
	index := 0
	for selector, count in counts {
		result[index] = Selector_Count{selector, count}
		index += 1
	}
	slice.sort_by(result, proc(first, second: Selector_Count) -> bool {
		if first.count != second.count {
			return first.count > second.count
		}
		return first.selector < second.selector
	})
	return result
}

// One line per heading: depth, line, title, tab separated.
toc_tsv :: proc(entries: []Toc_Entry, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	for entry in entries {
		fmt.sbprintf(&builder, "%d\t%d\t%s\n", entry.depth, entry.line, tsv_field(entry.title, allocator))
	}
	return strings.to_string(builder)
}

// One line per link target: line, id, tab separated.
anchors_tsv :: proc(anchors: []Anchor, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	for anchor in anchors {
		fmt.sbprintf(&builder, "%d\t%s\n", anchor.line, tsv_field(anchor.id, allocator))
	}
	return strings.to_string(builder)
}

@(private)
tsv_field :: proc(text: string, allocator := context.allocator) -> string {
	if strings.index_any(text, "\t\n\r") < 0 {
		return text
	}
	builder := strings.builder_make(0, len(text), allocator)
	for character in text {
		switch character {
		case '\t', '\n', '\r':
			strings.write_byte(&builder, ' ')
		case:
			strings.write_rune(&builder, character)
		}
	}
	return strings.to_string(builder)
}

// Converts a single document, as the golden tests do.
convert_document :: proc(source: string, rules: config.Rules, allocator := context.allocator) -> Book {
	chapters := make([]Chapter, 1, allocator)
	chapters[0] = Chapter {
		document_name = "input",
		path          = "input.xhtml",
		document      = xhtml.parse(source, allocator),
	}
	return convert_book(chapters, rules, allocator)
}
