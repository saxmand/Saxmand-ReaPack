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
    -- Low-latency monitoring bypasses effects that report latency, which switches an
    -- articulation script off entirely. ReaLLM is asked to leave them alone instead.
    keepScriptsInLowLatency = true,
    -- Most of the Synchron libraries are built in steps -- a velocity range, then an
    -- articulation, then a type -- where a layer settles only the step after it. Off, a
    -- layer speaks about everything that follows it.
    dynamicLayersOneDimensional = false,
    -- The last step has nothing after it to speak about, so its rows hold no boxes.
    dynamicLayersHideLastLayer = true,
}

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
}



-- Which modifier each column starts on. It comes from the registry, where it sits beside
-- the modifiers that column actually offers, so a default that is not one of them is now
-- something a test can catch. A column with no default starts on nothing, as before.
export.column_modifiers = require("features").defaultModifiers()

function export.saveSettings(key, tbl)
    local tblStr = json.encodeToJson(tbl)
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