package markdown

// Walks an XHTML tree and turns elements into Markdown by their role.
// The role of an element comes from the rules: `tag.class` wins over
// `.class`, which wins over `tag`; an element with several classes takes
// the first class in its class attribute that has a rule. An element
// without a rule is transparent and counted in the unmatched report.

import "base:runtime"
import "core:fmt"
import "core:strings"
import "bookshelf:config"
import "bookshelf:xhtml"

@(private)
List_State :: struct {
	ordered:       bool,
	next_number:   int,
	items_written: int, // items that produced output
}

@(private)
Table_State :: struct {
	rows:        [dynamic]Table_Row,
	current_row: int, // -1 before the first row
}

@(private)
Converter :: struct {
	allocator:      runtime.Allocator,
	rules:          ^config.Rules,
	emitter:        ^Emitter,
	book:           ^Book_State,
	chapter:        ^Chapter,
	document:       ^xhtml.Document,
	inline:         ^Inline, // where inline content goes now
	lists:          [dynamic]List_State,
	table:          ^Table_State, // nil outside a table
	flatten_depth:  int, // > 0 inside a cell, heading or caption: blocks become text
	heading_prefix: Heading_Prefix,
	seen_ids:       map[string]bool, // ids of this chapter already anchored
}

@(private)
Heading_Prefix :: struct {
	markdown: string,
	plain:    string,
}

// Finds the role of an element. `has_rule` is false for an element no
// selector matches.
role_of :: proc(rules: ^config.Rules, node: xhtml.Node) -> (role: config.Role, has_rule: bool) {
	classes, _ := xhtml.attribute(node, "class")
	buffer: [256]byte
	remaining := classes
	for class in strings.fields_iterator(&remaining) {
		if selector, fits := join_selector(buffer[:], node.name, class); fits {
			if found, present := rules.elements[selector]; present {
				return found, true
			}
		}
	}
	remaining = classes
	for class in strings.fields_iterator(&remaining) {
		if selector, fits := join_selector(buffer[:], "", class); fits {
			if found, present := rules.elements[selector]; present {
				return found, true
			}
		}
	}
	if found, present := rules.elements[node.name]; present {
		return found, true
	}
	return .Transparent, false
}

// Writes "tag.class" into `buffer` without allocating.
@(private)
join_selector :: proc(buffer: []byte, tag: string, class: string) -> (selector: string, fits: bool) {
	length := len(tag) + 1 + len(class)
	if length > len(buffer) {
		return "", false
	}
	copy(buffer, tag)
	buffer[len(tag)] = '.'
	copy(buffer[len(tag) + 1:], class)
	return string(buffer[:length]), true
}

@(private)
count_unmatched :: proc(converter: ^Converter, node: xhtml.Node) {
	classes, _ := xhtml.attribute(node, "class")
	remaining := classes
	counted := false
	for class in strings.fields_iterator(&remaining) {
		add_unmatched(converter.book, fmt.aprintf("%s.%s", node.name, class, allocator = converter.allocator))
		counted = true
	}
	if !counted {
		add_unmatched(converter.book, node.name)
	}
}

@(private)
register_id :: proc(converter: ^Converter, node: xhtml.Node) {
	id, found := xhtml.attribute(node, "id")
	if !found || id == "" || converter.seen_ids[id] {
		return
	}
	converter.seen_ids[id] = true
	if anchor, known := converter.book.links.anchors[anchor_key(converter.chapter.document_name, id, converter.allocator)]; known {
		append(&converter.emitter.pending_anchors, anchor)
	}
}

// Registers the ids of a subtree that produces no output, so links to
// them still land on the next block.
@(private)
register_subtree_ids :: proc(converter: ^Converter, index: int) {
	node := converter.document.nodes[index]
	if node.kind != .Element {
		return
	}
	register_id(converter, node)
	for child in node.children {
		register_subtree_ids(converter, child)
	}
}

@(private)
walk_children :: proc(converter: ^Converter, index: int) {
	for child in converter.document.nodes[index].children {
		walk_node(converter, child)
	}
}

