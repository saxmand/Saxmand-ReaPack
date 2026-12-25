-- @noindex
-- The Instrument X link, running in the background.
--
-- This was its own always-on action ("IX Link - Service (background)") before the link
-- became part of the articulation system. The Background Server drives it now, and only
-- while some track in the project is linked -- there is nothing for it to mirror
-- otherwise, and a loop that polls a folder every 150 ms is not something to leave
-- running for a project that has never heard of Instrument X.
--
-- A live two-way mirror between REAPER MIDI tracks and Dreamtonics Instrument X, through
-- the "Articulation System Bridge" script running in Instrument X
-- (articulation_system_bridge.lua). Notes are
-- edited in the native MIDI editor; articulations are notation text on each note
-- ( text "Slur / Staccato" ), velocity is the note's dynamic, and CC7/CC2/CC3 are
-- Gain/Vibrato/Roughness. Tracks are linked from the List Overview or the setup menu.

local export = {}

local r = reaper
local dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])")
local C = dofile(dir .. "instrument_x_core.lua")

export.core = C

local TICK_S = 0.15        -- sync cadence (the bridge polls every 150 ms)
local SCAN_S = 0.5         -- how often linked tracks are re-scanned
local ALIVE_S = 1          -- own heartbeat period
local KILL_S = 0.7         -- pull: how long our heartbeat is withheld
local AWAIT_S = 2.5        -- pull: how long to wait for Instrument X's snapshot

-- How long REAPER keeps the last word after something is edited here.
--
-- The two ends are a folder apart and the bridge polls on its own clock, so for a moment
-- after an edit the snapshot Instrument X is still offering describes what was there
-- before it. Applying that is how a change undid itself, and how an undo came straight
-- back. Nobody edits both ends at once, so for these two seconds anything arriving is
-- taken as the echo it almost always is: the sequence is marked read so it is not
-- considered again, and REAPER's own state goes out instead.
local LOCAL_HOLD_S = 2

local sessions = {}        -- REAPER track GUID -> session
local last_tick, last_scan = 0, 0
local links = {}           -- GUID -> { track, name, offset }
local started = false

local function now() return r.time_precise() end

local function set_status(ses, text)
  if ses.status ~= text then
    ses.status = text
    r.SetExtState(C.SECTION, "status_" .. ses.guid, text, false)
  end
end

local function heartbeat(ses, force)
  if force or now() - (ses.hb or 0) >= ALIVE_S then
    ses.hb = now()
    C.write_epoch(ses.p.ralive, os.time())
  end
end

local function snapshot(ses)
  local mode = C.untagged_mode()
  local vocab, vsig = C.get_vocab(ses.name)
  local sig = C.track_sig(ses.track, ses.offset .. "|" .. mode .. "|" .. vsig)
  if sig ~= ses.sig then
    ses.sig = sig
    ses.snap = C.read_track(ses.track, ses.offset, mode, C.vocab_map(vocab))
  end
  return ses.snap
end

local function publish(ses)
  local snap = snapshot(ses)
  local disk = C.read_seq(ses.p.r2x, "r2x") or 0
  if ses.seq > 0 and disk > ses.seq and not ses.warned then
    ses.warned = true
    r.ShowConsoleMsg(("IX Link: another program also writes the link for '%s' " ..
      "(a second REAPER instance?). Only one may link to that Instrument X track.\n"):format(ses.name))
  end
  ses.seq = math.max(ses.seq, disk) + 1
  local opts = { lanes = C.lane_types(), newdyn = C.new_dyn_mode(), newart = C.new_art_mode(),
                 items = C.ranges_string(C.item_ranges(ses.track, ses.offset)) }
  C.write_atomic(ses.p.r2x, C.build_file("r2x", ses.seq, ses.name, "", opts, os.time(), snap.wire, snap.lanes))
  ses.last_pub_fp = snap.fp
  ses.last_push = os.date("%H:%M:%S")
end

