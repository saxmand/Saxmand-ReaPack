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
--   state    what the generated script has to declare for this column (see below)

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
--   { longest = n }       at least as wide as the widest value the column holds, plus
--                         n for whatever is drawn beside the field, and never narrower
--                         than sample. The values are handed to widthOf, because this
--                         file knows what a column is and not what is in it, and so is
--                         the padding a field puts around its text.
export.list = {
    { key = "Group",  group = "identity", order = 110, width = { setting = "tableSizeGroup" },
      pinned = true,
      button = { panel = "extras", at = 10, name = "Group", key = "G", ctrl = true,
        tip = "Add a Group name to the front of the articulations.\nCan also be used to group articulations types across a script, like; long, shorts ect." },
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Same" },
    },
    { key = "Title",  group = "identity", order = 120, width = { setting = "tableSizeTitle" },
      always = true, pinned = true, long = "Name of the articulation",
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Same" },
    },
    { key = "Layer",  group = "identity", order = 130,
      width = { sample = "Layer  X", longest = 20 },
      button = { panel = "extras", at = 20, name = "Layer", key = "L", ctrl = true,
        tip = "Add Layers to triggers, to have multilayered articulations.\nMultiple layers will be triggered based on articulation name." },
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Same" },
    },
    { key = "Notation", group = "identity", order = 140, width = { sample = "Notation     X" },
      button = { panel = "extras", at = 80, name = "Notation", key = "O", ctrl = true,
        tip = "Use notation articulations for triggering" },
      editor = { kind = "exactFromTable", width = "set", options = "notation" },
      selection = { kind = "dropDown", label = "Notation", options = "notation" },
    },

    { family = "Note", pattern = "^Note(%d+)$", label = "Note", group = "switch", order = 210,
      width = { sample = "Note (M)      X" }, lanes = true,
      button = { panel = "mappings", at = 10, name = "Note", key = "N", ctrl = true, buttonType = "multi",
        tip = "Add a note keyswitch to the articulation.\nIf no velocity is specified, 127 will be used" },
      editor = { kind = "notes", width = "set" },
      selection = { kind = "options",  modifiers = { "Same", "Increment", "Chromatic", "White Keys", "Black Keys" }, default = "Same" },
      spacer = false,
      heldToggle = true,
    },
    -- The heading carries the number for a CC, because which CC it is matters at a
    -- glance; a Note column's number is only which keyswitch slot it is, so the heading
    -- is just "Note" and the number lives in the row.
    { family = "CC", pattern = "^CC(%d+)$", group = "control", order = 310,
      labelFromKey = true, width = { sample = "CC127 X" }, lanes = true,
      button = { panel = "mappings", at = 20, name = "Controller", key = "C", ctrl = true, buttonType = "popup",
        tip = "Add a CC switch to the articulation." },
      editor = { kind = "increment", width = "set", min = 0, max = 127, evenDivided = true,
        default = 0 },
      selection = { kind = "options",  modifiers = { "Same", "Increment", "Even Divided" }, default = "Same" },
    },

    { key = "Program",   group = "note", order = 405, width = { sample = "Program  X" },
      lanes = true,
      button = { panel = "mappings", at = 30, name = "Program", key = "H", ctrl = true,
        tip = "Send out a program change." },
      editor = { kind = "increment", width = "set", min = 0, max = 127, default = "" },
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Increment" },
    },
    { key = "Velocity",  group = "note", order = 410, width = { sameAs = "FilterVelocity" },
      lanes = true,
      button = { panel = "mappings", at = 40, name = "Velocity", key = "V", ctrl = true,
        tip = "Make note a specific velocity.\nCan also be used to just limit the velocity range." },
      editor = { kind = "velocity", width = "arg", min = 0, max = 127 },
      state = { { phase = "afterChannelOutput", at = 30, lines = {
          { "velNumber1 = -1;" },
          { "velNumber2 = -1;", after = 1 },
      } } },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" }, default = "Fixed" },
      spacer = false,
    },
    { key = "Channel",   group = "note", order = 415, width = { sample = "Channel X" },
      lanes = true,
      button = { panel = "mappings", at = 50, name = "Channel", key = "X", ctrl = true,
        tip = "Send articulation and note to sepecific channel." },
      editor = { kind = "increment", width = "set", min = 1, max = 16, default = 1 },
      state = {
          { phase = "afterNoteArrays", at = 10, lines = {
              { "channelNumber = 0;" },
              { "lastChannel = -1;" },
              { buffer = "ccTrackingMsg3" },
          } },
          { phase = "clear", at = 10, lines = { { "ccTrackingMsg3[i] = -1;" } } },
      },
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Increment" },
    },
    { key = "Delay",     label = "N.Delay", group = "note", order = 420,
      width = { sample = "N.Delay  X" }, lanes = true,
      button = { panel = "mappings", at = 70, name = "Negative Delay", key = "D", ctrl = true,
        tip = "Delay articulation and note in miliseconds.\nUsually used together with a negative track delay." },
      editor = { kind = "increment", width = "set", min = 0, max = 4000, sameOnly = true },
      selection = { kind = "options",  modifiers = { "Same" }, default = "Same" },
    },
    { key = "Pitch",     group = "note", order = 425, width = { sameAs = "FilterVelocity" },
      lanes = true,
      button = { panel = "mappings", at = 60, name = "Pitch", key = "P", ctrl = true,
        tip = "Make note a specific pitch or pitch range.\nThis is great for remapping notes to a percussion instrument." },
      editor = { kind = "pitchRange", width = "arg", min = 0, max = 127 },
      state = { { phase = "afterChannelOutput", at = 20, lines = {
          { "forcePitch1 = -1;" },
          { "forcePitch2 = -1;", after = 1 },
      } } },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" }, default = "Fixed" },
      spacer = false,
    },
    { key = "Transpose", group = "note", order = 430, width = { sample = "Traspose   X" },
      lanes = true,
      button = { panel = "extras", at = 30, name = "Transpose", key = "T", ctrl = true,
        tip = "Transpose notes when articulation is selected." },
      editor = { kind = "increment", width = "set", min = -127, max = 127, default = 0 },
      state = { { phase = "afterChannelOutput", at = 10, lines = {
          { "transpose = 0;", after = 1 },
      } } },
      selection = { kind = "options",  modifiers = { "Same", "Increment" } },
    },
    { key = "Interval",  group = "note", order = 435, width = { sample = "Interval   X" },
      lanes = true,
      button = { panel = "extras", at = 40, name = "Interval Trigger", key = "I", ctrl = true,
        tip = "Add trill note to articulations." },
      editor = { kind = "increment", width = "set", min = -127, max = 127 },
      state = {
          { phase = "afterMsgChangeArrays", at = 20, lines = {
              { buffer = "noteTrackingInterval" },
              { "addInterval = 0;" },
          } },
          { phase = "clear", at = 30, lines = { { "noteTrackingInterval[i] = 0;" } } },
      },
      selection = { kind = "options",  modifiers = { "Same", "Increment" } },
    },

    { key = "Position",       group = "filter", order = 505, width = { sample = "Position   X" },
      lanes = true,
      button = { panel = "filters", at = 10, name = "Position (Legato)", key = "P", ctrl = true, shift = true,
        tip = "Filter articulation based on position in legato phrase." },
      editor = { kind = "exact", width = "set", options = "legato" },
      state = {
          { phase = "afterChannelOutput", at = 40, lines = {
              { "currentPositionNote = -1;" },
              { "previousPositionNote = -1;" },
              { "repeatedNote = 0;" },
              { "noteOnTime = 0;" },
              { "noteOffTime = 0;" },
              -- Only tracked when a pedal can take part in deciding what a repeat is.
              { "sustainPedal = 0;", when = function(settings)
                  return settings.enableSustainPedalOnRepeatedNotes
                      or settings.sustainPedalForcesLegato
              end },
          } },
          { phase = "afterMsgChangeArrays", at = 10, lines = {
              { buffer = "noteTrackingPositionNote", after = 1 },
              { "usingLegatoArticulation = -1;", after = 1 },
          } },
          -- This buffer was allocated and never cleared. -1 means "not being tracked" and
          -- the script reads it as `>= 0 ? tracked`, but JSFX memory starts at 0, so every
          -- slot began life looking tracked and the first note on a pitch could be taken
          -- for a repeat. Putting the clearing line beside the allocation is what made the
          -- omission visible.
          { phase = "clear", at = 40, lines = { { "noteTrackingPositionNote[i] = -1;" } } },
      },
      selection = { kind = "info", options = "legato" },
    },
    { key = "FilterChannel",  label = "F.Channel",  group = "filter", order = 510,
      width = { sample = "F.Channel  X" }, lanes = true,
      button = { panel = "filters", at = 20, name = "Filter Channel", key = "C", ctrl = true, shift = true,
        tip = "Filter based on incoming channel" },
      editor = { kind = "velocity", width = "arg", min = 1, max = 16 },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" } },
      spacer = false,
    },
    { key = "FilterPitch",    label = "F.Pitch",    group = "filter", order = 515,
      width = { sameAs = "FilterVelocity" }, lanes = true,
      button = { panel = "filters", at = 30, name = "Filter Pitch", key = "P", ctrl = true, shift = true,
        tip = "Filter based on incoming velocity" },
      editor = { kind = "pitchRange", width = "arg", min = 0, max = 127 },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" } },
      spacer = false,
    },
    { key = "FilterVelocity", label = "F.Velocity", group = "filter", order = 520,
      width = { sample = "F.Velocity  X", extra = 10 }, lanes = true,
      button = { panel = "filters", at = 40, name = "Filter Velocity", key = "V", ctrl = true, shift = true,
        tip = "Filter based on incoming velocity" },
      editor = { kind = "velocity", width = "arg", min = 0, max = 127 },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" }, default = "Fixed" },
      spacer = false,
    },
    { key = "FilterSpeed",    label = "F.Speed",    group = "filter", order = 525,
      width = { sample = "F.Speed  X" }, lanes = true,
      button = { panel = "filters", at = 50, name = "Filter Speed", key = "S", ctrl = true, shift = true,
        tip = "Filter based on speed of notes, from last note to the next" },
      editor = { kind = "velocity", width = "arg", min = 0, max = 4000, plain = true },
      state = { { phase = "afterChannelOutput", at = 70, lines = {
          { "lastNoteOnTime = 0;" },
      } } },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" } },
      spacer = false,
    },
    { key = "FilterInterval", label = "F.Interval", group = "filter", order = 530,
      width = { sample = "F.Interval  X" }, lanes = true,
      button = { panel = "filters", at = 60, name = "Filter Interval", key = "I", ctrl = true, shift = true,
        tip = "Filter based on inteval of notes, from last note to the next" },
      editor = { kind = "velocity", width = "arg", min = 0, max = 127, plain = true },
      state = { { phase = "afterChannelOutput", at = 60, lines = {
          { "previousIntervalNote = -1;" },
      } } },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" } },
      spacer = false,
    },
    { key = "FilterCount",    label = "F.N.Count",  group = "filter", order = 535,
      width = { sample = "F.Note Count  X" }, lanes = true,
      button = { panel = "filters", at = 70, name = "Filter Note Count", key = "N", ctrl = true, shift = true,
        tip = "Filter based on note count pressed" },
      editor = { kind = "velocity", width = "arg", min = 0, max = 100, plain = true },
      state = { { phase = "afterChannelOutput", at = 50, lines = {
          { "noteCount = 0;" },
      } } },
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Outside" } },
      spacer = false,
    },

    { key = "KT", group = "extra", order = 610, width = { sample = "KT X" },
      button = { panel = "extras", at = 50, name = "Keyboard Trigger", key = "K", ctrl = true,
        tip = "Set Computer Keyboard Articulation controller keys how you like." },
      editor = { kind = "keyboardTrigger", width = "set" },
      selection = { kind = "keyboardTriggers", label = "Keyboard Triggers" },
      spacer = false,
    },
    { key = "SD", group = "extra", order = 620, width = { sample = "SD X" },
      button = { panel = "extras", at = 60, name = "Streamdeck Index", key = "S", ctrl = true,
        tip = "Set which Streamdeck index to use." },
      editor = { kind = "uniqueNumber", width = "set" },
      selection = { kind = "uniqueNumber", label = "Streamdeck index" },
      spacer = false,
    },
    { key = "LiveArticulation", label = "Live", group = "extra", order = 630,
      width = { sample = "Live X" },
      button = { panel = "extras", at = 70, name = "Live Articulation", key = "Q", ctrl = true,
        tip = "Send note keyswitches and CCs when clicking articulation instead of attaching it to a note.\nThis will not use 'Delay' and 'Layer' or mappings who's relate to incoming notes" },
      editor = { kind = "exact", width = "set", options = "live" },
      selection = { kind = "info", options = "live" },
    },
    { key = "UIText", group = "extra", order = 640,
      width = { sample = "UIText  X", longest = 0 },
      lanes = true,
      button = { panel = "extras", at = 90, name = "UI Text", key = "U", ctrl = true,
        tip = "Add user defined text on the script UI" },
      editor = { kind = "increment", width = "set", text = true, default = "position" },
      selection = { kind = "options",  modifiers = { "Same" } },
    },
}

