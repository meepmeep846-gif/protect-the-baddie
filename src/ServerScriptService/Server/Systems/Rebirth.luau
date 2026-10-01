-- Rebirth: trade your level, coins and permanent upgrades for forever-multipliers, perk tokens
-- and one-time gifts. Weapons (+levels/evolutions), abilities, gems and cosmetics are kept.
local Players = game:GetService("Players")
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
local Crates = require(Systems.Crates)

local Rebirth = {}

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

local function onRebirth(player)
	if not Guard.allow(player, "Rebirth", 0.5, 1) then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	if Matches.getMatch(player) then
		toast(player, "Rebirth in the lobby!", "Red")
		return
	end
	local need = Util.rebirthLevelNeeded(data.rebirths)
	if data.level < need then
		toast(player, `Reach level {need} to rebirth!`, "Red")
		return
	end
	data.rebirths += 1
	local n = data.rebirths
	local tokens = Util.rebirthTokensFor(n)
	data.tokens = (data.tokens or 0) + tokens
	-- the reset
	data.level = 1
	data.xp = 0
	data.coins = Config.Economy.StartingCoins
	for id in data.upgrades do
		data.upgrades[id] = 0
	end
	-- one-time gifts
	local gift = Config.Rebirth.Gifts[n]
	local giftText = nil
	if gift then
		if gift.Gems then
			PlayerData.addGems(player, gift.Gems, false)
		end
		if gift.Outfit and Config.Outfits[gift.Outfit] then
			data.outfits[gift.Outfit] = true
		end
		if gift.Cosmetic then
			Crates.grantCosmetic(player, gift.Cosmetic)
		end
		if gift.Title then
			data.titles[gift.Title] = true
		end
		giftText = gift.Text
	end
	Progression.setAttrs(player)
	Matches.applySpeed(player)
	PlayerData.markDirty(player)
	PlayerData.saveNow(player)
	Net.get("FX"):FireClient(player, "Reborn", n, tokens, giftText)
	Net.get("FX"):FireAllClients("ServerShout", `{player.DisplayName} just REBIRTHED! (Rebirth {n})`, "Yellow")
	for _, other in Players:GetPlayers() do
		if other ~= player then
			Net.get("FX"):FireClient(other, "Fireworks", 6)
		end
	end
end

local function onBuyPerk(player, perkId)
	if not Guard.allow(player, "BuyPerk", 3, 5) then
		return
	end
	if typeof(perkId) ~= "string" then
		return
	end
	local def = Config.Perks[perkId]
	local data = PlayerData.get(player)
	if not def or not data then
		return
	end
	local level = data.perks[perkId] or 0
	if level >= Config.PerkMaxLevel then
		toast(player, `{def.Name} is maxed!`, "Yellow")
		return
	end
	if (data.tokens or 0) < 1 then
		toast(player, "You need a rebirth token. Rebirth to get more!", "Red")
		return
	end
	data.tokens -= 1
	data.perks[perkId] = level + 1
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "PerkBought", perkId, level + 1)
end

function Rebirth.init()
	Net.get("Rebirth").OnServerEvent:Connect(onRebirth)
	Net.get("BuyPerk").OnServerEvent:Connect(onBuyPerk)
end

return Rebirth
