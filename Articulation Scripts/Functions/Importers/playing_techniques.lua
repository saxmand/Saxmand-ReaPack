-- @noindex
-- Steinberg's names for playing techniques.
--
-- Both Cubase and Dorico name a technique "pt.conSordino", because they are the same
-- company's programs and share one vocabulary. Taking off the prefix and splitting the
-- humps gives "con sordino", which the icon guesser already knows what to do with -- so
-- the whole vocabulary comes across without a table mapping each one by hand, and a
-- technique nobody has seen before still gets a sensible answer or none at all.
--
-- This sat in cubase_map.lua until the Dorico reader wanted it too, which made the
-- Dorico reader require the Cubase one. That reads backwards: Dorico is not a kind of
-- Cubase. The vocabulary belongs to neither of them, so it lives here and both ask.

local export = {}

-- "pt.conSordino" -> "con sordino". Answers nothing for anything that is not one of
-- these ids, so a caller can offer it any string and use whatever comes back.
function export.words(techniqueID)
    if type(techniqueID) ~= "string" then return nil end
    local bare = techniqueID:match("^pt%.(.+)$") or techniqueID:match("^pta%.(.+)$")
    if not bare then return nil end
    -- "conSordino" -> "con Sordino", then lower case
    bare = bare:gsub("(%l)(%u)", "%1 %2"):gsub("%.", " "):lower()
    if bare:match("%S") == nil then return nil end
    return bare
end

return export
