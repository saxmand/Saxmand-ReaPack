-- @noindex
-- @author Ben 'Talagan' Babut
-- @license MIT
-- @description PreDelayOverlay
-- Renders pre-delay indicators on the MIDI Editor for each articulated note.
-- For each note with a known delay, draws:
--   - A 1px horizontal line at mid-height, going left by delay_ms
--   - A 1px vertical bar at the delay position, note row height
--
-- Usage:
--   local overlay = PreDelayOverlay.new()       -- starts dormant
--   overlay:setME(me)                            -- attach to a MIDI Editor
--   overlay:setDelayMap(map)                     -- the reader's delay model (see delays below)
--   overlay:setColors(0xFFFFFFFF, 0xFFFFFFFF)    -- optional
--   overlay:tick()                               -- call every frame
--   overlay:destroy()                            -- on shutdown

local CanvasLib         = require("pre_delay_lib.midi_editor_canvas")
local Watcher           = require("pre_delay_lib.midi_editor_state_watcher")
local Bounds            = require("pre_delay_lib.midi_editor_bounds")

-- ---------------------------------------------------------------------------

local PreDelayOverlay   = {}
PreDelayOverlay.__index = PreDelayOverlay

-- Which layers a note's text names, and which of them are on show, is the dynamic layers'
-- question, and the surfaces already ask it of dynamic_layers. Asked lazily: the module is
-- only needed once there is a note to read.
local dynamic_layers
local function layersModule()
  dynamic_layers = dynamic_layers or require("dynamic_layers")
  return dynamic_layers
end

-- A part of a note's text that names a live articulation, which is not one of the layers'
-- entries and is taken out before they are counted off -- as the script and
-- change_articulation both do. Without the module nothing is taken out.
local live_articulations
local function isLivePart(part)
  if live_articulations == nil then
    local ok, module = pcall(require, "live_articulations")
    live_articulations = ok and module or false
  end
  return live_articulations and live_articulations.nameFromNote(part) ~= nil or false
end

-- What an empty second number stands for, filter by filter: the same as the generator
-- fills in, so a band given one end reaches as far here as it does in the script.
local CEILING = {
  FilterChannel = 16, FilterPitch = 127, FilterVelocity = 127,
  FilterInterval = 127, FilterSpeed = 127, FilterCount = 127,
  -- Milliseconds, and the generator's own: a Within or Outside length with one end given
  -- reaches four seconds.
  FilterLength = 4000,
}

-- Whether one filter of a row takes a value, read the way the generated script reads it.
-- A row with no number for the filter takes everything.
--
-- Outside is everything but the band: below its bottom OR above its top. Tested with AND,
-- as it was, it asked for both at once, which no value is, and a row set to Outside never
-- showed its delay. Within with one end given reaches the ceiling, as in the script.
function PreDelayOverlay.passes(art, key, value)
  local a = tonumber(art[key])
  if not a then return true end
  local b = tonumber(art[key .. "2"]) or CEILING[key] or 127
  local kind = art[key .. "Type"]
  if kind == nil or kind == "" or kind == "Fixed" then return value == a end
  if kind == "Minimum" then return value >= a end
  if kind == "Maximum" then return value <= a end
  if kind == "Within" then return value >= a and value <= b end
  if kind == "Outside" then return value < a or value > b end
  return false
end

-- The interval filter, for a note whose note before it was at lastPitch.
--
-- The first note has no note before it, and the script does not let it through every row:
-- a row asking for at least some distance -- Minimum, or Within, whose bottom is one --
-- turns it away, and the rest take it (previousIntervalNote < 0 || ... in the script).
-- Passed everywhere, as it was, the first note could be drawn with a row the script does
-- not give it.
function PreDelayOverlay.intervalPasses(art, lastPitch, pitch)
  if lastPitch then
    return PreDelayOverlay.passes(art, "FilterInterval", math.abs(lastPitch - pitch))
  end
  if not tonumber(art.FilterInterval) then return true end
  local kind = art.FilterIntervalType
  return kind ~= "Minimum" and kind ~= "Within"
end

-- The four places in a phrase a row can ask for. Any other value is no test at all, which
-- is what the generator makes of it.
local function testsPosition(row)
  local p = row.Position
  return p == "Legato" or p == "First" or p == "Repeated" or p == "First+Repeated"