@(private)
walk_node :: proc(converter: ^Converter, index: int) {
	node := converter.document.nodes[index]
	if node.kind == .Text {
		inline_text(converter.inline, node.text)
		return
	}
	role, has_rule := role_of(converter.rules, node)
	if !has_rule {
		count_unmatched(converter, node)
	}
	// Loose text before a block is a paragraph of its own and must not
	// take the block's anchor. A note that starts with anything but text
	// shows its label on a line of its own before that block, so the
	// label starts the note, and the block's id is registered after it.
	if converter.flatten_depth == 0 && starts_block(role) {
		flush_inline(converter)
		if !is_heading(role) && role != .Heading_Prefix {
			flush_heading_prefix(converter)
		}
		if role != .Paragraph && role != .Caption {
			emit_pending_note_label(converter.emitter)
		}
	}
	register_id(converter, node)
	if converter.flatten_depth > 0 {
		walk_flattened(converter, index, role)
		return
	}
	if converter.table != nil && walk_in_table(converter, index, role) {
		return
	}
	#partial switch role {
	case .Skip:
		register_subtree_ids(converter, index)
	case .Heading_1, .Heading_2, .Heading_3, .Heading_4, .Heading_5, .Heading_6:
		convert_heading(converter, index, int(role) - int(config.Role.Heading_1) + 1)
	case .Heading_Prefix:
		convert_heading_prefix(converter, index)
	case .Paragraph:
		convert_block_text(converter, index, .Paragraph)
	case .Caption:
		convert_block_text(converter, index, .Caption)
	case .Code_Block:
		convert_code_block(converter, index)
	case .Code:
		convert_inline_code(converter, index)
	case .Emphasis:
		convert_marked(converter, index, "*", "*", false)
	case .Strong:
		convert_marked(converter, index, "**", "**", false)
	case .Label:
		convert_marked(converter, index, "**", "**", true)
	case .Unordered_List, .Ordered_List:
		convert_list(converter, index, role == .Ordered_List)
	case .List_Item:
		convert_list_item(converter, index)
	case .Link:
		convert_link(converter, index)
	case .Image:
		convert_image(converter, node)
		register_subtree_ids(converter, index)
	case .Quote:
		convert_container(converter, index, .Quote)
	case .Note:
		convert_container(converter, index, .Note)
	case .Line_Break:
		inline_break(converter.inline)
		register_subtree_ids(converter, index)
	case .Rule:
		flush_inline(converter)
		register_subtree_ids(converter, index)
		emit_rule(converter.emitter)
	case .Table:
		convert_table(converter, index)
	case:
		walk_children(converter, index)
	}
}

@(private)
is_heading :: proc(role: config.Role) -> bool {
	#partial switch role {
	case .Heading_1, .Heading_2, .Heading_3, .Heading_4, .Heading_5, .Heading_6:
		return true
	}
	return false
}

@(private)
starts_block :: proc(role: config.Role) -> bool {
	#partial switch role {
	case .Heading_1, .Heading_2, .Heading_3, .Heading_4, .Heading_5, .Heading_6, .Heading_Prefix, .Paragraph, .Caption, .Code_Block, .Unordered_List, .Ordered_List, .List_Item, .Quote, .Note, .Rule, .Table:
		return true
	}
	return false
}

// Emits what the current inline writer holds, as the kind of block it
// collects, and leaves it empty for what follows.
@(private)
flush_inline :: proc(converter: ^Converter) {
	inline := converter.inline
	if !inline.has_content {
		return
	}
	markdown, plain := inline_take(inline, converter.allocator)
	#partial switch inline.kind {
	case .Heading_Prefix:
		add_heading_prefix(converter, markdown, plain)
	case .Caption:
		flush_heading_prefix(converter)
		emit_paragraph(converter.emitter, strings.concatenate({"*", markdown, "*"}, converter.allocator))
	case:
		flush_heading_prefix(converter)
		emit_paragraph(converter.emitter, markdown)
	}
}

// Walks the children into a fresh inline writer of `kind` and returns
// what it collected. The interrupted writer is flushed first. Blocks
// inside a heading or a heading prefix become text.
@(private)
collect_inline :: proc(converter: ^Converter, index: int, kind: Inline_Kind) -> (markdown: string, plain: string) {
	flush_inline(converter)
	previous := converter.inline
	inline := inline_make_within(kind, previous, converter.allocator)
	converter.inline = &inline
	converter.flatten_depth += 1
	walk_children(converter, index)
	converter.flatten_depth -= 1
	converter.inline = previous
	return inline_take(&inline, converter.allocator)
}

