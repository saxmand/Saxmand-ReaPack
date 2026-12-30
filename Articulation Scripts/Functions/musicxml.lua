-- @noindex
--
-- The score markings a map can be told about, and what each one is.
--
-- This started as a flat list of names and REAPER's own notation text for each, which is
-- what the Notation column still reads out of it. The grid needs three things that list
-- could not say, so they are alongside rather than instead:
--
--   scope  -- how long the marking lasts. A note marking means nothing past its notehead; a
--            staff marking is a change of state that holds until something cancels it; a
--            span runs between two points. See dev/notes/notation-in-a-score.md.
--
--   group  -- what the marking is about. Within a group, at most one can be true: a note
--            cannot be both detached and held. Across groups anything goes, which is most of
--            what the grid is for -- "marcato in a slurred phrase" is four markings at once
--            and ordinary writing, not an edge case.
--
--   alias  -- a marking that is really a combination of others. Portato is staccato under a
--            slur, which is not a resemblance: it is how portato is notated. Kept so other
--            formats that name it directly can still be imported, and marked so the grid
--            does not offer two paths to the same mark.
--
-- `area` is kept exactly as it was. The Creator reads it, REAPER's notation text is what it
-- describes, and none of the above changes what any existing marking means.

local export = {}

--------------------------------------------------------------------------------
-- How long a marking lasts
--------------------------------------------------------------------------------

export.scope = {
    note  = "note",   -- this notehead, and nothing after it
    staff = "staff",  -- a state, from here until cancelled
    span  = "span",   -- between two points
}

--------------------------------------------------------------------------------
-- What a marking is about
--------------------------------------------------------------------------------
-- In the order the grid shows them, which is roughly how often a map has something to say
-- about each. A group holds markings that exclude one another.

export.groups = {
    { key = "length",   label = "Length",        scope = "note" },
    { key = "attack",   label = "Attack",        scope = "note" },
    { key = "ornament", label = "Ornament",      scope = "note" },
    { key = "tremolo",  label = "Tremolo",       scope = "note" },
    { key = "bowing",   label = "Bowing",        scope = "note" },
    { key = "wind",     label = "Open/stopped",  scope = "note" },
    { key = "shape",    label = "Attack shape",  scope = "note" },
    { key = "held",     label = "Held",          scope = "note" },
    { key = "grace",    label = "Grace",         scope = "note" },
    { key = "other",    label = "Other",         scope = "note" },
    { key = "phrasing", label = "Phrasing",      scope = "span" },
    { key = "method",   label = "Playing method", scope = "staff" },
    { key = "mute",     label = "Mute",          scope = "staff" },
    { key = "contact",  label = "Contact point", scope = "staff" },
    { key = "string",   label = "String",        scope = "staff" },
    { key = "vibrato",  label = "Vibrato",       scope = "staff" },
    { key = "section",  label = "Section",       scope = "staff" },
}

--------------------------------------------------------------------------------
-- The markings
--------------------------------------------------------------------------------
-- `text` is REAPER's own notation text where REAPER has one, and that mapping is unchanged.
-- A marking REAPER does not carry has an empty text: it can still be set in the grid and
-- reached from an imported score, it simply cannot be read back off a REAPER note.