end

-- An articulation that is one First row and no lanes ("Force First"). The generator makes
-- no test of its First: every note of the articulation is made the first of a phrase, and
-- takes the row wherever it falls.
local function forcesFirst(rows)
  return #rows == 1 and rows[1].Position == "First"
end

-- Whether a row keeps the note's place in the phrase for the next note: any row with a
-- Position, except one for the later notes of a chord.
local function keepsPosition(row)
  local p = row.Position
  if p == nil or p == "" then return false end
  local count = tonumber(row.FilterCount)
  return count == nil or count < 2
end

-- A row for the later notes of a chord.
local function forChordNotes(row)
  local count = tonumber(row.FilterCount)
  return count ~= nil and count >= 2
end

-- A row that marks its note as the legato line a chord's later notes are measured against.
local function holdsLegato(row)
  local count = tonumber(row.FilterCount)
  return count ~= nil and count < 2 and row.Position ~= nil and row.Position ~= ""
end

-- The Position test, asked exactly as the script asks it.
--
-- note.position is what the script keeps about the notes before: previous is the pitch of
-- the last note kept (-1 for none; which notes are kept, see decideRows), held whether that
-- note is still down, and apart how many milliseconds after the last kept note ENDED this
-- one starts -- only kept notes move that, so a note of an articulation with no Position
-- does not end a phrase or begin one. note.maxLegato is the script's "Max time to reset
-- legato".
--
-- The sustain pedal is not read: it only counts where the instrument's "sustain pedal
-- forces legato" is on.
local function positionPasses(position, note)
  if not testsPosition({ Position = position }) then return true end
  local p = note.position or {}
  local previous = p.previous or -1
  local held = p.held == true
  local apart = p.apart or math.huge
  local max = note.maxLegato or 0
  local first = not held and apart > max
  local repeated = previous == note.pitch and apart < max
  if position == "First" then return first end
  if position == "Legato" then
    return previous >= 0 and previous ~= note.pitch and (held or apart < max)
  end
  if position == "Repeated" then return repeated end
  return first or repeated -- First+Repeated
end

-- Whether one row takes a note, asked as the generated script asks it.
--
-- note is what the script knows as the note arrives: its pitch, velocity and channel as
-- written (chan counted from 0, as in the item), the pitch of the note before it
-- (lastPitch, nil for the first), its place in the phrase (see positionPasses), how many
-- milliseconds after the last one started it does (speed; the first is measured from 0, as
-- the script measures it), how many notes are down, itself included (count), how long it
-- turned out to be (length, in milliseconds; nil where that is not known, which no length
-- filter applies to), and the note a legato row marked for the later notes of a chord
-- (usingLegato, -1 for none).
--
-- forced: the row is a First with no lanes under it, which asks nothing of where the note
-- falls (see forcesFirst).
function PreDelayOverlay.takes(art, note, forced)
  local passes = PreDelayOverlay.passes
  local Position = art.Position
  if not forced and not positionPasses(Position, note) then return false end
  -- interval. Not asked of a row that is only for the first note of a phrase, and only of
  -- that row: the script leaves the test out where the row's Position is First. A row for
  -- First+Repeated is asked it on a first note too.
  if Position ~= "First" and not PreDelayOverlay.intervalPasses(art, note.lastPitch, note.pitch) then
    return false
  end
  -- speed
  if note.speed and not passes(art, "FilterSpeed", note.speed) then return false end
  -- length, where it is known
  if note.length and not passes(art, "FilterLength", note.length) then return false end
  -- velocity, pitch and channel: as the note was written, which is what the script is
  -- handed. The channel counts from 0 here and from 1 in the table.
  if not (passes(art, "FilterVelocity", note.vel)
      and passes(art, "FilterPitch", note.pitch)
      and passes(art, "FilterChannel", note.chan + 1)) then
    return false
  end
  -- count. A row with a Position asks it against the legato line too: an Any row is for a
  -- note played over a legato line that is another note, the rest for a note with no line
  -- under it or the count it asks for.
  if tonumber(art.FilterCount) then
    local counted = passes(art, "FilterCount", note.count)
    if Position ~= nil then
      local line = note.usingLegato or -1
      if Position == "Any" then
        counted = line >= 0 and line ~= note.pitch and counted
      else
        counted = line == -1 or counted
      end
    end
    if not counted then return false end
  end
  return true
