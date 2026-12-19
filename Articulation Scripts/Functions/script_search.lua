-- @noindex
-- Searching the script browser.
--
-- The convention is the one Google, GitHub and Gmail all use, because it is the one
-- people already know:
--
--   strings spitfire     every term must match, in any order
--   -legato              a term with a minus in front must NOT match
--   "con sord"           quotes make one term of several words
--
-- Commas still separate terms as well as spaces, because that is what this browser used
-- before and a saved search should not stop working.
--
-- A term matches a field two ways, and nothing else:
--
--   1. it appears in it                      "stud" in "Cinematic Studio Strings"
--   2. it is the initials of its words       "css" for "Cinematic Studio Strings"
--
-- There was a third -- the term's letters appearing in order inside one word, which is
-- what a file picker does -- and it was measured against the 196 scripts on this machine
-- and taken out again. Across twelve realistic searches it added six matches to 134: one
-- worth having ("CineStrings" for "css") and five that were wrong, among them "horn"
-- finding BBC Harp and BBC Piccolo. A search that answers a question nobody asked is
-- worse than one that answers fewer, so the rule is gone.
--
-- What makes this fuzzy is the part that was actually asked for: the terms match in any
-- order, against any field, and none of them has to be the whole of anything.

local export = {}

local function lower(text)
    return type(text) == "string" and text:lower() or ""
end

-- The query, as a list of terms. Each is { text = "...", exclude = true/false }.
--
-- A minus only excludes at the start of a term, so a name holding one -- "Hi-Hat",
-- "con-sord" -- is searched for as it is written.
function export.parse(query)
    local terms = {}
    if type(query) ~= "string" then return terms end

    local at = 1
    while at <= #query do
        -- Where this pass started, so the loop can be sure of moving on.
        --
        -- This reads the box on every frame of a window, so a query it cannot make
        -- progress through would not be a wrong answer, it would be REAPER stopping
        -- responding. Every branch below does advance, and the check at the bottom is
        -- there so that a later change to one of them cannot take that away quietly.
        local startedAt = at
        local char = query:sub(at, at)
        if char:match("[%s,]") then
            at = at + 1
        else
            local exclude = false
            if char == "-" and at < #query and not query:sub(at + 1, at + 1):match("[%s,]") then
                exclude = true
                at = at + 1
            end
            local text
            if query:sub(at, at) == '"' then
                local closing = query:find('"', at + 1, true)
                if closing then
                    text = query:sub(at + 1, closing - 1)
                    at = closing + 1
                else
                    -- an unclosed quote takes the rest, so the search works while it is
                    -- still being typed
                    text = query:sub(at + 1)
                    at = #query + 1
                end
            else
                local stop = query:find("[%s,]", at) or (#query + 1)
                text = query:sub(at, stop - 1)
                at = stop
            end
            text = lower(text):match("^%s*(.-)%s*$")
            -- A minus with nothing after it is somebody part way through typing, not a
            -- term to search for -- and searching for "-" would match every hyphenated
            -- name there is.
            if text ~= "" and text ~= "-" then
                terms[#terms + 1] = { text = text, exclude = exclude }
            end
        end
        if at <= startedAt then at = startedAt + 1 end
    end
    return terms
end

-- Whether `term` is the initials of the words of `field`: "css" for "Cinematic Studio
-- Strings". The initials have to be consecutive, so "cs" matches that too but "cg" does
-- not.
local function initialsMatch(term, field)
    local initials = {}
    for word in field:gmatch("[%w]+") do
        initials[#initials + 1] = word:sub(1, 1)
    end
    if #initials < #term then return false end
    local joined = table.concat(initials)
    return joined:find(term, 1, true) ~= nil
end

-- Whether one term matches one field.
function export.termMatchesField(term, field)
    field = lower(field)
    if term == "" then return true end
    if field == "" then return false end
    if field:find(term, 1, true) then return true end
    if initialsMatch(term, field) then return true end
    return false
end

-- Whether one term matches any of the fields.
local function termMatches(term, fields)
    for _, field in ipairs(fields) do
        if export.termMatchesField(term, field) then return true end
    end
    return false
end

-- Whether a record matches the query. `fields` is what there is to search: the name and
-- whatever the browser shows in its columns.
--
-- Every term that is not excluded has to match something, and no excluded term may match
-- anything. A query of nothing matches everything, which is what an empty search box
-- should do.
function export.matches(terms, fields)
    for _, term in ipairs(terms or {}) do
        local found = termMatches(term.text, fields)
        if term.exclude then
            if found then return false end
        elseif not found then
            return false
        end
    end
    return true
end

-- The same, given the query as typed. For a single record; the browser parses once and
-- calls matches for each.
function export.search(query, fields)
    return export.matches(export.parse(query), fields)
end

return export
