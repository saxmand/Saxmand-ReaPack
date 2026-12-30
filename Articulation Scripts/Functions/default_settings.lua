-- @noindex

local export = {}

export.app = { 
    auditionNote = 64, 
    auditionVelocity = 100, 
    tableSizeTitle = 120, 
    tableSizeGroup = 100, 
    alwaysOverwriteApps = false,
    alwaysEmbedUi = false,
    autoResizeWindowWidth = false,
    autoResizeWindowHeight = false,    
    fontSize = 100,
    -- How big an icon is drawn in the Mappings table, against the text beside it. A row
    -- grows to hold its icon, so this is also what sets how tall the table's rows are.
    tableIconSize = 100,
    -- How big the icons are drawn in the picker, where they are being compared rather
    -- than glanced at. 100 is the height of a line of text, as in the table.
    pickerIconSize = 150,
    -- Low-latency monitoring bypasses effects that report latency, which switches an
    -- articulation script off entirely. ReaLLM is asked to leave them alone instead.
    keepScriptsInLowLatency = true,
    -- Most of the Synchron libraries are built in steps -- a velocity range, then an
    -- articulation, then a type -- where a layer settles only the step after it. Off, a
    -- layer speaks about everything that follows it.
    dynamicLayersOneDimensional = false,
    -- The last step has nothing after it to speak about, so its rows hold no boxes.
    dynamicLayersHideLastLayer = true,
    -- Writing the script out as the map is edited, so the surfaces and the FX window show
    -- what is being typed rather than what was last saved. Off by default, and deliberately
    -- so: it overwrites the script's file, which is not what somebody opening a map to look
    -- at it is asking for.
    livePreview = false,
}

-- How the surfaces look and behave: the List Overview, the Keyboard Trigger, the web
-- surface and the Stream Deck.
--
-- Kept here rather than in the Background Server, which is where they were written and
-- which is the only thing that can change them. The Script Creator and the browser can
-- now SHOW a surface -- see surface_preview.lua -- and a preview drawn to different
-- defaults than the surface it is a preview of is worse than no preview at all. One
-- table, read by both.
export.surface = { 
    listOverview_onlyShowOnMidiEditor = false,
    listOverview_onlyShowWhenTheresAMap = false,
    listOverview_showLayerText = true,
    listOverview_showLayerTextWithSingleArticulation = true,
    listOverview_organizeButtonsInGroupNames = true,
    listOverview_showGroupNameAsHeader = true,
    listOverview_textSize = 100,
    listOverview_showIcons = true,
    listOverview_colorFull = false,
    listOverview_iconSize = 150,
    listOverview_size = 100,
    listOverview_transparency = 20,
    keyboardTrigger_size = 100,
    keyboardTrigger_transparency = 30,
    keyboardTrigger_textSize = 14,
    keyboardTrigger_showIcons = true,
    keyboardTrigger_iconSize = 150,
    -- One switch each: the layer is the border, the group a strip across the top, the
    -- articulation a strip along the bottom. They used to be one "Show colors", which
    -- could not say that the layers matter here and the articulations do not.
    keyboardTrigger_showLayerColor = true,
    keyboardTrigger_showGroupColor = true,
    keyboardTrigger_showArticulationColor = true,
    keyboardTrigger_showGroupText = true,
    keyboardTrigger_groupNameUsesGroupColor = true,
    keyboardTrigger_passthroughKeys = true,
    keyboardTrigger_passthroughKeys_only_non = true,
    keyboardTrigger_unfocus_dimming = 40,
    show_tooltip_for_articaultion_buttons = true,
    draw_delay_lines_on_piano_roll = false,
    add_current_articulation_to_new_notes = true,
    add_current_articulation_to_notes_without_articulations = true,
    clicks_to_set_take_articulations = 1,
    -- Off: a razor area names the notes that start inside it. On: the area picks the
    -- items and each one is named whole.
    razor_sets_articulations_on_all_notes_in_items = false,
    -- The MIDI output a controller with motorised faders is sent the selected track's CCs
    -- on, by the device's name. Empty is none, and nothing is sent.
    ccFeedbackOutput = "",
    -- And the channel they go out on: 0 for each CC on the one it was played on, 1 to 16
    -- for all of them on that one.
    ccFeedbackChannel = 0,

    streamdeck_fontSize = 32,
    streamdeck_borderWidth = 6,

    converter_auto_convert = false,
    converter_auto_open = false,
    converter_close_when_applying = true,
    converter_horizontal_layout = false,
    converter_show_transpose_column = false,
    converter_show_velocity_column  = false,
    converter_fuzzy_threshold = 0.3,
    converter_show_matching = true,
}

