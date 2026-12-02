package markdown

// Writes blocks to the book text and counts lines, so headings and
// anchors get exact line numbers. Containers (block quotes, notes, list
// items) add a prefix to every line written inside them. One blank
// line separates blocks.

import "core:strings"

Toc_Entry :: struct {
	depth: int,
	line:  int,
	title: string,
}

Anchor :: struct {
	line: int,
	id:   string,
}

@(private)
Container_Kind :: enum {
	Quote,
	Note,
	List_Item,
}

@(private)
Container :: struct {
	kind:          Container_Kind,
	first_prefix:  string, // the prefix of the container's first line
	rest_prefix:   string, // the prefix of every later line
	started:       bool,
	label_pending: bool, // a note whose "**Note:**" is not written yet
}

@(private)
Emitter :: struct {
	builder:         strings.Builder,
	line_count:      int,
	containers:      [dynamic]Container,
	need_separator:  bool,
	pending_anchors: [dynamic]string,
	anchors:         [dynamic]Anchor,
	toc:             [dynamic]Toc_Entry,
}

@(private)
NOTE_LABEL :: "**Note:**"

@(private)
emitter_make :: proc(allocator := context.allocator) -> Emitter {
	return Emitter {
		builder = strings.builder_make(allocator),
		containers = make([dynamic]Container, allocator),
		pending_anchors = make([dynamic]string, allocator),
		anchors = make([dynamic]Anchor, allocator),
		toc = make([dynamic]Toc_Entry, allocator),
	}
}

@(private)
push_container :: proc(emitter: ^Emitter, kind: Container_Kind, first_prefix: string, rest_prefix: string) {
	append(&emitter.containers, Container{kind = kind, first_prefix = first_prefix, rest_prefix = rest_prefix, label_pending = kind == .Note})
}

@(private)
pop_container :: proc(emitter: ^Emitter) {
	pop(&emitter.containers)
}

// Writes the prefix for the next line. A blank separator line only
// belongs to the containers that have already written a line. An empty
// line gets no trailing spaces.
@(private)
write_prefix :: proc(emitter: ^Emitter, separator: bool, empty_line: bool) {
	start := strings.builder_len(emitter.builder)
	for container in emitter.containers {
		if container.started {
			strings.write_string(&emitter.builder, container.rest_prefix)
		} else if !separator {
			strings.write_string(&emitter.builder, container.first_prefix)
		}
	}
	if empty_line {
		for len(emitter.builder.buf) > start && emitter.builder.buf[len(emitter.builder.buf) - 1] == ' ' {
			pop(&emitter.builder.buf)
		}
	}
}

// Writes one line made of `parts`.
@(private)
write_line :: proc(emitter: ^Emitter, parts: ..string) {
	empty_line := true
	for part in parts {
		empty_line &&= part == ""
	}
	write_prefix(emitter, false, empty_line)
	for part in parts {
		strings.write_string(&emitter.builder, part)
	}
	strings.write_byte(&emitter.builder, '\n')
	emitter.line_count += 1
	for &container in emitter.containers {
		container.started = true
	}
}

// Starts a block: writes the separator when one is due and gives the
// pending anchors the block's first line.
@(private)
begin_block :: proc(emitter: ^Emitter) -> (first_line: int) {
	if emitter.need_separator {
		write_prefix(emitter, true, true)
		strings.write_byte(&emitter.builder, '\n')
		emitter.line_count += 1
		emitter.need_separator = false
	}
	first_line = emitter.line_count + 1
	for id in emitter.pending_anchors {
		append(&emitter.anchors, Anchor{line = first_line, id = id})
	}
	clear(&emitter.pending_anchors)
	return first_line
}

@(private)
end_block :: proc(emitter: ^Emitter) {
	emitter.need_separator = true
}

// True once for a note that has not shown its label yet.
@(private)
take_note_label :: proc(emitter: ^Emitter) -> bool {
	for &container in emitter.containers {
		if container.label_pending {
			container.label_pending = false
			return true
		}
	}
	return false
}

// A paragraph may hold hard line breaks, so it can span several lines.
@(private)
emit_paragraph :: proc(emitter: ^Emitter, text: string) {
	if text == "" {
		return
	}
	begin_block(emitter)
	label := ""
	if take_note_label(emitter) {
		label = NOTE_LABEL + " "
	}
	remaining := text
	for line in strings.split_lines_iterator(&remaining) {
		write_line(emitter, label, line)
		label = ""
	}
	end_block(emitter)
}

// A note whose first block is not a paragraph gets its label as a
// paragraph of its own.
@(private)
emit_pending_note_label :: proc(emitter: ^Emitter) {
	if take_note_label(emitter) {
		begin_block(emitter)
		write_line(emitter, NOTE_LABEL)
		end_block(emitter)
	}
}

@(private)
emit_heading :: proc(emitter: ^Emitter, level: int, text: string, title: string, allocator := context.allocator) {
	emit_pending_note_label(emitter)
	line := begin_block(emitter)
	hashes := "######"
	write_line(emitter, hashes[:level], " ", text)
	append(&emitter.toc, Toc_Entry{depth = level, line = line, title = strings.clone(title, allocator)})
	end_block(emitter)
}

// Every line of `content` is written as is, a trailing empty line
// included.
@(private)
emit_code_block :: proc(emitter: ^Emitter, language: string, content: string) {
	emit_pending_note_label(emitter)
	begin_block(emitter)
	fence := strings.repeat("`", max(3, longest_backtick_run(content) + 1))
	write_line(emitter, fence, language)
	if content != "" {
		remaining := content
		for {
			newline := strings.index_byte(remaining, '\n')
			if newline < 0 {
				write_line(emitter, remaining)
				break
			}
			write_line(emitter, remaining[:newline])
			remaining = remaining[newline + 1:]
		}
	}
	write_line(emitter, fence)
	end_block(emitter)
}

@(private)
emit_rule :: proc(emitter: ^Emitter) {
	emit_pending_note_label(emitter)
	begin_block(emitter)
	write_line(emitter, "---")
	end_block(emitter)
}

@(private)
emit_table_rows :: proc(emitter: ^Emitter, rows: []string) {
	if len(rows) == 0 {
		return
	}
	emit_pending_note_label(emitter)
	begin_block(emitter)
	for row in rows {
		write_line(emitter, row)
	}
	end_block(emitter)
}
