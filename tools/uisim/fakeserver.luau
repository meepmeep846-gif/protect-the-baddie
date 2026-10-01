--!nocheck
-- A fake game server for uisim: keeps one player's data and answers the client's remotes
-- with plausible state changes, so UI flows (buying, claiming, squads, matches) can run.
local Sim = require("./sim")

local Server = {}

local function deepCopy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

function Server.install(Client, opts)
	opts = opts or {}
	local rs = Client.services.ReplicatedStorage
	local env = Sim.envRequire
	local Config = env(rs.Shared.Config)
	local Util = env(rs.Shared.Util)
	local player = Client.player
	local now = function()
		return 1790000000 + Sim.now()
	end

	local d = {
		coins = opts.coins or 12500,
		gems = opts.gems or 140,
		level = opts.level or 14,
		xp = 340,
		bestWave = 18,
		totalKills = 2400,
		gamesPlayed = 40,
		weapons = { Blaster = true, BonkBat = true },
		weaponLevels = { Blaster = 4, BonkBat = 10 },
		evolved = {},
		upgrades = { Power = 2, Speed = 1, GlowUp = 0 },
		daily = { last = 0, streak = 2 },
		outfits = { Classic = true },
		outfit = Config.DefaultOutfit,
		quests = { day = 1, list = {}, bonus = false },
		weekly = { week = 1, list = {}, bonus = false },
		stats = { Zombie = 900, Dino = 600, Brainrot = 700, bosses = 6, bestCombo = 42, elites = 9, wavesCleared = 120, wins = 4, hardWins = 1, nightmareWins = 0, coinsEarned = 90000, crates = 3, abilitiesUsed = 80, heals = 20, highestLevel = 14, weaponUpgrades = 12 },
		abilities = { Heal = 2, Shockwave = 1, Nuke = 1 },
		loadout = table.clone(Config.DefaultLoadout),
		cosmetics = {},
		equipped = { Skin = "", Trail = "", Effect = "" },
		rebirths = opts.rebirths or 0,
		tokens = 0,
		perks = {},
		achievements = {},
		titles = {},
		title = "",
		mapWins = { NeonPark = { Normal = true } },
		bestEndless = 0,
		pity = 4,
		firstWinDay = 0,
		obbyDay = 0,
	}
	local qi = 0
	for id in Config.Quests do
		qi += 1
		if qi > Config.QuestsPerDay then
			break
		end
		local def = Config.Quests[id]
		table.insert(d.quests.list, { id = id, progress = if qi == 1 then def.Goal else math.floor(def.Goal / 3), claimed = false })
	end
	local wi = 0
	for id in Config.WeeklyQuests do
		wi += 1
		if wi > Config.WeeklyPerWeek then
			break
		end
		table.insert(d.weekly.list, { id = id, progress = 3, claimed = false })
	end
	Server.data = d

	local function snapshot()
		local s = deepCopy(d)
		s.xpNeed = Util.xpForLevel(d.level)
		s.serverTime = now()
		s.multiplier = 1
		s.saving = true
		s.rebirthNeed = Util.rebirthLevelNeeded(d.rebirths)
		return s
	end
	function Server.sync()
		player:SetAttribute("Level", d.level)
		player:SetAttribute("Rebirths", d.rebirths)
		Client.fire("StateUpdate", snapshot())
	end

	local squads = {}
	local function pushSquads()
		local list = {}
		for _, sq in squads do
			table.insert(list, deepCopy(sq))
		end
		Client.fire("SquadsUpdate", list)
	end
	Server.pushSquads = pushSquads
	Server.squads = squads

	local function toast(msg, color)
		Client.fire("Toast", msg, color)
	end

	local S = Client.server
	S.RequestState = function()
		Server.sync()
		pushSquads()
	end
	S.ClaimDaily = function()
		local reward = Config.Daily.Rewards[math.min(d.daily.streak + 1, #Config.Daily.Rewards)]
		d.coins += reward
		d.daily.streak += 1
		d.daily.last = now()
		Client.fire("FX", "Reward", reward, 0, 0)
		Server.sync()
	end
	S.ClaimQuest = function(i)
		local q = d.quests.list[i]
		if q and not q.claimed and q.progress >= Config.Quests[q.id].Goal then
			q.claimed = true
			d.coins += Config.Quests[q.id].Coins
			Client.fire("FX", "Reward", Config.Quests[q.id].Coins, Config.Quests[q.id].XP, 0)
			Server.sync()
		end
	end
	S.ClaimWeekly = function(i)
		local q = d.weekly.list[i]
		if q and not q.claimed then
			q.claimed = true
			Server.sync()
		end
	end
	S.RedeemCode = function(code)
		Client.fire("FX", "CodeResult", code == "BADDIE", if code == "BADDIE" then "+500 coins!" else "That code doesn't exist.")
	end
	S.BuyWeapon = function(id)
		local def = Config.Weapons[id]
		if def and d.coins >= (def.Price or 0) and not d.weapons[id] then
			d.coins -= def.Price or 0
			d.weapons[id] = true
			d.weaponLevels[id] = 1
			Client.fire("FX", "WeaponBought", id)
			Server.sync()
		else
			toast("Not enough coins!", "Red")
		end
	end
	S.UpgradeWeapon = function(id)
		local lv = d.weaponLevels[id] or 1
		local cost = Util.weaponUpgradeCost(id, lv)
		if d.coins >= cost and lv < Config.WeaponLevels.MaxLevel then
			d.coins -= cost
			d.weaponLevels[id] = lv + 1
			Client.fire("FX", "WeaponUpgraded", id, lv + 1)
			Server.sync()
		else
			toast("Not enough coins!", "Red")
		end
	end
	S.EvolveWeapon = function(id)
		d.evolved[id] = true
		Client.fire("FX", "WeaponEvolved", id)
		Server.sync()
	end
	S.BuyUpgrade = function(id)
		local def = Config.Upgrades[id]
		local lv = d.upgrades[id] or 0
		local cost = Util.upgradeCost(def, lv)
		if lv < def.MaxLevel and d.coins >= cost then
			d.coins -= cost
			d.upgrades[id] = lv + 1
			Server.sync()
		end
	end
	S.BuyAbility = function(id)
		local def = Config.Abilities[id]
		if not def or (d.abilities[id] or 0) > 0 then
			return
		end
		if d.level < def.Level and d.rebirths == 0 then
			toast(`Reach level {def.Level} to unlock {def.Name}!`, "Red")
			return
		end
		if d.coins < def.Price then
			toast("Not enough coins!", "Red")
			return
		end
		d.coins -= def.Price
		d.abilities[id] = 1
		Client.fire("FX", "AbilityUnlocked", id, false)
		Server.sync()
	end
	S.UpgradeAbility = function(id)
		local lv = d.abilities[id] or 0
		if lv <= 0 or lv >= Config.AbilityMaxLevel then
			return
		end
		local cost = Util.abilityUpgradeCost(id, lv)
		if d.coins < cost then
			return
		end
		d.coins -= cost
		d.abilities[id] = lv + 1
		Client.fire("FX", "AbilityUpgraded", id, d.abilities[id])
		Server.sync()
	end
	S.SetLoadout = function(slot, id)
		if (d.abilities[id] or 0) <= 0 then
			return
		end
		for i = 1, 3 do
			if d.loadout[i] == id then
				d.loadout[i] = d.loadout[slot]
			end
		end
		d.loadout[slot] = id
		Server.sync()
	end
	S.BuyOutfit = function(id)
		d.outfits[id] = true
		d.outfit = id
		Client.fire("FX", "OutfitBought", Config.Outfits[id].Name)
		Server.sync()
	end
	S.EquipOutfit = function(id)
		d.outfit = id
		Server.sync()
	end
	S.OpenCrate = function(crateId)
		local pool = {}
		for id in Config.Cosmetics do
			table.insert(pool, id)
		end
		table.sort(pool)
		local item = pool[1]
		local isNew = not d.cosmetics[item]
		d.cosmetics[item] = true
		local crate = Config.Crates[crateId]
		if crate.Gems then
			d.gems -= crate.Gems
		else
			d.coins -= crate.Coins
		end
		Client.fire("FX", "CrateResult", crateId, item, Config.Cosmetics[item].Rarity, isNew, if isNew then 0 else 100)
		Server.sync()
	end
	S.EquipCosmetic = function(kind, id)
		d.equipped[kind] = id
		Server.sync()
	end
	S.Rebirth = function()
		d.rebirths += 1
		d.tokens += 1
		d.level = 1
		Client.fire("FX", "Reborn", d.rebirths, 1, nil)
		Server.sync()
	end
	S.BuyPerk = function(id)
		if d.tokens > 0 then
			d.tokens -= 1
			d.perks[id] = (d.perks[id] or 0) + 1
			Client.fire("FX", "PerkBought", id, d.perks[id])
			Server.sync()
		end
	end
	S.ClaimAchievement = function(trackId)
		d.achievements[trackId] = (d.achievements[trackId] or 0) + 1
		d.gems += 10
		Client.fire("FX", "AchievementClaimed", trackId, d.achievements[trackId], 10, nil)
		Server.sync()
	end
	S.EquipTitle = function(title)
		d.title = title
		Server.sync()
	end
	S.SquadCreate = function(mapId)
		squads[1] = {
			id = 1,
			leaderName = "Tester",
			leaderId = player.UserId,
			members = { { name = "Tester", userId = player.UserId } },
			max = Config.MaxSquadSize,
			starting = false,
			map = mapId or Config.DefaultMap,
			difficulty = Config.DefaultDifficulty,
		}
		pushSquads()
	end
	S.SquadQuickPlay = function()
		S.SquadCreate(nil)
	end
	S.SquadLeave = function()
		squads[1] = nil
		pushSquads()
	end
	S.SquadSettings = function(map, diff)
		local sq = squads[1]
		if sq then
			sq.map = map or sq.map
			sq.difficulty = diff or sq.difficulty
			pushSquads()
		end
	end
	S.SquadStart = function()
		Server.startMatch()
	end
	S.PlayAgain = function()
		Client.fire("FX", "AgainCount", 1, 2)
	end
	S.BackToLobby = function()
		player:SetAttribute("InMatch", false)
	end

	-- match simulation helpers
	Server.match = nil
	function Server.startMatch()
		squads[1] = nil
		pushSquads()
		player:SetAttribute("InMatch", true)
		Server.match = {
			id = 1,
			state = "Starting",
			wave = 0,
			maxWave = 10,
			map = Config.DefaultMap,
			difficulty = Config.DefaultDifficulty,
			timer = 6,
			enemiesLeft = 0,
			baddieHp = 1000,
			baddieMax = 1000,
			members = {
				{ name = "Tester", userId = player.UserId, kills = 0, alive = true, combo = 0 },
				{ name = "Bestie", userId = 2002, kills = 3, alive = true, combo = 0 },
			},
			myCoins = 0,
			myKills = 0,
			myXP = 0,
			myGems = 0,
		}
		Server.pushMatch()
		Client.fire("AbilityState", { slots = table.clone(d.loadout), levels = { 1, 1, 1 }, ready = { 0, 0, 0 }, nukeCharge = 3, nukeNeed = 20, hypeUntil = 0 })
	end
	function Server.pushMatch()
		Client.fire("MatchUpdate", deepCopy(Server.match))
	end
	function Server.gameOver(victory)
		Client.fire("GameOver", {
			victory = victory,
			victoryCoins = if victory then 1500 else 0,
			victoryGems = if victory then 10 else 0,
			firstWin = victory,
			gems = 3,
			map = Config.DefaultMap,
			difficulty = Config.DefaultDifficulty,
			maxWave = 10,
			eliteKills = 2,
			waves = if victory then 10 else 6,
			kills = 140,
			coins = 2300,
			xp = 600,
			bestCombo = 31,
			bossKills = 1,
			newBest = true,
			reason = if victory then "Victory" else "Baddie",
			returnIn = Config.ReturnToLobbyDelay,
			levelStart = d.level,
			xpStart = 100,
			level = d.level + 1,
			xpNow = 80,
		})
	end

	return Server
end

return Server
