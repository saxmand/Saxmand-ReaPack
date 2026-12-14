-- @noindex
-- One description of every column, in one place.
--
-- A column used to be declared in a dozen places that had to agree: the order it appears
-- in, the heading it shows, how wide it is (twice), whether lanes apply to it, how its
-- cell is edited, what auditioning it sends, what the generator emits for it, how it is
-- stored and how it is imported. Adding one meant finding all of them, and the names
-- drifted apart -- Delay heads a column called N.Delay, FilterCount one called F.N.Count.
--
-- Everything that can be derived from a description is derived from here instead.
--
-- Fields:
--   key      the name used in the data, e.g. "FilterVelocity"
--   family   for numbered columns: Note1, Note2, CC11 -- matched by pattern
--   label    what the heading shows; defaults to the key
--   long     what it is, for tooltips and menus
--   group    which band of the table it belongs to, and how it is ordered
--   order    position within the whole table
--   width    how wide the column is (see widthOf)
--   lanes    whether a lane row can carry its own value for this column
--   always   present whether or not the mapping says so (only Title)

local export = {}

export.groups = {
    identity = { order = 100, label = "Articulation" },
    switch   = { order = 200, label = "Note"   },
    control  = { order = 300, label = "CC"     },
    note     = { order = 400, label = "Played note" },
    filter   = { order = 500, label = "Filter" },
    extra    = { order = 600, label = "Extra"  },
}

