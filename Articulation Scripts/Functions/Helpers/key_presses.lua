--@noindex

-- Which keys the keyboard has down, said in the words a surface is labelled with.
--
-- ImGui names a key by where it sits on a US keyboard -- "Semicolon", "LeftBracket" -- and
-- the Keyboard Trigger lines its own places up with those names. That covers every key a US
-- keyboard has. The keys it does not have are the trouble: pressing æ, ø, å, + or ' on a
-- Danish keyboard puts no key of ImGui's list down at all, and the surface, which asks
-- ImGui whether the key under a label is held, heard nothing. The only sign of those keys
-- is the character they typed, which arrives in ImGui's input queue.
--
-- So in a frame where ImGui has no key of its own down, the characters that arrived are
-- taken as the keys. A character has no release, though, and a live articulation has to
-- stop playing when its key comes up, so the key is held:
--
--   * until js_ReaScriptAPI says the physical key that went down with it came up. Which key
--     that was is learnt the first time the character arrives -- the one virtual key that
--     went down in that same frame -- and remembered for the rest of the session.
--   * or, where that cannot be learnt, for as long as characters keep arriving (the
--     keyboard's own repeat) and a short while after the last of them.
--
-- Nothing here knows about a surface or its layout. It answers "is this key down" under the
-- name ImGui gives a key and under the character it types, and the surface asks under both.

local export = {}

-- How long a character key stays down with nothing more arriving, where the physical key
-- could not be learnt. A key held for less than this still reads as held for this long,
-- which is the price of a key that cannot say it was let go.
export.CHAR_HOLD = 0.6

-- A letter's other case, for the letters a keyboard has that English does not: a surface
-- labelled "Æ" and a press that types "æ" are the same key. Lua's own upper() is of no use
-- here -- it is one byte at a time, and these letters are two.
export.CASES = {
    ["æ"] = "Æ", ["ø"] = "Ø", ["å"] = "Å", ["ä"] = "Ä", ["ö"] = "Ö", ["ü"] = "Ü",
    ["é"] = "É", ["è"] = "È", ["à"] = "À", ["ç"] = "Ç", ["ù"] = "Ù", ["ñ"] = "Ñ",
    ["ß"] = "ẞ",
}

export.LOWER = {}
for lower, upper in pairs(export.CASES) do export.LOWER[upper] = lower end

-- Every way of writing the same key: the character as typed and its other case. Built a
-- piece at a time rather than written out as a table, so that a character with no other
-- case leaves no hole for ipairs to stop at.
function export.forms(char)
    local out = { char }
    if export.CASES[char] then out[#out + 1] = export.CASES[char] end
    if export.LOWER[char] then out[#out + 1] = export.LOWER[char] end
    return out
end

-- The character a US keyboard types on each of the keys ImGui names by its place rather
-- than by its character, so a surface labelled the US way is found by its labels too.
export.characterOfKey = {
    Minus = "-", Equal = "=", LeftBracket = "[", RightBracket = "]", Semicolon = ";",
    Apostrophe = "'", Backslash = "\\", Comma = ",", Period = ".", Slash = "/",
    GraveAccent = "`", Space = " ",
}

-- A modifier is held alongside a key rather than being one, and says nothing about which
-- key was pressed.
local function isModifier(name)
    return name:find("Shift") or name:find("Alt") or name:find("Super")
        or name:find("Ctrl") or name:find("Mod")
end

local keyList
-- Every key ImGui knows, modifiers aside, as { value =, name = }. Gathered once: the names
-- are the names of functions in the reaper table, which do not change while REAPER runs.
function export.keys()
    if keyList then return keyList end
    keyList = {}
    for name, fn in pairs(reaper) do
        local key = name:match("^ImGui_Key_(.+)$")
        if key and type(fn) == "function" and not isModifier(key) then
            local ok, value = pcall(fn)
            if ok and type(value) == "number" then
                keyList[#keyList + 1] = { value = value, name = key }
            end
        end
    end
    table.sort(keyList, function(a, b) return a.value < b.value end)
    return keyList
end

-- The characters typed since the last frame, each as one whole UTF-8 character.
function export.characters(ctx)
    local out, i = {}, 0
    while true do
        local more, code = reaper.ImGui_GetInputQueueCharacter(ctx, i)
        if not more or not code then break end
        -- Space and below is a key ImGui names itself, 127 is delete, and the private use
        -- area is where macOS puts the arrows and the function keys.
        if code > 32 and code ~= 127 and not (code >= 0xF700 and code <= 0xF8FF) then
            out[#out + 1] = utf8.char(code)
        end
        i = i + 1
    end
    return out
end

-- The virtual keys a modifier takes. One of these going down is the modifier being held,
-- not the key that typed the character.
local MODIFIER_VKEY = {
    [16] = true, [17] = true, [18] = true, [20] = true, [91] = true, [92] = true,
    [93] = true, [160] = true, [161] = true, [162] = true, [163] = true, [164] = true,
    [165] = true,
}

-- More keys than a pair of hands can hold. The extension is asked for the keys that are
-- down, and what it counts as down is a cutoff time it reads for itself; told that half the
-- keyboard is held at once, we are not being told what is held now, and the clock below is
-- the better answer. The keyboard is left out of it rather than guessed at.
local MOST_HELD = 8

-- Which physical keys are down, as a set of virtual key codes, or nil where js_ReaScriptAPI
-- is not installed or is not answering with what is held -- in which case the clock answers
-- for a character key instead.
function export.physical()
    if not reaper.JS_VKeys_GetState then return nil end
    -- A moment back rather than the beginning of time: a key let go a moment ago counts as
    -- held, which is nothing to an articulation, where asking from time nothing would count
    -- every key pressed since REAPER started.
    local state = reaper.JS_VKeys_GetState(-0.05)
    if type(state) ~= "string" or #state == 0 then return nil end
    local down, held = {}, 0
    for vkey = 1, #state do
        if state:byte(vkey) == 1 then
            down[vkey] = true
            if not MODIFIER_VKEY[vkey] then held = held + 1 end
        end
    end
    if held > MOST_HELD then return nil end
    return down
end

-- What a reader holds between frames. Kept by the caller rather than here, so two surfaces
-- do not read each other's keyboard.
function export.newState()
    return { down = {}, seenAt = {}, vkeyOf = {}, wasDown = {} }
end

-- One frame of the keyboard, read into state.down: [the name ImGui gives a key] and [the
-- character it types] are both true while it is held. Returns that table, the last key to
-- go down and the last to come up, each named the way the surface would find it.
function export.scan(state, ctx, now)
    now = now or reaper.time_precise()
    local down = state.down
    local pressed, released

    local physical = export.physical()
    local fresh = {}
    if physical then
        for vkey in pairs(physical) do
            if not state.wasDown[vkey] and not MODIFIER_VKEY[vkey] then
                fresh[#fresh + 1] = vkey
            end
        end
        state.wasDown = physical
    end

    -- Let go of the character keys first, so that a key ImGui does know about is read as
    -- held whatever a character of the same name did a moment ago.
    for char, at in pairs(state.seenAt) do
        local vkey = state.vkeyOf[char]
        local held
        if vkey and physical then
            held = physical[vkey] == true
        else
            held = (now - at) < export.CHAR_HOLD
        end
        if not held then
            state.seenAt[char] = nil
            released = released or char
            for _, form in ipairs(export.forms(char)) do down[form] = false end
        end
    end

    local anyKeyDown = false
    for _, key in ipairs(export.keys()) do
        if reaper.ImGui_IsKeyDown(ctx, key.value) then
            anyKeyDown = true
            pressed = key.name
            down[key.name] = true
            local char = export.characterOfKey[key.name]
            if char then down[char] = true end
        end
        if reaper.ImGui_IsKeyReleased(ctx, key.value) then
            released = key.name
            down[key.name] = false
            local char = export.characterOfKey[key.name]
            if char then down[char] = false end
        end
    end

    -- The characters are the keys only where ImGui had no key of its own down. A letter
    -- types a character as well as being a key, and taking that as a key too would hold the
    -- letter for the whole of CHAR_HOLD, well after it was let go.
    if not anyKeyDown then
        local typed = export.characters(ctx)
        for _, char in ipairs(typed) do
            pressed = pressed or char
            for _, form in ipairs(export.forms(char)) do down[form] = true end
            state.seenAt[char] = now
            -- Which physical key it was: the one that went down in this same frame, and
            -- only where there is no doubt about it -- one character, one key.
            if #typed == 1 and #fresh == 1 and not state.vkeyOf[char] then
                state.vkeyOf[char] = fresh[1]
            end
        end
    end

    return down, pressed, released
end

return export
