-- @noindex
-- Popup (at the mouse) listing the articulations of the focused item's
-- Instrument X instrument. Click a name to toggle it on the selected notes of every
-- editable item in the active MIDI editor, on the notes whose own instrument has that
-- articulation (added to all of them, or removed when all of them have it). Writes
-- REAPER notation: native articulations/ornaments where they exist, slur phrases for
-- Slur on consecutive notes, text "A / B" for the rest. The Background Server mirrors
-- it live.

local r = reaper
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "Functions/instrument_x_core.lua")

-- Held back until the link is part of a release. The action is not in the package that
-- ships, so nothing can reach this there; it is asked here as well so that the one
-- answer in the core is the only thing that has to change when it does ship.
if not C.is_enabled() then return end

local ed = r.MIDIEditor_GetActive()
local active = ed and r.MIDIEditor_GetTake(ed)
if not (active and r.ValidatePtr2(0, active, "MediaItem_Take*")) then
  r.MB("Open a MIDI editor and select some notes.", "IX Link", 0)
  return
end
pcall(C.ensure_notation)   -- old projects: older notation meaning / the other style
local mode = C.untagged_mode()

-- every editable take in the editor, the focused one first. Follows the MIDI
-- editor's "Options: Draw and edit CC events on all tracks" (40874): off =
-- only the focused instrument's (track's) items
local all_tracks = r.GetToggleCommandStateEx(32060, 40874) == 1
local focus_track = r.GetMediaItemTake_Track(active)
local takes, seen_take = {}, {}
local function add_take(tk)
  if tk and not seen_take[tk] and r.ValidatePtr2(0, tk, "MediaItem_Take*") and r.TakeIsMIDI(tk)
     and (all_tracks or r.GetMediaItemTake_Track(tk) == focus_track) then
    seen_take[tk] = true
    takes[#takes + 1] = tk
  end
end
add_take(active)
if r.MIDIEditor_EnumTakes then
  local i = 0
  while true do
    local tk = r.MIDIEditor_EnumTakes(ed, i, true)
    if not tk then break end
    add_take(tk)
    i = i + 1
  end
end

-- per track: its Instrument X link and that instrument's articulations
local tinfo = {}
local function info_of(track)
  local inf = tinfo[track]
  if not inf then
    local ixname = C.get_link(track)
    local vocab = C.get_vocab(ixname)
    inf = { track = track, ixname = ixname, vocab = vocab, vmap = C.vocab_map(vocab), takes = {} }
    tinfo[track] = inf
  end
  return inf
end

-- selected notes with their current state (from their notation events)
local notes = {}
local n_takes, n_tracks = 0, 0
for _, take in ipairs(takes) do
  local track = r.GetMediaItemTake_Track(take)
  local inf = info_of(track)
  local _, _, _, nt = r.MIDI_CountEvts(take)
  local nmap = {}
  for t = 0, nt - 1 do
    local ok, _, _, ppq, typ, msg = r.MIDI_GetTextSysexEvt(take, t)
    if ok and typ == 15 then
      local ch, p = msg:match("^NOTE%s+(%d+)%s+(%d+)")
      if ch then nmap[C.round(ppq) .. "|" .. ch .. "|" .. p] = msg end
    end
  end
  local idx = r.MIDI_EnumSelNotes(take, -1)
  local any = false
  while idx ~= -1 do
    local _, _, _, sp, _, ch, p = r.MIDI_GetNote(take, idx)
    ch, p, sp = math.floor(ch), math.floor(p), C.round(sp)
    local msg = nmap[sp .. "|" .. ch .. "|" .. p]
    local art = C.fields_art(msg and C.parse_notation(msg), mode, inf.vmap)
    local set = {}
    for _, n in ipairs(C.art_split(art)) do set[n] = true end
    notes[#notes + 1] = { take = take, inf = inf, idx = idx, art = art, set = set }
    any = true
    idx = r.MIDI_EnumSelNotes(take, idx)
  end
  if any then
    n_takes = n_takes + 1
    if not inf.counted then inf.counted = true; n_tracks = n_tracks + 1 end
  end
end
local N = #notes

-- the focused item's instrument provides the list
local focus = info_of(r.GetMediaItemTake_Track(active))
local vocab, vmap = focus.vocab, focus.vmap

-- name as a note's own instrument spells it; nil when that instrument does
-- not have it (an instrument whose list is unknown takes any name)
local function name_for(n, name)
  local l = name:lower()
  for k in pairs(n.set) do if k:lower() == l then return k end end   -- already on the note
  if #n.inf.vocab == 0 then return name end
  return n.inf.vmap[l]
end

-- give notes their new states (newart_of returns nil = leave the note) and
-- re-render each track's notation
local function commit(label, newart_of)
  local by_track, any = {}, false
  for _, n in ipairs(notes) do
    local a = newart_of(n)
    if a then
      local bt = by_track[n.inf.track]
      if not bt then bt = {}; by_track[n.inf.track] = bt end
      bt[n.take] = bt[n.take] or {}
      bt[n.take][n.idx] = a
      any = true
    end
  end
  if not any then return end
  r.Undo_BeginBlock2(0)
  for track, want in pairs(by_track) do
    local inf = tinfo[track]
    C.render_track(track, mode, inf.vmap, want)
  end
  r.Undo_EndBlock2(0, "IX Link: " .. label, -1)
end

local function with_names(n, fn)
  local names = {}
  if n.art ~= "!" then for k in pairs(n.set) do names[#names + 1] = k end end
  fn(names)
  return C.art_join(names)
end

local function toggle(name)
  local elig, all = 0, true
  for _, n in ipairs(notes) do
    local own = name_for(n, name)
    if own then
      elig = elig + 1
      if not n.set[own] then all = false end
    end
  end
  if elig == 0 then return end
  commit((all and "remove " or "add ") .. name, function(n)
    local own = name_for(n, name)
    if not own then return nil end
    return with_names(n, function(names)
      if all then
        for i = #names, 1, -1 do if names[i] == own then table.remove(names, i) end end
      else
        -- either-or sets (playing technique, bow position, mute, trill):
        -- adding one removes the others of its set
        local rivals = C.exclusive_rivals(own)
        for i = #names, 1, -1 do if rivals[names[i]:lower()] then table.remove(names, i) end end
        if not n.set[own] then names[#names + 1] = own end
      end
    end)
  end)
end

-- counts
local n_auto, n_none = 0, 0
for _, n in ipairs(notes) do
  if n.art == "!" then n_auto = n_auto + 1 elseif n.art == "=" then n_none = n_none + 1 end
end
-- how many selected notes have / could have a name
local function tally(name)
  local c, elig = 0, 0
  for _, n in ipairs(notes) do
    local own = name_for(n, name)
    if own then
      elig = elig + 1
      if n.set[own] then c = c + 1 end
    end
  end
  return c, elig
end

local entries = {}
local function add(e) entries[#entries + 1] = e end
local where = ""
if n_takes > 1 then
  where = (" in %d items"):format(n_takes) .. (n_tracks > 1 and (" / %d instruments"):format(n_tracks) or "")
end
add({ label = focus.ixname and ("Instrument X: " .. C.display_name(focus.ixname) .. " · " .. N .. " note" .. (N == 1 and "" or "s")
                                .. " selected" .. where)
                            or "Track not linked (IX Link - Setup menu)", grayed = true })
if N == 0 then
  add({ label = "Select notes first", grayed = true })
  C.popup(entries)
  return
end
if n_tracks > 1 then
  add({ label = "(each name goes to the notes whose instrument has it)", grayed = true })
end
add({ sep = true })
add({ label = "Auto (Smart Articulations)" .. ((n_auto > 0 and n_auto < N) and ("   " .. n_auto .. "/" .. N) or ""),
      checked = n_auto == N,
      fn = function()
        commit(n_auto == N and "fix (no articulations)" or "auto articulations",
               function() return n_auto == N and "=" or "!" end)
      end })
add({ label = "None (fixed, no articulations)" .. ((n_none > 0 and n_none < N) and ("   " .. n_none .. "/" .. N) or ""),
      checked = n_none == N,
      fn = function() commit("no articulations", function() return "=" end) end })
add({ sep = true })

-- the focused instrument's names first, then any other names on the notes
local listed = {}
local function name_entry(name)
  listed[name:lower()] = true
  local c, elig = tally(name)
  add({ label = name .. ((c > 0 and c < elig) and ("   " .. c .. "/" .. elig) or "")
                     .. ((elig < N and elig > 0) and ("   (" .. elig .. " of " .. N .. " notes)") or ""),
        checked = elig > 0 and c == elig, grayed = elig == 0,
        fn = elig > 0 and function() toggle(name) end or nil })
end
for _, name in ipairs(vocab) do name_entry(name) end
local extra, seen_extra = {}, {}
for _, n in ipairs(notes) do
  for k in pairs(n.set) do
    if not listed[k:lower()] and not seen_extra[k:lower()] then
      seen_extra[k:lower()] = true
      extra[#extra + 1] = k
    end
  end
end
table.sort(extra)
if #vocab == 0 then
  add({ label = "(articulation list unknown — click this track once in Instrument X)", grayed = true })
end
if #extra > 0 then
  add({ sep = true })
  for _, name in ipairs(extra) do name_entry(name) end
end
add({ sep = true })
add({ label = "Other name…", fn = function()
  local ok, v = r.GetUserInputs("IX Link", 1, "Articulation name (toggle):,extrawidth=120", "")
  if ok and v ~= "" then toggle(vmap[v:lower()] or v) end
end })
add({ label = "Clear Instrument X articulations from selected notes", fn = function()
  commit("clear articulation text", function() return mode == "auto" and "!" or "=" end)
end })

C.popup(entries)
