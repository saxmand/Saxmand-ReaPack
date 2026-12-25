-- @noindex
-- instrument_x_core.lua — the Instrument X link: a native-REAPER replacement for
-- ReaFruit's Instrument X link, extended with velocity and
-- parameter lanes.
--
-- Its partner in Instrument X is the "Articulation System Bridge" script
-- (articulation_system_bridge.lua, protocol "IXLK 1"). They talk through files in
-- ~/Documents/IXLink/:
--
--   <key>.r2x.txt   REAPER -> Instrument X snapshot (written here)
--   <key>.x2r.txt   Instrument X -> REAPER snapshot (written by the bridge)
--   <key>.r.alive   REAPER heartbeat (epoch seconds, written here)
--   <key>.x.alive   Instrument X heartbeat (written by the bridge)
--   <key>.x.msg     notice from the bridge (e.g. no group could be created)
--   ix_tracks.txt   roster of Instrument X track names
--
-- <key> = sanitize_key(<Instrument X track name>).
-- Time on the wire = integer micro quarter notes from project start.
--
-- Articulations live in REAPER's own notation on each note (see C.NATIVE):
--   Accent/Staccato/Tenuto/...     -> articulation accent|staccato|tenuto|...
--   Trill Major/Minor, Tremolo...  -> ornament whole_note_trill|trill|tremolo|...
--   Slur on consecutive notes      -> phrase N slur begin|continue|end
--   anything else (Portamento too) -> text "Breath / Portamento"
--   text "Auto" / "None"           -> Smart Articulations / fixed, nothing
--   no IX notation                 -> the default chosen in the Setup menu
-- Notation Instrument X has no name for (fermata, staff, voice, beams...) is
-- left untouched.
--
-- Note velocity <-> the note's dynamic (vel = dynamic * 127).
-- CC lanes (any channel) <-> Instrument X group lanes, see C.LANES.

local C = {}
local r = reaper

C.SECTION = "IXLink"
C.FRESH_S = 6            -- peer heartbeat freshness window (seconds)
C.EPS = 1e-7             -- QN comparison slack
C.NEW_NOTE_VEL = 100

----------------------------------------------------------------------------
-- Protocol ("IXLK 1"): shared, byte-identical with articulation_system_bridge.lua
----------------------------------------------------------------------------

local P = dofile(debug.getinfo(1, "S").source:match("^@(.*[/\\])") .. "instrument_x_protocol.lua")
C.P = P
for _, k in ipairs({ "sanitize_key", "art_escape", "art_unescape", "art_join", "art_split",
                     "art_valid", "canon_less", "note_lines", "lane_lines", "fingerprint",
                     "build_file", "parse_file", "diff", "fmtv", "lane_equal", "dyn_to_vel",
                     "fnv32", "FNV_SEED", "ranges_string", "parse_ranges", "overlaps" }) do
  C[k] = P[k]
end

