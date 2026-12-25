-- @noindex
-- The Instrument X link's setup menu.
--
-- Opened from the List Overview -- by "Link track to Instrument X" on a track that has
-- no articulation script, and from the Options button on one that is linked -- and by
-- its own action.
--
-- Link the selected track (or the MIDI editor's track) to an Instrument X track,
-- pull/push, offset, defaults, and whether the mirror is running.

local export = {}

local r = reaper
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "instrument_x_core.lua")

export.core = C

-- Up a level from Functions/, which is where the scripts proper live.
local scripts = dir:gsub("[Ff]unctions[/\\]$", "")
local SERVER = scripts .. "Saxmand_Articulation_Background Server.lua"
local ARTS = scripts .. "Saxmand_Articulation_Instrument X Articulations.lua"
local SETUP = scripts .. "Saxmand_Articulation_Instrument X Setup.lua"

-- The actions, under the names they have now.
--
-- These were their own scripts in their own folder, registered from here the first time
-- the menu was opened. The folder has gone and the registrations with it, so the old ones
-- are taken out of the action list before the new ones go in -- otherwise the list keeps
-- three entries that point at nothing and cannot be told from the three that work.
local function register()
  if r.GetExtState(C.SECTION, "registered_v2") == "1" then return end
  local gone = "IX Link/IXLink - "
  local home = r.GetResourcePath() .. package.config:sub(1, 1) .. "Scripts" ..
               package.config:sub(1, 1) .. gone:gsub("/", package.config:sub(1, 1))
  for _, old in ipairs({ "Service (background).lua", "Setup menu.lua",
                         "Articulations for selected notes.lua" }) do
    r.AddRemoveReaScript(false, 0, home .. old, false)
    r.AddRemoveReaScript(false, 32060, home .. old, false)
  end
  r.AddRemoveReaScript(true, 0, ARTS, false)
  r.AddRemoveReaScript(true, 32060, ARTS, false)
  r.AddRemoveReaScript(true, 0, SETUP, false)
  r.AddRemoveReaScript(true, 32060, SETUP, true)
  r.SetExtState(C.SECTION, "registered_v2", "1", true)
end

-- The mirror runs inside the Background Server now, so "start the service" is "make sure
-- the Background Server is running" -- it picks the link up by itself as soon as a track
-- is linked.
local function server_running()
  local id = r.AddRemoveReaScript(true, 0, SERVER, false)
  return id and id > 0 and r.GetToggleCommandState(id) == 1
end

local function start_service()
  local id = r.AddRemoveReaScript(true, 0, SERVER, false)
  if id and id > 0 and r.GetToggleCommandState(id) < 1 then
    r.Main_OnCommand(id, 1)
    r.RefreshToolbar2(0, id)
  end
end

local function stop_service()
  local id = r.AddRemoveReaScript(true, 0, SERVER, false)
  if id and id > 0 and r.GetToggleCommandState(id) == 1 then
    r.SetToggleCommandState(0, id, 0)
    r.RefreshToolbar2(0, id)
  end
end

-- Nothing has been heard from Instrument X.
--
-- The bridge writes its list of tracks on a heartbeat, so a list older than a few seconds
-- means the bridge is not running -- and with no list there is nothing to link a track
-- to, which is most of what this menu is for. Rather than a menu of things that cannot be
-- done, the top of it becomes the step that comes first, and under that the one thing
-- that can be done from REAPER's side: putting Instrument X on a track to begin with.
--
-- The rest of the menu is left below it. A project can have links in it while Instrument
-- X happens to be closed, and unlinking, pushing and the settings all still mean
-- something then.
local function no_bridge(add)
  add({ label = "Run bridge script in Instrument X to see options", grayed = true })
  add({ sep = true })
  local tracks = require("instrument_x_tracks")
  local function offer(label, opts, tip)
    add({ label = label, tip = tip, fn = function()
      local ok, why = tracks.add(opts)
      if not ok then r.MB(tostring(why), "Instrument X", 0) end
    end })
  end
  offer("Add Instrument X ARA to a new track", { ara = true })
  offer("Add Instrument X Plugin to a new track", { plugin = true })
  offer("Add Instrument X ARA+Plugin to a new track", { ara = true, plugin = true })
  -- The tracks and the sends are REAPER's half of multi out. The other half is a switch
  -- inside Instrument X, which nothing out here can reach, and which it only reports to
  -- REAPER as it loads -- so the switch has to be thrown and the session opened again
  -- before the extra outputs exist at all.
  local multiOutTip =
    "Switch multi out on inside Instrument X as well:\n" ..
    "this lays out the tracks and the sends, and the outputs\n" ..
    "themselves are the instrument's to send.\n\n" ..
    "Then save and reload the session. Instrument X tells REAPER\n" ..
    "how many outputs it has as it loads, so until then REAPER\n" ..
    "still sees the one pair."
  for _, n in ipairs({ 4, 8, 16 }) do
    offer(("Add Instrument X ARA+Plugin with %d instruments multi out"):format(n),
          { ara = true, plugin = true, instruments = n }, multiOutTip)
  end
