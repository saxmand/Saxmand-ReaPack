-- @noindex
-- instrument_x_protocol.lua — GENERATED from
-- Instrument X/scripts/articulation_system_bridge.lua
-- (the pure protocol part). Do not edit here: edit the bridge and re-extract,
-- so both sides stay byte-identical.

local M = {}

M.PROTO = "IXLK 1"
M.TOL_MOVE = 4000000        -- µQN: same-pitch move window (4 QN)
M.COST_MAX = 2000000
M.PITCH_W = 500000
M.LANE_TOL_T = 1100         -- µQN: lane point time slack (REAPER's 1/960 QN grid)
M.DEFAULT_LANES = { "breathiness", "loudness", "vibratoEnv" }

local POLL_MS = 150
local ALIVE_S = 2
local FRESH_S = 6
local ADD_RETRY_S = 5
local BRIDGE_DIR_OVERRIDE = nil

function M.uqn_to_blick(u) return math.floor(u * 705.6 + 0.5) end
function M.blick_to_uqn(b) return math.floor(b / 705.6 + 0.5) end

M.FNV_SEED = 2166136261
function M.fnv32(h, s)
  for i = 1, #s do
    h = h ~ string.byte(s, i)
    h = (h * 16777619) & 0xFFFFFFFF
  end
  return h
end
function M.fnv32hex(h) return string.format("%08x", h) end

function M.sanitize_key(raw)
  local out = {}
  for i = 1, #raw do
    if #out >= 48 then break end
    local b = string.byte(raw, i)
    local ok = (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
            or (b >= 48 and b <= 57) or b == 46 or b == 95 or b == 45
    out[#out + 1] = ok and string.char(b) or "_"
  end
  return table.concat(out) .. "-" .. M.fnv32hex(M.fnv32(M.FNV_SEED, raw))
end

function M.art_escape(name)
  return (name:gsub("[%%,\r\n]", function(c)
    if c == "%" then return "%25" end
    if c == "," then return "%2C" end
    if c == "\r" then return "%0D" end
    return "%0A"
  end))
end

function M.art_unescape(esc)
  local out, i = {}, 1
  while i <= #esc do
    local c = esc:sub(i, i)
    local h = c == "%" and esc:sub(i + 1, i + 2) or nil
    if h == "25" then out[#out + 1] = "%"; i = i + 3
    elseif h == "2C" then out[#out + 1] = ","; i = i + 3
    elseif h == "0D" then out[#out + 1] = "\r"; i = i + 3
    elseif h == "0A" then out[#out + 1] = "\n"; i = i + 3
    else out[#out + 1] = c; i = i + 1 end
  end
  return table.concat(out)
end

local function bytes_less(x, y)
  local n = math.min(#x, #y)
  for i = 1, n do
    local a, b = x:byte(i), y:byte(i)
    if a ~= b then return a < b end
  end
  return #x < #y
end

function M.art_join(names)
  local esc = {}
  for i = 1, #names do
    if names[i] ~= "" then esc[#esc + 1] = M.art_escape(names[i]) end
  end
  table.sort(esc, bytes_less)
  local out = {}
  for i = 1, #esc do
    if i == 1 or esc[i] ~= esc[i - 1] then out[#out + 1] = esc[i] end
  end
  return "=" .. table.concat(out, ",")
end

function M.art_split(tok)
  local out = {}
  if type(tok) ~= "string" or #tok < 2 or tok:sub(1, 1) ~= "=" then return out end
  local pos = 2
  while pos <= #tok + 1 do
    local c = tok:find(",", pos, true)
    local stop = c and (c - 1) or #tok
    out[#out + 1] = M.art_unescape(tok:sub(pos, stop))
    if not c then break end
    pos = c + 1
  end
  return out
end

function M.art_valid(tok)
  if tok == "" or tok == "!" then return true end
  if tok:sub(1, 1) ~= "=" then return false end
  if #tok == 1 then return true end
  if tok:sub(-1) == "," or tok:find(",,", 1, true) then return false end
  return M.art_join(M.art_split(tok)) == tok
end

local function art_token(n)
  local a = n.art or ""
  if a == "" then return "-" end
  return a
end

-- canonical note order: ascending (s, pitch, e, art, vel)
function M.canon_less(a, b)
  if a.s ~= b.s then return a.s < b.s end
  if a.pitch ~= b.pitch then return a.pitch < b.pitch end
  if a.e ~= b.e then return a.e < b.e end
  local aa, ba = a.art or "", b.art or ""
  if aa ~= ba then return bytes_less(aa, ba) end
  return (a.vel or 0) < (b.vel or 0)
end

function M.dyn_to_vel(d)
  local v = math.floor(d * 127 + 0.5)
  if v < 1 then v = 1 elseif v > 127 then v = 127 end
  return v
end

function M.fmtv(v)
  local s = string.format("%.4f", v)
  if s == "-0.0000" then s = "0.0000" end
  return s
end

function M.note_lines(notes)
  local t = {}
  for i = 1, #notes do
    local n = notes[i]
    t[i] = string.format("n %d %d %d %d %s\n", n.s, n.e, n.pitch, n.vel or 0, art_token(n))
  end
  return table.concat(t)
end

-- lanes: array sorted by type; each { type=, pts={ {t=µQN, v=number}, ... } }
function M.lane_line(l)
  local t = { "l ", l.type, " ", tostring(#l.pts) }
  for _, p in ipairs(l.pts) do t[#t + 1] = string.format(" %d:%s", p.t, M.fmtv(p.v)) end
  t[#t + 1] = "\n"
  return table.concat(t)
end

function M.lane_lines(lanes)
  local t = {}
  for i, l in ipairs(lanes) do t[i] = M.lane_line(l) end
  return table.concat(t)
end

function M.fingerprint(notes, lanes)
  return M.fnv32(M.fnv32(M.FNV_SEED, M.note_lines(notes)), M.lane_lines(lanes or {}))
end

function M.opts_string(opts)
  local keys = {}
  for k in pairs(opts or {}) do keys[#keys + 1] = k end
  table.sort(keys)
  local t = {}
  for _, k in ipairs(keys) do t[#t + 1] = k .. "=" .. tostring(opts[k]) end
  return table.concat(t, ";")
end

function M.build_file(dir, seq, name, arts, opts, time, notes, lanes)
  lanes = lanes or {}
  return M.PROTO .. " " .. dir .. "\n"
      .. string.format("seq %d\n", seq)
      .. "name " .. name .. "\n"
      .. "arts " .. (arts or "") .. "\n"
      .. "opts " .. M.opts_string(opts) .. "\n"
      .. string.format("time %d\n", time)
      .. "fp " .. M.fnv32hex(M.fingerprint(notes, lanes)) .. "\n"
      .. string.format("count %d\n", #notes)
      .. M.note_lines(notes)
      .. string.format("lanes %d\n", #lanes)
      .. M.lane_lines(lanes)
      .. string.format("end %d\n", seq)
end

local function parse_uint(s)
  if type(s) ~= "string" or #s == 0 or #s > 18 then return nil end
  if s:match("^%d+$") == nil then return nil end
  return math.tointeger(tonumber(s))
end

local function split_lines(text)
  local ls = {}
  local pos = 1
  while pos <= #text do
    local nl = text:find("\n", pos, true)
    if not nl then
      ls[#ls + 1] = text:sub(pos)
      break
    end
    ls[#ls + 1] = text:sub(pos, nl - 1)
    pos = nl + 1
  end
  for i = 1, #ls do ls[i] = (ls[i]:gsub("\r$", "")) end
  return ls
end

local function field(line, key)
  if line == key then return "" end
  if line and line:sub(1, #key + 1) == key .. " " then return line:sub(#key + 2) end
  return nil
end

function M.parse_lane(line)
  local ty, cnt, rest = line:match("^l (%S+) (%d+)(.*)$")
  if not ty then return nil end
  local n = parse_uint(cnt)
  if not n then return nil end
  local pts = {}
  for t, v in rest:gmatch(" (%d+):(%-?%d+%.%d+)") do
    pts[#pts + 1] = { t = math.tointeger(tonumber(t)), v = tonumber(v) }
  end
  if #pts ~= n then return nil end
  local l = { type = ty, pts = pts }
  if M.lane_line(l) ~= line .. "\n" then return nil end
  for i = 2, #pts do if pts[i].t <= pts[i - 1].t then return nil end end
  return l
end

function M.parse_file(text)
  if type(text) ~= "string" then return nil end
  local ls = split_lines(text)
  if #ls < 11 then return nil end
  local dir = ls[1]:match("^IXLK 1 (r2x)$") or ls[1]:match("^IXLK 1 (x2r)$")
  if not dir then return nil end
  local seq = parse_uint(ls[2]:match("^seq (%d+)$"))
  local name, arts, optstr = field(ls[3], "name"), field(ls[4], "arts"), field(ls[5], "opts")
  local time = parse_uint(ls[6]:match("^time (%d+)$"))
  local hex = ls[7]:match("^fp (%x%x%x%x%x%x%x%x)$")
  local count = parse_uint(ls[8]:match("^count (%d+)$"))
  if not (seq and name and arts and optstr and time and hex and count) then return nil end
  if count > 1000000 or #ls < 10 + count then return nil end
  local notes = {}
  for i = 1, count do
    local line = ls[8 + i]
    local a, b, c, v, tok = line:match("^n (%d+) (%d+) (%d+) (%d+) (.+)$")
    if not a then return nil end
    local s, e, p, vel = parse_uint(a), parse_uint(b), parse_uint(c), parse_uint(v)
    if not (s and e and p and vel) then return nil end
    local art
    if tok == "-" then art = ""
    elseif tok == "!" then art = "!"
    elseif tok:sub(1, 1) == "=" and M.art_valid(tok) then art = tok
    else return nil end
    local n = { s = s, e = e, pitch = p, vel = vel, art = art, mute = false }
    if string.format("n %d %d %d %d %s", s, e, p, vel, art_token(n)) ~= line then return nil end
    if e <= s or p > 127 or vel > 127 then return nil end
    if i > 1 and M.canon_less(n, notes[i - 1]) then return nil end
    notes[i] = n
  end
  local nl = parse_uint((ls[9 + count] or ""):match("^lanes (%d+)$"))
  if not nl or #ls ~= 10 + count + nl then return nil end
  local lanes = {}
  for i = 1, nl do
    local l = M.parse_lane(ls[9 + count + i])
    if not l then return nil end
    if i > 1 and not bytes_less(lanes[i - 1].type, l.type) then return nil end
    lanes[i] = l
  end
  local endseq = parse_uint(ls[10 + count + nl]:match("^end (%d+)$"))
  if not endseq or endseq ~= seq then return nil end
  local fp = math.tointeger(tonumber(hex, 16))
  if M.fingerprint(notes, lanes) ~= fp then return nil end
  local opts = {}
  for k, v in optstr:gmatch("([^;=]+)=([^;]*)") do opts[k] = v end
  return { dir = dir, seq = seq, name = name, arts = arts, opts = opts, time = time,
           fp = fp, notes = notes, lanes = lanes }
end

-- roster line: "t <name>" or "t <name>\t<id>"; id = the track's main group
-- UUID, which survives renaming the track in Instrument X
function M.build_roster(time, names, ids)
  local t = { "IXLX 1\n", string.format("time %d\ncount %d\n", time, #names) }
  for i = 1, #names do
    local id = ids and ids[i]
    t[#t + 1] = "t " .. names[i] .. ((id and id ~= "") and ("\t" .. id) or "") .. "\n"
  end
  t[#t + 1] = string.format("end %d\n", #names)
  return table.concat(t)
end

-- two lanes equal within a time slack and a value tolerance (one 7-bit CC
-- step's half by default), so REAPER's quantized echo never rewrites a
-- finer curve drawn here
function M.lane_equal(a, b, tol_v)
  local pa, pb = a and a.pts or {}, b and b.pts or {}
  if #pa ~= #pb then return false end
  for i = 1, #pa do
    if math.abs(pa[i].t - pb[i].t) > M.LANE_TOL_T then return false end
    if math.abs(pa[i].v - pb[i].v) > tol_v then return false end
  end
  return true
end

-- same matching as ReaFruit's bridge (velocity plays no part in matching)
function M.diff(existing, incoming)
  local n, m = #existing, #incoming
  local ex_of_in, ex_used = {}, {}
  local function take(i, j)
    ex_of_in[i] = j
    ex_used[j] = true
  end
  if n > 0 and n == m then
    local se, si = {}, {}
    for i = 1, n do se[i] = i; si[i] = i end
    local function pds_less(list)
      return function(a, b)
        local x, y = list[a], list[b]
        if x.pitch ~= y.pitch then return x.pitch < y.pitch end
        if x.e - x.s ~= y.e - y.s then return x.e - x.s < y.e - y.s end
        if x.s ~= y.s then return x.s < y.s end
        return a < b
      end
    end
    table.sort(se, pds_less(existing))
    table.sort(si, pds_less(incoming))
    local ok = true
    local delta = incoming[si[1]].s - existing[se[1]].s
    for i = 1, n do
      local a, b = existing[se[i]], incoming[si[i]]
      if a.pitch ~= b.pitch or a.e - a.s ~= b.e - b.s or b.s - a.s ~= delta then
        ok = false
        break
      end
    end
    if ok then for i = 1, n do take(si[i], se[i]) end end
  end
  local function key_pass(key_of)
    local byk, head = {}, {}
    for j = 1, n do
      if not ex_used[j] then
        local k = key_of(existing[j])
        local q = byk[k]
        if not q then q = {}; byk[k] = q end
        q[#q + 1] = j
      end
    end
    for i = 1, m do
      if not ex_of_in[i] then
        local k = key_of(incoming[i])
        local q = byk[k]
        if q then
          local h = head[k] or 1
          while h <= #q and ex_used[q[h]] do h = h + 1 end
          if h <= #q then take(i, q[h]); h = h + 1 end
          head[k] = h
        end
      end
    end
  end
  key_pass(function(x) return x.pitch .. "|" .. x.s .. "|" .. x.e end)
  key_pass(function(x) return x.pitch .. "|" .. x.s .. "|_" end)
  key_pass(function(x) return x.pitch .. "|_|" .. x.e end)
  for i = 1, m do
    if not ex_of_in[i] then
      local best, bestd
      for j = 1, n do
        if not ex_used[j] and existing[j].pitch == incoming[i].pitch then
          local d = math.abs(existing[j].s - incoming[i].s)
          if d <= M.TOL_MOVE then
            if not best or d < bestd or (d == bestd and existing[j].s < existing[best].s) then
              best, bestd = j, d
            end
          end
        end
      end
      if best then take(i, best) end
    end
  end
  key_pass(function(x) return "_|" .. x.s .. "|" .. x.e end)
  key_pass(function(x) return "_|" .. x.s .. "|_" end)
  local remE, remI = 0, 0
  for j = 1, n do if not ex_used[j] then remE = remE + 1 end end
  for i = 1, m do if not ex_of_in[i] then remI = remI + 1 end end
  if remE > 0 and remI > 0 and remE * remI <= 250000 then
    local cs = {}
    for i = 1, m do
      if not ex_of_in[i] then
        for j = 1, n do
          if not ex_used[j] then
            local a, b = existing[j], incoming[i]
            local cost = math.abs(a.s - b.s) + math.abs(a.e - b.e) // 4
                       + math.abs(a.pitch - b.pitch) * M.PITCH_W
            if cost <= M.COST_MAX then cs[#cs + 1] = { cost = cost, i = i, j = j } end
          end
        end
      end
    end
    table.sort(cs, function(a, b)
      if a.cost ~= b.cost then return a.cost < b.cost end
      if a.i ~= b.i then return a.i < b.i end
      return a.j < b.j
    end)
    for k = 1, #cs do
      local c = cs[k]
      if not ex_of_in[c.i] and not ex_used[c.j] then take(c.i, c.j) end
    end
  end
  local ops = {}
  for i = 1, m do if ex_of_in[i] then ops[#ops + 1] = { k = "match", ex = ex_of_in[i], inc = i } end end
  for i = 1, m do if not ex_of_in[i] then ops[#ops + 1] = { k = "add", inc = i } end end
  for j = 1, n do if not ex_used[j] then ops[#ops + 1] = { k = "remove", ex = j } end end
  return ops
end

-- time ranges (µQN) carried in opts as "s:e,s:e": REAPER's MIDI items
-- (r2x "items=") and Instrument X's groups (x2r "groups="). When a whole
-- item / group is deleted on one side, the counterpart it leaves empty and
-- no longer overlapped is deleted on the other side. Absent opt = unknown
-- (never delete); empty = none.
function M.ranges_string(list)
  local t = {}
  for _, rg in ipairs(list or {}) do t[#t + 1] = string.format("%d:%d", rg[1], rg[2]) end
  return table.concat(t, ",")
end

function M.parse_ranges(s)
  if type(s) ~= "string" then return nil end
  local out = {}
  for a, b in s:gmatch("(-?%d+):(-?%d+)") do
    out[#out + 1] = { math.tointeger(tonumber(a)), math.tointeger(tonumber(b)) }
  end
  return out
end

function M.overlaps(list, s, e)
  for _, rg in ipairs(list or {}) do
    if rg[1] < e and s < rg[2] then return true end
  end
  return false
end

return M
