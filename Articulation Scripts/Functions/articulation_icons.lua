-- @noindex
-- The articulation icons, and where each one sits on the sheet.
--
-- One sheet per screen density, in ../Icons, each a 13 x 10 grid read left to right and
-- then top to bottom. This file is the only place that grid is written down: the order
-- below IS the layout, so a name moved here moves the icon it draws.
--
-- The icons are white with an alpha channel. Nothing draws them as they are -- they are
-- tinted to whatever colour the text beside them is, which is what lets one sheet serve
-- a light theme and a dark one.
--
-- Where they come from, and the eighteen that are not here, is in ../Icons/NOTICE.md.

local export = {}

-- The cell size of the 1x sheet. The others are this scaled by their density, and the
-- sheet is sized to hold the grid exactly, so a cell's corner in UV is pure arithmetic
-- and the same for every density -- which is why only one set of numbers is needed.
export.cellWidth = 32
export.cellHeight = 28
export.columns = 13

-- The sheets, by the density each is drawn at. ImageSet picks between them.
export.sheets = {
    { scale = 1,   file = "articulations.png" },
    { scale = 1.5, file = "articulations@1.5x.png" },
    { scale = 2,   file = "articulations@2x.png" },
}

-- Reading order, which is grid order.
export.names = {
    "accented-half", "accented-quarter", "acciaccatura-quarter", "alt-circle", "blend", "bow-down", "bow-up", "col-legno", "col-legno-whole", "con-sord", "con-sord-blend", "con-sord-bow-down", "con-sord-bow-up",
    "con-sord-sul-pont", "con-sord-sul-pont-bow-up", "cresc-f-half", "cresc-half", "cresc-m-half", "cresc-mf-half", "cresc-mp-half", "cresc-p-half", "cresc-quarter", "crescendo", "cuivre", "dblstop-5th", "dblstop-5th-eighth",
    "decrescendo", "fall", "fanfare", "flautando", "flautando-con-sord", "flautando-con-sord-eighth", "fx", "ghost-eighth", "harmonics", "harmonics-natural", "harmonics-natural-eighth", "harp-pdlt2", "legato",
    "legato-blend-generic", "legato-bowed", "legato-bowed2", "legato-con-sord", "legato-fast", "legato-flautando", "legato-gliss", "legato-portamento", "legato-portamento-con-sord", "legato-portamento-flautando", "legato-runs", "legato-slow", "legato-slow-blend",
    "note-tied", "legato-sul-c", "legato-sul-g", "legato-sul-pont", "legato-tremolo", "legato-vibrato", "list", "marcato-half", "marcato-quarter", "note-acciaccatura", "light", "note-eighth", "note-half",
    "note-quarter", "note-sixteenth", "note-whole", "phrase2", "pizz", "pizz-bartok", "pizz-con-sord", "pizz-mix", "pizz-sul-pont", "rest-quarter", "ricochet", "rip", "plop",
    "run-major", "run-minor", "sfz", "spiccato", "spiccato-breath", "spiccato-brushed", "spiccato-brushed-con-sord", "spiccato-brushed-con-sord-sul-pont", "spiccato-feathered", "staccatissimo-stopped", "staccato", "staccato-breath", "staccato-con-sord",
    "staccato-dig", "staccato-harmonics", "staccato-harmonics-half", "staccato-stopped", "staccato-sfz", "stopped", "sul-c", "sul-g", "sul-pont", "sul-tasto", "tenuto-eighth", "tenuto-half", "tenuto-quarter",
    "tremolo", "tremolo-con-sord", "tremolo-con-sord-sul-pont", "tremolo-sul-pont", "tremolo-ghost", "tremolo-harmonics", "tremolo-fingered", "tremolo-measured-eighth", "tremolo-measured-sixteenth", "tremolo-measured-eighth-con-sord", "tremolo-measured-sixteenth-con-sord", "trill", "trill-maj2",
    "trill-maj3", "trill-min2", "trill-min3", "trill-perf4", "vibrato", "vibrato-con-sord", "vibrato-molto", "portato", "scoop", "bend-up", "bend-down", "fortepiano", "multitongued",
}

