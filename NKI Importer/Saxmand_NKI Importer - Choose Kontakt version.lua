-- @description NKI Importer
-- @author Saxmand
-- @version 1.3
-- @about
--   # NKI Importer
--
--   Drop Kontakt instruments (.nki) or multis (.nkm) on the arrange view, or select them in
--   Finder/Explorer and run "Import selected NKI files", and each one gets a new track with
--   Kontakt and the instrument or multi loaded. Several files load one after another with a
--   progress window.
--
--   Drop folders too: their Kontakt files (subfolders included) go into a list to confirm
--   first, and load into folder tracks named after the folders. Turn on "Collect files before
--   loading" to gather files in that list from several places before loading - once loading
--   starts, the mouse is busy.
--
--   - Drag and drop needs the "NKI Importer extension" package (same repository).
--   - Requires js_ReaScriptAPI.
--   - Kontakt 7 and 8. When more than one Kontakt is installed you're asked once which to use
--     (change it later with "Choose Kontakt version").
--   - Patches you have loaded once are saved to a chunk database and come back instantly after
--     that, with no Kontakt window at all. A patch that is new to the database is handed to
--     Kontakt as a drag-and-drop (needs the extension), and only if that is refused does the
--     importer fall back to clicking Kontakt's File > Load... for you.
--   - Works with Kontakt's window embedded in another window (ReaFXtive's embedded FX windows,
--     a device rack), as long as the top of Kontakt's picture - the row the Files button is on -
--     is in view rather than scrolled out of sight.
--   - macOS: REAPER needs Accessibility access (System Settings > Privacy & Security >
--     Accessibility).
-- @provides
--   [nomain] nki_common.lua
--   [darwin] nki_helper.js
--   [nomain] Saxmand_NKI Importer - Import dropped files.lua
--   [main darwin] Saxmand_NKI Importer - Import selected NKI files in Finder.lua
--   [main windows] Saxmand_NKI Importer - Import selected NKI files in Explorer.lua
--   [main] Saxmand_NKI Importer - Collect files before loading (toggle).lua
--   [main] Saxmand_NKI Importer - Set loading delays.lua
-- @changelog
--   + Patches load from a chunk database: the first load of a patch is captured, and every
--     load after that is instant, with no Kontakt window and no clicking. Kontakt 8 compresses
--     the patch name out of its state, so a load is confirmed by the state growing and then
--     holding steady rather than by reading the name back.
--   + A patch new to the database is handed to Kontakt as a synthesized drag-and-drop through
--     the extension - no Files menu, no Load dialog, no cursor. Kontakt loads such a drop but
--     reports that it did not, so the result is confirmed from its state instead of trusted.
--   + Imports are hidden by default: Kontakt is worked on near-invisibly and nothing is left
--     on screen afterwards.
--   + Kontakt files can be dropped on the track panel (TCP) as well as the arrange view.
--   + "Calibrate Kontakt clicks" has gone. Kontakt 7 and 8 click points are built in, and the
--     click path is now only a last resort behind the chunk database and the drop.

-- NKI Importer: choose which installed Kontakt new tracks get (asked automatically on first
-- use when more than one is installed). Click offsets are kept per version.

local script_dir = debug.getinfo(1, "S").source:match("^@?(.*[/\\])")
local C = dofile(script_dir .. "nki_common.lua")
if not C.checkRequirements() then return end

C.chooseKontakt()
