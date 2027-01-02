-- Automated test of the mod. Started by tests/run.ps1.
-- Any failed check raises an error, which makes Factorio exit with code 1.

local PLAYER = 1
local OUR_TAB = 6

local stops, deliveries = {}, {}

local function cs2(...) return remote.call("cs2-hooks", ...) end
local function ext(...) return remote.call("extension-hooks", ...) end

local function check(what, actual, expected)
	if actual ~= expected then
		error(
			what
				.. ": expected "
				.. serpent.line(expected)
				.. ", got "
				.. serpent.line(actual)
		)
	end
	log("PASS " .. what)
end

local function tab_state()
	local state = ext("state", PLAYER)
	if not state then error("the Statistics tab is missing") end
	return state
end

-- Scripts cannot raise GUI events, so notify both mods like a click would.
local function select_tab(index)
	local pane = tab_state().pane
	pane.selected_tab_index = index
	local event = {
		element = pane,
		player_index = PLAYER,
		name = defines.events.on_gui_selected_tab_changed,
		tick = game.tick,
	}
	cs2("raise", event.name, event)
	ext("call_gui", "on_selected_tab_changed", event)
end

local function check_visible_content(name)
	local pane = tab_state().pane
	local tab = pane.tabs[pane.selected_tab_index]
	check(name .. " tab has content", #tab.content.children > 0, true)
end

---Buttons of the Unmatched column
---@param only_visible boolean
local function unmatched_items(only_visible)
	local function find(element)
		for _, child in pairs(element.children) do
			local header = child.children[1]
			local label = header and header.children[1]
			local caption = label and label.type == "label" and label.caption
			if type(caption) == "table" and caption[1] == "cybersyn2-manager.unmatched" then
				return child.children[2].children[1]
			end
			local found = find(child)
			if found then return found end
		end
	end
	local names = {}
	for _, button in pairs(find(tab_state().pane.tabs[1].content).children) do
		if button.visible or not only_visible then
			names[#names + 1] = button.elem_value.name
		end
	end
	table.sort(names)
	return table.concat(names, " ")
end

local function set_order(stop, stock, order)
	order.networks = order.networks or { ["signal-A"] = 1 }
	cs2("set_order", stops[stop].id, stock, order)
end

local NO_PROVIDER = 2

local steps = {
	-- The first sync finds no deliveries, the next one comes a minute later.
	{ 5, function()
		local surface = game.surfaces[1]
		surface.request_to_generate_chunks({ 0, 0 }, 3)
		surface.force_generate_chunk_requests()
		for _, entity in pairs(surface.find_entities({ { -40, -40 }, { 40, 40 } })) do
			if entity.type ~= "character" then entity.destroy() end
		end
		local tiles = {}
		for x = -40, 40 do
			for y = -40, 40 do
				tiles[#tiles + 1] = { name = "grass-1", position = { x, y } }
			end
		end
		surface.set_tiles(tiles)
		for i = 1, 3 do
			local entity = surface.create_entity({
				name = "train-stop",
				position = { i * 8 - 20, 0 },
				force = "player",
			})
			entity.backer_name = "Stop " .. i
			stops[i] = { entity = entity, id = cs2("add_stop", entity) }
		end
		-- 20 deliveries to stop 2, 10 to stop 3
		for i = 1, 30 do
			local manifest, loaded = { ["iron-plate"] = 100 }, nil
			if i % 3 == 0 then manifest = { ["copper-plate"] = 50 } end
			if i == 2 then loaded = { ["iron-plate"] = 80, water = 500 } end
			if i == 4 then manifest["iron-gear-wheel|uncommon"] = 5 end
			deliveries[i] = cs2(
				"add_delivery",
				stops[1].id,
				stops[i % 3 == 0 and 3 or 2].id,
				manifest,
				loaded
			)
		end
	end },
	{ 200, function()
		for i = 1, 20 do
			cs2("finish_delivery", deliveries[i], i == 1 and "failed" or "completed")
		end
	end },
	{ 4000, function()
		cs2("open_manager", PLAYER)
		check("tab is added when the window opens", #tab_state().pane.tabs, OUR_TAB)
		select_tab(OUR_TAB)
	end },
	{ 4005, function()
		local state = tab_state()
		check("tab survives a redraw", #state.pane.tabs, OUR_TAB)
		check("tab stays selected", state.pane.selected_tab_index, OUR_TAB)
		check("number of ranked stations", #state.rows, 2)
		check("busiest station", state.rows[1].station, "Stop 2")
		check("failed deliveries are not counted", state.rows[1].count, "13")
		check("second station", state.rows[2].count, "6")
		check(
			"items with quality, fluid and the really loaded amount",
			state.rows[1].items,
			"item/iron-plate=13/1280 item/iron-gear-wheel|uncommon=1/5 fluid/water=1/500"
		)
		check("items of the second station", state.rows[2].items, "item/copper-plate=6/300")
		select_tab(2)
	end },
	{ 4010, function()
		local state = tab_state()
		check("other tab can be selected", state.pane.selected_tab_index, 2)
		check("our tab is not selected", state.selected, false)
		check_visible_content("Nodes")
		ext("lose_tab", PLAYER)
	end },
	{ 4011, function()
		check(
			"selection of another tab is restored",
			tab_state().pane.selected_tab_index,
			2
		)
		select_tab(3)
	end },
	{ 4012, function()
		check_visible_content("Deliveries")
		select_tab(4)
	end },
	{ 4013, function()
		check("Vehicles tab stays selected", tab_state().pane.selected_tab_index, 4)
		check_visible_content("Vehicles")
		select_tab(5)
	end },
	{ 4014, function()
		check_visible_content("Threads")
		select_tab(OUR_TAB)
	end },
	{ 4015, function()
		local dropdown = tab_state().dropdown
		dropdown.selected_index = 3
		ext("call_gui", "on_selection_state_changed", {
			element = dropdown,
			player_index = PLAYER,
		})
		check("whole history", tab_state().rows[1].count, "13")
		check(
			"items of the whole history",
			tab_state().rows[2].items,
			"item/copper-plate=6/300"
		)
		ext("call_gui", "on_click", {
			element = tab_state().rows[1].map,
			player_index = PLAYER,
		})
		check(
			"click shows the station",
			game.players[PLAYER].centered_on,
			stops[2].entity
		)
	end },
	{ 4020, function()
		-- Showing the map closes the window.
		if not game.players[PLAYER].gui.screen["Cybersyn2Manager"] then
			cs2("open_manager", PLAYER)
		end
		select_tab(OUR_TAB)
		stops[2].entity.backer_name = "Renamed"
		stops[3].entity.destroy()
		for i = 21, 30 do
			if i % 3 ~= 0 then
				cs2("finish_delivery", deliveries[i], "completed")
			end
		end
	end },
	{ 4300, function()
		local rows = tab_state().rows
		check("renamed station", rows[1].station, "Renamed")
		check("new deliveries are added", rows[1].count, "19")
		check(
			"removed station",
			rows[2].station[1],
			"cybersyn2-extension.removed-station"
		)
		ext("upgrade_from_0_2_0")
		local state = tab_state()
		check("tab stays selected after an upgrade", state.selected, true)
		check("deliveries survive an upgrade", state.rows[1].count, "19")
		check("no items before the upgrade", state.rows[1].items, "")
	end },
	{ 4445, function()
		check(
			"items are filled in after the upgrade",
			tab_state().rows[1].items,
			"item/iron-plate=19/1880 item/iron-gear-wheel|uncommon=1/5 fluid/water=1/500"
		)
		ext("set_item_times", stops[2].entity.unit_number, "iron-plate", 500)
	end },
	{ 4495, function()
		local items = ext("tracker").item_totals[stops[2].entity.unit_number]
		check("older items are kept", items["iron-plate"].times, 500)
		game.players[PLAYER].gui.screen["Cybersyn2Manager"].destroy()
	end },
	{ 4800, function()
		check("closed window is forgotten", ext("state", PLAYER), nil)
		-- Cybersyn numbers deliveries from 1 again after a restart.
		cs2("restart")
	end },
	{ 4900, function()
		for i = 1, 2 do
			stops[i].id = cs2("add_stop", stops[i].entity)
		end
		for i = 1, 3 do
			local id = cs2("add_delivery", stops[1].id, stops[2].id)
			check("restarted delivery id", id, i)
			if i < 3 then cs2("finish_delivery", id, "completed") end
		end
	end },
	{ 5000, function()
		cs2("open_manager", PLAYER)
		select_tab(1)
		-- Too little stone, no copper or coal. Steel is not needed.
		set_order(1, { ["iron-plate"] = 500, stone = 50 }, {
			provides = { ["iron-plate"] = 500, stone = 50 },
		})
		set_order(2, { ["iron-plate"] = 90, ["steel-plate"] = 500 }, {
			requests = {
				["iron-plate"] = 100,
				["copper-plate"] = 100,
				stone = 100,
				coal = 100,
				["steel-plate"] = 100,
			},
			item_mode = "and",
			status = NO_PROVIDER,
		})
	end },
	{ 5200, function()
		check(
			"Cybersyn lists all items it is short of",
			unmatched_items(false),
			"coal copper-plate iron-plate stone"
		)
		check(
			"only unavailable items are visible",
			unmatched_items(true),
			"coal copper-plate stone"
		)
		-- Same amount as requested, but reserved for another network
		set_order(1, { ["iron-plate"] = 500, coal = 100 }, {
			provides = { ["iron-plate"] = 500, coal = 100 },
			networks = { ["signal-A"] = 2 },
		})
	end },
	{ 5400, function()
		check(
			"stock of another network does not count",
			unmatched_items(true),
			"coal copper-plate iron-plate stone"
		)
		set_order(1, { ["iron-plate"] = 500, coal = 100 }, {
			provides = { ["iron-plate"] = 500, coal = 100 },
		})
	end },
	{ 5600, function()
		check("hidden items follow the stock", unmatched_items(true), "copper-plate stone")
		-- Cybersyn reuses the buttons of hidden items.
		set_order(2, {}, {
			requests = { wood = 10, ["steel-plate"] = 10, ["iron-plate"] = 10 },
			item_mode = "and",
			status = NO_PROVIDER,
		})
	end },
	{ 5800, function()
		check("reused buttons are visible", unmatched_items(true), "steel-plate wood")
		set_order(1, { ["steel-plate|uncommon"] = 50 }, {
			provides = { ["steel-plate|uncommon"] = 50 },
		})
		set_order(2, {}, {
			requests = { ["steel-plate"] = 10 },
			quality_spread = { uncommon = true },
			item_mode = "and",
			status = NO_PROVIDER,
		})
	end },
	{ 6000, function()
		check("other requested qualities count", unmatched_items(true), "")
		set_order(1, {}, {
			requests = { wood = 10, coal = 10 },
			item_mode = "and",
			reservation_type = "dump",
			status = NO_PROVIDER,
		})
		set_order(2, {}, {
			requests = { wood = 10, stone = 10 },
			item_mode = "and",
			reservation_type = "none",
			status = NO_PROVIDER,
		})
	end },
	{ 6200, function()
		check("Cybersyn lists dump requests", unmatched_items(false), "coal stone wood")
		check("dump requests are hidden", unmatched_items(true), "stone wood")
		ext("set_hide_dump", PLAYER, false)
	end },
	{ 6400, function()
		check("dump requests can be shown", unmatched_items(true), "coal stone wood")
		ext("set_hide_dump", PLAYER, true)
	end },
	{ 6600, function()
		check("dump requests can be hidden again", unmatched_items(true), "stone wood")
		game.players[PLAYER].gui.screen["Cybersyn2Manager"].destroy()
	end },
	{ 8500, function()
		local tracker = ext("tracker")
		check(
			"deliveries after a Cybersyn restart",
			tracker.totals[stops[2].entity.unit_number],
			21
		)
		check("deliveries in progress", table_size(tracker.active), 1)
		script.finish_test(true)
	end },
}

local next_step = 1
script.on_event(defines.events.on_tick, function(event)
	local step = steps[next_step]
	if step and event.tick >= step[1] then
		next_step = next_step + 1
		step[2]()
	end
end)
