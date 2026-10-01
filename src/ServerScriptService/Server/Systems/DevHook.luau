-- STUDIO-ONLY test hook. Does nothing in a live server.
-- From the Studio command bar (Server view) during a playtest:
--   game.ServerStorage.DevHook:Invoke("coins", 5000)   -- give everyone coins
--   game.ServerStorage.DevHook:Invoke("solo")          -- start a match for every player
--   game.ServerStorage.DevHook:Invoke("killall")       -- kill all enemies (skips a wave)
--   game.ServerStorage.DevHook:Invoke("wave", 9)       -- jump to wave 9 (next wave = 10)
--   game.ServerStorage.DevHook:Invoke("spawn", "Sharkini")  -- spawn any enemy id
--   game.ServerStorage.DevHook:Invoke("boss", "Spino")      -- spawn any boss id
--   game.ServerStorage.DevHook:Invoke("xp", 500)            -- give everyone XP
--   game.ServerStorage.DevHook:Invoke("quests")             -- complete today's quests
--   game.ServerStorage.DevHook:Invoke("weapons")           -- unlock every weapon
--   game.ServerStorage.DevHook:Invoke("god")               -- toggle: Baddie can't lose HP
--   game.ServerStorage.DevHook:Invoke("hurt", 300)          -- damage the Baddie
--   game.ServerStorage.DevHook:Invoke("status")
--   game.ServerStorage.DevHook:Invoke("solo", "LavaRave,Hard")  -- start on a map + difficulty
--   game.ServerStorage.DevHook:Invoke("gems", 500)          -- give everyone gems
--   game.ServerStorage.DevHook:Invoke("level", 30)          -- set everyone's level
--   game.ServerStorage.DevHook:Invoke("abilities")          -- unlock every ability
--   game.ServerStorage.DevHook:Invoke("maxweapons")         -- all weapons level 10 (ready to evolve)
--   game.ServerStorage.DevHook:Invoke("elite", "Raptor")    -- spawn an elite
--   game.ServerStorage.DevHook:Invoke("win")                -- jump to the last wave
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Systems = script.Parent
local PlayerData = require(Systems.PlayerData)
local Matches = require(Systems.Matches)
local Progression = require(Systems.Progression)
local Config = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Config"))

local DevHook = {}

local function status()
	local lines = {}
	for id, m in Matches.debugList() do
		local names = {}
		for _, p in m.playerList do
			table.insert(names, p.Name)
		end
		table.insert(
			lines,
			string.format(
				"match %d arena %d state=%s wave=%d cleared=%d enemies=%d toSpawn=%d baddie=%d/%d players=%s",
				id,
				m.arena.index,
				m.state,
				m.wave,
				m.cleared,
				m.enemyCount,
				m.toSpawn or 0,
				math.ceil(m.baddieHp),
				m.baddieMax,
				table.concat(names, ",")
			)
		)
	end
	for _, p in Players:GetPlayers() do
		local d = PlayerData.get(p)
		table.insert(lines, string.format("player %s coins=%s best=%s inMatch=%s", p.Name, d and d.coins or "?", d and d.bestWave or "?", tostring(p:GetAttribute("InMatch"))))
	end
	return table.concat(lines, "\n")
end

function DevHook.init()
	if not RunService:IsStudio() then
		return
	end
	local fn = Instance.new("BindableFunction")
	fn.Name = "DevHook"
	fn.OnInvoke = function(cmd, arg)
		if cmd == "coins" then
			for _, p in Players:GetPlayers() do
				PlayerData.addCoins(p, tonumber(arg) or 1000, false)
			end
		elseif cmd == "solo" then
			local mapId, diff = nil, nil
			if typeof(arg) == "string" then
				mapId, diff = string.match(arg, "^(%w+),?(%w*)$")
			end
			local ok, err = Matches.startMatch(Players:GetPlayers(), { map = mapId, difficulty = if diff ~= "" then diff else nil })
			return tostring(ok) .. " " .. tostring(err)
		elseif cmd == "gems" then
			for _, p in Players:GetPlayers() do
				PlayerData.addGems(p, tonumber(arg) or 500, false)
			end
		elseif cmd == "level" then
			for _, p in Players:GetPlayers() do
				local d = PlayerData.get(p)
				if d then
					d.level = math.clamp(tonumber(arg) or 30, 1, Config.Levels.MaxLevel)
					d.xp = 0
					Progression.setAttrs(p)
					PlayerData.markDirty(p)
				end
			end
		elseif cmd == "abilities" then
			for _, p in Players:GetPlayers() do
				local d = PlayerData.get(p)
				if d then
					for id in Config.Abilities do
						d.abilities[id] = math.max(d.abilities[id] or 0, 1)
					end
					PlayerData.markDirty(p)
				end
			end
		elseif cmd == "maxweapons" then
			for _, p in Players:GetPlayers() do
				local d = PlayerData.get(p)
				if d then
					for id, def in Config.Weapons do
						if not def.PassKey then
							d.weapons[id] = true
							d.weaponLevels[id] = Config.WeaponLevels.MaxLevel
						end
					end
					PlayerData.markDirty(p)
					if Matches.getMatch(p) then
						Matches.giveTools(p)
					end
				end
			end
		elseif cmd == "elite" then
			for _, m in Matches.debugList() do
				local e = Matches.spawnEnemy(m, arg or "Zombie", false, nil, true)
				return tostring(e and e.elite)
			end
		elseif cmd == "win" then
			for _, m in Matches.debugList() do
				if m.maxWave then
					m.wave = m.maxWave - 1
				end
			end
		elseif cmd == "killall" then
			for _, m in Matches.debugList() do
				for _, e in Matches.allEnemies(m) do
					e.hum.Health = 0
				end
			end
		elseif cmd == "wave" then
			for _, m in Matches.debugList() do
				m.wave = tonumber(arg) or m.wave
			end
		elseif cmd == "spawn" then
			for _, m in Matches.debugList() do
				return tostring(Matches.spawnEnemy(m, arg, false) ~= nil)
			end
		elseif cmd == "boss" then
			for _, m in Matches.debugList() do
				return tostring(Matches.spawnEnemy(m, arg, true) ~= nil)
			end
		elseif cmd == "xp" then
			for _, p in Players:GetPlayers() do
				Progression.addXP(p, tonumber(arg) or 500)
			end
		elseif cmd == "quests" then
			for _, p in Players:GetPlayers() do
				local d = PlayerData.get(p)
				if d then
					for _, q in d.quests.list do
						q.progress = Config.Quests[q.id].Goal
					end
					PlayerData.markDirty(p)
				end
			end
		elseif cmd == "weapons" then
			-- unlock every weapon and hand them out right away if you're in a match
			for _, p in Players:GetPlayers() do
				local d = PlayerData.get(p)
				if d then
					for id, def in Config.Weapons do
						if not def.PassKey then
							d.weapons[id] = true
							d.weaponLevels[id] = d.weaponLevels[id] or 1
						end
					end
					PlayerData.markDirty(p)
					if Matches.getMatch(p) then
						Matches.giveTools(p)
					end
				end
			end
		elseif cmd == "god" then
			-- Baddie takes hits (animations, quotes) but never loses HP
			for _, m in Matches.debugList() do
				m.god = not m.god
				m.baddieHp = m.baddieMax
				return "god = " .. tostring(m.god)
			end
		elseif cmd == "hurt" then
			for _, m in Matches.debugList() do
				Matches.damageBaddie(m, tonumber(arg) or 100)
			end
		end
		return status()
	end
	fn.Parent = ServerStorage
end

return DevHook
