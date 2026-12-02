package markdown

// Path and link target helpers. Paths are archive paths: '/' separated,
// relative to the archive root, without a leading slash.

import "core:strings"

// Everything before the last '/', or "" for a path without one.
directory_of :: proc(path: string) -> string {
	slash := strings.last_index_byte(path, '/')
	if slash < 0 {
		return ""
	}
	return path[:slash]
}

base_name :: proc(path: string) -> string {
	return path[strings.last_index_byte(path, '/') + 1:]
}

// Joins a relative reference to a directory and removes "." and ".."
// segments. ".." above the root is dropped.
resolve_relative :: proc(directory: string, reference: string, allocator := context.allocator) -> string {
	segments := make([dynamic]string, allocator)
	defer delete(segments)
	if !strings.has_prefix(reference, "/") {
		remaining_directory := directory
		for segment in strings.split_iterator(&remaining_directory, "/") {
			append_segment(&segments, segment)
		}
	}
	remaining_reference := reference
	for segment in strings.split_iterator(&remaining_reference, "/") {
		append_segment(&segments, segment)
	}
	joined, _ := strings.join(segments[:], "/", allocator)
	return joined
}

@(private)
append_segment :: proc(segments: ^[dynamic]string, segment: string) {
	switch segment {
	case "", ".":
	case "..":
		if len(segments) > 0 {
			pop(segments)
		}
	case:
		append(segments, segment)
	}
}

// Decodes %XX sequences. Malformed sequences stay as written.
percent_decode :: proc(text: string, allocator := context.allocator) -> string {
	if strings.index_byte(text, '%') < 0 {
		return text
	}
	builder := strings.builder_make(0, len(text), allocator)
	index := 0
	for index < len(text) {
		if text[index] == '%' && index + 2 < len(text) {
			high, high_ok := hex_value(text[index + 1])
			low, low_ok := hex_value(text[index + 2])
			if high_ok && low_ok {
				strings.write_byte(&builder, high << 4 | low)
				index += 3
				continue
			}
		}
		strings.write_byte(&builder, text[index])
		index += 1
	}
	return strings.to_string(builder)
}

@(private)
hex_value :: proc(character: byte) -> (value: byte, ok: bool) {
	switch character {
	case '0' ..= '9':
		return character - '0', true
	case 'a' ..= 'f':
		return character - 'a' + 10, true
	case 'A' ..= 'F':
		return character - 'A' + 10, true
	}
	return 0, false
}

// A target with a scheme ("https:", "mailto:") or a network path ("//")
// points outside the book.
is_external :: proc(href: string) -> bool {
	if strings.has_prefix(href, "//") {
		return true
	}
	for character, index in href {
		switch character {
		case 'a' ..= 'z', 'A' ..= 'Z':
		case '0' ..= '9', '+', '-', '.':
			if index == 0 {
				return false
			}
		case ':':
			return index > 0
		case:
			return false
		}
	}
	return false
}

// Splits "path#fragment" and drops a "?query" from the path.
split_href :: proc(href: string) -> (path: string, fragment: string) {
	path = href
	if hash := strings.index_byte(path, '#'); hash >= 0 {
		fragment = path[hash + 1:]
		path = path[:hash]
	}
	if question := strings.index_byte(path, '?'); question >= 0 {
		path = path[:question]
	}
	return path, fragment
}

// A link target as Markdown accepts it: wrapped in angle brackets when
// it holds a space or a parenthesis.
format_target :: proc(target: string, allocator := context.allocator) -> string {
	if strings.index_any(target, " ()") < 0 {
		return target
	}
	joined, _ := strings.concatenate({"<", target, ">"}, allocator)
	return joined
}