export.articulations = {
  {name = "Default", area = "", text = ""},

  -- Length. A note cannot be both detached and held.
  {area = "note", text = "staccato",       name = "Staccato",       group = "length"},
  {area = "note", text = "staccatissimo",  name = "Staccatissimo",  group = "length"},
  {area = "note", text = "tenuto",         name = "Tenuto",         group = "length"},
  -- Staccato under a slur, which is what portato is. Offered for scores that name it, and
  -- marked so the grid does not also reach it through staccato + slur.
  {area = "note", text = "portato",        name = "Portato",        group = "length",
   alias = { "Staccato", "Slur" }},

  -- Attack. Marcato is attack and length both, in most traditions -- it is here and not in
  -- Length because what a map actually wants is usually a marcato sample, which settles it.
  {area = "note", text = "accent",         name = "Accent",         group = "attack"},
  {area = "note", text = "marcato",        name = "Marcato",        group = "attack"},
  {area = "note", text = "soft-accent",    name = "Soft Accent",    group = "attack"},

  -- Ornaments. One per note.
  -- A trill sign does not say how big the trill is: that depends on the key and on any
  -- accidental written above it, and the two are different samples. So both are offered and
  -- neither can be guessed from the sign alone.
  {area = "note", text = "trill",            name = "Trills Minor", group = "ornament"},
  {area = "note", text = "whole_note_trill", name = "Trills Major", group = "ornament"},
  {area = "note", text = "mordent",          name = "Mordent",      group = "ornament"},
  {area = "note", text = "inverted_mordent", name = "Inverted Mordent", group = "ornament"},
  {area = "note", text = "turn",             name = "Turn",         group = "ornament"},
  {area = "note", text = "inverted_turn",    name = "Inverted Turn", group = "ornament"},

  -- Tremolo. One sign, three things: a measured repeat, an unmeasured bowed tremolo, and a
  -- fingered tremolo between two pitches -- three sample sets on most libraries.
  {area = "note", text = "tremolo",        name = "Tremolo",          group = "tremolo"},
  {area = "note", text = "",               name = "Tremolo Measured", group = "tremolo"},
  {area = "note", text = "",               name = "Tremolo Fingered", group = "tremolo"},

  -- Bowing direction.
  {area = "note", text = "up-bow",         name = "Up Bow",         group = "bowing"},
  {area = "note", text = "down-bow",       name = "Down Bow",       group = "bowing"},

  -- Brass and wind.
  {area = "note", text = "open",           name = "Open",           group = "wind"},
  {area = "note", text = "stopped",        name = "Stopped",        group = "wind"},
  {area = "note", text = "",               name = "Half Stopped",   group = "wind"},

  -- Jazz brass. These were stubbed out in the list this replaces; they are real markings and
  -- several libraries sample them, so they are offered.
  {area = "note", text = "scoop",          name = "Scoop",          group = "shape"},
  {area = "note", text = "plop",           name = "Plop",           group = "shape"},
  {area = "note", text = "doit",           name = "Doit",           group = "shape"},
  {area = "note", text = "falloff",        name = "Falloff",        group = "shape"},

  {area = "note", text = "fermata",        name = "Fermata",        group = "held"},

  {area = "note", text = "gracenote",      name = "Gracenote",      group = "grace"},

  {area = "note", text = "harmonic",       name = "Harmonic",       group = "other"},
  -- A note marking, even though pizzicato itself is a staff state.
  {area = "note", text = "snap-pizzicato", name = "Snap Pizzicato", group = "other"},
  {area = "note", text = "stress",         name = "Stress",         group = "other"},
  {area = "note", text = "unstress",       name = "Unstress",       group = "other"},

  -- The span that matters most to a sample library, and the one the old list could not
  -- represent at all.
  {area = "span", text = "",               name = "Slur",           group = "phrasing"},
  {area = "span", text = "",               name = "Glissando",      group = "phrasing"},

  -- Staff states. Each holds until something in its own group cancels it, which is what a
  -- toggle layer already does.
  {area = "track", text = "pizz.",         name = "Pizz.",          group = "method"},
  {area = "track", text = "",              name = "Arco",           group = "method"},
  {area = "track", text = "",              name = "Col Legno",      group = "method"},

  {area = "track", text = "",              name = "Con Sordino",    group = "mute"},
  {area = "track", text = "",              name = "Senza Sordino",  group = "mute"},

  {area = "track", text = "",              name = "Sul Ponticello", group = "contact"},
  {area = "track", text = "",              name = "Sul Tasto",      group = "contact"},
  {area = "track", text = "",              name = "Flautando",      group = "contact"},
  {area = "track", text = "",              name = "Naturale",       group = "contact"},

  {area = "track", text = "",              name = "Molto Vibrato",  group = "vibrato"},
  {area = "track", text = "",              name = "Non Vibrato",    group = "vibrato"},

  {area = "track", text = "",              name = "Divisi",         group = "section"},
  {area = "track", text = "",              name = "Unisono",        group = "section"},

  -- Which string it is played on. Named by pitch rather than by number, because the number
  -- means a different string on each instrument and the pitch does not. A map only carries
  -- the ones its instrument has.
  {area = "track", text = "",              name = "Sul C",          group = "string"},
  {area = "track", text = "",              name = "Sul G",          group = "string"},
  {area = "track", text = "",              name = "Sul D",          group = "string"},
  {area = "track", text = "",              name = "Sul A",          group = "string"},
  {area = "track", text = "",              name = "Sul E",          group = "string"},
}

