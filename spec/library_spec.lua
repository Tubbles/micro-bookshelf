local library = require("library")

describe("library.parse_book_list", function()
    it("reads slug, directory and title per line", function()
        local output = "first\t/library/first\tFirst Book\nsecond\t/library/second\tSecond Book\n"
        assert.are.same({
            {slug = "first", directory = "/library/first", title = "First Book"},
            {slug = "second", directory = "/library/second", title = "Second Book"},
        }, library.parse_book_list(output))
    end)

    it("shows a book without a title by its slug", function()
        assert.are.same({{slug = "untitled", directory = "/library/untitled", title = "untitled"}},
            library.parse_book_list("untitled\t/library/untitled\t\n"))
    end)

    it("keeps spaces in directories and titles", function()
        local books = library.parse_book_list("book\t/home/some one/library/book\tA Title: With Words\n")
        assert.are.equal("/home/some one/library/book", books[1].directory)
        assert.are.equal("A Title: With Words", books[1].title)
    end)

    it("skips lines that are not books", function()
        local output = "bookshelf: warning: something\nbook\t/library/book\tTitle\n\n"
        assert.are.equal(1, #library.parse_book_list(output))
    end)

    it("reads the last line without a trailing newline", function()
        assert.are.equal(1, #library.parse_book_list("book\t/library/book\tTitle"))
    end)

    it("returns an empty list for an empty library", function()
        assert.are.same({}, library.parse_book_list(""))
    end)
end)

describe("library.sorted_by_title", function()
    it("orders by title ignoring case, ties by slug", function()
        local books = {
            {slug = "c", title = "beta"},
            {slug = "b", title = "Alpha"},
            {slug = "a", title = "alpha"},
        }
        local sorted = library.sorted_by_title(books)
        assert.are.equal("a", sorted[1].slug)
        assert.are.equal("b", sorted[2].slug)
        assert.are.equal("c", sorted[3].slug)
    end)

    it("leaves the input order alone", function()
        local books = {{slug = "z", title = "Z"}, {slug = "a", title = "A"}}
        library.sorted_by_title(books)
        assert.are.equal("z", books[1].slug)
    end)
end)

describe("library.book_rows", function()
    it("lists the titles", function()
        assert.are.same({"One", "Two"}, library.book_rows({{title = "One"}, {title = "Two"}}))
    end)
end)

describe("library.list_failure_message", function()
    it("names the missing program", function()
        local message = library.list_failure_message("", 'exec: "bookshelf": executable file not found in $PATH')
        assert.is_truthy(message:find("not installed or not on PATH", 1, true))
    end)

    it("passes on the first line the program printed", function()
        local output = "bookshelf: cannot read the library /x: permission denied\nmore\n"
        assert.are.equal("bookshelf: cannot read the library /x: permission denied",
            library.list_failure_message(output, "exit status 1"))
    end)

    it("falls back to the error when there is no output", function()
        assert.are.equal("bookshelf: bookshelf list failed: exit status 2",
            library.list_failure_message("", "exit status 2"))
    end)
end)

describe("library.parse_toc", function()
    it("reads depth, line and title", function()
        local text = "1\t2\tBook\n2\t14\tPart One\n3\t39\tA: B, C\n"
        assert.are.same({
            {depth = 1, line = 2, title = "Book"},
            {depth = 2, line = 14, title = "Part One"},
            {depth = 3, line = 39, title = "A: B, C"},
        }, library.parse_toc(text))
    end)

    it("skips malformed rows", function()
        assert.are.equal(1, #library.parse_toc("x\t1\tBad\n1\t2\tGood\n\n"))
    end)

    it("keeps an empty title", function()
        assert.are.equal("", library.parse_toc("1\t5\t\n")[1].title)
    end)
end)

describe("library.toc_rows", function()
    it("indents two spaces per level", function()
        local entries = {
            {depth = 1, title = "Book"},
            {depth = 2, title = "Chapter"},
            {depth = 4, title = "Deep"},
        }
        assert.are.same({"Book", "  Chapter", "      Deep"}, library.toc_rows(entries))
    end)

    it("indents relative to the shallowest heading", function()
        local entries = {{depth = 2, title = "Chapter"}, {depth = 3, title = "Section"}}
        assert.are.same({"Chapter", "  Section"}, library.toc_rows(entries))
    end)
end)

describe("library.parse_anchors", function()
    it("maps each id to its line", function()
        local anchors = library.parse_anchors("2\tpreface/\n6\tpreface\n19\tfirst-steps\n")
        assert.are.equal(2, anchors["preface/"])
        assert.are.equal(6, anchors["preface"])
        assert.are.equal(19, anchors["first-steps"])
    end)

    it("keeps the first row of a repeated id", function()
        assert.are.equal(3, library.parse_anchors("3\tsame\n9\tsame\n")["same"])
    end)

    it("has no entry for an unknown id", function()
        assert.is_nil(library.parse_anchors("3\tknown\n")["unknown"])
    end)
end)

describe("library.is_inside", function()
    it("accepts the directory itself and paths below it", function()
        assert.is_truthy(library.is_inside("/library/book", "/library/book"))
        assert.is_truthy(library.is_inside("/library/book/book.md", "/library/book"))
        assert.is_truthy(library.is_inside("/library/book/images/a.png", "/library/book/"))
    end)

    it("rejects a sibling that shares the prefix", function()
        assert.is_false(library.is_inside("/library/book-2/book.md", "/library/book"))
    end)

    it("rejects unrelated paths", function()
        assert.is_false(library.is_inside("/home/notes.md", "/library/book"))
        assert.is_false(library.is_inside("", "/library/book"))
    end)
end)

describe("library.book_of_path", function()
    local books = {
        {slug = "one", directory = "/library/one"},
        {slug = "two", directory = "/library/two"},
    }

    it("finds the book a path belongs to", function()
        assert.are.equal("two", library.book_of_path(books, "/library/two/book.md").slug)
    end)

    it("returns nil outside every book", function()
        assert.is_nil(library.book_of_path(books, "/library/three/book.md"))
        assert.is_nil(library.book_of_path({}, "/library/one/book.md"))
    end)
end)

describe("library.complete_command", function()
    it("offers every argument after the command name", function()
        local completions, suggestions = library.complete_command("bookshelf ", 10)
        assert.are.same({"toc"}, completions)
        assert.are.same({"toc"}, suggestions)
    end)

    it("completes the rest of a started argument", function()
        local completions, suggestions = library.complete_command("bookshelf to", 12)
        assert.are.same({"c"}, completions)
        assert.are.same({"toc"}, suggestions)
    end)

    it("looks only at the text before the cursor", function()
        local completions = library.complete_command("bookshelf toc", 10)
        assert.are.same({"toc"}, completions)
    end)

    it("offers nothing for an argument that does not match", function()
        local completions, suggestions = library.complete_command("bookshelf x", 11)
        assert.are.same({}, completions)
        assert.are.same({}, suggestions)
    end)

    it("offers nothing while the command name is typed or after the first argument", function()
        assert.are.same({}, (library.complete_command("books", 5)))
        assert.are.same({}, (library.complete_command("bookshelf toc ", 14)))
    end)
end)
