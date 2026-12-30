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
--   retired  the column is gone: no heading, no button, and the key is stripped out of a
--            map as it is read and as it is written. The description stays so that
--            anything still naming the key can be found, and so the next one to go can be
--            retired by one word rather than by deleting a block and hoping.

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
    { key = "Group",  group = "identity", order = 110,
      width = { setting = "tableSizeGroup", extraWhen = { setting = "groupSwatch", scale = 20 } },
      pinned = true,
      button = { panel = "look", at = 10, column = 1, name = "Group", key = "G", ctrl = true,
        adds = { "GroupColor" }, 
        tip = "Add a Group name to the front of the articulations.\nCan also be used to group articulations types across a script, like; long, shorts ect.\n\nOr for nothing but the look of it: the surfaces draw a group together, under\nits own heading and in its own colour, without the name being added to\nanything. See Only use groups visually." },
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Same" },
    },
    { key = "Title",  group = "identity", order = 120,
      width = { setting = "tableSizeTitle", extraWhen = { setting = "colorSwatch", scale = 20 } },
      always = true, pinned = true, long = "Name of the articulation",
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Same" },
    },
    { key = "Layer",  group = "identity", order = 130,
      width = { sample = "Layer  X", longest = 20 },
      button = { panel = "extras", at = 40, column = 1, name = "Layer", key = "L", ctrl = true,
        adds = { "LayerColor" },
        tip = "Add Layers to triggers, to have multilayered articulations.\nMultiple layers will be triggered based on articulation name." },
      selection = { kind = "options",  modifiers = { "Same", "Increment" }, default = "Same" },
    },
    -- Retired. One articulation naming one marking could not say what a score actually
    -- says -- a note is marcato AND slurred AND in a pizzicato passage, and that is three
    -- markings naming three layers. The Notation tab holds that as a grid, so the column
    -- has nothing left to carry. See notation_grid.lua.
    { key = "Notation", group = "identity", order = 140, width = { sample = "Notation     X" },
      retired = true,
      button = { panel = "extras", at = 70, column = 1, name = "Notation", key = "O", ctrl = true,
        tip = "Use notation articulations for triggering" },
      editor = { kind = "exactFromTable", width = "set", options = "notation" },
      selection = { kind = "dropDown", label = "Notation", options = "notation" },
    },

    { family = "Note", pattern = "^Note(%d+)$", label = "Note", group = "switch", order = 210,
      width = { sample = "Note (M)      X" }, lanes = true,
      button = { panel = "mappings", at = 10, name = "Note", key = "N", ctrl = true, buttonType = "multi",
        tip = "Add a note keyswitch to the articulation.\nIf no velocity is specified, 127 will be used.\nOn a layer holding a single articulation -- a toggle -- the velocity\ncan be written as T, and then follows the toggle: 127 while it is on,\n1 when it goes off." },
      editor = { kind = "notes", width = "set", toggleValue = true },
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
        tip = "Add a CC switch to the articulation.\nOn a layer holding a single articulation -- a toggle -- the value\ncan be written as T, and then follows the toggle: 127 while it is on,\n0 when it goes off." },
      -- An emptied cell is empty, as Program's is: no CC sent. It used to become 0, which
      -- is a value that gets sent, so a CC once typed into a row could not be taken off it
      -- again. Every send site reads the cell through tonumber, and the generator leaves
      -- an empty cell out.
      editor = { kind = "increment", width = "set", min = 0, max = 127, evenDivided = true,
        default = "", toggleValue = true },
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
      -- "Even Divided" is the same thing the CC column has: with several articulations
      -- selected it spreads the values evenly across them, which is how a velocity-
      -- switched library is set up. It sits last because it is the only one of the five
      -- that is about a group of articulations rather than about one.
      --
      -- No Outside, which the filters have. A filter's Outside is a range a note has to be
      -- out of; a velocity has to be set to something, and "outside 40 to 90" does not say
      -- what. The script moved every note under the top of the range up to it. A row saved
      -- with it keeps it, sends no velocity, and has its cell ringed: see offersModifier.
      selection = { kind = "velocity",
        modifiers = { "Fixed", "Minimum", "Maximum", "Within", "Even Divided" },
        default = "Fixed" },
      spacer = false,
    },
    { key = "Channel",   group = "note", order = 415, width = { sample = "Channel X" },
      lanes = true,
      button = { panel = "mappings", at = 50, name = "Channel", key = "X", ctrl = true,
        tip = "Send articulation and note to sepecific channel." },
      -- No default: an empty Channel leaves the channel to the layers before it, and
      -- channel 1 if none of them names one. A default filled an emptied cell back in
      -- with 1, so a later layer always chose the channel.
      editor = { kind = "increment", width = "set", min = 1, max = 16 },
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
    -- A number here is how many milliseconds EARLY the note goes out, which is what a
    -- sample with a slow attack needs: the attack starts before the beat so the note
    -- lands on it. A negative number is the other way round -- the note goes out that
    -- many milliseconds LATE -- which is why the range reaches below zero.
    { key = "Delay",     label = "N.Delay", group = "note", order = 420,
      width = { sample = "N.Delay  X" }, lanes = true,
      button = { panel = "mappings", at = 70, name = "Negative Delay", key = "D", ctrl = true,
        tip = "Delay articulation and note in miliseconds.\nUsually used together with a negative track delay.\n\nA number with a minus in front of it goes the other way:\nthe note is played that many milliseconds late." },
      editor = { kind = "increment", width = "set", min = -4000, max = 4000, sameOnly = true },
      selection = { kind = "options",  modifiers = { "Same" }, default = "Same" },
      -- How far this note was moved, so its note off goes out the same distance from where
      -- it was written and the note keeps its length. Always for a note sent late; for one
      -- sent early only with the script's "Move note off with negative delay" on, as such
      -- a note is an attack that starts before the beat and otherwise stops where written.
      state = {
          { phase = "afterArticulationTracking", at = 20, lines = {
              { buffer = "noteTrackingDelay" },
          } },
          { phase = "clear", at = 50, lines = {
              { "noteTrackingDelay[i] = 0;" },
          } },
          -- The note before a legato one, when it has to be stopped short: a note's slot,
          -- and -1 for none. It started at 0, which is a slot, so the first note after the
          -- script loaded sent a note off made out of an empty slot -- a status byte of
          -- -17 and a pitch of -1.
          { phase = "afterChannelOutput", at = 45, lines = {
              { "scheduleLegatoNoteOffIfTooLong = -1;" },
          } },
          -- The note that started last, how far it was moved and whether it is held still.
          -- A note off that "Move note off with negative delay" sends early is not moved
          -- past that note, so the overlap of a legato survives. No note yet: slot -1.
          { phase = "afterChannelOutput", at = 46, lines = {
              { "lastNoteOnSlot = -1;" },
              { "lastNoteOnDelay = 0;" },
              { "lastNoteOnHeld = 0;" },
          } },
      },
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
      -- No Outside, for the reason Velocity has none.
      selection = { kind = "velocity", modifiers = { "Fixed", "Minimum", "Maximum", "Within" }, default = "Fixed" },
      spacer = false,
    },
    { key = "Transpose", group = "note", order = 430, width = { sample = "Traspose   X" },
      lanes = true,
      button = { panel = "extras", at = 10, column = 1, name = "Transpose", key = "T", ctrl = true,
        tip = "Transpose notes when articulation is selected." },
      -- No default, for the reason Channel has none: an empty Transpose leaves the note
      -- as the layers before it transposed it.
      editor = { kind = "increment", width = "set", min = -127, max = 127 },
      state = { { phase = "afterChannelOutput", at = 10, lines = {
          { "transpose = 0;", after = 1 },
      } } },
      selection = { kind = "options",  modifiers = { "Same", "Increment" } },
    },
    { key = "Interval",  group = "note", order = 435, width = { sample = "Interval   X" },
      lanes = true,
      button = { panel = "extras", at = 20, column = 1, name = "Interval Trigger",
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
      -- K, not P: ctrl+shift+P is Position's, and one key on two buttons pressed both.
      button = { panel = "filters", at = 30, name = "Filter Pitch", key = "K", ctrl = true, shift = true,
        tip = "Filter based on incoming pitch" },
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
    -- How long the note is, in milliseconds.
    --
    -- The one filter that cannot be answered when the note arrives: a note's length is not
    -- known until it ends. The script reads the whole chain ahead instead -- PDC pulls
    -- every event in by the longest length in the map, so a note that ends inside that
    -- window has ended before it has to sound -- and the articulation is chosen then.
    -- A note still held when the window runs out is as long as the window, which is as
    -- long as any threshold in the map, so that answer is already settled.
    --
    -- Ignored while playing: a note being played has not ended, and there is nothing to
    -- wait with.
    { key = "FilterLength",   label = "F.Length",   group = "filter", order = 527,
      width = { sample = "F.Length  X" }, lanes = true,
      button = { panel = "filters", at = 55, name = "Filter Length", key = "L", ctrl = true, shift = true,
        tip = "Filter based on how long a note is, in miliseconds.\nThe map is read ahead by the longest length here, so this\nonly applies to notes being played back, not played live." },
      editor = { kind = "velocity", width = "arg", min = 0, max = 4000, plain = true },
      -- What a waiting note keeps is NOT declared here, unlike every other column's
      -- state: one of those buffers is per layer, and the registry cannot know how many
      -- layers a map has. All of it is in InitSection instead, in one place.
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
      button = { panel = "look", at = 50, column = 1, name = "Keyboard Trigger", key = "K", ctrl = true,
        tip = "Set Computer Keyboard Articulation controller keys how you like." },
      editor = { kind = "keyboardTrigger", width = "set" },
      selection = { kind = "keyboardTriggers", label = "Keyboard Triggers" },
      spacer = false,
    },
    { key = "SD", group = "extra", order = 620, width = { sample = "SD X" },
      button = { panel = "look", at = 60, column = 1, name = "Streamdeck Index", key = "S", ctrl = true,
        tip = "Set which Streamdeck index to use." },
      editor = { kind = "uniqueNumber", width = "set" },
      selection = { kind = "uniqueNumber", label = "Streamdeck index" },
      spacer = false,
    },
    { key = "LiveArticulation", label = "Live", group = "extra", order = 630,
      width = { sample = "Live X" },
      button = { panel = "extras", at = 30, column = 1, name = "Live Articulation", key = "Q", ctrl = true,
        tip = "Send note keyswitches and CCs when clicking articulation instead of attaching it to a note.\nThis will not use 'Delay' and 'Layer' or mappings who's relate to incoming notes" },
      editor = { kind = "exact", width = "set", options = "live" },
      selection = { kind = "info", options = "live" },
    },
    { key = "UIText", group = "extra", order = 640,
      width = { sample = "UIText  X", longest = 0 },
      lanes = true,
      button = { panel = "look", at = 70, column = 1, name = "UI Text", key = "U", ctrl = true,
        tip = "Add user defined text on the script UI" },
      editor = { kind = "increment", width = "set", text = true, default = "position" },
      selection = { kind = "options",  modifiers = { "Same" } },
    },
    -- A notation icon, drawn before the articulation name on the surfaces. The value is
    -- a name from the sheet, e.g. "staccato": articulation_icons.lua holds the list and
    -- knows where each one sits. Nothing is emitted into the generated script for it --
    -- the icons are an interface thing and the script has no idea they exist -- so this
    -- has no state block.
    --
    -- No shortcut key: every letter that suggests itself is taken, I by Interval
    -- Trigger, and quietly reusing one would shadow it.
    -- The colour an articulation is drawn in on the surfaces. Unlike every other entry
    -- here it has no column: the box sits in the Title cell, beside the name it colours,
    -- and Title widens to hold it. The entry is still here because this is where a
    -- column's button, its value and its place in a map are described, and Color has all
    -- three -- it is only the column it does without.
    --
    -- A map can already carry one of these without ever having been near this button:
    -- the reabank importer writes it from a Reaticulate bank's c= attribute. See
    -- articulation_colors.lua for what those values can be.
    { key = "Color", label = "Color", group = "extra", order = 645, inCell = "Title",
      -- The width of the box itself, which is what Title grows by: declared here, beside
      -- the thing it belongs to, rather than being a 20 in two files that have to agree.
      width = { scale = 20 },
      long = "Colour for the articulation on the surfaces",
      button = { panel = "look", at = 30, column = 1, name = "Art. color",
        key = "A", ctrl = true,
        tip = "Give each articulation a colour, shown on the surfaces" },
      selection = { kind = "options",  modifiers = { "Same" } },
    },
    -- A group's colour, in the Group cell for the same reasons the articulation's is in
    -- the Title cell.
    --
    -- A group is a name, not a row, so this is held on every row carrying that name and
    -- set on all of them at once. Without one, a group still has a colour -- worked out
    -- from its name, see articulation_colors.derivedGroupColor -- and this is the override.
    { key = "GroupColor", label = "Group color", group = "extra", order = 646,
      inCell = "Group",
      width = { scale = 20 },
      long = "Colour for the group on the surfaces",
      -- Directly under Group, the name it colours, rather than next to the
      -- articulation's own colour: the pair that belongs together is the group and its
      -- colour, not the two colours.
      button = { panel = "look", at = 20, column = 1, name = "Group color",
        key = "G", ctrl = true, shift = true, needs = "Group",
        tip = "Set a group's colour by hand, instead of the one its name is given" },
      selection = { kind = "options",  modifiers = { "Same" } },
    },
    -- A layer's colour, in the Layer cell for the same reason the group's is in the Group
    -- cell: it belongs beside the thing it colours.
    --
    -- Nothing is held on the rows for it. A layer is a number rather than a row, and its
    -- colour lives in layerInfo beside its name, set for every face of a joined set at
    -- once -- see the Creator's setLayerColor. What this entry carries is the one thing
    -- the rows cannot: whether the map uses layer colours at all.
    --
    -- defaultOn, and read as "not false". Every map written before this had its layer
    -- colours and says nothing here, so saying nothing has to mean on; taking it off is
    -- therefore written down as false rather than left out, or a map would come back
    -- with the colours it was told to drop.
    { key = "LayerColor", label = "Layer color", group = "extra", order = 647,
      inCell = "Layer",
      width = { scale = 20 },
      long = "Colour for the layer on the surfaces",
      -- Directly under Layer, as the group's colour sits under Group.
      -- No shortcut. ctrl+shift+L, which is what Group color's ctrl+shift+G would say
      -- this should be, belongs to Filter Length, and binding a letter that says nothing
      -- about layers is worse than binding none.
      button = { panel = "extras", at = 50, column = 1, name = "Layer color",
        defaultOn = true, needs = "Layer",
        tip = "Each layer carries its colour onto the surfaces: round the articulations\n" ..
              "in the list, along the top of a key, and behind a button on the web\n" ..
              "surface.\n\n" ..
              "Remove it and the layers carry no colour there at all. The Dynamic layers\n" ..
              "tab still colours them, which is how it tells one layer from another." },
    },
    -- Which of the four note lengths this articulation is for: 1 the shortest, 4 the
    -- longest. One of each, and a number given to one articulation is taken off whoever
    -- held it -- there are only four slots, so there is nowhere to move a clashing one
    -- along to, which is what the Stream Deck index and the Keyboard Trigger do instead.
    --
    -- Nothing is emitted into the generated script for it: which articulation is the short
    -- one is something the surfaces act on, and the script has no idea it exists. It
    -- travels in the map's own description, as the icons and the colours do.
    --
    -- A map that says nothing here is not left out of it: auto_articulation.lua reads the
    -- icons, and the names where there are no icons. This column is for saying so outright
    -- where the guess is wrong or where two articulations would both answer.
    { key = "AutoArt", label = "AA", group = "extra", order = 655,
      width = { sample = "AA X" },
      long = "Which note length this articulation is for: 1 shortest to 4 longest",
      button = { panel = "extras", at = 60, column = 1, name = "Auto articulation",
        key = "A", ctrl = true, shift = true, fillOnAdd = true,
        tip = "Say which articulation is the short one, the long one and the two between,\n"
            .. "and the script gives a note the one its length calls for.\n\n"
            .. "The numbers are filled in from the icons, and from the names where there\n"
            .. "are no icons, when the column is added. Click the heading to do it again." },
      editor = { kind = "autoNumber", width = "set" },
      selection = { kind = "autoNumber", label = "Auto articulation" },
      spacer = false,
    },
    { key = "Icon", group = "extra", order = 650,
      width = { sample = "Icon  X" },
      button = { panel = "look", at = 40, column = 1, name = "Icon",
        key = "I", ctrl = true,
        tip = "Put a notation icon before the articulation name on the surfaces" },
      editor = { kind = "icon", width = "set" },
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
                -- A held keyswitch is let go of when the note that pressed it ends, so
                -- what is waiting to be let go of is kept against that note, at
                -- channel * 128 + note.
                --
                -- A choice made by hand -- from a surface, the FX window's own sliders,
                -- an automation lane -- presses the same keys with no note to end, and
                -- had nowhere of its own to be kept: it went in at channel 0, note 0,
                -- where nothing but a C-1 on the first channel would ever let go of it.
                -- So it is kept here instead, one slot past the 16 x 128 any note can
                -- reach. Nothing a note does can land on it, and it cannot land on a
                -- note's. The loop that clears the buffers runs over the notes' slots
                -- only, which is why this one is cleared here.
                { "// Where a choice made by hand keeps its held keyswitches, past every note" },
                { "chosenByHandSlot = 16 * 128;" },
                { "noteArticulationTracking_NoteOff[chosenByHandSlot] = -1;" },
                { "noteArticulationTracking_NoteOff_filterLane[chosenByHandSlot] = -1;", after = 1 },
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

-- The column a value in a row belongs to, by the whole of its name.
--
-- A row keeps more than one value for some columns: a filter its second number and how the
-- two are compared (FilterVelocity2, FilterVelocityType), a Note column its velocity and its
-- hold (Note1Velocity, Note1Held). Those are the column's name with one of these after it.
--
-- Not a search for the column's name inside the key, which is what the generator used to
-- do: "Velocity" is inside FilterVelocity, "Channel" inside FilterChannel and "Note1" inside
-- Note12, so a filter taken out of the table was still generated whenever the column it
-- shares a word with was in it.
--
-- nil for a key that is no column's, such as Id or isLane.
local KEY_ENDINGS = { "Type", "Held", "Velocity" }
function export.columnOfKey(key)
    if type(key) ~= "string" then return nil end
    if export.find(key) then return key end
    for _, ending in ipairs(KEY_ENDINGS) do
        local base = key:match("^(.+)" .. ending .. "$")
        if base and export.find(base) then return base end
    end
    local base = key:match("^(.-)%d+$")
    if base and base ~= "" and export.find(base) then return base end
    return nil
end

-- The fill-in option a column starts on: its default, or else the first it lists, which is
-- what its header picks the first time it is opened.
--
-- A map remembers the options as they were left, and one saved before a column had been
-- given one does not have it. Read as nothing, such a column drew no field at all: its
-- cells looked empty and could not be clicked until the header had been opened.
function export.startingModifier(columnName)
    local entry = export.find(columnName)
    local selection = entry and entry.selection
    if not selection then return nil end
    return selection.default or (selection.modifiers and selection.modifiers[1])
end

-- The keys of the columns that have been retired.
--
-- What a map is cleaned of as it is read and as it is written, so a column that is gone
-- does not sit in everybody's saved data forever being carried about by code that has
-- forgotten what it was for. See json_text.clearRetired.
function export.retired()
    local out = {}
    for _, entry in ipairs(export.list) do
        if entry.retired and entry.key then out[#out + 1] = entry.key end
    end
    return out
end

-- Takes a retired column's data out of a map.
--
-- Run on the way in and on the way out. On the way in because a map saved before the column
-- went still carries it, and nothing reads it any more; on the way out because a map that
-- came from somewhere else -- an importer, the library -- can carry it too, and a map saved
-- from here should not hand it on.
--
-- Both the per-articulation value and the mapping's "this column is on", since a column that
-- is gone is not on.
function export.clearRetired(tableInfo, mapping)
    for _, key in ipairs(export.retired()) do
        for _, art in ipairs(tableInfo or {}) do
            art[key] = nil
        end
        if type(mapping) == "table" then mapping[key] = nil end
    end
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

-- Whether a column can be given a name of its own.
--
-- Only the numbered families. "CC11" says which controller a value goes out on and
-- nothing about what CC11 does in this map, and "Note2" is only which keyswitch slot it
-- is -- those are exactly the headings worth naming. Every other column already says
-- what it is, and renaming "Delay" would make a map harder to read, not easier.
function export.renameable(columnName)
    local entry = export.find(columnName)
    return entry ~= nil and entry.family ~= nil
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
            -- inCell: carried in another column's cell rather than in one of its own,
            -- so it is part of the map and of the buttons but never part of the table's
            -- layout. Colour boxes: the articulation's in Title, the group's in Group.
            -- retired: the column is gone, and a map saved before it went still says it
            -- is on. Filtered here rather than at every caller, so a retired column cannot
            -- come back through one that forgot.
            if entry and not entry.inCell and not entry.retired then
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

-- Whether a column offers a type, as its options list it.
--
-- A row keeps the type it was saved with, so a type a column has since dropped -- Outside,
-- from Velocity and Pitch -- is still on the rows that had it. The Creator rings those
-- cells, and the script leaves them out. A column with no list offers whatever it is
-- given: it has nothing to have dropped.
function export.offersModifier(columnName, name)
    local entry = export.find(columnName)
    local modifiers = entry and entry.selection and entry.selection.modifiers
    if not modifiers then return true end
    for _, offered in ipairs(modifiers) do
        if offered == name then return true end
    end
    return false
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
        if button and button.panel == panel and not entry.retired then
            found[#found + 1] = {
                at          = button.at or 0,
                column      = button.column or 1,
                name        = button.name,
                -- Whether adding the column fills it in. The Creator does the filling --
                -- it is the one holding the map -- and this says which column asks for it.
                fillOnAdd   = button.fillOnAdd,
                -- Which other columns come with this one. Adding Group adds the group's
                -- colour with it, because a group that is drawn together is drawn in
                -- something, and a colour nobody asked for is one tick to take off.
                adds        = button.adds,
                -- The column this one is about. Without it there is nothing for this to
                -- colour or to number, so the button is offered but cannot be pressed.
                needs       = button.needs,
                -- Whether a map that says nothing about this column has it anyway: see
                -- columnOn.
                defaultOn   = button.defaultOn,
                triggerName = entry.key or entry.family,
                -- The key command that presses it. The keys below are its defaults, which
                -- the key commands (key_commands.lua) start from and the user can change;
                -- what presses the button is the command, whatever keys it has now.
                command     = "columns." .. (entry.key or entry.family),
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
        if a.column ~= b.column then return a.column < b.column end
        if a.at ~= b.at then return a.at < b.at end
        return a.triggerName < b.triggerName
    end)
    for _, b in ipairs(found) do b.at = nil end
    return found
end

-- Whether a map has a column, for the entries where saying nothing does not mean no.
--
-- Almost every column is in a map only where the map says so, and nil is the answer. An
-- entry marked defaultOn is in it unless the map says otherwise: it was added to maps
-- that already had the thing it governs, so saying nothing has to read as on, and taking
-- it off is written down as false. This is the one place that knows the difference, so
-- the Creator, the generator and the script reader all ask it rather than each deciding.
function export.columnOn(mapping, name)
    local entry = export.find(name)
    local button = entry and entry.button
    -- A column that is about another column is in the map only while that one is. A
    -- colour for a group the map does not have is no part of the map either, which is
    -- what makes Layer color read exactly as Group color does: offered while there is
    -- nothing to colour, added with the column it colours, and taken off on its own.
    if button and button.needs and not export.columnOn(mapping, button.needs) then
        return false
    end
    local value = (mapping or {})[name]
    if value ~= nil then return value ~= false end
    return (button and button.defaultOn) == true
end

-- The same buttons, gathered into the columns they are laid out in.
--
-- A panel that never said which column anything was in has one, holding all of them, so
-- a caller can draw every panel the same way.
function export.buttonColumns(panel)
    local columns = {}
    for _, button in ipairs(export.buttons(panel)) do
        -- buttons() has already defaulted this, so there is nothing to default here
        local which = button.column
        if not columns[which] then columns[which] = {} end
        local into = columns[which]
        into[#into + 1] = button
    end
    -- closed up, so a panel numbering its columns 1 and 3 still gives two of them
    local packed = {}
    for i = 1, #columns + 10 do
        if columns[i] then packed[#packed + 1] = columns[i] end
    end
    return packed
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
    -- Space given up to something drawn beside the field, but only while that something
    -- is there. Title grows by a colour box when articulation colours are switched on,
    -- so the field keeps the width it was set to instead of losing part of it to the
    -- box -- and goes back to that width when they are switched off again.
    if width.extraWhen and (settings or {})[width.extraWhen.setting] then
        size = size + scale(width.extraWhen.scale)
    end
    return size
end

return export
