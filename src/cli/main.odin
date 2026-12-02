package main

// Command line entry point: argument parsing, exit codes, and every file
// system access. The packages it drives are pure: this file reads the
// configuration files and the source, and writes the library. Nothing
// is freed on purpose: the process is short-lived.

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "bookshelf:config"
import "bookshelf:epub"
import "bookshelf:markdown"

VERSION :: "0.1.0"

Exit_Code :: enum int {
	Success = 0,
	Failure = 1, // the source could not be imported or the library not written
	Usage   = 2, // bad arguments or configuration
}

USAGE :: `usage: bookshelf <command> [arguments]

commands:
  import [--name <slug>] <file>   convert a source into the library
  list                            print the imported books: slug, directory, title
  config                          print the configuration files found and the
                                  effective configuration with defaults filled in
  help                            print this text
  --version                       print the version

Configuration: doc/configuration.md, or run "bookshelf config".
`

BOOK_METADATA :: "book.sjson"

main :: proc() {
	if len(os.args) < 2 {
		fmt.eprint(USAGE)
		os.exit(int(Exit_Code.Usage))
	}
	code := Exit_Code.Success
	switch os.args[1] {
	case "import":
		code = run_import(os.args[2:])
	case "list":
		code = run_list(os.args[2:])
	case "config":
		code = run_config(os.args[2:])
	case "help", "-h", "--help":
		fmt.print(USAGE)
	case "--version", "version":
		fmt.println("bookshelf", VERSION)
	case:
		fmt.eprintf("bookshelf: unknown command %q\n\n", os.args[1])
		fmt.eprint(USAGE)
		code = .Usage
	}
	os.exit(int(code))
}

environment_from_process :: proc() -> config.Environment {
	environment: config.Environment
	environment.home, _ = os.user_home_dir(context.allocator)
	environment.config_home, _ = os.user_config_dir(context.allocator)
	environment.data_home, _ = os.user_data_dir(context.allocator)
	if directories, found := os.lookup_env("XDG_CONFIG_DIRS", context.allocator); found && directories != "" {
		environment.config_directories, _ = os.split_path_list(directories, context.allocator)
	} else {
		environment.config_directories = slice.clone([]string{"/etc/xdg"})
	}
	return environment
}

// Reads every configuration file that exists and resolves them.
load_configuration :: proc(environment: config.Environment) -> (resolved: config.Resolved, ok: bool) {
	drop_in_names := make([dynamic]string)
	if infos, error := os.read_all_directory_by_path(config.drop_in_directory(environment), context.allocator); error == nil {
		for info in infos {
			if info.type != .Directory {
				append(&drop_in_names, info.name)
			}
		}
	}
	loaded := make([dynamic]config.Loaded_Source)
	for candidate in config.candidate_sources(environment, drop_in_names[:]) {
		if !os.is_file(candidate.path) {
			continue
		}
		content, error := os.read_entire_file_from_path(candidate.path, context.allocator)
		if error != nil {
			fmt.eprintf("bookshelf: cannot read %s: %v\n", candidate.path, error)
			return {}, false
		}
		append(&loaded, config.Loaded_Source{candidate, string(content)})
	}
	message: string
	resolved, message, ok = config.resolve(loaded[:], environment)
	if !ok {
		fmt.eprintf("bookshelf: %s\n", message)
	}
	return resolved, ok
}

Import_Options :: struct {
	name:   string,
	source: string,
}

parse_import_arguments :: proc(arguments: []string) -> (options: Import_Options, message: string, ok: bool) {
	name_given := false
	for index := 0; index < len(arguments); index += 1 {
		argument := arguments[index]
		switch {
		case argument == "--name":
			if index + 1 >= len(arguments) {
				return {}, "--name needs a value", false
			}
			index += 1
			options.name = arguments[index]
			name_given = true
		case strings.has_prefix(argument, "--name="):
			options.name = argument[len("--name="):]
			name_given = true
		case strings.has_prefix(argument, "-") && argument != "-":
			return {}, fmt.aprintf("unknown option %s", argument), false
		case options.source != "":
			return {}, "import takes one file", false
		case:
			options.source = argument
		}
	}
	if options.source == "" {
		return {}, "import needs a file", false
	}
	if name_given && !config.valid_slug(options.name) {
		return {}, fmt.aprintf("--name %q is not a usable directory name", options.name), false
	}
	return options, "", true
}

// The extension without the dot, lower case.
file_extension :: proc(file_name: string) -> string {
	dot := strings.last_index_byte(file_name, '.')
	if dot < 0 {
		return ""
	}
	return strings.to_lower(file_name[dot + 1:])
}

file_stem :: proc(file_name: string) -> string {
	dot := strings.last_index_byte(file_name, '.')
	if dot <= 0 {
		return file_name
	}
	return file_name[:dot]
}

