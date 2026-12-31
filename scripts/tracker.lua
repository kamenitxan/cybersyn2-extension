-- Counts the completed deliveries of every station.
--
-- Cybersyn 2 raises no public event when a delivery ends, so its deliveries are
-- polled through the `query` function of its remote interface. This relies on:
--   * delivery ids being handed out sequentially,
--   * finished deliveries staying queryable for 15 minutes.

local tracker = {}

tracker.POLL_INTERVAL = 61

local BUCKET_TICKS = 5 * 60 * 60 -- 5 minutes
local MAX_BUCKETS = 120 -- 10 hours
-- How many ids to ask for at once when looking for new deliveries.
local PROBE_SIZE = 20
-- Number of unknown ids in a row after which older deliveries are not searched.
-- Slow deliveries are remembered longer than others, which leaves gaps.
local MAX_GAP = 200
-- Minimum delay between two syncs. A sync copies all stops, so it is expensive.
local SYNC_INTERVAL = 60 * 60

---Selectable periods: number of buckets, or `false` for the whole history.
tracker.PERIODS = { 12, MAX_BUCKETS, false }

---@class TrackerStation
---@field entity LuaEntity
---@field name string Last known name, used once the entity is gone.

---@class ItemCount
---@field times integer Number of deliveries that brought the item.
---@field amount number Total delivered amount.

---Keys are Cybersyn signal keys: `name` or `name|quality`.
---@alias ItemCounts table<string, ItemCount>

---@class TrackerState
---@field since_tick uint Tick when the counting started.
---@field last_id integer? Highest delivery id seen so far.
---@field last_created_tick integer Creation tick of the newest delivery seen.
---@field last_sync_tick integer?
---@field active table<integer, true> Ids of unfinished deliveries.
---@field buckets table<integer, table<integer, integer>> Bucket index -> stop unit number -> deliveries.
---@field totals table<integer, integer> Stop unit number -> deliveries.
---@field item_buckets table<integer, table<integer, ItemCounts>> Bucket index -> stop unit number -> items.
---@field item_totals table<integer, ItemCounts> Stop unit number -> items.
---@field stations table<integer, TrackerStation> By stop unit number.
---@field items_backfilled true? Whether `backfill_items` has already run.

function tracker.init()
	---@type TrackerState
	storage.tracker = storage.tracker or {
		since_tick = game.tick,
		last_id = nil,
		last_created_tick = -1,
		last_sync_tick = nil,
		active = {},
		buckets = {},
		totals = {},
		stations = {},
	}
	-- Added in 0.3.0
	storage.tracker.item_buckets = storage.tracker.item_buckets or {}
	storage.tracker.item_totals = storage.tracker.item_totals or {}
end

---@param by_station table<integer, ItemCounts>
---@param unit_number integer
---@param key string
---@param times integer
---@param amount number
local function add_item(by_station, unit_number, key, times, amount)
	local items = by_station[unit_number]
	if not items then
		items = {}
		by_station[unit_number] = items
	end
	local item = items[key]
	if not item then
		item = { times = 0, amount = 0 }
		items[key] = item
	end
	item.times = item.times + times
	item.amount = item.amount + amount
end

local function query(input)
	return remote.call("cybersyn2", "query", input).data or {}
end