function C.parse_roster(text)
  if type(text) ~= "string" then return nil end
  local ls = {}
  for l in (text .. "\n"):gmatch("([^\n]*)\n") do ls[#ls + 1] = l:gsub("\r$", "") end
  if ls[1] ~= "IXLX 1" then return nil end
  local count = tonumber((ls[3] or ""):match("^count (%d+)$"))
  if not count then return nil end
  local names, ids, by_id = {}, {}, {}
  for i = 1, count do
    local l = ls[3 + i]
    if not l or l:sub(1, 1) ~= "t" then return nil end
    local name, id = l:sub(3):match("^([^\t]*)\t(.*)$")
    names[i] = name or l:sub(3)
    if id and id ~= "" then ids[names[i]] = id; by_id[id] = names[i] end
  end
  return { time = tonumber((ls[2] or ""):match("^time (%d+)$")), names = names, ids = ids, by_id = by_id }
end

-- mirrored Instrument X lanes: type -> REAPER CC number and the lane's range
C.LANES = {
  { type = "loudness",    cc = 7, lo = -48, hi = 24, name = "Gain" },
  { type = "vibratoEnv",  cc = 2, lo = 0,   hi = 2,  name = "Vibrato" },
  { type = "breathiness", cc = 3, lo = -2,  hi = 2,  name = "Roughness" },
}
C.LANE_BY_TYPE, C.LANE_BY_CC = {}, {}
for _, l in ipairs(C.LANES) do C.LANE_BY_TYPE[l.type] = l; C.LANE_BY_CC[l.cc] = l end
function C.lane_types()
  local t = {}
  for _, l in ipairs(C.LANES) do t[#t + 1] = l.type end
  table.sort(t)
  return table.concat(t, ",")
end
function C.cc_to_value(l, cc) return l.lo + cc / 127 * (l.hi - l.lo) end
function C.value_to_cc(l, v)
  local c = math.floor((v - l.lo) / (l.hi - l.lo) * 127 + 0.5)
  return math.max(0, math.min(127, c))
end

----------------------------------------------------------------------------
-- Files
----------------------------------------------------------------------------

function C.bridge_dir()
  local sep = package.config:sub(1, 1)
  local home = os.getenv("USERPROFILE")
  if not home or home == "" then home = os.getenv("HOME") end
  if not home then return nil end
  return home .. sep .. "Documents" .. sep .. "IXLink" .. sep
end

function C.ensure_dir()
  local d = C.bridge_dir()
  if d and r then r.RecursiveCreateDirectory(d, 0) end
  return d
end

function C.read_all(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local t = f:read("a")
  f:close()
  return t
end

function C.write_atomic(path, text)
  local tmp = path .. ".tmp"
  local f = io.open(tmp, "wb")
  if not f then return false end
  f:write(text)
  f:close()
  if os.rename(tmp, path) then return true end
  os.remove(path)
  return os.rename(tmp, path) ~= nil
end

function C.write_epoch(path, value)
  local f = io.open(path, "wb")
  if not f then return end
  f:write(string.format("%d\n", value))
  f:close()
end

function C.read_epoch(path)
  local t = C.read_all(path)
  if not t then return nil end
  return math.tointeger(tonumber(t:match("^(%d+)")))
end

-- seq of a snapshot file from its first two lines (cheap), nil if absent/odd
function C.read_seq(path, dir)
  local f = io.open(path, "rb")
  if not f then return nil end
  local l1, l2 = f:read("l"), f:read("l")
  f:close()
  if l1 ~= "IXLK 1 " .. dir then return nil end
  return l2 and math.tointeger(tonumber(l2:match("^seq (%d+)$") or ""))
end

function C.paths(ixname)
  local d = C.bridge_dir()
  local key = C.sanitize_key(ixname)
  return {
    key = key,
    r2x = d .. key .. ".r2x.txt",
    x2r = d .. key .. ".x2r.txt",
    ralive = d .. key .. ".r.alive",
    xalive = d .. key .. ".x.alive",
    xmsg = d .. key .. ".x.msg",
  }
end

function C.ix_alive(ixname)
  local t = C.read_epoch(C.paths(ixname).xalive)
  if not t then return false end
  local d = os.time() - t
  return d <= C.FRESH_S and d >= -C.FRESH_S
end

function C.roster()
  local d = C.bridge_dir()
  local ro = d and C.parse_roster(C.read_all(d .. "ix_tracks.txt"))
  return ro and ro.names or {}, ro and ro.time or nil, ro
end

-- the roster when the bridge wrote it recently (it is running)
function C.fresh_roster()
  local _, t, ro = C.roster()
  if ro and t and math.abs(os.time() - t) <= 10 then return ro end
  return nil
end

-- keep links pointing at the right Instrument X track:
--  * a link whose track was renamed in Instrument X follows the new name
--    (found by the track's stable id)
--  * a link whose name is listed records that track's id
-- returns how many links changed name
function C.heal_links(ro)
  ro = ro or C.fresh_roster()
  if not ro then return 0 end
  local listed = {}
  for _, n in ipairs(ro.names) do listed[n] = true end
  local renamed = 0
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local name = C.get_link(tr)
    if name then
      local id = C.get_link_id(tr)
      if listed[name] then
        local cur = ro.ids[name]
        if cur and cur ~= id then r.GetSetMediaTrackInfo_String(tr, "P_EXT:IXLINK_ID", cur, true) end
      elseif id and ro.by_id[id] then
        r.GetSetMediaTrackInfo_String(tr, "P_EXT:IXLINK_NAME", ro.by_id[id], true)
        renamed = renamed + 1
      end
    end
  end
  return renamed
end

----------------------------------------------------------------------------
-- Settings
----------------------------------------------------------------------------

-- the project's own start: the QN where REAPER displays bar 1 (follows
-- Project Settings > "Project start measure"; 0 for a default project)
function C.project_offset()
  local shown = tonumber((r.format_timestr_pos(0, "", 2) or ""):match("^%s*(%-?%d+)")) or 1
  local t = r.TimeMap2_beatsToTime(0, 0, 1 - shown)
  local qn = r.TimeMap2_timeToQN(0, t)
  return math.floor(qn * 1e6 + 0.5) / 1e6
end

-- Whether there is a track here to ask about at all.
--
-- Both of the readers below are asked "what is this track linked to", and a track that is
-- not there has an answer to that: nothing. They used to hand whatever they were given
-- straight to REAPER, which threw on nil -- and the callers are spread across the service,
-- the setup panel, the surfaces and the articulation editor, several of which hold a track
-- from one frame to the next. A track deleted in between is a pointer REAPER no longer
-- knows, which throws in the same place and for the same reason.
local function liveTrack(track)
  if not track then return false end
  if r.ValidatePtr2 then return r.ValidatePtr2(0, track, "MediaTrack*") end
  return true
end

-- name (nil = unlinked), offset in QN, and whether the offset is automatic.
-- The stored offset is "" / "auto" (follow the project) or a number (manual).
function C.get_link(track)
  if not liveTrack(track) then return nil, C.project_offset(), true end
  local _, name = r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_NAME", "", false)
  local _, off = r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_OFFSET", "", false)
  local manual = tonumber(off)
  return name ~= "" and name or nil, manual or C.project_offset(), manual == nil
end

-- offset: nil = leave, "auto" = follow the project, number = manual
function C.get_link_id(track)
  if not liveTrack(track) then return nil end
  local _, id = r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_ID", "", false)
  return id ~= "" and id or nil
end

-- Which Instrument X the link means, when the project is running more than one of them.
--
-- REAPER's own id for that effect, which it keeps across a save and a reload. Nothing but
-- REAPER sees this: the files the two programs talk through are named after the Instrument
-- X track, not after the plugin holding it, so what this picks out is the things decided
-- on this side -- whose dynamics feed this link, and which window the surfaces open.
--
-- nil = whichever one is found first, which is the only thing there was before and is
-- right whenever there is only one.
function C.get_link_fx(track)
  if not track then return nil end
  local _, g = r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_FX", "", false)
  return g ~= "" and g or nil
end

function C.set_link_fx(track, guid)
  r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_FX", guid or "", true)
end

-- the link records the Instrument X track's stable id when the roster has it
function C.set_link(track, name, offset)
  r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_NAME", name or "", true)
  local _, _, ro = C.roster()
  r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_ID", (name and ro and ro.ids and ro.ids[name]) or "", true)
  -- Unlinking drops the instance with the name: it was a choice about this link, and the
  -- next thing linked here is a different question.
  if not name or name == "" then C.set_link_fx(track, nil) end
  if offset ~= nil then
    r.GetSetMediaTrackInfo_String(track, "P_EXT:IXLINK_OFFSET",
      offset == "auto" and "" or tostring(offset), true)
  end
end

-- what a note without IX notation text means: "fixed" (no articulations)
-- or "auto" (Smart Articulations)
-- new notes drawn in REAPER: "fixed" = their velocity sets the dynamic,
-- "auto" = Instrument X chooses (velocity then follows what it picks)
function C.new_dyn_mode()
  return r.GetExtState(C.SECTION, "newdyn") == "auto" and "auto" or "fixed"
end

-- what a note without IX notation text means: always "fixed" = no
-- articulations. Smart Articulations only when chosen (text "Auto" in
-- REAPER, or set in Instrument X) — never automatically.
function C.untagged_mode() return "fixed" end

-- projects linked while "no text" meant Auto (the old global setting
-- "untagged=auto") are converted once, keeping every note's meaning: Smart
-- notes get the text "Auto", the "None" texts go. Marked per project.
function C.ensure_fixed_notation()
  local _, done = r.GetProjExtState(0, "IXLink", "notation")
  if done == "fixed" then return 0 end
  local legacy = r.GetExtState(C.SECTION, "untagged") == "auto"
  local linked, edits = 0, 0
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local name = C.get_link(tr)
    if name then
      linked = linked + 1
      if legacy then edits = edits + C.render_track(tr, "fixed", C.vocab_map(C.get_vocab(name)), nil, "auto") end
    end
  end
  if linked > 0 then r.SetProjExtState(0, "IXLink", "notation", "fixed") end
  return edits
end

-- how articulations are written on the REAPER notes:
--   "custom" (default): everything as the note's custom notation text
--     ( custom "Slur / Staccato" ) — shown on the notes in the piano roll and
--     copied along with them
--   "notation": as much as possible as real notation (articulations,
--     ornaments, slur phrases — drawn by the notation editor, exported as
--     MusicXML), the rest as notation text
-- Reading always understands both, so switching never changes a note's meaning.
C.STYLES = { "custom", "notation" }
function C.notation_style()
  return r.GetExtState(C.SECTION, "style") == "notation" and "notation" or "custom"
end
function C.set_notation_style(style)
  r.SetExtState(C.SECTION, "style", style == "notation" and "notation" or "custom", true)
end

-- rewrite every linked track of the project in the chosen style when it was
-- last written in the other one (marked per project). Returns edits made.
function C.ensure_notation_style()
  local style = C.notation_style()
  local _, cur = r.GetProjExtState(0, "IXLink", "style")
  if cur == style then return 0 end
  local linked, edits = 0, 0
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local name = C.get_link(tr)
    if name then
      linked = linked + 1
      edits = edits + C.render_track(tr, C.untagged_mode(), C.vocab_map(C.get_vocab(name)))
    end
  end
  if linked > 0 then r.SetProjExtState(0, "IXLink", "style", style) end
  return edits
end

-- both one-time project conversions, in order
function C.ensure_notation()
  return C.ensure_fixed_notation() + C.ensure_notation_style()
end

-- articulations of a note drawn in REAPER when it reaches Instrument X and
-- carries no explicit state: "fixed" = none (default), "auto" = Smart
-- Articulations (Instrument X chooses)
function C.new_art_mode() return "fixed" end

-- linking a track also renames it to the Instrument X track's name
function C.rename_on_link() return r.GetExtState(C.SECTION, "rename_on_link") == "1" end
function C.set_rename_on_link(on) r.SetExtState(C.SECTION, "rename_on_link", on and "1" or "0", true) end

-- articulation vocabulary of an Instrument X track (remembered between runs;
-- the bridge only reports it once the track has been current in IX)
-- lists the bridge has read from Instrument X (ix_vocab.txt: one line per
-- track it has seen as the current track); re-read at most once a second
local vfile_cache, vfile_t = {}, -1
function C.vocab_file()
  local t = r.time_precise()
  if t - vfile_t < 1 then return vfile_cache end
  vfile_t = t
  local out = {}
  local d = C.bridge_dir()
  local text = d and C.read_all(d .. "ix_vocab.txt")
  if text and text:sub(1, 7) == "IXLV 1\n" then
    for name, arts in text:gmatch("\nv ([^\t\n]*)\t([^\n]*)") do out[name] = arts end
  end
  vfile_cache = out
  return out
end

-- ask the bridge to rename Instrument X tracks: list of {id, old, new}
function C.send_ix_renames(list)
  local d = C.bridge_dir()
  if not d or #list == 0 then return false end
  local t = { "IXCMD 1\n" }
  for _, x in ipairs(list) do t[#t + 1] = ("rename %s\t%s\t%s\n"):format(x.id or "", x.old, x.new) end
  t[#t + 1] = "end\n"
  return C.write_atomic(d .. "ix_cmd.txt", table.concat(t))
end

-- the instrument loaded on an Instrument X track (e.g. "Orchestral Violin
-- 1"), remembered from the plugin state
local function inst_key(inst) return "ivocab_" .. C.sanitize_key(inst) end
function C.get_instrument(ixname)
  local v = ixname and r.GetExtState(C.SECTION, "inst_" .. C.sanitize_key(ixname)) or ""
  return v ~= "" and v or nil
end

-- the name to show (and rename REAPER tracks to) for an Instrument X track:
-- its own name, or for an "Unnamed Track" / "Unnamed Track 3" the
-- instrument loaded on it. The link itself always pairs by the real name.
function C.display_name(ixname)
  if not ixname then return nil end
  if ixname:match("^Unnamed Track$") or ixname:match("^Unnamed Track %d+$") then
    local inst = C.get_instrument(ixname)
    if inst then return inst end
  end
  return ixname
end

-- record every track's instrument from a parsed Instrument X project
function C.record_instruments(proj)
  for _, t in ipairs(proj and proj.tracks or {}) do
    local db = t.mainRef and t.mainRef.database
    local inst = type(db) == "table" and db.name or ""
    if type(t.name) == "string" and inst ~= "" then
      local k = "inst_" .. C.sanitize_key(t.name)
      if r.GetExtState(C.SECTION, k) ~= inst then r.SetExtState(C.SECTION, k, inst, true) end
      -- a list the bridge read for this track also serves its instrument
      local own = C.vocab_file()[t.name] or ""
      if own ~= "" and r.GetExtState(C.SECTION, inst_key(inst)) ~= own then
        r.SetExtState(C.SECTION, inst_key(inst), own, true)
      end
    end
  end
end

-- read every Instrument X instance's state now (menus, when the service has
-- not recorded the instruments yet)
function C.refresh_instruments()
  for _, inst in ipairs(C.find_ix_instances()) do
    local b64 = C.ix_chunk(inst)
    local proj = b64 and C.ix_project_from_chunk(b64)
    if proj then C.record_instruments(proj) end
  end
end

function C.get_vocab(ixname)
  if not ixname then return {} end
  local s = C.vocab_file()[ixname] or ""
  if s ~= "" then C.store_vocab(ixname, s) end
  if s == "" then s = r.GetExtState(C.SECTION, "vocab_" .. C.sanitize_key(ixname)) end
  if s == "" then
    local f = C.parse_file(C.read_all(C.paths(ixname).x2r))
    s = f and f.arts or ""
  end
  if s == "" then
    -- not seen yet: the list of another track with the same instrument
    local inst = C.get_instrument(ixname)
    if inst then s = r.GetExtState(C.SECTION, inst_key(inst)) end
  end
  local out = {}
  if s ~= "" then
    for tok in (s .. ","):gmatch("([^,]*),") do
      if tok ~= "" then out[#out + 1] = C.art_unescape(tok) end
    end
  end
  return out, s
end

function C.store_vocab(ixname, arts)
  if arts and arts ~= "" then
    local k = "vocab_" .. C.sanitize_key(ixname)
    if r.GetExtState(C.SECTION, k) ~= arts then r.SetExtState(C.SECTION, k, arts, true) end
    local inst = C.get_instrument(ixname)
    if inst and r.GetExtState(C.SECTION, inst_key(inst)) ~= arts then
      r.SetExtState(C.SECTION, inst_key(inst), arts, true)
    end
  end
end

-- articulations that exclude each other on one note (Instrument X names;
-- the plain modes, arco / normal position / open, are "none of these")
C.EXCLUSIVE = {
  { "Pizz.", "C. Legno", "Arco" },                    -- playing technique
  { "Bridge", "Fingerb.", "Center" },                 -- bow position
  { "Cup", "Stem", "Straight", "Con Sordino" },       -- mute
  { "Trill Major", "Trill Minor" },                   -- trill
}

-- the other members (lower-case set) of name's either-or set; {} if none
function C.exclusive_rivals(name)
  local lname = tostring(name):lower()
  for _, set in ipairs(C.EXCLUSIVE) do
    local found = false
    for _, m in ipairs(set) do if m:lower() == lname then found = true end end
    if found then
      local out = {}
      for _, m in ipairs(set) do if m:lower() ~= lname then out[m:lower()] = true end end
      return out
    end
  end
  return {}
end

function C.vocab_map(list)
  local m = {}
  for _, n in ipairs(list) do m[n:lower()] = n end
  return m
end

----------------------------------------------------------------------------
-- REAPER notation <-> Instrument X articulation names
--
-- A note's notation event looks like (REAPER's own field order):
--   NOTE <ch> <pitch> [custom ..] [text ..] [articulation X] [ornament Y]
--     [phrase N slur begin|continue|end] [technique slide|bend|hammer_pull]
--     [notehead ..] [accidental ..] [staff N] [stem N] [voice N] [beam ..] ...
-- Style "custom" (default): every name goes to custom "A / B".
-- Style "notation": Instrument X names with a native equivalent are written
-- natively (so the notation editor draws them and MusicXML exports them);
-- Slur on consecutive notes becomes a phrase slur; everything else
-- (Portamento too) goes to text "A / B". A slide/bend/hammer-pull technique
-- on a slur is kept as is.
-- Reading takes custom, text, native marks and slurs alike, in either style.
-- Native notation Instrument X has no name for (fermata on a clarinet,
-- staff, voice, beams, ...) is never touched.
----------------------------------------------------------------------------

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- IX name -> native slot/token. Order = priority when a slot is contested
-- (one articulation and one ornament per note; the rest goes to text).
C.NATIVE = {
  { name = "Accent",        slot = "articulation", tok = "accent" },
  { name = "Marcato",       slot = "articulation", tok = "marcato" },
  { name = "Staccato",      slot = "articulation", tok = "staccato" },
  { name = "Staccatissimo", slot = "articulation", tok = "staccatissimo" },
  { name = "Tenuto",        slot = "articulation", tok = "tenuto" },
  { name = "Portato",       slot = "articulation", tok = "portato" },
  { name = "Fermata",       slot = "articulation", tok = "fermata" },
  { name = "Trill Major",   slot = "ornament",     tok = "whole_note_trill" },
  { name = "Trill Minor",   slot = "ornament",     tok = "trill" },
  { name = "Trill",         slot = "ornament",     tok = "trill" },
  { name = "Tremolo",       slot = "ornament",     tok = "tremolo" },
  { name = "Mordent",       slot = "ornament",     tok = "mordent" },
  { name = "Turn",          slot = "ornament",     tok = "turn" },
}
C.TOKEN_ALIAS = { ["strong-accent"] = "marcato", ["trill-mark"] = "trill" }
C.SLUR_GAP_QN = 0.002    -- any gap ends a slur phrase: notes must touch or overlap
                         -- (slack: ~2 ticks at 960 PPQ, for rounding)

local FIELD_ORDER = { custom = 1, text = 2, articulation = 3, ornament = 4, phrase = 5,
  technique = 6, phrase_yoffset = 7, notehead = 8, accidental = 9, staff = 10, stem = 11,
  voice = 12, octave = 13, beam = 14, tie = 15, dot = 16, disp_pos = 17, disp_len = 18, user = 19 }
local ARITY = { phrase = 3 }
local QUOTED = { text = true, custom = true, user = true }

-- a name is usable when the track's vocabulary has it (or is still unknown)
local function allowed(name, vmap)
  return not vmap or next(vmap) == nil or vmap[name:lower()] ~= nil
end
local function canon(name, vmap) return (vmap and vmap[name:lower()]) or name end

-- native token -> IX name (nil when Instrument X has no name for it here)
function C.native_name(slot, tok, vmap)
  tok = C.TOKEN_ALIAS[tok] or tok
  for _, e in ipairs(C.NATIVE) do
    if e.slot == slot and e.tok == tok and allowed(e.name, vmap) then return canon(e.name, vmap) end
  end
  return nil
end

local function tokenize(s)
  local toks, i, n = {}, 1, #s
  while i <= n do
    local c = s:sub(i, i)
    if c:match("%s") then
      i = i + 1
    elseif c == '"' then
      local j = s:find('"', i + 1, true) or (n + 1)
      toks[#toks + 1] = s:sub(i + 1, j - 1)
      i = j + 1
    else
      local j = s:find("%s", i) or (n + 1)
      toks[#toks + 1] = s:sub(i, j - 1)
      i = j
    end
  end
  return toks
end

-- "NOTE ch pitch fields..." -> { chan, pitch, fields = { {k=, a={...}}, ... } }
function C.parse_notation(msg)
  local ch, p, rest = (msg or ""):match("^NOTE%s+(%d+)%s+(%d+)(.*)$")
  if not ch then return nil end
  local toks = tokenize(rest)
  local fields, i = {}, 1
  while i <= #toks do
    local k = toks[i]
    local a = {}
    for j = 1, ARITY[k] or 1 do
      if toks[i + j] ~= nil then a[#a + 1] = toks[i + j] end
    end
    fields[#fields + 1] = { k = k, a = a }
    i = i + 1 + (ARITY[k] or 1)
  end
  return { chan = tonumber(ch), pitch = tonumber(p), fields = fields }
end

function C.field(nf, k)
  if not nf then return nil end
  for _, f in ipairs(nf.fields) do if f.k == k then return f end end
end

-- fields -> message in REAPER's field order (nil when nothing is left)
function C.build_notation(chan, pitch, fields)
  if #fields == 0 then return nil end
  local list = {}
  for i, f in ipairs(fields) do list[i] = { f = f, o = FIELD_ORDER[f.k] or (100 + i) } end
  table.sort(list, function(a, b) return a.o < b.o end)
  local t = { string.format("NOTE %d %d", chan, pitch) }
  for _, x in ipairs(list) do
    t[#t + 1] = x.f.k
    for _, a in ipairs(x.f.a) do
      if QUOTED[x.f.k] and (a == "" or a:find("%s")) then a = '"' .. a:gsub('"', "'") .. '"' end
      t[#t + 1] = a
    end
  end
  return table.concat(t, " ")
end

function C.text_names(text)
  local names = {}
  if not text then return names end
  for part in text:gmatch("[^/]+") do
    local p = trim(part)
    if p ~= "" then names[#names + 1] = p end
  end
  return names
end

-- a note's parsed notation -> wire art token ("!" or "=a,b")
function C.fields_art(nf, mode, vmap)
  local names, auto, none = {}, false, false
  for _, key in ipairs({ "custom", "text" }) do       -- either style
    local tf = C.field(nf, key)
    if tf then
      for _, n in ipairs(C.text_names(tf.a[1])) do
        local l = n:lower()
        if l == "auto" then auto = true
        elseif l == "none" then none = true
        else names[#names + 1] = canon(n, vmap) end
      end
    end
  end
  if nf then
    for _, f in ipairs(nf.fields) do
      if f.k == "articulation" or f.k == "ornament" then
        local nm = f.a[1] and C.native_name(f.k, f.a[1], vmap)
        if nm then names[#names + 1] = nm end
      elseif f.k == "phrase" then
        -- every note under a slur carries Slur in Instrument X (begin,
        -- continue and end). A technique (slide/bend/hammer-pull) on the
        -- phrase is decoration only
        if allowed("Slur", vmap) then names[#names + 1] = canon("Slur", vmap) end
      end
    end
  end
  if auto then return "!" end
  if #names == 0 then
    if none then return "=" end
    return mode == "auto" and "!" or "="
  end
  return C.art_join(names)
end

-- the notation every note of a take should carry for its art token.
-- notes: { ppq, qs, qe, chan, pitch, nf (parsed or nil), art } — all notes of
-- one take. Sets n.newmsg on each (nil = no notation event).
-- style: "custom" / "notation" (default: the setting, C.notation_style)
function C.render_notes(notes, mode, vmap, first_num, style)
  local native = (style or C.notation_style()) == "notation"
  local text_key = native and "text" or "custom"
  local slur_ok = allowed("Slur", vmap)
  local managed_phrase = slur_ok
  for _, n in ipairs(notes) do
    n.names = n.art == "!" and {} or C.art_split(n.art)
    local has = {}
    for _, x in ipairs(n.names) do has[x:lower()] = true end
    n.has = has
    n.kind = (native and has.slur and slur_ok) and "slur" or nil
    n.phrase = nil
  end
  -- phrases: runs of consecutive Slur notes that touch or overlap (a gap
  -- longer than C.SLUR_GAP_QN after the run's latest note end, or an
  -- unslurred note, ends a run); a run of one note can't be a slur and keeps
  -- its Slur as text
  local order = {}
  for i, n in ipairs(notes) do order[i] = n end
  table.sort(order, function(a, b) if a.ppq ~= b.ppq then return a.ppq < b.ppq end return a.pitch < b.pitch end)
  local pn, i = (first_num or 1) - 1, 1
  for _, n in ipairs(order) do n.in_phrase = false end
  while i <= #order do
    local j = i
    if order[i].kind then
      local run_end = order[i].qe
      while j < #order and order[j + 1].kind
            and order[j + 1].qs - run_end <= C.SLUR_GAP_QN do
        j = j + 1
        if order[j].qe > run_end then run_end = order[j].qe end
      end
    end
    if order[i].kind and j > i then
      pn = pn + 1
      for x = i, j do
        order[x].phrase = { tostring(pn), x == i and "begin" or (x == j and "end" or "continue") }
        order[x].in_phrase = true
      end
    end
    i = j + 1
  end
  for _, n in ipairs(notes) do
    local keep, taken, old_tech = {}, {}, nil
    for _, f in ipairs(n.nf and n.nf.fields or {}) do
      local k = f.k
      if k == "text" or k == "custom" then
        -- managed
      elseif (k == "articulation" or k == "ornament") and f.a[1] and C.native_name(k, f.a[1], vmap) then
        -- managed
      elseif k == "phrase" and managed_phrase then
        -- managed
      elseif k == "technique" and managed_phrase
             and (f.a[1] == "slide" or f.a[1] == "bend" or f.a[1] == "hammer_pull") then
        old_tech = f.a[1]
      else
        keep[#keep + 1] = f
        if k == "articulation" or k == "ornament" then taken[k] = true end
      end
    end
    local used = {}
    for _, e in ipairs(C.NATIVE) do
      local l = e.name:lower()
      if native and n.has[l] and not used[l] and not taken[e.slot] and allowed(e.name, vmap) then
        keep[#keep + 1] = { k = e.slot, a = { e.tok } }
        taken[e.slot], used[l] = true, true
      end
    end
    if n.phrase then
      keep[#keep + 1] = { k = "phrase", a = { n.phrase[1], "slur", n.phrase[2] } }
      used.slur = true
      do
        -- keep a slide / bend / hammer-pull marking the user put on the slur
        if old_tech then
          keep[#keep + 1] = { k = "technique", a = { old_tech } }
        end
      end
    end
    local text
    if n.art == "!" then
      text = mode ~= "auto" and "Auto" or nil
    elseif #n.names == 0 then
      text = mode == "auto" and "None" or nil
    else
      local left = {}
      for _, x in ipairs(n.names) do if not used[x:lower()] then left[#left + 1] = x end end
      if #left > 0 then text = table.concat(left, " / ") end
    end
    if text then keep[#keep + 1] = { k = text_key, a = { text } } end
    n.newmsg = C.build_notation(n.chan, n.pitch, keep)
  end
  return pn
end

-- (re-)render every take of a track in REAPER's notation format; phrase
-- numbers run on across the takes so no two slurs on the track share one.
-- want_by_take[take] = { [noteidx] = art } overrides note states (optional)
function C.render_track(track, mode, vmap, want_by_take, read_mode)
  local edits, num = 0, 1
  for i = 0, r.CountTrackMediaItems(track) - 1 do
    local take = r.GetActiveTake(r.GetTrackMediaItem(track, i))
    if take and r.TakeIsMIDI(take) then
      local w = want_by_take and want_by_take[take] or {}
      local e, last = C.render_take(take, function(idx) return w[idx] end, mode, vmap, num, read_mode)
      edits, num = edits + e, last + 1
    end
  end
  return edits
end

-- re-render a take's articulation notation. want(noteidx, current_art)
-- returns the art token a note should get (nil = keep). Returns edits made.
-- read_mode: read the current notation with another meaning of "no text"
-- (converting old projects); default = mode
function C.render_take(take, want, mode, vmap, first_num, read_mode)
  local _, nn, _, nt = r.MIDI_CountEvts(take)
  local evs = {}
  for t = 0, nt - 1 do
    local ok, _, _, ppq, typ, msg = r.MIDI_GetTextSysexEvt(take, t)
    if ok and typ == 15 then
      local ch, p = msg:match("^NOTE%s+(%d+)%s+(%d+)")
      if ch then evs[C.round(ppq) .. "|" .. ch .. "|" .. p] = { idx = t, msg = msg } end
    end
  end
  local notes = {}
  for i = 0, nn - 1 do
    local ok, _, _, sp, ep, ch, p = r.MIDI_GetNote(take, i)
    if ok then
      sp, ch, p = C.round(sp), math.floor(ch), math.floor(p)
      local ev = evs[sp .. "|" .. ch .. "|" .. p]
      local nf = ev and C.parse_notation(ev.msg)
      local cur = C.fields_art(nf, read_mode or mode, vmap)
      notes[#notes + 1] = { idx = i, ppq = sp, chan = ch, pitch = p, ev = ev, nf = nf,
        qs = r.MIDI_GetProjQNFromPPQPos(take, sp), qe = r.MIDI_GetProjQNFromPPQPos(take, ep),
        art = want(i, cur) or cur }
    end
  end
  local last_num = C.render_notes(notes, mode, vmap, first_num)
  local sets, dels, ins = {}, {}, {}
  for _, n in ipairs(notes) do
    local old = n.ev and n.ev.msg
    if n.newmsg ~= old then
      if n.ev and n.newmsg then sets[#sets + 1] = n
      elseif n.ev then dels[#dels + 1] = n.ev.idx
      else ins[#ins + 1] = n end
    end
  end
  for _, n in ipairs(sets) do r.MIDI_SetTextSysexEvt(take, n.ev.idx, nil, nil, n.ppq, 15, n.newmsg, true) end
  table.sort(dels, function(a, b) return a > b end)
  for _, i in ipairs(dels) do r.MIDI_DeleteTextSysexEvt(take, i) end
  for _, n in ipairs(ins) do r.MIDI_InsertTextSysexEvt(take, false, false, n.ppq, 15, n.newmsg) end
  local edits = #sets + #dels + #ins
  if edits > 0 then r.MIDI_Sort(take) end
  return edits, last_num
end

----------------------------------------------------------------------------
-- Reading a REAPER track into wire form
----------------------------------------------------------------------------

local function round(x) return math.floor(x + 0.5) end
C.round = round

-- cheap signature: changes whenever any note, notation, item, or the tempo
-- map under an item changes
function C.track_sig(track, extra)
  local t = { extra or "" }
  for i = 0, r.CountTrackMediaItems(track) - 1 do
    local item = r.GetTrackMediaItem(track, i)
    local take = r.GetActiveTake(item)
    if take and r.TakeIsMIDI(take) then
      local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
      local _, h = r.MIDI_GetHash(take, false, "")
      t[#t + 1] = string.format("%s|%.9f|%.9f|%d|%s|%.9f", tostring(take), pos, len,
        r.GetMediaItemInfo_Value(item, "B_MUTE"), h, r.TimeMap2_timeToQN(0, pos))
    end
  end
  return table.concat(t, "\n")
end

-- the take's notation events, keyed by ppq|chan|pitch
local function notation_map(take, ntext)
  local map = {}
  for t = 0, ntext - 1 do
    local ok, _, _, ppq, typ, msg = r.MIDI_GetTextSysexEvt(take, t)
    if ok and typ == 15 then
      local ch, p = msg:match("^NOTE%s+(%d+)%s+(%d+)")
      if ch then map[round(ppq) .. "|" .. ch .. "|" .. p] = { idx = t, msg = msg } end
    end
  end
  return map
end

-- CC events of the mirrored lanes, as wire lanes sorted by type
local function read_lanes(take, it, offset, acc)
  local _, _, ncc = r.MIDI_CountEvts(take)
  for c = 0, ncc - 1 do
    local ok, _, muted, ppq, chanmsg, _, num, val = r.MIDI_GetCC(take, c)
    local l = ok and not muted and chanmsg == 176 and C.LANE_BY_CC[num]
    if l then
      local qn = r.MIDI_GetProjQNFromPPQPos(take, ppq)
      if qn >= it.qs - C.EPS and qn < it.qe - C.EPS then
        local t = round((qn - offset) * 1e6)
        if t >= 0 then
          local list = acc[l.type]
          list[#list + 1] = { t = t, v = C.cc_to_value(l, val), ord = #list }
        end
      end
    end
  end
end

local function finish_lanes(acc)
  local lanes = {}
  for _, l in ipairs(C.LANES) do
    local list = acc[l.type]
    table.sort(list, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.ord < b.ord end)
    local pts = {}
    for _, p in ipairs(list) do
      -- the wire value goes through the same %.4f the file uses
      local v = tonumber(C.fmtv(p.v))
      if #pts > 0 and pts[#pts].t == p.t then pts[#pts].v = v
      else pts[#pts + 1] = { t = p.t, v = v } end
    end
    lanes[#lanes + 1] = { type = l.type, pts = pts }
  end
  table.sort(lanes, function(a, b) return a.type < b.type end)
  return lanes
end

function C.read_track(track, offset, mode, vmap)
  local items, rows = {}, {}
  local acc = {}
  for _, l in ipairs(C.LANES) do acc[l.type] = {} end
  for i = 0, r.CountTrackMediaItems(track) - 1 do
    local item = r.GetTrackMediaItem(track, i)
    local take = r.GetActiveTake(item)
    if take and r.TakeIsMIDI(take) and r.GetMediaItemInfo_Value(item, "B_MUTE") == 0 then
      local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
      local it = { item = item, take = take,
                   qs = r.TimeMap2_timeToQN(0, pos), qe = r.TimeMap2_timeToQN(0, pos + len) }
      items[#items + 1] = it
      read_lanes(take, it, offset, acc)
      local _, nn, _, nt = r.MIDI_CountEvts(take)
      local nmap = notation_map(take, nt)
      for n = 0, nn - 1 do
        local ok, _, muted, sp, ep, ch, p, vel = r.MIDI_GetNote(take, n)
        if ok and not muted then
          local nqs = r.MIDI_GetProjQNFromPPQPos(take, sp)
          if nqs >= it.qs - C.EPS and nqs < it.qe - C.EPS then
            local nqe = r.MIDI_GetProjQNFromPPQPos(take, ep)
            local s = round((nqs - offset) * 1e6)
            local e = round((nqe - offset) * 1e6)
            if s >= 0 and e > s then
              ch, p = math.floor(ch), math.floor(p)
              local ev = nmap[round(sp) .. "|" .. ch .. "|" .. p]
              local nf = ev and C.parse_notation(ev.msg)
              vel = math.max(1, math.min(127, math.floor(vel)))
              rows[#rows + 1] = {
                b = { s = s, e = e, pitch = p, vel = vel, mute = false,
                      art = C.fields_art(nf, mode, vmap) },
                it = it, take = take, idx = n, sp = round(sp), ep = round(ep),
                chan = ch, pitch = p, vel = vel, ev = ev, nf = nf, ord = #rows + 1,
              }
            end
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b)
    if C.canon_less(a.b, b.b) then return true end
    if C.canon_less(b.b, a.b) then return false end
    return a.ord < b.ord
  end)
  local wire = {}
  for i = 1, #rows do wire[i] = rows[i].b end
  local lanes = finish_lanes(acc)
  return { wire = wire, rows = rows, items = items, lanes = lanes,
           fp = C.fingerprint(wire, lanes) }
end

----------------------------------------------------------------------------
-- Applying an Instrument X snapshot to a REAPER track
----------------------------------------------------------------------------

local function count_below(sorted_desc, idx)
  local c = 0
  for _, d in ipairs(sorted_desc) do if d < idx then c = c + 1 end end
  return c
end

local function uniq_desc(list)
  table.sort(list, function(a, b) return a > b end)
  local out = {}
  for i, v in ipairs(list) do if i == 1 or v ~= list[i - 1] then out[#out + 1] = v end end
  return out
end

-- returns the number of edits made (0 = REAPER already matched)
-- the track's (unmuted) MIDI items as µQN ranges from the link's start;
-- sent as r2x "items=" so the bridge can tell a deleted item from deleted notes
function C.item_ranges(track, offset)
  local out = {}
  for i = 0, r.CountTrackMediaItems(track) - 1 do
    local item = r.GetTrackMediaItem(track, i)
    local take = r.GetActiveTake(item)
    if take and r.TakeIsMIDI(take) and r.GetMediaItemInfo_Value(item, "B_MUTE") == 0 then
      local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
      out[#out + 1] = { round((r.TimeMap2_timeToQN(0, pos) - offset) * 1e6),
                        round((r.TimeMap2_timeToQN(0, pos + len) - offset) * 1e6) }
    end
  end
  return out
end

-- Whether the track is holding notes back because something is muted: a muted item with
-- notes in it, or a note muted inside an item that plays.
--
-- Everything that reads this track for Instrument X leaves those notes out, which is the
-- point of muting one. What it cost is that an empty reading no longer says what it looks
-- like it says: a track whose every note is muted reads exactly like a track with nothing
-- on it, and the two want opposite things done about them. This is how they are told
-- apart.
--
-- Stops at the first one it finds; only asked when the reading came back empty, so the
-- walk it does in that case is over a track with nothing much on it anyway.
function C.has_muted_notes(track)
  for i = 0, r.CountTrackMediaItems(track) - 1 do
    local item = r.GetTrackMediaItem(track, i)
    local take = r.GetActiveTake(item)
    if take and r.TakeIsMIDI(take) then
      local _, nn = r.MIDI_CountEvts(take)
      if r.GetMediaItemInfo_Value(item, "B_MUTE") ~= 0 then
        if nn > 0 then return true end
      else
        for n = 0, nn - 1 do
          local ok, _, muted = r.MIDI_GetNote(take, n)
          if ok and muted then return true end
        end
      end
    end
  end
  return false
end

-- groups: Instrument X's group ranges (µQN) from x2r "groups=", or nil when
-- unknown. An item this update empties, and that no group overlaps any more
-- (its group was deleted in Instrument X), is deleted too.
function C.apply_incoming(track, offset, mode, vmap, incoming, in_lanes, groups)
  local snap = C.read_track(track, offset, mode, vmap)
  local ops = C.diff(snap.wire, incoming)
  local items = snap.items
  local T, order = {}, {}
  local function tk(take)
    local t = T[take]
    if not t then
      t = { take = take, delN = {}, delT = {}, setN = {}, setT = {}, insN = {}, insT = {} }
      T[take] = t
      order[#order + 1] = t
    end
    return t
  end
  local edits = 0

  local function measure_bounds(qn)
    local _, ms, me = r.TimeMap_QNToMeasures(0, qn)
    return ms, me
  end
  local function ensure_end(it, qe)
    if qe > it.qe + C.EPS then
      local _, me = measure_bounds(qe - C.EPS)
      r.MIDI_SetItemExtents(it.item, it.qs, me)
      it.qe = me
    end
  end
  local function place(qs, qe)
    for _, it in ipairs(items) do
      if qs >= it.qs - C.EPS and qs < it.qe - C.EPS then ensure_end(it, qe); return it end
    end
    local best
    for _, it in ipairs(items) do
      if it.qe <= qs + C.EPS and (not best or it.qe > best.qe) then best = it end
    end
    if best then ensure_end(best, qe); return best end
    local ms = measure_bounds(qs)
    local _, me = measure_bounds(qe - C.EPS)
    local item = r.CreateNewMIDIItemInProj(track, ms, me, true)
    local it = { item = item, take = r.GetActiveTake(item), qs = ms, qe = me }
    items[#items + 1] = it
    return it
  end

  local function remove(row)
    local t = tk(row.take)
    t.delN[#t.delN + 1] = row.idx
    if row.ev then t.delT[#t.delT + 1] = row.ev.idx end
    edits = edits + 1
  end
  local function add(inc)
    local qs, qe = offset + inc.s / 1e6, offset + inc.e / 1e6
    local it = place(qs, qe)
    local sp = round(r.MIDI_GetPPQPosFromProjQN(it.take, qs))
    local ep = math.max(sp + 1, round(r.MIDI_GetPPQPosFromProjQN(it.take, qe)))
    local t = tk(it.take)
    t.insN[#t.insN + 1] = { sp = sp, ep = ep, pitch = inc.pitch,
                            vel = (inc.vel or 0) > 0 and inc.vel or C.NEW_NOTE_VEL }
    edits = edits + 1
  end

  for _, op in ipairs(ops) do
    if op.k == "match" then
      local row, inc = snap.rows[op.ex], incoming[op.inc]
      local qs, qe = offset + inc.s / 1e6, offset + inc.e / 1e6
      local it = row.it
      if qs >= it.qs - C.EPS and qs < it.qe - C.EPS then
        ensure_end(it, qe)
        local sp = round(r.MIDI_GetPPQPosFromProjQN(row.take, qs))
        local ep = math.max(sp + 1, round(r.MIDI_GetPPQPosFromProjQN(row.take, qe)))
        local t = tk(row.take)
        local vel = ((inc.vel or 0) > 0 and inc.vel ~= row.vel) and inc.vel or nil
        if sp ~= row.sp or ep ~= row.ep or inc.pitch ~= row.pitch or vel then
          t.setN[#t.setN + 1] = { idx = row.idx, sp = sp, ep = ep, pitch = inc.pitch, vel = vel }
          edits = edits + 1
        end
        -- a moved note takes its notation event along (contents are
        -- re-rendered below, per take, once every note is in place)
        if row.ev and (sp ~= row.sp or inc.pitch ~= row.pitch) then
          local msg = C.build_notation(row.chan, inc.pitch, row.nf and row.nf.fields or {})
          if msg then t.setT[#t.setT + 1] = { idx = row.ev.idx, ppq = sp, msg = msg }
          else t.delT[#t.delT + 1] = row.ev.idx end
        end
      else
        remove(row)          -- moved out of its item: re-create where it belongs
        add(inc)
      end
    elseif op.k == "add" then
      add(incoming[op.inc])
    else
      remove(snap.rows[op.ex])
    end
  end
  for _, t in ipairs(order) do
    local take = t.take
    local delT, delN = uniq_desc(t.delT), uniq_desc(t.delN)
    for _, i in ipairs(delT) do r.MIDI_DeleteTextSysexEvt(take, i) end
    for _, i in ipairs(delN) do r.MIDI_DeleteNote(take, i) end
    for _, s in ipairs(t.setN) do
      r.MIDI_SetNote(take, s.idx - count_below(delN, s.idx), nil, nil, s.sp, s.ep, nil, s.pitch, s.vel, true)
    end
    for _, s in ipairs(t.setT) do
      r.MIDI_SetTextSysexEvt(take, s.idx - count_below(delT, s.idx), nil, nil, s.ppq, 15, s.msg, true)
    end
    for _, s in ipairs(t.insN) do
      r.MIDI_InsertNote(take, false, false, s.sp, s.ep, 0, s.pitch, s.vel, true)
    end
    for _, s in ipairs(t.insT) do
      r.MIDI_InsertTextSysexEvt(take, false, false, s.ppq, 15, s.msg)
    end
    r.MIDI_Sort(take)
  end

  -- articulation notation: every take of the track is (re-)rendered in
  -- REAPER's notation format with Instrument X's states (slurs span notes,
  -- so a take is rendered as a whole; only changed events are written)
  local snap2 = C.read_track(track, offset, mode, vmap)
  local want = {}
  for _, op in ipairs(C.diff(snap2.wire, incoming)) do
    if op.k == "match" then
      local row, inc = snap2.rows[op.ex], incoming[op.inc]
      if inc.art ~= "" then
        want[row.take] = want[row.take] or {}
        want[row.take][row.idx] = inc.art
      end
    end
  end
  edits = edits + C.render_track(track, mode, vmap, want)

  -- lanes: a lane whose points differ from REAPER's CCs by more than half a
  -- CC step is rewritten wholesale (all channels' events of that CC number)
  local own = {}
  for _, l in ipairs(snap.lanes) do own[l.type] = l end
  for _, inl in ipairs(in_lanes or {}) do
    local cfg = C.LANE_BY_TYPE[inl.type]
    if cfg and not C.lane_equal(own[inl.type], inl, (cfg.hi - cfg.lo) / 127 * 0.51) then
      for _, it in ipairs(items) do
        local _, _, ncc = r.MIDI_CountEvts(it.take)
        for c = ncc - 1, 0, -1 do
          local ok, _, muted, _, chanmsg, _, num = r.MIDI_GetCC(it.take, c)
          if ok and not muted and chanmsg == 176 and num == cfg.cc then r.MIDI_DeleteCC(it.take, c) end
        end
      end
      local touched = {}
      for _, p in ipairs(inl.pts) do
        local qn = offset + p.t / 1e6
        local it = place(qn, qn + 1e-6)
        local ppq = round(r.MIDI_GetPPQPosFromProjQN(it.take, qn))
        r.MIDI_InsertCC(it.take, false, false, ppq, 176, 0, cfg.cc, C.value_to_cc(cfg, p.v))
        touched[it.take] = true
      end
      -- Instrument X lanes are linear: give the CC points linear shapes
      for take in pairs(touched) do
        r.MIDI_Sort(take)
        local _, _, ncc = r.MIDI_CountEvts(take)
        for c = 0, ncc - 1 do
          local ok, _, _, _, chanmsg, _, num = r.MIDI_GetCC(take, c)
          if ok and chanmsg == 176 and num == cfg.cc then r.MIDI_SetCCShape(take, c, 1, 0, true) end
        end
        r.MIDI_Sort(take)
      end
      edits = edits + 1
    end
  end

  if groups then
    local had = {}
    for _, row in ipairs(snap.rows) do had[row.take] = true end
    for _, it in ipairs(items) do
      if had[it.take] and r.ValidatePtr2(0, it.item, "MediaItem*") then
        local _, nn = r.MIDI_CountEvts(it.take)
        if nn == 0 and not C.overlaps(groups, round((it.qs - offset) * 1e6), round((it.qe - offset) * 1e6)) then
          r.DeleteTrackMediaItem(track, it.item)
          edits = edits + 1
        end
      end
    end
  end
  return edits
end

----------------------------------------------------------------------------
-- Instrument X's plugin state, read through REAPER
--
-- The per-note dynamics CURVES are not reachable from Instrument X's
-- scripting API, but the plugin's state (which REAPER fetches on request,
-- exactly as it does for autosave) is the whole Instrument X project as
-- JSON: {"projectPath": .., "projectContent": "<escaped project JSON>"}.
----------------------------------------------------------------------------

local B64 = {}
do
  local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  for i = 1, #alphabet do B64[alphabet:byte(i)] = i - 1 end
end

-- decodes plain base64 and also several padded base64 blocks joined
-- together (the way REAPER stores plugin chunks in a project file)
function C.b64decode(s)
  s = s:gsub("[^%w%+/=]", "")
  local out, n = {}, 0
  local char = string.char
  for seg in s:gmatch("[^=]+") do
    local len = #seg
    local full = len - len % 4
    for i = 1, full, 4 do
      local a, b, c, d = seg:byte(i, i + 3)
      local x = (B64[a] << 18) | (B64[b] << 12) | (B64[c] << 6) | B64[d]
      n = n + 1
      out[n] = char((x >> 16) & 255, (x >> 8) & 255, x & 255)
    end
    local rem = len % 4
    if rem >= 2 then
      local a, b, c = seg:byte(full + 1, full + 3)
      local x = (B64[a] << 18) | (B64[b] << 12) | ((c and B64[c] or 0) << 6)
      n = n + 1
      out[n] = rem == 2 and char((x >> 16) & 255) or char((x >> 16) & 255, (x >> 8) & 255)
    end
  end
  return table.concat(out)
end

-- minimal JSON decoder (objects, arrays, strings, numbers, true/false/null)
function C.json_decode(str, start)
  local pos = start or 1
  local find, sub, byte = string.find, string.sub, string.byte
  local esc = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
  local value
  local function ws() pos = find(str, "[^ \t\r\n]", pos) or (#str + 1) end
  local function str_lit()
    local i, buf = pos + 1, {}
    while true do
      local j = find(str, '["\\]', i)
      if not j then error("json: unterminated string") end
      buf[#buf + 1] = sub(str, i, j - 1)
      if byte(str, j) == 34 then pos = j + 1; return table.concat(buf) end
      local c = sub(str, j + 1, j + 1)
      if c == "u" then
        local cp = tonumber(sub(str, j + 2, j + 5), 16)
        i = j + 6
        if cp >= 0xD800 and cp <= 0xDBFF and sub(str, i, i + 1) == "\\u" then
          cp = 0x10000 + (cp - 0xD800) * 0x400 + (tonumber(sub(str, i + 2, i + 5), 16) - 0xDC00)
          i = i + 6
        end
        buf[#buf + 1] = utf8.char(cp)
      else
        buf[#buf + 1] = esc[c] or c
        i = j + 2
      end
    end
  end
  function value()
    ws()
    local c = byte(str, pos)
    if c == 123 then                                   -- {
      pos = pos + 1
      local obj = {}
      ws()
      if byte(str, pos) == 125 then pos = pos + 1; return obj end
      while true do
        ws()
        local k = str_lit()
        ws()
        pos = pos + 1                                  -- :
        obj[k] = value()
        ws()
        local d = byte(str, pos)
        pos = pos + 1
        if d == 125 then return obj end
      end
    elseif c == 91 then                                -- [
      pos = pos + 1
      local arr, n = {}, 0
      ws()
      if byte(str, pos) == 93 then pos = pos + 1; return arr end
      while true do
        n = n + 1
        arr[n] = value()
        ws()
        local d = byte(str, pos)
        pos = pos + 1
        if d == 93 then return arr end
      end
    elseif c == 34 then
      return str_lit()
    elseif c == 116 then pos = pos + 4; return true
    elseif c == 102 then pos = pos + 5; return false
    elseif c == 110 then pos = pos + 4; return nil
    else
      local s, e = find(str, "^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
      if not s then error("json: unexpected character at " .. pos) end
      pos = e + 1
      return tonumber(sub(str, s, e))
    end
  end
  local v = value()
  return v, pos
end

-- every Instrument X instance in the project: { track=, fx=, name= }
-- Whether any of this is on offer at all.
--
-- The link is not part of a release yet. It works, and it is used, but it is the one
-- thing here that leans on a second program and on a script running inside it, and a
-- half-answer to that is worse than no answer at all. So it is held back: where this
-- says no, nothing about Instrument X is drawn on a surface, nothing of it is in Options
-- or in the action list, and the mirror does not run.
--
-- The one question every way in asks, so there is a single place to take the holding
-- back out again when the time comes.
function C.is_enabled()
  return C.is_dev()
end

-- Dev mode, on the same terms as the scripts themselves use it: where the thing is
-- installed.
local DEV = "jesperankarfeldt"

-- The paths that answer it: this file's own, and REAPER's own. Both, because in dev a
-- module is loaded out of the private repo while the package it belongs to sits in the
-- public one, and either of those is the same machine. A function rather than two reads
-- inline so the question can be put to a path that is not this one's.
function C.dev_paths()
  return debug.getinfo(1, "S").source:match("^@(.*)") or "",
         (r.GetResourcePath and r.GetResourcePath()) or ""
end

local isDev
function C.is_dev()
  if isDev == nil then
    isDev = false
    for _, path in ipairs({ C.dev_paths() }) do
      if path:find(DEV, 1, true) then
        isDev = true
        break
      end
    end
  end
  return isDev
end

-- Ask again. Read once otherwise: the answer is where this is installed, which does not
-- move while REAPER is running.
function C.forget_dev() isDev = nil end

-- Whether Instrument X is on this computer at all.
--
-- Asked of REAPER's plugin list rather than of the filesystem: a copy of the app REAPER
-- has never scanned is nothing any of this can reach, and everything offered here comes
-- down to the plugin in the end -- the tracks it adds, the window a linked track's name
-- opens, the project state the instruments are read from.
--
-- Read once. A plugin installed while REAPER is running is not in its list either until
-- the folders are rescanned, which is its own restart of this question.
--
-- Where REAPER is too old to be asked, nothing is hidden: an offer that cannot be taken
-- says what it would have done, where a missing one says nothing at all.
local isInstalled
function C.is_installed()
  if isInstalled == nil then
    if not r.EnumInstalledFX then return true end
    isInstalled = false
    local i = 0
    while true do
      local ok, name = r.EnumInstalledFX(i)
      if not ok then break end
      if name and name:find("Instrument X", 1, true) then
        isInstalled = true
        break
      end
      i = i + 1
    end
  end
  return isInstalled
end

-- Ask REAPER again next time. For after the plugin folders have been rescanned, which is
-- the one thing that changes the answer without restarting anything.
function C.forget_installed() isInstalled = nil end

-- Which of the two an effect is. Both are called "Instrument X", and only one of them is
-- an instrument: the ARA plugin is the audio path, it works on the items on the track it
-- sits on, and it hears no MIDI at all.
function C.ix_is_ara(name)
  return type(name) == "string" and name:find("ARA", 1, true) ~= nil
end

-- Whether the Instrument X instrument is on this track.
--
-- Asked before offering a track an instrument of its own: a track that is running
-- Instrument X is already hearing the part, and a second instrument on top of it would
-- play everything twice.
--
-- The ARA plugin does not count, and used to: it answers to the same "Instrument X" the
-- instrument does, so a track carrying only the ARA plugin -- which plays nothing -- was
-- taken for one that is already playing the part, and was refused an instrument of its
-- own for a reason that was not true of it.
function C.has_ix_plugin(track)
  if not track then return false end
  for fx = 0, r.TrackFX_GetCount(track) - 1 do
    local _, name = r.TrackFX_GetFXName(track, fx, "")
    if name:find("Instrument X", 1, true) and not C.ix_is_ara(name) then return true end
  end
  return false
end

-- Every Instrument X in the project, the ARA plugin included, each with the id REAPER
-- knows that effect by -- which is the only thing that tells two of them apart, since
-- they are all called the same.
function C.find_ix_instances()
  local out = {}
  for t = -1, r.CountTracks(0) - 1 do
    local tr = t < 0 and r.GetMasterTrack(0) or r.GetTrack(0, t)
    for fx = 0, r.TrackFX_GetCount(tr) - 1 do
      local _, name = r.TrackFX_GetFXName(tr, fx, "")
      if name:find("Instrument X", 1, true) then
        out[#out + 1] = { track = tr, fx = fx, name = name, ara = C.ix_is_ara(name),
                          guid = r.TrackFX_GetFXGUID(tr, fx) }
      end
    end
  end
  return out
end

-- Only the instruments, for choosing between them: the ARA plugin plays nothing and holds
-- no Instrument X project to read, so it is never what a link means.
function C.ix_instruments()
  local out = {}
  for _, inst in ipairs(C.find_ix_instances()) do
    if not inst.ara then out[#out + 1] = inst end
  end
  return out
end

-- The Instrument X window to put in front of someone standing on `track`.
--
-- Its own, if it is running one: that is the instrument playing this part. Otherwise the
-- first instance in the project, because a linked track usually has none -- its notes
-- travel to Instrument X and Instrument X plays them somewhere else.
--
-- A track can carry both the ARA plugin and the plugin. The ARA one is the audio path and
-- has nothing to look at; the editor is in the plugin. So where both are there, the
-- plugin wins, whichever was added first.
--
-- An instance the link has been pinned to wins over all of that, and over the ranking: it
-- was named, and with several Instrument X open the ranking is otherwise a guess that
-- comes out right only when the one being asked about is on the track in front of you.
function C.ix_window_for(track)
  local insts = C.find_ix_instances()
  local pinned = C.get_link_fx(track)
  if pinned then
    for _, inst in ipairs(insts) do
      if inst.guid == pinned then return inst end
    end
  end
  -- 0 = this track's plugin, 1 = this track's ARA, 2 = another track's plugin,
  -- 3 = another track's ARA. Strictly better wins, so a tie keeps the earlier one.
  local function rank(inst)
    return ((track and inst.track == track) and 0 or 2)
         + (inst.ara and 1 or 0)
  end
  local best
  for _, inst in ipairs(insts) do
    if not best or rank(inst) < rank(best) then best = inst end
  end
  return best
end

-- Floats that window. False when the project is not running Instrument X at all.
function C.show_ix_window(track)
  local inst = C.ix_window_for(track)
  if not inst then return false end
  r.TrackFX_Show(inst.track, inst.fx, 3)
  return true
end

-- the plugin chunk (base64) of an instance; REAPER asks the plugin for it
function C.ix_chunk(inst)
  local ok, b64 = r.TrackFX_GetNamedConfigParm(inst.track, inst.fx, "vst_chunk")
  return ok and b64 or nil
end

-- plugin chunk (base64) -> the Instrument X project table, or nil + reason
function C.ix_project_from_chunk(b64)
  local raw = C.b64decode(b64)
  local s = raw:find('{"project', 1, true)
  if not s then return nil, "no Instrument X project in the plugin state" end
  local ok, outer = pcall(C.json_decode, raw, s)
  if not ok or type(outer) ~= "table" or type(outer.projectContent) ~= "string" then
    return nil, "plugin state not understood"
  end
  local ok2, proj = pcall(C.json_decode, outer.projectContent)
  if not ok2 or type(proj) ~= "table" then return nil, "project JSON not understood" end
  return proj
end

-- one Instrument X track's notes with their dynamics, absolute blicks:
-- { onset, dur, pitch, dynamic (nil = Auto), curve = { t1, v1, t2, v2, ... } }
-- (curve times are relative to the note onset, values are offsets added to
-- the note's dynamic)
function C.ix_track_dynamics(proj, ixname)
  local lib = {}
  for _, g in ipairs(proj.library or {}) do lib[g.uuid] = g end
  for _, t in ipairs(proj.tracks or {}) do
    if t.name == ixname then
      local out = {}
      local function add(g, off)
        for _, n in ipairs(g and g.notes or {}) do
          local a = n.attributes or {}
          out[#out + 1] = { onset = n.onset + (off or 0), dur = n.duration, pitch = n.pitch,
                            dynamic = a.dynamic, curve = n.dynamics and n.dynamics.points or {},
                            mode = n.dynamics and n.dynamics.mode }
        end
      end
      add(t.mainGroup, t.mainRef and t.mainRef.blickOffset)
      for _, ref in ipairs(t.groups or {}) do add(lib[ref.groupID], ref.blickOffset) end
      table.sort(out, function(a, b) if a.onset ~= b.onset then return a.onset < b.onset end return a.pitch < b.pitch end)
      return out
    end
  end
  return nil
end

----------------------------------------------------------------------------
-- Dynamics curves -> CC1 (Instrument X -> REAPER)
----------------------------------------------------------------------------

C.DYN_CC = 1

function C.dyn_mirror_on() return r.GetExtState(C.SECTION, "dyncc") ~= "off" end

local function curve_at(cps, t)
  if #cps == 0 then return 0 end
  if t <= cps[1].t then return cps[1].v end
  for i = 2, #cps do
    if t <= cps[i].t then
      local a, b = cps[i - 1], cps[i]
      if b.t == a.t then return b.v end
      return a.v + (b.v - a.v) * (t - a.t) / (b.t - a.t)
    end
  end
  return cps[#cps].v
end

-- the CC contour for an Instrument X track's notes: { {t=µQN, ch=, val=, shape=}, ... }
-- Each note gets its level (dynamic + curve offset) at its start and at
-- its curve points, linear in between; its last point holds (square shape)
-- until the next note on that channel. Notes are matched to the REAPER notes
-- in snap for their channel, and (for Auto notes) their level = velocity.
-- Notes starting together on one channel: the lowest one's curve is used.
function C.dynamics_contour(ixnotes, snap)
  local P = C.P
  local byp = {}
  for _, row in ipairs(snap.rows) do
    local l = byp[row.pitch]
    if not l then l = {}; byp[row.pitch] = l end
    l[#l + 1] = row
  end
  local chans = {}
  for _, n in ipairs(ixnotes) do
    local s = P.blick_to_uqn(n.onset)
    local best, bd
    for _, row in ipairs(byp[n.pitch] or {}) do
      local d = math.abs(row.b.s - s)
      if d <= 2000 and (not best or d < bd) then best, bd = row, d end
    end
    if best then
      local cps = {}
      for k = 1, #n.curve - 1, 2 do
        cps[#cps + 1] = { t = best.b.s + P.blick_to_uqn(n.curve[k]), v = n.curve[k + 1] }
      end
      table.sort(cps, function(a, b) return a.t < b.t end)
      local list = chans[best.chan]
      if not list then list = {}; chans[best.chan] = list end
      list[#list + 1] = { s = best.b.s, e = best.b.e, pitch = n.pitch, cps = cps,
        base = type(n.dynamic) == "number" and n.dynamic or (best.vel / 127) }
    end
  end
  local pts = {}
  for ch, list in pairs(chans) do
    table.sort(list, function(a, b) if a.s ~= b.s then return a.s < b.s end return a.pitch < b.pitch end)
    local kept = {}
    for _, x in ipairs(list) do
      if #kept == 0 or x.s > kept[#kept].s then kept[#kept + 1] = x end
    end
    for i, x in ipairs(kept) do
      local seg_end = x.e
      if kept[i + 1] and kept[i + 1].s < seg_end then seg_end = kept[i + 1].s end
      local function val(o)
        return math.max(0, math.min(127, math.floor((x.base + o) * 127 + 0.5)))
      end
      pts[#pts + 1] = { t = x.s, ch = ch, val = val(curve_at(x.cps, x.s)), shape = 1 }
      for _, cp in ipairs(x.cps) do
        if cp.t > x.s and cp.t < seg_end then
          pts[#pts + 1] = { t = cp.t, ch = ch, val = val(cp.v), shape = 1 }
        end
      end
      pts[#pts].shape = 0
    end
  end
  table.sort(pts, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.ch < b.ch end)
  return pts
end

-- make the track's CC events of number cc equal to pts (all channels).
-- dry = true: only report whether anything would change. Returns the
-- number of events written (0 = already equal).
function C.write_cc_contour(track, offset, cc, pts, dry)
  local items = {}
  for i = 0, r.CountTrackMediaItems(track) - 1 do
    local item = r.GetTrackMediaItem(track, i)
    local take = r.GetActiveTake(item)
    if take and r.TakeIsMIDI(take) and r.GetMediaItemInfo_Value(item, "B_MUTE") == 0 then
      local pos = r.GetMediaItemInfo_Value(item, "D_POSITION")
      local len = r.GetMediaItemInfo_Value(item, "D_LENGTH")
      items[#items + 1] = { take = take, qs = r.TimeMap2_timeToQN(0, pos), qe = r.TimeMap2_timeToQN(0, pos + len) }
    end
  end
  -- desired events, as REAPER will store them (one per take/ppq/channel)
  local want, seen = {}, {}
  for _, p in ipairs(pts) do
    local qn = offset + p.t / 1e6
    for _, it in ipairs(items) do
      if qn >= it.qs - C.EPS and qn < it.qe - C.EPS then
        local ppq = C.round(r.MIDI_GetPPQPosFromProjQN(it.take, qn))
        local key = tostring(it.take) .. "|" .. ppq .. "|" .. p.ch
        local w = { take = it.take, ppq = ppq, ch = p.ch, val = p.val, shape = p.shape }
        if seen[key] then want[seen[key]] = w else want[#want + 1] = w; seen[key] = #want end
        break
      end
    end
  end
  local function sig(lines) table.sort(lines); return table.concat(lines, ",") end
  local equal = true
  for _, it in ipairs(items) do
    local have, need = {}, {}
    local _, _, ncc = r.MIDI_CountEvts(it.take)
    for c = 0, ncc - 1 do
      local ok, _, _, ppq, chanmsg, ch, num, val = r.MIDI_GetCC(it.take, c)
      if ok and chanmsg == 176 and num == cc then
        local _, shape = r.MIDI_GetCCShape(it.take, c)
        have[#have + 1] = ("%d|%d|%d|%d"):format(C.round(ppq), ch, val, shape or 0)
      end
    end
    for _, w in ipairs(want) do
      if w.take == it.take then need[#need + 1] = ("%d|%d|%d|%d"):format(w.ppq, w.ch, w.val, w.shape) end
    end
    if sig(have) ~= sig(need) then equal = false; break end
  end
  if equal then return 0 end
  if dry then return 1 end
  for _, it in ipairs(items) do
    local _, _, ncc = r.MIDI_CountEvts(it.take)
    for c = ncc - 1, 0, -1 do
      local ok, _, _, _, chanmsg, _, num = r.MIDI_GetCC(it.take, c)
      if ok and chanmsg == 176 and num == cc then r.MIDI_DeleteCC(it.take, c) end
    end
  end
  local shapes, touched = {}, {}
  for _, w in ipairs(want) do
    r.MIDI_InsertCC(w.take, false, false, w.ppq, 176, w.ch, cc, w.val)
    shapes[tostring(w.take) .. "|" .. w.ppq .. "|" .. w.ch] = w.shape
    touched[w.take] = true
  end
  for take in pairs(touched) do
    r.MIDI_Sort(take)
    local _, _, ncc = r.MIDI_CountEvts(take)
    for c = 0, ncc - 1 do
      local ok, _, _, ppq, chanmsg, ch, num = r.MIDI_GetCC(take, c)
      if ok and chanmsg == 176 and num == cc then
        local sh = shapes[tostring(take) .. "|" .. C.round(ppq) .. "|" .. ch]
        if sh then r.MIDI_SetCCShape(take, c, sh, 0, true) end
      end
    end
    r.MIDI_Sort(take)
  end
  return #want
end

----------------------------------------------------------------------------
-- Popup menu helper (gfx.showmenu)
----------------------------------------------------------------------------

-- entries: { label=, fn=, checked=, grayed= } | { sep=true } | { sub="Title", items={...} }
function C.popup(entries)
  local parts, fns = {}, {}
  local function clean(s) return (tostring(s):gsub("|", "/")) end
  local function add(list)
    for _, e in ipairs(list) do
      if e.sep then
        parts[#parts + 1] = ""
      elseif e.sub then
        parts[#parts + 1] = ">" .. clean(e.sub)
        add(e.items)
        parts[#parts] = "<" .. parts[#parts]
      else
        parts[#parts + 1] = (e.grayed and "#" or "") .. (e.checked and "!" or "") .. clean(e.label)
        fns[#fns + 1] = e.fn or false
      end
    end
  end
  add(entries)
  local focus = C.remember_focus()
  local x, y = r.GetMousePosition()
  gfx.init("IX Link", 0, 0, 0, x, y)
  gfx.x, gfx.y = gfx.screentoclient(x, y)
  local choice = gfx.showmenu(table.concat(parts, "|"))
  gfx.quit()
  local fn = fns[choice]
  local ok, err = true, nil
  if fn then ok, err = pcall(fn) end
  -- picked or cancelled: back to the window that had focus (MIDI editor, ...)
  C.restore_focus(focus)
  if not ok then error(err, 0) end
end

-- the window with keyboard focus (and its top-level window), via the
-- js_ReaScriptAPI or SWS extension when installed
function C.remember_focus()
  local f = { ed = r.MIDIEditor_GetActive() }
  if r.JS_Window_GetFocus then
    f.hwnd = r.JS_Window_GetFocus()
    f.top = r.JS_Window_GetForeground and r.JS_Window_GetForeground() or nil
  elseif r.BR_Win32_GetFocus then
    f.hwnd = r.BR_Win32_GetFocus()
    f.top = r.BR_Win32_GetForegroundWindow and r.BR_Win32_GetForegroundWindow() or nil
  end
  return f
end

function C.restore_focus(f)
  if not f then return end
  local function valid(h)
    if not h then return false end
    if r.JS_Window_IsWindow then return r.JS_Window_IsWindow(h) end
    return true
  end
  local top = valid(f.top) and f.top or (f.ed and valid(f.ed) and f.ed) or nil
  local hwnd = valid(f.hwnd) and f.hwnd or top
  if r.JS_Window_SetForeground then
    if top then r.JS_Window_SetForeground(top) end
    if hwnd then r.JS_Window_SetFocus(hwnd) end
  elseif r.BR_Win32_SetFocus then
    if top and r.BR_Win32_SetForegroundWindow then r.BR_Win32_SetForegroundWindow(top) end
    if hwnd then r.BR_Win32_SetFocus(hwnd) end
  end
end

-- the track a menu script should act on: the MIDI editor's when one is
-- active, else the first selected track
function C.context_track()
  local ed = r.MIDIEditor_GetActive()
  local take = ed and r.MIDIEditor_GetTake(ed)
  if take and r.ValidatePtr2(0, take, "MediaItem_Take*") then
    return r.GetMediaItemTake_Track(take), take
  end
  return r.GetSelectedTrack(0, 0), nil
end

-- a mouse button (left, right, middle) is down anywhere; needs the
-- js_ReaScriptAPI extension, else always false (no deferral)
function C.mouse_held()
  if r.JS_Mouse_GetState then return r.JS_Mouse_GetState(1 | 2 | 64) ~= 0 end
  return false
end

function C.service_running()
  local t = tonumber(r.GetExtState(C.SECTION, "service_alive"))
  return t ~= nil and math.abs(os.time() - t) <= 3
end

return C
