-- Shop: buy weapons and permanent upgrades with coins. Prices come from the server's Config only.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local PlayerData = require(Systems.PlayerData)
local Matches = require(Systems.Matches)

local Shop = {}

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

local function onBuyWeapon(player, weaponId)
	if not Guard.allow(player, "BuyWeapon", 2, 4) then
		return
	end
	if typeof(weaponId) ~= "string" then
		return
	end
	local def = Config.Weapons[weaponId]
	if not def or def.Price <= 0 or def.PassKey then
		return
	end
	local data = PlayerData.get(player)
	if not data or data.weapons[weaponId] then
		return
	end
	if not PlayerData.spendCoins(player, def.Price) then
		toast(player, `Not enough coins! You need {Util.formatNumber(def.Price)}`, "Red")
		return
	end
	data.weapons[weaponId] = true
	data.weaponLevels[weaponId] = data.weaponLevels[weaponId] or 1
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "WeaponBought", weaponId)
	if Matches.getMatch(player) then
		Matches.giveTools(player)
	end
end

local function onBuyUpgrade(player, upgradeId)
	if not Guard.allow(player, "BuyUpgrade", 3, 5) then
		return
	end
	if typeof(upgradeId) ~= "string" then
		return
	end
	local def = Config.Upgrades[upgradeId]
	local data = PlayerData.get(player)
	if not def or not data then
		return
	end
	local level = data.upgrades[upgradeId] or 0
	if level >= def.MaxLevel then
		toast(player, `{def.Name} is already MAXED! 💯`, "Yellow")
		return
	end
	local cost = Util.upgradeCost(def, level)
	if not PlayerData.spendCoins(player, cost) then
		toast(player, `Not enough coins! You need {Util.formatNumber(cost)}`, "Red")
		return
	end
	data.upgrades[upgradeId] = level + 1
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	toast(player, `{def.Name} upgraded to level {level + 1}! ⬆️`, "Green")
	if upgradeId == "Speed" then
		Matches.applySpeed(player)
	end
end

function Shop.init()
	Net.get("BuyWeapon").OnServerEvent:Connect(onBuyWeapon)
	Net.get("BuyUpgrade").OnServerEvent:Connect(onBuyUpgrade)
end

return Shop