local function query_deliveries(first_id, last_id)
	local ids = {}
	for id = first_id, last_id do
		ids[#ids + 1] = id
	end
	return query({ type = "deliveries", ids = ids })
end

---All deliveries that Cybersyn still remembers, up to the given id.
---@param last_id integer
---@return table[] deliveries
local function query_remembered(last_id)
	local result = {}
	local gap = 0
	while last_id > 0 and gap < MAX_GAP do
		local first_id = math.max(1, last_id - PROBE_SIZE + 1)
		local deliveries = query_deliveries(first_id, last_id)
		gap = #deliveries == 0 and gap + PROBE_SIZE or 0
		for _, delivery in pairs(deliveries) do
			result[#result + 1] = delivery
		end
		last_id = first_id - 1
	end
	return result
end

---@param deliveries table[] Cybersyn deliveries
---@return table<integer, LuaEntity> entities Receiving train stops by Cybersyn's stop id.
local function get_receivers(deliveries)
	local stop_ids, seen = {}, {}
	for _, delivery in pairs(deliveries) do
		local id = delivery.to_id
		if id and not seen[id] then
			seen[id] = true
			stop_ids[#stop_ids + 1] = id
		end
	end
	local entities = {}
	for _, stop in pairs(query({ type = "stops", ids = stop_ids })) do
		if stop.entity and stop.entity.valid then
			entities[stop.id] = stop.entity
		end
	end
	return entities
end

---@param totals table<integer, ItemCounts>
---@param buckets table<integer, table<integer, ItemCounts>>
---@param unit_number integer
---@param delivery table Cybersyn delivery
local function count_items(totals, buckets, unit_number, delivery)
	local index = math.floor(delivery.state_tick / BUCKET_TICKS)
	local bucket = buckets[index]
	if not bucket then
		bucket = {}
		buckets[index] = bucket
	end
	-- `loaded` is what the train really carried, `manifest` is the plan.
	for key, amount in pairs(delivery.loaded or delivery.manifest or {}) do
		add_item(totals, unit_number, key, 1, amount)
		add_item(bucket, unit_number, key, 1, amount)
	end
end

---Versions before 0.3.0 did not count items. Add the items of those deliveries
---that Cybersyn still remembers.
---@param state TrackerState
local function backfill_items(state)
	local completed = {}
	for _, delivery in pairs(query_remembered(state.last_id)) do
		if delivery.state == "completed" then
			completed[#completed + 1] = delivery
		end
	end
	local entities = get_receivers(completed)
	local totals, buckets = {}, {}
	for _, delivery in pairs(completed) do
		local entity = entities[delivery.to_id]
		if entity then
			count_items(totals, buckets, entity.unit_number, delivery)
		end
	end

	for unit_number, items in pairs(totals) do
		-- Some of these deliveries may be counted already. If everything counted
		-- so far is among them, the new numbers are complete and replace the old
		-- ones. Otherwise the counting began before the oldest of them, so
		-- nothing is missing.
		local complete = true
		for key, item in pairs(state.item_totals[unit_number] or {}) do
			if not items[key] or items[key].times < item.times then
				complete = false
				break
			end
		end
		if complete then
			state.item_totals[unit_number] = items
			for _, bucket in pairs(state.item_buckets) do
				bucket[unit_number] = nil
			end
			for index, bucket in pairs(buckets) do
				state.item_buckets[index] = state.item_buckets[index] or {}
				state.item_buckets[index][unit_number] = bucket[unit_number]
			end
		end
	end
end

---Count finished deliveries for the stations that received them.
---@param state TrackerState
---@param completed table[] Cybersyn deliveries
local function count_completed(state, completed)
	if #completed == 0 then return end

	local entities = get_receivers(completed)
	for _, delivery in pairs(completed) do
		local entity = entities[delivery.to_id]
		if entity then
			local unit_number = entity.unit_number
			state.stations[unit_number] = state.stations[unit_number]
				or { entity = entity, name = entity.backer_name }
			state.totals[unit_number] = (state.totals[unit_number] or 0) + 1

			local index = math.floor(delivery.state_tick / BUCKET_TICKS)
			local bucket = state.buckets[index]
			if not bucket then
				bucket = {}
				state.buckets[index] = bucket
			end
			bucket[unit_number] = (bucket[unit_number] or 0) + 1

			count_items(
				state.item_totals,
				state.item_buckets,
				unit_number,
				delivery
			)
		end
	end

	local oldest = math.floor(game.tick / BUCKET_TICKS) - MAX_BUCKETS + 1
	for index in pairs(state.buckets) do
		if index < oldest then
			state.buckets[index] = nil
			state.item_buckets[index] = nil
		end
	end
end

---@param state TrackerState
---@param delivery table Cybersyn delivery
---@param completed table[] Successfully finished deliveries are appended here.
local function track(state, delivery, completed)
	state.last_id = math.max(state.last_id or 0, delivery.id)
	state.last_created_tick =
		math.max(state.last_created_tick, delivery.created_tick)
	if delivery.state == "completed" then
		state.active[delivery.id] = nil
		completed[#completed + 1] = delivery
	elseif delivery.state == "failed" then
		state.active[delivery.id] = nil
	else
		state.active[delivery.id] = true
	end
end

---Find out where Cybersyn's delivery ids currently are. Needed at the start, and
---after a Cybersyn shutdown and restart, which numbers deliveries from 1 again.
---@param state TrackerState
---@param completed table[]
local function sync(state, completed)
	state.last_sync_tick = game.tick

	local ids, seen = {}, {}
	for _, stop in pairs(query({ type = "stops", all = true })) do
		for id in pairs(stop.deliveries or {}) do
			if not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
			end
		end
	end

	-- Unknown deliveries that are newer than everything seen so far, yet have
	-- an old id, mean that the numbering has restarted.
	local known_tick = state.last_created_tick
	local newest_id
	local active = {}
	for _, delivery in pairs(query({ type = "deliveries", ids = ids })) do
		if delivery.state ~= "completed" and delivery.state ~= "failed" then
			active[delivery.id] = true
		end
		if
			delivery.created_tick > known_tick
			and (not state.last_id or delivery.id <= state.last_id)
		then
			newest_id = math.max(newest_id or 0, delivery.id)
		end
	end
	if not newest_id then return end

	state.last_id = nil
	-- Long-running deliveries can be too old for the search below to reach them.
	state.active = active
	for _, delivery in pairs(query_remembered(newest_id)) do
		if delivery.created_tick > known_tick then
			track(state, delivery, completed)
		end
	end
end

function tracker.poll()
	---@type TrackerState
	local state = storage.tracker
	local completed = {}
	local found_new = false
	local lost = false

	if state.last_id then
		-- Deliveries in progress
		local ids = {}
		for id in pairs(state.active) do
			ids[#ids + 1] = id
		end
		if #ids > 0 then
			local missing = state.active
			state.active = {}
			for _, delivery in pairs(query({ type = "deliveries", ids = ids })) do
				missing[delivery.id] = nil
				track(state, delivery, completed)
			end
			lost = next(missing) ~= nil
		end

		-- New deliveries
		local deliveries
		repeat
			local first = state.last_id + 1
			deliveries = query_deliveries(first, first + PROBE_SIZE - 1)
			for _, delivery in pairs(deliveries) do
				found_new = true
				track(state, delivery, completed)
			end
		until #deliveries < PROBE_SIZE
	end

	local last_sync = state.last_sync_tick
	if
		lost
		or not last_sync
		or (not found_new and game.tick - last_sync >= SYNC_INTERVAL)
	then
		sync(state, completed)
	end

	count_completed(state, completed)

	if state.last_id and not state.items_backfilled then
		state.items_backfilled = true
		backfill_items(state)
	end
end

---@class RankedStation
---@field unit_number integer
---@field name string
---@field entity LuaEntity? `nil` if the station no longer exists.
---@field count integer

---Stations by number of received deliveries, busiest first.
---@param period integer Index into `tracker.PERIODS`
---@return RankedStation[] ranking
---@return integer total Deliveries of all stations together.
function tracker.get_ranking(period)
	---@type TrackerState
	local state = storage.tracker
	local n_buckets = tracker.PERIODS[period]
	local counts = state.totals
	if n_buckets then
		counts = {}
		local newest = math.floor(game.tick / BUCKET_TICKS)
		for index = newest - n_buckets + 1, newest do
			for unit_number, count in pairs(state.buckets[index] or {}) do
				counts[unit_number] = (counts[unit_number] or 0) + count
			end
		end
	end

	local ranking, total = {}, 0
	for unit_number, count in pairs(counts) do
		local station = state.stations[unit_number]
		local entity = station.entity
		if entity.valid then
			station.name = entity.backer_name
		else
			entity = nil
		end
		total = total + count
		ranking[#ranking + 1] = {
			unit_number = unit_number,
			name = station.name,
			entity = entity,
			count = count,
		}
	end
	table.sort(ranking, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.unit_number < b.unit_number
	end)
	return ranking, total
end

---Items delivered to each station.
---@param period integer Index into `tracker.PERIODS`
---@return table<integer, ItemCounts> items By stop unit number.
function tracker.get_items(period)
	---@type TrackerState
	local state = storage.tracker
	local n_buckets = tracker.PERIODS[period]
	if not n_buckets then return state.item_totals end
	local result = {}
	local newest = math.floor(game.tick / BUCKET_TICKS)
	for index = newest - n_buckets + 1, newest do
		for unit_number, items in pairs(state.item_buckets[index] or {}) do
			for key, item in pairs(items) do
				add_item(result, unit_number, key, item.times, item.amount)
			end
		end
	end
	return result
end

---@return integer n Number of deliveries in progress.
function tracker.count_active() return table_size(storage.tracker.active) end

---@param unit_number integer
---@return LuaEntity?
function tracker.get_station_entity(unit_number)
	local station = storage.tracker.stations[unit_number]
	if station and station.entity.valid then return station.entity end
end

return tracker
