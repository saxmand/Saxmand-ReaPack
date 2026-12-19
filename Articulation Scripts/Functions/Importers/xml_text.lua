-- @noindex
-- Reading XML, for the formats other programs save their articulations in.
--
-- This started inside cubase_map.lua, for Steinberg's preset XML, and moved here
-- when four more formats turned out to need the same thing: Studio One's .keyswitch,
-- Dorico's .doricolib and Logic's .plist are all XML, and each wanted the same tree and
-- the same questions asked of it.
--
-- It is deliberately small. It is not a conforming parser -- there is no namespace
-- handling, no DTD, no CDATA -- because none of the files it is pointed at use any of
-- that. What it does handle is what those files really contain: declarations, comments,
-- doctypes, self-closing tags, entities, attributes in either kind of quote, and ">"
-- inside an attribute value.
--
-- The one thing added when it moved: a node's text. Steinberg puts everything in
-- attributes, so the version in cubase_map.lua never collected the text between
-- tags. Dorico and Logic put nearly everything there -- <name>NISE Violas</name> -- so
-- the text is now kept.

local export = {}

local ENTITIES = {
    amp = "&", lt = "<", gt = ">", quot = '"', apos = "'",
}

function export.unescape(text)
    return (text:gsub("&(#?%w+);", function(name)
        if ENTITIES[name] then return ENTITIES[name] end
        local number = name:match("^#(%d+)$")
        if number then return utf8 and utf8.char(tonumber(number)) or string.char(tonumber(number) % 256) end
        local hex = name:match("^#[xX](%x+)$")
        if hex then return utf8 and utf8.char(tonumber(hex, 16)) or string.char(tonumber(hex, 16) % 256) end
        return "&" .. name .. ";"
    end))
end

-- Where the tag starting at `from` ends.
--
-- Not simply the next ">": an attribute may hold one, and a name is whatever somebody
-- typed into the program that saved the file. Quotes are followed so that a ">" inside
-- one is part of the value.
function export.endOfTag(text, from)
    local quote = nil
    local at = from
    while at <= #text do
        local char = text:sub(at, at)
        if quote then
            if char == quote then quote = nil end
        elseif char == '"' or char == "'" then
            quote = char
        elseif char == ">" then
            return at
        end
        at = at + 1
    end
    return nil
end

-- The document as a tree of { tag, attrs, children, text }.
function export.parse(text)
    local root = { tag = "#document", attrs = {}, children = {} }
    if type(text) ~= "string" then return root end
    local stack = { root }
    local at = 1

    -- The text between two tags belongs to whichever element is open at the time. It is
    -- gathered in pieces and joined at the end, so that a value split by an entity --
    -- "Bartok &amp; Kodaly" arrives as three pieces -- comes out whole.
    local pieces = setmetatable({}, { __index = function(t, k) local v = {} t[k] = v return v end })
    local function takeText(from, to)
        if to < from then return end
        local chunk = text:sub(from, to)
        if chunk:find("%S") then
            local node = stack[#stack]
            local into = pieces[node]
            into[#into + 1] = export.unescape(chunk)
        end
    end

    while true do
        local open = text:find("<", at, true)
        if not open then break end
        takeText(at, open - 1)
        local close = export.endOfTag(text, open + 1)
        if not close then break end
        local inner = text:sub(open + 1, close - 1)
        at = close + 1

        local first = inner:sub(1, 1)
        if first == "?" then
            -- the <?xml ...?> declaration
        elseif first == "!" then
            -- a comment or a doctype. A comment ends at "-->" rather than at the first
            -- ">", so it is skipped whole or the rest of it reads as markup.
            if inner:sub(1, 3) == "!--" and not inner:find("%-%-$") then
                local commentEnd = text:find("-->", open, true)
                at = commentEnd and (commentEnd + 3) or (#text + 1)
            end
        elseif first == "/" then
            if #stack > 1 then table.remove(stack) end
        else
            local selfClosing = inner:sub(-1) == "/"
            if selfClosing then inner = inner:sub(1, -2) end
            local tag = inner:match("^([%w_:%-%.]+)")
            if tag then
                local node = { tag = tag, attrs = {}, children = {} }
                for key, value in inner:gmatch('([%w_:%-%.]+)%s*=%s*"([^"]*)"') do
                    node.attrs[key] = export.unescape(value)
                end
                for key, value in inner:gmatch("([%w_:%-%.]+)%s*=%s*'([^']*)'") do
                    if node.attrs[key] == nil then node.attrs[key] = export.unescape(value) end
                end
                local parent = stack[#stack]
                parent.children[#parent.children + 1] = node
                if not selfClosing then stack[#stack + 1] = node end
            end
        end
    end

    -- Join each node's text now that nothing more will be added to it.
    local function settle(node)
        local into = rawget(pieces, node)
        node.text = into and table.concat(into) or nil
        for _, child in ipairs(node.children) do settle(child) end
    end
    settle(root)

    return root
end

--------------------------------------------------------------------------------
-- Asking the tree things
--------------------------------------------------------------------------------

-- The children of `node` that are `tag`, and whose attributes match `want`.
function export.childrenOf(node, tag, want)
    local found = {}
    for _, child in ipairs(node and node.children or {}) do
        if child.tag == tag then
            local matches = true
            for key, value in pairs(want or {}) do
                if child.attrs[key] ~= value then matches = false break end
            end
            if matches then found[#found + 1] = child end
        end
    end
    return found
end

function export.childOf(node, tag, want)
    return export.childrenOf(node, tag, want)[1]
end

-- Everything of a tag anywhere below here. Used where the nesting is deeper than it is
-- worth naming -- the output events of a Cubase slot sit inside a member inside a list.
function export.descendantsOf(node, tag, want)
    local found = {}
    local function walk(current)
        for _, child in ipairs(current.children or {}) do
            if child.tag == tag then
                local matches = true
                for key, value in pairs(want or {}) do
                    if child.attrs[key] ~= value then matches = false break end
                end
                if matches then found[#found + 1] = child end
            end
            walk(child)
        end
    end
    walk(node or { children = {} })
    return found
end

-- The text of the first child called `tag`. Dorico and Logic keep nearly every value
-- this way, so this is the one asked most often.
function export.textIn(node, tag, fallback)
    local child = export.childOf(node, tag)
    if not child or child.text == nil then return fallback end
    return child.text
end

function export.numberIn(node, tag, fallback)
    return tonumber(export.textIn(node, tag)) or fallback
end

return export