end

-- The delay an articulation's rows give a note, or nil for none.
--
-- The rows are its own row and the lanes under it, in order, and the script tries them in
-- that order: the first that takes the note runs and every row after it is shut out
-- (filterLane). So the first row that takes the note is the answer, and a row that takes
-- it with no Delay means no delay, whatever the rows after it would have said. The last
-- row to take it used to win, which drew a later row's delay wherever two rows matched.
function PreDelayOverlay.delayFor(rows, note)
  local forced = forcesFirst(rows)
  for _, row in ipairs(rows) do
    if PreDelayOverlay.takes(row, note, forced) then return tonumber(row.Delay) end
  end
  return nil
end

-- The row of an articulation's group a note goes to (nil for none), and whether the group
-- keeps the note's place in the phrase.
--
-- A lone row with a Position test keeps every note of its articulation, whether the test
-- let the note through or not -- it is the only row there is, and a Legato row that kept
-- only the notes it let through would never let one through. A lone Any row keeps the
-- notes it takes, and so does a lone First, which is no test (see forcesFirst).
--
-- A group with lanes where a row asks a Position keeps every note too, whichever row took
-- it, or none -- but not a note a row for the later notes of a chord took. Kept only where
-- the row that ran keeps it, a lane with no Position under a Legato row took the first note
-- and kept nothing, and the Legato row never played. A group whose rows only say Any keeps
-- a note where the row that ran keeps it.
function PreDelayOverlay.decideRows(rows, note)
  local forced = forcesFirst(rows)
  local took
  for _, row in ipairs(rows) do
    if PreDelayOverlay.takes(row, note, forced) then took = row; break end
  end
  local keeps = false
  if #rows > 1 then
    local asks = false
    for _, row in ipairs(rows) do
      if testsPosition(row) then asks = true end
    end
    if asks then
      keeps = not (took ~= nil and forChordNotes(took))
    else
      keeps = took ~= nil and keepsPosition(took)
    end
  elseif rows[1] and keepsPosition(rows[1]) then
    keeps = (testsPosition(rows[1]) and not forced) or took ~= nil
  end
  return took, keeps
end

--------------------------------------------------------------------------------
-- Which articulation each layer gives a note
--------------------------------------------------------------------------------