--------------------------------------------------------------------------------
-- Reading the list
--------------------------------------------------------------------------------
-- The two the Creator already calls, unchanged in what they answer.

function export.withinNotationArea(artName, areaName)
    for _, art in ipairs(export.articulations) do
        if art.name == artName and art.area == areaName then
            return true
        end
    end
    return false
end

function export.getNotationText(artName)
    for _, art in ipairs(export.articulations) do
        if art.name == artName then
            return art.text
        end
    end
    return artName
end

function export.find(artName)
    for _, art in ipairs(export.articulations) do
        if art.name == artName then return art end
    end
    return nil
end

-- How long a marking lasts, which is not the same question as where it is drawn.
--
-- Answered off `area`, so the one field the Creator already sets stays the single place this
-- is said. "track" is REAPER's word for it; "staff" is the musical one.
function export.scopeOf(artName)
    local art = export.find(artName)
    if not art then return nil end
    if art.area == "note" then return export.scope.note end
    if art.area == "span" then return export.scope.span end
    if art.area == "track" then return export.scope.staff end
    return nil
end

function export.groupOf(artName)
    local art = export.find(artName)
    return art and art.group or nil
end

-- Whether two markings can be on the same note.
--
-- They cannot where they are about the same thing -- a note cannot be both staccato and
-- tenuto -- and they can otherwise. Which is the useful direction: an accent under a slur in
-- a pizzicato passage is three markings, and a grid that could not hold all three would be
-- describing a kind of music nobody writes.
function export.combines(oneName, otherName)
    if oneName == otherName then return false end
    local one, other = export.groupOf(oneName), export.groupOf(otherName)
    if not one or not other then return true end
    return one ~= other
end

