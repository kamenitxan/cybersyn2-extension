-- Appended by run.ps1 to a temporary copy of Cybersyn 2.
do
	local events = require("lib.core.event")
	remote.add_interface("cs2-hooks", {
		open_manager = function(player_index) cs2.open_manager(player_index) end,
		raise = function(name, data) events.raise(name, data) end,
		add_stop = function(entity) return cs2.TrainStop.new(entity).id end,
		add_delivery = function(from_id, to_id, manifest, loaded)
			local delivery = cs2.Delivery.new("train")
			delivery.from_id, delivery.to_id = from_id, to_id
			delivery.manifest, delivery.loaded = manifest or {}, loaded
			delivery.state = "wait_from"
			storage.nodes[from_id].deliveries[delivery.id] = true
			storage.nodes[to_id].deliveries[delivery.id] = true
			return delivery.id
		end,
		finish_delivery = function(id, state)
			local delivery = storage.deliveries[id]
			storage.nodes[delivery.from_id].deliveries[id] = nil
			storage.nodes[delivery.to_id].deliveries[id] = nil
			delivery.state = state
			delivery.state_tick = game.tick
		end,
		-- Give a stop an inventory and one order, and redraw the Inventory tab.
		set_order = function(stop_id, stock, fields)
			local stop = storage.nodes[stop_id]
			local inventory = stop:get_inventory()
			local order = cs2.Order:new(inventory, stop_id, "primary", 0, "red")
			for key, value in pairs(fields) do
				order[key] = value
			end
			stop.is_producer = next(order.provides) ~= nil
			inventory.inventory = stock
			inventory.orders = { order }
			events.raise("cs2.node_inventory_rebuilt", stop, inventory)
		end,
		restart = function()
			cs2.shutdown(true)
			cs2.restart()
		end,
	})
end