end

-- Builds the menu. What draws it is the caller's business: gfx out of a plain action,
-- ImGui out of a surface.
function export.entries()
-- Held back until the link is part of a release (C.is_enabled). An empty menu rather
-- than a built one, so nothing here registers its actions or touches the link folder on
-- a machine where none of it is on offer.
if not C.is_enabled() then return {} end
local track = C.context_track()
register()
C.ensure_dir()
pcall(C.ensure_notation)   -- old projects: older notation meaning / the other style
local running = server_running()
local entries = {}
local function add(e) entries[#entries + 1] = e end

if not C.fresh_roster() then
  no_bridge(add)
  add({ sep = true })
end

if not track then
  add({ label = "IX Link: select a track first", grayed = true })
else
  local _, tname = r.GetTrackName(track)
  local guid = r.GetTrackGUID(track)
  local ixname, offset, auto_off = C.get_link(track)

  local function send_to(tr, cmd, name)
    r.SetExtState(C.SECTION, "cmd_" .. r.GetTrackGUID(tr), cmd .. "|" .. name, false)
    start_service()
  end
  local function send(cmd, name) send_to(track, cmd, name or ixname) end

  local function has_notes(tr)
    for i = 0, r.CountTrackMediaItems(tr) - 1 do
      local take = r.GetActiveTake(r.GetTrackMediaItem(tr, i))
      if take and r.TakeIsMIDI(take) then
        local _, n = r.MIDI_CountEvts(take)
        if n > 0 then return true end
      end
    end
    return false
  end

  local function name_of(tr) local _, n = r.GetTrackName(tr) return n end

  -- the tracks a link choice applies to: every selected track (top to
  -- bottom) when several are selected and this track is one of them
  local targets = { track }
  if r.CountSelectedTracks(0) > 1 and r.IsTrackSelected(track) then
    targets = {}
    for i = 0, r.CountSelectedTracks(0) - 1 do targets[#targets + 1] = r.GetSelectedTrack(0, i) end
  end
  local multi = #targets > 1

  -- link pairs = { {track, ixname}, ... }; one question for all of them
  local function link_pairs(plan, left_out)
    local valid = {}
    for _, p in ipairs(plan or {}) do if p[2] and p[2] ~= "" then valid[#valid + 1] = p end end
    if #valid == 0 then return end
    local any_notes = false
    for _, p in ipairs(valid) do if has_notes(p[1]) then any_notes = true end end
    local cmd_notes = "pull"
    if #valid > 1 or any_notes then
      local lines = {}
      for i, p in ipairs(valid) do
        if i > 12 then lines[#lines + 1] = ("   … and %d more"):format(#valid - 12) break end
        lines[#lines + 1] = ("   %s  ->  %s"):format(name_of(p[1]), C.display_name(p[2]))
      end
      local msg = ("Link to Instrument X:\n\n%s\n"):format(table.concat(lines, "\n"))
      if left_out and left_out > 0 then
        msg = msg .. ("\n%d selected track%s left unlinked: the Instrument X list ends there.\n")
          :format(left_out, left_out == 1 and " is" or "s are")
      end
      local a
      if any_notes then
        a = r.MB(msg .. "\nFor tracks that already have notes:\n\n" ..
          "YES  = Instrument X -> REAPER\n        (take Instrument X's notes and articulations)\n\n" ..
          "NO   = REAPER -> Instrument X\n        (REAPER's notes and notation replace Instrument X's)", "IX Link", 3)
        if a == 2 then return end
        cmd_notes = a == 6 and "pull" or "push"
      else
        a = r.MB(msg, "IX Link", 1)
        if a ~= 1 then return end
      end
    end
    r.Undo_BeginBlock()
    for _, p in ipairs(valid) do
      C.set_link(p[1], p[2])
      if C.rename_on_link() then r.GetSetMediaTrackInfo_String(p[1], "P_NAME", C.display_name(p[2]), true) end
    end
    r.Undo_EndBlock(#valid > 1 and ("IX Link: link %d tracks to Instrument X"):format(#valid)
                    or "IX Link: link track to Instrument X", -1)
    for _, p in ipairs(valid) do
      send_to(p[1], has_notes(p[1]) and cmd_notes or "pull", p[2])
    end
  end

  add({ label = "IX Link — " .. tname .. (multi and ("  (+%d more selected)"):format(#targets - 1) or ""), grayed = true })
  local status = r.GetExtState(C.SECTION, "status_" .. guid)
  if not ixname then status = "Not linked"
  elseif not running then status = "Linked to '" .. C.display_name(ixname) .. "' · service not running"
  elseif status == "" then status = "Linked to '" .. C.display_name(ixname) .. "' · starting…" end
  add({ label = status, grayed = true })
  if ixname and C.get_instrument(ixname) then add({ label = "Instrument: " .. C.get_instrument(ixname), grayed = true }) end
  add({ sep = true })

  -- Instrument X's tracks in its own order (the bridge lists them so),
  -- numbered as they appear there: 01. Flute, 02. Oboe, ...
  local roster = C.roster()
  -- instruments come from Instrument X's plugin state; read it now if any
  -- listed track's instrument is not known yet
  do
    local missing = ixname and not C.get_instrument(ixname)
    for _, n in ipairs(roster) do if not C.get_instrument(n) then missing = true end end
    if missing then pcall(C.refresh_instruments) end
  end
  local numfmt = #roster >= 100 and "%03d. %s" or "%02d. %s"
  local sub = {}
  for i, n in ipairs(roster) do
    local inst = C.get_instrument(n)
    local shown = C.display_name(n)
    sub[#sub + 1] = { label = numfmt:format(i, shown) .. ((inst and inst ~= shown) and ("  —  " .. inst) or "")
                              .. (C.ix_alive(n) and "" or "  (not seen)"),
                      checked = n == ixname, fn = function()
      -- several tracks: the first gets this one, the next the following one, ...
      local plan = {}
      for k, tr in ipairs(targets) do
        if roster[i + k - 1] then plan[#plan + 1] = { tr, roster[i + k - 1] } end
      end
      link_pairs(plan, #targets - #plan)
    end }
  end
  if multi and #sub > 0 then
    table.insert(sub, 1, { label = ("%d selected tracks: the first links to the one you pick, the next to the one below, …")
                                   :format(#targets), grayed = true })
    table.insert(sub, 2, { sep = true })
  end
  if #sub == 0 then
    sub[#sub + 1] = { label = "(no Instrument X tracks seen — run the Articulation System Bridge script in Instrument X)", grayed = true }
  end
  sub[#sub + 1] = { sep = true }
  sub[#sub + 1] = { label = "Rename REAPER track to the same name", checked = C.rename_on_link(), fn = function()
    local on = not C.rename_on_link()
    C.set_rename_on_link(on)
    -- turning it on renames already linked tracks right away
    if on then
      r.Undo_BeginBlock()
      for _, tr in ipairs(targets) do
        local lname = C.get_link(tr)
        local shown = C.display_name(lname)
        if shown and shown ~= name_of(tr) then r.GetSetMediaTrackInfo_String(tr, "P_NAME", shown, true) end
      end
      r.Undo_EndBlock("IX Link: rename tracks to their Instrument X names", -1)
    end
  end }
  sub[#sub + 1] = { sep = true }
  sub[#sub + 1] = { label = multi and "Use each track's own name" or ("Use this track's name ('" .. tname .. "')"),
                    fn = function()
    local plan = {}
    for _, tr in ipairs(targets) do plan[#plan + 1] = { tr, name_of(tr) } end
    link_pairs(plan)
  end }
  sub[#sub + 1] = { label = multi and "Other names…" or "Other name…", fn = function()
    local plan = {}
    for _, tr in ipairs(targets) do
      local cur = C.get_link(tr) or name_of(tr)
      local ok, v = r.GetUserInputs("IX Link", 1,
        ("Instrument X track for '%s':,extrawidth=150"):format(name_of(tr):gsub(",", " ")), cur)
      if not ok then return end
      plan[#plan + 1] = { tr, v }
    end
    link_pairs(plan)
  end }
  add({ sub = ixname and ("Linked to: " .. C.display_name(ixname)) or "Link to Instrument X track", items = sub })

  if ixname then
    add({ label = "Unlink", fn = function()
      r.Undo_BeginBlock()
      C.set_link(track, "")
      r.Undo_EndBlock("IX Link: unlink track", -1)
    end })
    add({ sep = true })
    add({ label = "Pull now  (Instrument X → REAPER)", fn = function() send("pull") end })
    add({ label = "Push now  (REAPER → Instrument X)", fn = function() send("push") end })
    local function set_offset(v, what)
      r.Undo_BeginBlock()
      C.set_link(track, ixname, v)
      r.Undo_EndBlock("IX Link: " .. what, -1)
    end
    add({ sub = ("Start offset: %s (QN %g)"):format(auto_off and "project start" or "manual", offset), items = {
      { label = ("Follow the project (IX start = REAPER bar 1, now QN %g)"):format(C.project_offset()),
        checked = auto_off, fn = function() set_offset("auto", "offset follows project") end },
      { label = "Manual…", checked = not auto_off, fn = function()
        local ok, v = r.GetUserInputs("IX Link", 1,
          "Start offset in quarter notes (REAPER QN that maps to IX 0):,extrawidth=60", tostring(offset))
        local n = ok and tonumber(v)
        if n then set_offset(n, "set start offset") end
      end },
    } })
    -- Which Instrument X this link means, where the project is running more than one.
    --
    -- They are all called the same thing and the link pairs by Instrument X track name,
    -- so nothing out here can tell two of them apart by itself. Offered only where the
    -- question exists: more than one instrument in the project, or a choice already made
    -- that somebody may want to see and undo.
    local insts = C.ix_instruments()
    local pinnedFx = C.get_link_fx(track)
    if #insts > 1 or pinnedFx then
      local perTrack = {}
      for _, inst in ipairs(insts) do perTrack[inst.track] = (perTrack[inst.track] or 0) + 1 end
      local master = r.GetMasterTrack(0)
      local function where(inst)
        local w = inst.track == master and "Master" or name_of(inst.track)
        if w == "" then w = "unnamed track" end
        -- Two on one track read the same otherwise: all that is left to tell them apart
        -- by is where in the chain each one sits.
        if (perTrack[inst.track] or 0) > 1 then return ("%s · fx %d"):format(w, inst.fx + 1) end
        return w
      end
      local items, chosen = {}, nil
      for _, inst in ipairs(insts) do
        local isIt = pinnedFx ~= nil and inst.guid == pinnedFx
        local label = where(inst)
        if isIt then chosen = label end
        items[#items + 1] = { label = label, checked = isIt, fn = function()
          r.Undo_BeginBlock()
          C.set_link_fx(track, inst.guid)
          r.Undo_EndBlock("IX Link: choose Instrument X instance", -1)
        end }
      end
      table.insert(items, 1, { sep = true })
      table.insert(items, 1, { label = "Automatic (the first one holding this track)",
        checked = chosen == nil, fn = function()
          r.Undo_BeginBlock()
          C.set_link_fx(track, nil)
          r.Undo_EndBlock("IX Link: Instrument X instance automatic", -1)
        end })
      add({ sub = "Instrument X: " .. (chosen
              or (pinnedFx and "automatic (the one chosen is no longer here)" or "automatic")),
            items = items })
    end

    add({ label = "Rewrite this track's articulations  (tidy up hand-written notation)", fn = function()
      r.Undo_BeginBlock2(0)
      local n = C.render_track(track, C.untagged_mode(), C.vocab_map(C.get_vocab(ixname)))
      r.Undo_EndBlock2(0, "IX Link: rewrite notation", -1)
      if n == 0 then r.MB("Already written the way the articulation setting asks.", "IX Link", 0) end
    end })
    local vocab = C.get_vocab(ixname)
    add({ label = #vocab > 0 and ("Articulations: " .. table.concat(vocab, ", "))
                  or "Articulations: unknown yet (click this track once in Instrument X)", grayed = true })

    -- An instrument of the track's own, for playing the part in from the keyboard.
    -- Instrument X plays what is written, so it is only ever heard live: that is what the
    -- blocker in its container and the marker in the input FX are for.
    add({ sep = true })
    local dummy = require("instrument_x_instrument")
    local held = dummy.describe(track)
    if held then
      add({ label = "Dummy instrument: " .. held .. "  (click to open)", checked = true,
            fn = function() dummy.show(track) end })
      add({ label = "Remove dummy instrument", fn = function()
        r.Undo_BeginBlock2(0)
        dummy.remove(track)
        r.Undo_EndBlock2(0, "IX Link: remove dummy instrument", -1)
      end })
    else
      local allowed, why = dummy.allowedOn(track)
      add({ label = allowed and "Add dummy instrument…"
                    or ("Add dummy instrument — " .. tostring(why)),
            grayed = not allowed,
            -- Which instrument is asked first, in a search field of our own, and the whole
            -- thing is built around the answer. Asked here rather than inside
            -- instrument_x_instrument because the picker is drawn by a surface and the
            -- standalone action has no surface to draw it.
            fn = allowed and function()
              local function build(chosen)
                r.Undo_BeginBlock2(0)
                local ok, failed = dummy.add(track, chosen)
                r.Undo_EndBlock2(0, "IX Link: add dummy instrument", -1)
                if not ok then r.MB("Could not add it: " .. tostring(failed), "IX Link", 0) end
              end
              -- Opened from this menu as an action rather than from a surface, there is
              -- nothing to draw the picker in: REAPER's own browser then, which is what an
              -- empty container opens.
              if not require("instrument_picker").open(
                    "Dummy instrument for '" .. tostring(select(2, r.GetTrackName(track))) .. "'",
                    build) then
                build(nil)
              end
            end or nil })
    end
  end
end

add({ sep = true })

-- actions on every linked track of the project
local function linked_tracks()
  local out = {}
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local name = C.get_link(tr)
    if name then out[#out + 1] = { track = tr, ixname = name } end
  end
  return out
end
local all_linked = linked_tracks()
local function send_all(cmd, question)
  if #all_linked == 0 then return end
  if r.MB(question:format(#all_linked, #all_linked == 1 and "" or "s"), "IX Link", 1) ~= 1 then return end
  for _, l in ipairs(all_linked) do
    r.SetExtState(C.SECTION, "cmd_" .. r.GetTrackGUID(l.track), cmd .. "|" .. l.ixname, false)
  end
  start_service()
end
-- Instrument X tracks renamed to the REAPER tracks' names
local function rename_ix_tracks()
  local ro = C.fresh_roster()
  if not ro then
    r.MB("The Articulation System Bridge doesn't seem to be running in Instrument X.", "IX Link", 0)
    return
  end
  C.heal_links(ro)
  local plan, final = {}, {}
  for _, n in ipairs(ro.names) do final[n] = (final[n] or 0) + 1 end
  for _, l in ipairs(linked_tracks()) do
    local _, want = r.GetTrackName(l.track)
    if want ~= "" and want ~= l.ixname and not want:find("[\t\n]") then
      plan[#plan + 1] = { track = l.track, id = ro.ids[l.ixname] or C.get_link_id(l.track), old = l.ixname, new = want }
      final[l.ixname] = (final[l.ixname] or 1) - 1
      final[want] = (final[want] or 0) + 1
    end
  end
  if #plan == 0 then r.MB("All linked Instrument X tracks already have their REAPER track's name.", "IX Link", 0) return end
  -- names must stay unique in Instrument X (the link pairs by name)
  local ok, clash, lines = {}, {}, {}
  for _, x in ipairs(plan) do
    if final[x.new] > 1 then clash[#clash + 1] = x else ok[#ok + 1] = x end
  end
  for _, x in ipairs(ok) do lines[#lines + 1] = ("   %s  ->  %s"):format(x.old, x.new) end
  local msg = "Rename Instrument X tracks to their REAPER track's name:\n\n" .. table.concat(lines, "\n")
  if #clash > 0 then
    local cl = {}
    for _, x in ipairs(clash) do cl[#cl + 1] = ("   %s  (wanted '%s')"):format(x.old, x.new) end
    msg = msg .. "\n\nSkipped, the name would not be unique in Instrument X:\n" .. table.concat(cl, "\n")
  end
  if #ok == 0 then r.MB(msg, "IX Link", 0) return end
  if r.MB(msg, "IX Link", 1) ~= 1 then return end
  r.Undo_BeginBlock()
  for _, x in ipairs(ok) do
    r.GetSetMediaTrackInfo_String(x.track, "P_EXT:IXLINK_NAME", x.new, true)
    if x.id then r.GetSetMediaTrackInfo_String(x.track, "P_EXT:IXLINK_ID", x.id, true) end
  end
  r.Undo_EndBlock("IX Link: rename Instrument X tracks to match REAPER", -1)
  C.send_ix_renames(ok)
end

-- links whose Instrument X track was renamed before links kept its id:
-- matched again by instrument (in track order)
local function relink_by_instrument()
  local ro = C.fresh_roster()
  if not ro then
    r.MB("The Articulation System Bridge doesn't seem to be running in Instrument X.", "IX Link", 0)
    return
  end
  C.heal_links(ro)
  pcall(C.refresh_instruments)
  local listed, used = {}, {}
  for _, n in ipairs(ro.names) do listed[n] = true end
  local broken = {}
  for _, l in ipairs(linked_tracks()) do
    if listed[l.ixname] then used[l.ixname] = true else broken[#broken + 1] = l end
  end
  if #broken == 0 then r.MB("Every link points at an existing Instrument X track.", "IX Link", 0) return end
  local plan, lost, lines = {}, {}, {}
  for _, l in ipairs(broken) do
    local inst = C.get_instrument(l.ixname)
    local pick
    for _, n in ipairs(ro.names) do
      if not used[n] and inst and C.get_instrument(n) == inst then pick = n break end
    end
    if pick then
      used[pick] = true
      plan[#plan + 1] = { track = l.track, name = pick }
      local _, tn = r.GetTrackName(l.track)
      lines[#lines + 1] = ("   %s:  %s  ->  %s"):format(tn, l.ixname, pick)
    else
      local _, tn = r.GetTrackName(l.track)
      lost[#lost + 1] = ("   %s:  %s  (%s)"):format(tn, l.ixname, inst or "instrument unknown")
    end
  end
  local msg = (#plan > 0 and ("Relink to the Instrument X track with the same instrument:\n\n" .. table.concat(lines, "\n")) or "")
           .. (#lost > 0 and ("\n\nNo match found (link these by hand):\n" .. table.concat(lost, "\n")) or "")
  if #plan == 0 then r.MB(msg, "IX Link", 0) return end
  if r.MB(msg, "IX Link", 1) ~= 1 then return end
  r.Undo_BeginBlock()
  for _, x in ipairs(plan) do C.set_link(x.track, x.name) end
  r.Undo_EndBlock("IX Link: relink tracks by instrument", -1)
end

add({ sub = ("All linked tracks (%d)"):format(#all_linked), items = {
  { label = "Pull all  (Instrument X → REAPER)", grayed = #all_linked == 0, fn = function()
    send_all("pull", "Pull %d linked track%s from Instrument X?\n\n" ..
      "Instrument X's notes, articulations and lanes replace REAPER's on every linked track.")
  end },
  { label = "Push all  (REAPER → Instrument X)", grayed = #all_linked == 0, fn = function()
    send_all("push", "Push %d linked track%s to Instrument X?\n\n" ..
      "REAPER's notes, notation and lanes replace Instrument X's on every linked track.")
  end },
  { sep = true },
  { label = "Rename all Instrument X tracks to match REAPER", grayed = #all_linked == 0, fn = rename_ix_tracks },
  { label = "Relink by instrument (after renaming tracks in Instrument X)", grayed = #all_linked == 0,
    fn = relink_by_instrument },
  { label = "Rename all REAPER tracks to match Instrument X", grayed = #all_linked == 0, fn = function()
    pcall(C.refresh_instruments)          -- instrument names for "Unnamed Track"s
    local n = 0
    r.Undo_BeginBlock()
    for _, l in ipairs(all_linked) do
      local want = C.display_name(l.ixname)
      local _, cur = r.GetTrackName(l.track)
      if want and want ~= "" and want ~= cur then
        r.GetSetMediaTrackInfo_String(l.track, "P_NAME", want, true)
        n = n + 1
      end
    end
    r.Undo_EndBlock(("IX Link: rename %d track%s to match Instrument X"):format(n, n == 1 and "" or "s"), -1)
  end },
} })

-- articulation style: switching rewrites this project's linked tracks now
-- (other projects when they're next opened); meanings never change
local style = C.notation_style()
local function switch_style(to)
  if to == style then return end
  C.set_notation_style(to)
  r.Undo_BeginBlock2(0)
  r.PreventUIRefresh(1)
  local ok, n = pcall(C.ensure_notation_style)
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  r.Undo_EndBlock2(0, to == "notation" and "IX Link: articulations as notation / MusicXML"
                                         or "IX Link: articulations as custom notation text", -1)
  if not ok then r.MB("Rewriting the articulations failed:\n" .. tostring(n), "IX Link", 0) end
end
add({ sub = "Articulations on REAPER notes", items = {
  { label = "Custom notation text  (shown on the notes in the piano roll, copied with them)",
    checked = style == "custom", fn = function() switch_style("custom") end },
  { label = "Notation / MusicXML where possible  (articulations, ornaments, slurs; the rest as notation text)",
    checked = style == "notation", fn = function() switch_style("notation") end },
  { label = "Switching rewrites this project's linked tracks; nothing changes in Instrument X", grayed = true },
} })
local ndm = C.new_dyn_mode()
add({ sub = "New notes drawn in REAPER get dynamics", items = {
  { label = "A fixed dynamic from their velocity", checked = ndm == "fixed",
    fn = function() r.SetExtState(C.SECTION, "newdyn", "fixed", true) end },
  { label = "Auto dynamics (Instrument X chooses; velocity follows)", checked = ndm == "auto",
    fn = function() r.SetExtState(C.SECTION, "newdyn", "auto", true) end },
} })
local lane_items = { { label = "Velocity = note dynamic (both ways)", grayed = true } }
for _, l in ipairs(C.LANES) do
  lane_items[#lane_items + 1] = { label = ("CC%d = %s (%g … %g)"):format(l.cc, l.name, l.lo, l.hi), grayed = true }
end
lane_items[#lane_items + 1] = { label = ("CC%d = dynamics curves inside notes (Instrument X -> REAPER only)"):format(C.DYN_CC), grayed = true }
lane_items[#lane_items + 1] = { label = "(edit C.LANES in instrument_x_core.lua to change)" }
add({ sub = "Dynamics and lanes mirrored", items = lane_items })
add({ label = ("Mirror Instrument X dynamics curves to CC%d"):format(C.DYN_CC), checked = C.dyn_mirror_on(),
      fn = function() r.SetExtState(C.SECTION, "dyncc", C.dyn_mirror_on() and "off" or "on", true) end })
add({ label = "Show notation text on notes (MIDI editor)",
      checked = r.GetToggleCommandStateEx(32060, 42101) == 1,
      fn = function()
        local ed = r.MIDIEditor_GetActive()
        if ed then r.MIDIEditor_OnCommand(ed, 42101) else r.MB("Open a MIDI editor first.", "IX Link", 0) end
      end })
add({ sep = true })
if running then
  add({ label = "Background Server: running  (click to stop)", checked = true, fn = stop_service })
else
  add({ label = "Background Server: stopped  (click to start)", fn = start_service })
end

return entries
end

-- Builds it and shows it at the mouse, in a window of its own. For an action, which has
-- no ImGui context to put it in.
function export.open()
  if not C.is_enabled() then return end
  C.popup(export.entries())
end

----------------------------------------------------------------------------
-- The same menu, drawn by ImGui
----------------------------------------------------------------------------

-- For the surfaces, which have a context of their own already: a menu in it rather than
-- a second window over it, which is what gfx.showmenu costs -- its window takes the focus
-- away from the surface and hands it back afterwards, and on the way it covers whatever
-- the surface was showing.
--
-- Asking and drawing are two steps because of where each has to happen. The ask comes
-- from inside the Options menu or from a row in the list, both of them within something
-- that is itself a popup; a popup opened from in there belongs to that popup and closes
-- with it. So the ask only writes it down, and the surface opens it at the end of its own
-- window, where it stands on its own.

local POPUP = "instrumentXMenu"
-- The entries the open menu is drawing. Built once, when it opens: a menu whose items
-- change under the pointer is not one anybody can aim at, and picking anything closes it.
local shown
-- A surface has asked for it, and has not drawn it yet.
local wanted
-- What was picked, to run once the menu it was picked from has gone.
local pending

function export.request()
  if not C.is_enabled() then return end
  wanted = true
end

-- Whether the menu is on screen, for a surface that wants to know (Esc, say, is the
-- menu's while it is up).
function export.showing()
  return shown ~= nil
end

local function draw(ctx, items, path)
  local chosen
  for i, e in ipairs(items) do
    -- The label is what it says; the id is where it sits. Two entries can read the same
    -- -- "Manual…" appears under more than one heading -- and ### keeps them apart
    -- without putting anything on screen.
    local id = path .. "_" .. i
    if e.sep then
      reaper.ImGui_Separator(ctx)
    elseif e.sub then
      if reaper.ImGui_BeginMenu(ctx, e.sub .. "###" .. id) then
        chosen = draw(ctx, e.items, id) or chosen
        reaper.ImGui_EndMenu(ctx)
      end
    else
      -- A greyed entry is a line of writing rather than a thing to press: the status, the
      -- lanes, what is not installed yet. Disabled rather than merely grey, so a click
      -- lands on nothing and the menu stays where it is.
      local clicked = reaper.ImGui_MenuItem(ctx, e.label .. "###" .. id, nil,
                                            e.checked == true, not e.grayed)
      -- Asked for a greyed entry too: what one of those says is often exactly what wants
      -- explaining, and a disabled item is not hovered without being told to be.
      if e.tip and reaper.ImGui_IsItemHovered(ctx,
              reaper.ImGui_HoveredFlags_AllowWhenDisabled()) then
        reaper.ImGui_SetTooltip(ctx, e.tip)
      end
      if clicked and e.fn then chosen = e.fn end
    end
  end
  return chosen
end

-- Drawn by the surface at the end of its window, every frame.
--
-- The instrument picker goes with it: everything that opens one is in this menu, so a
-- surface that draws the menu draws the picker too and there is one thing for a surface to
-- remember rather than two.
function export.imguiFrame(ctx)
  -- The picker goes with it: it is opened from this menu and from nowhere else, so where
  -- the menu is held back there is nothing for it to be opened by either.
  if not C.is_enabled() then return end
  require("instrument_picker").imguiFrame(ctx)

  -- What was picked last frame, run now. By this point the menu has closed, so the
  -- questions several of these ask -- a Yes/No about which way to copy the notes, a name
  -- to type -- are not a modal dialog standing in the middle of an open menu.
  if pending then
    local fn = pending
    pending = nil
    local ok, err = pcall(fn)
    if not ok then r.MB(tostring(err), "Instrument X", 0) end
  end

  if wanted then
    wanted = nil
    shown = export.entries()
    reaper.ImGui_OpenPopup(ctx, POPUP)
  end

  if reaper.ImGui_BeginPopup(ctx, POPUP) then
    pending = draw(ctx, shown or {}, "ix")
    reaper.ImGui_EndPopup(ctx)
  elseif shown then
    -- Closed, by a pick or by a click somewhere else: let go of the menu it was holding,
    -- so the next one is read off the project as it is then.
    shown = nil
  end
end

return export