-- The markings of one group, in the order they are listed.
function export.inGroup(groupKey)
    local out = {}
    for _, art in ipairs(export.articulations) do
        if art.group == groupKey then out[#out + 1] = art end
    end
    return out
end

-- A marking that is really a combination of others, or nil. See Portato.
function export.aliasOf(artName)
    local art = export.find(artName)
    return art and art.alias or nil
end

--------------------------------------------------------------------------------
-- Guessing which marking an articulation is for
--------------------------------------------------------------------------------
-- Nothing is attached to start with. This is what a "fill it in" button would go by, in the
-- order given: the icon first, because an icon was chosen deliberately and the name may say
-- nothing -- "Long 1" is a name a great many maps use.

-- Icon name to marking. One-to-one wherever the icon dictionary already has a word for it.
export.byIcon = {
    -- Length
    ["staccato"]            = "Staccato",
    ["staccato-breath"]     = "Staccato",
    ["staccato-con-sord"]   = "Staccato",
    ["staccato-dig"]        = "Staccato",
    ["staccato-harmonics"]  = "Staccato",
    ["staccato-overblown"]  = "Staccato",
    ["staccato-stopped"]    = "Staccato",
    ["staccatissimo"]       = "Staccatissimo",
    ["staccatissimo-stopped"] = "Staccatissimo",
    ["spiccato"]            = "Staccatissimo",
    ["spiccato-breath"]     = "Staccatissimo",
    ["spiccato-brushed"]    = "Staccatissimo",
    ["spiccato-feathered"]  = "Staccatissimo",
    ["tenuto"]              = "Tenuto",
    ["tenutos"]             = "Tenuto",
    ["ten"]                 = "Tenuto",
    ["portato"]             = "Portato",

    -- Attack
    ["accent"]              = "Accent",
    ["accented"]            = "Accent",
    ["accents"]             = "Accent",
    ["sfz"]                 = "Accent",
    ["sforzando"]           = "Accent",
    ["staccato-sfz"]        = "Accent",
    ["marcato"]             = "Marcato",

    -- Ornaments. The sign does not say how big a trill is, so an icon that does is the only
    -- thing that can settle it -- and the dictionary has both.
    ["trill"]               = "Trills Minor",
    ["trill-min2"]          = "Trills Minor",
    ["trill-min3"]          = "Trills Minor",
    ["to-halftone-trill"]   = "Trills Minor",
    ["trill-maj2"]          = "Trills Major",
    ["trill-maj3"]          = "Trills Major",
    ["to-wholetone-trill"]  = "Trills Major",

    -- Tremolo
    ["tremolo"]             = "Tremolo",
    ["tremolo-con-sord"]    = "Tremolo",
    ["tremolo-sul-pont"]    = "Tremolo",
    ["tremolo-harmonics"]   = "Tremolo",
    ["tremolo-measured"]    = "Tremolo Measured",
    ["measured"]            = "Tremolo Measured",
    ["tremolo-fingered"]    = "Tremolo Fingered",

    -- Bowing direction
    ["bow-up"]              = "Up Bow",
    ["bow-down"]            = "Down Bow",

    -- Brass and wind
    ["open"]                = "Open",
    ["opens"]               = "Open",
    ["ouvert"]              = "Open",
    ["stopped"]             = "Stopped",

    -- Jazz brass
    ["scoop"]               = "Scoop",
    ["rise"]                = "Scoop",
    ["rises"]               = "Scoop",
    ["plop"]                = "Plop",
    ["doit"]                = "Doit",
    ["doits"]               = "Doit",
    ["fall"]                = "Falloff",
    ["rip"]                 = "Falloff",
    ["rip-downward"]        = "Falloff",

    -- Other note markings
    ["harmonics"]           = "Harmonic",
    ["harmonics-natural"]   = "Harmonic",
    ["snap"]                = "Snap Pizzicato",
    ["bartok"]              = "Snap Pizzicato",
    ["pizz-bartok"]         = "Snap Pizzicato",

    -- Phrasing
    ["legato"]              = "Slur",
    ["legato-slurred"]      = "Slur",
    ["slur"]                = "Slur",
    ["slurred"]             = "Slur",
    ["slurs"]               = "Slur",
    ["note-tied"]           = "Slur",
    ["tied"]                = "Slur",
    ["gliss"]               = "Glissando",
    ["glissando"]           = "Glissando",
    ["glissandi"]           = "Glissando",
    ["slide"]               = "Glissando",
    ["portamento"]          = "Glissando",
    ["portamenti"]          = "Glissando",

    -- Playing method
    ["pizz"]                = "Pizz.",
    ["pizz-a"]              = "Pizz.",
    ["pizz-b"]              = "Pizz.",
    ["pizz-mix"]            = "Pizz.",
    ["pizz-con-sord"]       = "Pizz.",
    ["pizz-sul-pont"]       = "Pizz.",
    ["arco"]                = "Arco",
    ["bowed"]               = "Arco",
    ["col-legno"]           = "Col Legno",
    ["col-legno-loose"]     = "Col Legno",
    ["col-legno-whole"]     = "Col Legno",
    ["legno"]               = "Col Legno",

    -- Mute
    ["con-sord"]            = "Con Sordino",
    ["sord"]                = "Con Sordino",
    ["muted"]               = "Con Sordino",

    -- Contact point
    ["sul-pont"]            = "Sul Ponticello",
    ["pont"]                = "Sul Ponticello",
    ["to-sul-pont"]         = "Sul Ponticello",
    ["sul-tasto"]           = "Sul Tasto",
    ["tasto"]               = "Sul Tasto",
    ["flautando"]           = "Flautando",
    ["ord"]                 = "Naturale",
    ["ordinario"]           = "Naturale",
    ["natural"]             = "Naturale",
    ["normal"]              = "Naturale",

    -- String
    ["sul-c"]               = "Sul C",
    ["sul-g"]               = "Sul G",
    ["legato-sul-c"]        = "Sul C",
    ["legato-sul-g"]        = "Sul G",

    -- Vibrato
    ["vibrato-molto"]       = "Molto Vibrato",
    ["to-vib"]              = "Molto Vibrato",
    ["non-vibrato"]         = "Non Vibrato",
    ["nonvib"]              = "Non Vibrato",
    ["nv"]                  = "Non Vibrato",
}

-- Name to marking, for an articulation with no icon. The longest word that matches wins, so
-- "staccatissimo" is not read as "staccato".
export.byName = {
    { "staccatissimo", "Staccatissimo" },
    { "spiccato",      "Staccatissimo" },
    { "staccato",      "Staccato" },
    { "stacc",         "Staccato" },
    { "tenuto",        "Tenuto" },
    { "portato",       "Portato" },
    { "marcato",       "Marcato" },
    { "accent",        "Accent" },
    { "sforzato",      "Accent" },
    { "sfz",           "Accent" },
    { "whole tone trill", "Trills Major" },
    { "wholetone trill",  "Trills Major" },
    { "whole step trill", "Trills Major" },
    { "major trill",   "Trills Major" },
    { "trill maj",     "Trills Major" },
    { "half tone trill", "Trills Minor" },
    { "half step trill", "Trills Minor" },
    { "trill",         "Trills Minor" },
    { "measured tremolo", "Tremolo Measured" },
    { "tremolo measured", "Tremolo Measured" },
    { "fingered tremolo", "Tremolo Fingered" },
    { "tremolo fingered", "Tremolo Fingered" },
    { "tremolo",       "Tremolo" },
    { "trem",          "Tremolo" },
    { "snap",          "Snap Pizzicato" },
    { "bartok",        "Snap Pizzicato" },
    { "pizzicato",     "Pizz." },
    { "pizz",          "Pizz." },
    { "col legno",     "Col Legno" },
    { "con sordino",   "Con Sordino" },
    { "con sord",      "Con Sordino" },
    { "sul ponticello", "Sul Ponticello" },
    { "sul pont",      "Sul Ponticello" },
    { "sul tasto",     "Sul Tasto" },
    { "flautando",     "Flautando" },
    { "harmonic",      "Harmonic" },
    { "glissando",     "Glissando" },
    { "gliss",         "Glissando" },
    { "falloff",       "Falloff" },
    { "doit",          "Doit" },
    { "scoop",         "Scoop" },
    { "plop",          "Plop" },
    { "non vibrato",   "Non Vibrato" },
    { "non vib",       "Non Vibrato" },
    { "legato",        "Slur" },
    { "arco",          "Arco" },
    { "ordinario",     "Naturale" },
    { "senza sord",    "Senza Sordino" },
    { "up bow",        "Up Bow" },
    { "down bow",      "Down Bow" },
    -- Last, so a name saying more than the vibrato -- "Legato - No Vib." -- is read for
    -- the rest of what it says.
    { "no vib",        "Non Vibrato" },
    { "molto vib",     "Molto Vibrato" },
}

-- A name as words: lower case, with anything between them that is not a letter or a digit
-- made one space, so "Whole-Step Trill", "trill_maj" and "Legato - No Vib." read the way
-- they are said.
local function wordsOf(name)
    local said = tostring(name or ""):lower():gsub("[^%w]+", " ")
    return said
end

-- The icons' own words, for a name with no icon: "Portamento", "Fall" or "Sul C" says what
-- an icon would have. Longest first, so "pizz bartok" is read before "pizz"; built once,
-- the tab asking every frame.
local iconWords
local function iconWordsInOrder()
    if not iconWords then
        iconWords = {}
        for icon, marking in pairs(export.byIcon) do
            iconWords[#iconWords + 1] = { wordsOf(icon), marking }
        end
        table.sort(iconWords, function(a, b)
            if #a[1] ~= #b[1] then return #a[1] > #b[1] end
            return a[1] < b[1]
        end)
    end
    return iconWords
end

-- The marking an articulation looks like it is for, or nil where nothing says.
--
-- The icon first, then the name: the phrases above anywhere in it, then an icon's word as a
-- word of its own -- whole, because the icons have short ones, and "ord" is in "chord".
--
-- Nil rather than a guess: an articulation the map has nothing to say about is better left
-- empty than pointed at the wrong marking, which somebody then has to notice and undo.
function export.guessFor(icon, name)
    if icon and export.byIcon[icon] then return export.byIcon[icon], "icon" end
    local said = wordsOf(name)
    if said ~= "" then
        for _, pair in ipairs(export.byName) do
            if said:find(pair[1], 1, true) then return pair[2], "name" end
        end
        local padded = " " .. said .. " "
        for _, pair in ipairs(iconWordsInOrder()) do
            if padded:find(" " .. pair[1] .. " ", 1, true) then return pair[2], "name" end
        end
    end
    return nil
end

return export
