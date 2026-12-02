package config

// Where configuration files live and how they are layered. Precedence,
// lowest first: the built in defaults, `bookshelf/config.sjson` under
// each $XDG_CONFIG_DIRS entry (last entry first), the user's
// config.sjson, then its config.d/*.sjson by file name. The command
// line reads the files; this package only names and merges them.

import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"

CONFIG_FILE_NAME :: "config.sjson"
DROP_IN_EXTENSION :: ".sjson"
TOOL_DIRECTORY :: "bookshelf"

Environment :: struct {
	home:               string,
	config_home:        string, // $XDG_CONFIG_HOME or ~/.config
	config_directories: []string, // $XDG_CONFIG_DIRS in its order, or /etc/xdg
	data_home:          string, // $XDG_DATA_HOME or ~/.local/share
}

Source_Kind :: enum {
	System,
	User,
	User_Drop_In,
}

Source :: struct {
	path: string,
	kind: Source_Kind,
}

// A configuration file and what it contains.
Loaded_Source :: struct {
	source:  Source,
	content: string,
}

Resolved :: struct {
	config:  Config,
	sources: []Source, // in precedence order, lowest first
	tree:    json.Object, // the merged tree the config borrows its strings from
}

drop_in_directory :: proc(environment: Environment, allocator := context.allocator) -> string {
	return join_path({environment.config_home, TOOL_DIRECTORY, "config.d"}, allocator)
}

// Every place a configuration file may be, in precedence order, lowest
// first. `drop_in_names` are the entries of drop_in_directory(); names
// that do not end in .sjson are left out.
candidate_sources :: proc(environment: Environment, drop_in_names: []string, allocator := context.allocator) -> []Source {
	sources := make([dynamic]Source, allocator)
	// The first XDG_CONFIG_DIRS entry has the highest precedence, so it
	// is applied last.
	#reverse for directory in environment.config_directories {
		append(&sources, Source{join_path({directory, TOOL_DIRECTORY, CONFIG_FILE_NAME}, allocator), .System})
	}
	append(&sources, Source{join_path({environment.config_home, TOOL_DIRECTORY, CONFIG_FILE_NAME}, allocator), .User})
	names := slice.clone(drop_in_names, allocator)
	slice.sort(names)
	drop_ins := drop_in_directory(environment, allocator)
	for name in names {
		if strings.has_suffix(name, DROP_IN_EXTENSION) {
			append(&sources, Source{join_path({drop_ins, name}, allocator), .User_Drop_In})
		}
	}
	return sources[:]
}

@(private)
join_path :: proc(elements: []string, allocator := context.allocator) -> string {
	joined, _ := strings.join(elements, "/", allocator)
	return joined
}

// Parses the defaults and every loaded file, merges them in order and
// converts the result. `message` names the file of a parse error.
resolve :: proc(loaded: []Loaded_Source, environment: Environment, allocator := context.allocator) -> (resolved: Resolved, message: string, ok: bool) {
	tree, _, defaults_ok := parse_document(DEFAULTS, allocator)
	assert(defaults_ok, "the built in defaults must parse")
	sources := make([]Source, len(loaded), allocator)
	for item, index in loaded {
		sources[index] = item.source
		layer, error, parse_ok := parse_document(item.content, allocator)
		if !parse_ok {
			return {}, format_parse_error(item.source.path, error, allocator), false
		}
		merge(&tree, layer, allocator)
	}
	config, config_message, config_ok := from_object(tree, environment, allocator)
	if !config_ok {
		return {}, config_message, false
	}
	return Resolved{config = config, sources = sources, tree = tree}, "", true
}

format_parse_error :: proc(path: string, error: Parse_Error, allocator := context.allocator) -> string {
	if error.line > 0 {
		return fmt.aprintf("%s:%d:%d: %s", path, error.line, error.column, error.message, allocator = allocator)
	}
	return fmt.aprintf("%s: %s", path, error.message, allocator = allocator)
}

source_kind_name :: proc(kind: Source_Kind) -> string {
	switch kind {
	case .System:
		return "system"
	case .User:
		return "user"
	case .User_Drop_In:
		return "user drop-in"
	}
	return "?"
}
