-- library: pure parsing of what the importer writes (`bookshelf list`,
-- toc.tsv, anchors.tsv) and the picker rows built from it.
--
-- This file is loaded two different ways:
--   1. By micro at plugin load time, where micro prepends
--      `module("bookshelf", package.seeall)` so the assignment to
--      `library` at the bottom lands on the plugin's table.
--   2. By busted's `require("library")` for unit tests, where the
--      assignment becomes a global in _G and the `return M` gives the
--      spec a local binding.
--
-- The trick that makes one file work in both: never `require` a sibling
-- module at file load time. Micro's plugin loader has no package.path
-- entry that would find siblings, so cross-module access happens inside
-- function bodies, after every sibling has set its global.

local M = {}

-- One book per line: slug, directory, title, tab separated. micro hands
-- the plugin stdout and stderr mixed, so a line of any other shape is a
-- message, not a book, and is skipped. A book without a title is shown
-- by its slug.
function M.parse_book_list(output)
    local books = {}
    for line in output:gmatch("[^\n]+") do
        local slug, directory, title = line:match("^([^\t]+)\t([^\t]+)\t([^\t]*)$")
        if slug then
            if title == "" then
                title = slug
            end
            books[#books + 1] = {slug = slug, directory = directory, title = title}
        end
    end
    return books
end

-- A copy of books ordered by title, ignoring case. `bookshelf list`
-- orders by slug, which is not what a reader scans for.
function M.sorted_by_title(books)
    local sorted = {}
    for index, book in ipairs(books) do
        sorted[index] = book
    end
    table.sort(sorted, function(first, second)
        local first_title, second_title = first.title:lower(), second.title:lower()
        if first_title == second_title then
            return first.slug < second.slug
        end
        return first_title < second_title
    end)
    return sorted
end

function M.book_rows(books)
    local rows = {}
    for index, book in ipairs(books) do
        rows[index] = book.title
    end
    return rows
end

-- What the InfoBar says when `bookshelf list` failed. A program that
-- could not start leaves no output, so only the error tells why. A
-- program that ran and failed explains itself on its first line, which
-- the importer already prefixes with "bookshelf:".
function M.list_failure_message(output, error_text)
    if error_text:find("executable file not found", 1, true) then
        return "bookshelf: the bookshelf program is not installed or not on PATH"
    end
    local first_line = output:match("[^\n]+")
    if first_line then
        return first_line
    end
    return "bookshelf: bookshelf list failed: " .. error_text
end

-- toc.tsv rows: depth, line, title. The line is 1 based in book.md.
function M.parse_toc(text)
    local entries = {}
    for row in text:gmatch("[^\n]+") do
        local depth, line, title = row:match("^(%d+)\t(%d+)\t(.*)$")
        if depth then
            entries[#entries + 1] = {depth = tonumber(depth), line = tonumber(line), title = title}
        end
    end
    return entries
end

-- Picker rows for a table of contents, indented two spaces per level
-- below the shallowest heading, so a book without a level 1 heading
-- does not start indented.
function M.toc_rows(entries)
    local shallowest = math.huge
    for _, entry in ipairs(entries) do
        shallowest = math.min(shallowest, entry.depth)
    end
    local rows = {}
    for index, entry in ipairs(entries) do
        rows[index] = string.rep("  ", entry.depth - shallowest) .. entry.title
    end
    return rows
end

-- anchors.tsv rows: line, id. Maps each id to its 1 based line. The
-- importer writes each id once, the first row wins should it not.
function M.parse_anchors(text)
    local lines_by_id = {}
    for row in text:gmatch("[^\n]+") do
        local line, id = row:match("^(%d+)\t(.+)$")
        if line and lines_by_id[id] == nil then
            lines_by_id[id] = tonumber(line)
        end
    end
    return lines_by_id
end

-- Whether path is directory or lies below it. A plain prefix test would
-- count /books/odin-book-2 as part of /books/odin-book.
function M.is_inside(path, directory)
    if path == directory then
        return true
    end
    local prefix = directory
    if prefix:sub(-1) ~= "/" then
        prefix = prefix .. "/"
    end
    return path:sub(1, #prefix) == prefix
end

function M.book_of_path(books, path)
    for _, book in ipairs(books) do
        if M.is_inside(path, book.directory) then
            return book
        end
    end
    return nil
end

-- The arguments `> bookshelf` takes after its name.
local COMMAND_ARGUMENTS = {"toc"}

-- What the command bar completes when the cursor is cursor_x characters
-- into line: the endings to insert, and the whole arguments to show.
-- Only the first argument completes. micro's command palette lists
-- `bookshelf <argument>` for whatever this returns for "bookshelf ".
function M.complete_command(line, cursor_x)
    local typed = line:sub(1, cursor_x):match("^%S+%s+(%S*)$")
    local completions, suggestions = {}, {}
    if typed == nil then
        return completions, suggestions
    end
    for _, argument in ipairs(COMMAND_ARGUMENTS) do
        if argument:sub(1, #typed) == typed then
            completions[#completions + 1] = argument:sub(#typed + 1)
            suggestions[#suggestions + 1] = argument
        end
    end
    return completions, suggestions
end

library = M
return M
