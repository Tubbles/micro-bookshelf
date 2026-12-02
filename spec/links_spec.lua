local links = require("links")

describe("links.find_links", function()
    it("finds a link with its span", function()
        local line = "see [the start](#start) now"
        assert.are.same({{start = 5, finish = 23, target = "#start"}}, links.find_links(line))
    end)

    it("finds an image, starting at the exclamation mark", function()
        assert.are.same({{start = 1, finish = 20, target = "images/a.jpg"}},
            links.find_links("![alt](images/a.jpg)"))
    end)

    it("finds several links on one line", function()
        local found = links.find_links("[a](#one) and [b](https://example.com/x)")
        assert.are.equal(2, #found)
        assert.are.equal("#one", found[1].target)
        assert.are.equal("https://example.com/x", found[2].target)
    end)

    it("allows brackets inside link text", function()
        local found = links.find_links("[see [1] and [2]](#notes)")
        assert.are.same({{start = 1, finish = 25, target = "#notes"}}, found)
    end)

    it("reads a target in angle brackets with spaces and parentheses", function()
        local found = links.find_links("[x](<images/a picture (1).png>)")
        assert.are.equal("images/a picture (1).png", found[1].target)
        assert.are.equal(31, found[1].finish)
    end)

    it("lists an image inside a link on its own", function()
        local found = links.find_links("[![logo](images/logo.png)](https://example.com)")
        assert.are.equal(2, #found)
        assert.are.equal("https://example.com", found[1].target)
        assert.are.equal("images/logo.png", found[2].target)
    end)

    it("ignores brackets that are not links", function()
        assert.are.same({}, links.find_links("an array [3]int and [x] (y)"))
        assert.are.same({}, links.find_links("[unclosed](#target"))
        assert.are.same({}, links.find_links("[empty]()"))
        assert.are.same({}, links.find_links("[open text(#x)"))
    end)

    it("finds the link after an unbalanced bracket", function()
        local found = links.find_links("[a [b](#x)")
        assert.are.equal(1, #found)
        assert.are.equal("#x", found[1].target)
        assert.are.equal(4, found[1].start)
    end)

    it("returns an empty list for a line without links", function()
        assert.are.same({}, links.find_links(""))
        assert.are.same({}, links.find_links("plain text"))
    end)

    it("ignores what only looks like a link inside a code span", function()
        assert.are.same({}, links.find_links("`procs[0](x)`"))
        assert.are.same({}, links.find_links("call ``f[1](y)`` here"))
        assert.are.same({}, links.find_links("``a ` [b](#c) ``"))
    end)

    it("finds a link next to a code span", function()
        local found = links.find_links("see `a[0](b)` and [real](#x)")
        assert.are.equal(1, #found)
        assert.are.equal("#x", found[1].target)
        assert.are.equal(19, found[1].start)
    end)

    it("finds a link whose text is a code span", function()
        assert.are.same({{start = 1, finish = 13, target = "#id"}}, links.find_links("[`code`](#id)"))
        assert.are.same({{start = 1, finish = 10, target = "#id"}}, links.find_links("[`]`](#id)"))
    end)

    it("takes a backtick without a partner as plain text", function()
        local found = links.find_links("a ` [b](#c)")
        assert.are.equal(1, #found)
        assert.are.equal("#c", found[1].target)
    end)
end)

describe("links.inside_fence", function()
    it("is outside without fences", function()
        assert.is_false(links.inside_fence(""))
        assert.is_false(links.inside_fence("text\n\nmore text\n"))
    end)

    it("is inside after an opening fence", function()
        assert.is_truthy(links.inside_fence("text\n```odin\ncode\n"))
        assert.is_truthy(links.inside_fence("```\ncode"))
    end)

    it("is outside after a closing fence", function()
        assert.is_false(links.inside_fence("```odin\ncode\n```\n"))
        assert.is_false(links.inside_fence("```\n````\n"))
    end)

    it("closes only on a fence at least as long as the opening one", function()
        assert.is_truthy(links.inside_fence("````\n```\n"))
        assert.is_false(links.inside_fence("````md\n```\n````\n"))
        assert.is_truthy(links.inside_fence("`````\n````\n"))
    end)

    it("does not close on a fence line with a language", function()
        assert.is_truthy(links.inside_fence("```\ncode\n```odin\n"))
    end)

    it("accepts indented fences", function()
        assert.is_truthy(links.inside_fence("- item\n\n  ```odin\n  code\n"))
        assert.is_false(links.inside_fence("  ```odin\n  code\n  ```\n"))
    end)

    it("needs at least three backticks to open a fence", function()
        assert.is_false(links.inside_fence("``code`` and text\n"))
    end)
end)

describe("links.target_at", function()
    local line = "go [here](#a), then [there](#b)."

    it("returns the target under the index", function()
        assert.are.equal("#a", links.target_at(line, 4))
        assert.are.equal("#a", links.target_at(line, 8))
        assert.are.equal("#a", links.target_at(line, 13))
        assert.are.equal("#b", links.target_at(line, 21))
    end)

    it("returns nil between links", function()
        assert.is_nil(links.target_at(line, 1))
        assert.is_nil(links.target_at(line, 14))
        assert.is_nil(links.target_at(line, #line))
        assert.is_nil(links.target_at(line, #line + 1))
    end)

    it("prefers the innermost of nested links", function()
        local nested = "[![logo](images/logo.png)](https://example.com)"
        assert.are.equal("https://example.com", links.target_at(nested, 1))
        assert.are.equal("images/logo.png", links.target_at(nested, 2))
        assert.are.equal("images/logo.png", links.target_at(nested, 25))
        assert.are.equal("https://example.com", links.target_at(nested, 26))
    end)

    it("returns nil on a link look-alike inside a code span", function()
        local text = "x `f[0](y)` z"
        assert.is_nil(links.target_at(text, 5))
        assert.is_nil(links.target_at(text, 8))
    end)

    it("works with bytes of multibyte characters before the link", function()
        local text = "caf\195\169 [x](#y)"
        assert.are.equal("#y", links.target_at(text, 7))
        assert.is_nil(links.target_at(text, 6))
    end)
end)

describe("links.classify", function()
    it("takes #id as an anchor in the book", function()
        local kind, value = links.classify("#first-steps")
        assert.are.equal("anchor", kind)
        assert.are.equal("first-steps", value)
    end)

    it("keeps slashes in anchor ids", function()
        local kind, value = links.classify("#part-two/summary")
        assert.are.equal("anchor", kind)
        assert.are.equal("part-two/summary", value)
    end)

    it("takes anything with a URL scheme as web", function()
        assert.are.equal("web", (links.classify("https://example.com/a#b")))
        assert.are.equal("web", (links.classify("http://example.com")))
        assert.are.equal("web", (links.classify("mailto:someone@example.com")))
    end)

    it("takes paths as files", function()
        local kind, value = links.classify("images/a.jpg")
        assert.are.equal("file", kind)
        assert.are.equal("images/a.jpg", value)
        assert.are.equal("file", (links.classify("/tmp/a.png")))
        assert.are.equal("file", (links.classify("images/a:b.png")))
    end)
end)

describe("links.resolve_file", function()
    it("joins a relative path to the book directory", function()
        assert.are.equal("/library/book/images/a.jpg", links.resolve_file("/library/book", "images/a.jpg"))
    end)

    it("keeps an absolute path", function()
        assert.are.equal("/tmp/a.png", links.resolve_file("/library/book", "/tmp/a.png"))
    end)
end)
