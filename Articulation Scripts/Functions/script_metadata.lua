-- @noindex
-- Changing a script's Creator, Vendor, Product, Patch and Info, in place.
--
-- These five are the only things about a script that the generated code does not depend
-- on: export.lua never reads them, and the desc: line at the top is built from the map's
-- name alone. They live in the //json: line and nowhere else.
--
-- That is what makes this safe to do by rewriting that one line rather than by generating
-- the script again. Regenerating a script written by an older Creator would rewrite its
-- whole body with today's generator, which is a far larger thing to do to fifty files
-- than changing the name of their vendor.

local export = {}

-- The fields this will change. Anything else in instrumentSettings is left alone, which
-- matters: the rest of it is settings the generated code DOES depend on.
export.fields = { "Creator", "Vendor", "Product", "Patch", "Info" }

export.isField = {}
for _, name in ipairs(export.fields) do export.isField[name] = true end

-- The //json: line of a script's text, and where it sits.
--
-- Answers the json itself, without the prefix, and the line's first and last character.
-- The line is always the first of the file in everything written by this system, but it
-- is searched for rather than assumed: six of the scripts on this machine have no json
-- line at all, and a file that is not one of ours should be refused, not rewritten.
function export.jsonLineOf(text)
    if type(text) ~= "string" then return nil end
    local from, to = text:find("^//json:[^\n]*")
    if not from then
        from, to = text:find("\n//json:[^\n]*")
        if not from then return nil end
        from = from + 1
    end
    local line = text:sub(from, to)
    return line:gsub("^//json:", ""), from, to
end

-- A new script text with these fields changed.
--
-- `changes` is field -> value, where a value of "" removes the field: a vendor set to
-- nothing is a vendor nobody filled in, which is how the Creator stores one too.
--
-- Answers the new text, or nothing and why.
function export.withFields(text, changes, decode, encode)
    local jsonText, from, to = export.jsonLineOf(text)
    if not jsonText then
        return nil, "This file has no articulation data in it."
    end

    local ok, parsed = pcall(decode, jsonText)
    if not ok or type(parsed) ~= "table" then
        return nil, "The articulation data in this file could not be read."
    end

    parsed.instrumentSettings = parsed.instrumentSettings or {}
    local touched = false
    for _, name in ipairs(export.fields) do
        local value = changes[name]
        if value ~= nil then
            local wanted = (value ~= "") and value or nil
            if parsed.instrumentSettings[name] ~= wanted then
                parsed.instrumentSettings[name] = wanted
                touched = true
            end
        end
    end
    if not touched then return text, nil, false end

    local rebuilt = encode(parsed)
    if type(rebuilt) ~= "string" or rebuilt == "" then
        return nil, "The articulation data could not be written back."
    end
    -- A newline inside the line would split it in two and lose everything after it.
    if rebuilt:find("\n", 1, true) then
        return nil, "The articulation data came back with a line break in it."
    end

    return text:sub(1, from - 1) .. "//json:" .. rebuilt .. text:sub(to + 1), nil, true
end

-- What the five fields currently hold, across several scripts at once.
--
-- Answers three things, which is what lets the browser show one box for fifty scripts and
-- still say the truth about them:
--
--   values   field -> the value, where every one of them says the same thing
--   mixed    field -> true, where they do not all say the same thing
--   missing  field -> true, where at least one of them says nothing at all
--
-- missing is the one that matters for sharing: a field some of them have and some do not
-- is not merely inconsistent, it is the reason the ones without it cannot be uploaded.
function export.common(scripts)
    local values, mixed, missing = {}, {}, {}
    for _, name in ipairs(export.fields) do
        local seen, first = false, nil
        for _, script in ipairs(scripts or {}) do
            local settings = script.instrumentSettings or {}
            local value = settings[name] or ""
            if value:match("^%s*$") then missing[name] = true end
            if not seen then
                first, seen = value, true
            elseif value ~= first then
                mixed[name] = true
            end
        end
        values[name] = mixed[name] and "" or (first or "")
    end
    return values, mixed, missing
end

-- What to show in a field's box for the scripts selected, and whether to say it in orange.
--
-- Orange means "this is why something cannot be shared", so it is used where a field is
-- missing from a script that needs it -- not merely where the scripts differ. Two scripts
-- with different vendors are both fine; two where one has no vendor are not.
function export.fieldSummary(name, values, mixed, missing, required)
    local isMixed = mixed[name] == true
    local isMissing = missing[name] == true
    if not isMixed then
        -- They all say the same thing, which may be nothing at all.
        if isMissing and required then
            return "", "Missing", true
        end
        return values[name] or "", nil, false
    end
    if isMissing then
        return "", "Multiple, some missing", required == true
    end
    return "", "Multiple", false
end

--------------------------------------------------------------------------------
-- Sharing a script to the database
--------------------------------------------------------------------------------

-- What a script must say about itself before it can be shared. The Creator asks for the
-- same three before it will share one, and for the same reason: a script in a library
-- nobody can attribute or find is a script nobody will use.
export.requiredToShare = { "Creator", "Vendor", "Product" }

-- Why this script cannot be shared, or nothing if it can.
function export.whyNotShareable(script)
    local settings = (script or {}).instrumentSettings or {}
    local missing = {}
    for _, name in ipairs(export.requiredToShare) do
        local value = settings[name]
        if type(value) ~= "string" or value:match("^%s*$") then
            missing[#missing + 1] = name
        end
    end
    if #missing == 0 then return nil end
    return table.concat(missing, ", ")
end

-- Splits a list of scripts into the ones that can be shared and the ones that cannot,
-- each of the latter with what it is missing.
function export.shareable(scripts)
    local ready, notReady = {}, {}
    for _, script in ipairs(scripts or {}) do
        local why = export.whyNotShareable(script)
        if why then
            notReady[#notReady + 1] = { script = script, missing = why }
        else
            ready[#ready + 1] = script
        end
    end
    return ready, notReady
end

-- The text to send for one script, built from its own json rather than from whatever the
-- Creator happens to be holding.
--
-- fromLibrary is what marks a record in the database as one; the rest is the script as it
-- is on disk. Its genTime is kept as it is: it says when the script was generated, which
-- is what tells one version of a script from another, and the moment it was uploaded is
-- not that.
function export.sharePayload(jsonText, decode, encode)
    local ok, parsed = pcall(decode, jsonText)
    if not ok or type(parsed) ~= "table" then
        return nil, "The articulation data in this file could not be read."
    end
    parsed.fromLibrary = true
    local encoded = encode(parsed)
    if type(encoded) ~= "string" or encoded == "" then
        return nil, "The articulation data could not be written out."
    end
    return "//json:" .. encoded
end

return export
