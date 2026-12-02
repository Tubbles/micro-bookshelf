package epub

import "core:hash"
import "core:mem/virtual"
import "core:testing"
import "bookshelf:config"
import "bookshelf:markdown"

@(private = "file")
File :: struct {
	name:    string,
	content: string,
}

@(private = "file")
write_u16 :: proc(archive: ^[dynamic]byte, value: int) {
	append(archive, u8(value & 0xff), u8((value >> 8) & 0xff))
}

@(private = "file")
write_u32 :: proc(archive: ^[dynamic]byte, value: u32) {
	append(archive, u8(value & 0xff), u8((value >> 8) & 0xff), u8((value >> 16) & 0xff), u8(value >> 24))
}

// A zip archive with stored entries, enough for a synthetic epub.
@(private = "file")
build_archive :: proc(files: []File) -> []byte {
	archive := make([dynamic]byte)
	offsets := make([]int, len(files))
	for file, index in files {
		offsets[index] = len(archive)
		write_u32(&archive, 0x04034b50)
		write_u16(&archive, 20)
		write_u16(&archive, 0)
		write_u16(&archive, 0)
		write_u16(&archive, 0)
		write_u16(&archive, 0)
		write_u32(&archive, hash.crc32(transmute([]byte)file.content))
		write_u32(&archive, u32(len(file.content)))
		write_u32(&archive, u32(len(file.content)))
		write_u16(&archive, len(file.name))
		write_u16(&archive, 0)
		append(&archive, file.name)
		append(&archive, file.content)
	}
	directory_offset := len(archive)
	for file, index in files {
		write_u32(&archive, 0x02014b50)
		write_u16(&archive, 20)
		write_u16(&archive, 20)
		write_u16(&archive, 0)
		write_u16(&archive, 0)
		write_u16(&archive, 0)
		write_u16(&archive, 0)
		write_u32(&archive, hash.crc32(transmute([]byte)file.content))
		write_u32(&archive, u32(len(file.content)))
		write_u32(&archive, u32(len(file.content)))
		write_u16(&archive, len(file.name))
		for _ in 0 ..< 4 {
			write_u16(&archive, 0)
		}
		write_u32(&archive, 0)
		write_u32(&archive, u32(offsets[index]))
		append(&archive, file.name)
	}
	directory_size := len(archive) - directory_offset
	write_u32(&archive, 0x06054b50)
	write_u16(&archive, 0)
	write_u16(&archive, 0)
	write_u16(&archive, len(files))
	write_u16(&archive, len(files))
	write_u32(&archive, u32(directory_size))
	write_u32(&archive, u32(directory_offset))
	write_u16(&archive, 0)
	return archive[:]
}

@(private = "file")
CONTAINER :: `<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>`

@(private = "file")
PACKAGE :: `<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0">
  <metadata><dc:title>  A Synthetic
  Test Book </dc:title></metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="one" href="text/chapter%20one.xhtml" media-type="application/xhtml+xml"/>
    <item id="two" href="text/two.xhtml" media-type="application/xhtml+xml"/>
    <item id="dot" href="images/dot.png" media-type="image/png"/>
    <item id="style" href="style.css" media-type="text/css"/>
  </manifest>
  <spine><itemref idref="nav"/><itemref idref="one"/><itemref idref="two"/></spine>
</package>`

@(private = "file")
NAV :: `<html><body><nav><ol><li><a href="text/two.xhtml">Two</a></li></ol></nav></body></html>`

@(private = "file")
CHAPTER_ONE :: `<html><head><title>One</title></head><body>
<h1 id="start">First chapter</h1>
<p id="shared">See <a href="two.xhtml#shared">the other shared id</a> and <a href="two.xhtml#only-two">a unique one</a>.</p>
<p><img src="../images/dot.png" alt="A dot"/></p>
<div class="aside"><p>An aside.</p></div>
</body></html>`

@(private = "file")
CHAPTER_TWO :: `<html><body>
<h1 id="shared">Second chapter</h1>
<h2 id="only-two">Section</h2>
<p>Back to <a href="chapter%20one.xhtml">the first chapter</a> and <a href="missing.xhtml">a missing one</a>.</p>
<p><img src="../images/absent.png" alt="Absent"/></p>
</body></html>`

@(private = "file")
DOT :: "\x89PNG synthetic bytes"

