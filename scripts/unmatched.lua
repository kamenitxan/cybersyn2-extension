-- Cleans up the "Unmatched" column of the Inventory tab in the manager window.
--
-- For every request without a provider, Cybersyn 2 lists all items the station is
-- short of, even those that are in stock. For example, an item that is only a bit
-- below its requested amount is listed, although it is merely waiting until a
-- whole delivery is needed. This hides items whose stock covers the shortage.
-- Each player can also choose to hide requests of the reservation type "Dump".

local unmatched = {}

local STATUS_NO_PROVIDER = 2
local HIDE_DUMP_SETTING = "cybersyn2-extension-hide-dump-requests"

---@class UnmatchedOrder
---@field topology integer
---@field networks table<string, integer>
---@field is_dump boolean Is it a request of the reservation type "Dump"
---@field items table<string, boolean> Is the shortage covered, by signal key

function unmatched.init()
	---@type UnmatchedOrder[]
	storage.unmatched_orders = storage.unmatched_orders or {}
	---@type table<integer, string> Names of topologies that have one
	storage.topology_names = storage.topology_names or {}
end

local function query(input)
	return remote.call("cybersyn2", "query", input).data or {}
end

---The same rules as in Cybersyn: "and" needs all networks, "or" any of them.
local function networks_match(requester, provider)
	local provided = provider.networks or {}
	if requester.network_matching_mode == "and" then
		for name, mask in pairs(requester.networks or {}) do
			if bit32.band(mask, provided[name] or 0) ~= bit32.band(mask) then
				return false
			end
		end
		return true
	end
	for name, mask in pairs(requester.networks or {}) do
		if bit32.band(mask, provided[name] or 0) ~= 0 then return true end
	end
	return false
end

local function with_quality(name, quality)
	if not quality or quality == "normal" then return name end
	return name .. "|" .. quality
end

