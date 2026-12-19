-- @noindex
-- The Instrument X link's setup menu, as an action.
--
-- The menu itself is Functions/instrument_x_setup.lua, so that the List Overview can
-- open the same one from its Options button and from "Link track to Instrument X"
-- without a second copy of it existing.

local scriptPath = debug.getinfo(1, "S").source:match("@(.*[/\\])")
package.path = scriptPath .. "Functions/?.lua;" .. package.path

require("instrument_x_setup").open()