@(private = "file")
synthetic_epub :: proc() -> []byte {
	files := []File {
		{"mimetype", "application/epub+zip"},
		{"META-INF/container.xml", CONTAINER},
		{"OEBPS/content.opf", PACKAGE},
		{"OEBPS/nav.xhtml", NAV},
		{"OEBPS/text/chapter one.xhtml", CHAPTER_ONE},
		{"OEBPS/text/two.xhtml", CHAPTER_TWO},
		{"OEBPS/images/dot.png", DOT},
		{"OEBPS/style.css", "p {}"},
	}
	return build_archive(files)
}

@(private = "file")
rules :: proc(t: ^testing.T) -> config.Rules {
	loaded := []config.Loaded_Source{{config.Source{"test", .User}, `elements = { "div.aside" = "note" }`}}
	resolved, message, ok := config.resolve(loaded, config.Environment{data_home = "/nowhere"})
	testing.expectf(t, ok, "configuration error: %s", message)
	return config.rules_for(resolved.config, {}, false)
}

@(test)
converts_a_synthetic_epub :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	converted, message, ok := convert(synthetic_epub(), rules(t))
	testing.expectf(t, ok, "convert failed: %s", message)
	if !ok {
		return
	}
	testing.expect_value(t, converted.title, "A Synthetic Test Book")
	testing.expect_value(t, converted.chapter_count, 2)

	expected := `# First chapter

See [the other shared id](#two/shared) and [a unique one](#only-two).

![A dot](images/dot.png)

> **Note:** An aside.

# Second chapter

## Section

Back to [the first chapter](<#chapter one/>) and [a missing one](missing.xhtml).

![Absent](images/absent.png)
`
	testing.expect_value(t, converted.book.markdown, expected)

	anchors := markdown.anchors_tsv(converted.book.anchors)
	testing.expect_value(t, anchors, "1\tchapter one/\n1\tstart\n3\tchapter one/shared\n9\ttwo/\n9\ttwo/shared\n11\tonly-two\n")
	toc := markdown.toc_tsv(converted.book.toc)
	testing.expect_value(t, toc, "1\t1\tFirst chapter\n1\t9\tSecond chapter\n2\t11\tSection\n")

	testing.expect_value(t, len(converted.images), 1)
	if len(converted.images) == 1 {
		testing.expect_value(t, converted.images[0].file_name, "dot.png")
		testing.expect_value(t, string(converted.images[0].content), DOT)
	}
	testing.expect_value(t, len(converted.warnings), 2)
	if len(converted.warnings) == 2 {
		testing.expect_value(t, converted.warnings[0], `two: link target "missing.xhtml" is not in the book`)
		testing.expect_value(t, converted.warnings[1], "image OEBPS/images/absent.png is not in the archive")
	}
}

@(test)
rejects_archives_that_are_not_epubs :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	_, garbage_message, garbage_ok := convert(transmute([]byte)string("not a zip"), rules(t))
	testing.expect(t, !garbage_ok)
	testing.expect_value(t, garbage_message, "not a zip archive (no end of central directory record)")

	no_container := build_archive({{"mimetype", "application/epub+zip"}})
	_, container_message, container_ok := convert(no_container, rules(t))
	testing.expect(t, !container_ok)
	testing.expect_value(t, container_message, "not an epub: META-INF/container.xml is missing")

	missing_chapter := build_archive({{"META-INF/container.xml", CONTAINER}, {"OEBPS/content.opf", PACKAGE}})
	_, chapter_message, chapter_ok := convert(missing_chapter, rules(t))
	testing.expect(t, !chapter_ok)
	testing.expect_value(t, chapter_message, "not an epub: OEBPS/text/chapter one.xhtml is missing")

	// Every truncation of a valid epub fails cleanly or converts.
	archive := synthetic_epub()
	for length in 0 ..< len(archive) {
		_, _, _ = convert(archive[:length], rules(t))
	}
}

@(test)
names_documents_uniquely :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	names := document_names({"a/index.xhtml", "b/index.xhtml", "c/other.html", "noextension"})
	testing.expect_value(t, names[0], "index")
	testing.expect_value(t, names[1], "index-2")
	testing.expect_value(t, names[2], "other")
	testing.expect_value(t, names[3], "noextension")
	path, ok := rootfile_path(CONTAINER)
	testing.expect(t, ok)
	testing.expect_value(t, path, "OEBPS/content.opf")
}