-- width:
--   { sample = "..." }    as wide as that text measures, which is how every column that
--                         is not Title or Group has always been sized
--   { extra = n }         plus n, scaled by the font size
--   { sameAs = "Key" }    exactly another column's width
--   { setting = "name" }  from an app setting, scaled
--   { scale = n }         n, scaled
export.list = {
    { key = "Group",  group = "identity", order = 110, width = { setting = "tableSizeGroup" },
      pinned = true, long = "Group the articulation belongs to" },
    { key = "Title",  group = "identity", order = 120, width = { setting = "tableSizeTitle" },
      always = true, pinned = true, long = "Name of the articulation" },
    { key = "Layer",  group = "identity", order = 130, width = { sample = "Layer  X" },
      long = "Which layer the articulation belongs to" },
    { key = "Notation", group = "identity", order = 140, width = { sample = "Notation     X" },
      long = "Notation text this articulation answers to" ,
      editor = { kind = "exactFromTable", width = "set", options = "notation" } },

    { family = "Note", pattern = "^Note(%d+)$", label = "Note", group = "switch", order = 210,
      width = { sample = "Note (M)      X" }, lanes = true, long = "Keyswitch note to send" ,
      editor = { kind = "notes", width = "set" } },
    -- The heading carries the number for a CC, because which CC it is matters at a
    -- glance; a Note column's number is only which keyswitch slot it is, so the heading
    -- is just "Note" and the number lives in the row.
    { family = "CC", pattern = "^CC(%d+)$", group = "control", order = 310,
      labelFromKey = true, width = { sample = "CC127 X" }, lanes = true,
      long = "CC value to send" ,
      editor = { kind = "increment", width = "set", min = 0, max = 127, evenDivided = true } },

    { key = "Program",   group = "note", order = 405, width = { sample = "Program  X" },
      lanes = true, long = "Program change to send" ,
      editor = { kind = "increment", width = "set", min = 0, max = 127, default = "" } },
    { key = "Velocity",  group = "note", order = 410, width = { sameAs = "FilterVelocity" },
      lanes = true, long = "Velocity to play the note at" ,
      editor = { kind = "velocity", width = "arg", min = 0, max = 127 } },
    { key = "Channel",   group = "note", order = 415, width = { sample = "Channel X" },
      lanes = true, long = "MIDI channel to send on" ,
      editor = { kind = "increment", width = "set", min = 1, max = 16, default = 1 } },
    { key = "Delay",     label = "N.Delay", group = "note", order = 420,
      width = { sample = "N.Delay  X" }, lanes = true,
      long = "Negative delay: how far ahead of the beat to trigger" ,
      editor = { kind = "increment", width = "set", min = 0, max = 4000, sameOnly = true } },
    { key = "Pitch",     group = "note", order = 425, width = { sameAs = "FilterVelocity" },
      lanes = true, long = "Force the note to a pitch" ,
      editor = { kind = "pitchRange", width = "arg", min = 0, max = 127 } },
    { key = "Transpose", group = "note", order = 430, width = { sample = "Traspose   X" },
      lanes = true, long = "Transpose the note" ,
      editor = { kind = "increment", width = "set", min = -127, max = 127, default = 0 } },
    { key = "Interval",  group = "note", order = 435, width = { sample = "Interval   X" },
      lanes = true, long = "Add a second note at this interval" ,
      editor = { kind = "increment", width = "set", min = -127, max = 127 } },

    { key = "Position",       group = "filter", order = 505, width = { sample = "Position   X" },
      lanes = true, long = "Where in a phrase the note falls" ,
      editor = { kind = "exact", width = "set", options = "legato" } },
    { key = "FilterChannel",  label = "F.Channel",  group = "filter", order = 510,
      width = { sample = "F.Channel  X" }, lanes = true, long = "Only on this incoming channel" ,
      editor = { kind = "velocity", width = "arg", min = 1, max = 16 } },
    { key = "FilterPitch",    label = "F.Pitch",    group = "filter", order = 515,
      width = { sameAs = "FilterVelocity" }, lanes = true, long = "Only within this pitch range" ,
      editor = { kind = "pitchRange", width = "arg", min = 0, max = 127 } },
    { key = "FilterVelocity", label = "F.Velocity", group = "filter", order = 520,
      width = { sample = "F.Velocity  X", extra = 10 }, lanes = true,
      long = "Only within this velocity range" ,
      editor = { kind = "velocity", width = "arg", min = 0, max = 127 } },
    { key = "FilterSpeed",    label = "F.Speed",    group = "filter", order = 525,
      width = { sample = "F.Speed  X" }, lanes = true,
      long = "Only when notes are this far apart" ,
      editor = { kind = "velocity", width = "arg", min = 0, max = 4000, plain = true } },
    { key = "FilterInterval", label = "F.Interval", group = "filter", order = 530,
      width = { sample = "F.Interval  X" }, lanes = true, long = "Only at this interval" ,
      editor = { kind = "velocity", width = "arg", min = 0, max = 127, plain = true } },
    { key = "FilterCount",    label = "F.N.Count",  group = "filter", order = 535,
      width = { sample = "F.Note Count  X" }, lanes = true,
      long = "Only on this many notes into the phrase" ,
      editor = { kind = "velocity", width = "arg", min = 0, max = 100, plain = true } },

    { key = "KT", group = "extra", order = 610, width = { sample = "KT X" },
      long = "Keyboard trigger position" ,
      editor = { kind = "keyboardTrigger", width = "set" } },
    { key = "SD", group = "extra", order = 620, width = { sample = "SD X" },
      long = "Stream Deck position" ,
      editor = { kind = "uniqueNumber", width = "set" } },
    { key = "LiveArticulation", label = "Live", group = "extra", order = 630,
      width = { sample = "Live X" }, long = "Triggered from a surface, not attached to notes" ,
      editor = { kind = "exact", width = "set", options = "live" } },
    { key = "UIText", group = "extra", order = 640, width = { sample = "UIText  X" },
      lanes = true, long = "Text shown on the script's own display" ,
      editor = { kind = "increment", width = "set", text = true, default = "position" } },
}

-- Columns that are part of the table but never part of a mapping.
export.furniture = {
    Play  = { width = { scale = 20 } },
    Color = { width = { scale = 20 } },
}

export.fallbackWidth = { scale = 90 }

--------------------------------------------------------------------------------