// A paragraph may be interrupted by a block inside it, a caption holds
// text only.
@(private)
convert_block_text :: proc(converter: ^Converter, index: int, kind: Inline_Kind) {
	previous := converter.inline
	flush_inline(converter)
	inline := inline_make_within(kind, previous, converter.allocator)
	converter.inline = &inline
	flattens := kind != .Paragraph
	if flattens {
		converter.flatten_depth += 1
	}
	walk_children(converter, index)
	if flattens {
		converter.flatten_depth -= 1
	}
	flush_inline(converter)
	converter.inline = previous
}

@(private)
convert_heading :: proc(converter: ^Converter, index: int, level: int) {
	markdown, plain := collect_inline(converter, index, .Heading)
	prefix := converter.heading_prefix
	converter.heading_prefix = {}
	if prefix.markdown != "" && markdown != "" {
		markdown = strings.concatenate({prefix.markdown, ": ", markdown}, converter.allocator)
		plain = strings.concatenate({prefix.plain, ": ", plain}, converter.allocator)
	} else if prefix.markdown != "" {
		markdown, plain = prefix.markdown, prefix.plain
	}
	if markdown != "" {
		emit_heading(converter.emitter, level, markdown, plain, converter.allocator)
	}
}

@(private)
convert_heading_prefix :: proc(converter: ^Converter, index: int) {
	markdown, plain := collect_inline(converter, index, .Heading_Prefix)
	if markdown != "" {
		add_heading_prefix(converter, markdown, plain)
	}
}

@(private)
add_heading_prefix :: proc(converter: ^Converter, markdown: string, plain: string) {
	prefix := &converter.heading_prefix
	if prefix.markdown == "" {
		prefix^ = {markdown, plain}
		return
	}
	prefix.markdown = strings.concatenate({prefix.markdown, ": ", markdown}, converter.allocator)
	prefix.plain = strings.concatenate({prefix.plain, ": ", plain}, converter.allocator)
}

// A prefix that no heading follows is kept as a paragraph, in its place:
// before the next block that is not a heading, or at the end of the
// container or document it is in.
@(private)
flush_heading_prefix :: proc(converter: ^Converter) {
	if converter.heading_prefix.markdown != "" {
		emit_paragraph(converter.emitter, converter.heading_prefix.markdown)
		converter.heading_prefix = {}
	}
}

@(private)
convert_marked :: proc(converter: ^Converter, index: int, open: string, close: string, space_after: bool) {
	inline_push_marker(converter.inline, open, close, space_after)
	walk_children(converter, index)
	inline_pop_marker(converter.inline)
}

@(private)
convert_link :: proc(converter: ^Converter, index: int) {
	href, _ := xhtml.attribute(converter.document.nodes[index], "href")
	if href == "" {
		walk_children(converter, index)
		return
	}
	target := resolve_link(converter, href)
	inline_push_marker(converter.inline, "[", strings.concatenate({"](", format_target(target, converter.allocator), ")"}, converter.allocator))
	walk_children(converter, index)
	inline_pop_marker(converter.inline)
}

@(private)
convert_image :: proc(converter: ^Converter, node: xhtml.Node) {
	source, _ := xhtml.attribute(node, "src")
	if source == "" || is_external(source) {
		return
	}
	path, _ := split_href(source)
	archive_path := resolve_relative(directory_of(converter.chapter.path), percent_decode(path, converter.allocator), converter.allocator)
	file_name := image_file_name(converter.book, archive_path)
	alt, _ := xhtml.attribute(node, "alt")
	target := format_target(strings.concatenate({"images/", file_name}, converter.allocator), converter.allocator)
	markdown := strings.concatenate({"![", collapse_whitespace(alt, converter.allocator), "](", target, ")"}, converter.allocator)
	inline_atom(converter.inline, markdown, "")
}

@(private)
convert_inline_code :: proc(converter: ^Converter, index: int) {
	builder := strings.builder_make(converter.allocator)
	collect_code_text(converter, index, &builder)
	text := strings.to_string(builder)
	collapsed := collapse_whitespace(text, converter.allocator)
	// Whitespace at the edges of the code stays outside the span.
	if len(text) > 0 && is_whitespace(rune(text[0])) {
		inline_space(converter.inline)
	}
	inline_atom(converter.inline, code_span(collapsed, converter.allocator), collapsed)
	if len(text) > 0 && is_whitespace(rune(text[len(text) - 1])) {
		inline_space(converter.inline)
	}
}

