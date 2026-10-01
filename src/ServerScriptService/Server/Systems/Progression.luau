-- Progression: XP + levels + ranks, daily quests, codes and Baddie outfits.
-- Everything is decided here on the server; clients only send "claim quest 2", "redeem SLAY",
-- "buy outfit Goth", "equip outfit Goth" and get a fresh snapshot back.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local BaddieModel = require(Shared.BaddieModel)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local PlayerData = require(Systems.PlayerData)
local Codes = require(Systems.Parent.Lib.Codes)

local Progression = {}

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

local function hasPass(player)
	return function(key)
		return player:GetAttribute("Pass_" .. key) == true
	end
end

----------------------------------------------------------------------
-- levels + ranks
----------------------------------------------------------------------
function Progression.setAttrs(player)
	local data = PlayerData.get(player)
	if not data then
		return
	end
	local rank = Util.rankFor(data.level, Config.Ranks)
	player:SetAttribute("Level", data.level)
	player:SetAttribute("Rank", rank.Name)
end

-- returns levels gained
function Progression.addXP(player, amount)
	local data = PlayerData.get(player)
	if not data or not Util.isFiniteNumber(amount) or amount <= 0 then
		return 0
	end
	data.xp += math.floor(amount + 0.5)
	local gained = 0
	local rankBefore = Util.rankFor(data.level, Config.Ranks)
	while data.level < Config.Levels.MaxLevel and data.xp >= Util.xpForLevel(data.level) do
		data.xp -= Util.xpForLevel(data.level)
		data.level += 1
		gained += 1
		data.stats.highestLevel = math.max(data.stats.highestLevel or 1, data.level)
		local reward = Config.Levels.CoinsBase + data.level * Config.Levels.CoinsPerLevel
		PlayerData.addCoins(player, reward, false)
		local rank = Util.rankFor(data.level, Config.Ranks)
		local rankUp = rank.Name ~= rankBefore.Name
		rankBefore = rank
		Net.get("FX"):FireClient(player, "LevelUp", data.level, rank.Name, reward, rankUp)
		if rankUp or data.level % 5 == 0 then
			-- social proof: everyone in the server sees big milestones
			for _, other in Players:GetPlayers() do
				if other ~= player then
					Net.get("FX"):FireClient(other, "PlayerLevel", player.DisplayName, data.level, rank.Name)
				end
			end
		end
	end
	if data.level >= Config.Levels.MaxLevel then
		data.xp = math.min(data.xp, Util.xpForLevel(data.level))
	end
	if gained > 0 then
		Progression.setAttrs(player)
		PlayerData.requestSave(player)
	end
	PlayerData.markDirty(player)
	return gained
end

