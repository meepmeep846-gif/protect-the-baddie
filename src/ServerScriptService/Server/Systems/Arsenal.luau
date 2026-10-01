-- Arsenal: weapon levels (1-10) + EVOLUTION, and the ability collection (unlock, upgrade, loadout).
-- The client only asks "upgrade Blaster" / "put Freeze in slot 2"; every price, requirement and
-- result is decided here from Config.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local PlayerData = require(Systems.PlayerData)
local Progression = require(Systems.Progression)
local Matches = require(Systems.Matches)

local Arsenal = {}

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

local function isId(v)
	return typeof(v) == "string" and #v > 0 and #v < 40
end

----------------------------------------------------------------------
-- weapons
----------------------------------------------------------------------
local function onUpgradeWeapon(player, weaponId)
	if not Guard.allow(player, "UpgradeWeapon", 4, 6) or not isId(weaponId) then
		return
	end
	local def = Config.Weapons[weaponId]
	local data = PlayerData.get(player)
	if not def or not data or not PlayerData.ownsWeapon(player, weaponId) then
		return
	end
	local level = PlayerData.weaponLevel(player, weaponId)
	if level >= Config.WeaponLevels.MaxLevel then
		toast(player, `{def.Name} is MAX level. Time to EVOLVE it!`, "Yellow")
		return
	end
	local cost = Util.weaponUpgradeCost(weaponId, level)
	if not PlayerData.spendCoins(player, cost) then
		toast(player, `Not enough coins! You need {Util.formatNumber(cost)}`, "Red")
		return
	end
	data.weaponLevels[weaponId] = level + 1
	data.stats.weaponUpgrades = (data.stats.weaponUpgrades or 0) + 1
	Progression.progress(player, "WeaponUpgrade", 1)
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "WeaponUpgraded", weaponId, level + 1)
	if Matches.getMatch(player) then
		Matches.giveTools(player)
	end
end

local function onEvolveWeapon(player, weaponId)
	if not Guard.allow(player, "EvolveWeapon", 1, 3) or not isId(weaponId) then
		return
	end
	local def = Config.Weapons[weaponId]
	local evo = Config.WeaponEvo[weaponId]
	local data = PlayerData.get(player)
	if not def or not evo or not data or not PlayerData.ownsWeapon(player, weaponId) then
		return
	end
	if data.evolved[weaponId] then
		return
	end
	if PlayerData.weaponLevel(player, weaponId) < Config.WeaponLevels.MaxLevel then
		toast(player, `Get {def.Name} to level {Config.WeaponLevels.MaxLevel} first!`, "Red")
		return
	end
	local coins, gems = Util.evolveCost(weaponId)
	if data.coins < coins then
		toast(player, `Evolving needs {Util.formatNumber(coins)} coins`, "Red")
		return
	end
	if (data.gems or 0) < gems then
		toast(player, `Evolving needs {gems} gems`, "Red")
		return
	end
	PlayerData.spendCoins(player, coins)
	PlayerData.spendGems(player, gems)
	data.evolved[weaponId] = true
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "WeaponEvolved", weaponId)
	-- the whole server hears about it (social proof + fireworks over the plaza)
	Net.get("FX"):FireAllClients("ServerShout", `{player.DisplayName} EVOLVED their weapon into {evo.Name}!`, "Pink")
	if Matches.getMatch(player) then
		Matches.giveTools(player)
	end
end

----------------------------------------------------------------------
-- abilities
----------------------------------------------------------------------
local function onBuyAbility(player, abilityId)
	if not Guard.allow(player, "BuyAbility", 2, 4) or not isId(abilityId) then
		return
	end
	local def = Config.Abilities[abilityId]
	local data = PlayerData.get(player)
	if not def or not data or (data.abilities[abilityId] or 0) > 0 then
		return
	end
	if data.level < def.Level and (data.rebirths or 0) == 0 then
		toast(player, `Reach level {def.Level} to unlock {def.Name}!`, "Red")
		return
	end
	if not PlayerData.spendCoins(player, def.Price) then
		toast(player, `Not enough coins! You need {Util.formatNumber(def.Price)}`, "Red")
		return
	end
	data.abilities[abilityId] = 1
	-- drop it straight into an empty slot (or replace the first default if the bar is full)
	local placed = false
	for i = 1, 3 do
		if not data.loadout[i] or not Config.Abilities[data.loadout[i]] then
			data.loadout[i] = abilityId
			placed = true
			break
		end
	end
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "AbilityUnlocked", abilityId, placed)
end

local function onUpgradeAbility(player, abilityId)
	if not Guard.allow(player, "UpgradeAbility", 3, 5) or not isId(abilityId) then
		return
	end
	local def = Config.Abilities[abilityId]
	local data = PlayerData.get(player)
	local level = data and data.abilities[abilityId] or 0
	if not def or not data or level <= 0 then
		return
	end
	if level >= Config.AbilityMaxLevel then
		toast(player, `{def.Name} is already MAXED!`, "Yellow")
		return
	end
	local cost = Util.abilityUpgradeCost(abilityId, level)
	if not PlayerData.spendCoins(player, cost) then
		toast(player, `Not enough coins! You need {Util.formatNumber(cost)}`, "Red")
		return
	end
	data.abilities[abilityId] = level + 1
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "AbilityUpgraded", abilityId, level + 1)
end

local function onSetLoadout(player, slot, abilityId)
	if not Guard.allow(player, "SetLoadout", 4, 8) then
		return
	end
	if typeof(slot) ~= "number" or slot ~= slot or slot % 1 ~= 0 or slot < 1 or slot > 3 or not isId(abilityId) then
		return
	end
	local data = PlayerData.get(player)
	if not data or not Config.Abilities[abilityId] or (data.abilities[abilityId] or 0) <= 0 then
		return
	end
	if Matches.getMatch(player) then
		toast(player, "Change your loadout in the lobby!", "Red")
		return
	end
	-- swap if it's already in another slot
	for i = 1, 3 do
		if data.loadout[i] == abilityId then
			data.loadout[i] = data.loadout[slot]
		end
	end
	data.loadout[slot] = abilityId
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
end

function Arsenal.loadoutFor(player)
	return PlayerData.loadout(player)
end

function Arsenal.init()
	Net.get("UpgradeWeapon").OnServerEvent:Connect(onUpgradeWeapon)
	Net.get("EvolveWeapon").OnServerEvent:Connect(onEvolveWeapon)
	Net.get("BuyAbility").OnServerEvent:Connect(onBuyAbility)
	Net.get("UpgradeAbility").OnServerEvent:Connect(onUpgradeAbility)
	Net.get("SetLoadout").OnServerEvent:Connect(onSetLoadout)
end

return Arsenal