// The text of a code element as written: markup stripped, `skip`
// elements left out, line breaks as newlines.
@(private)
collect_code_text :: proc(converter: ^Converter, index: int, builder: ^strings.Builder) {
	for child in converter.document.nodes[index].children {
		node := converter.document.nodes[child]
		if node.kind == .Text {
			strings.write_string(builder, node.text)
			continue
		}
		register_id(converter, node)
		role, _ := role_of(converter.rules, node)
		#partial switch role {
		case .Skip:
			register_subtree_ids(converter, child)
		case .Line_Break:
			strings.write_byte(builder, '\n')
			register_subtree_ids(converter, child)
		case:
			collect_code_text(converter, child, builder)
		}
	}
}

@(private)
convert_code_block :: proc(converter: ^Converter, index: int) {
	flush_inline(converter)
	builder := strings.builder_make(converter.allocator)
	collect_code_text(converter, index, &builder)
	text := strings.to_string(builder)
	language := code_language(converter, index, text)
	emit_code_block(converter.emitter, language, trim_one_newline(text))
}

// HTML drops a newline right after <pre>, and the fence supplies the
// final line ending.
@(private)
trim_one_newline :: proc(text: string) -> string {
	trimmed := strings.trim_prefix(text, "\n")
	return strings.trim_suffix(trimmed, "\n")
}

@(private)
code_language :: proc(converter: ^Converter, index: int, text: string) -> string {
	for entry in converter.rules.code_languages {
		if entry.has_class != "" && !subtree_has_class(converter.document, index, entry.has_class) {
			continue
		}
		if len(entry.contains) > 0 && !contains_any(text, entry.contains) {
			continue
		}
		return entry.language
	}
	return ""
}

@(private)
subtree_has_class :: proc(document: ^xhtml.Document, index: int, class: string) -> bool {
	node := document.nodes[index]
	if node.kind != .Element {
		return false
	}
	if xhtml.has_class(node, class) {
		return true
	}
	for child in node.children {
		if subtree_has_class(document, child, class) {
			return true
		}
	}
	return false
}

@(private)
contains_any :: proc(text: string, candidates: []string) -> bool {
	for candidate in candidates {
		if strings.contains(text, candidate) {
			return true
		}
	}
	return false
}

@(private)
convert_container :: proc(converter: ^Converter, index: int, kind: Container_Kind) {
	flush_inline(converter)
	push_container(converter.emitter, kind, "> ", "> ")
	walk_with_ambient(converter, index)
	pop_container(converter.emitter)
}

// Walks the children with an ambient writer of their own, which turns
// loose inline content into paragraphs.
@(private)
walk_with_ambient :: proc(converter: ^Converter, index: int) {
	previous := converter.inline
	ambient := inline_make_within(.Paragraph, previous, converter.allocator)
	converter.inline = &ambient
	walk_children(converter, index)
	flush_inline(converter)
	flush_heading_prefix(converter)
	converter.inline = previous
}

@(private)
convert_list :: proc(converter: ^Converter, index: int, ordered: bool) {
	flush_inline(converter)
	append(&converter.lists, List_State{ordered = ordered, next_number = list_start(converter.document.nodes[index])})
	walk_children(converter, index)
	pop(&converter.lists)
}

// The number of the first item: the start attribute when it is a
// number Markdown accepts (at most nine digits), 1 otherwise.
@(private)
list_start :: proc(node: xhtml.Node) -> int {
	text, _ := xhtml.attribute(node, "start")
	digits := strings.trim_space(text)
	if digits == "" || len(digits) > 9 {
		return 1
	}
	value := 0
	for character in digits {
		if character < '0' || character > '9' {
			return 1
		}
		value = value * 10 + int(character - '0')
	}
	return value
}

