-- @noindex
-- Staying on the articulation that was chosen.
--
-- A note carrying an articulation moves the script onto it, which is what makes the
-- surfaces follow a recording as it plays. It also means whatever the recording ended on
-- is what the next note played live comes out as: choose Legato, play a phrase that ends
-- on a Staccato, then play the keyboard, and you get the Staccato.
--
-- With this on the two are told apart. The script keeps the articulation that was CHOSEN,
-- and a note arriving with none of its own is played with that -- so the keyboard goes on
-- playing the Legato however the phrase ended. What is PLAYING is kept beside it, which is
-- what the surfaces draw the bars against.
--
-- On by default: it is what an instrument is expected to do, and what it replaces
-- surprised everybody who met it.
local export = {}

-- The switch, kept where the web page can read it: an ExtState is all the page can be
-- told, so every surface and the background server read this one.
export.SECTION = "articulationMapOnDevice"
export.ON_KEY = "stayOnLastSelected"

-- What the script carries for it, by name rather than by number: a map's slider numbers
-- depend on which features it uses, so the reader resolves every one of them by name.
export.SWITCH_SLIDER = "stayOnLastSelected"
export.PLAYING_SLIDER = "playingArticulationLayer"

-- Nothing stored is on. Switching it off writes "0", so a surface nobody has opened still
-- reads as on rather than as off.
function export.storedOn()
    if not (reaper and reaper.GetExtState) then return true end
    return reaper.GetExtState(export.SECTION, export.ON_KEY) ~= "0"
end

function export.storeOn(on)
    if not (reaper and reaper.SetExtState) then return end
    reaper.SetExtState(export.SECTION, export.ON_KEY, on and "1" or "0", true)
end

-- Whether what is playing is marked on the surfaces at all.
--
-- Separate from the switch above because the two are different wants: staying on the
-- articulation you chose is about what the keyboard plays, and this is only about whether
-- the bars are drawn for it. Somebody who wants the first without the second has no way to
-- say so otherwise, and the bars are the part that is in the way.
--
-- An ExtState for the same reason the switch is one: the web surface marks what is playing
-- too, and an ExtState is all that page can be told.
export.INDICATE_KEY = "indicatePlayingArticulation"

function export.indicating()
    if not (reaper and reaper.GetExtState) then return true end
    return reaper.GetExtState(export.SECTION, export.INDICATE_KEY) ~= "0"
end

function export.storeIndicating(on)
    if not (reaper and reaper.SetExtState) then return end
    reaper.SetExtState(export.SECTION, export.INDICATE_KEY, on and "1" or "0", true)
end

-- The mark for what is playing: a bar down each side of the articulation.
--
-- Down the sides and not over it, because what was CHOSEN already has the middle -- it is
-- the highlighted one -- and with this switched on the two are often not the same
-- articulation. Both have to be legible at once or the feature says nothing.
export.BAR = 3

-- Whether this articulation is the one sounding.
--
-- Answers false where the switch is off, so nothing draws the bars when there is nothing
-- to tell apart; false where the bars have been turned off on their own; and false for a
-- live trigger, which is never the articulation a note is played with. artPlaying counts
-- from zero, as the slider it comes from does.
--
-- Both switches are asked here rather than at the two places that draw, so a surface
-- written later cannot forget one of them.
function export.isPlaying(artPlaying, layerNumber, artInLayer, live)
    if live or not export.storedOn() or not export.indicating() then return false end
    if type(artPlaying) ~= "table" then return false end
    return artPlaying[layerNumber] == artInLayer
end

-- Whether what is playing belongs to the arrangement that is on screen.
--
-- The surfaces lay a map out for what was CHOSEN. On a map with dynamic layers, what a
-- recording is playing can be something that would put a different set of layers on screen
-- -- and then the layout being looked at is not the one what is playing belongs to. A bar
-- drawn in it marks the wrong articulation, or a layer that is not on screen to mark.
--
-- Staying on the last one chosen does not reliably hold across such a map either. So
-- nothing is marked where the two arrangements disagree: show the last one only where it
-- works, rather than point at something that is neither true nor reachable.
--
-- Takes the layers as the surfaces hold them, what was chosen per layer, and what is
-- playing per layer -- a layer the script says nothing about is taken to be playing what
-- was chosen, which is what an older map amounts to.
function export.playingFits(layers, chosen, playing, layerInfo)
    if type(playing) ~= "table" or next(playing) == nil then return false end
    if type(layers) ~= "table" or #layers == 0 then return false end
    local dynamic_layers = require("dynamic_layers")
    local asChosen, asPlaying = {}, {}
    for layer in ipairs(layers) do
        local chose = math.floor(tonumber((chosen or {})[layer]) or 0)
        asChosen[layer] = chose
        asPlaying[layer] = math.floor(tonumber(playing[layer]) or chose)
    end
    local forChosen = dynamic_layers.visibleFor(layers, asChosen, layerInfo)
    local forPlaying = dynamic_layers.visibleFor(layers, asPlaying, layerInfo)
    for layer in ipairs(layers) do
        if (forChosen[layer] == false) ~= (forPlaying[layer] == false) then return false end
    end
    return true
end

function export.drawBars(draw_list, x1, y1, x2, y2, colour)
    local w = export.BAR
    reaper.ImGui_DrawList_AddRectFilled(draw_list, x1, y1, x1 + w, y2, colour)
    reaper.ImGui_DrawList_AddRectFilled(draw_list, x2 - w, y1, x2, y2, colour)
end

return export