---Signal keys that satisfy a request. More than one if it allows more qualities.
local function get_accepted_keys(order, key)
	if not order.quality_spread or order.requested_fluids[key] then
		return { key }
	end
	local keys = {}
	for quality in pairs(order.quality_spread) do
		keys[#keys + 1] = with_quality(key, quality)
	end
	return keys
end

---Find out which unmatched items are in stock. Copies all inventories of
---Cybersyn, so it should run only while somebody looks at the column.
function unmatched.update()
	local topologies, inventory_ids, producers = {}, {}, {}
	local topology_ids, known_topologies = {}, {}
	for _, stop in pairs(query({ type = "stops", all = true })) do
		producers[stop.id] = stop.is_producer
		local id = stop.inventory_id
		if id and not stop.shared_inventory_master and not topologies[id] then
			local topology = stop.topology_id or stop.default_topology_id or 0
			topologies[id] = topology
			inventory_ids[#inventory_ids + 1] = id
			if not known_topologies[topology] then
				known_topologies[topology] = true
				topology_ids[#topology_ids + 1] = topology
			end
		end
	end
	local names = {}
	for _, topology in pairs(query({ type = "topologies", ids = topology_ids })) do
		names[topology.id] = topology.name
	end
	storage.topology_names = names
	local inventories = query({ type = "inventories", ids = inventory_ids })

	---@type table<string, {order: table, topology: integer, amount: number}[]>
	local providers = {}
	for _, inventory in pairs(inventories) do
		local stock, outflow = inventory.inventory or {}, inventory.outflow or {}
		for _, order in pairs(inventory.orders or {}) do
			for key, limit in pairs(producers[order.node_id] and order.provides or {}) do
				-- Cybersyn subtracts loads on the way from the limit too.
				local amount = math.min(stock[key] or 0, limit) - (outflow[key] or 0)
				if amount > 0 then
					providers[key] = providers[key] or {}
					table.insert(providers[key], {
						order = order,
						topology = topologies[inventory.id],
						amount = amount,
					})
				end
			end
		end
	end

	local function get_available(order, topology, key)
		local available = 0
		for _, accepted_key in pairs(get_accepted_keys(order, key)) do
			for _, provider in pairs(providers[accepted_key] or {}) do
				if
					provider.topology == topology
					and provider.order.node_id ~= order.node_id
					and networks_match(order, provider.order)
				then
					available = available + provider.amount
				end
			end
		end
		return available
	end

	local result = {}
	for _, inventory in pairs(inventories) do
		local stock, inflow = inventory.inventory or {}, inventory.inflow or {}
		local topology = topologies[inventory.id]
		for _, order in pairs(inventory.orders or {}) do
			if order.status == STATUS_NO_PROVIDER then
				local items = {}
				for _, requests in pairs({ order.requests, order.requested_fluids }) do
					for key, requested in pairs(requests) do
						local shortage = requested
							- (stock[key] or 0)
							- (inflow[key] or 0)
						if shortage > 0 then
							items[key] = get_available(order, topology, key) >= shortage
						end
					end
				end
				if next(items) then
					result[#result + 1] = {
						topology = topology,
						networks = order.networks or {},
						is_dump = order.reservation_type == "dump",
						items = items,
					}
				end
			end
		end
	end
	storage.unmatched_orders = result
end

---@param element LuaGuiElement
---@param element_type string
---@return LuaGuiElement?
local function find_child(element, element_type)
	for _, child in pairs(element.children) do
		if child.type == element_type then return child end
	end
end

---Read the filters above the columns.
---@return integer? topology
---@return string? network
local function get_filters(content)
	local toolbar = content.children[1]
	if not toolbar then return end
	-- Selectors of topology, cargo and network, each with a label
	local selectors = toolbar.children
	local dropdown = selectors[1] and find_child(selectors[1], "drop-down")
	local topology
	if dropdown and dropdown.selected_index > 0 then
		local caption = dropdown.get_item(dropdown.selected_index)
		if type(caption) == "table" then
			topology = tonumber(caption[2])
		else
			for id, name in pairs(storage.topology_names) do
				if name == caption then topology = id end
			end
		end
	end
	local button = selectors[3] and find_child(selectors[3], "choose-elem-button")
	local network = button and button.elem_value
	if type(network) == "table" then network = network.name end
	return topology, network --[[@as string?]]
end

---@param content LuaGuiElement Content of the Inventory tab
---@return LuaGuiElement? slots Table with the buttons of the Unmatched column.
local function find_slots(content)
	for _, columns in pairs(content.children) do
		for _, column in pairs(columns.children) do
			local header, scroll_pane = column.children[1], column.children[2]
			local label = header and header.children[1]
			if label and label.type == "label" and scroll_pane then
				local caption = label.caption
				if
					type(caption) == "table"
					and caption[1] == "cybersyn2-manager.unmatched"
				then
					return scroll_pane.children[1]
				end
			end
		end
	end
end

---Hide items that are in stock and show the others.
---Must run after each redraw, because Cybersyn reuses the buttons.
---@param content LuaGuiElement Content of the Inventory tab
---@param player_index integer
function unmatched.apply(content, player_index)
	local slots = find_slots(content)
	if not slots then return end
	local topology, network = get_filters(content)
	local hide_dump =
		settings.get_player_settings(player_index)[HIDE_DUMP_SETTING].value
	-- An item is hidden only if no listed station lacks it. Dump requests do not
	-- count as lacking anything if the player hides them.
	local hidden = {}
	for _, order in pairs(storage.unmatched_orders) do
		if
			(not topology or order.topology == topology)
			and (not network or order.networks[network])
		then
			for key, covered in pairs(order.items) do
				hidden[key] = (covered or (hide_dump and order.is_dump))
					and hidden[key] ~= false
			end
		end
	end
	for _, button in pairs(slots.children) do
		local signal = button.elem_value --[[@as SignalID?]]
		local quality = signal and signal.quality
		if quality and type(quality) ~= "string" then quality = quality.name end
		local visible = not (signal and hidden[with_quality(signal.name, quality)])
		if button.visible ~= visible then button.visible = visible end
	end
end

return unmatched
