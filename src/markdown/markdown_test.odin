package markdown

import "core:mem/virtual"
import "core:strings"
import "core:testing"
import "bookshelf:config"
import "bookshelf:xhtml"

@(private = "file")
default_rules :: proc(t: ^testing.T, extra := "") -> config.Rules {
	loaded := []config.Loaded_Source{{config.Source{"test", .User}, extra}}
	resolved, message, ok := config.resolve(loaded, config.Environment{data_home = "/nowhere"})
	testing.expectf(t, ok, "configuration error: %s", message)
	return config.rules_for(resolved.config, {}, false)
}

@(private = "file")
chapter :: proc(name: string, path: string, source: string) -> Chapter {
	return Chapter{document_name = name, path = path, document = xhtml.parse(source)}
}

@(private = "file")
CHAPTER_ONE :: `<html><body>
<div class="number">Chapter 1</div>
<h1 id="intro">Opening</h1>
<p id="unique">A paragraph with a <a href="ch2.xhtml#intro">link to the second opening</a>.</p>
<span id="before-list"></span>
<ul><li>item</li></ul>
<h2>Second level</h2>
<p class="skipped"><a id="hidden-anchor"></a>Skipped text.</p>
<p>After the skipped part.</p>
</body></html>`

@(private = "file")
CHAPTER_TWO :: `<html><body>
<h1 id="intro">Second opening</h1>
<p>Links to <a href="ch1.xhtml#unique">a unique id</a>, <a href="ch1.xhtml">the first chapter</a>, <a href="#intro">here</a> and <a href="ch9.xhtml">nowhere</a>.</p>
<figure><img src="images/figure.png" alt="Figure"/></figure>
<pre><span class="k">code</span> block</pre>
<h3>Third level</h3>
</body></html>`

@(private = "file")
CHAPTER_THREE :: `<html><body>
<p>From a subdirectory to <a href="../ch1.xhtml#unique">the unique id</a>.</p>
<img src="../images/figure.png" alt="Same figure"/>
<h2 id="last">Last heading</h2>
<p id="trailing-id"></p>
</body></html>`

@(private = "file")
book_lines :: proc(book: Book) -> []string {
	lines := strings.split(book.markdown, "\n")
	return lines[:len(lines) - 1]
}

@(private = "file")
anchor_line :: proc(book: Book, id: string) -> int {
	for anchor in book.anchors {
		if anchor.id == id {
			return anchor.line
		}
	}
	return 0
}