-- A note's text in its parts, " / " between them, with a live articulation's taken out.
local function splitText(str)
  if not str then return {} end
  local t, last_end = {}, 1
  local s, e, cap = str:find("(.-) / ", 1)
  while s do
    t[#t + 1] = cap
    last_end = e + 1
    s, e, cap = str:find("(.-) / ", last_end)
  end
  t[#t + 1] = str:sub(last_end)
  if t[#t] == "" then t[#t] = nil end
  local parts = {}
  for _, part in ipairs(t) do
    if not isLivePart(part) then parts[#parts + 1] = part end
  end
  return parts
end

-- A layer's name as it was typed, joins and all, which is what tells two faces of one set
-- apart. The same answer change_articulation gives.
local function nameOf(layerInfo)
  return function(number)
    local info = layerInfo and (layerInfo[number] or layerInfo[tostring(number)])
    local name = info and info.name
    if type(name) == "string" and name ~= "" then return name end
    return "Layer " .. number
  end
end

-- The layers as dynamic_layers wants them: by the Creator's number, with what they hold.
local function layerList(model)
  local list = {}
  for li, layer in ipairs(model.layers or {}) do
    list[li] = { number = layer.number or li, articulations = layer.names or {} }
  end
  return list
end

-- The reader's map as the overlay works with it.
--
-- The reader hands over the layers (see artsFromMap). An older one handed over rows by
-- articulation name alone, with nothing to say which layer a name is in; read that way,
-- each part of a note's text is taken as a layer of its own holding just that name.
local function modelFor(map, parts)
  if map and map.layers then return map end
  local layers = {}
  for i, part in ipairs(parts or {}) do
    layers[i] = { number = i, names = { part }, rows = { (map or {})[part] } }
  end
  return { layers = layers, lengthWindow = 0 }
end

-- Where a note's text puts each layer, as places counted from one, one for every layer.
--
-- The text names only the layers on show, in order, so which layer a part belongs to
-- depends on what the parts before it chose: that is dynamic_layers.readParts, which the
-- surfaces read a note's text with too. A layer the text does not name stands where the
-- script leaves it -- on its first articulation, or off for a switch the text gives an
-- empty part.
function PreDelayOverlay.readText(model, text)
  local parts = splitText(text)
  model = modelFor(model, parts)
  local layers = layerList(model)
  local indexOf = {}
  for li, layer in ipairs(layers) do indexOf[layer.number] = li end
  local selected, shown = layersModule().readParts(layers, parts, model.layerInfo,
    function(number, part)
      local layer = model.layers[indexOf[number]]
      for place, name in ipairs(layer and layer.names or {}) do
        if name == part then return place end
      end
      return nil
    end, nameOf(model.layerInfo))
  local places = {}
  for li, layer in ipairs(layers) do
    local place = selected[layer.number]
    if not place then
      place = (shown[layer.number] and #layer.articulations == 1) and 2 or 1
    end
    places[li] = place
  end
  return places, model
end

-- Which layers a note's places put on show: the rule the script decides by, so a layer
-- the arrangement hides gives the note nothing (see the generator's emitLayerShown).
local function shownFor(model, places)
  local layers = layerList(model)
  local selected = {}
  for li, layer in ipairs(layers) do selected[layer.number] = places[li] end
  return layersModule().visible(layers, selected, model.layerInfo, nameOf(model.layerInfo))
end

-- What each text reads as, kept for as long as its map is. A take says the same few texts
-- over and over, and the whole take is played through again every time the view moves, so
-- reading each one afresh would ask the layers the same question thousands of times.
local readingsFor = setmetatable({}, { __mode = "k" })
local function readingsOf(map)
  if type(map) ~= "table" then return {} end
  local readings = readingsFor[map]
  if not readings then
    readings = {}
    readingsFor[map] = readings
  end
  return readings
end

--------------------------------------------------------------------------------
-- The take, played through
--------------------------------------------------------------------------------

-- The delay the script gives each note of a take, in the order the notes start: a number
-- of milliseconds (positive early, negative late), or nil for none.
--
-- notes are { on = seconds, off = seconds, pitch, vel, chan, text } -- text is the note's
-- own articulation text, nil for a note that has none. They are played through what the
-- script keeps from one note to the next: the last note a Position row kept and when the
-- last kept note ended, the notes down, the note before for the interval, when the last
-- note was played for the speed, the legato line a chord is measured against, and which
-- articulation the sliders are on.
--
-- opts.maxLegato is the script's "Max time to reset legato" in milliseconds;
-- opts.usesLast its "Notes with no articulation uses last", under which a note with no
-- text is played as the articulation the last one was -- without it such a note is not
-- delayed at all; opts.chosen what each layer is on before the take starts (places from
-- 0, as the server keeps them), for the notes with no text ahead of every named one.
function PreDelayOverlay.delays(map, notes, opts)
  opts = opts or {}
  local maxLegato = tonumber(opts.maxLegato) or 0
  local window = map and map.layers and tonumber(map.lengthWindow) or 0

  local st = {
    previous = -1, current = -1, offTime = -10000000, lastOn = 0, count = 0,
    usingLegato = -1, kept = {},
  }
  local lastPitch

  -- A note's text read onto the layers, and which of them that puts on show. The places
  -- are shared by every note with the same text, so nothing below may change them.
  local readings = readingsOf(map)
  local function reading(text)
    local r = readings[text]
    if not r then
      local places, model = PreDelayOverlay.readText(map, text)
      r = { places = places, model = model, shown = shownFor(model, places) }
      readings[text] = r
    end
    return r
  end

  -- Where the sliders are: the places the last note gave them, the model they belong to,
  -- and what they put on show (worked out when first asked).
  local sliders, slidersModel, slidersShown
  if opts.chosen and map and map.layers then
    sliders, slidersModel = {}, map
    for li in ipairs(map.layers) do sliders[li] = (tonumber(opts.chosen[li]) or 0) + 1 end
  end

  -- Every note off, in time, and each let go of before a note that starts at or after it.
  -- A note that ends where the next starts has let go first.
  local offs = {}
  for i, n in ipairs(notes) do
    offs[#offs + 1] = { at = n.off, index = i, pitch = n.pitch, chan = n.chan or 0 }
  end
  table.sort(offs, function(a, b)
    if a.at ~= b.at then return a.at < b.at end
    return a.index < b.index
  end)
  local nextOff = 1
  local function letGoBefore(at, index)
    while offs[nextOff] and (offs[nextOff].at < at
        or (offs[nextOff].at == at and offs[nextOff].index < index)) do
      local off = offs[nextOff]
      nextOff = nextOff + 1
      st.count = math.max(0, st.count - 1)
      if st.current == off.pitch then st.current = -1 end
      local slot = off.chan * 128 + off.pitch
      if st.kept[slot] then
        st.kept[slot] = nil
        st.offTime = off.at
      end
      if st.usingLegato == off.pitch then st.usingLegato = -1 end
    end
  end

  local out = {}
  for i, n in ipairs(notes) do
    letGoBefore(n.on, i)
    st.count = st.count + 1

    -- What the note is played as.
    local named = n.text ~= nil and n.text ~= ""
    local places, model, shown
    if named then
      local r = reading(n.text)
      places, model, shown = r.places, r.model, r.shown
      sliders, slidersModel, slidersShown = places, model, shown
    elseif sliders then
      if not opts.usesLast then
        -- A switch goes off for a note that names nothing, and stays off after it.
        local moved
        for li, place in ipairs(sliders) do
          local layer = slidersModel.layers[li]
          if layer and #(layer.names or {}) == 1 and place ~= 2 then
            moved = moved or table.move(sliders, 1, #sliders, 1, {})
            moved[li] = 2
          end
        end
        if moved then sliders, slidersShown = moved, nil end
      end
      slidersShown = slidersShown or shownFor(slidersModel, sliders)
      places, model, shown = sliders, slidersModel, slidersShown
    end

    local lengthMs = math.floor((n.off - n.on) * 1000 + 0.5)
    local note = {
      pitch = n.pitch, vel = n.vel or 100, chan = n.chan or 0, count = st.count,
      lastPitch = lastPitch,
      -- Rounded, as the script rounds it, and measured from 0 for the first note.
      speed = math.floor((n.on - st.lastOn) * 1000 + 0.5),
      -- A note still held when the window runs out is decided as longer than all of it.
      length = window > 0 and (lengthMs <= window and lengthMs or window + 1) or nil,
      position = { previous = st.previous, held = st.current >= 0,
                   apart = (n.on - st.offTime) * 1000 },
      maxLegato = maxLegato,
      usingLegato = st.usingLegato,
    }

    -- Each layer on show, in order, asks the rows of the articulation it is on. A later
    -- layer's delay is written over an earlier one's; a layer whose row has none leaves
    -- the one before it standing.
    local delay, keeps = nil, false
    if places then
      for li, layer in ipairs(model.layers) do
        local rows = shown[layer.number or li] and layer.rows and layer.rows[places[li]]
        if rows then
          local took, layerKeeps = PreDelayOverlay.decideRows(rows, note)
          if took then
            local d = tonumber(took.Delay)
            if d then delay = d end
            if holdsLegato(took) then
              st.usingLegato = n.pitch
              note.usingLegato = n.pitch
            end
          end
          keeps = keeps or layerKeeps
        end
      end
    end

    -- What the rows keep about this note for the next one, once every layer has decided.
    if keeps then
      st.previous, st.current = n.pitch, n.pitch
      st.kept[(n.chan or 0) * 128 + n.pitch] = true
    end
    lastPitch = n.pitch
    st.lastOn = n.on

    -- A note with no articulation of its own plays where it is written, unless it is
    -- played as the last one.
    if not named and not opts.usesLast then delay = nil end
    out[i] = delay
  end
  return out
end

-- A note's text event, as REAPER writes it: NOTE channel pitch text "name". The name is in
-- double quotes normally, in single quotes when it holds a double one, and in backticks
-- when it holds both, as the script reads it.
function PreDelayOverlay.noteText(evtype)
  local eventType, channel, pitch, rest = tostring(evtype):match('^(%S+) (%d+) (%d+) text%s+(.+)$')
  if eventType ~= "NOTE" or not rest then return nil end
  -- Up to its closing quote, which REAPER chose so as not to be in the name.
  local quote = rest:sub(1, 1)
  if quote == '"' or quote == "'" or quote == "`" then
    rest = rest:match("^" .. quote .. "(.-)" .. quote) or rest:sub(2)
  else
    rest = rest:match("^(%S+)") or rest
  end
  if rest == "" then return nil end
  return tonumber(channel), tonumber(pitch), rest
end

function PreDelayOverlay.new()
  local self      = setmetatable({}, PreDelayOverlay)
  self.me         = nil
  self.canvas     = nil
  self.bounds     = nil
  self.watcher    = nil
  self.delay_map  = {}
  self.line_color = 0xFFFFFFFF
  self.bar_color  = 0xFFFFFFFF
  self._h_lines   = {}
  self._v_bars    = {}
  self._pool_size = 0
  self:_forgetPlacesDrawn()
  return self
end

--- Attaches the overlay to a MIDI Editor. Pass nil to detach.
function PreDelayOverlay:setME(me)
  if me == self.me then return end

  -- Tear down previous resources
  if self.watcher then
    self.watcher:implode(); self.watcher = nil
  end
  if self.canvas then
    self.canvas:destroy(); self.canvas = nil
  end
  self.bounds     = nil
  self._h_lines   = {}
  self._v_bars    = {}
  self._pool_size = 0
  self:_forgetPlacesDrawn()
  self.me         = me

  if not me then return end

  -- Set up new resources
  local hwnd_view = reaper.JS_Window_FindChildByID(me, 1001)
  if not hwnd_view or hwnd_view == 0 then hwnd_view = me end

  self.canvas     = CanvasLib.Canvas.new(me)
  self.bounds     = Bounds:new(me)
  self.watcher    = Watcher:new(me, hwnd_view, nil)
  self.watcher.cb = function(reasons) self:_onChange(reasons) end

  self:_refreshFromME()
end

--- Called by the plugin to update the delay map.
function PreDelayOverlay:setDelayMap(map)
  self.delay_map = map or {}
  self:_redraw()
end

--- Sets an optional external callback, called on every state change.
function PreDelayOverlay:setOnChange(cb)
  self._on_change = cb
  if self.watcher then self.watcher.cb = function(r) self:_onChange(r) end end
end

--- Called by the plugin to update overlay colors.
function PreDelayOverlay:setColors(line_color, bar_color)
  self.line_color = line_color or self.line_color
  self.bar_color  = bar_color or self.bar_color
end

--- Main entry point — call every frame from the plugin's defer loop.
function PreDelayOverlay:tick()
  if not self.me then return end
  self.watcher:tick()
  self.canvas:update()
  self:_repairPlayheadTrail()
end

--- Release all resources.
function PreDelayOverlay:destroy()
  self:setME(nil)
end

-- ---------------------------------------------------------------------------
-- Private
-- ---------------------------------------------------------------------------

function PreDelayOverlay:_getOrCreatePair(idx)
  if not self._h_lines[idx] then
    local hl = CanvasLib.VirtualBitmap.new(0, 0, 1, 1)
    self.canvas:attach(hl)
    self._h_lines[idx] = hl
  end
  if not self._v_bars[idx] then
    local vb = CanvasLib.VirtualBitmap.new(0, 0, 1, 1)
    self.canvas:attach(vb)
    self._v_bars[idx] = vb
  end
  return self._h_lines[idx], self._v_bars[idx]
end

function PreDelayOverlay:_hidePair(idx)
  if self._h_lines[idx] then
    self._h_lines[idx]:setPosition(-100, -100)
    self._h_lines[idx].dirty = true
  end
  if self._v_bars[idx] then
    self._v_bars[idx]:setPosition(-100, -100)
    self._v_bars[idx].dirty = true
  end
end

-- ---------------------------------------------------------------------------
-- The playhead's trail
--
-- A composited bitmap is blitted onto the MIDI view each time the view is painted. Moving
-- the playhead is not such a paint: REAPER puts back the column the playhead leaves without
-- one, and with it whatever pixels of a line or a bar stood there. So during playback the
-- lines went dotted wherever the playhead had passed, and a one-pixel bar it landed on went
-- altogether -- until something painted the view (the mouse moving over it did), and they
-- were all back.
--
-- So while the transport moves, the lines and bars the playhead has just crossed are
-- invalidated, and the paint that follows blits them back. Only those: the rest of the view
-- is left alone, and a frame in which the playhead crosses nothing costs nothing.
-- ---------------------------------------------------------------------------

-- How many frames back the trail reaches. REAPER moves its playhead on a clock of its own,
-- so the column it leaves can be put back a frame or two after this last looked; four
-- frames is some 130 ms at 30 a second.
local TRAIL_FRAMES = 4
-- Pixels either side, for the playhead's own width and the two clocks disagreeing.
local TRAIL_MARGIN = 4
-- Frames the playhead's last place is still painted after the transport stops or pauses:
-- taking the playhead away puts its column back as well.
local AFTER_STOP_FRAMES = 6

function PreDelayOverlay:_forgetPlacesDrawn()
  self._marks      = {}
  self._used       = 0
  self._trail      = {}
  self._play_x     = nil
  self._after_stop = 0
end

-- Where the playhead is across the view, in the pixels the notes are put at. The position
-- heard: the furthest back of REAPER's play positions, so a playhead drawn ahead of it is
-- still caught up with, only later.
function PreDelayOverlay:_playheadX()
  local b = self.bounds
  if not (b and b.start_time and b.end_time and b.midi_view_width) then return nil end
  local span = b.end_time - b.start_time
  if not (span > 0) then return nil end
  return (reaper.GetPlayPosition() - b.start_time) / span * b.midi_view_width
end

-- Whether columns x1 up to x2 (not including it) lie in the trail.
local function inTrail(trail, x1, x2)
  for _, seg in ipairs(trail) do
    if x2 > seg.lo - TRAIL_MARGIN and x1 < seg.hi + TRAIL_MARGIN then return true end
  end
  return false
end

--- Called every frame: paints again what the playhead has just crossed.
function PreDelayOverlay:_repairPlayheadTrail()
  local trail = self._trail
  -- Playing or recording; paused is neither, and the playhead stands still.
  local moving = (reaper.GetPlayState() & 1) == 1
  local x = moving and self:_playheadX() or nil
  if x then
    local last = self._play_x
    if last and x >= last - TRAIL_MARGIN then
      -- On from where it was: everything between was crossed.
      trail[#trail + 1] = { lo = math.min(last, x), hi = math.max(last, x) }
    else
      -- Started, or jumped -- a loop, a seek, the view scrolled under it: where it is, and
      -- nothing between. Where it left is the end of the trail's last stretch already.
      trail[#trail + 1] = { lo = x, hi = x }
    end
    self._play_x     = x
    self._after_stop = AFTER_STOP_FRAMES
  elseif self._play_x and self._after_stop > 0 then
    trail[#trail + 1] = { lo = self._play_x, hi = self._play_x }
    self._after_stop = self._after_stop - 1
  else
    self._play_x = nil
    if #trail > 0 then self._trail = {} end
    return
  end
  while #trail > TRAIL_FRAMES do table.remove(trail, 1) end
  self:_paintCrossed(trail)
end

-- Invalidates each line and bar that lies in the trail, the whole of it and only inside
-- the view.
function PreDelayOverlay:_paintCrossed(trail)
  local canvas = self.canvas
  if not canvas then return end
  local hwnd = canvas:getViewHWND()
  local cw, ch = canvas:getSize()
  if not hwnd or not cw or not ch then return end
  local function paint(r)
    if not inTrail(trail, r.x, r.x + r.w) then return end
    local left, right = math.floor(math.max(0, r.x)), math.ceil(math.min(cw, r.x + r.w))
    local top, bottom = math.floor(math.max(0, r.y)), math.ceil(math.min(ch, r.y + r.h))
    if right > left and bottom > top then
      reaper.JS_Window_InvalidateRect(hwnd, left, top, right, bottom, false)
    end
  end
  for i = 1, self._used do
    local mark = self._marks[i]
    if mark then
      paint(mark.line)
      paint(mark.bar)
    end
  end
end

function PreDelayOverlay:_onChange(reasons)
  self:_refreshFromME()
  if self._on_change then self._on_change(reasons) end
end

function PreDelayOverlay:_refreshFromME()
  if not self.me then return end
  local take = reaper.MIDIEditor_GetTake(self.me)
  if not take then return end
  local item = reaper.GetMediaItemTake_Item(take)
  if not item then return end
  local _, chunk = reaper.GetItemStateChunk(item, "", false)
  self.bounds:refresh(chunk)
  self:_redraw()
end

function PreDelayOverlay:_redraw()
  local bounds = self.bounds
  if not bounds or not bounds:isReady() then return end

  local take = bounds.take
  if not take then return end

  local _, notecnt = reaper.MIDI_CountEvts(take)

  -- Pass 1: index notation events by PPQ+chan+pitch
  local text_by_ppq_pitch = {}
  local ti = 0
  while true do
    local ok, _, _, ppq, _, evtype, _ = reaper.MIDI_GetTextSysexEvt(take, ti)
    if not ok then break end
    local channel, pitch, articulation = PreDelayOverlay.noteText(evtype)
    if channel and pitch and tonumber(ppq) then
      text_by_ppq_pitch[ppq .. "_" .. channel .. "_" .. pitch] = articulation
    end
    ti = ti + 1
  end

  -- Pass 2: every note that plays, in the order it starts. All of them, and not only those
  -- in view: what a note is given depends on the notes before it.
  local notes, at = {}, {}
  for i = 0, notecnt - 1 do
    local ok, _, muted, startppq, endppq, chan, pitch, vel = reaper.MIDI_GetNote(take, i)
    if ok and not muted then
      notes[#notes + 1] = {
        on = reaper.MIDI_GetProjTimeFromPPQPos(take, startppq),
        off = reaper.MIDI_GetProjTimeFromPPQPos(take, endppq),
        pitch = pitch, vel = vel, chan = chan,
        text = text_by_ppq_pitch[startppq .. "_" .. chan .. "_" .. pitch],
      }
      at[#notes] = startppq
    end
  end

  -- The script's own settings, which the server reads off it: see the background server.
  local delays = PreDelayOverlay.delays(self.delay_map, notes, {
    maxLegato = tonumber(max_time_to_reset_legato) or 0,
    usesLast = no_articulation_uses_last == true,
    chosen = type(artSelected) == "table" and artSelected or nil,
  })

  -- Pass 3: the lines, for the notes in view.
  local used = 0
  for i, n in ipairs(notes) do
    local delay_ms = delays[i]
    if delay_ms then
      local note_x              = bounds:notePPQToPixelX(at[i])
      local top, bottom, in_fov = bounds:notePixelPosition(n.pitch)
      if note_x and top and in_fov then
        local predelay_px = math.floor(delay_ms / 1000.0 * bounds.ret_zoom)
        local row_h       = math.max(1, math.floor(bottom - top))
        local mid_y       = math.floor(top + row_h / 2)
        -- Where the note actually sounds. A positive delay sends it early, so that is
        -- to the left of where it is written; a negative one sends it late, which is
        -- the same subtraction and lands to the right.
        local bar_x       = note_x - predelay_px
        -- The line runs between the two, whichever way round they are: drawn at a
        -- negative width nothing appeared at all, so a late note had no line.
        local line_w      = math.abs(predelay_px)
        local line_x      = math.min(note_x, bar_x)

        used              = used + 1
        local hl, vb      = self:_getOrCreatePair(used)

        hl.queue          = {}
        hl:setSize(line_w, 1)
        hl:setPosition(line_x, mid_y)
        hl:fillRect(0, 0, line_w, 1, self.line_color)
        hl.dirty = true

        vb.queue = {}
        vb:setSize(1, row_h)
        vb:setPosition(bar_x, math.floor(top))
        vb:fillRect(0, 0, 1, row_h, self.bar_color)
        vb.dirty = true

        -- Where the two were put, for painting them again behind the playhead (see
        -- _repairPlayheadTrail). A bitmap is never narrower than a pixel, so neither is this.
        self._marks[used] = {
          line = { x = line_x, y = mid_y, w = math.max(1, line_w), h = 1 },
          bar  = { x = bar_x, y = math.floor(top), w = 1, h = row_h },
        }
      end
    end
  end

  for idx = used + 1, self._pool_size do self:_hidePair(idx) end
  self._pool_size = math.max(self._pool_size, used)
  self._used = used
end

return PreDelayOverlay
