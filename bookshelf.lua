VERSION = "0.2.0"

-- bookshelf: reads books that the bookshelf importer converted to
-- Markdown. See DESIGN.md for the library layout this relies on.
--
-- This file is the only one that touches micro's plugin API. The pure
-- modules (library, links) are sibling top level .lua files that micro
-- loads automatically, see library.lua's header for the load model.

local micro = import("micro")
local buffer = import("micro/buffer")
local config = import("micro/config")
local shell = import("micro/shell")
local micro_util = import("micro/util")
local filepath = import("path/filepath")

-- The books `bookshelf list` printed, nil until first needed. Asked once
-- so that opening a file costs no process, and asked again by
-- `> bookshelf` so that a book imported meanwhile is seen.
local cached_books = nil
-- Why the last `bookshelf list` failed, nil when it worked.
local cached_failure = nil

-- micro makes a buffer's AbsPath absolute and resolves its symbolic
-- links, so book directories get the same treatment before paths are
-- compared. A relative `library` makes `bookshelf list` print relative
-- directories, relative to the working directory it shares with micro.
local function resolve_directory(directory)
    local absolute, absolute_error = filepath.Abs(directory)
    if absolute_error ~= nil then
        return directory
    end
    local resolved, resolve_error = filepath.EvalSymlinks(absolute)
    if resolve_error ~= nil then
        return absolute
    end
    return resolved
end

local function refresh_books()
    local output, run_error = shell.ExecCommand("bookshelf", "list")
    if run_error ~= nil then
        cached_books = {}
        cached_failure = library.list_failure_message(output, run_error:Error())
        return
    end
    cached_books = library.parse_book_list(output)
    cached_failure = nil
    for _, book in ipairs(cached_books) do
        book.directory = resolve_directory(book.directory)
    end
end

local function book_of_buffer(buf)
    if buf.AbsPath == "" or buf.Type.Kind ~= buffer.BTDefault then
        return nil
    end
    if cached_books == nil then
        refresh_books()
    end
    return library.book_of_path(cached_books, buf.AbsPath)
end

local function read_file(path)
    local file = io.open(path, "r")
    if file == nil then
        return nil
    end
    local text = file:read("*a")
    file:close()
    return text
end

-- The fork's jump list (Tubbles/micro) is reachable from Lua through
-- two methods upstream micro lacks: PushJump records a place to come
-- back to, and GotoLocBare moves the cursor without the list noticing.
-- A jump records its origin once, explicitly.
local function record_jump(bp)
    if bp.PushJump ~= nil then
        bp:PushJump()
    end
end

local function move_cursor(cursor, loc)
    if cursor.GotoLocBare ~= nil then
        cursor:GotoLocBare(loc)
    else
        cursor:GotoLoc(loc)
    end
end

-- Puts the cursor on the 1 based line and that line at the top of the
-- view. ScrollAdjust keeps the view from running past the end of the
-- book, as micro does for its own jumps, so a heading on the last page
-- shows lower down.
local function show_line_at_top(bp, line_number)
    local line_index = math.max(0, math.min(line_number, bp.Buf:LinesNum()) - 1)
    bp.Cursor:ResetSelection()
    move_cursor(bp.Cursor, buffer.Loc(0, line_index))
    local view = bp:GetView()
    view.StartLine = buffer.SLoc(line_index, 0)
    view.StartCol = 0
    bp:ScrollAdjust()
end

-- A pane that shows a book keeps showing books, any other pane is left
-- alone and the book opens in a new tab. Switching tabs records the
-- origin in the jump list by itself.
local function open_book(bp, book, line_number)
    local path = book.directory .. "/book.md"
    if book_of_buffer(bp.Buf) == nil then
        bp:NewTabCmd({path})
        bp = micro.CurPane()
        if bp.Buf.AbsPath ~= path then
            return
        end
    else
        record_jump(bp)
        if bp.Buf.AbsPath ~= path then
            local buf, open_error = buffer.NewBufferFromFile(path)
            if open_error ~= nil then
                micro.InfoBar():Error("bookshelf: " .. open_error:Error())
                return
            end
            bp:OpenBuffer(buf)
        end
    end
    show_line_at_top(bp, line_number)
end

local function open_toc_picker(bp, book)
    local text = read_file(book.directory .. "/toc.tsv")
    if text == nil then
        micro.InfoBar():Error("bookshelf: cannot read " .. book.directory .. "/toc.tsv")
        return
    end
    local entries = library.parse_toc(text)
    if #entries == 0 then
        micro.InfoBar():Message("bookshelf: " .. book.title .. " has no headings")
        return
    end
    micro.OpenPicker({
        title = book.title,
        items = library.toc_rows(entries),
        onSelect = function(index)
            open_book(bp, book, entries[index].line)
        end,
    })
end

local function open_books_picker(bp)
    refresh_books()
    if cached_failure ~= nil then
        micro.InfoBar():Error(cached_failure)
        return
    end
    if #cached_books == 0 then
        micro.InfoBar():Message("bookshelf: the library is empty, import a book with: bookshelf import <file>")
        return
    end
    local books = library.sorted_by_title(cached_books)
    micro.OpenPicker({
        title = "Books",
        items = library.book_rows(books),
        onSelect = function(index)
            open_toc_picker(bp, books[index])
        end,
    })