----------------------------------------------------------------------
-- daily quests
----------------------------------------------------------------------
local function rollQuests(player, data)
	local day = Util.questDay(os.time())
	if data.quests.day == day and #data.quests.list > 0 then
		return false
	end
	local ids = Util.sortedKeys(Config.Quests)
	local rng = Random.new(day * 7919 + player.UserId % 100003)
	local list = {}
	local usedKinds = {}
	local guard = 0
	while #list < math.min(Config.QuestsPerDay, #ids) and guard < 200 do
		guard += 1
		local id = ids[rng:NextInteger(1, #ids)]
		local def = Config.Quests[id]
		-- never two quests of the same kind on one day
		if not usedKinds[def.Kind] then
			usedKinds[def.Kind] = true
			table.insert(list, { id = id, progress = 0, claimed = false })
		end
	end
	data.quests = { day = day, list = list, bonus = false }
	PlayerData.markDirty(player)
	return true
end

-- 4 weekly quests, same seed for everyone in a given week (+ a per-player twist)
local function rollWeekly(player, data)
	local week = Util.weekNumber(os.time())
	if data.weekly.week == week and #data.weekly.list > 0 then
		return false
	end
	local ids = Util.sortedKeys(Config.WeeklyQuests)
	local rng = Random.new(week * 104729 + player.UserId % 7919)
	local list = {}
	local usedKinds = {}
	local guard = 0
	while #list < math.min(Config.WeeklyPerWeek, #ids) and guard < 200 do
		guard += 1
		local id = ids[rng:NextInteger(1, #ids)]
		local def = Config.WeeklyQuests[id]
		if not usedKinds[def.Kind] then
			usedKinds[def.Kind] = true
			table.insert(list, { id = id, progress = 0, claimed = false })
		end
	end
	data.weekly = { week = week, list = list, bonus = false }
	PlayerData.markDirty(player)
	return true
end

function Progression.ensureQuests(player)
	local data = PlayerData.get(player)
	if data then
		rollQuests(player, data)
		rollWeekly(player, data)
	end
end

local function advance(player, list, defs, kind, value, label)
	for _, q in list do
		local def = defs[q.id]
		if def and def.Kind == kind and not q.claimed and q.progress < def.Goal then
			if def.Mode == "Max" then
				q.progress = math.max(q.progress, math.min(def.Goal, value))
			else
				q.progress = math.min(def.Goal, q.progress + value)
			end
			if q.progress >= def.Goal then
				Net.get("FX"):FireClient(player, "QuestDone", def.Text, label)
			end
			PlayerData.markDirty(player)
		end
	end
end

-- kind: Kill, Kill_Zombie, Wave, Boss, Combo, Match, Ability, Heal, Coins, SquadMatch, Win, HardWin,
--       Elite, Gems, WaveClear, Crate, WeaponUpgrade, EndlessWave
function Progression.progress(player, kind, value)
	local data = PlayerData.get(player)
	if not data or not Util.isFiniteNumber(value) or value <= 0 then
		return
	end
	rollQuests(player, data)
	rollWeekly(player, data)
	advance(player, data.quests.list, Config.Quests, kind, value, "Daily")
	advance(player, data.weekly.list, Config.WeeklyQuests, kind, value, "Weekly")
end

function Progression.recordKill(player, family, isBoss)
	local data = PlayerData.get(player)
	if not data then
		return
	end
	if family and data.stats[family] then
		data.stats[family] += 1
	end
	Progression.progress(player, "Kill", 1)
	if family then
		Progression.progress(player, "Kill_" .. family, 1)
	end
	if isBoss then
		data.stats.bosses += 1
	end
end

function Progression.recordCombo(player, combo)
	local data = PlayerData.get(player)
	if data and combo > (data.stats.bestCombo or 0) then
		data.stats.bestCombo = combo
	end
	Progression.progress(player, "Combo", combo)
end

local function onClaimQuest(player, index)
	if not Guard.allow(player, "ClaimQuest", 2, 4) then
		return
	end
	if typeof(index) ~= "number" or index ~= index or index % 1 ~= 0 then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	rollQuests(player, data)
	local q = data.quests.list[index]
	local def = q and Config.Quests[q.id]
	if not def or q.claimed or q.progress < def.Goal then
		return
	end
	q.claimed = true
	PlayerData.addCoins(player, def.Coins, false)
	Progression.addXP(player, def.XP)
	local all = true
	for _, other in data.quests.list do
		if not other.claimed then
			all = false
		end
	end
	if all and not data.quests.bonus then
		data.quests.bonus = true
		PlayerData.addCoins(player, Config.QuestAllBonus, false)
		toast(player, `All quests done! Bonus +{Util.formatNumber(Config.QuestAllBonus)} coins`, "Yellow")
	end
	Net.get("FX"):FireClient(player, "Reward", def.Coins, def.XP)
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
end

local function onClaimWeekly(player, index)
	if not Guard.allow(player, "ClaimWeekly", 2, 4) then
		return
	end
	if typeof(index) ~= "number" or index ~= index or index % 1 ~= 0 then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	rollWeekly(player, data)
	local q = data.weekly.list[index]
	local def = q and Config.WeeklyQuests[q.id]
	if not def or q.claimed or q.progress < def.Goal then
		return
	end
	q.claimed = true
	PlayerData.addCoins(player, def.Coins, false)
	PlayerData.addGems(player, def.Gems, false)
	local all = true
	for _, other in data.weekly.list do
		if not other.claimed then
			all = false
		end
	end
	if all and not data.weekly.bonus then
		data.weekly.bonus = true
		PlayerData.addGems(player, Config.WeeklyAllBonus, false)
		toast(player, `ALL weekly quests done! +{Config.WeeklyAllBonus} gems`, "Cyan")
	end
	Net.get("FX"):FireClient(player, "Reward", def.Coins, 0, def.Gems)
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
end

----------------------------------------------------------------------
-- codes
----------------------------------------------------------------------
local function onRedeem(player, text)
	if not Guard.allow(player, "RedeemCode", 1, 3) then
		return
	end
	if typeof(text) ~= "string" or #text == 0 or #text > 32 then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	local code = string.upper(Util.trim(text))
	local def = Codes[code]
	if not def then
		Net.get("FX"):FireClient(player, "CodeResult", false, "That code doesn't exist (yet).")
		return
	end
	if data.codes[code] then
		Net.get("FX"):FireClient(player, "CodeResult", false, "You already used this code.")
		return
	end
	data.codes[code] = true
	local parts = {}
	if def.Coins then
		PlayerData.addCoins(player, def.Coins, false)
		table.insert(parts, `+{Util.formatNumber(def.Coins)} coins`)
	end
	if def.XP then
		Progression.addXP(player, def.XP)
		table.insert(parts, `+{def.XP} XP`)
	end
	if def.Gems then
		PlayerData.addGems(player, def.Gems, false)
		table.insert(parts, `+{def.Gems} gems`)
	end
	if def.Outfit and Config.Outfits[def.Outfit] then
		data.outfits[def.Outfit] = true
		table.insert(parts, `outfit "{Config.Outfits[def.Outfit].Name}"`)
	end
	if def.UnlockAll then
		local weapons, outfits, cosmetics = 0, 0, 0
		for id, wdef in Config.Weapons do
			if not wdef.PassKey and not data.weapons[id] then
				data.weapons[id] = true
				weapons += 1
			end
		end
		for id, odef in Config.Outfits do
			if not odef.PassKey and not data.outfits[id] then
				data.outfits[id] = true
				outfits += 1
			end
		end
		for id in Config.Cosmetics do
			if not data.cosmetics[id] then
				data.cosmetics[id] = true
				cosmetics += 1
			end
		end
		table.insert(parts, `EVERYTHING unlocked (+{weapons} weapons, +{outfits} outfits, +{cosmetics} cosmetics)`)
	end
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "CodeResult", true, "Redeemed! " .. table.concat(parts, ", "))
end

----------------------------------------------------------------------
-- outfits
----------------------------------------------------------------------
local function onBuyOutfit(player, outfitId)
	if not Guard.allow(player, "BuyOutfit", 2, 4) then
		return
	end
	if typeof(outfitId) ~= "string" then
		return
	end
	local def = Config.Outfits[outfitId]
	local data = PlayerData.get(player)
	if not def or not data or data.outfits[outfitId] then
		return
	end
	if def.Code or def.Level or def.PassKey or def.Rebirth or (def.Price or 0) <= 0 then
		return
	end
	if not PlayerData.spendCoins(player, def.Price) then
		toast(player, `Not enough coins! You need {Util.formatNumber(def.Price)}`, "Red")
		return
	end
	data.outfits[outfitId] = true
	data.outfit = outfitId
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "OutfitBought", def.Name)
end

local function onEquipOutfit(player, outfitId)
	if not Guard.allow(player, "EquipOutfit", 3, 6) then
		return
	end
	if typeof(outfitId) ~= "string" or not Config.Outfits[outfitId] then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	if not BaddieModel.isUnlocked(outfitId, data.outfits, data.level, hasPass(player)) then
		toast(player, "You haven't unlocked that outfit yet!", "Red")
		return
	end
	data.outfit = outfitId
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
end

-- the outfit the Baddie wears when this player leads a squad
function Progression.outfitFor(player)
	local data = PlayerData.get(player)
	if data and BaddieModel.isUnlocked(data.outfit, data.outfits, data.level, hasPass(player)) then
		return data.outfit
	end
	return Config.DefaultOutfit
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function Progression.init()
	Net.get("ClaimQuest").OnServerEvent:Connect(onClaimQuest)
	Net.get("ClaimWeekly").OnServerEvent:Connect(onClaimWeekly)
	Net.get("RedeemCode").OnServerEvent:Connect(onRedeem)
	Net.get("BuyOutfit").OnServerEvent:Connect(onBuyOutfit)
	Net.get("EquipOutfit").OnServerEvent:Connect(onEquipOutfit)
	PlayerData.Loaded:Connect(function(player)
		Progression.ensureQuests(player)
		Progression.setAttrs(player)
		PlayerData.markDirty(player)
	end)
	for _, p in Players:GetPlayers() do
		if PlayerData.get(p) then
			Progression.ensureQuests(p)
			Progression.setAttrs(p)
		end
	end
end

function Progression.start()
	-- roll over quests at UTC midnight for players who stay online
	while true do
		task.wait(30)
		for _, p in Players:GetPlayers() do
			Progression.ensureQuests(p)
		end
	end
end

return Progression
