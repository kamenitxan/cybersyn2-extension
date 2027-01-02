-- The "Statistics" tab in the manager window of Cybersyn 2.
--
-- Cybersyn 2 has no API for adding tabs, so the tab is added to its window from
-- outside. Whenever Cybersyn redraws its tabs (for example on every tab switch),
-- it deletes children it does not know. `on_object_destroyed` tells us about
-- that and the tab is added again. When Cybersyn deletes a child, it also takes
-- all tabs out and puts them back, which makes the game forget the selected tab.
-- So the selection has to be restored too, whichever tab it was.

local tracker = require("scripts.tracker")
local unmatched = require("scripts.unmatched")

local gui = {}

gui.REFRESH_INTERVAL = 120

local MANAGER_NAME = "Cybersyn2Manager"
local INVENTORY_TAB = 1
local MAX_ROWS = 50
local WIDTH_RANK = 32
local WIDTH_MAP = 48
local WIDTH_STATION = 240
local WIDTH_COUNT = 72
local WIDTH_SHARE = 100
local ITEM_COLUMNS = 10
local WIDTH_ITEMS = ITEM_COLUMNS * 40

---@class PlayerGui
---@field pane LuaGuiElement Tabbed pane of the manager window
---@field tab LuaGuiElement
---@field content LuaGuiElement
---@field period_dropdown LuaGuiElement
---@field summary LuaGuiElement
---@field rows LuaGuiElement
---@field selected boolean Whether our tab is the selected one.
---@field index integer? Index of the selected tab, ours or not.

function gui.init()
	---@type table<integer, PlayerGui> Open manager windows by player index
	storage.gui = storage.gui or {}
	---@type table<integer, integer> Player index -> index into `tracker.PERIODS`
	storage.periods = storage.periods or {}
	---@type table<integer, integer> Registration number of our tab -> player index
	storage.tab_registrations = storage.tab_registrations or {}
end

---@param element LuaGuiElement
---@return LuaGuiElement?
local function find_tabbed_pane(element)
	if element.type == "tabbed-pane" then return element end
	for _, child in pairs(element.children) do
		local pane = find_tabbed_pane(child)
		if pane then return pane end
	end
end

local function add_header(parent, caption, width)
	parent.add({
		type = "label",
		style = "subheader_caption_label",
		caption = caption,
	}).style.width =
		width
end

local function add_row(rows)
	local row = rows.add({ type = "frame", style = "relm_table_row_frame" })
	row.add({ type = "label", name = "rank" }).style.width = WIDTH_RANK
	local map = row.add({
		type = "button",
		name = "map",
		style = "locomotive_minimap_button",
		tooltip = { "cybersyn2-extension.show-on-map" },
	})
	map.style.size = WIDTH_MAP
	local minimap = map.add({
		type = "minimap",
		name = "minimap",
		ignored_by_interaction = true,
	})
	minimap.style.size = WIDTH_MAP
	row.add({ type = "label", name = "station" }).style.width = WIDTH_STATION
	row.add({ type = "label", name = "count", style = "bold_label" }).style.width =
		WIDTH_COUNT
	row.add({ type = "progressbar", name = "share" }).style.width = WIDTH_SHARE
	row.add({
		type = "table",
		name = "item_slots",
		style = "slot_table",
		column_count = ITEM_COLUMNS,
	}).style.width =
		WIDTH_ITEMS
	return row
end

---Show the items of one station, the most often delivered first.
---@param slots LuaGuiElement
---@param items ItemCounts
local function refresh_items(slots, items)
	local sorted = {}
	for key, item in pairs(items) do
		local name, quality = key:match("^([^|]+)|?(.*)$")
		local type = prototypes.item[name] and "item"
			or prototypes.fluid[name] and "fluid"
		-- Items of mods that have been removed are left out.
		if type then
			sorted[#sorted + 1] = {
				key = key,
				type = type,
				name = name,
				quality = prototypes.quality[quality],
				times = item.times,
				amount = item.amount,
			}
		end
	end
	table.sort(sorted, function(a, b)
		if a.times ~= b.times then return a.times > b.times end
		return a.key < b.key
	end)

	local buttons = slots.children
	for i, item in ipairs(sorted) do
		local button = buttons[i]
			or slots.add({ type = "sprite-button", style = "relm_slot_default" })
		button.sprite = item.type .. "/" .. item.name
		button.quality = item.quality
		button.number = item.times
		button.tooltip = {
			"cybersyn2-extension.item-tooltip",
			prototypes[item.type][item.name].localised_name,
			item.quality and { "", " (", item.quality.localised_name, ")" } or "",
			item.times,
			math.floor(item.amount + 0.5),
		}
	end
	for i = #buttons, #sorted + 1, -1 do
		buttons[i].destroy()
	end
