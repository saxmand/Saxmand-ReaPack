-- @noindex
-- An articulation's colour: what the stored value can be, and what to draw with it.
--
-- The value in a map is whatever the reabank importer put there, which is either a hex
-- value or one of Reaticulate's names for a group of articulations -- "long", "legato",
-- "short-light". Both have to read, because maps already on disk carry both: the names
-- are what an imported bank was written with, and they mean the colour Reaticulate drew
-- that group in.
--
-- Picking a colour in the Creator stores a hex value. A name is therefore readable but
-- not writable, which is deliberate: the names are a record of what an import said, and
-- once a colour is chosen by hand it is that colour and not a group any more.

local export = {}

-- Reaticulate's default_colors, as its own source gives them. These are not a palette to
-- choose from -- the Creator offers a colour wheel -- they are what an imported map's
-- names have to turn into.
export.named = {
    ["default"]      = "#666666",
    ["short"]        = "#6c30c6",
    ["short-light"]  = "#9630c6",
    ["short-dark"]   = "#533bca",
    ["legato"]       = "#218561",
    ["legato-light"] = "#49ba91",
    ["legato-dark"]  = "#1c5e46",
    ["long"]         = "#305fc6",
    ["long-light"]   = "#4474e1",
    ["long-dark"]    = "#2c4b94",
    ["textured"]     = "#9909bd",
    ["fx"]           = "#883333",
}

-- Colours for groups that nobody has chosen one for.
--
-- A group is only a name, so its colour is worked out from that name: the same group
-- gets the same colour in every map and in every session, without anyone setting
-- anything. Picking one in the Creator overrides it -- see forGroup.
--
-- The name picks a hue, and the saturation and lightness are fixed. A list of a dozen
-- colours was the obvious thing and it was measured to be too small: nine group names
-- out of the maps on this machine landed on six colours between them, which is what
-- twelve buckets does to nine names. A hue gives three hundred and sixty of them, and
-- fixing the other two keeps them a family -- muted enough to sit under a name as a bar
-- rather than compete with it.
export.groupSaturation = 0.42
export.groupLightness = 0.45

-- Hue, saturation and lightness to 0xRRGGBB. The usual formula, written out.
local function fromHSL(hue, saturation, lightness)
    local c = (1 - math.abs(2 * lightness - 1)) * saturation
    local x = c * (1 - math.abs(((hue / 60) % 2) - 1))
    local m = lightness - c / 2
    local r, g, b
    if hue < 60 then r, g, b = c, x, 0
    elseif hue < 120 then r, g, b = x, c, 0
    elseif hue < 180 then r, g, b = 0, c, x
    elseif hue < 240 then r, g, b = 0, x, c
    elseif hue < 300 then r, g, b = x, 0, c
    else r, g, b = c, 0, x end
    local function byte(v) return math.floor((v + m) * 255 + 0.5) end
    return (byte(r) << 16) | (byte(g) << 8) | byte(b)
end

-- Which hue a name lands on.
--
-- FNV-1a, because a weighted sum of the bytes -- the obvious thing -- put "short" and
-- "pizz" together, and those two turn up in the same map more often than not.
--
-- Case and spacing are taken out first, so "Long Notes" and "long notes" are one group.
function export.derivedGroupColor(name)
    if type(name) ~= "string" then return nil end
    local plain = name:lower():gsub("%s+", "")
    if plain == "" then return nil end
    local hash = 2166136261
    for i = 1, #plain do
        hash = hash ~ plain:byte(i)
        -- the FNV prime, kept inside 32 bits
        hash = (hash * 16777619) & 0xFFFFFFFF
    end
    return fromHSL(hash % 360, export.groupSaturation, export.groupLightness)
end

-- A group's colour: the one chosen for it, or the one its name lands on.
--
-- stored is what the map holds for that group, if anything. A group with no name has no
-- colour at all -- there is no group to colour.
function export.forGroup(name, stored)
    if type(name) ~= "string" or name:match("%S") == nil then return nil end
    return export.rgb(stored) or export.derivedGroupColor(name)
end

-- The colour as 0xRRGGBB, or nothing when the value is not a colour at all.
--
-- Nothing rather than an error, and nothing rather than a fallback: a row with no colour
-- and a row whose colour cannot be read should both draw as they always did, and a
-- fallback would quietly paint rows a colour nobody chose.
function export.rgb(value)
    if type(value) == "number" then
        -- already a number: keep the low 24 bits, so a packed RGBA reads as its colour
        return math.floor(value) & 0xFFFFFF
    end
    if type(value) ~= "string" then return nil end
    local text = value:match("^%s*(.-)%s*$")
    if text == "" then return nil end

    local named = export.named[text:lower()]
    if named then text = named end

    local hex = text:match("^#(%x%x%x%x%x%x)$") or text:match("^(%x%x%x%x%x%x)$")
    if hex then return tonumber(hex, 16) end

    -- the three-digit form, which a hand-typed value can be
    local short = text:match("^#(%x%x%x)$") or text:match("^(%x%x%x)$")
    if short then
        local r, g, b = short:sub(1, 1), short:sub(2, 2), short:sub(3, 3)
        return tonumber(r .. r .. g .. g .. b .. b, 16)
    end
    return nil
end

-- The colour packed the way ReaImGui takes one, 0xRRGGBBAA, at the opacity given
-- (1 being solid). Nothing when there is no colour to pack.
function export.rgba(value, opacity)
    local rgb = export.rgb(value)
    if not rgb then return nil end
    local alpha = math.floor(math.max(0, math.min(1, opacity or 1)) * 255 + 0.5)
    return (rgb << 8) | alpha
end

-- #RRGGBB, which is the form the importer writes and the form a picked colour is stored
-- in, so a map holds one kind of value however its colours got there.
function export.toHex(rgb)
    if type(rgb) ~= "number" then return nil end
    return string.format("#%06X", math.floor(rgb) & 0xFFFFFF)
end

-- Whether a colour is light enough to need dark text on it.
--
-- Weighted for how bright the eye finds each channel rather than averaged: a saturated
-- green and a saturated blue of the same arithmetic mean are nothing alike to look at,
-- and the blue ones here -- long, short-dark -- would take black text on an average.
--
-- The weights and the threshold are Reaticulate's own (rtk.color.luma, Rec. 709, and
-- rtk.light_luma_threshold = 0.6), because the palette above is Reaticulate's: an
-- imported bank then puts the same colour of text on the same colour of row as the
-- program it came from did.
function export.isLight(value)
    local rgb = export.rgb(value)
    if not rgb then return false end
    local r = ((rgb >> 16) & 0xFF) / 255
    local g = ((rgb >> 8) & 0xFF) / 255
    local b = (rgb & 0xFF) / 255
    return (0.2126 * r + 0.7152 * g + 0.0722 * b) > 0.6
end

-- The text to write on a given background, black or white, whichever can be read. Rows
-- are filled with a colour the user chose and the name has to stay legible on it.
function export.textOn(value)
    return export.isLight(value) and 0x000000FF or 0xFFFFFFFF
end

-- Whether this is a value that draws as a colour.
function export.has(value)
    return export.rgb(value) ~= nil
end

return export
