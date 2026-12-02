package epub

// Reads an epub held in memory: the container document points at the
// package document, whose manifest and spine give the chapters in
// reading order. The navigation document is not a chapter. Chapters
// are converted with the markdown package, and the images they use are
// extracted from the archive.

import "base:runtime"
import "core:fmt"
import "core:strings"
import "bookshelf:config"
import "bookshelf:markdown"
import "bookshelf:xhtml"
import "bookshelf:zip"

CONTAINER_PATH :: "META-INF/container.xml"

Manifest_Item :: struct {
	id:         string,
	path:       string, // archive path
	media_type: string,
	properties: string,
}

Package :: struct {
	title:    string, // "" when the package has none
	manifest: []Manifest_Item,
	chapters: []string, // archive paths in reading order
}

Image_File :: struct {
	file_name: string,
	content:   []byte,
}

Converted :: struct {
	title:         string,
	chapter_count: int,
	book:          markdown.Book,
	images:        []Image_File,
	warnings:      []string, // the book's warnings and missing images
}

// The package document's archive path, from META-INF/container.xml.
rootfile_path :: proc(container: string, allocator := context.allocator) -> (path: string, ok: bool) {
	document := xhtml.parse(container, allocator)
	rootfile := xhtml.find_element(document, xhtml.ROOT, "rootfile")
	if rootfile < 0 {
		return "", false
	}
	path, ok = xhtml.attribute(document.nodes[rootfile], "full-path")
	return path, ok && path != ""
}

parse_package :: proc(source: string, package_path: string, allocator := context.allocator) -> (result: Package, ok: bool) {
	context.allocator = allocator
	document := xhtml.parse(source)
	package_element := xhtml.find_element(document, xhtml.ROOT, "package")
	if package_element < 0 {
		return {}, false
	}
	result.title = package_title(document, package_element)
	result.manifest = read_manifest(document, package_element, markdown.directory_of(package_path))
	result.chapters = read_spine(document, package_element, result.manifest)
	return result, true
}

@(private)
package_title :: proc(document: xhtml.Document, package_element: int) -> string {
	title := xhtml.find_element(document, package_element, "title")
	if title < 0 {
		return ""
	}
	builder := strings.builder_make()
	xhtml.write_text_content(document, title, &builder)
	return markdown.collapse_whitespace(strings.to_string(builder))
}

@(private)
read_manifest :: proc(document: xhtml.Document, package_element: int, base_directory: string) -> []Manifest_Item {
	items := make([dynamic]Manifest_Item)
	manifest := xhtml.find_element(document, package_element, "manifest")
	if manifest < 0 {
		return items[:]
	}
	for child in document.nodes[manifest].children {
		node := document.nodes[child]
		if node.kind != .Element || xhtml.local_name(node.name) != "item" {
			continue
		}
		id, _ := xhtml.attribute(node, "id")
		href, _ := xhtml.attribute(node, "href")
		media_type, _ := xhtml.attribute(node, "media-type")
		properties, _ := xhtml.attribute(node, "properties")
		path, _ := markdown.split_href(href)
		append(&items, Manifest_Item{id = id, path = markdown.resolve_relative(base_directory, markdown.percent_decode(path)), media_type = media_type, properties = properties})
	}
	return items[:]
}

@(private)
read_spine :: proc(document: xhtml.Document, package_element: int, manifest: []Manifest_Item) -> []string {
	chapters := make([dynamic]string)
	spine := xhtml.find_element(document, package_element, "spine")
	if spine < 0 {
		return chapters[:]
	}
	for child in document.nodes[spine].children {
		node := document.nodes[child]
		if node.kind != .Element || xhtml.local_name(node.name) != "itemref" {
			continue
		}
		idref, _ := xhtml.attribute(node, "idref")
		item, found := find_item(manifest, idref)
		if found && is_chapter(item) {
			append(&chapters, item.path)
		}
	}
	return chapters[:]
}

