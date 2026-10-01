-- Crates + cosmetics: open crates (coins or gems), pity timer, duplicates -> coins,
-- equip skins / trails / kill effects. Trails are built on the server so everybody sees them.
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

local Crates = {}

local byRarity = {} -- [rarity] = { cosmeticId, ... } (sorted for stable picks)

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

----------------------------------------------------------------------
-- trails (server-built so every client sees them)
----------------------------------------------------------------------
local SPARKLE_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local FIRE_TEX = "rbxasset://textures/particles/fire_main.dds"

local function rainbowSequence()
	local keys = {}
	for i = 0, 6 do
		table.insert(keys, ColorSequenceKeypoint.new(i / 6, Color3.fromHSV(i / 6, 0.75, 1)))
	end
	return ColorSequence.new(keys)
end

function Crates.applyTrail(player)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local old = root:FindFirstChild("PTB_Trail")
	if old then
		old:Destroy()
	end
	local data = PlayerData.get(player)
	local id = data and data.equipped.Trail
	local def = id and Config.Cosmetics[id]
	if not def or def.Kind ~= "Trail" or not data.cosmetics[id] then
		return
	end
	local folder = Instance.new("Folder")
	folder.Name = "PTB_Trail"
	local a0 = Instance.new("Attachment")
	a0.Name = "TrailTop"
	a0.Position = Vector3.new(0, 0.6, 0.4)
	a0.Parent = root
	local a1 = Instance.new("Attachment")
	a1.Name = "TrailBottom"
	a1.Position = Vector3.new(0, -2.2, 0.4)
	a1.Parent = root
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = if def.Special == "Rainbow" then rainbowSequence() else ColorSequence.new(def.A, def.B)
	trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	trail.Lifetime = if def.Rarity == "Common" then 0.45 else 0.7
	trail.LightEmission = 0.7
	trail.MinLength = 0.1
	trail.FaceCamera = true
	trail.WidthScale = NumberSequence.new(1, 0.2)
	trail.Parent = folder
	if def.Special then
		local pe = Instance.new("ParticleEmitter")
		pe.Texture = if def.Special == "Fire" then FIRE_TEX else SPARKLE_TEX
		pe.Color = if def.Special == "Rainbow" then rainbowSequence() else ColorSequence.new(def.A, def.B)
		pe.LightEmission = 0.8
		pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, if def.Special == "Fire" then 1.2 else 0.6), NumberSequenceKeypoint.new(1, 0) })
		pe.Lifetime = NumberRange.new(0.5, 0.9)
		pe.Speed = NumberRange.new(0.5, 2)
		pe.SpreadAngle = Vector2.new(40, 40)
		pe.Acceleration = Vector3.new(0, if def.Special == "Coins" then -6 else 3, 0)
		pe.Rate = if def.Special == "Fire" then 18 else 9
		pe.Parent = a1
	end
	-- the attachments live on the root (trails need them there); the folder just tags ownership
	a0:SetAttribute("PTB", true)
	a1:SetAttribute("PTB", true)
	folder.Parent = root
	folder.Destroying:Connect(function()
		a0:Destroy()
		a1:Destroy()
	end)
end

-- attributes other systems read: weapon skin (giveTools) and kill effect (enemy deaths)
function Crates.applyAttributes(player)
	local data = PlayerData.get(player)
	if not data then
		return
	end
	local skin = data.equipped.Skin
	local effect = data.equipped.Effect
	player:SetAttribute("WeaponSkin", if skin ~= "" and data.cosmetics[skin] then skin else nil)
	player:SetAttribute("KillEffect", if effect ~= "" and data.cosmetics[effect] then effect else nil)
end

----------------------------------------------------------------------
-- opening
----------------------------------------------------------------------
local function rollRarity(odds, rng)
	local total = 0
	for _, w in odds do
		total += w
	end
	local r = rng:NextNumber() * total
	for _, rarity in Config.RarityOrder do
		local w = odds[rarity]
		if w then
			r -= w
			if r <= 0 then
				return rarity
			end
		end
	end
	return Config.RarityOrder[1]
end

local rng = Random.new()

function Crates.grantCosmetic(player, cosmeticId)
	local data = PlayerData.get(player)
	if not data or not Config.Cosmetics[cosmeticId] then
		return false
	end
	if data.cosmetics[cosmeticId] then
		return false
	end
	data.cosmetics[cosmeticId] = true
	PlayerData.markDirty(player)
	return true
