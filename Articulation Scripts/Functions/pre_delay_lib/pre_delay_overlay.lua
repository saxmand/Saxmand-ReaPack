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
--   overlay:setDelayMap({ ["Art"] = 300 })       -- provide delay map
--   overlay:setColors(0xFFFFFFFF, 0xFFFFFFFF)    -- optional
--   overlay:tick()                               -- call every frame
--   overlay:destroy()                            -- on shutdown

local CanvasLib         = require("pre_delay_lib.midi_editor_canvas")
local Watcher           = require("pre_delay_lib.midi_editor_state_watcher")
local Bounds            = require("pre_delay_lib.midi_editor_bounds")

-- ---------------------------------------------------------------------------

local PreDelayOverlay   = {}
PreDelayOverlay.__index = PreDelayOverlay

-- What an empty second number stands for, filter by filter: the same as the generator
-- fills in, so a band given one end reaches as far here as it does in the script.
local CEILING = {
  FilterChannel = 16, FilterPitch = 127, FilterVelocity = 127,
  FilterInterval = 127, FilterSpeed = 127, FilterCount = 127,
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

-- Whether one row takes a note, asked as the generated script asks it.
--
-- note is what the script knows as the note arrives: its pitch, velocity and channel as
-- written (chan counted from 0, as in the item), the pitch of the note before it (lastPitch,
-- nil for the first), how far it starts after the last one ended (gap, nil for the first),
-- how many milliseconds after the last one started it does (speed; the first is measured
-- from 0, as the script measures it), and how many notes are down, itself included (count).
function PreDelayOverlay.takes(art, note)
  local passes = PreDelayOverlay.passes
  local Position = art.Position
  local sustainPedal = false
  local gap, last_pitch, pitch = note.gap, note.lastPitch, note.pitch
  if not ((not Position or Position == "Any" or Position == "")
      or (Position == "First" and (not gap or (gap < 0 and not sustainPedal)))
      or (Position == "Repeated" and (last_pitch and last_pitch == pitch and (gap >= 0 or sustainPedal)))
      or (Position == "First+Repeated" and ((not gap or (gap <= 0 and not sustainPedal)) or (last_pitch and last_pitch == pitch and (gap >= 0 or sustainPedal))))
      or (Position == "Legato" and (last_pitch and last_pitch ~= pitch and (gap >= 0 or sustainPedal)))) then
    return false
  end
  -- interval. Not asked of a row that is only for the first note of a phrase, and only of
  -- that row: the script leaves the test out where the row's Position is First. A row for
  -- First+Repeated is asked it on a first note too -- it used to be let off, as if it were
  -- First, and so took a first note the script turns away.
  if Position ~= "First" and not PreDelayOverlay.intervalPasses(art, last_pitch, pitch) then
    return false
  end
  -- speed
  if note.speed and not passes(art, "FilterSpeed", note.speed) then return false end
  -- velocity, pitch and channel: as the note was written, which is what the script is
  -- handed. The channel counts from 0 here and from 1 in the table.
  if not (passes(art, "FilterVelocity", note.vel)
      and passes(art, "FilterPitch", pitch)
      and passes(art, "FilterChannel", note.chan + 1)) then
    return false
  end
  -- count
  return passes(art, "FilterCount", note.count)
end

-- The delay an articulation's rows give a note, or nil for none.
--
-- The rows are its own row and the lanes under it, in order, and the script tries them in
-- that order: the first that takes the note runs and every row after it is shut out
-- (filterLane). So the first row that takes the note is the answer, and a row that takes
-- it with no Delay means no delay, whatever the rows after it would have said. The last
-- row to take it used to win, which drew a later row's delay wherever two rows matched.
function PreDelayOverlay.delayFor(rows, note)
  for _, row in ipairs(rows) do
    if PreDelayOverlay.takes(row, note) then return tonumber(row.Delay) end
  end
  return nil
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
    --[[ local chan, pitch, text = tostring(evtype):match('NOTE (%d+) (%d+) text "(.+)"$')
    if chan and pitch and text then
      text_by_ppq_pitch[ppq .. "_" .. chan .. "_" .. pitch] = text
    end ]]

    local eventType, channel, pitch, articulation = evtype:match('(%S+) (%d+) (%d+) text%s+"?([^"]+)"?')
    if eventType == "NOTE" and tonumber(channel) and tonumber(ppq) and tonumber(pitch) then
      text_by_ppq_pitch[ppq .. "_" .. channel .. "_" .. pitch] = articulation
    end

    ti = ti + 1
  end

  function split_exact(str, sep)
    if not str then return {} end
    sep = sep or " / "
    local t = {}
    local pattern = "(.-)" .. sep:gsub("(%p)", "%%%1") -- escape special chars
    local last_end = 1
    local s, e, cap = str:find(pattern, 1)
    while s do
      table.insert(t, cap)
      last_end = e + 1
      s, e, cap = str:find(pattern, last_end)
    end
    table.insert(t, str:sub(last_end))

    if t[#t] == "" then t[#t] = nil end

    return t
  end

  -- Pass 2: notes
  local used = 0

  local last_pitch, last_chan, last_endppq, last_startppq, last_vel
  -- Where each note that is still down ends, for the count.
  local down_ends = {}
  for i = 0, notecnt - 1 do
    -- add sustain pedal
    local ok, selected, muted, startppq, endppq, chan, pitch, vel = reaper.MIDI_GetNote(take, i)
    if ok and not muted then
      local note_x              = bounds:notePPQToPixelX(startppq)
      local top, bottom, in_fov = bounds:notePixelPosition(pitch)

      -- How many notes are down as this one starts, itself included. The script counts one
      -- up at every note on and one down at every note off, so it is the notes that have
      -- started and not yet ended; one that ends where this one starts has let go first.
      -- This used to go up where a note overlapped the one before and down where it did
      -- not, and so counted notes played one after another 1, 0, -1 ... where the script
      -- counts 1 each.
      local still_down = {}
      for _, ends in ipairs(down_ends) do
        if ends > startppq then still_down[#still_down + 1] = ends end
      end
      still_down[#still_down + 1] = endppq
      down_ends = still_down
      local count = #down_ends

      if note_x and top and in_fov then
        local text = text_by_ppq_pitch[startppq .. "_" .. chan .. "_" .. pitch]
        local arts = split_exact(text)
        local delay_ms

        if #arts > 0 then
          local note = {
            pitch = pitch, vel = vel, chan = chan, count = count,
            lastPitch = last_pitch,
            gap = last_endppq and
              math.floor((reaper.MIDI_GetProjTimeFromPPQPos(take, last_endppq) - reaper.MIDI_GetProjTimeFromPPQPos(take, startppq)) * 1000) + max_time_to_reset_legato or nil,
            -- Rounded, as the script rounds it. The script measures the first note from 0,
            -- which is where its last note on starts out, so the first note is as far from
            -- the start of the project as it is; left out, it was let through every row.
            speed = math.floor((reaper.MIDI_GetProjTimeFromPPQPos(take, startppq) -
              (last_startppq and reaper.MIDI_GetProjTimeFromPPQPos(take, last_startppq) or 0)) * 1000 + 0.5),
          }
          -- One part of the text for each layer, in order. A layer whose row has no Delay
          -- leaves the one before it standing, as the script's delay variable does.
          for _, a in ipairs(arts) do
            local rows = self.delay_map[a]
            local delay = rows and PreDelayOverlay.delayFor(rows, note)
            if delay then delay_ms = delay end
          end
        end
        if delay_ms then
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
        end
      end
      last_pitch = pitch
      last_chan = chan
      last_vel = vel
      last_endppq = endppq
      last_startppq = startppq
    end
  end

  for idx = used + 1, self._pool_size do self:_hidePair(idx) end
  self._pool_size = math.max(self._pool_size, used)
end

return PreDelayOverlay
