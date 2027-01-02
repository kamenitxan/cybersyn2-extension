
-- Appended by run.ps1 to a temporary copy of this mod.
remote.add_interface("extension-hooks", {
	call_gui = function(name, event) gui[name](event) end,
	state = function(player_index)
		local state = storage.gui[player_index]
		if not state or not state.tab.valid or not state.content.valid then
			return nil
		end
		local rows = {}
		for i, row in pairs(state.rows.children) do
			local items = {}
			for j, button in pairs(row.item_slots.children) do
				items[j] = button.sprite
					.. (button.quality and "|" .. button.quality.name or "")
					.. "="
					.. button.number
					.. "/"
					.. button.tooltip[5]
			end
			rows[i] = {
				station = row.station.caption,
				count = row.count.caption,
				map = row.map,
				items = table.concat(items, " "),
			}
		end
		return {
			pane = state.pane,
			selected = state.selected,
			dropdown = state.period_dropdown,
			rows = rows,
		}
	end,
	tracker = function() return storage.tracker end,
	set_hide_dump = function(player_index, value)
		settings.get_player_settings(player_index)["cybersyn2-extension-hide-dump-requests"] =
			{ value = value }
	end,
	-- Pretend that items were counted before the oldest remembered delivery.
	set_item_times = function(unit_number, key, times)
		storage.tracker.item_totals[unit_number][key].times = times
		storage.tracker.items_backfilled = nil
	end,
	-- With graphics, the game forgets the selected tab when Cybersyn rebuilds
	-- its tabs. Headless Factorio does not, so do it here.
	lose_tab = function(player_index)
		local state = storage.gui[player_index]
		state.tab.destroy()
		state.pane.selected_tab_index = nil
	end,
	-- Pretend that the save comes from 0.2.0, which did not count items.
	upgrade_from_0_2_0 = function()
		storage.tracker.item_buckets = nil
		storage.tracker.item_totals = nil
		storage.tracker.items_backfilled = nil
		for _, state in pairs(storage.gui) do
			for _, row in pairs(state.rows.children) do
				row.item_slots.destroy()
			end
		end
		init()
		gui.rebuild()
	end,
})
