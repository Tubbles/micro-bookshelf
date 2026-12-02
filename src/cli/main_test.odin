package main

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:testing"
import "core:time"
import "bookshelf:epub"
import "bookshelf:markdown"

// Library tests write below the repository's git ignored tmp/.
@(private = "file")
make_library :: proc(t: ^testing.T, name: string) -> string {
	root := join_path(#directory, "..", "..", "tmp", fmt.aprintf("cli-test-%s-%d", name, os.get_pid()))
	_ = os.remove_all(root)
	testing.expect_value(t, os.make_directory_all(root), nil)
	return root
}

@(private = "file")
sample_book :: proc(text: string) -> epub.Converted {
	images := make([]epub.Image_File, 1)
	images[0] = epub.Image_File{"dot.png", transmute([]byte)string("synthetic")}
	toc := make([]markdown.Toc_Entry, 1)
	toc[0] = {1, 1, "Title"}
	anchors := make([]markdown.Anchor, 1)
	anchors[0] = {1, "chapter/"}
	return epub.Converted {
		title = "Synthetic",
		chapter_count = 1,
		book = markdown.Book{markdown = text, toc = toc, anchors = anchors},
		images = images,
	}
}

@(private = "file")
read_text :: proc(path: string) -> string {
	content, _ := os.read_entire_file_from_path(path, context.allocator)
	return string(content)
}

@(test)
writes_and_replaces_a_book :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	library := make_library(t, "replace")
	defer os.remove_all(library)

	directory, ok := write_book(library, "synthetic", book_metadata("Synthetic", "/books/synthetic.epub", time.Time{}), sample_book("# Title\n"))
	testing.expect(t, ok)
	testing.expect_value(t, read_text(join_path(directory, "book.md")), "# Title\n")
	testing.expect_value(t, read_text(join_path(directory, "toc.tsv")), "1\t1\tTitle\n")
	testing.expect_value(t, read_text(join_path(directory, "anchors.tsv")), "1\tchapter/\n")
	testing.expect_value(t, read_text(join_path(directory, "images", "dot.png")), "synthetic")
	testing.expect_value(t, book_title(read_text(join_path(directory, BOOK_METADATA))), "Synthetic")

	_, replaced := write_book(library, "synthetic", book_metadata("Synthetic", "/books/synthetic.epub", time.Time{}), sample_book("# Second version\n"))
	testing.expect(t, replaced)
	testing.expect_value(t, read_text(join_path(directory, "book.md")), "# Second version\n")

	// Only the book directory is left, no temporary siblings.
	infos, _ := os.read_all_directory_by_path(library, context.allocator)
	testing.expect_value(t, len(infos), 1)
}

@(test)
refuses_to_replace_a_foreign_directory :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	library := make_library(t, "foreign_directory")
	defer os.remove_all(library)

	foreign_directory := join_path(library, "notes")
	testing.expect_value(t, os.make_directory(foreign_directory), nil)
	testing.expect(t, write_file(join_path(foreign_directory, "keep.txt"), transmute([]byte)string("mine")))
	_, ok := write_book(library, "notes", book_metadata("Notes", "/n.epub", time.Time{}), sample_book("x\n"))
	testing.expect(t, !ok)
	testing.expect_value(t, read_text(join_path(foreign_directory, "keep.txt")), "mine")
	testing.expect(t, !os.exists(join_path(foreign_directory, "book.md")))
}

// A directory outside the library that looks like a book.
@(private = "file")
make_outside_book :: proc(t: ^testing.T, name: string) -> string {
	outside := make_library(t, name)
	testing.expect(t, write_file(join_path(outside, BOOK_METADATA), transmute([]byte)string("title = \"Outside\"\n")))
	testing.expect(t, write_file(join_path(outside, "keep.txt"), transmute([]byte)string("mine")))
	return outside
}

@(private = "file")
expect_outside_untouched :: proc(t: ^testing.T, outside: string) {
	testing.expect_value(t, read_text(join_path(outside, BOOK_METADATA)), "title = \"Outside\"\n")
	testing.expect_value(t, read_text(join_path(outside, "keep.txt")), "mine")
	testing.expect(t, !os.exists(join_path(outside, "book.md")))
}