// An item that produces no output takes no number and leaves the
// separator before the next block as it was.
@(private)
convert_list_item :: proc(converter: ^Converter, index: int) {
	flush_inline(converter)
	emitter := converter.emitter
	marker := "- "
	list: ^List_State
	separator_before := emitter.need_separator
	if len(converter.lists) > 0 {
		list = &converter.lists[len(converter.lists) - 1]
		if list.ordered {
			marker = fmt.aprintf("%d. ", list.next_number, allocator = converter.allocator)
		}
		// Items of one list follow each other without blank lines.
		if list.items_written > 0 {
			emitter.need_separator = false
		}
	}
	lines_before := emitter.line_count
	push_container(emitter, .List_Item, marker, strings.repeat(" ", len(marker), converter.allocator))
	walk_with_ambient(converter, index)
	pop_container(emitter)
	if emitter.line_count == lines_before {
		emitter.need_separator = separator_before
		return
	}
	if list != nil {
		list.next_number += 1
		list.items_written += 1
	}
}

@(private)
convert_table :: proc(converter: ^Converter, index: int) {
	flush_inline(converter)
	table := Table_State {
		rows        = make([dynamic]Table_Row, converter.allocator),
		current_row = -1,
	}
	previous := converter.table
	converter.table = &table
	walk_children(converter, index)
	converter.table = previous
	grid := layout_table(table.rows[:], converter.allocator)
	emit_table_rows(converter.emitter, render_table(grid, converter.allocator))
}

// Handles the table structure roles while a table is collected. Returns
// false for any other role, which then converts as usual.
@(private)
walk_in_table :: proc(converter: ^Converter, index: int, role: config.Role) -> bool {
	table := converter.table
	#partial switch role {
	case .Table_Row:
		append(&table.rows, Table_Row{cells = make([dynamic]Table_Cell, converter.allocator)})
		table.current_row = len(table.rows) - 1
		walk_children(converter, index)
		table.current_row = -1
	case .Table_Cell, .Table_Header_Cell:
		convert_cell(converter, index)
	case .Caption:
		convert_block_text(converter, index, .Caption)
	case .Table:
		convert_table(converter, index)
	case .Skip:
		register_subtree_ids(converter, index)
	case:
		return false
	}
	return true
}

@(private)
convert_cell :: proc(converter: ^Converter, index: int) {
	table := converter.table
	if table.current_row < 0 {
		append(&table.rows, Table_Row{cells = make([dynamic]Table_Cell, converter.allocator)})
		table.current_row = len(table.rows) - 1
	}
	node := converter.document.nodes[index]
	previous := converter.inline
	inline := inline_make_within(.Cell, previous, converter.allocator)
	converter.inline = &inline
	converter.flatten_depth += 1
	walk_children(converter, index)
	converter.flatten_depth -= 1
	converter.inline = previous
	markdown, _ := inline_take(&inline, converter.allocator)
	cell := Table_Cell {
		text        = escape_cell(markdown, converter.allocator),
		column_span = span_attribute(node, "colspan"),
		row_span    = span_attribute(node, "rowspan"),
	}
	append(&table.rows[table.current_row].cells, cell)
}

@(private)
span_attribute :: proc(node: xhtml.Node, name: string) -> int {
	text, _ := xhtml.attribute(node, name)
	value := 0
	for character in strings.trim_space(text) {
		if character < '0' || character > '9' || value > 100_000 {
			break
		}
		value = value * 10 + int(character - '0')
	}
	return max(value, 1)
}

// Inside a cell, a heading or a caption only inline content exists:
// block roles become text separated by spaces, a code block becomes
// inline code.
@(private)
walk_flattened :: proc(converter: ^Converter, index: int, role: config.Role) {
	#partial switch role {
	case .Skip:
		register_subtree_ids(converter, index)
	case .Code, .Code_Block:
		convert_inline_code(converter, index)
	case .Emphasis:
		convert_marked(converter, index, "*", "*", false)
	case .Strong:
		convert_marked(converter, index, "**", "**", false)
	case .Label:
		convert_marked(converter, index, "**", "**", true)
	case .Link:
		convert_link(converter, index)
	case .Image:
		convert_image(converter, converter.document.nodes[index])
		register_subtree_ids(converter, index)
	case .Line_Break:
		inline_space(converter.inline)
		register_subtree_ids(converter, index)
	case .Transparent:
		walk_children(converter, index)
	case:
		inline_space(converter.inline)
		walk_children(converter, index)
		inline_space(converter.inline)
	}
}