run_import :: proc(arguments: []string) -> Exit_Code {
	options, argument_message, arguments_ok := parse_import_arguments(arguments)
	if !arguments_ok {
		fmt.eprintf("bookshelf: %s\n\n", argument_message)
		fmt.eprint(USAGE)
		return .Usage
	}
	environment := environment_from_process()
	resolved, configuration_ok := load_configuration(environment)
	if !configuration_ok {
		return .Usage
	}
	settings := resolved.config
	file_name := markdown.base_name(options.source)
	extension := file_extension(file_name)
	importer, has_importer := config.importer_for(settings, extension)
	if !has_importer {
		fmt.eprintf("bookshelf: no importer for .%s files (the importers key of the configuration)\n", extension)
		return .Usage
	}
	book, has_book, book_message, book_ok := config.find_book(settings, file_name)
	if !book_ok {
		fmt.eprintf("bookshelf: %s\n", book_message)
		return .Usage
	}
	rules := config.rules_for(settings, book, has_book)

	data, read_error := os.read_entire_file_from_path(options.source, context.allocator)
	if read_error != nil {
		fmt.eprintf("bookshelf: cannot read %s: %v\n", options.source, read_error)
		return .Failure
	}
	assert(importer == "epub", "config only accepts known importers")
	converted, convert_message, convert_ok := epub.convert(data, rules)
	if !convert_ok {
		fmt.eprintf("bookshelf: %s: %s\n", options.source, convert_message)
		return .Failure
	}

	title := converted.title != "" ? converted.title : file_stem(file_name)
	slug := options.name
	if slug == "" {
		slug = has_book ? book.slug : config.slug_from_title(title)
	}
	source, path_error := os.get_absolute_path(options.source, context.allocator)
	if path_error != nil {
		source = options.source
	}
	directory, written := write_book(settings.library, slug, book_metadata(title, source, time.now()), converted)
	if !written {
		return .Failure
	}
	print_import_report(directory, converted)
	return .Success
}

print_import_report :: proc(directory: string, converted: epub.Converted) {
	for warning in converted.warnings {
		fmt.eprintf("bookshelf: warning: %s\n", warning)
	}
	fmt.println(directory)
	fmt.printf("%d chapters\n", converted.chapter_count)
	if len(converted.book.unmatched) == 0 {
		return
	}
	fmt.println("selectors without a rule (count, selector):")
	width := len(fmt.tprintf("%d", converted.book.unmatched[0].count))
	for entry in converted.book.unmatched {
		count := fmt.tprintf("%d", entry.count)
		fmt.printf("  %s%s  %s\n", strings.repeat(" ", width - len(count), context.temp_allocator), count, entry.selector)
	}
}

book_metadata :: proc(title: string, source: string, imported: time.Time) -> string {
	timestamp, _ := time.time_to_rfc3339(imported, 0, false)
	builder := strings.builder_make()
	strings.write_string(&builder, "title = ")
	config.write_quoted_string(&builder, title)
	strings.write_string(&builder, "\nsource = ")
	config.write_quoted_string(&builder, source)
	strings.write_string(&builder, "\nimported = ")
	config.write_quoted_string(&builder, timestamp)
	strings.write_byte(&builder, '\n')
	return strings.to_string(builder)
}

join_path :: proc(elements: ..string) -> string {
	joined, _ := os.join_path(elements, context.allocator)
	return joined
}

// What a path names, without following a symbolic link.
Entry_Kind :: enum {
	Missing,
	Directory,
	Symbolic_Link,
	Other, // a file, or an entry lstat cannot read
}

entry_kind :: proc(path: string) -> Entry_Kind {
	info, error := os.lstat(path, context.allocator)
	if error == .Not_Exist {
		return .Missing
	}
	if error != nil {
		return .Other
	}
	#partial switch info.type {
	case .Directory:
		return .Directory
	case .Symlink:
		return .Symbolic_Link
	}
	return .Other
}

// Removes a path inside the library. os.remove_all follows a symbolic
// link given as its path and empties the link's target, which can be
// outside the library, so a link is only unlinked.
remove_entry :: proc(path: string) {
	switch entry_kind(path) {
	case .Missing:
	case .Directory:
		_ = os.remove_all(path)
	case .Symbolic_Link, .Other:
		_ = os.remove(path)
	}
}