export.rows = math.ceil(#export.names / export.columns)

-- The other names a bank can call these by.
--
-- An imported Reaticulate bank carries whatever its author typed in i=, and Reaticulate
-- answers several names with one picture: "marcato" is drawn with the half-note marcato,
-- the three "frozen" names are plain notes, both pizz variants are the one pizz. The
-- table is Reaticulate's own, so an imported bank lands on the icon it was drawn with
-- rather than on nothing.
--
-- Three of Reaticulate's aliases are left out: phrase-tremolo and phrase-tremolo-cresc
-- point at icons that are Blake Robinson's and are not here, and no-rosin points at one
-- that is on no sheet at all. They fall through as unknown, which draws nothing.
--
-- A fourth, cresc-m-half -> cresc-mf-half, is left out because the sheet has a
-- cresc-m-half of its own: Reaticulate looks an alias up before the name, so it draws
-- the mf icon and never uses that cell, which reads like something left behind when the
-- icon was added. Here the name wins over an alias, so the name is drawn with the icon
-- of the same name and the entry would do nothing.
export.aliases = {
    ["tremolo-measured"]       = "tremolo-measured-sixteenth",
    ["tremolo-150"]            = "tremolo-measured-sixteenth",
    ["tremolo-180"]            = "tremolo-measured-sixteenth",
    ["tremolo-150-con-sord"]   = "tremolo-measured-sixteenth-con-sord",
    ["tremolo-180-con-sord"]   = "tremolo-measured-sixteenth-con-sord",
    ["marcato"]                = "marcato-half",
    ["riccochet"]              = "ricochet",
    ["rip-downward"]           = "plop",
    ["staccato-overblown"]     = "staccato-stopped",
    ["vibrato-rachmaninoff"]   = "vibrato-molto",
    ["legato-slurred"]         = "note-tied",
    ["esp-half"]               = "note-half",
    ["pizz-a"]                 = "pizz",
    ["pizz-b"]                 = "pizz",
    ["frozen"]                 = "note-whole",
    ["frozen-eighth"]          = "note-eighth",
    ["frozen-half"]            = "note-half",
    ["col-legno-loose"]        = "col-legno",
}

-- Where a name sits, counting from 1. Built once, because the table is walked for every
-- cell that draws an icon and the list is long enough for that to show.
local position = {}
for i, name in ipairs(export.names) do position[name] = i end

-- ../Icons, found from this file rather than from whoever required it, so the folder
-- travels with the module.
local slash = package.config:sub(1, 1)
local folder = (debug.getinfo(1, "S").source:match("@(.*[/\\])") or "")
    :gsub("[Ff]unctions[/\\]$", "") .. "Icons" .. slash

--------------------------------------------------------------------------------
-- Icons that are files of their own
--------------------------------------------------------------------------------

-- The sheet is fixed: thirteen across, ten down, and no room for a hundred-and-thirty-
-- first. Anything added after it is one PNG per icon instead, named for the icon, in one
-- of two folders:
--
--   Icons/Extra/      -- shipped with the scripts, so they are on every install
--   Scripts/Saxmand ReaPack/Articulation Icons/   -- the user's own, which survive an update
--
-- A file is addressed by its name without the extension, which is the same string a map
-- already carries for a sheet icon: nothing else has to know which of the two a name came
-- from. The user's folder is read second and wins, so a shipped icon can be replaced
-- without the file being edited.
--
-- One cell of the sheet is 32 x 28, and a file is drawn into a box of that shape whatever
-- it measures, so an icon drawn at some other proportion comes out stretched. Draw them
-- at 32 x 28, or a whole multiple of it -- 64 x 56 is what the shipped three are -- and
-- they sit beside the sheet's own without anything moving.
-- Asked for rather than worked out once, because working the user's out means asking
-- REAPER where it keeps its things, and this module is loaded by scripts that have not
-- drawn anything yet and by tests that have no REAPER to ask.
function export.extraFolder()
    return folder .. "Extra" .. slash
end

-- Beside the installed package rather than at the top of the resource folder, which is
-- already crowded and is not where somebody goes looking for something of this script's.
-- ReaPack installs into Scripts/<repository name>/, so this sits next to the Articulation
-- Scripts folder it belongs to, under the same roof as everything else that came from the
-- repository.
--
-- An update cannot reach it: ReaPack only removes the files it put there itself, and these
-- were never in the index. It only clears a folder out when nothing is left in it, and the
-- note below is always left in it.
--
-- Nothing when there is no REAPER to ask: the shipped folder travels with this file and
-- is still read, so a script that loads this before REAPER is up, or a test, sees the
-- icons that ship rather than an error.
function export.userFolder()
    local root = reaper.GetResourcePath and reaper.GetResourcePath()
    if type(root) ~= "string" then return nil end
    return root .. slash .. "Scripts" .. slash .. "Saxmand ReaPack" .. slash
        .. "Articulation Icons" .. slash
end

-- The note that is written into the user's folder, so the standard is where the files
-- are rather than only in this comment.
--
-- Written to be handed to something that can draw: the prompt at the end is the whole of
-- what an icon has to be, in the words an image model needs, and it is there to be copied
-- rather than paraphrased. A note that only says "32 x 28, white on transparent" leaves
-- the reader to turn that into a prompt themselves, and the usual result is a coloured
-- picture with a white background, which the script tints to nothing.
export.NOTE_FILE = "How to add your own icons.txt"

function export.noteText()
    return table.concat({
"HOW TO ADD YOUR OWN ARTICULATION ICONS",
"======================================",
"",
"Every PNG in this folder is offered in the icon picker, under its own file name. The",
"folder is read again about once a second, so a file dropped in while the Creator is",
"open shows up without anything being restarted.",
"",
"Folders inside this one are read too, as deep as you care to nest them, so icons can",
"be sorted by instrument or by where they came from. A folder is only a way of keeping",
"them: an icon is still named by its file name alone, with no folder in front of it, so",
"two files of one name in two folders are one icon and only one of them is used.",
"",
"These sit beside the icons that ship with the scripts, and win over them: a file named",
"after one of those replaces it, which is how an icon you do not like gets changed",
"without editing anything inside the scripts.",
"",
"",
"WHAT A FILE HAS TO BE",
"---------------------",
"",
"1.  A PNG, with an alpha channel.",
"",
"2.  Drawn " .. export.cellWidth .. " x " .. export.cellHeight .. ", or a whole multiple of that: " ..
        (export.cellWidth * 2) .. " x " .. (export.cellHeight * 2) .. ", " ..
        (export.cellWidth * 4) .. " x " .. (export.cellHeight * 4) .. ", " ..
        (export.cellWidth * 8) .. " x " .. (export.cellHeight * 8) .. ".",
"    Every icon is drawn into a box of that shape whatever the file measures, so one",
"    drawn square comes out squeezed. " .. (export.cellWidth * 4) .. " x " ..
        (export.cellHeight * 4) .. " is a good size to work at.",
"",
"3.  WHITE artwork on a FULLY TRANSPARENT background. Nothing is drawn as it is: the",
"    script tints every icon to whatever colour the text beside it is, which is what",
"    lets one icon serve a light theme and a dark one. A black drawing comes out",
"    invisible, a coloured one comes out wrong, and a white background comes out as a",
"    white block.",
"",
"4.  Named for the icon. The file name without .png is the name a mapping carries, the",
"    name the picker searches, and the name the web surface asks the server for.",
"    No spaces and no colons -- the script skips any file that has either. Lower case",
"    with hyphens matches the ones that ship: con-sordino.png, metal-beater.png.",
"",
"5.  Room around the edge. The icons that ship leave about a tenth of the height clear",
"    on every side, so a row of them lines up and none of them touches the next.",
"",
"",
"HOW TO ADD ONE",
"--------------",
"",
"1.  Draw it, or have something draw it -- the prompt below is written for that.",
"2.  Save it into this folder, or any folder inside it, named for the icon.",
"3.  In the Creator, open the icon picker on any articulation and search for the name.",
"    If it is not there, press User icon folder in the picker, which looks again.",
"4.  The web surface serves these as files of their own. It picks a new one up the next",
"    time the map is published, which is as soon as anything in it changes.",
"",
"",
"A PROMPT TO HAND TO AN AI THAT CAN DRAW",
"---------------------------------------",
"",
"Copy this, put what you want where it says so, and save what comes back into this",
"folder under the name you chose.",
"",
"    Draw a single musical articulation icon.",
"",
"    SUBJECT: <say what the icon should show -- for example, a quarter note with a",
"    short horizontal line above its head, or the word \"loco\" in italic serif>",
"",
"    Size: " .. (export.cellWidth * 4) .. " x " .. (export.cellHeight * 4) ..
        " pixels exactly (a " .. export.cellWidth .. ":" .. export.cellHeight ..
        " ratio -- slightly wider than tall).",
"    Background: fully transparent. No background colour, no card, no border, no frame.",
"    Artwork: pure white (#FFFFFF), fully opaque, flat. No grey, no gradient, no",
"    shading, no outline, no drop shadow, no anti-aliased halo of another colour.",
"    Style: flat solid shapes, like a notation symbol in a font. Not a photograph, not",
"    3D, not sketched, not hand-drawn.",
"    Composition: one symbol, centred, filling most of the frame but leaving an even",
"    margin of about 10% on all four sides. Nothing else in the picture -- no text",
"    unless the subject above is text, no staff lines, no key signature, no notation",
"    paper, no decoration.",
"    Save as PNG with an alpha channel.",
"",
"If what comes back has a white or coloured background rather than a transparent one,",
"it is the wrong file: ask again, saying the background must be transparent. A picture",
"with a white background fills the whole cell with the text colour and shows nothing.",
"",
"",
"TEXT RATHER THAN A PICTURE",
"--------------------------",
"",
"Some articulations are written rather than drawn -- loco, c.sord, secco. For those,",
"say so as the subject: the word in a classical music serif, italic where a score would",
"print it in italic, white, filling the frame. Keep it short: three or four letters",
"read at the size these are drawn, a whole word does not.",
"",
    }, "\n") .. "\n"
end

-- The user's folder, made if it is not there yet and with the note in it. Answers the
-- path, or nothing when there is no REAPER to ask where it goes.
--
-- The note is written once and then left alone: somebody who has read it and deleted it
-- is not asking to be given it again every time the folder is opened.
function export.prepareUserFolder()
    local path = export.userFolder()
    if not path then return nil end
    reaper.RecursiveCreateDirectory(path, 0)
    local note = path .. export.NOTE_FILE
    local already = io.open(note, "r")
    if already then
        already:close()
    else
        local file = io.open(note, "w")
        if file then
            file:write(export.noteText())
            file:close()
        end
    end
    return path
end

-- Kept, because the picker asks for the list on every frame it is open and a folder walk
-- per frame is not worth the two names it would find -- but not kept for good: these are
-- files, and a user who drops one in is entitled to see it. Walked again once a second,
-- which no frame notices and which means every surface picks a new icon up by itself.
-- export.rescan() is for when that second is too long to wait.
local files, fileNames, walkedAt
local WALK_AGAIN_AFTER = 1

-- Subfolders as well, so icons can be kept in folders of their own -- by instrument, by
-- where they came from -- rather than lying in one heap. A folder is only a way of keeping
-- them: an icon is still addressed by its file name alone, with no folder in front of it,
-- which is what lets a map name one without knowing where it is filed. Two files of one
-- name in two folders are therefore one icon, and the one found last wins, exactly as the
-- user's folder already wins over the one that ships.
--
-- Depth is capped. A folder that leads back to itself -- which an alias will do on this
-- platform without looking like it does -- is otherwise a walk with no end.
local MAX_FOLDER_DEPTH = 8

local function readFolder(path, into, order, depth)
    if not path then return end
    local i = 0
    while true do
        local name = reaper.EnumerateFiles(path, i)
        -- Checked for a string rather than for nothing: this is the end of the folder, and
        -- a script with a stand-in for REAPER rather than REAPER itself answers whatever
        -- its stand-in answers. Walking on from that is a loop with no end to it.
        if type(name) ~= "string" then break end
        i = i + 1
        local bare = name:match("^(.+)%.[Pp][Nn][Gg]$")
        -- Only what a map could name: a file with a colon or a space in it would either
        -- break the record the page is sent or never be found by the name in the map.
        if bare and not bare:find("[:%s]") then
            if not into[bare] then order[#order + 1] = bare end
            into[bare] = path .. name
        end
    end

    if (depth or 1) >= MAX_FOLDER_DEPTH then return end
    if type(reaper.EnumerateSubdirectories) ~= "function" then return end
    -- Collected before any of them is walked, rather than walked as they are found.
    -- REAPER holds one folder listing at a time -- which is why there is an index of -1 to
    -- throw it away -- so asking about a subfolder in the middle of this loop throws away
    -- the listing the loop is reading. It is read again on the next step, and again on the
    -- one after, which turns a walk of n folders into n listings of each folder above them.
    local subfolders, j = {}, 0
    while true do
        local name = reaper.EnumerateSubdirectories(path, j)
        if type(name) ~= "string" then break end
        j = j + 1
        -- "." and ".." are not handed back by REAPER, but a stand-in for it may well hand
        -- back whatever the platform lists, and either of those is this folder again.
        if name ~= "" and name ~= "." and name ~= ".." then
            subfolders[#subfolders + 1] = name
        end
    end
    table.sort(subfolders)
    for _, name in ipairs(subfolders) do
        readFolder(path .. name .. slash, into, order, (depth or 1) + 1)
    end
end

local function readFolders()
    local now = os.time()
    if files and walkedAt and now - walkedAt < WALK_AGAIN_AFTER then return end
    walkedAt = now
    files, fileNames = {}, {}
    readFolder(export.extraFolder(), files, fileNames)
    readFolder(export.userFolder(), files, fileNames)
    table.sort(fileNames)
end

-- Forget what was found, so the next ask walks the folders again.
function export.rescan()
    files, fileNames, walkedAt = nil, nil, nil
end

-- The path of the file this name is drawn from, or nothing when it is not one of these.
function export.fileFor(name)
    if type(name) ~= "string" then return nil end
    readFolders()
    return files[name]
end

-- The names that are files, in the order they are shown: alphabetical, since they have no
-- grid to be in.
function export.fileNames()
    readFolders()
    return fileNames
end

-- Every name there is, the sheet's in grid order and then the files'. A picker walks this
-- rather than export.names, which is the sheet's layout and stays that.
function export.allNames()
    readFolders()
    local all = {}
    for _, name in ipairs(export.names) do all[#all + 1] = name end
    for _, name in ipairs(fileNames) do
        -- A file named after a cell of the sheet replaces it rather than appearing twice.
        if not position[name] then all[#all + 1] = name end
    end
    return all
end

-- Where the web server looks for them. The page cannot reach into the scripts folder, so
-- a copy of each file goes where the server serves from, under a folder of its own.
--
-- The sheet does not need this: the page carries it inlined. These do not fit that -- a
-- user's folder is read at run time and the page is a file on disk -- so they are served
-- as files and the page asks for one by name.
function export.webFolder()
    local root = reaper.GetResourcePath and reaper.GetResourcePath()
    if type(root) ~= "string" then return nil end
    return root .. slash .. "reaper_www_root" .. slash .. "articulation-icons" .. slash
end

local function sizeOf(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end")
    f:close()
    return size
end

-- Puts every file icon where the server can serve it, and answers how many it had to
-- copy. Called from wherever the map is published: that already runs only when something
-- changed, and a copy of two small pictures is not worth watching for more closely than
-- that.
--
-- A file already there of the same size is left alone, which is what stops this being a
-- copy per publish. Size rather than content because the whole point is not to read them:
-- an icon edited to exactly its old size is the one case this misses, and export.rescan()
-- followed by a publish settles that.
function export.publishToWeb()
    readFolders()
    if #fileNames == 0 then return 0 end
    local into = export.webFolder()
    if not into then return 0 end
    reaper.RecursiveCreateDirectory(into, 0)
    local copied = 0
    for _, name in ipairs(fileNames) do
        local from, to = files[name], into .. name .. ".png"
        if sizeOf(from) ~= sizeOf(to) then
            local src = io.open(from, "rb")
            if src then
                local bytes = src:read("a")
                src:close()
                local dst = io.open(to, "wb")
                if dst then
                    dst:write(bytes)
                    dst:close()
                    copied = copied + 1
                end
            end
        end
    end
    return copied
end

-- The name the sheet knows this by: itself, or what it is an alias for. Nothing when
-- the sheet has neither, which is how a name from a later sheet, one of the eighteen
-- that are not here, or a typo all read.
function export.resolve(name)
    if type(name) ~= "string" then return nil end
    if position[name] then return name end
    local alias = export.aliases[name]
    if alias and position[alias] then return alias end
    return nil
end

-- Whether this is a name the sheet can draw.
function export.has(name)
    return export.resolve(name) ~= nil or export.fileFor(name) ~= nil
end

-- The names that ship as files of their own, which is Icons/Extra and not the user's
-- folder. Walked once and kept: this folder is inside the install and does not change
-- while REAPER is running, unlike the user's, which is walked again every second.
local shippedNames
local function shipped()
    if shippedNames then return shippedNames end
    shippedNames = {}
    local found, order = {}, {}
    readFolder(export.extraFolder(), found, order)
    for name in pairs(found) do shippedNames[name] = true end
    return shippedNames
end

-- The name a guess may answer with: one the sheet draws, or one that ships as a file.
--
-- Not export.has, which also answers for the user's own folder. A guess has to come out
-- the same on every machine -- the same map opened on two of them should fill the column
-- with the same icons -- and a name that is only in one person's folder would not. Those
-- are chosen by hand in the picker, which is where a name only this machine knows belongs.
function export.guessable(name)
    local onSheet = export.resolve(name)
    if onSheet then return onSheet end
    if type(name) == "string" and shipped()[name] then return name end
    return nil
end

-- Where a name sits in the grid, counting from 1 in reading order. Nothing when the
-- sheet does not have it.
--
-- For somewhere that cannot be handed UV fractions: the web surface sends one number per
-- articulation and works the cell out from the same two figures this file holds, rather
-- than being sent four fractions each.
function export.cell(name)
    return position[export.resolve(name)]
end

-- What the page is sent for an icon: a cell number for one on the sheet, the name itself
-- for one that is a file of its own, and an empty string for a name neither has.
--
-- The two are told apart by the page the way they are told apart here -- a number is the
-- sheet, anything else is a file it asks the web server for by name. Keeping it in one
-- field means a page from before the files reads a name as nought and draws no icon,
-- rather than drawing the wrong one.
-- The file is asked for first, as the drawing asks for it first: a file named after a
-- cell replaces that cell, and the cell is still there to be found, so asking the sheet
-- first would have the page draw the sheet's picture while every other surface drew the
-- file's.
function export.wire(name)
    if export.fileFor(name) then return name end
    local at = export.cell(name)
    if at then return tostring(at) end
    return ""
end

-- The corners of a name's cell, as fractions of the sheet, which is what the drawing
-- calls want. Nothing when the sheet does not have it.
function export.uv(name)
    local at = position[export.resolve(name)]
    if not at then return nil end
    local column = (at - 1) % export.columns
    local row = math.floor((at - 1) / export.columns)
    return column / export.columns,
           row / export.rows,
           (column + 1) / export.columns,
           (row + 1) / export.rows
end

-- The names holding every word of the search, in grid order. An empty search is every
-- name, so a picker can run its list through this whatever the field holds.
--
-- Split on spaces rather than matched whole, so "con sord" finds con-sord without the
-- hyphen having to be typed, and "trill min" finds trill-min2 and trill-min3 while
-- "min trill" finds them too.
--
-- The hyphen is taken out of what is typed as well as out of the name. Only taking it
-- out of the name meant that typing a name the way it is actually written -- con-sord,
-- straight off the tooltip -- looked for that hyphen in text that no longer had one and
-- found nothing at all.
function export.search(text)
    local words = {}
    for word in tostring(text or ""):lower():gsub("%-", " "):gmatch("%S+") do
        words[#words + 1] = word
    end
    local every = export.allNames()
    if #words == 0 then return every end
    local found = {}
    for _, name in ipairs(every) do
        -- Each word has to be somewhere in the name. The name keeps its hyphens: a word
        -- taken out from between two of them is still a run of letters inside it, so
        -- "sord" is found in "con-sord-bow-up" without the name being taken apart.
        local all = true
        for _, word in ipairs(words) do
            if not name:find(word, 1, true) then all = false break end
        end
        if all then found[#found + 1] = name end
    end
    return found
end

--------------------------------------------------------------------------------
-- Guessing one from a name
--------------------------------------------------------------------------------

-- The words an articulation is likely to be called by, against the words the icons are
-- named with. The icon names are a vocabulary of their own -- "sord", "pizz", "maj2" --
-- and almost nobody writes their map in it.
--
-- Only translations go here. A word that is already an icon's word needs no entry, and
-- anything that takes a whole phrase to decide belongs in export.phrases below.
export.synonyms = {
    pizzicato    = "pizz",
    sordino      = "sord",
    sordina      = "sord",
    sordine      = "sord",
    muted        = "sord",
    mute         = "sord",
    mutes        = "sord",
    stacc        = "staccato",
    spizz        = "spiccato",
    spicc        = "spiccato",
    marc         = "marcato",
    trills       = "trill",
    tr           = "trill",
    vib          = "vibrato",
    harm         = "harmonics",
    harmonic     = "harmonics",
    ponticello   = "pont",
    pont         = "pont",
    tasto        = "tasto",
    gliss        = "gliss",
    glissando    = "gliss",
    slide        = "gliss",
    port         = "portamento",
    porta        = "portamento",
    crescendo    = "cresc",
    -- and the other way round, so "Long cresc" finds the crescendo. The sheet has both a
    -- plain crescendo and a cresc-<dynamic>-half family, so either word has to reach both:
    -- a name saying only "cresc" lands on the plain one, and one that also says a dynamic
    -- scores the longer name and wins.
    cresc        = "crescendo",
    dim          = "decrescendo",
    diminuendo   = "decrescendo",
    decresc      = "decrescendo",
    fp           = "fortepiano",
    sforzando    = "sfz",
    -- The rest of the family. "Sforzato" is as common as "sforzando" in a library's own
    -- naming, and spelling it out used to find nothing at all; sfz is also what the two
    -- that lean on a dynamic are drawn as, there being no picture of their own for them.
    sforzato     = "sfz",
    sforzati     = "sfz",
    sforzandi    = "sfz",
    sforzatissimo = "sfz",
    sfzp         = "sfz",
    sfp          = "sfz",
    flutter      = "multitongued",
    tongued      = "multitongued",
    tongue       = "multitongued",
    roll         = "tremolo",
    trem         = "tremolo",
    measured     = "measured",
    -- a trill is named for the interval it is, and nobody writes "maj2"
    major        = "maj2",
    minor        = "min2",
    semitone     = "min2",
    ["whole"]    = "whole",
    accent       = "accented",
    accented     = "accented",
    legno        = "legno",
    doit         = "rip",
    flop         = "plop",
    bartok       = "bartok",
    snap         = "bartok",
    -- a hammer-on and a pull-off are both slurred notes, which is the tie
    hammer       = "tied",
    pull         = "tied",
}

-- Whole names that mean an icon the words alone would not find. These are tried before
-- anything is scored, so they settle the cases where a name decomposes into words that
-- each point somewhere else -- "half-step trill" is not a half note, and "sustain" has
-- no word in common with the plain note it is drawn as.
export.phrases = {
    ["sustain"]           = "note-whole",
    ["sustains"]          = "note-whole",
    ["sus"]               = "note-whole",
    ["long"]              = "note-whole",
    ["long notes"]        = "note-whole",
    ["long note"]         = "note-whole",
    ["normal"]            = "note-whole",
    ["natural"]           = "note-whole",
    ["ordinario"]         = "note-whole",
    ["ord"]               = "note-whole",
    ["arco"]              = "note-whole",
    -- Medium sits between the two, as a quarter note sits between a whole and a
    -- staccato dot. Its siblings above and below it are already here.
    ["medium"]            = "note-quarter",
    ["med"]               = "note-quarter",
    ["mediums"]           = "note-quarter",
    ["medium notes"]      = "note-quarter",
    ["medium note"]       = "note-quarter",
    ["short"]             = "staccato",
    ["short notes"]       = "staccato",
    ["short note"]        = "staccato",
    ["up bow"]            = "bow-up",
    ["bow up"]            = "bow-up",
    ["down bow"]          = "bow-down",
    ["bow down"]          = "bow-down",
    ["half step trill"]   = "trill-min2",
    ["semitone trill"]    = "trill-min2",
    ["whole step trill"]  = "trill-maj2",
    ["whole tone trill"]  = "trill-maj2",
    ["half tone trill"]   = "trill-min2",
    ["palm mute"]         = "stopped",
    ["hammer on"]         = "note-tied",
    ["pull off"]          = "note-tied",
    ["bend up"]           = "bend-up",
    ["bend down"]         = "bend-down",
    -- A note that climbs away from itself, which is the fall the other way up. "Doit" is
    -- what a jazz chart writes for it; the scoop, which climbs INTO a note, is the sheet's
    -- own and is already found by its name.
    ["rise"]              = "rise",
    ["rises"]             = "rise",
    ["doit"]              = "rise",
    ["doits"]             = "rise",
    ["quarter"]           = "note-quarter",
    ["quarters"]          = "note-quarter",
    ["eight"]             = "note-eighth",
    ["eighth"]            = "note-eighth",
    ["sixteenth"]         = "note-sixteenth",
    ["half"]              = "note-half",
    -- "forte" and "piano" each mean something on their own and neither is this
    ["forte piano"]       = "fortepiano",
    ["fortepiano"]        = "fortepiano",
    -- Reaticulate draws a measured tremolo as the sixteenth one; the words alone cannot
    -- choose between the eighth and the sixteenth, so they are not asked
    ["measured tremolo"]  = "tremolo-measured-sixteenth",
    ["tremolo measured"]  = "tremolo-measured-sixteenth",
    -- single words that name a two-part icon, which the two-part rule above would
    -- otherwise throw away
    ["slide"]             = "legato-gliss",
    ["gliss"]             = "legato-gliss",
    ["glissando"]         = "legato-gliss",
    ["portamento"]        = "legato-portamento",
    ["runs"]              = "legato-runs",
    ["run"]               = "legato-runs",
    ["hairpin"]           = "crescendo",
    ["bartok"]            = "pizz-bartok",
    ["snap"]              = "pizz-bartok",
    ["staccatissimo"]     = "staccatissimo-stopped",

    -- Named for the mark and nothing else. Every icon of these on the sheet is qualified
    -- by a note value -- accented-half, tenuto-quarter, marcato-half -- and an icon's name
    -- has to be covered word for word before it scores, so "Tenuto" on its own reached
    -- none of them and fell through to the fx box. The quarter note is the neutral one of
    -- each family, as it is for "medium" above.
    --
    -- These are the names a notation program writes, which is how they arrive from a
    -- linked Instrument X track, and they are what half the libraries on disk call them
    -- too.
    ["accent"]            = "accented-quarter",
    ["accents"]           = "accented-quarter",
    ["accented"]          = "accented-quarter",
    ["tenuto"]            = "tenuto-quarter",
    ["tenutos"]           = "tenuto-quarter",
    ["ten"]               = "tenuto-quarter",
    -- Col legno arrives written out, abbreviated, or with the stop after the c.
    ["legno"]             = "col-legno",
    ["col legno"]         = "col-legno",
    ["c legno"]           = "col-legno",
    ["col leg"]           = "col-legno",
    -- A slur is a tie between notes, which is the picture the sheet has for it.
    ["slur"]              = "note-tied",
    ["slurred"]           = "note-tied",
    ["slurs"]             = "note-tied",

    -- The ring a score prints over a note that is neither stopped nor muted. It used to
    -- be answered with the plain long note, which is what "open" means on a string but
    -- not on a horn or a hi-hat, where it is the opposite of the mute beside it.
    ["open"]              = "open",
    ["opens"]             = "open",
    ["ouvert"]            = "open",

    -- Dry and short. Nothing on the sheet is named for it, and the plain staccato dot is
    -- what a score prints where an Italian hand would have written secco.
    ["secco"]             = "staccato",
    ["sec"]               = "staccato",

    -- The plural, which a library writes as often as the singular.
    ["glissandi"]         = "legato-gliss",
    ["portamenti"]        = "legato-portamento",

    -- Percussion.
    --
    -- A roll is a tremolo however it is written, so a roll that holds its level is the
    -- tremolo already on the sheet; one that follows a hairpin has a picture of its own,
    -- or the two would be drawn the same and the names would be doing all the work.
    ["static roll"]       = "tremolo",
    ["static rolls"]      = "tremolo",
    ["sustained roll"]    = "tremolo",
    ["sustained rolls"]   = "tremolo",
    -- Dynamics as such, rather than one direction of them: the hairpin opening over the
    -- hairpin closing. "Dynamic roll" below is a phrase of its own and is looked up whole,
    -- so it still reaches the roll rather than this.
    ["dynamic"]           = "dynamic",
    ["dynamics"]          = "dynamic",
    ["dyn"]               = "dynamic",
    ["dynamic roll"]      = "dynamic-roll",
    ["dynamic rolls"]     = "dynamic-roll",
    ["crescendo roll"]    = "dynamic-roll",
    ["crescendo rolls"]   = "dynamic-roll",
    -- One stroke where a roll has many, which is how the two are drawn as well as what
    -- they are.
    ["single stroke"]     = "single-strokes",
    ["single strokes"]    = "single-strokes",
    ["singles"]           = "single-strokes",
    ["metal beater"]      = "metal-beater",
    ["metal beaters"]     = "metal-beater",
    ["metal mallet"]      = "metal-beater",
    ["metal mallets"]     = "metal-beater",
    ["metal"]             = "metal-beater",
    ["plastic beater"]    = "plastic-beater",
    ["plastic beaters"]   = "plastic-beater",
    ["plastic mallet"]    = "plastic-beater",
    ["plastic mallets"]   = "plastic-beater",
    ["plastic"]           = "plastic-beater",
    ["wood beater"]       = "wood-beater",
    ["wood beaters"]      = "wood-beater",
    ["wooden beater"]     = "wood-beater",
    ["wooden beaters"]    = "wood-beater",
    ["wood mallet"]       = "wood-beater",
    ["wood mallets"]      = "wood-beater",
    ["wooden mallet"]     = "wood-beater",
    ["wooden mallets"]    = "wood-beater",
    ["wood"]              = "wood-beater",
    ["wooden"]            = "wood-beater",
    ["leather beater"]    = "leather-beater",
    ["leather beaters"]   = "leather-beater",
    ["leather mallet"]    = "leather-beater",
    ["leather mallets"]   = "leather-beater",
    ["leather"]           = "leather-beater",
    -- A bow on its own is the bow itself. The sheet's bow marks are the up and the down,
    -- which is a direction and not what a bowed cymbal is asking for.
    ["bow"]               = "bow",
    ["bowed"]             = "bow",
    ["with bow"]          = "bow",

    -- Written rather than drawn.
    --
    -- At written pitch again, after an octave sign. A score prints the word, so so do we.
    ["loco"]              = "loco",
    -- The whole keyboard rather than a part of it, which is what a sampled piano means by
    -- it and what a keyswitch map puts on the switch that turns the range limit off.
    ["88 keys"]           = "88-keys",
    ["88"]                = "88-keys",
    ["full range"]        = "88-keys",
}

-- A long note, and what it is or what it turns into.
--
-- Two families, both of them written the same way by every library: the word for the long
-- note, then the thing. "Sustain non vib", "Sus to cresc", "Long to sul pont". The long
-- word in front is not what the articulation is about and the thing after it is, so each
-- of these is written once and the words that can stand in front of it are put there by
-- the loop rather than by hand.
--
-- long, short and medium are left out of the heads: they are weak words already, so a
-- name carrying one is asked a second time without it and lands on the bare phrase here.
-- "Sustain" is not weak -- on its own it is the whole note and has to stay that -- so it
-- is spelled out.
--
-- These have to be phrases rather than left to the scoring. Scored, "Sustain non vib"
-- finds the sheet's vibrato through "vib" and draws the wavy line, which is the opposite
-- of what the articulation is.
do
    local heads = { "", "sus ", "sustain ", "sustains ", "sustained ", "note " }
    local tails = {
        -- An ordinary tone, which a score draws as a straight line where a vibrato has a
        -- wavy one.
        ["non vibrato"]        = "non-vibrato",
        ["non vib"]            = "non-vibrato",
        ["nonvib"]             = "non-vibrato",
        ["non vibr"]           = "non-vibrato",
        ["no vibrato"]         = "non-vibrato",
        ["no vib"]             = "non-vibrato",
        ["senza vibrato"]      = "non-vibrato",
        ["senza vib"]          = "non-vibrato",
        ["nv"]                 = "non-vibrato",
        -- Written with stops, which arrive here as spaces.
        ["n v"]                = "non-vibrato",

        -- And the ones that start as one thing and become another partway through.
        ["to cresc"]           = "to-cresc",
        ["to crescendo"]       = "to-cresc",
        ["cresc end"]          = "to-cresc",
        ["to delicate end"]    = "to-delicate-end",
        ["to delicate"]        = "to-delicate-end",
        ["delicate end"]       = "to-delicate-end",
        ["to sul pont"]        = "to-sul-pont",
        ["to sulponti"]        = "to-sul-pont",
        ["to sulpont"]         = "to-sul-pont",
        ["to sul ponticello"]  = "to-sul-pont",
        ["to ponticello"]      = "to-sul-pont",
        ["to sp"]              = "to-sul-pont",
        ["to halftone trill"]  = "to-halftone-trill",
        ["to half tone trill"] = "to-halftone-trill",
        ["to trill half"]      = "to-halftone-trill",
        ["to half trill"]      = "to-halftone-trill",
        ["to wholetone trill"] = "to-wholetone-trill",
        ["to whole tone trill"]= "to-wholetone-trill",
        ["to trill whole"]     = "to-wholetone-trill",
        ["to whole trill"]     = "to-wholetone-trill",
        -- A trill with nothing said about its step is the whole tone one, as the sheet's
        -- own plain trill is.
        ["to trill"]           = "to-wholetone-trill",
        ["to vib"]             = "to-vib",
        ["to vibr"]            = "to-vib",
        ["to vibrato"]         = "to-vib",
        ["to expressiva"]      = "to-expressiva",
        ["to espressivo"]      = "to-expressiva",
        ["to express"]         = "to-expressiva",
        ["to expressive"]      = "to-expressiva",
        ["to espr"]            = "to-expressiva",
        ["to espress"]         = "to-expressiva",

        -- And one that goes nowhere: the bow turns round and the same note carries on.
        ["rebow"]              = "rebow",
        ["re bow"]             = "rebow",
        ["rebows"]             = "rebow",
        ["rebowed"]            = "rebow",
        ["rebowing"]           = "rebow",
        ["bow change"]         = "rebow",
        ["bow changes"]        = "rebow",
        ["change bow"]         = "rebow",
    }
    for _, head in ipairs(heads) do
        for tail, icon in pairs(tails) do
            export.phrases[head .. tail] = icon
        end
    end
end

-- A length in seconds, which is how a library names the tail it leaves behind.
--
-- Every half second from a half to five, added to the phrases above rather than written
-- out there: it is forty entries of the same shape, and a run written by hand is a run
-- with a gap in it. The icons are drawn to match, one file per step.
--
-- A name arrives here with its punctuation turned into spaces, so "0.5 sec" is asked for
-- as "0 5 sec" -- which is why the half steps are spelled with a space and not a stop.
do
    local written = { "half", "one", "one and a half", "two", "two and a half",
                      "three", "three and a half", "four", "four and a half", "five" }
    for half = 1, 10 do
        local value = half / 2
        local digits = (value % 1 == 0) and tostring(math.floor(value))
                                        or (math.floor(value) .. " 5")
        local name = digits:gsub(" ", "-")
            .. ((value == 1) and "-second" or "-seconds")
        for _, unit in ipairs({ "second", "seconds", "sec", "secs", "s" }) do
            export.phrases[digits .. " " .. unit] = name
            export.phrases[written[half] .. " " .. unit] = name
        end
        -- And written against the number with nothing between, which is how a short
        -- name does it: "2.5s" arrives as "2 5s", and "4s" as itself.
        for _, unit in ipairs({ "s", "sec", "secs" }) do
            export.phrases[digits .. unit] = name
        end
    end
end

-- Words that say how long a note is rather than what it is.
--
-- On their own they are an answer -- "Long" is a whole note, "Short" a staccato dot, and
-- both are in the phrases above. In front of something else they are a qualifier, and the
-- something else is the answer: "Long cresc" is a crescendo, not a long anything.
--
-- So a name is asked a second time with these taken out. Only as a phrase, and only after
-- the name as written has been asked: a map that says "Long notes" still means the whole
-- note, because that phrase is looked up first.
export.weakWords = {
    long = true, longs = true,
    short = true, shorts = true,
    medium = true, mediums = true, med = true,
}

-- The phrase with those words taken out, or nothing when that leaves it unchanged or
-- empty. Nothing means there is no second question worth asking.
local function withoutWeakWords(phrase)
    local kept = {}
    for word in phrase:gmatch("%S+") do
        if not export.weakWords[word] then kept[#kept + 1] = word end
    end
    local stripped = table.concat(kept, " ")
    if stripped == "" or stripped == phrase then return nil end
    return stripped
end

-- The words of a name, with anything the synonyms can translate added beside them.
--
-- Both the word and its translation are kept, because either may be what an icon is
-- named with: "muted" has to find con-sord through "sord", and a name that already says
-- "sord" must not stop being found.
local function vocabularyOf(text)
    local present, order = {}, {}
    local function add(word)
        if word ~= "" and not present[word] then
            present[word] = true
            order[#order + 1] = word
        end
    end
    for word in tostring(text or ""):lower():gsub("[^%w]+", " "):gmatch("%S+") do
        add(word)
        local synonym = export.synonyms[word]
        if synonym then
            for piece in synonym:gmatch("%S+") do add(piece) end
        end
    end
    return present, order
end

-- How well an icon's name is answered by a set of words.
--
-- An icon answers only when every word of its name is there. Part of a name is a
-- coincidence rather than an answer: "3rd Down" shares the word "down" with bow-down and
-- means nothing of the sort, and a bowing mark on an interval is worse than no icon.
--
-- The score is then how much the icon managed to say. Between two that both fit, the one
-- naming more is the more specific answer, so "Legato con sordino" comes out as
-- legato-con-sord and not as legato.
--
-- This was once a weighted business of partial credit and a penalty for unmatched parts.
-- Against the 271 articulations in the maps on this machine, neither changed a single
-- answer, so neither is here.
local function scoreOf(name, present)
    local parts, hit = 0, 0
    for part in name:gmatch("[^-]+") do
        parts = parts + 1
        if present[part] then hit = hit + 1 end
    end
    if hit ~= parts then return 0 end
    return parts
end

-- The phrase as it is looked up: lower case, single spaces, nothing but letters and
-- digits, so "Half-Step Trill" and "half step trill" are the same question.
local function phraseOf(text)
    return (tostring(text or ""):lower():gsub("[^%w]+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Single words that name an icon of more than one part, and name it on their own.
--
-- The two-part rule above throws away a single part of a longer name, which is what
-- stops "3rd Down" becoming a bowing mark. But "Marcato" really is the whole answer for
-- marcato-half, and "Sordino sustain" really is con-sord. These are consulted after the
-- scoring and not before it, so a name with more to say still wins: "Legato con sordino"
-- is scored as legato-con-sord rather than stopping at the word sordino.
export.strongWords = {
    marcato       = "marcato-half",
    sordino       = "con-sord",
    sord          = "con-sord",
    mute          = "con-sord",
    muted         = "con-sord",
    mutes         = "con-sord",
    bartok        = "pizz-bartok",
    snap          = "pizz-bartok",
    staccatissimo = "staccatissimo-stopped",
    portamento    = "legato-portamento",
    gliss         = "legato-gliss",
    glissando     = "legato-gliss",
    slide         = "legato-gliss",
    runs          = "legato-runs",
    hammer        = "note-tied",
    pull          = "note-tied",
}

-- A guess at the icon for an articulation, from its name and the group it is in.
--
-- The name is asked first and the group only if the name says nothing, because the group
-- is the coarser of the two: half a library is in a group called "long", and a group is
-- a good answer for an articulation called "Nr. 3" and a poor one for "Pizzicato".
--
-- There is always an answer. Nothing matching means the articulation is something this
-- does not know about, and fx is the icon for that.
function export.guess(title, group)
    -- Walked by hand rather than with ipairs over { title, group }: a nil title makes
    -- that table stop at the first element, and the group would never be asked.
    for _, text in ipairs({ title or "", group or "" }) do
        local phrase = phraseOf(text)
        if phrase ~= "" then
            local direct = export.phrases[phrase]
            if direct then return export.guessable(direct) or "fx" end

            -- The same question without the words that only say how long it is, so a
            -- qualifier in front of a name does not hide the name. Asked after the name
            -- as written, never instead of it.
            local stripped = withoutWeakWords(phrase)
            if stripped then
                local shortened = export.phrases[stripped]
                if shortened then return export.guessable(shortened) or "fx" end
            end

            -- The sheet only, not export.allNames(). A guess has to answer the same on
            -- every machine -- the same map opened on two of them should fill the column
            -- with the same icons -- and one of the two folders the files come from is
            -- the user's own. Files are chosen by hand in the picker, which is where a
            -- name that is only on this machine belongs.
            local present, order = vocabularyOf(phrase)
            local best, bestScore
            for _, name in ipairs(export.names) do
                local score = scoreOf(name, present)
                -- The more an icon says, the better it answers; between two that say
                -- as much, the one the sheet lists first, so the same name always
                -- guesses the same icon.
                --
                -- Breaking that tie on where the word appears instead -- a name leads
                -- with what it is about -- was measured against the 3,887 articulations
                -- in the maps on this machine and moved 143 of them, most of them to no
                -- better an answer. The sheet's order it is.
                if score > 0 and (not best or score > bestScore) then
                    best, bestScore = name, score
                end
            end
            if best then return best end

            -- Nothing scored, so a single telling word is better than giving up. In the
            -- order the name is written, so the first thing said about an articulation
            -- is what it is drawn as.
            for _, word in ipairs(order) do
                local strong = export.strongWords[word]
                local drawn = strong and export.guessable(strong)
                if drawn then return drawn end
            end
        end
    end
    return "fx"
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- ReaImGui hands back objects that are let go of once nothing refers to them, and that
-- go invalid when the context they were made for does. Check with ValidatePtr, make it
-- again when that fails, and keep it in a table keyed by itself: the shape is out of the
-- ReaImGui docs and is what the other scripts here use. The second key is not
-- bookkeeping for its own sake -- ReaImGui can hand out a pointer a dead object had, and
-- that is how the entry still holding it is found and cleared.
local cache = {}

-- The context the pictures are hung on, so they outlive a frame that does not use them.
--
-- ReaImGui lets go of a picture that was not used in a defer cycle, and a surface does not
-- use one on every frame: a table scrolled past its icon column, a preview showing a view
-- that draws no icons, a window waiting with nothing on it. Made again each time it is
-- wanted, ReaImGui eventually stops the script for "excessive creation of short-lived
-- resources", which is its name for exactly this. Attached, a picture lives as long as the
-- window does and is made once.
--
-- Told rather than found: the scripts here do not keep their context in the same place and
-- one of them keeps it to itself, so each says where to hang them as it makes one. A host
-- that has not said leaves this nil, and nothing here changes for it.
local attachTo

function export.useContext(ctx)
    attachTo = ctx
end

local function keep(object)
    if object and attachTo
       and reaper.ImGui_ValidatePtr(attachTo, "ImGui_Context*") then
        reaper.ImGui_Attach(attachTo, object)
    end
    return object
end

local function imageFromCache(file)
    local img = cache[file]
    if not img then
        img = {}
        cache[file] = img
    end
    if not reaper.ImGui_ValidatePtr(img.inst, "ImGui_Image*") then
        if img.inst then cache[img.inst] = nil end
        -- NoErrors: a missing or unreadable sheet leaves the icons undrawn, which every
        -- caller already copes with, rather than stopping the script.
        img.inst = reaper.ImGui_CreateImage(file, reaper.ImGui_ImageFlags_NoErrors())
        if not reaper.ImGui_ValidatePtr(img.inst, "ImGui_Image*") then
            img.inst = nil
            return nil
        end
        keep(img.inst)
        local prev = cache[img.inst]
        if prev and prev ~= img then prev.inst = nil end
        cache[img.inst] = img
    end
    return img.inst
end

-- The three sheets as one set, which is how ReaImGui is told they are the same picture
-- at three densities: it then picks whichever suits the screen the window is on, and the
-- caller goes on asking for one size.
local set

local function imageSet()
    if reaper.ImGui_ValidatePtr(set, "ImGui_ImageSet*") then return set end
    set = nil

    -- The sheets first, and a set only once one of them has loaded. An empty set cannot be
    -- drawn, so a set made where no sheet loaded would be a set made and dropped on every
    -- frame -- which is the excessive creation above all over again, and would stop the
    -- script of anybody whose Icons folder had not finished installing rather than leaving
    -- their icons undrawn.
    --
    -- Loading them first also means a sheet that appears later -- a part-finished install,
    -- say -- is picked up on the next frame rather than never.
    local loaded = {}
    for _, sheet in ipairs(export.sheets) do
        local image = imageFromCache(folder .. sheet.file)
        if image then loaded[#loaded + 1] = { scale = sheet.scale, image = image } end
    end
    if #loaded == 0 then return nil end

    set = keep(reaper.ImGui_CreateImageSet())
    for _, sheet in ipairs(loaded) do
        reaper.ImGui_ImageSet_Add(set, sheet.scale, sheet.image)
    end
    return set
end

-- Whether the icons can be drawn at all. A caller asks this once per frame and lays out
-- without them when it answers no.
function export.available()
    return imageSet() ~= nil
end

-- A cell is wider than it is tall, and squaring it squashes the notes, so a caller gives
-- the height it has room for and takes the width from here.
function export.widthFor(height)
    return height * export.cellWidth / export.cellHeight
end

-- Draws one icon into a draw list, tinted, and answers whether it drew. The sheet is
-- white with an alpha channel, so the tint is the colour the icon comes out: pass the
-- colour of the text it sits beside and it belongs to it in any theme.
--
-- No answer rather than an error for a name the sheet does not have, because a map can
-- carry a name from a sheet that has since changed, and an icon that fails to appear is
-- a better outcome there than a script that stops.
function export.draw(drawList, name, x, y, height, color)
    local width = export.widthFor(height)

    -- A file is one picture, so it is drawn whole, into the same box a cell would have
    -- had. The sheet is asked second: a file named after a cell replaces it.
    local file = export.fileFor(name)
    if file then
        local one = imageFromCache(file)
        if not one then return false end
        reaper.ImGui_DrawList_AddImage(drawList, one, x, y, x + width, y + height,
                                       0, 0, 1, 1, color or 0xFFFFFFFF)
        return true
    end

    local u0, v0, u1, v1 = export.uv(name)
    if not u0 then return false end
    local image = imageSet()
    if not image then return false end
    reaper.ImGui_DrawList_AddImage(drawList, image, x, y, x + width, y + height,
                                   u0, v0, u1, v1, color or 0xFFFFFFFF)
    return true
end

return export