local byKey, families = {}, {}
for _, entry in ipairs(export.list) do
    if entry.family then
        families[#families + 1] = entry
    else
        byKey[entry.key] = entry
    end
end

-- The entry describing a column, and for a numbered one the number itself.
function export.find(columnName)
    if type(columnName) ~= "string" then return nil end
    local entry = byKey[columnName]
    if entry then return entry end
    for _, f in ipairs(families) do
        local n = columnName:match(f.pattern)
        if n then return f, tonumber(n) end
    end
    return nil
end

function export.numberIn(columnName, family)
    local entry, n = export.find(columnName)
    if entry and entry.family == family then return n end
    return false
end

-- The heading. A numbered column shows the family's name, so Note1 and Note7 both read
-- "Note", unless the family says the number belongs in the heading.
function export.label(columnName)
    local entry = export.find(columnName)
    if not entry then return columnName end
    if entry.family then
        if entry.labelFromKey then return columnName end
        return entry.label or entry.family
    end
    return entry.label or entry.key
end

-- How many columns stay put when the table is scrolled sideways, counting the play column
-- on the left that is not a mapping at all.
--
-- Only the leading pinned ones count: a column cannot be frozen unless everything to its
-- left is too. Which is the whole point here -- with a Group column present it comes
-- first, and freezing a fixed two columns froze the play column and Group while letting
-- the name of the articulation scroll out of sight.
function export.frozenColumnCount(columns)
    local frozen = 1
    for _, name in ipairs(columns or {}) do
        local entry = export.find(name)
        if not (entry and entry.pinned) then break end
        frozen = frozen + 1
    end
    return frozen
end

-- The app setting a column's width is stored in, when it has one. Those are the columns
-- worth letting people drag: every other column is sized to fit what goes in it, so a
-- width dragged onto one would have nowhere to live and nothing to read it back.
function export.widthSetting(columnName)
    local entry = export.find(columnName)
    local width = entry and entry.width
    return width and width.setting or nil
end

-- Whether the column can be taken out of the table. A column marked always is part of
-- every map and has no remove button; a name the registry does not know keeps one, which
-- is what it had before this was asked here.
function export.removable(columnName)
    local entry = export.find(columnName)
    return not (entry and entry.always == true)
end

function export.usesLanes(columnName)
    local entry = export.find(columnName)
    return entry ~= nil and entry.lanes == true
end

-- The order the table puts its columns in: by the entry's order, with numbered columns
-- sorted among themselves by number.
function export.order(mapping)
    local columns = {}
    for name, used in pairs(mapping or {}) do
        if used then
            local entry, number = export.find(name)
            if entry then
                columns[#columns + 1] = { name = name, order = entry.order, number = number or 0 }
            end
        end
    end
    for _, entry in ipairs(export.list) do
        if entry.always and not (mapping or {})[entry.key] then
            columns[#columns + 1] = { name = entry.key, order = entry.order, number = 0 }
        end
    end
    table.sort(columns, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        if a.number ~= b.number then return a.number < b.number end
        return a.name < b.name
    end)

    local ordered = {}
    for _, c in ipairs(columns) do ordered[#ordered + 1] = c.name end
    return ordered
end

-- How wide a column is. measure(text) gives the width of that text; scale(n) applies the
-- font size. Both come from the caller, so this file needs no ImGui context of its own.
function export.widthOf(columnName, measure, scale, settings)
    local entry = export.find(columnName)
    local width = entry and entry.width
    if not width then
        width = export.furniture[columnName] and export.furniture[columnName].width
    end
    if not width then width = export.fallbackWidth end

    if width.sameAs then
        local other = export.widthOf(width.sameAs, measure, scale, settings)
        return other
    end
    local size = 0
    if width.sample then size = measure(width.sample) end
    if width.setting then size = scale((settings or {})[width.setting] or 0) end
    if width.scale then size = scale(width.scale) end
    if width.extra then size = size + scale(width.extra) end
    return size
end

return export
