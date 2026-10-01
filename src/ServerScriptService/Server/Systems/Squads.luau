-- Squads (parties) in the lobby: create, join, quick play, leave, start. Max 4 players.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local Matches = require(Systems.Matches)
local PlayerData = require(Systems.PlayerData)

local Squads = {}

local squads = {} -- [id] = { id, leader, members = { Player }, map, difficulty }
local squadOf = {} -- [player] = squad
local nextId = 0
local dirty = true

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

local function serialize()
	local list = {}
	for _, sq in squads do
		local members = {}
		for _, m in sq.members do
			table.insert(members, { name = m.DisplayName, userId = m.UserId })
		end
		table.insert(list, {
			id = sq.id,
			leaderName = sq.leader.DisplayName,
			leaderId = sq.leader.UserId,
			members = members,
			max = Config.MaxSquadSize,
			starting = sq.starting == true,
			map = sq.map,
			difficulty = sq.difficulty,
		})
	end
	table.sort(list, function(a, b)
		return a.id < b.id
	end)
	return list
end

local function broadcast()
	dirty = false
	Net.get("SquadsUpdate"):FireAllClients(serialize())
end

-- the level that counts for map / difficulty unlocks (rebirthed players keep everything)
local function unlockLevel(player)
	local d = PlayerData.get(player)
	if not d then
		return 1
	end
	return if (d.rebirths or 0) > 0 then 999 else d.level
end

-- the leader's picks must still be unlocked for the (possibly new) leader
local function validateSettings(sq)
	local level = unlockLevel(sq.leader)
	if not Util.mapUnlocked(sq.map, level) then
		sq.map = Config.DefaultMap
	end
	if not Util.difficultyUnlocked(sq.difficulty, level) then
		sq.difficulty = Config.DefaultDifficulty
	end
end

local function removeFromSquad(player)
	local sq = squadOf[player]
	if not sq then
		return
	end
	squadOf[player] = nil
	local idx = table.find(sq.members, player)
	if idx then
		table.remove(sq.members, idx)
	end
	if #sq.members == 0 then
		squads[sq.id] = nil
	elseif sq.leader == player then
		sq.leader = sq.members[1]
		validateSettings(sq)
		toast(sq.leader, "You're the squad leader now! Pick the map + difficulty.", "Yellow")
	end
	dirty = true
end

local function canUseSquads(player)
	if Matches.getMatch(player) then
		return false
	end
	if not PlayerData.get(player) then
		toast(player, "Still loading your data, one sec...", "Yellow")
		return false
	end
	return true
end

local function create(player, mapId, difficulty)
	if not canUseSquads(player) then
		return
	end
	if squadOf[player] then
		return
	end
	nextId += 1
	local sq = {
		id = nextId,
		leader = player,
		members = { player },
		map = if typeof(mapId) == "string" and Config.Maps[mapId] then mapId else Config.DefaultMap,
		difficulty = if typeof(difficulty) == "string" and Config.Difficulties[difficulty] then difficulty else Config.DefaultDifficulty,
	}
	validateSettings(sq)
	squads[sq.id] = sq
	squadOf[player] = sq
	dirty = true
end

local function settings(player, mapId, difficulty)
	local sq = squadOf[player]
	if not sq or sq.leader ~= player or sq.starting then
		return
	end
	local level = unlockLevel(player)
	if typeof(mapId) == "string" and Config.Maps[mapId] then
		if Util.mapUnlocked(mapId, level) then
			sq.map = mapId
		else
			toast(player, `{Config.Maps[mapId].Name} unlocks at level {Config.Maps[mapId].Level}!`, "Red")
		end
	end
	if typeof(difficulty) == "string" and Config.Difficulties[difficulty] then
		if Util.difficultyUnlocked(difficulty, level) then
			sq.difficulty = difficulty
		else
			toast(player, `{Config.Difficulties[difficulty].Name} unlocks at level {Config.Difficulties[difficulty].Level}!`, "Red")
		end
	end
	dirty = true
end

local function join(player, squadId)
	if typeof(squadId) ~= "number" or squadId ~= squadId or squadId % 1 ~= 0 then
		return
	end
	if not canUseSquads(player) then
		return
	end
	local sq = squads[squadId]
	if not sq or sq.starting then
		toast(player, "That squad is gone!", "Red")
		return
	end
	if squadOf[player] == sq then
		return
	end
	if #sq.members >= Config.MaxSquadSize then
		toast(player, "That squad is full!", "Red")
		return
	end
	removeFromSquad(player)
	table.insert(sq.members, player)
	squadOf[player] = sq
	for _, m in sq.members do
		if m ~= player then
			toast(m, `{player.DisplayName} joined the squad!`, "Green")
		end
	end
	dirty = true
end

local function quickPlay(player)
	if not canUseSquads(player) or squadOf[player] then
		return
	end
	local best = nil
	for _, sq in squads do
		if not sq.starting and #sq.members < Config.MaxSquadSize then
			if not best or #sq.members > #best.members then
				best = sq
			end
		end
	end
	if best then
		join(player, best.id)
	else
		create(player)
		toast(player, "No open squads, so you're the leader! Press START or wait for others.", "Cyan")
	end
end

local function start(player)
	local sq = squadOf[player]
	if not sq or sq.leader ~= player or sq.starting then
		return
	end
	if not Matches.hasFreeArena() then
		toast(player, "All arenas are busy! Try again in a few seconds.", "Red")
		return
	end
	sq.starting = true
	dirty = true
	local members = table.clone(sq.members)
	local ok, err = Matches.startMatch(members, { map = sq.map, difficulty = sq.difficulty })
	if ok then
		for _, m in members do
			squadOf[m] = nil
		end
		squads[sq.id] = nil
	else
		sq.starting = false
		toast(player, err or "Couldn't start. Try again!", "Red")
	end
	dirty = true
end

function Squads.init()
	local function bind(name, handler, rate)
		Net.get(name).OnServerEvent:Connect(function(player, ...)
			if Guard.allow(player, name, rate or 2, 4) then
				handler(player, ...)
			end
		end)
	end
	bind("SquadCreate", create)
	bind("SquadJoin", join)
	bind("SquadLeave", removeFromSquad)
	bind("SquadStart", start, 1)
	bind("SquadQuickPlay", quickPlay)
	bind("SquadSettings", settings, 4)
	Net.get("RequestState").OnServerEvent:Connect(function(player)
		if Guard.allow(player, "RequestSquads", 1, 3) then
			Net.get("SquadsUpdate"):FireClient(player, serialize())
		end
	end)
	Players.PlayerRemoving:Connect(removeFromSquad)
end

function Squads.start()
	while true do
		task.wait(0.25)
		if dirty then
			broadcast()
		end
	end
end

return Squads