@(private)
find_item :: proc(manifest: []Manifest_Item, id: string) -> (item: Manifest_Item, found: bool) {
	for candidate in manifest {
		if candidate.id == id {
			return candidate, true
		}
	}
	return {}, false
}

// A spine item is a chapter when it is an (X)HTML document and not the
// navigation document.
@(private)
is_chapter :: proc(item: Manifest_Item) -> bool {
	if item.media_type != "application/xhtml+xml" && item.media_type != "text/html" {
		return false
	}
	properties := item.properties
	for property in strings.fields_iterator(&properties) {
		if property == "nav" {
			return false
		}
	}
	return true
}

// The file name without its extension. A name that is taken already
// gets a number, so every chapter has its own anchors.
document_names :: proc(paths: []string, allocator := context.allocator) -> []string {
	names := make([]string, len(paths), allocator)
	used := make(map[string]bool, allocator)
	defer delete(used)
	for path, index in paths {
		base := markdown.base_name(path)
		stem := base
		if dot := strings.last_index_byte(base, '.'); dot > 0 {
			stem = base[:dot]
		}
		name := stem
		for number := 2; used[name]; number += 1 {
			name = fmt.aprintf("%s-%d", stem, number, allocator = allocator)
		}
		used[name] = true
		names[index] = name
	}
	return names
}

// Converts a whole epub. `message` explains a failure: an archive that
// is not readable or not an epub.
convert :: proc(archive: []byte, rules: config.Rules, allocator := context.allocator) -> (converted: Converted, message: string, ok: bool) {
	context.allocator = allocator
	entries, directory_error := zip.read_directory(archive)
	if directory_error != .None {
		return {}, zip.describe(directory_error), false
	}
	container := extract_text(archive, entries, CONTAINER_PATH, &message, allocator) or_return
	package_path, has_rootfile := rootfile_path(container)
	if !has_rootfile {
		return {}, "not an epub: " + CONTAINER_PATH + " names no package document", false
	}
	opf := extract_text(archive, entries, package_path, &message, allocator) or_return
	package_document, package_ok := parse_package(opf, package_path)
	if !package_ok {
		return {}, fmt.aprintf("not an epub: %s has no package element", package_path), false
	}

	names := document_names(package_document.chapters)
	chapters := make([]markdown.Chapter, len(package_document.chapters))
	for path, index in package_document.chapters {
		source := extract_text(archive, entries, path, &message, allocator) or_return
		chapters[index] = markdown.Chapter{document_name = names[index], path = path, document = xhtml.parse(source)}
	}
	book := markdown.convert_book(chapters, rules)
	warnings := make([dynamic]string)
	append(&warnings, ..book.warnings)
	images := make([dynamic]Image_File)
	for reference in book.images {
		entry, found := zip.find(entries, reference.source_path)
		if !found {
			append(&warnings, fmt.aprintf("image %s is not in the archive", reference.source_path))
			continue
		}
		content, extract_error := zip.extract(archive, entry)
		if extract_error != .None {
			return {}, fmt.aprintf("%s: %s", reference.source_path, zip.describe(extract_error)), false
		}
		append(&images, Image_File{file_name = reference.file_name, content = content})
	}
	return Converted{title = package_document.title, chapter_count = len(chapters), book = book, images = images[:], warnings = warnings[:]}, "", true
}

@(private)
extract_text :: proc(archive: []byte, entries: []zip.Entry, path: string, message: ^string, allocator: runtime.Allocator) -> (text: string, ok: bool) {
	entry, found := zip.find(entries, path)
	if !found {
		message^ = fmt.aprintf("not an epub: %s is missing", path, allocator = allocator)
		return "", false
	}
	content, error := zip.extract(archive, entry, allocator)
	if error != .None {
		message^ = fmt.aprintf("%s: %s", path, zip.describe(error), allocator = allocator)
		return "", false
	}
	return string(content), true
}