@(test)
lines_of_toc_and_anchors_are_exact :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	rules := default_rules(t, `elements = { "div.number" = "heading_prefix", "p.skipped" = "skip" }`)
	chapters := []Chapter{chapter("ch1", "OEBPS/ch1.xhtml", CHAPTER_ONE), chapter("ch2", "OEBPS/ch2.xhtml", CHAPTER_TWO), chapter("ch3", "OEBPS/sub/ch3.xhtml", CHAPTER_THREE)}
	book := convert_book(chapters, rules)
	lines := book_lines(book)
	testing.expect_value(t, len(lines), book.line_count)

	expected_titles := []string{"Chapter 1: Opening", "Second level", "Second opening", "Third level", "Last heading"}
	testing.expect_value(t, len(book.toc), len(expected_titles))
	for entry, index in book.toc {
		testing.expect_value(t, entry.title, expected_titles[index])
		line := lines[entry.line - 1]
		hashes := strings.repeat("#", entry.depth)
		testing.expectf(t, strings.has_prefix(line, strings.concatenate({hashes, " "})), "toc line %d is %q", entry.line, line)
		testing.expectf(t, strings.has_suffix(line, entry.title), "toc line %d is %q, title %q", entry.line, line, entry.title)
	}

	// Document anchors sit on each chapter's first line.
	testing.expect_value(t, anchor_line(book, "ch1/"), 1)
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "ch2/") - 1], "# Second opening"))
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "ch3/") - 1], "From a subdirectory"))
	// A shared id is qualified, a unique one is not.
	testing.expect_value(t, anchor_line(book, "ch1/intro"), 1)
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "ch2/intro") - 1], "# Second opening"))
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "unique") - 1], "A paragraph"))
	testing.expect_value(t, anchor_line(book, "intro"), 0)
	// Ids of empty and skipped elements point at the next block.
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "before-list") - 1], "- item"))
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "hidden-anchor") - 1], "After the skipped part."))
	testing.expect(t, strings.has_prefix(lines[anchor_line(book, "last") - 1], "## Last heading"))
	// An id after the last block points at the last line.
	testing.expect_value(t, anchor_line(book, "trailing-id"), len(lines))

	testing.expect(t, strings.contains(book.markdown, "[link to the second opening](#ch2/intro)"))
	testing.expect(t, strings.contains(book.markdown, "[a unique id](#unique)"))
	testing.expect(t, strings.contains(book.markdown, "[the first chapter](#ch1/)"))
	testing.expect(t, strings.contains(book.markdown, "[here](#ch2/intro)"))
	testing.expect(t, strings.contains(book.markdown, "[nowhere](ch9.xhtml)"))
	testing.expect(t, strings.contains(book.markdown, "[the unique id](#unique)"))
	testing.expect_value(t, len(book.warnings), 1)
	if len(book.warnings) == 1 {
		testing.expect_value(t, book.warnings[0], `ch2: link target "ch9.xhtml" is not in the book`)
	}

	testing.expect_value(t, len(book.images), 1)
	if len(book.images) == 1 {
		testing.expect_value(t, book.images[0].source_path, "OEBPS/images/figure.png")
		testing.expect_value(t, book.images[0].file_name, "figure.png")
	}
	testing.expect(t, strings.contains(book.markdown, "![Same figure](images/figure.png)"))
}

@(private = "file")
expect_anchors :: proc(t: ^testing.T, book: Book, expected: []Anchor, location := #caller_location) {
	for wanted in expected {
		testing.expectf(t, anchor_line(book, wanted.id) == wanted.line, "anchor %s is on line %d, expected %d", wanted.id, anchor_line(book, wanted.id), wanted.line, loc = location)
	}
}

@(test)
note_label_comes_before_the_ids_of_its_first_block :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	rules := default_rules(t, `elements = { "div.aside" = "note" }`)
	source := `<div class="aside" id="note-one"><ul id="list"><li id="item">Item.</li></ul></div>
<div class="aside" id="note-two"><h3 id="heading">Heading</h3></div>`
	book := convert_document(source, rules)
	testing.expect_value(t, book.markdown, "> **Note:**\n>\n> - Item.\n\n> **Note:**\n>\n> ### Heading\n")
	expect_anchors(t, book, {{1, "note-one"}, {3, "list"}, {3, "item"}, {5, "note-two"}, {7, "heading"}})
	testing.expect_value(t, book.toc[0].line, 7)
}

@(test)
ids_inside_elements_that_drop_their_children_are_kept :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	rules := default_rules(t, `elements = { "span.picture" = "image", "span.break" = "line_break", "span.rule" = "rule" }`)
	source := `<p>Text <span class="picture" src="a.png" alt="A"><b id="in-image">x</b></span> more<span class="break"><b id="in-break">y</b></span>end.</p>
<span class="rule"><b id="in-rule">z</b></span>
<h2>Head <span class="picture" src="b.png" alt="B"><b id="in-heading-image">w</b></span></h2>
<table><tr><td>cell<span class="break"><b id="in-cell-break">v</b></span>end</td></tr></table>
<pre>code<span class="break"><b id="in-code-break">u</b></span>more</pre>`
	book := convert_document(source, rules)
	expected_markdown := "Text ![A](images/a.png) more\\\nend.\n\n---\n\n## Head ![B](images/b.png)\n\n| cell end |\n|----------|\n\n```\ncode\nmore\n```\n"
	testing.expect_value(t, book.markdown, expected_markdown)
	expect_anchors(t, book, {{1, "in-image"}, {1, "in-break"}, {4, "in-rule"}, {6, "in-heading-image"}, {8, "in-cell-break"}, {11, "in-code-break"}})
}

