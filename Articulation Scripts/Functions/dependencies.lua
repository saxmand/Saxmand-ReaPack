--@noindex
--
-- The extensions the package cannot run without, asked about once, before anything is
-- drawn. Each one is here because something central needs it, not because it is handy:
--
--   js_ReaScriptAPI  the window handles every surface is placed and focused by
--   ReaImGui         every window in the package
--   SWS/S&M          the Creator's clipboard (copy a table out, paste a map in), the
--                    inline MIDI editor's focus, an instrument's plugin file name, and
--                    the FX-window float bit that is put back after a marker is added
--
-- The code still guards the SWS calls it can answer without, so a user who ignores the
-- message box loses a feature rather than hitting a Lua error.
local checkDependcies = {}

local function missing(name, howToGetIt)
    reaper.ShowMessageBox(
        "Missing required extension: " .. name .. "\n\n" .. howToGetIt,
        "Missing Dependency", 0)
    return false
end

local reaPackLink = "Install it via this ReaPack link:\n" ..
    "https://github.com/ReaTeam/Extensions/raw/master/index.xml"

-- The SWS functions the package calls. Checked by name, so an SWS too old to have one
-- of them is caught here with the version on the screen, rather than as a Lua error in
-- the middle of whichever feature happened to ask first.
local swsNeeds = {
    "CF_GetClipboard",
    "CF_SetClipboard",
    "BR_GetMouseCursorContext",
    "BR_GetMouseCursorContext_MIDI",
    "BR_GetMouseCursorContext_Take",
    "BR_IsMidiOpenInInlineEditor",
    "BR_TrackFX_GetFXModuleName",
    "SNM_GetIntConfigVar",
    "SNM_SetIntConfigVar",
}

function checkDependcies.main()

    -- Check js_ReaScriptAPI
    if not reaper.JS_Dialog_BrowseForSaveFile then
        return missing("js_ReaScriptAPI", reaPackLink)
    end

    -- Check ReaImGui
    --local ok, reaper_imgui = pcall(require, 'imgui')

    if not reaper.ImGui_CreateContext then
        return missing("ReaImGui (ReaScript binding for Dear ImGui)", reaPackLink)
    end

    -- Check SWS/S&M. It has its own installer and is not in the ReaPack repository
    -- above, so it gets its own link.
    if not reaper.CF_GetSWSVersion then
        return missing("SWS/S&M\n\n" ..
            "The Creator's copy and paste, the inline MIDI editor's focus and the\n" ..
            "reading of an instrument's plugin name are all SWS.",
            "Download it from:\nhttps://www.sws-extension.org")
    end

    for _, name in ipairs(swsNeeds) do
        if not reaper[name] then
            reaper.ShowMessageBox(
                "The installed SWS/S&M extension is too old.\n\n" ..
                "It has no " .. name .. "(), which this package calls.\n" ..
                "Installed version: " .. tostring(reaper.CF_GetSWSVersion()) .. "\n\n" ..
                "Update it from:\nhttps://www.sws-extension.org",
                "Missing Dependency", 0)
            return false
        end
    end

    return true
end
return checkDependcies