end

local function onOpen(player, crateId)
	if not Guard.allow(player, "OpenCrate", 1, 2) then
		return
	end
	if typeof(crateId) ~= "string" then
		return
	end
	local crate = Config.Crates[crateId]
	local data = PlayerData.get(player)
	if not crate or not data then
		return
	end
	-- pay
	if crate.Gems then
		if not PlayerData.spendGems(player, crate.Gems) then
			toast(player, `Not enough gems! You need {crate.Gems}`, "Red")
			Net.get("FX"):FireClient(player, "CrateFail")
			return
		end
	elseif crate.Coins then
		if not PlayerData.spendCoins(player, crate.Coins) then
			toast(player, `Not enough coins! You need {Util.formatNumber(crate.Coins)}`, "Red")
			Net.get("FX"):FireClient(player, "CrateFail")
			return
		end
	end
	-- roll (pity: guaranteed legendary+ after CratePity crates that could have given one)
	local canPity = crate.Odds.Legendary ~= nil or crate.Odds.Mythic ~= nil
	local rarity = rollRarity(crate.Odds, rng)
	if canPity then
		data.pity = (data.pity or 0) + 1
		local order = Config.Rarities[rarity].Order
		if order < Config.Rarities.Legendary.Order and data.pity >= Config.CratePity then
			rarity = rollRarity({ Legendary = crate.Odds.Legendary or 1, Mythic = crate.Odds.Mythic or 0 }, rng)
		end
		if Config.Rarities[rarity].Order >= Config.Rarities.Legendary.Order then
			data.pity = 0
		end
	end
	local pool = byRarity[rarity]
	local itemId = pool[rng:NextInteger(1, #pool)]
	local isNew = Crates.grantCosmetic(player, itemId)
	local refund = 0
	if not isNew then
		refund = Config.Rarities[rarity].Refund
		PlayerData.addCoins(player, refund, false)
	end
	data.stats.crates = (data.stats.crates or 0) + 1
	Progression.progress(player, "Crate", 1)
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "CrateResult", crateId, itemId, rarity, isNew, refund)
	if Config.Rarities[rarity].Order >= Config.Rarities.Legendary.Order then
		local def = Config.Cosmetics[itemId]
		Net.get("FX"):FireAllClients("ServerShout", `{player.DisplayName} unboxed {Config.Rarities[rarity].Name} {def.Name}!`, if rarity == "Mythic" then "Pink" else "Yellow")
	end
end

local function onEquip(player, kind, cosmeticId)
	if not Guard.allow(player, "EquipCosmetic", 4, 6) then
		return
	end
	if typeof(kind) ~= "string" or (kind ~= "Skin" and kind ~= "Trail" and kind ~= "Effect") then
		return
	end
	if typeof(cosmeticId) ~= "string" then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	if cosmeticId ~= "" then
		local def = Config.Cosmetics[cosmeticId]
		if not def or def.Kind ~= kind or not data.cosmetics[cosmeticId] then
			return
		end
	end
	data.equipped[kind] = cosmeticId
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Crates.applyAttributes(player)
	if kind == "Trail" then
		Crates.applyTrail(player)
	elseif kind == "Skin" and Matches.getMatch(player) then
		Matches.giveTools(player)
	end
end

function Crates.init()
	for _, rarity in Config.RarityOrder do
		byRarity[rarity] = {}
	end
	for _, id in Util.sortedKeys(Config.Cosmetics) do
		local def = Config.Cosmetics[id]
		table.insert(byRarity[def.Rarity], id)
	end
	for rarity, list in byRarity do
		assert(#list > 0, "no cosmetics of rarity " .. rarity)
	end
	Net.get("OpenCrate").OnServerEvent:Connect(onOpen)
	Net.get("EquipCosmetic").OnServerEvent:Connect(onEquip)

	local function hook(player)
		player.CharacterAdded:Connect(function(char)
			char:WaitForChild("HumanoidRootPart", 10)
			task.wait(0.2)
			Crates.applyTrail(player)
		end)
	end
	Players.PlayerAdded:Connect(hook)
	for _, p in Players:GetPlayers() do
		hook(p)
	end
	PlayerData.Loaded:Connect(function(player)
		Crates.applyAttributes(player)
		Crates.applyTrail(player)
	end)
end

return Crates