@(test)
reports_selectors_without_rules :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	source := `<html><body><div class="a b"><p>x</p></div><div><span>y</span></div><pre><span class="k">z</span></pre></body></html>`
	book := convert_document(source, default_rules(t))
	expected := []Selector_Count{{"div", 1}, {"div.a", 1}, {"div.b", 1}, {"html", 1}, {"body", 1}, {"span", 1}}
	testing.expect_value(t, len(book.unmatched), len(expected))
	for count in expected {
		found := false
		for actual in book.unmatched {
			if actual.selector == count.selector {
				found = true
				testing.expect_value(t, actual.count, count.count)
			}
		}
		testing.expectf(t, found, "%s missing from the report", count.selector)
	}
}

@(test)
writes_tab_separated_indexes :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	toc := toc_tsv({{1, 1, "Title"}, {2, 5, "Tab\there"}})
	testing.expect_value(t, toc, "1\t1\tTitle\n2\t5\tTab here\n")
	anchors := anchors_tsv({{1, "ch1/"}, {3, "id"}})
	testing.expect_value(t, anchors, "1\tch1/\n3\tid\n")
}

@(test)
resolves_paths_and_targets :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, resolve_relative("OEBPS/Text", "../Images/a.png"), "OEBPS/Images/a.png")
	testing.expect_value(t, resolve_relative("OEBPS", "./b.xhtml"), "OEBPS/b.xhtml")
	testing.expect_value(t, resolve_relative("", "../../c.xhtml"), "c.xhtml")
	testing.expect_value(t, resolve_relative("OEBPS", "/root.xhtml"), "root.xhtml")
	testing.expect_value(t, percent_decode("a%20b%2"), "a b%2")
	testing.expect_value(t, percent_decode("%zz"), "%zz")
	testing.expect(t, is_external("https://example.org"))
	testing.expect(t, is_external("mailto:x@example.org"))
	testing.expect(t, is_external("//example.org/x"))
	testing.expect(t, !is_external("chapter.xhtml#x"))
	testing.expect(t, !is_external("#x"))
	testing.expect(t, !is_external("1:2"))
	path, fragment := split_href("ch.xhtml?query=1#frag")
	testing.expect_value(t, path, "ch.xhtml")
	testing.expect_value(t, fragment, "frag")
	testing.expect_value(t, format_target("a b"), "<a b>")
	testing.expect_value(t, format_target("#id"), "#id")
}

@(test)
measures_display_width :: proc(t: ^testing.T) {
	testing.expect_value(t, display_width("abc"), 3)
	testing.expect_value(t, display_width("漢字"), 4)
	testing.expect_value(t, display_width("é"), 1)
	testing.expect_value(t, display_width(""), 0)
}

@(test)
inline_text_moves_spaces_out_of_markers :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	inline := inline_make(.Paragraph)
	inline_text(&inline, "  a")
	inline_push_marker(&inline, "*", "*")
	inline_text(&inline, " b ")
	inline_pop_marker(&inline)
	inline_text(&inline, "c d  ")
	markdown, plain := inline_take(&inline)
	testing.expect_value(t, markdown, "a *b* c d")
	testing.expect_value(t, plain, "a b c d")
}

@(test)
malformed_documents_convert_without_crashing :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	rules := default_rules(t)
	source := `<html><body><table><tr><td colspan="999999" rowspan="-3">x<td>y<table><caption>c</caption></table></tr><p>open <em>em <h2>head</em></h2> <ol><li>a<li>b</ol><blockquote><pre>z`
	for length in 0 ..= len(source) {
		book := convert_document(source[:length], rules)
		testing.expect(t, book.line_count >= 0)
	}
	deep := convert_document(strings.concatenate({strings.repeat("<blockquote><em>", 50_000), "deep"}), rules)
	testing.expect(t, strings.contains(deep.markdown, "deep"))
}
