package xhtml

// A lenient XHTML (and plain XML) parser that builds an element tree
// and keeps every character of text as written, whitespace included.
// core:encoding/xml trims the whitespace around each text run, which
// loses the indentation of code blocks and the spaces between inline
// elements, so this package has its own small tokenizer. Malformed
// markup never fails: the result is the best effort tree.

import "core:encoding/entity"
import "core:strings"
import "core:unicode/utf8"

Node_Kind :: enum {
	Element,
	Text,
}

Attribute :: struct {
	name:  string,
	value: string, // entities decoded
}

Node :: struct {
	kind:       Node_Kind,
	name:       string, // lower case tag name, prefix included ("epub:switch")
	attributes: []Attribute,
	text:       string, // text nodes only, entities decoded
	parent:     int,
	children:   [dynamic]int, // indices into Document.nodes
}

// nodes[0] is a synthetic root element without a name.
Document :: struct {
	nodes: [dynamic]Node,
}

ROOT :: 0

// Elements that never have content, even without "/>".
@(private)
VOID_ELEMENTS :: []string{"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}

// Elements whose content is raw text up to the matching end tag.
@(private)
RAW_TEXT_ELEMENTS :: []string{"script", "style"}

// The longest entity name in the core table is 31 bytes, numeric ones
// are shorter.
@(private)
MAX_ENTITY_LENGTH :: 40

@(private)
BYTE_ORDER_MARK :: "\xef\xbb\xbf"

// Elements opened deeper than this get no children of their own, so
// the procedures that walk the tree recursively have a bounded depth
// even for markup that never closes its tags.
MAX_DEPTH :: 256

@(private)
Parser :: struct {
	source:   string,
	position: int,
	document: ^Document,
	stack:    [dynamic]int, // open elements, the root at the bottom
}

parse :: proc(source: string, allocator := context.allocator) -> Document {
	context.allocator = allocator
	document := Document {
		nodes = make([dynamic]Node),
	}
	append(&document.nodes, Node{kind = .Element, children = make([dynamic]int)})
	parser := Parser {
		source   = normalize_line_endings(strings.trim_prefix(source, BYTE_ORDER_MARK)),
		document = &document,
		stack    = make([dynamic]int),
	}
	defer delete(parser.stack)
	append(&parser.stack, ROOT)
	for parser.position < len(parser.source) {
		if parser.source[parser.position] == '<' {
			parse_markup(&parser)
		} else {
			parse_text(&parser)
		}
	}
	return document
}

// XML turns every line ending into a single newline before parsing.
@(private)
normalize_line_endings :: proc(source: string) -> string {
	if strings.index_byte(source, '\r') < 0 {
		return source
	}
	without_pairs, _ := strings.replace_all(source, "\r\n", "\n")
	normalized, _ := strings.replace_all(without_pairs, "\r", "\n")
	return normalized
}

@(private)
current_parent :: proc(parser: ^Parser) -> int {
	return parser.stack[len(parser.stack) - 1]
}

@(private)
add_node :: proc(parser: ^Parser, node: Node) -> int {
	nodes := &parser.document.nodes
	index := len(nodes)
	parent := current_parent(parser)
	stored := node
	stored.parent = parent
	append(nodes, stored)
	append(&nodes[parent].children, index)
	return index
}

@(private)
add_text :: proc(parser: ^Parser, text: string) {
	if len(text) > 0 {
		add_node(parser, Node{kind = .Text, text = text})
	}
}

@(private)
parse_text :: proc(parser: ^Parser) {
	rest := parser.source[parser.position:]
	end := strings.index_byte(rest, '<')
	if end < 0 {
		end = len(rest)
	}
	add_text(parser, decode_entities(rest[:end]))
	parser.position += end
}

@(private)
parse_markup :: proc(parser: ^Parser) {
	rest := parser.source[parser.position:]
	switch {
	case strings.has_prefix(rest, "<!--"):
		skip_past(parser, 4, "-->")
	case strings.has_prefix(rest, "<![CDATA["):
		content_start := parser.position + len("<![CDATA[")
		end := strings.index(parser.source[content_start:], "]]>")
		if end < 0 {
			add_text(parser, parser.source[content_start:])
			parser.position = len(parser.source)
			return
		}
		add_text(parser, parser.source[content_start:][:end])
		parser.position = content_start + end + len("]]>")
	case len(rest) >= len("<!doctype") && strings.equal_fold(rest[:len("<!doctype")], "<!doctype"):
		skip_doctype(parser)
	case strings.has_prefix(rest, "<!"):
		skip_past(parser, 2, ">")
	case strings.has_prefix(rest, "<?"):
		skip_past(parser, 2, "?>")
	case strings.has_prefix(rest, "</"):
		parse_end_tag(parser)
	case len(rest) > 1 && is_name_start(rest[1]):
		parse_start_tag(parser)
	case:
		add_text(parser, "<")
		parser.position += 1
	}
}

// Moves past the next `terminator` after `offset`, or to the end.
@(private)
skip_past :: proc(parser: ^Parser, offset: int, terminator: string) {
	start := min(parser.position + offset, len(parser.source))
	end := strings.index(parser.source[start:], terminator)
	if end < 0 {
		parser.position = len(parser.source)
		return
	}
	parser.position = start + end + len(terminator)
}

// Moves past a DOCTYPE. Its internal subset in brackets holds
// declarations of its own, whose '>' do not end the DOCTYPE, and quoted
// strings or comments may hold '>' and brackets, so the end is the first
// '>' outside all of them.
@(private)
skip_doctype :: proc(parser: ^Parser) {
	source := parser.source
	position := parser.position + len("<!doctype")
	depth := 0
	for position < len(source) {
		character := source[position]
		skip_to := ""
		switch {
		case character == '"':
			skip_to = "\""
		case character == '\'':
			skip_to = "'"
		case depth > 0 && strings.has_prefix(source[position:], "<!--"):
			skip_to = "-->"
		case character == '[':
			depth += 1
		case character == ']':
			depth = max(depth - 1, 0)
		case character == '>' && depth == 0:
			parser.position = position + 1
			return
		}
		if skip_to == "" {
			position += 1
			continue
		}
		start := position + 1
		end := strings.index(source[start:], skip_to)
		if end < 0 {
			break
		}
		position = start + end + len(skip_to)
	}
	parser.position = len(source)
}

@(private)
is_name_start :: proc(character: byte) -> bool {
	switch character {
	case 'a' ..= 'z', 'A' ..= 'Z', '_', ':':
		return true
	}
	return character >= 0x80
}

@(private)
is_space :: proc(character: byte) -> bool {
	switch character {
	case ' ', '\t', '\n', '\r', '\f':
		return true
	}
	return false
}

@(private)
skip_spaces :: proc(parser: ^Parser) {
	for parser.position < len(parser.source) && is_space(parser.source[parser.position]) {
		parser.position += 1
	}
}

// Reads up to whitespace, '/', '>', '=' or the end.
@(private)
read_name :: proc(parser: ^Parser) -> string {
	start := parser.position
	for parser.position < len(parser.source) {
		character := parser.source[parser.position]
		if is_space(character) || character == '/' || character == '>' || character == '=' {
			break
		}
		parser.position += 1
	}
	return parser.source[start:parser.position]
}

@(private)
parse_start_tag :: proc(parser: ^Parser) {
	parser.position += 1
	name := strings.to_lower(read_name(parser))
	attributes := make([dynamic]Attribute)
	self_closing := false
	for {
		skip_spaces(parser)
		if parser.position >= len(parser.source) {
			break
		}
		rest := parser.source[parser.position:]
		if rest[0] == '>' {
			parser.position += 1
			break
		}
		if strings.has_prefix(rest, "/>") {
			self_closing = true
			parser.position += 2
			break
		}
		if rest[0] == '/' || rest[0] == '=' {
			parser.position += 1
			continue
		}
		attribute := parse_attribute(parser)
		if attribute.name != "" && !has_attribute(attributes[:], attribute.name) {
			append(&attributes, attribute)
		}
	}
	index := add_node(parser, Node{kind = .Element, name = name, attributes = attributes[:], children = make([dynamic]int)})
	if self_closing || contains(VOID_ELEMENTS, name) || len(parser.stack) >= MAX_DEPTH {
		return
	}
	if contains(RAW_TEXT_ELEMENTS, name) {
		parse_raw_text(parser, index, name)
		return
	}
	append(&parser.stack, index)
}

@(private)
parse_attribute :: proc(parser: ^Parser) -> Attribute {
	name := strings.to_lower(read_name(parser))
	if name == "" {
		// A stray quote or similar: step over it.
		parser.position += 1
		return {}
	}
	skip_spaces(parser)
	if parser.position >= len(parser.source) || parser.source[parser.position] != '=' {
		return Attribute{name = name}
	}
	parser.position += 1
	skip_spaces(parser)
	return Attribute{name = name, value = spaces_for_line_breaks(decode_entities(read_attribute_value(parser)))}
}

// XML attribute value normalization turns tabs and line breaks into
// spaces. Character references are included here too: a line break in
// an href or an alt text would otherwise split a heading or a table row
// over two lines of the book while the line numbers count one.
@(private)
spaces_for_line_breaks :: proc(value: string) -> string {
	if strings.index_any(value, "\t\n\r") < 0 {
		return value
	}
	bytes := transmute([]byte)strings.clone(value)
	for &character in bytes {
		if character == '\t' || character == '\n' || character == '\r' {
			character = ' '
		}
	}
	return string(bytes)
}

@(private)
read_attribute_value :: proc(parser: ^Parser) -> string {
	if parser.position >= len(parser.source) {
		return ""
	}
	quote := parser.source[parser.position]
	if quote == '"' || quote == '\'' {
		start := parser.position + 1
		end := strings.index_byte(parser.source[start:], quote)
		if end < 0 {
			parser.position = len(parser.source)
			return parser.source[start:]
		}
		parser.position = start + end + 1
		return parser.source[start:][:end]
	}
	start := parser.position
	for parser.position < len(parser.source) {
		character := parser.source[parser.position]
		if is_space(character) || character == '>' {
			break
		}
		parser.position += 1
	}
	return parser.source[start:parser.position]
}

@(private)
parse_raw_text :: proc(parser: ^Parser, element: int, name: string) {
	closing := strings.concatenate({"</", name})
	defer delete(closing)
	start := parser.position
	end := index_ignoring_case(parser.source[start:], closing)
	if end < 0 {
		end = len(parser.source) - start
	}
	append(&parser.stack, element)
	add_text(parser, parser.source[start:][:end])
	pop(&parser.stack)
	parser.position = start + end
	if parser.position < len(parser.source) {
		skip_past(parser, 0, ">")
	}
}

@(private)
index_ignoring_case :: proc(text: string, pattern: string) -> int {
	for start in 0 ..= len(text) - len(pattern) {
		if strings.equal_fold(text[start:][:len(pattern)], pattern) {
			return start
		}
	}
	return -1
}

// Closes the innermost open element of that name and everything opened
// inside it. An end tag that matches nothing open is ignored.
@(private)
parse_end_tag :: proc(parser: ^Parser) {
	parser.position += 2
	name := strings.to_lower(read_name(parser))
	defer delete(name)
	skip_past(parser, 0, ">")
	nodes := parser.document.nodes[:]
	for depth := len(parser.stack) - 1; depth > 0; depth -= 1 {
		if nodes[parser.stack[depth]].name == name {
			resize(&parser.stack, depth)
			return
		}
	}
}

@(private)
contains :: proc(list: []string, name: string) -> bool {
	for item in list {
		if item == name {
			return true
		}
	}
	return false
}

@(private)
has_attribute :: proc(attributes: []Attribute, name: string) -> bool {
	for attribute in attributes {
		if attribute.name == name {
			return true
		}
	}
	return false
}

// Decodes `&name;`, `&#123;` and `&#x7b;`. Anything that is not a known
// entity stays as written. Returns `text` itself when there is nothing
// to decode.
decode_entities :: proc(text: string, allocator := context.allocator) -> string {
	if strings.index_byte(text, '&') < 0 {
		return text
	}
	builder := strings.builder_make(0, len(text), allocator)
	rest := text
	for len(rest) > 0 {
		ampersand := strings.index_byte(rest, '&')
		if ampersand < 0 {
			strings.write_string(&builder, rest)
			break
		}
		strings.write_string(&builder, rest[:ampersand])
		rest = rest[ampersand:]
		consumed := write_entity(&builder, rest)
		if consumed == 0 {
			strings.write_byte(&builder, '&')
			consumed = 1
		}
		rest = rest[consumed:]
	}
	return strings.to_string(builder)
}

// Writes the character of the entity at the start of `text` and
// returns its length, or 0 when it is not an entity.
@(private)
write_entity :: proc(builder: ^strings.Builder, text: string) -> int {
	search := text[:min(len(text), MAX_ENTITY_LENGTH)]
	semicolon := strings.index_byte(search, ';')
	if semicolon < 2 {
		return 0
	}
	decoded, rune_count, ok := entity.xml_decode_entity(text[1:semicolon])
	if !ok {
		return 0
	}
	for index in 0 ..< rune_count {
		strings.write_rune(builder, valid_rune(decoded[index]))
	}
	return semicolon + 1
}

@(private)
valid_rune :: proc(character: rune) -> rune {
	if character == 0 || (character >= 0xd800 && character <= 0xdfff) || character > utf8.MAX_RUNE {
		return utf8.RUNE_ERROR
	}
	return character
}

attribute :: proc(node: Node, name: string) -> (value: string, found: bool) {
	for candidate in node.attributes {
		if candidate.name == name {
			return candidate.value, true
		}
	}
	return "", false
}

// True when the class attribute lists `class`.
has_class :: proc(node: Node, class: string) -> bool {
	classes, _ := attribute(node, "class")
	for candidate in strings.fields_iterator(&classes) {
		if candidate == class {
			return true
		}
	}
	return false
}

// The name without its namespace prefix: "opf:item" becomes "item".
local_name :: proc(name: string) -> string {
	colon := strings.last_index_byte(name, ':')
	return name[colon + 1:]
}

// Appends the text of every descendant of `index` in document order.
write_text_content :: proc(document: Document, index: int, builder: ^strings.Builder) {
	node := document.nodes[index]
	if node.kind == .Text {
		strings.write_string(builder, node.text)
		return
	}
	for child in node.children {
		write_text_content(document, child, builder)
	}
}

// The first element in document order below `index` whose local name
// is `name`, or -1.
find_element :: proc(document: Document, index: int, name: string) -> int {
	for child in document.nodes[index].children {
		node := document.nodes[child]
		if node.kind != .Element {
			continue
		}
		if local_name(node.name) == name {
			return child
		}
		if found := find_element(document, child, name); found >= 0 {
			return found
		}
	}
	return -1
}