// Writes the book to a sibling temporary directory and swaps it in, so
// a failed import leaves the previous version in place. bookshelf owns
// only real directories with a book.sjson, the ones it created: any
// other entry, a symbolic link included, is never replaced.
write_book :: proc(library: string, slug: string, metadata: string, converted: epub.Converted) -> (directory: string, ok: bool) {
	if error := os.make_directory_all(library); error != nil && !os.is_dir(library) {
		fmt.eprintf("bookshelf: cannot create the library %s: %v\n", library, error)
		return "", false
	}
	directory = join_path(library, slug)
	kind := entry_kind(directory)
	if kind == .Symbolic_Link {
		fmt.eprintf("bookshelf: refusing to replace %s: it is a symbolic link, so bookshelf did not write it\n", directory)
		return "", false
	}
	replacing := kind != .Missing
	if replacing && !(kind == .Directory && os.is_file(join_path(directory, BOOK_METADATA))) {
		fmt.eprintf("bookshelf: refusing to replace %s: it has no %s, so bookshelf did not write it\n", directory, BOOK_METADATA)
		return "", false
	}
	process := os.get_pid()
	temporary := join_path(library, fmt.aprintf(".%s.import-%d", slug, process))
	remove_entry(temporary)
	if error := os.make_directory(temporary); error != nil {
		fmt.eprintf("bookshelf: cannot create %s: %v\n", temporary, error)
		return "", false
	}
	if !write_book_files(temporary, metadata, converted) {
		remove_entry(temporary)
		return "", false
	}
	if !replacing {
		if error := os.rename(temporary, directory); error != nil {
			fmt.eprintf("bookshelf: cannot move %s to %s: %v\n", temporary, directory, error)
			remove_entry(temporary)
			return "", false
		}
		return directory, true
	}
	previous := join_path(library, fmt.aprintf(".%s.previous-%d", slug, process))
	remove_entry(previous)
	if error := os.rename(directory, previous); error != nil {
		fmt.eprintf("bookshelf: cannot move %s aside: %v\n", directory, error)
		remove_entry(temporary)
		return "", false
	}
	if error := os.rename(temporary, directory); error != nil {
		fmt.eprintf("bookshelf: cannot move %s to %s: %v\n", temporary, directory, error)
		_ = os.rename(previous, directory)
		remove_entry(temporary)
		return "", false
	}
	remove_entry(previous)
	return directory, true
}

write_book_files :: proc(directory: string, metadata: string, converted: epub.Converted) -> bool {
	files := [][2]string {
		{"book.md", converted.book.markdown},
		{"toc.tsv", markdown.toc_tsv(converted.book.toc)},
		{"anchors.tsv", markdown.anchors_tsv(converted.book.anchors)},
		{BOOK_METADATA, metadata},
	}
	for file in files {
		if !write_file(join_path(directory, file[0]), transmute([]byte)file[1]) {
			return false
		}
	}
	if len(converted.images) == 0 {
		return true
	}
	images := join_path(directory, "images")
	if error := os.make_directory(images); error != nil {
		fmt.eprintf("bookshelf: cannot create %s: %v\n", images, error)
		return false
	}
	for image in converted.images {
		if !write_file(join_path(images, image.file_name), image.content) {
			return false
		}
	}
	return true
}

write_file :: proc(path: string, content: []byte) -> bool {
	if error := os.write_entire_file(path, content); error != nil {
		fmt.eprintf("bookshelf: cannot write %s: %v\n", path, error)
		return false
	}
	return true
}

run_list :: proc(arguments: []string) -> Exit_Code {
	if len(arguments) > 0 {
		fmt.eprintln("bookshelf: list takes no arguments")
		return .Usage
	}
	resolved, ok := load_configuration(environment_from_process())
	if !ok {
		return .Usage
	}
	library := resolved.config.library
	if !os.exists(library) {
		return .Success
	}
	infos, error := os.read_all_directory_by_path(library, context.allocator)
	if error != nil {
		fmt.eprintf("bookshelf: cannot read the library %s: %v\n", library, error)
		return .Failure
	}
	slice.sort_by(infos, proc(first, second: os.File_Info) -> bool {
		return first.name < second.name
	})
	for info in infos {
		// Names starting with a dot are the importer's temporary
		// directories.
		if info.type != .Directory || strings.has_prefix(info.name, ".") {
			continue
		}
		directory := join_path(library, info.name)
		content, read_error := os.read_entire_file_from_path(join_path(directory, BOOK_METADATA), context.allocator)
		if read_error != nil {
			continue
		}
		fmt.printf("%s\t%s\t%s\n", info.name, directory, book_title(string(content)))
	}
	return .Success
}

// The title from a book.sjson, on one line, or "" when it has none.
book_title :: proc(metadata: string) -> string {
	root, _, ok := config.parse_document(metadata)
	if !ok {
		return ""
	}
	title, is_string := root["title"].(json.String)
	if !is_string {
		return ""
	}
	return markdown.collapse_whitespace(string(title))
}

run_config :: proc(arguments: []string) -> Exit_Code {
	if len(arguments) > 0 {
		fmt.eprintln("bookshelf: config takes no arguments")
		return .Usage
	}
	resolved, ok := load_configuration(environment_from_process())
	if !ok {
		return .Usage
	}
	if len(resolved.sources) == 0 {
		fmt.println("// no configuration files found, showing the defaults")
	} else {
		fmt.println("// configuration files, lowest precedence first:")
		for source, index in resolved.sources {
			fmt.printf("//   %d. %s (%s)\n", index + 1, source.path, config.source_kind_name(source.kind))
		}
	}
	fmt.println()
	fmt.print(config.dump(resolved.config))
	return .Success
}
