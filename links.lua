-- links: pure Markdown link handling for a book: which link is under the
-- cursor, whether its line is code, and what its target points at.
--
-- Loaded by micro and by busted alike, see library.lua's header.
--
-- Positions are 1 based byte indexes into the line. micro counts cursor
-- columns in characters, so the caller converts with micro's own text
-- functions before asking.

local M = {}

-- The index of the "]" that closes the "[" at open_index, counting
-- nested pairs so that link text may hold brackets. nil when unclosed.
local function closing_bracket(line, open_index)
    local depth = 0
    for index = open_index, #line do
        local character = line:sub(index, index)
        if character == "[" then
            depth = depth + 1
        elseif character == "]" then
            depth = depth - 1
            if depth == 0 then
                return index
            end
        end
    end
    return nil
end

-- Reads the target that starts at index, right after "](". The importer
-- writes a target with a space or a parenthesis as (<target>), any
-- other target runs to the first ")". Returns the target and the index
-- of the closing ")", or nil when the link is not closed.
local function read_target(line, index)
    if line:sub(index, index) == "<" then
        local close = line:find(">)", index + 1, true)
        if close == nil then
            return nil
        end
        return line:sub(index + 1, close - 1), close + 1
    end
    local close = line:find(")", index, true)
    if close == nil then
        return nil
    end
    return line:sub(index, close - 1), close
end

-- The first run of exactly length backticks at or after index, as its
-- start and end, or nil.
local function backtick_run(line, length, index)
    local run_start, run_end = line:find("`+", index)
    while run_start do
        if run_end - run_start + 1 == length then
            return run_start, run_end
        end
        run_start, run_end = line:find("`+", run_end + 1)
    end
    return nil
end

-- line with every byte of its inline code spans turned into a space, so
-- that brackets in code are not taken for links while byte indexes stay
-- where they were. As in CommonMark, a run of backticks opens a span
-- that the next run of the same length closes, and a run without a
-- partner is plain text.
local function without_code_spans(line)
    local pieces = {}
    local copied_to = 0
    local open_start, open_end = line:find("`+")
    while open_start do
        local close_start, close_end = backtick_run(line, open_end - open_start + 1, open_end + 1)
        if close_start then
            pieces[#pieces + 1] = line:sub(copied_to + 1, open_start - 1)
            pieces[#pieces + 1] = string.rep(" ", close_end - open_start + 1)
            copied_to = close_end
            open_start, open_end = line:find("`+", close_end + 1)
        else
            open_start, open_end = line:find("`+", open_end + 1)
        end
    end
    pieces[#pieces + 1] = line:sub(copied_to + 1)
    return table.concat(pieces)
end

-- Every link and image in line as {start, finish, target}, start and
-- finish being the indexes of its first and last byte ("!" or "[", and
-- ")"). A link nested in another's text, like an image inside a link,
-- is listed on its own. Inline code is not searched, though a link's
-- text may be code.
function M.find_links(line)
    local text = without_code_spans(line)
    local found = {}
    local open_index = text:find("[", 1, true)
    while open_index do
        local close_index = closing_bracket(text, open_index)
        if close_index and text:sub(close_index + 1, close_index + 1) == "(" then
            local target, finish = read_target(text, close_index + 2)
            if target and target ~= "" then
                local start = open_index
                if text:sub(open_index - 1, open_index - 1) == "!" then
                    start = open_index - 1
                end
                found[#found + 1] = {start = start, finish = finish, target = target}
            end
        end
        open_index = text:find("[", open_index + 1, true)
    end
    return found
end

-- Whether the line that follows text, which holds all the lines before
-- it, is inside a fenced code block, where nothing is a link. A fence
-- opens with three or more backticks and closes on a line of backticks
-- only, at least as many as opened it: the importer makes a fence longer
-- than any run of backticks in its code.
function M.inside_fence(text)
    local open_length = nil
    for line in text:gmatch("[^\n]+") do
        local run, rest = line:match("^%s*(```+)(.*)$")
        if run and open_length == nil then
            open_length = #run
        elseif run and #run >= open_length and rest:match("^%s*$") then
            open_length = nil
        end
    end
    return open_length ~= nil
end

-- The target of the link under byte index, or nil. With nested links
-- the innermost one wins, so the cursor on an image inside a link opens
-- the image.
function M.target_at(line, index)
    local best = nil
    for _, link in ipairs(M.find_links(line)) do
        local covers = link.start <= index and index <= link.finish
        if covers and (best == nil or link.finish - link.start < best.finish - best.start) then
            best = link
        end
    end
    return best and best.target
end

-- What a target points at: "anchor" with the id for "#id" (a place in
-- the book), "web" with the target for anything that starts with a URL
-- scheme, "file" with the target for a path, which is relative to the
-- book directory unless absolute.
function M.classify(target)
    if target:sub(1, 1) == "#" then
        return "anchor", target:sub(2)
    end
    if target:match("^%a[%w+.-]*:") then
        return "web", target
    end
    return "file", target
end

function M.resolve_file(directory, target)
    if target:sub(1, 1) == "/" then
        return target
    end
    return directory .. "/" .. target
end

links = M
return M
