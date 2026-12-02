package xhtml

import "core:mem/virtual"
import "core:strings"
import "core:testing"

@(private = "file")
begin_arena :: proc(t: ^testing.T, arena: ^virtual.Arena) {
	testing.expect_value(t, virtual.arena_init_growing(arena), nil)
}

// Renders the tree compactly: elements as name(children), text quoted.
@(private = "file")
outline :: proc(document: Document, index: int, builder: ^strings.Builder) {
	node := document.nodes[index]
	if node.kind == .Text {
		strings.write_quoted_string(builder, node.text)
		return
	}
	if index != ROOT {
		strings.write_string(builder, node.name)
	}
	strings.write_byte(builder, '(')
	for child, position in node.children {
		if position > 0 {
			strings.write_byte(builder, ' ')
		}
		outline(document, child, builder)
	}
	strings.write_byte(builder, ')')
}

@(private = "file")
outline_of :: proc(source: string) -> string {
	document := parse(source)
	builder := strings.builder_make()
	outline(document, ROOT, &builder)
	return strings.to_string(builder)
}

@(test)
keeps_whitespace_in_code_blocks :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	document := parse("<pre>\n\n    indented\n\n\ttab <b>bold</b>  \n</pre>")
	builder := strings.builder_make()
	write_text_content(document, ROOT, &builder)
	testing.expect_value(t, strings.to_string(builder), "\n\n    indented\n\n\ttab bold  \n")
}

@(test)
keeps_mixed_content_in_order :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, outline_of("<p>one <em>two</em> three <b>four</b>five</p>"), `(p("one " em("two") " three " b("four") "five"))`)
	testing.expect_value(t, outline_of("<p><em>a</em> <em>b</em></p>"), `(p(em("a") " " em("b")))`)
}

@(test)
reads_attributes_in_every_form :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	document := parse(`<P Class='a  b' id="x&amp;y" data-n=3 hidden title="first" title="second">t</P>`)
	element := document.nodes[document.nodes[ROOT].children[0]]
	testing.expect_value(t, element.name, "p")
	class, _ := attribute(element, "class")
	testing.expect_value(t, class, "a  b")
	id, _ := attribute(element, "id")
	testing.expect_value(t, id, "x&y")
	number, _ := attribute(element, "data-n")
	testing.expect_value(t, number, "3")
	_, hidden := attribute(element, "hidden")
	testing.expect(t, hidden)
	title, _ := attribute(element, "title")
	testing.expect_value(t, title, "first")
	testing.expect(t, has_class(element, "b"))
	testing.expect(t, !has_class(element, "c"))
}

@(test)
normalizes_whitespace_in_attribute_values :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	document := parse("<a href=\"one\ntwo\tthree\r\nfour\rfive&#10;six&#9;seven\" title='a  b'>t</a>")
	element := document.nodes[document.nodes[ROOT].children[0]]
	href, _ := attribute(element, "href")
	testing.expect_value(t, href, "one two three four five six seven")
	title, _ := attribute(element, "title")
	testing.expect_value(t, title, "a  b")
}

@(test)
skips_a_doctype_with_an_internal_subset :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	source := "<!DOCTYPE html [\n<!ENTITY a \"x > y\">\n<!-- a ] > comment -->\n]><p>t</p>"
	testing.expect_value(t, outline_of(source), `(p("t"))`)
	testing.expect_value(t, outline_of("<!DOCTYPE html [ <!ENTITY a 'never closed'"), `()`)
	testing.expect_value(t, outline_of("<!DOCTYPE html PUBLIC \"-//a [b]//EN\" \"x\"><p>u</p>"), `(p("u"))`)
}

@(test)
decodes_entities :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, decode_entities("a&nbsp;b &amp; c &#x41;&#66; &lt;&gt;&quot;&apos;"), "a b & c AB <>\"'")
	testing.expect_value(t, decode_entities("&unknown; & &amp &#0; &#xD800;"), "&unknown; & &amp � �")
	testing.expect_value(t, decode_entities("&mdash;&hellip;&#96;"), "—…`")
	testing.expect_value(t, decode_entities("plain"), "plain")
}

@(test)
skips_comments_declarations_and_instructions :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	source := "<?xml version='1.0'?>\n<!DOCTYPE html>\n<html><!-- a <b> comment --><p>x<![CDATA[<raw> & ]]>y</p></html>"
	testing.expect_value(t, outline_of(source), `("\n" "\n" html(p("x" "<raw> & " "y")))`)
}

@(test)
handles_void_raw_and_unbalanced_elements :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, outline_of("<p>a<br>b<img src=x>c</p>"), `(p("a" br() "b" img() "c"))`)
	testing.expect_value(t, outline_of("<script>if (a < b) { x = '</p>' }</script><p>t</p>"), `(script("if (a < b) { x = '</p>' }") p("t"))`)
	testing.expect_value(t, outline_of("<div><p>open</div>after"), `(div(p("open")) "after")`)
	testing.expect_value(t, outline_of("</span>text</p>"), `("text")`)
	testing.expect_value(t, outline_of("a < b <3 c"), `("a " "<" " b " "<" "3 c")`)
	testing.expect_value(t, outline_of("<p>line\r\nnext\rlast</p>"), `(p("line\nnext\nlast"))`)
}

@(test)
every_prefix_of_a_document_parses :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	source := `<?xml version="1.0"?><!DOCTYPE html><html><head><style>p{}</style></head><body><p class='x' id="y">a &amp; b<!-- c --><![CDATA[d]]><br/><img src="i.png" alt='e'/></p><pre>  f
</pre></body></html>`
	for length in 0 ..= len(source) {
		document := parse(source[:length])
		testing.expect(t, len(document.nodes) >= 1)
	}
}

@(test)
nesting_depth_is_bounded :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	document := parse(strings.concatenate({strings.repeat("<b>", 100_000), "deep text"}))
	depth := 0
	index := ROOT
	for len(document.nodes[index].children) > 0 {
		index = document.nodes[index].children[0]
		depth += 1
	}
	testing.expect(t, depth <= MAX_DEPTH + 1)
	builder := strings.builder_make()
	write_text_content(document, ROOT, &builder)
	testing.expect_value(t, strings.to_string(builder), "deep text")
}

@(test)
finds_elements_by_local_name :: proc(t: ^testing.T) {
	arena: virtual.Arena
	begin_arena(t, &arena)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	document := parse(`<opf:package><opf:metadata><dc:title>T</dc:title></opf:metadata></opf:package>`)
	title := find_element(document, ROOT, "title")
	testing.expect(t, title > 0)
	testing.expect_value(t, document.nodes[title].name, "dc:title")
	testing.expect_value(t, find_element(document, ROOT, "spine"), -1)
	testing.expect_value(t, local_name("plain"), "plain")
}
