package markdown

// Collects the inline content of one block. Runs of whitespace collapse
// to one space, and whitespace at the edges of the block disappears.
// Emphasis, strong, label and link markers are opened lazily, when the
// first visible content inside them arrives, and a space never ends up
// just inside a marker: "<em>word </em>next" gives "*word* next". A
// plain copy without markup feeds the table of contents.

import "core:strings"

Inline_Kind :: enum {
	Paragraph,
	Heading,
	Heading_Prefix,
	Caption,
	Cell,
}

@(private)
Marker :: struct {
	open:         string,
	close:        string,
	opened:       bool,
	space_after:  bool, // a label is followed by a space
}

Inline :: struct {
	kind:          Inline_Kind,
	markdown:      strings.Builder,
	plain:         strings.Builder,
	markers:       [dynamic]Marker,
	pending_space: bool,
	pending_break: bool,
	has_content:   bool,
}

inline_make :: proc(kind: Inline_Kind, allocator := context.allocator) -> Inline {
	return Inline {
		kind = kind,
		markdown = strings.builder_make(allocator),
		plain = strings.builder_make(allocator),
		markers = make([dynamic]Marker, allocator),
	}
}

// A writer for a block inside `outer`. A link or emphasis element that
// wraps whole blocks leaves its marker on the outer writer, so the
// block takes it over and the link or emphasis survives.
inline_make_within :: proc(kind: Inline_Kind, outer: ^Inline, allocator := context.allocator) -> Inline {
	inline := inline_make(kind, allocator)
	for marker in outer.markers {
		append(&inline.markers, Marker{open = marker.open, close = marker.close, space_after = marker.space_after})
	}
	return inline
}

// HTML whitespace. A no-break space is text.
is_whitespace :: proc(character: rune) -> bool {
	switch character {
	case ' ', '\t', '\n', '\r', '\f':
		return true
	}
	return false
}

inline_text :: proc(inline: ^Inline, text: string) {
	for character in text {
		if is_whitespace(character) {
			inline_space(inline)
			continue
		}
		flush_pending(inline)
		write_both(inline, character)
		inline.has_content = true
	}
}

inline_space :: proc(inline: ^Inline) {
	if inline.has_content && !inline.pending_break {
		inline.pending_space = true
	}
}

// A hard break inside a paragraph, a space anywhere else. Breaks at the
// edges of a paragraph and repeated breaks collapse.
inline_break :: proc(inline: ^Inline) {
	if inline.kind != .Paragraph {
		inline_space(inline)
		return
	}
	if inline.has_content {
		inline.pending_break = true
		inline.pending_space = false
	}
}

// Content that is written as one piece: an inline code span or an
// image. `plain` is what the table of contents shows for it.
inline_atom :: proc(inline: ^Inline, markdown: string, plain: string) {
	if markdown == "" {
		return
	}
	flush_pending(inline)
	strings.write_string(&inline.markdown, markdown)
	strings.write_string(&inline.plain, plain)
	inline.has_content = true
}

inline_push_marker :: proc(inline: ^Inline, open: string, close: string, space_after := false) {
	append(&inline.markers, Marker{open = open, close = close, space_after = space_after})
}

inline_pop_marker :: proc(inline: ^Inline) {
	if len(inline.markers) == 0 {
		return
	}
	marker := pop(&inline.markers)
	if !marker.opened {
		return
	}
	strings.write_string(&inline.markdown, marker.close)
	if marker.space_after {
		inline.pending_space = true
	}
}

@(private)
write_both :: proc(inline: ^Inline, character: rune) {
	strings.write_rune(&inline.markdown, character)
	strings.write_rune(&inline.plain, character)
}

@(private)
flush_pending :: proc(inline: ^Inline) {
	if inline.pending_break {
		strings.write_string(&inline.markdown, "\\\n")
		strings.write_byte(&inline.plain, ' ')
	} else if inline.pending_space {
		strings.write_byte(&inline.markdown, ' ')
		strings.write_byte(&inline.plain, ' ')
	}
	inline.pending_break = false
	inline.pending_space = false
	for &marker in inline.markers {
		if !marker.opened {
			strings.write_string(&inline.markdown, marker.open)
			marker.opened = true
		}
	}
}

// Ends the block: closes the markers that were opened and returns the
// Markdown and plain texts. The markers stay on the stack, unopened, so
// content after an interrupting block reopens them.
inline_take :: proc(inline: ^Inline, allocator := context.allocator) -> (markdown: string, plain: string) {
	#reverse for &marker in inline.markers {
		if marker.opened {
			strings.write_string(&inline.markdown, marker.close)
			marker.opened = false
		}
	}
	markdown = strings.clone(strings.to_string(inline.markdown), allocator)
	plain = strings.clone(strings.to_string(inline.plain), allocator)
	strings.builder_reset(&inline.markdown)
	strings.builder_reset(&inline.plain)
	inline.pending_space = false
	inline.pending_break = false
	inline.has_content = false
	return markdown, plain
}

// Collapses whitespace runs to single spaces and trims the edges.
collapse_whitespace :: proc(text: string, allocator := context.allocator) -> string {
	builder := strings.builder_make(0, len(text), allocator)
	pending := false
	for character in text {
		if is_whitespace(character) {
			pending = strings.builder_len(builder) > 0
			continue
		}
		if pending {
			strings.write_byte(&builder, ' ')
			pending = false
		}
		strings.write_rune(&builder, character)
	}
	return strings.to_string(builder)
}

// An inline code span whose fence is longer than any run of backticks
// inside it.
code_span :: proc(text: string, allocator := context.allocator) -> string {
	if text == "" {
		return ""
	}
	fence := strings.repeat("`", longest_backtick_run(text) + 1, allocator)
	padding := ""
	if text[0] == '`' || text[len(text) - 1] == '`' {
		padding = " "
	}
	joined, _ := strings.concatenate({fence, padding, text, padding, fence}, allocator)
	return joined
}

longest_backtick_run :: proc(text: string) -> int {
	longest, current := 0, 0
	for index in 0 ..< len(text) {
		if text[index] == '`' {
			current += 1
			longest = max(longest, current)
		} else {
			current = 0
		}
	}
	return longest
}