end

---@param player_index integer
local function refresh(player_index)
	local state = storage.gui[player_index]
	local period = storage.periods[player_index] or 1
	local ranking, total = tracker.get_ranking(period)
	local items = tracker.get_items(period)

	state.summary.caption = {
		"cybersyn2-extension.summary",
		total,
		#ranking,
		tracker.count_active(),
	}

	local rows = state.rows
	local n_rows = math.min(#ranking, MAX_ROWS)
	for i = 1, n_rows do
		local station = ranking[i]
		local row = rows.children[i] or add_row(rows)
		row.rank.caption = tostring(i)
		row.station.caption = station.entity and station.name
			or { "cybersyn2-extension.removed-station", station.name }
		row.count.caption = tostring(station.count)
		row.share.value = station.count / total
		row.share.tooltip = {
			"cybersyn2-extension.share-tooltip",
			string.format("%.1f", 100 * station.count / total),
		}
		refresh_items(row.item_slots, items[station.unit_number] or {})
		row.map.enabled = station.entity ~= nil
		row.map.tags = { cybersyn2_extension_station = station.unit_number }
		row.map.minimap.visible = station.entity ~= nil
		if station.entity then row.map.minimap.entity = station.entity end
	end
	for i = #rows.children, n_rows + 1, -1 do
		rows.children[i].destroy()
	end
end

---Make sure that the manager window of the player, if open, has our tab.
---@param player LuaPlayer
local function attach(player)
	local window = player.gui.screen[MANAGER_NAME]
	local pane = window and find_tabbed_pane(window)
	if not pane then
		storage.gui[player.index] = nil
		return
	end

	local old = storage.gui[player.index]
	local selected = false
	local index
	if old and old.pane == pane then
		if old.tab.valid and old.content.valid then return end
		selected = old.selected
		index = old.index
		if old.tab.valid then old.tab.destroy() end
		if old.content.valid then old.content.destroy() end
	end

	local tab = pane.add({
		type = "tab",
		caption = { "cybersyn2-extension.statistics" },
	})
	local content = pane.add({
		type = "frame",
		style = "deep_frame_in_shallow_frame",
		direction = "vertical",
	})
	content.style.horizontally_stretchable = true
	content.style.vertically_stretchable = true
	index = index or pane.selected_tab_index or 1
	pane.add_tab(tab, content)
	storage.tab_registrations[script.register_on_object_destroyed(tab)] =
		player.index

	local toolbar = content.add({
		type = "frame",
		style = "inside_shallow_frame_with_padding",
	})
	toolbar.style.horizontally_stretchable = true
	local flow = toolbar.add({ type = "flow" })
	flow.style.vertical_align = "center"
	flow.style.horizontal_spacing = 12
	flow.add({
		type = "label",
		style = "bold_label",
		caption = { "cybersyn2-extension.period" },
	})
	local period_dropdown = flow.add({
		type = "drop-down",
		items = {
			{ "cybersyn2-extension.period-hour" },
			{ "cybersyn2-extension.period-ten-hours" },
			{ "cybersyn2-extension.period-all" },
		},
		selected_index = storage.periods[player.index] or 1,
	})
	local summary = flow.add({ type = "label" })

	local header = content.add({ type = "frame", style = "subheader_frame" })
	header.style.horizontally_stretchable = true
	add_header(header, "#", WIDTH_RANK)
	add_header(header, "", WIDTH_MAP)
	add_header(header, { "cybersyn2-extension.column-station" }, WIDTH_STATION)
	add_header(header, { "cybersyn2-extension.column-deliveries" }, WIDTH_COUNT)
	add_header(header, { "cybersyn2-extension.column-share" }, WIDTH_SHARE)
	add_header(header, { "cybersyn2-extension.column-items" }, WIDTH_ITEMS)

	local rows = content.add({
		type = "scroll-pane",
		style = "relm_table_scroll_pane",
		vertical_scroll_policy = "always",
		horizontal_scroll_policy = "never",
	})

	storage.gui[player.index] = {
		pane = pane,
		tab = tab,
		content = content,
		period_dropdown = period_dropdown,
		summary = summary,
		rows = rows,
		selected = selected,
		index = index,
	}
	-- The index itself is not forgotten, only the window shows another tab.
	-- Setting the same value again would do nothing.
	pane.selected_tab_index = nil
	pane.selected_tab_index = index
	if selected then refresh(player.index) end
end

---@param state PlayerGui?
---@return LuaGuiElement? content Content of the Inventory tab if it is selected.
local function get_inventory_content(state)
	if state and state.index == INVENTORY_TAB and state.pane.valid then
		local tab = state.pane.tabs[INVENTORY_TAB]
		return tab and tab.content
	end
end

---Rebuild open tabs, which may have been created by another version of the mod.
function gui.rebuild()
	for player_index, state in pairs(storage.gui) do
		if state.tab.valid then state.tab.destroy() end
		local player = game.get_player(player_index)
		if player then attach(player) end
	end
end

---@param event EventData.on_gui_opened
function gui.on_opened(event)
	local element = event.element
	if element and element.valid and element.name == MANAGER_NAME then
		attach(game.get_player(event.player_index) --[[@as LuaPlayer]])
		local content = get_inventory_content(storage.gui[event.player_index])
		if content then
			unmatched.update()
			unmatched.apply(content, event.player_index)
		end
	end
end

---@param event EventData.on_object_destroyed
function gui.on_object_destroyed(event)
	if event.type == defines.target_type.render_object then
		-- Cybersyn redraws its windows when a dummy render object is destroyed.
		-- It gets this event before us, so its windows are up to date now.
		for player_index, state in pairs(storage.gui) do
			local content = get_inventory_content(state)
			if content then unmatched.apply(content, player_index) end
		end
		return
	end
	local player_index = storage.tab_registrations[event.registration_number]
	if not player_index then return end
	storage.tab_registrations[event.registration_number] = nil
	local player = game.get_player(player_index)
	if player then attach(player) end
end

---@param event EventData.on_gui_selected_tab_changed
function gui.on_selected_tab_changed(event)
	local state = storage.gui[event.player_index]
	if not state or event.element ~= state.pane then return end
	state.index = state.pane.selected_tab_index
	local selected = state.pane.tabs[state.index]
	state.selected = selected ~= nil and selected.tab == state.tab
	if state.selected then
		refresh(event.player_index)
	elseif state.index == INVENTORY_TAB then
		-- Applied once Cybersyn has drawn the tab.
		unmatched.update()
	end
end

---@param event EventData.on_gui_selection_state_changed
function gui.on_selection_state_changed(event)
	local state = storage.gui[event.player_index]
	if not state or event.element ~= state.period_dropdown then return end
	storage.periods[event.player_index] = event.element.selected_index
	refresh(event.player_index)
end

---@param event EventData.on_gui_click
function gui.on_click(event)
	local unit_number = event.element.tags.cybersyn2_extension_station
	if not unit_number then return end
	local entity = tracker.get_station_entity(unit_number --[[@as integer]])
	if entity then
		game.get_player(event.player_index).centered_on = entity
	end
end

function gui.on_refresh()
	local updated = false
	for _, player in pairs(game.connected_players) do
		-- Also covers windows opened before this mod was added to the save.
		attach(player)
		local state = storage.gui[player.index]
		if state and state.selected then refresh(player.index) end
		local content = get_inventory_content(state)
		if content then
			if not updated then
				unmatched.update()
				updated = true
			end
			unmatched.apply(content, player.index)
		end
	end
end

---@param event EventData.on_player_removed
function gui.on_player_removed(event)
	storage.gui[event.player_index] = nil
	storage.periods[event.player_index] = nil
end

return gui