@(test)
refuses_to_replace_a_symbolic_link :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	library := make_library(t, "symlink-library")
	defer os.remove_all(library)
	outside := make_outside_book(t, "symlink-outside")
	defer os.remove_all(outside)

	link := join_path(library, "linked")
	testing.expect_value(t, os.symlink(outside, link), nil)
	_, ok := write_book(library, "linked", book_metadata("Linked", "/l.epub", time.Time{}), sample_book("x\n"))
	testing.expect(t, !ok)
	expect_outside_untouched(t, outside)
	info, error := os.lstat(link, context.allocator)
	testing.expect_value(t, error, nil)
	testing.expect_value(t, info.type, os.File_Type.Symlink)
}

@(test)
stale_temporary_links_are_unlinked_not_followed :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	library := make_library(t, "stale-library")
	defer os.remove_all(library)
	outside := make_outside_book(t, "stale-outside")
	defer os.remove_all(outside)

	_, first := write_book(library, "synthetic", book_metadata("Synthetic", "/s.epub", time.Time{}), sample_book("# One\n"))
	testing.expect(t, first)
	process := os.get_pid()
	for name in ([]string{fmt.aprintf(".synthetic.import-%d", process), fmt.aprintf(".synthetic.previous-%d", process)}) {
		testing.expect_value(t, os.symlink(outside, join_path(library, name)), nil)
	}
	directory, second := write_book(library, "synthetic", book_metadata("Synthetic", "/s.epub", time.Time{}), sample_book("# Two\n"))
	testing.expect(t, second)
	testing.expect_value(t, read_text(join_path(directory, "book.md")), "# Two\n")
	expect_outside_untouched(t, outside)
}

@(test)
parses_import_arguments :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	options, _, ok := parse_import_arguments({"--name", "my-book", "book.epub"})
	testing.expect(t, ok)
	testing.expect_value(t, options.name, "my-book")
	testing.expect_value(t, options.source, "book.epub")

	options, _, ok = parse_import_arguments({"book.epub", "--name=other"})
	testing.expect(t, ok)
	testing.expect_value(t, options.name, "other")

	cases := [][2]string{{"", "import needs a file"}, {"--name", "--name needs a value"}, {"--bogus", "unknown option --bogus"}, {"a.epub b.epub", "import takes one file"}}
	for test_case in cases {
		arguments: []string
		switch test_case[0] {
		case "":
			arguments = {}
		case "a.epub b.epub":
			arguments = {"a.epub", "b.epub"}
		case:
			arguments = {test_case[0]}
		}
		_, message, case_ok := parse_import_arguments(arguments)
		testing.expect(t, !case_ok)
		testing.expect_value(t, message, test_case[1])
	}
	_, slug_message, slug_ok := parse_import_arguments({"--name", "../escape", "book.epub"})
	testing.expect(t, !slug_ok)
	testing.expect_value(t, slug_message, `--name "../escape" is not a usable directory name`)
	for empty in ([][]string{{"--name", "", "book.epub"}, {"--name=", "book.epub"}}) {
		_, empty_message, empty_ok := parse_import_arguments(empty)
		testing.expect(t, !empty_ok)
		testing.expect_value(t, empty_message, `--name "" is not a usable directory name`)
	}
}

@(test)
splits_file_names :: proc(t: ^testing.T) {
	arena: virtual.Arena
	testing.expect_value(t, virtual.arena_init_growing(&arena), nil)
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	testing.expect_value(t, file_extension("Book.EPUB"), "epub")
	testing.expect_value(t, file_extension("noextension"), "")
	testing.expect_value(t, file_stem("odin_book_1_10.epub"), "odin_book_1_10")
	testing.expect_value(t, file_stem(".hidden"), ".hidden")
	metadata := book_metadata("A \"quoted\" title", "/b.epub", time.Time{})
	testing.expect_value(t, book_title(metadata), "A \"quoted\" title")
}