-- Changes from Instrument X are applied WITHOUT undo points: they belong to
-- Instrument X's own undo history (and would flood REAPER's). REAPER's undo
-- restores whole earlier states, though, which would also roll those silent
-- changes back and push the old notes to Instrument X. So every silent
-- change is recorded (note lines before/after, lanes before/after), and
-- after a REAPER undo/redo the ones that were rolled back are put back; the
-- REAPER edit that was undone still goes to Instrument X.
local MAX_IXREC = 300
local function line_map(wire)
  local m = {}
  for _, n in ipairs(wire or {}) do m[C.note_lines({ n })] = n end
  return m
end
local function lane_text(l) return l and C.lane_lines({ l }) or "" end

local function record_ix_change(ses, pre, post)
  local a, b = line_map(pre.wire), line_map(post.wire)
  local rec = { before = {}, after = {}, lanes = {} }
  local any = false
  for l, n in pairs(a) do if not b[l] then rec.before[l] = n; any = true end end
  for l, n in pairs(b) do if not a[l] then rec.after[l] = n; any = true end end
  local pl = {}
  for _, l in ipairs(pre.lanes or {}) do pl[l.type] = l end
  for _, l in ipairs(post.lanes or {}) do
    if pl[l.type] and lane_text(pl[l.type]) ~= lane_text(l) then
      rec.lanes[l.type] = { before = pl[l.type], after = l }
      any = true
    end
  end
  if not any then return end
  ses.ixrec = ses.ixrec or {}
  ses.ixrec[#ses.ixrec + 1] = rec
  if #ses.ixrec > MAX_IXREC then table.remove(ses.ixrec, 1) end
end

local function apply_silently(ses, notes, lanes, groups)
  local vocab = C.get_vocab(ses.name)
  r.PreventUIRefresh(1)
  local ok, err = pcall(C.apply_incoming, ses.track, ses.offset, C.untagged_mode(),
                        C.vocab_map(vocab), notes, lanes, groups)
  r.PreventUIRefresh(-1)
  r.UpdateArrange()
  ses.sig = nil
  return ok, err
end

-- after a REAPER undo/redo: put back the Instrument X changes it rolled back
-- (oldest first, so chained changes replay in order); true if REAPER changed
local function repair_after_undo(ses, snap)
  local have = line_map(snap.wire)
  local lanes = {}
  for _, l in ipairs(snap.lanes or {}) do lanes[l.type] = l end
  local fixed = false
  for _, rec in ipairs(ses.ixrec or {}) do
    local rolled_back = next(rec.after) ~= nil or next(rec.before) ~= nil
    for l in pairs(rec.after) do if have[l] then rolled_back = false break end end
    if rolled_back then
      for l in pairs(rec.before) do if not have[l] then rolled_back = false break end end
    end
    if rolled_back then
      for l in pairs(rec.before) do have[l] = nil end
      for l, n in pairs(rec.after) do have[l] = n end
      fixed = true
    end
    for ty, pair in pairs(rec.lanes) do
      if lanes[ty] and lane_text(lanes[ty]) == lane_text(pair.before) then
        lanes[ty] = pair.after
        fixed = true
      end
    end
  end
  if not fixed then return false end
  local notes = {}
  for _, n in pairs(have) do notes[#notes + 1] = n end
  table.sort(notes, C.canon_less)
  local ll = {}
  for _, l in pairs(lanes) do ll[#ll + 1] = l end
  local ok, err = apply_silently(ses, notes, ll, nil)
  if not ok then r.ShowConsoleMsg("IX Link: restoring after undo failed: " .. tostring(err) .. "\n") end
  return ok
end

local function apply_x2r(ses, inb)
  local pre = snapshot(ses)
  local ok, err = apply_silently(ses, inb.notes, inb.lanes, C.parse_ranges(inb.opts and inb.opts.groups))
  if not ok then
    r.ShowConsoleMsg("IX Link: applying Instrument X notes failed: " .. tostring(err) .. "\n")
    return
  end
  record_ix_change(ses, pre, snapshot(ses))
  ses.last_pull = os.date("%H:%M:%S")
  publish(ses)        -- keep r2x current, so a bridge restart never resurrects old notes
end

local function read_x2r(ses)
  local inb = C.parse_file(C.read_all(ses.p.x2r))
  if inb and inb.dir == "x2r" then
    C.store_vocab(ses.name, inb.arts)
    return inb
  end
end

-- pull: withhold our heartbeat so the bridge drops its session, remove our
-- snapshot, then come back — the bridge's first sync then publishes what
-- Instrument X has, which we adopt
local function begin_pull(ses)
  ses.state = "kill"
  ses.t = now()
  C.write_epoch(ses.p.ralive, 0)
  os.remove(ses.p.r2x)
end

local function new_session(guid, l)
  local ses = { guid = guid, track = l.track, name = l.name, offset = l.offset,
                p = C.paths(l.name), seq = C.read_seq(C.paths(l.name).r2x, "r2x") or 0,
                state = "start" }
  sessions[guid] = ses
  return ses
end

local function drop_session(guid)
  local ses = sessions[guid]
  if not ses then return end
  C.write_epoch(ses.p.ralive, 0)      -- tell the bridge we are gone right away
  r.DeleteExtState(C.SECTION, "status_" .. guid, false)
  sessions[guid] = nil
end

-- Whether connecting to Instrument X should pull its part in rather than push REAPER's
-- out. Asked once, when a session starts.
--
-- "REAPER has nothing" is how an Instrument X part is adopted: link a track with nothing
-- on it to an Instrument X track that already has music, and the music comes over. What
-- stood for that was an empty reading of the track -- and an empty reading is not the
-- same thing. Everything that reads a track for Instrument X leaves out what is muted, so
-- a track whose items are muted, or whose notes are, reads as empty too; and that is not
-- a track with nothing on it, it is a part somebody has silenced.
--
-- Pulling there did the opposite of what muting asks for twice over: Instrument X went on
-- playing the notes, and they came back into REAPER as a new item, unmuted, because the
-- muted one is not somewhere an incoming note can be put. A silenced track pushes now --
-- the empty reading goes out, and the notes go from Instrument X, which is what muting
-- the same part does while the link is already up.
--
-- Pull from the setup menu still pulls, muted or not: it was asked for by name.
local function pull_on_connect(track, pending, notes)
  if pending == "pull" then return true end
  if pending == "push" then return false end
  if notes > 0 then return false end
  return not C.has_muted_notes(track)
end

local mouse_held = false   -- updated each tick
local prev_undo, prev_redo = nil, nil

local function service(ses)
  local ixa = C.ix_alive(ses.name)
  -- "pull|<IX name>" / "push|<IX name>" from the Setup menu; a command for
  -- another IX name belongs to the session that replaces this one
  local pending = r.GetExtState(C.SECTION, "cmd_" .. ses.guid)
  local pcmd, pname = pending:match("^(%a+)|(.*)$")
  if pcmd and pname == ses.name then
    r.DeleteExtState(C.SECTION, "cmd_" .. ses.guid, false)
    pending = pcmd
  else
    pending = ""
  end

  if ses.state == "start" then
    heartbeat(ses, true)
    local snap = snapshot(ses)
    ses.ix_was_alive = ixa
    ses.last_x_seq = C.read_seq(ses.p.x2r, "x2r")     -- what's on disk now is old news
    if pull_on_connect(ses.track, pending, #snap.wire) then
      begin_pull(ses)
    else
      publish(ses)                                    -- REAPER wins on connect
      ses.state = "live"
    end
    return
  end

  if pending == "pull" then begin_pull(ses) return end
  if pending == "push" then
    if ses.state ~= "live" then ses.state = "live"; heartbeat(ses, true) end
    publish(ses)
  end

  if ses.state == "kill" then
    set_status(ses, "Pulling from Instrument X…")
    if now() - ses.t >= KILL_S then
      heartbeat(ses, true)
      ses.state = "await"
      ses.t = now()
      ses.base_seq = C.read_seq(ses.p.x2r, "x2r")
      ses.await_fp = snapshot(ses).fp
    end
    return
  end

  heartbeat(ses)

  if ses.state == "await" then
    local snap = snapshot(ses)
    if snap.fp ~= ses.await_fp then              -- edited in REAPER meanwhile: REAPER wins
      ses.state = "live"
      publish(ses)
      return
    end
    if not ixa then
      ses.t = now()
      set_status(ses, "Waiting for Instrument X to pull from (is the Articulation System Bridge script running there?)")
      return
    end
    local seq = C.read_seq(ses.p.x2r, "x2r")
    if seq and seq ~= ses.base_seq then
      local inb = read_x2r(ses)
      if inb then
        ses.last_x_seq = inb.seq
        if inb.fp ~= snap.fp then apply_x2r(ses, inb) else publish(ses) end
        ses.state = "live"
      end
    elseif now() - ses.t > AWAIT_S then
      -- the bridge published nothing: its track is empty. Keep REAPER's notes.
      ses.last_x_seq = seq
      ses.state = "live"
      if #snap.wire > 0 then publish(ses) end
    end
    return
  end

  -- live. While a mouse button is held (dragging notes, velocity, ...)
  -- nothing is synced either way: the result goes over once on release, so
  -- Instrument X renders once, and nothing lands in an item mid-drag
  if mouse_held then
    set_status(ses, "Linked to '" .. C.display_name(ses.name) .. "' · waiting for mouse release")
    return
  end
  if ixa and not ses.ix_was_alive then
    ses.last_x_seq = C.read_seq(ses.p.x2r, "x2r")   -- reconnect: bridge first-syncs from our r2x
  end
  ses.ix_was_alive = ixa
  local snap = snapshot(ses)
  local holding = ses.edited_here and (now() - ses.edited_here < LOCAL_HOLD_S)
  local took_incoming = false
  if ixa then
    local seq = C.read_seq(ses.p.x2r, "x2r")
    if seq and seq ~= ses.last_x_seq then
      local inb = read_x2r(ses)
      if inb then                                    -- nil = torn write, retried next tick
        -- Read either way, so the same sequence is not weighed up again once the hold is
        -- over: by then it is older still, and what goes out below is REAPER's.
        ses.last_x_seq = inb.seq
        if holding then
          set_status(ses, "Linked to '" .. C.display_name(ses.name)
            .. "' · keeping what was done here")
        elseif inb.fp ~= snap.fp then
          apply_x2r(ses, inb)
          snap = snapshot(ses)
          took_incoming = true
        end
      end
    end
  end
  if snap.fp ~= ses.last_pub_fp then
    if ses.after_undo and now() - ses.after_undo < 2 then
      ses.after_undo = nil
      if repair_after_undo(ses, snap) then snap = snapshot(ses) end
    end
    -- Only when REAPER moved first. Applying an incoming snapshot also leaves the track
    -- looking changed, and starting the hold on that would stop the next thing Instrument
    -- X sent for two seconds -- the hold would feed itself and the link would go one way.
    if not took_incoming then ses.edited_here = now() end
    publish(ses)
  end

  if not ixa then
    set_status(ses, "Linked to '" .. ses.name .. "' · waiting for Instrument X (run the Articulation System Bridge script there)")
  else
    local msg = C.read_all(ses.p.xmsg)
    if msg then
      set_status(ses, "Instrument X: " .. (msg:gsub("^IXMSG 1\n", ""):gsub("\n", " ")))
    else
      set_status(ses, string.format("Linked to '%s' · connected · %d notes%s%s", ses.name, #snap.wire,
        ses.last_push and (" · pushed " .. ses.last_push) or "",
        ses.last_pull and (" · pulled " .. ses.last_pull) or ""))
    end
  end
end

local function scan()
  pcall(C.heal_links)       -- follow tracks renamed in Instrument X
  local okc, conv = pcall(C.ensure_notation)   -- before anything is read or sent
  if okc and conv > 0 then
    r.UpdateArrange()
    for _, ses in pairs(sessions) do ses.sig = nil end
  end
  links = {}
  local taken = {}
  for i = 0, r.CountTracks(0) - 1 do
    local tr = r.GetTrack(0, i)
    local name, off = C.get_link(tr)
    if name then
      local guid = r.GetTrackGUID(tr)
      if taken[name] then
        r.SetExtState(C.SECTION, "status_" .. guid,
          "Not mirrored: Instrument X track '" .. name .. "' is already linked to another track", false)
      else
        taken[name] = true
        links[guid] = { track = tr, name = name, offset = off }
      end
    end
  end
  for guid, ses in pairs(sessions) do
    local l = links[guid]
    if not l or l.name ~= ses.name or l.track ~= ses.track then
      drop_session(guid)
    elseif l.offset ~= ses.offset then
      ses.offset = l.offset          -- shifted notes: next snapshot differs, gets pushed
      ses.sig = nil
    end
  end
  for guid, l in pairs(links) do
    if not sessions[guid] then new_session(guid, l) end
  end
end

-- dynamics curves: read from Instrument X's plugin state (scripts can't
-- reach them) and mirrored into CC1, Instrument X -> REAPER
local DYN_S = 1.0          -- how often the plugin state is checked
local INST_S = 5.0         -- how often Instrument X instances are looked for
local last_dyn, insts, insts_t = 0, nil, 0
local dyn_every = DYN_S    -- stretched when parsing a big project is slow
local chunks = {}          -- instance key -> { b64, proj, gen }

local function poll_dynamics()
  local t = now()
  if t - last_dyn < dyn_every then return end
  last_dyn = t
  if not insts or t - insts_t > INST_S then insts, insts_t = C.find_ix_instances(), t end
  local projs = {}
  for _, inst in ipairs(insts) do
    if r.ValidatePtr2(0, inst.track, "MediaTrack*") then
      local key = tostring(inst.track) .. "|" .. inst.fx
      local b64 = C.ix_chunk(inst)
      local c = chunks[key]
      if b64 and (not c or c.b64 ~= b64) then
        local p0 = now()
        c = { b64 = b64, proj = C.ix_project_from_chunk(b64), gen = (c and c.gen or 0) + 1 }
        chunks[key] = c
        if c.proj then C.record_instruments(c.proj) end
        -- keep parsing under ~5% of REAPER's time: 50 ms parse -> every 1 s,
        -- 150 ms -> every 3 s
        dyn_every = math.max(DYN_S, (now() - p0) * 20)
      end
      if c and c.proj then
        projs[#projs + 1] = { proj = c.proj, gen = key .. "#" .. c.gen, guid = inst.guid }
      end
    else
      insts = nil
    end
  end
  if not C.dyn_mirror_on() then return end

  -- Which Instrument X a link's curves come out of. Every one of them was read above; the
  -- question here is whose answer a link takes, and the only thing that decides it is the
  -- track's name. Two Instrument X both holding a "Violin 1" both answer, and the first
  -- asked used to win -- master track, then track order, then chain order, none of which
  -- has anything to do with which one is playing the part.
  --
  -- A link pinned to one is asked that one first. The rest are still asked after it, so a
  -- pin that no longer finds its instance, or finds one that has no track of this name,
  -- leaves the link working on the old terms rather than silently going quiet.
  local function order_for(track)
    local pinned = C.get_link_fx(track)
    if not pinned then return projs end
    local out = {}
    for _, pj in ipairs(projs) do if pj.guid == pinned then out[#out + 1] = pj end end
    if #out == 0 then return projs end
    for _, pj in ipairs(projs) do if pj.guid ~= pinned then out[#out + 1] = pj end end
    return out
  end

  for _, ses in pairs(sessions) do
    if ses.state == "live" and r.ValidatePtr2(0, ses.track, "MediaTrack*") then
      for _, pj in ipairs(order_for(ses.track)) do
        local notes = C.ix_track_dynamics(pj.proj, ses.name)
        if notes then
          local snap = snapshot(ses)
          local sig = pj.gen .. "|" .. tostring(snap) .. "|" .. ses.offset
          if sig ~= ses.dyn_sig then
            ses.dyn_sig = sig
            local pts = C.dynamics_contour(notes, snap)
            if C.write_cc_contour(ses.track, ses.offset, C.DYN_CC, pts, true) > 0 then
              -- no undo point: derived from Instrument X, rewritten whenever it differs
              r.PreventUIRefresh(1)
              local ok, err = pcall(C.write_cc_contour, ses.track, ses.offset, C.DYN_CC, pts)
              r.PreventUIRefresh(-1)
              r.UpdateArrange()
              if not ok then r.ShowConsoleMsg("IX Link: writing CC" .. C.DYN_CC .. " failed: " .. tostring(err) .. "\n") end
            end
          end
          break
        end
      end
    end
  end
end

-- a small notice window while this project has linked tracks but the IX Link
-- Bridge script isn't running in Instrument X (it rewrites its track list
-- every second). It closes by itself once the bridge runs; clicking it hides
-- it until the bridge has run again. Where it was left (or docked) is kept.
local NOTICE_AFTER_S = 2
local notice = { open = false, hidden = false, down_since = nil }

local function bridge_running()
  local _, rt = C.roster()
  return rt ~= nil and math.abs(os.time() - rt) <= C.FRESH_S
end

local function notice_close()
  if not notice.open then return end
  local d, x, y = gfx.dock(-1, 0, 0, 0, 0)
  r.SetExtState(C.SECTION, "notice_pos", string.format("%d %d %d", d, x, y), true)
  gfx.quit()
  notice.open = false
end

local function notice_open()
  local W, H = 380, 74
  local d, x, y = r.GetExtState(C.SECTION, "notice_pos"):match("^(%-?%d+) (%-?%d+) (%-?%d+)$")
  if not d then
    local mx, my = r.GetMousePosition()
    d, x, y = 0, mx - W // 2, my + 20
  end
  local focus = C.remember_focus()
  gfx.init("IX Link", W, H, tonumber(d), tonumber(x), tonumber(y))
  C.restore_focus(focus)          -- the notice never takes the keyboard
  notice.open = true
end

local function notice_draw()
  local c = gfx.getchar()
  local inside = gfx.mouse_x >= 0 and gfx.mouse_y >= 0 and gfx.mouse_x < gfx.w and gfx.mouse_y < gfx.h
  if c < 0 or (inside and gfx.mouse_cap & 1 == 1) then     -- closed or clicked: hide
    notice.hidden = true
    notice_close()
    return
  end
  gfx.set(0.17, 0.17, 0.19); gfx.rect(0, 0, gfx.w, gfx.h, 1)
  gfx.set(0.95, 0.62, 0.25); gfx.rect(0, 0, 4, gfx.h, 1)
  gfx.setfont(1, "Arial", 16, string.byte("b"))
  gfx.set(0.95, 0.95, 0.95); gfx.x, gfx.y = 14, 10
  gfx.drawstr("Instrument X isn't connected")
  gfx.setfont(2, "Arial", 14)
  gfx.set(0.85, 0.85, 0.85); gfx.x, gfx.y = 14, 32
  gfx.drawstr("Run the Articulation System Bridge script in Instrument X.")
  gfx.set(0.55, 0.55, 0.58); gfx.x, gfx.y = 14, 51
  gfx.drawstr("Linked tracks sync again once it runs · click to hide")
  gfx.update()
end

local function update_notice(t)
  if bridge_running() or next(links) == nil then
    notice.down_since, notice.hidden = nil, false
    notice_close()
    return
  end
  notice.down_since = notice.down_since or t
  if not notice.open and not notice.hidden and t - notice.down_since >= NOTICE_AFTER_S then
    notice_open()
  end
end

-- One pass. The Background Server calls this from its own loop rather than the module
-- deferring to itself: there is one loop in the background, and the link is a thing that
-- happens inside it.
local function tick()
  local t = now()
  if notice.open then notice_draw() end
  if t - last_tick >= TICK_S then
    last_tick = t
    r.SetExtState(C.SECTION, "service_alive", tostring(os.time()), false)
    mouse_held = C.mouse_held()
    -- a REAPER undo/redo: the undone description moves between the two lists
    local u, rd = r.Undo_CanUndo2(0) or "", r.Undo_CanRedo2(0) or ""
    if prev_undo ~= nil and ((rd ~= "" and rd == prev_undo and u ~= prev_undo)
                          or (u ~= "" and u == prev_redo and rd ~= prev_redo)) then
      for _, ses in pairs(sessions) do ses.after_undo = t end
    end
    prev_undo, prev_redo = u, rd
    if t - last_scan >= SCAN_S then
      last_scan = t
      scan()
      local okn, errn = pcall(update_notice, t)
      if not okn then r.ShowConsoleMsg("IX Link notice error: " .. tostring(errn) .. "\n") end
    end
    for guid, ses in pairs(sessions) do
      if r.ValidatePtr2(0, ses.track, "MediaTrack*") then
        local ok, err = pcall(service, ses)
        if not ok then
          r.ShowConsoleMsg("IX Link error (" .. ses.name .. "): " .. tostring(err) .. "\n")
          ses.sig = nil
        end
      else
        drop_session(guid)
      end
    end
    local ok, err = true, nil
    if not mouse_held then ok, err = pcall(poll_dynamics) end
    if not ok then r.ShowConsoleMsg("IX Link dynamics error: " .. tostring(err) .. "\n") end
  end
end

--------------------------------------------------------------------------------
-- What the Background Server calls
--------------------------------------------------------------------------------

-- Whether the link is on offer at all, which it is not in a release yet. The server asks
-- this before it asks anything: where it is no, nothing is linked and nothing can be, so
-- there is nothing to mirror. The answer itself lives in the core, which is where every
-- other way in asks it too.
function export.enabled()
    return C.is_enabled()
end

-- Whether any track in this project is linked. The server asks before anything else: a
-- project that has never heard of Instrument X should not be polling a folder every
-- 150 ms, and this is a walk of the track list rather than any file.
function export.anyLinked()
    for i = 0, r.CountTracks(0) - 1 do
        local name = C.get_link(r.GetTrack(0, i))
        if name and name ~= "" then return true end
    end
    return false
end

-- Whether a particular track is linked, and to what.
function export.linkOf(track)
    if not track then return nil end
    local name = C.get_link(track)
    if name == "" then return nil end
    return name
end

-- A pass of the mirror, for the server to call every frame. It paces itself: TICK_S is
-- the cadence the bridge polls at, and a faster caller changes nothing.
--
-- Answers false when the link folder cannot be reached, so the caller can stop asking
-- rather than put a message box up every frame.
function export.tick()
    if not started then
        if not C.ensure_dir() then return false end
        r.DeleteExtState(C.SECTION, "quit", false)
        started = true
    end
    local ok, err = pcall(tick)
    if not ok then
        r.ShowConsoleMsg("Instrument X link error: " .. tostring(err) .. "\n")
    end
    return true
end

-- Let go of every session: the last linked track has gone, or the server is stopping.
-- Safe to call when nothing was ever started.
function export.shutdown()
    if not started then return end
    notice_close()
    for guid in pairs(sessions) do drop_session(guid) end
    r.DeleteExtState(C.SECTION, "service_alive", false)
    r.DeleteExtState(C.SECTION, "quit", false)
    started = false
    last_tick, last_scan = 0, 0
end

return export