-- The surfaces' settings as they stand: what has been saved over the defaults above.
--
-- Read-only. The Background Server owns these -- it is the one with the menus that set
-- them -- so nothing here writes them back or fills in what is missing; a reader that is
-- only drawing a preview has no business saving anything.
export.surfaceSection = "articulationServerExtState"

function export.getSurfaceSettings()
    local stored = {}
    if reaper.HasExtState(export.surfaceSection, "settings") then
        stored = json.decodeFromJson(reaper.GetExtState(export.surfaceSection, "settings")) or {}
    end
    local out = {}
    for key, value in pairs(export.surface) do out[key] = value end
    for key, value in pairs(stored) do out[key] = value end
    return out
end

export.InstrumentSettings = {
    usePDC = true, 
    onlyDelayPrePlayAmount = "Full negative delay", 
    sustainPedalForcesLegato = true, 
    addKeyswitchNamesToPianoRoll = true, 
    addKeyswitchNamesOverwriteAllNotes = true, 
    addKeyswitchNamesOverwriteAllCC = false, 
    recognizeArticulationsKeyswitches = true,
    triggerArticulationOnEveryNote = true,
    -- Know rather than guess: an input-FX effect notes what was really played, so the
    -- script can tell a live note from one off the timeline. A note that was played goes
    -- straight out; one off the timeline is held until the position it was written at.
    -- This is the only answer to that question now -- dropping PDC for a bare note was
    -- the other, and it could not be made to work.
    useLiveMidiMarker = false,
    -- Where a generated script's own display starts: "Original position", where the note is
    -- written, or "Play position", the moment it leaves. A negative delay is the attack, so
    -- the note is only really heard at the written position. The script keeps a slider of
    -- its own; this is only what that slider starts on.
    showArticulationAt = "Original position",
    -- Whether a note its Delay sends early stops early by the same amount, so the whole
    -- note moves. Off: the note is an attack that starts before the beat and still stops
    -- where it is written. The script keeps a slider of its own; this is what it starts on.
    moveNoteOffWithDelay = false,
}



-- Which modifier each column starts on. It comes from the registry, where it sits beside
-- the modifiers that column actually offers, so a default that is not one of them is now
-- something a test can catch. A column with no default starts on nothing, as before.
export.column_modifiers = require("features").defaultModifiers()

-- What one script is, as opposed to how it behaves.
--
-- The Sharing tab's Vendor, Product, Patch and Info say which library and which patch a
-- particular script is for. They sit in instrumentSettings beside the real settings, and
-- they were being carried into the stored default with them: a new script came up already
-- marked "Best Service - Emotional Violin", and someone who did not notice shared a Spitfire
-- map under a vendor they had never opened. Converted From is the same kind of thing -- it
-- says where this one patch came from -- so it is here too.
--
-- Kept out in both directions: never written into the default, and dropped out of a default
-- that already holds them, which the stored one on this machine does. Not a migration,
-- because this is not a default that changed -- these four are never a default at all.
--
-- Creator is deliberately not here. That one is the person using the Creator rather than
-- anything about the script, and carrying their own name onto the next script is the point
-- of it; the Sharing tab fills it in from appSettings for exactly that reason.
export.notDefaulted = {
    InstrumentSettings = { "Vendor", "Product", "Patch", "Info", "ConvertedFrom" },
}

