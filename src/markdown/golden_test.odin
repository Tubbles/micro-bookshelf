package markdown

// The golden file harness: every directory under testdata/ is one case
// with an input.xhtml, an optional config.sjson whose top level rules
// are layered over the defaults, and the expected.md the converter must
// produce for it.

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "bookshelf:config"

@(private = "file")
TESTDATA :: #directory + "/testdata"

@(private = "file")
case_rules :: proc(t: ^testing.T, case_name: string, case_directory: string) -> (rules: config.Rules, ok: bool) {
	loaded := make([dynamic]config.Loaded_Source)
	config_path := strings.concatenate({case_directory, "/config.sjson"})
	if content, error := os.read_entire_file_from_path(config_path, context.allocator); error == nil {
		append(&loaded, config.Loaded_Source{config.Source{config_path, .User}, string(content)})
	}
	resolved, message, resolve_ok := config.resolve(loaded[:], config.Environment{data_home = "/nowhere"})
	if !resolve_ok {
		testing.expectf(t, false, "case %s: configuration error: %s", case_name, message)
		return {}, false
	}
	return config.rules_for(resolved.config, {}, false), true
}

// The first line where the texts differ, 1-based, or 0 when they are
// equal.
@(private = "file")
first_difference :: proc(expected: string, actual: string) -> (line: int, expected_line: string, actual_line: string) {
	expected_lines := strings.split(expected, "\n")
	actual_lines := strings.split(actual, "\n")
	for index in 0 ..< max(len(expected_lines), len(actual_lines)) {
		wanted := index < len(expected_lines) ? expected_lines[index] : "<end of text>"
		got := index < len(actual_lines) ? actual_lines[index] : "<end of text>"
		if wanted != got {
			return index + 1, wanted, got
		}
	}
	return 0, "", ""
}

@(test)
golden_cases :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	entries, error := os.read_all_directory_by_path(TESTDATA, context.allocator)
	testing.expectf(t, error == nil, "cannot list %s: %v", TESTDATA, error)
	slice.sort_by(entries, proc(first, second: os.File_Info) -> bool {
		return first.name < second.name
	})
	case_count := 0
	for entry in entries {
		if entry.type != .Directory {
			continue
		}
		case_count += 1
		case_directory := strings.concatenate({TESTDATA, "/", entry.name})
		input, input_error := os.read_entire_file_from_path(strings.concatenate({case_directory, "/input.xhtml"}), context.allocator)
		expected, expected_error := os.read_entire_file_from_path(strings.concatenate({case_directory, "/expected.md"}), context.allocator)
		if input_error != nil || expected_error != nil {
			testing.expectf(t, false, "case %s: needs input.xhtml and expected.md", entry.name)
			continue
		}
		rules, rules_ok := case_rules(t, entry.name, case_directory)
		if !rules_ok {
			continue
		}
		book := convert_document(string(input), rules)
		line, expected_line, actual_line := first_difference(string(expected), book.markdown)
		if line != 0 {
			testing.expect(t, false, fmt.tprintf("case %s: line %d differs\n  expected: %q\n  actual:   %q", entry.name, line, expected_line, actual_line))
		}
		// toc.tsv and anchors.tsv use the emitter's count.
		text_lines := strings.count(book.markdown, "\n")
		testing.expectf(t, book.line_count == text_lines, "case %s: the emitter counted %d lines, the text has %d", entry.name, book.line_count, text_lines)
	}
	testing.expectf(t, case_count >= 29, "found only %d golden cases", case_count)
}
