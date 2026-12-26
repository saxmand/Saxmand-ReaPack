-- @noindex
-- Checks generated JSFX text for the shapes REAPER refuses to compile, before the file is
-- written. Pure Lua: there is no JSFX compiler to call at runtime, so this looks for the
-- specific things the generator has actually got wrong rather than trying to be one.
--
-- Three classes, all of them found in real scripts:
--   * an empty block -- "x ? ( );" -- from a list that turned out to hold nothing
--   * unbalanced parentheses, from a close emitted for a block that was never opened
--   * a string literal left open, from an unescaped quote in an articulation name
--   * a #name in a function's parameter list, which EEL2 allows only at global or
--     instance scope and refuses outright with "#string can only be in instance() or
--     globals()"
--
-- Verified against every installed script by comparing its verdict with ysfx, the engine
-- behind the JSFX Playground: the same answer on all but one.
--
-- The exception says what this is not. One old script had a comment and the code it
-- described emitted on the same line, so a "?" ended up inside the comment and left a
-- dangling ":" below it. Catching that needs a parser, not a scan, and the generator does
-- not produce it any more. A miss costs what we had before this existed; a false alarm on
-- a script that was fine would cost more, so the checks here are only the ones that
-- cannot misfire.

local export = {}

-- Walks one line and returns it with strings, character literals and comments removed,
-- plus whether a block comment is still open at the end of it. Everything else here works
-- on that stripped text, so a brace inside a name cannot be mistaken for code.
local function stripLine(line, inBlockComment)
    local out, i, n = {}, 1, #line
    local openString = false

    while i <= n do
        local c = line:sub(i, i)

        if inBlockComment then
            if c == "*" and line:sub(i + 1, i + 1) == "/" then
                inBlockComment = false
                i = i + 2
            else
                i = i + 1
            end

        elseif c == '"' then
            -- A string literal. A backslash escapes the next character, so \" stays inside.
            i = i + 1
            local closed = false
            while i <= n do
                local d = line:sub(i, i)
                if d == "\\" then
                    i = i + 2
                elseif d == '"' then
                    closed = true
                    i = i + 1
                    break
                else
                    i = i + 1
                end
            end
            if not closed then openString = true end

        elseif c == "'" then
            -- A character literal, such as '"' in the note-text parser.
            local close = line:find("'", i + 1, true)
            if close then i = close + 1 else openString = true i = n + 1 end

        elseif c == "/" and line:sub(i + 1, i + 1) == "/" then
            break                                   -- line comment: the rest is not code

        elseif c == "/" and line:sub(i + 1, i + 1) == "*" then
            inBlockComment = true
            i = i + 2

        else
            out[#out + 1] = c
            i = i + 1
        end
    end

    return table.concat(out), inBlockComment, openString
end

-- "()" is a call when a name comes immediately before it, and a block otherwise. Only a
-- block may not be empty.
local function isCallParen(code, openPos)
    local before = code:sub(1, openPos - 1):match("(%S)%s*$")
    return before ~= nil and before:match("[%w_%]]") ~= nil
end

-- Returns a list of { line = <number>, message = <string> }, empty when nothing is wrong.
function export.check(text)
    local problems = {}
    local depth, inBlockComment = 0, false
    local lineNo = 0

    -- Carried across lines: a block can open on one line and close on the next.
    local pendingOpen = nil          -- line number of an "(" with nothing after it yet
    local sawContent = false

    for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
        lineNo = lineNo + 1

        -- The header is not code. desc:, the stored json and the slider definitions all
        -- carry names verbatim, quotes and all.
        local isHeader = line:match("^desc:") or line:match("^//") or line:match("^slider%d+:")
            or line:match("^in_pin:") or line:match("^out_pin:") or line:match("^options:")
            or line:match("^filename:") or line:match("^import ")

        local code, stillInComment, openString
        if isHeader then
            code, stillInComment, openString = "", inBlockComment, false
        else
            code, stillInComment, openString = stripLine(line, inBlockComment)
        end
        inBlockComment = stillInComment

        if openString then
            problems[#problems + 1] = {
                line = lineNo,
                message = "a string literal is left open -- an unescaped quote in a name",
            }
        end

        -- A function's parameters. "#string can only be in instance() or globals()" is
        -- what REAPER answers a #name here with, and it refuses the whole file for it --
        -- so this is a compile error that no amount of careful generating downstream can
        -- recover from, and there is no JSFX engine here to meet it any earlier.
        --
        -- Only the parameter list. A #name in the body, or at global or instance scope,
        -- is ordinary EEL2 and is what every script the package writes is built on.
        local params = code:match("^%s*function%s+[%w_]+%s*%(([^)]*)%)")
        if params and params:find("#", 1, true) then
            problems[#problems + 1] = {
                line = lineNo,
                message = "a #name in a function's parameter list -- EEL2 allows a named"
                    .. " string only at global or instance scope; pass it by plain name",
            }
        end

        for pos = 1, #code do
            local c = code:sub(pos, pos)
            if c == "(" then
                depth = depth + 1
                if not isCallParen(code, pos) then
                    pendingOpen, sawContent = lineNo, false
                end
            elseif c == ")" then
                depth = depth - 1
                if depth < 0 then
                    problems[#problems + 1] = {
                        line = lineNo,
                        message = "a closing bracket with nothing open -- a block was closed twice",
                    }
                    depth = 0
                end
                if pendingOpen and not sawContent then
                    problems[#problems + 1] = {
                        line = pendingOpen,
                        message = "an empty block -- EEL2 will not compile \"( )\"",
                    }
                end
                pendingOpen = nil
            elseif c:match("%S") and c ~= ":" and c ~= "?" then
                sawContent = true
            end
        end
    end

    if depth > 0 then
        problems[#problems + 1] = {
            line = lineNo,
            message = depth .. " block(s) never closed",
        }
    end
    return problems
end

-- The problems as one readable block of text, or nil when there are none.
function export.describe(text, name)
    local problems = export.check(text)
    if #problems == 0 then return nil end
    local lines = { (name or "The script") .. " would not compile:" , "" }
    for i, p in ipairs(problems) do
        if i > 12 then
            lines[#lines + 1] = "  ... and " .. (#problems - 12) .. " more"
            break
        end
        lines[#lines + 1] = "  line " .. p.line .. ": " .. p.message
    end
    return table.concat(lines, "\n"), problems
end

return export
