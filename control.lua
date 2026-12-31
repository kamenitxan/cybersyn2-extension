-- Runtime script of Cybersyn 2 Extension.

local gui = require("scripts.gui")
local tracker = require("scripts.tracker")
local unmatched = require("scripts.unmatched")

local function init()
	tracker.init()
	unmatched.init()
	gui.init()
end

script.on_init(init)
script.on_configuration_changed(function()
	init()
	gui.rebuild()
end)

script.on_nth_tick(tracker.POLL_INTERVAL, tracker.poll)
script.on_nth_tick(gui.REFRESH_INTERVAL, gui.on_refresh)

script.on_event(defines.events.on_gui_opened, gui.on_opened)
script.on_event(defines.events.on_gui_click, gui.on_click)
script.on_event(
	defines.events.on_gui_selection_state_changed,
	gui.on_selection_state_changed
)
script.on_event(
	defines.events.on_gui_selected_tab_changed,
	gui.on_selected_tab_changed
)
script.on_event(defines.events.on_object_destroyed, gui.on_object_destroyed)
script.on_event(defines.events.on_player_removed, gui.on_player_removed)