end

local function open_current_toc_picker(bp)
    local book = book_of_buffer(bp.Buf)
    if book ~= nil then
        open_toc_picker(bp, book)
    elseif cached_failure ~= nil then
        micro.InfoBar():Error(cached_failure)
    else
        micro.InfoBar():Message("bookshelf: this buffer is not part of a book")
    end
end

local function run_command(bp, arguments)
    if micro.OpenPicker == nil then
        micro.InfoBar():Error("bookshelf: this micro has no micro.OpenPicker, the pickers need the Tubbles/micro fork")
        return
    end
    if #arguments == 0 then
        open_books_picker(bp)
    elseif #arguments == 1 and arguments[1] == "toc" then
        open_current_toc_picker(bp)
    else
        micro.InfoBar():Error("bookshelf: unknown arguments, use > bookshelf or > bookshelf toc")
    end
end

-- micro hands a completer the buffer of the command bar.
local function complete_command(command_bar)
    return library.complete_command(command_bar:Line(0), command_bar:GetActiveCursor().X)
end

local function jump_to_anchor(bp, book, id)
    local path = book.directory .. "/anchors.tsv"
    local text = read_file(path)
    if text == nil then
        micro.InfoBar():Error("bookshelf: cannot read " .. path)
        return
    end
    local line_number = library.parse_anchors(text)[id]
    if line_number == nil then
        micro.InfoBar():Error("bookshelf: no anchor " .. id .. " in this book")
        return
    end
    record_jump(bp)
    show_line_at_top(bp, line_number)
end

-- xdg-open runs as a background job so micro never waits for it. Its
-- output, and that of the viewer it starts, goes to /dev/null: the job's
-- own pipes would stay open for as long as the viewer runs.
local function open_externally(target)
    local job
    local function report_failure()
        local state = job.ProcessState
        if state == nil or state:ExitCode() ~= 0 then
            micro.InfoBar():Error("bookshelf: xdg-open could not open " .. target)
        end
    end
    job = shell.JobSpawn("sh", {"-c", 'exec xdg-open "$1" >/dev/null 2>&1', "sh", target},
        nil, nil, report_failure)
    micro.InfoBar():Message("bookshelf: opening " .. target)
end

local function follow_link_under_cursor(bp, book)
    local cursor = bp.Cursor
    local line = bp.Buf:Line(cursor.Y)
    -- The cursor's X counts characters, the links module counts bytes.
    local before = micro_util.String(bp.Buf:Substr(buffer.Loc(0, cursor.Y), buffer.Loc(cursor.X, cursor.Y)))
    local target = links.target_at(line, #before + 1)
    if target == nil then
        return
    end
    -- Only a line that holds a link pays for reading the book up to it.
    local lines_before = micro_util.String(bp.Buf:Substr(buffer.Loc(0, 0), buffer.Loc(0, cursor.Y)))
    if links.inside_fence(lines_before) then
        return
    end
    local kind, value = links.classify(target)
    if kind == "anchor" then
        jump_to_anchor(bp, book, value)
    elseif kind == "file" then
        open_externally(links.resolve_file(book.directory, value))
    else
        open_externally(value)
    end
end

-- Enter in a book never edits it: it follows the link under the cursor,
-- and does nothing elsewhere.
function preInsertNewline(bp)
    local book = book_of_buffer(bp.Buf)
    if book == nil then
        return true
    end
    follow_link_under_cursor(bp, book)
    return false
end

-- The options are set for this buffer only, so the user's global
-- softwrap and wordwrap stay as they are. The filetype comes last:
-- setting it reloads every option that is not local to the buffer.
function onBufferOpen(buf)
    -- The help page keeps one paragraph per line, like every Markdown
    -- file of the project, which micro's help view cuts off unwrapped.
    if buf.Type.Kind == buffer.BTHelp and buf.Path == "bookshelf.md" then
        buf:SetOptionNative("softwrap", true)
        buf:SetOptionNative("wordwrap", true)
        return
    end
    if book_of_buffer(buf) == nil then
        return
    end
    buf:SetOptionNative("readonly", true)
    buf:SetOptionNative("softwrap", true)
    buf:SetOptionNative("wordwrap", true)
    -- micro runs every plugin's preInsertNewline, and autoclose moves the
    -- cursor between a pair like {} before its edits are refused. micro
    -- skips a plugin whose option is off for the buffer.
    buf:SetOptionNative("autoclose", false)
    buf:SetOptionNative("filetype", "bookshelf")
end

-- A book named on the command line is opened between preinit and init,
-- so the syntax has to be known before init.
function preinit()
    config.AddRuntimeFile("bookshelf", config.RTSyntax, "syntax/bookshelf.yaml")
end

function init()
    config.MakeCommand("bookshelf", run_command, complete_command)
    config.AddRuntimeFile("bookshelf", config.RTHelp, "help/bookshelf.md")
end