-- What a column has to declare in the generated script, and where.
--
-- A column used to declare its state in three separate places in the generator: the
-- scalars near the top of @init, the tracking buffers further down, and the lines that
-- clear those buffers in the loop at the end. They had to agree and nothing checked that
-- they did -- a buffer allocated but never cleared reads back whatever was in memory.
--
-- Each group names the phase it belongs to and where it sits within that phase, because
-- the generator emits these between fixed lines and in an order that is not the order of
-- this list. The order is kept exactly as it was, so a script regenerated after this
-- change comes out byte for byte identical.
--
-- The phases are named for the fixed line they follow:
--   afterChannelOutput        the scalars, right after channelOutput
--   afterNoteArrays           after note_on_array / note_off_array
--   afterMsgChangeArrays      after noteTrackingMsg1Change / noteTrackingMsg2Change
--   afterArticulationTracking after noteArticulationTracking
--   clear                     inside the loop that clears every tracking buffer
--
-- A line is one of:
--   { "code;" }               emitted as it stands
--   { "code;", after = 1 }    with a blank line after it
--   { buffer = "name" }       name = <the next tracking address>;
--   { "code;", when = f }     only when f(instrumentSettings) is true

-- Flags the generator works out for itself instead of reading them from a mapping. They
-- are not columns and never appear in the table, but they declare state exactly as a
-- column does, so they are described here rather than by hand in the generator.
export.derived = {
    HeldNotes = {
        state = {
            { phase = "afterArticulationTracking", at = 10, lines = {
                { buffer = "noteArticulationTracking_NoteOff" },
                { buffer = "noteArticulationTracking_NoteOff_filterLane" },
            } },
            { phase = "clear", at = 20, lines = {
                { "noteArticulationTracking_NoteOff[i] = -1;" },
                { "noteArticulationTracking_NoteOff_filterLane[i] = -1;" },
            } },
        },
    },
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

-- Which of a column's modifiers it starts on.
--
-- These were a separate table in default_settings, listing eleven of the columns by name
-- with no way to tell whether a default was even one of the modifiers that column offers.
-- Beside the modifiers themselves, that is now something a test can check. A column with
-- no default here had none before either, and starts on nothing.
function export.defaultModifiers()
    local defaults = {}
    for _, entry in ipairs(export.list) do
        local selection = entry.selection
        if selection and selection.default then
            defaults[entry.key or entry.family] = selection.default
        end
    end
    return defaults
end

-- Whether a spacer button follows the column's options in the popup.
--
-- The Creator decided this with a list of substring tests -- no spacer if the name matched
-- "Note", "Velocity", "Pitch", "KT" and so on. Which columns that came to was not something
-- the list said out loud: it depended on which names happened to contain which, so a column
-- added later could lose its spacer without anyone choosing that. A column the registry
-- does not know keeps the spacer, which is what an unmatched name got before.
function export.hasSpacer(columnName)
    local entry = export.find(columnName)
    return not (entry and entry.spacer == false)
end

-- The buttons that add a column, for one panel of the Mappings tab.
--
-- Each column named itself three times over: once in the table (heading, width, editor),
-- once here as a button with its own display name, shortcut and tooltip, and once again in
-- the chain that decides what a keystroke does to the focused cell. The button is now part
-- of the same entry, so a new column arrives with its shortcut and its tip attached.
--
-- The shape returned is the shape the Creator already passed to createMappingButton, so
-- nothing downstream of it had to change -- proved field by field against a copy of the
-- three blocks this replaced.
function export.buttons(panel)
    local found = {}
    for _, entry in ipairs(export.list) do
        local button = entry.button
        if button and button.panel == panel then
            found[#found + 1] = {
                at          = button.at or 0,
                name        = button.name,
                triggerName = entry.key or entry.family,
                key         = button.key,
                ctrl        = button.ctrl,
                shift       = button.shift,
                alt         = button.alt,
                cmd         = button.cmd,
                buttonType  = button.buttonType,
                tip         = button.tip,
            }
        end
    end
    table.sort(found, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.triggerName < b.triggerName
    end)
    for _, b in ipairs(found) do b.at = nil end
    return found
end

-- The columns of one band of the table, in the order the table puts them in. The Creator
-- had the filter band written out by hand to decide whether to offer filter lanes.
function export.inGroup(group)
    local names = {}
    for _, entry in ipairs(export.list) do
        if entry.group == group then names[#names + 1] = entry.key or entry.family end
    end
    return names
end

-- The lines one phase of the generated script's @init needs, in the order they go out.
--
--   used       which columns and flags are in play (the generator's MappingKeysUsed)
--   settings   the instrument settings, for lines that only apply under some of them
--   nextBuffer called for each tracking buffer; returns the address to give it
--
-- Returns a list of { code = "...", after = n }, ready to emit one after another. Nothing
-- here knows how the generator writes a line, and nothing in the generator knows which
-- column wanted it.
function export.stateLines(phase, used, settings, nextBuffer)
    local groups = {}
    local function collect(name, entry)
        if not (used or {})[name] then return end
        for _, group in ipairs(entry.state or {}) do
            if group.phase == phase then
                groups[#groups + 1] = { at = group.at or 0, name = name, lines = group.lines }
            end
        end
    end
    for _, entry in ipairs(export.list) do
        collect(entry.key or entry.family, entry)
    end
    for name, entry in pairs(export.derived) do
        collect(name, entry)
    end
    -- Two groups in the same phase are ordered by `at`; the name only breaks a tie, so the
    -- result never depends on the order pairs() happened to walk the derived flags in.
    table.sort(groups, function(a, b)
        if a.at ~= b.at then return a.at < b.at end
        return a.name < b.name
    end)

    local out = {}
    for _, group in ipairs(groups) do
        for _, line in ipairs(group.lines) do
            if not line.when or line.when(settings or {}) then
                if line.buffer then
                    out[#out + 1] = { code = line.buffer .. " = " .. nextBuffer() .. ";", after = line.after }
                else
                    out[#out + 1] = { code = line[1], after = line.after }
                end
            end
        end
    end
    return out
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
    if width.longest then
        -- A floor, not a replacement: a column with nothing in it stays the width it
        -- has always been, and one value longer than that is what widens it.
        local held = (settings or {}).longestValues
        -- The value is measured as text, but it is shown inside a field that pads both
        -- sides of it, and the column has to hold the field: without this the name is a
        -- padding's worth too long for the space and the end of it is cut off.
        local pad = (settings or {}).longestPadding or 0
        for _, value in ipairs(held and held[columnName] or {}) do
            local measured = measure(value) + width.longest + pad
            if measured > size then size = measured end
        end
    end
    if width.extra then size = size + scale(width.extra) end
    return size
end

return export