-- These settings with the fields above taken out.
--
-- A copy, never the table it was given: the button that saves the default hands over the
-- very table the Creator is editing, and taking Vendor out of that would take it out of the
-- script being written.
local function withoutScriptFields(key, tbl)
    local names = export.notDefaulted[key]
    if not names or type(tbl) ~= "table" then return tbl end
    local out = {}
    for name, value in pairs(tbl) do out[name] = value end
    for _, name in ipairs(names) do out[name] = nil end
    return out
end

function export.saveSettings(key, tbl)
    local tblStr = json.encodeToJson(withoutScriptFields(key, tbl))
    reaper.SetExtState(stateName,key, tblStr, true)
end

-- Changing a stored default is not enough on its own.
--
-- getSettings fills in a key only where the saved settings do not have one, so a default
-- that has already been written -- and it is written the first time the Creator runs --
-- keeps the value it was given then. Changing the default in this file reaches nobody who
-- has opened the Creator before.
--
-- So each change of a stored default gets a number here, and the settings it affects are
-- dropped once from the saved copy, which lets the new default take. Dropped once: after
-- that the saved value wins again, so someone who sets it back keeps it.
export.settingsVersion = 1
export.settingsMigrations = {
    -- 1: "Drop PDC when a note has no articulation" was withdrawn. It is no longer a
    --    setting, so the saved copy is cleared of it rather than carrying a value nothing
    --    reads. A migration can therefore name a setting this file no longer defines.
    [1] = { InstrumentSettings = { "pdcOffWithoutArticulation" } },
}

local function applyMigrations(key, tbl)
    local versionKey = "settingsVersion_" .. key
    local saved = tonumber(reaper.GetExtState(stateName, versionKey)) or 0
    if saved >= export.settingsVersion then return end
    for version = saved + 1, export.settingsVersion do
        local drops = export.settingsMigrations[version]
        for _, name in ipairs(drops and drops[key] or {}) do
            tbl[name] = nil
        end
    end
    reaper.SetExtState(stateName, versionKey, tostring(export.settingsVersion), true)
end

function export.getSettings(key, default) 
    if not default then 
        default = export[key]
    end
    if reaper.HasExtState(stateName, key) then
        local tblStr = reaper.GetExtState(stateName,key)
        tbl = json.decodeFromJson(tblStr)
    else
        tbl = {}
    end
    -- Whatever the stored default says about a vendor or a patch, a new script is not that
    -- patch. See notDefaulted: saving strips these, and so does reading, so a default
    -- written before that holds them hands none of them on.
    for _, name in ipairs(export.notDefaulted[key] or {}) do tbl[name] = nil end
    applyMigrations(key, tbl)
    -- BACKWARDS COMPATABILITY
    for key, value in pairs(default) do
        if type(value) == "table" then 
            if tbl[key] == nil then
                tbl[key] = {}
            end
            
            for subKey, subValue in pairs(value) do
                if tbl[key][subKey] == nil then
                    tbl[key][subKey] = subValue
                end
            end
        else  
            if tbl[key] == nil then
                tbl[key] = value
            end
        end
    end
    export.saveSettings(key, tbl)

    return tbl
end


function export.saveAppSettings()
    local settingsStr = json.encodeToJson(appSettings)
    reaper.SetExtState(stateName,"appSettings", settingsStr, true) 
end

function export.getAppSettings() 
    local defaultAppSettings = export.app
    if reaper.HasExtState(stateName, "appSettings") then 
        local settingsStr = reaper.GetExtState(stateName,"appSettings") 
        appSettings = json.decodeFromJson(settingsStr)
    else    
        appSettings = {}
    end


    -- BACKWARDS COMPATABILITY
    for key, value in pairs(defaultAppSettings) do
        if type(value) == "table" then 
            if appSettings[key] == nil then
                appSettings[key] = {}
            end
            
            for subKey, subValue in pairs(value) do
                if appSettings[key][subKey] == nil then
                    appSettings[key][subKey] = subValue
                end
            end
        else  
            if appSettings[key] == nil then
                appSettings[key] = value
            end
        end
    end
    export.saveAppSettings()

    return appSettings
end



return export