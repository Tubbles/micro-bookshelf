package config

// Renders a configuration as SJSON in the style of the example files:
// bare keys where SJSON allows them, short lists on one line. The
// output parses back to the same configuration.

import "core:strings"

dump :: proc(config: Config, allocator := context.allocator) -> string {
	builder := strings.builder_make(allocator)
	write_key(&builder, 0, "library")
	write_quoted_string(&builder, config.library)
	strings.write_byte(&builder, '\n')

	write_key(&builder, 0, "importers")
	if len(config.importers) == 0 {
		strings.write_string(&builder, "{}\n")
	} else {
		strings.write_string(&builder, "{\n")
		for importer in config.importers {
			write_key(&builder, 1, importer.extension)
			write_quoted_string(&builder, importer.importer)
			strings.write_byte(&builder, '\n')
		}
		strings.write_string(&builder, "}\n")
	}

	write_elements(&builder, 0, config.elements)
	write_code_languages(&builder, 0, config.code_languages)

	write_key(&builder, 0, "books")
	if len(config.books) == 0 {
		strings.write_string(&builder, "{}\n")
		return strings.to_string(builder)
	}
	strings.write_string(&builder, "{\n")
	for book in config.books {
		write_book(&builder, book)
	}
	strings.write_string(&builder, "}\n")
	return strings.to_string(builder)
}

@(private)
write_book :: proc(builder: ^strings.Builder, book: Book) {
	write_key(builder, 1, book.slug)
	strings.write_string(builder, "{\n")
	write_key(builder, 2, "match")
	write_string_list(builder, book.match)
	strings.write_byte(builder, '\n')
	if len(book.elements) > 0 {
		write_elements(builder, 2, book.elements)
	}
	if book.has_code_languages {
		write_code_languages(builder, 2, book.code_languages)
	}
	write_indentation(builder, 1)
	strings.write_string(builder, "}\n")
}

@(private)
write_elements :: proc(builder: ^strings.Builder, depth: int, elements: []Element_Rule) {
	write_key(builder, depth, "elements")
	if len(elements) == 0 {
		strings.write_string(builder, "{}\n")
		return
	}
	strings.write_string(builder, "{\n")
	for rule in elements {
		write_key(builder, depth + 1, rule.selector)
		write_quoted_string(builder, ROLE_NAMES[rule.role])
		strings.write_byte(builder, '\n')
	}
	write_indentation(builder, depth)
	strings.write_string(builder, "}\n")
}

@(private)
write_code_languages :: proc(builder: ^strings.Builder, depth: int, languages: []Code_Language) {
	write_key(builder, depth, "code_languages")
	if len(languages) == 0 {
		strings.write_string(builder, "[]\n")
		return
	}
	strings.write_string(builder, "[\n")
	for language in languages {
		write_indentation(builder, depth + 1)
		strings.write_string(builder, "{ language = ")
		write_quoted_string(builder, language.language)
		if language.has_class != "" {
			strings.write_string(builder, ", has_class = ")
			write_quoted_string(builder, language.has_class)
		}
		if len(language.contains) > 0 {
			strings.write_string(builder, ", contains = ")
			write_string_list(builder, language.contains)
		}
		strings.write_string(builder, " }\n")
	}
	write_indentation(builder, depth)
	strings.write_string(builder, "]\n")
}

@(private)
write_string_list :: proc(builder: ^strings.Builder, items: []string) {
	strings.write_byte(builder, '[')
	for item, index in items {
		if index > 0 {
			strings.write_string(builder, ", ")
		}
		write_quoted_string(builder, item)
	}
	strings.write_byte(builder, ']')
}

@(private)
write_indentation :: proc(builder: ^strings.Builder, depth: int) {
	for _ in 0 ..< depth {
		strings.write_string(builder, "    ")
	}
}

@(private)
write_key :: proc(builder: ^strings.Builder, depth: int, key: string) {
	write_indentation(builder, depth)
	if is_bare_key(key) {
		strings.write_string(builder, key)
	} else {
		write_quoted_string(builder, key)
	}
	strings.write_string(builder, " = ")
}

// SJSON reads identifiers as bare keys, except the ones it reads as
// literals. Anything else is quoted.
@(private)
is_bare_key :: proc(key: string) -> bool {
	switch key {
	case "", "null", "true", "false", "Infinity", "NaN":
		return false
	}
	for character, index in key {
		switch character {
		case 'a' ..= 'z', 'A' ..= 'Z', '_':
		case '0' ..= '9':
			if index == 0 {
				return false
			}
		case:
			return false
		}
	}
	return true
}

// Writes `text` as a quoted SJSON string.
write_quoted_string :: proc(builder: ^strings.Builder, text: string) {
	strings.write_byte(builder, '"')
	for character in text {
		switch character {
		case '"':
			strings.write_string(builder, "\\\"")
		case '\\':
			strings.write_string(builder, "\\\\")
		case '\n':
			strings.write_string(builder, "\\n")
		case '\t':
			strings.write_string(builder, "\\t")
		case '\r':
			strings.write_string(builder, "\\r")
		case:
			if character < ' ' {
				hex_digits := "0123456789abcdef"
				strings.write_string(builder, "\\u00")
				strings.write_byte(builder, hex_digits[character >> 4])
				strings.write_byte(builder, hex_digits[character & 0xf])
			} else {
				strings.write_rune(builder, character)
			}
		}
	}
	strings.write_byte(builder, '"')
}
