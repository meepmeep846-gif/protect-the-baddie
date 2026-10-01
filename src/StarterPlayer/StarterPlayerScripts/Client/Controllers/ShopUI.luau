-- ShopUI: WEAPONS (+ the Forge: upgrade to Lv 10, then EVOLVE), UPGRADES and VIP & BOOSTS.
-- Weapons use a browse + detail layout: pick a weapon on the left, everything about it (stats,
-- next level, the one action you can take) on the right. Buying only sends a request; the
-- server checks prices and ownership.
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local State = require(Lib.State)
local Preview = require(Lib.Preview)

local ShopUI = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme

local panel, panelObj, tabs
local pages: { [string]: any } = {} -- [tab] = frame
local currentTab = "Weapons"
local selected = "Blaster"
local tiles = {} -- [weaponId] = refs
local detail: { [string]: any } = {}
local upgradeRows = {} -- [id] = refs
local boosts: { [string]: any } = {}
local robuxPrices = {}

local KIND_LABEL = {
	Hitscan = "BLASTER",
	Pierce = "PIERCE",
	Explosive = "SPLASH",
	Spread = "SHOTGUN",
	Cone = "FLAMER",
	Chain = "CHAIN ZAP",
	Boomerang = "BOOMERANG",
	Melee = "MELEE",
}

----------------------------------------------------------------------
-- weapon data
----------------------------------------------------------------------
local function weaponState(id)
	local data = State.data
	local base = Config.Weapons[id]
	local owned = if base.PassKey then State.hasPass(base.PassKey) else (data ~= nil and data.weapons[id] == true)
	local level = if data and data.weaponLevels then data.weaponLevels[id] or 1 else 1
	local evolved = data ~= nil and data.evolved ~= nil and data.evolved[id] == true
	return owned, level, evolved
end

-- damage per second for one target (shotguns count every pellet)
local function dps(s)
	local per = s.Damage * (s.Pellets or 1)
	if s.Kind == "Boomerang" then
		per *= 2
	end
	return per / math.max(s.Cooldown, 0.01)
end

local maxDps, maxDamage = 1, 1
local function computeMaxima()
	for id in Config.Weapons do
		local s = Util.weaponStats(id, Config.WeaponLevels.MaxLevel, true)
		if s then
			maxDps = math.max(maxDps, dps(s))
			maxDamage = math.max(maxDamage, s.Damage * (s.Pellets or 1))
		end
	end
end

local function fmt(n)
	return Util.formatNumber(math.floor(n + 0.5))
end

-- what the big button does for this weapon right now
-- returns text, color, icon, enabled, reason, onClick
local function weaponAction(id)
	local base = Config.Weapons[id]
	local owned, level, evolved = weaponState(id)
	local data = State.data
	local coins, gems = if data then data.coins else 0, if data then data.gems or 0 else 0
	local maxLevel = Config.WeaponLevels.MaxLevel
	if owned then
		if evolved then
			return "EVOLVED", "Pink", "star", false, "Fully evolved. It doesn't get better than this.", nil
		elseif level >= maxLevel and Config.WeaponEvo[id] then
			local c, g = Util.evolveCost(id)
			local can = coins >= c and gems >= g
			local reason = if coins < c then UIKit.shortfall("coins", c) else UIKit.shortfall("gems", g)
			return `EVOLVE  {Util.short(c)} + {g}`, "Pink", "sparkle", can, reason, function()
				Net.get("EvolveWeapon"):FireServer(id)
			end
		elseif level >= maxLevel then
			return "MAX LEVEL", "Gray", "check", false, "This weapon is maxed out.", nil
		end
		local cost = Util.weaponUpgradeCost(id, level)
		return `UPGRADE  {Util.formatNumber(cost)}`, "Green", "hammer", coins >= cost, UIKit.shortfall("coins", cost), function()
			Net.get("UpgradeWeapon"):FireServer(id)
		end
	elseif base.PassKey then
		local pass = Config.GamePasses[base.PassKey]
		if pass and pass.Id ~= 0 then
			return "GET VIP", "Yellow", "crown", true, nil, function()
				MarketplaceService:PromptGamePassPurchase(player, pass.Id)
			end
		end
		return "VIP ONLY", "Yellow", "crown", false, "Comes with the VIP pass.", nil
	end
	return `BUY  {Util.formatNumber(base.Price)}`, "Green", "coin", coins >= base.Price, UIKit.shortfall("coins", base.Price), function()
		Net.get("BuyWeapon"):FireServer(id)
	end
end

----------------------------------------------------------------------
-- weapons page: tiles (left) + detail (right)
----------------------------------------------------------------------
local function tileStatus(id)
	local refs = tiles[id]
	local owned, level, evolved = weaponState(id)
	local base = Config.Weapons[id]
	local data = State.data
	refs.chip.Visible = not owned
	refs.levelTag.Visible = owned
	if owned then
		refs.levelTag.Label.Text = if evolved then "EVOLVED" else `LV {level}`
		refs.levelTag.Label.TextColor3 = if evolved then T.Accent.Pink else T.Accent.Cyan
	elseif base.PassKey then
		refs.chip.Label.Text = "VIP"
		refs.chip.Label.TextColor3 = T.Accent.Yellow
	else
		local can = data ~= nil and data.coins >= base.Price
		refs.chip.Label.Text = Util.short(base.Price)
		refs.chip.Label.TextColor3 = if can then T.Coin else T.TextDim
	end
	refs.dim.Visible = not owned
	refs.stroke.Color = if selected == id then T.Selected elseif evolved then T.Accent.Pink else T.Ink
	refs.stroke.Thickness = if selected == id then 4 else 3
	-- a dot when an owned weapon can be upgraded / evolved right now
	local _, _, _, enabled = weaponAction(id)
	refs.ready.Visible = owned and enabled == true
	Preview.weapon(refs.vp, id, { evolved = evolved, skin = if owned then player:GetAttribute("WeaponSkin") else nil })
end

local renderDetail

local function buildTile(parent, id)
	local def = Config.Weapons[id]
	local card = create("TextButton", {
		Name = id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = T.Raised,
		LayoutOrder = def.Order,
		SelectionImageObject = UIKit.SelectionRing,
		Parent = parent,
	})
	UIKit.corner(card, T.Radius.L)
	local stroke = UIKit.stroke(card, 3, T.Ink, true)
	UIKit.shade(card, 0.12)
	local well = create("Frame", { BackgroundColor3 = Color3.new(1, 1, 1), Position = UDim2.fromOffset(6, 6), Size = UDim2.new(1, -12, 0, 74), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.M)
	create("UIGradient", { Rotation = 90, Color = ColorSequence.new(def.Color:Lerp(T.Raised, 0.35), def.Color:Lerp(T.Base, 0.55)), Parent = well })
	local vp = create("ViewportFrame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Ambient = Color3.fromRGB(190, 180, 210), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-0.6, -1, -0.4), ZIndex = 3, Parent = well })
	local dim = create("Frame", { BackgroundColor3 = T.Ink, BackgroundTransparency = 0.45, Size = UDim2.fromScale(1, 1), ZIndex = 4, Parent = well })
	UIKit.corner(dim, T.Radius.M)
	-- two lines for long names: shrinking them to fit one line made them unreadable on phones
	UIKit.label(card, def.Name, { style = "heading", size = UDim2.new(1, -10, 0, 32), pos = UDim2.fromOffset(5, 82), max = 15, z = 2, wrap = true })
	local chip = UIKit.chip(card, "coin", "", { size = UDim2.new(1, -16, 0, 26), pos = UDim2.new(0.5, 0, 1, -32), anchor = Vector2.new(0.5, 0), font = T.Font.Display, max = 16, z = 3, alignX = "Center" })
	chip.Name = "Price"
	local levelTag = UIKit.chip(card, nil, "", { size = UDim2.new(1, -16, 0, 26), pos = UDim2.new(0.5, 0, 1, -32), anchor = Vector2.new(0.5, 0), font = T.Font.Display, max = 16, z = 3 })
	levelTag.Name = "Level"
	local ready = create("Frame", { Name = "Ready", BackgroundColor3 = T.Success, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(1, -8, 0, 8), Size = UDim2.fromOffset(16, 16), ZIndex = 6, Visible = false, Parent = card })
	UIKit.corner(ready, "full")
	UIKit.stroke(ready, 2, T.Ink, true)
	local scale = create("UIScale", { Parent = card })
	card.MouseEnter:Connect(function()
		if UIKit.inputMode() ~= "Touch" then
			UIKit.tween(scale, T.Motion.Fast, { Scale = 1.04 })
		end
	end)
	card.MouseLeave:Connect(function()
		UIKit.tween(scale, T.Motion.Fast, { Scale = 1 })
	end)
	card.Activated:Connect(function()
		if selected ~= id then
			UIKit.click()
			local prev = selected
			selected = id
			if tiles[prev] then
				tileStatus(prev)
			end
			tileStatus(id)
			renderDetail()
		end
	end)
	tiles[id] = { card = card, stroke = stroke, vp = vp, dim = dim, chip = chip, levelTag = levelTag, ready = ready }
end

local function statBar(parent, y, label, color)
	UIKit.label(parent, label, { style = "micro", size = UDim2.fromOffset(140, 17), pos = UDim2.fromOffset(0, y), alignX = "Left", max = 16 })
	local value = UIKit.label(parent, "", { style = "number", font = T.Font.Display, size = UDim2.fromOffset(120, 18), pos = UDim2.new(1, 0, 0, y - 1), anchor = Vector2.new(1, 0), alignX = "Right", max = 16, color = color })
	local bar = UIKit.bar(parent, { pos = UDim2.fromOffset(0, y + 18), size = UDim2.new(1, 0, 0, 12), color = color, radius = 6, strokeSize = 2, maxText = 1 })
	bar.label.Visible = false
	return bar, value
end

local function buildDetail(parent)
	local card = UIKit.card(parent, { size = UDim2.new(0, 330, 1, 0), pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0), radius = T.Radius.XL })
	UIKit.padding(card, 14)
	local well = create("Frame", { BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.new(1, 0, 0, 128), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.L)
	detail.wellGrad = create("UIGradient", { Rotation = 90, Parent = well })
	detail.vp = create("ViewportFrame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Ambient = Color3.fromRGB(190, 180, 210), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-0.6, -1, -0.4), ZIndex = 3, Parent = well })
	detail.kind = UIKit.chip(well, nil, "", { size = UDim2.fromOffset(110, 24), pos = UDim2.fromOffset(8, 8), font = T.Font.Display, max = 14, z = 4, bg = T.Ink })
	detail.lock = UIKit.icon(well, "lock", 30, UDim2.new(1, -8, 0, 8), { anchor = Vector2.new(1, 0), z = 4 })
	detail.name = UIKit.label(card, "", { style = "display", size = UDim2.new(1, 0, 0, 28), pos = UDim2.fromOffset(0, 136), alignX = "Left", max = 26, stroke = 2.5 })
	detail.desc = UIKit.label(card, "", { style = "body", size = UDim2.new(1, 0, 0, 38), pos = UDim2.fromOffset(0, 166), alignX = "Left", alignY = "Top", max = 17, wrap = true })
	local stats = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 210), Size = UDim2.new(1, 0, 0, 100), Parent = card })
	detail.dmgBar, detail.dmg = statBar(stats, 0, "DAMAGE", T.Accent.Orange)
	detail.rateBar, detail.rate = statBar(stats, 34, "FIRE RATE", T.Accent.Cyan)
	detail.dpsBar, detail.dps = statBar(stats, 68, "DAMAGE / SEC", T.Accent.Pink)
	-- level pips + what the next level gives
	detail.pips = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 316), Size = UDim2.new(1, 0, 0, 12), Parent = card })
	UIKit.list(detail.pips, { horizontal = true, gap = 3 })
	detail.pipFrames = {}
	for i = 1, Config.WeaponLevels.MaxLevel do
		local pip = create("Frame", { Size = UDim2.new(1 / Config.WeaponLevels.MaxLevel, -3, 1, 0), BackgroundColor3 = T.Base, LayoutOrder = i, Parent = detail.pips })
		UIKit.corner(pip, 3)
		detail.pipFrames[i] = pip
	end
	detail.next = UIKit.label(card, "", { style = "small", size = UDim2.new(1, 0, 0, 20), pos = UDim2.fromOffset(0, 334), alignX = "Left", max = 15, color = T.Success, rich = true })
	detail.button = UIKit.Button(card, "BUY", {
		color = "Green",
		size = UDim2.new(1, 0, 0, 58),
		pos = UDim2.new(0, 0, 1, -58),
		shine = true,
		onClick = function(b)
			if detail.onClick then
				b:SetBusy(true)
				detail.onClick()
				task.delay(1.5, function()
					b:SetBusy(false)
				end)
			end
		end,
	})
	detail.card = card
end

renderDetail = function()
	local id = selected
	local base = Config.Weapons[id]
	if not base or not detail.card then
		return
	end
	local owned, level, evolved = weaponState(id)
	local s = Util.weaponStats(id, level, evolved)
	local color = s.Color or base.Color
	detail.wellGrad.Color = ColorSequence.new(color:Lerp(T.Raised, 0.25), color:Lerp(T.Base, 0.6))
	local model = Preview.weapon(detail.vp, id, { evolved = evolved, skin = if owned then player:GetAttribute("WeaponSkin") else nil, padding = 1.02 })
	if model then
		Preview.spin(detail.vp, 0.8)
	end
	detail.kind.Label.Text = KIND_LABEL[base.Kind] or string.upper(base.Kind)
	detail.lock.Visible = not owned
	detail.name.Text = string.upper(s.Name)
	detail.name.TextColor3 = color
	local evo = Config.WeaponEvo[id]
	detail.desc.Text = if evolved and evo then `{base.Desc}  <font color="#{T.Accent.Pink:ToHex()}">{evo.Desc}</font>` else base.Desc
	detail.desc.RichText = true
	local perHit = s.Damage * (s.Pellets or 1)
	detail.dmg.Text = if s.Pellets then `{fmt(s.Damage)} x{s.Pellets}` else fmt(s.Damage)
	-- sqrt scale: early weapons still read as "some" rather than an empty bar
	detail.dmgBar.set(math.clamp(math.sqrt(perHit / maxDamage), 0.05, 1), true)
	local rate = 1 / math.max(s.Cooldown, 0.01)
	detail.rate.Text = string.format("%.1f/s", rate)
	detail.rateBar.set(math.clamp(math.sqrt(rate / 14), 0.05, 1), true)
	detail.dps.Text = fmt(dps(s))
	detail.dpsBar.set(math.clamp(math.sqrt(dps(s) / maxDps), 0.05, 1), true)
	local maxLevel = Config.WeaponLevels.MaxLevel
	for i, pip in detail.pipFrames do
		pip.BackgroundColor3 = if evolved then T.Accent.Pink elseif owned and i <= level then T.Accent.Yellow else T.Base
	end
	detail.pips.Visible = owned
	if not owned then
		detail.next.Text = if base.PassKey then "Part of the VIP pass." else "Buy it to start levelling it up."
		detail.next.TextColor3 = T.TextMuted
	elseif evolved then
		detail.next.Text = `EVOLVED: {evo and evo.Desc or ""}`
		detail.next.TextColor3 = T.Accent.Pink
	elseif level >= maxLevel then
		detail.next.Text = if evo then `EVOLVE: {evo.Name}  •  {evo.Desc}` else "Max level!"
		detail.next.TextColor3 = T.Accent.Pink
	else
		local n = Util.weaponStats(id, level + 1, false)
		detail.next.Text = `LV {level + 1}:  {fmt(dps(s))} → <b>{fmt(dps(n))}</b> damage / sec`
		detail.next.TextColor3 = T.Success
	end
	local text, btnColor, icon, enabled, reason, onClick = weaponAction(id)
	local _ = icon
	detail.button:SetText(text):SetColor(btnColor):SetEnabled(enabled, reason)
	detail.onClick = onClick
end

local function buildWeapons(page)
	local grid = create("ScrollingFrame", {
		Name = "Grid",
		Size = UDim2.new(1, -344, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent.Yellow,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = page,
	})
	UIKit.grid(grid, UDim2.fromOffset(126, 150), 10)
	UIKit.padding(grid, 0, { top = 4, left = 4, right = 8, bottom = 8 })
	for _, id in Util.sortedKeys(Config.Weapons) do
		buildTile(grid, id)
	end
	buildDetail(page)
end

----------------------------------------------------------------------
-- upgrades page
----------------------------------------------------------------------
local function buildUpgrades(page)
	local list = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = page })
	UIKit.list(list, { gap = 12 })
	for _, id in Util.sortedKeys(Config.Upgrades) do
		local def = Config.Upgrades[id]
		local row = UIKit.card(list, { size = UDim2.new(1, -8, 0, 110), order = def.Order, radius = T.Radius.XL })
		local well = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0.5, 0), Size = UDim2.fromOffset(76, 76), ZIndex = 2, Parent = row })
		UIKit.corner(well, T.Radius.L)
		UIKit.stroke(well, 2, T.Accent.Pink, true)
		UIKit.icon(well, def.Icon, UDim2.fromScale(0.66, 0.66), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
		UIKit.label(row, string.upper(def.Name), { style = "display", size = UDim2.new(0.6, -110, 0, 28), pos = UDim2.fromOffset(106, 14), alignX = "Left", max = 24, z = 2, color = T.Accent.Yellow })
		UIKit.label(row, def.Desc, { style = "body", size = UDim2.new(0.6, -110, 0, 22), pos = UDim2.fromOffset(106, 46), alignX = "Left", max = 18, z = 2 })
		local segs = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(106, 76), Size = UDim2.new(0.6, -110, 0, 14), Parent = row })
		UIKit.list(segs, { horizontal = true, gap = 4 })
		local segFrames = {}
		for i = 1, def.MaxLevel do
			local seg = create("Frame", { Size = UDim2.new(1 / def.MaxLevel, -4, 1, 0), BackgroundColor3 = T.Base, LayoutOrder = i, Parent = segs })
			UIKit.corner(seg, 4)
			segFrames[i] = seg
		end
		local levelLabel = UIKit.label(row, "", { style = "display", size = UDim2.new(0.38, -24, 0, 22), pos = UDim2.new(1, -16, 0, 12), anchor = Vector2.new(1, 0), max = 18, z = 2, color = T.Info })
		local btn = UIKit.Button(row, "...", {
			color = "Green",
			size = UDim2.new(0.38, -24, 0, 56),
			pos = UDim2.new(1, -16, 1, -66),
			anchor = Vector2.new(1, 0),
			icon = "coin",
			z = 3,
			onClick = function(b)
				b:SetBusy(true)
				Net.get("BuyUpgrade"):FireServer(id)
				task.delay(1.5, function()
					b:SetBusy(false)
				end)
			end,
		})
		upgradeRows[id] = { segs = segFrames, level = levelLabel, button = btn }
	end
end

local function renderUpgrades()
	local data = State.data
	for id, r in upgradeRows do
		local def = Config.Upgrades[id]
		local level = if data then data.upgrades[id] or 0 else 0
		for i, seg in r.segs do
			seg.BackgroundColor3 = if i <= level then T.Accent.Pink else T.Base
		end
		r.level.Text = `LV {level} / {def.MaxLevel}`
		if level >= def.MaxLevel then
			r.button:SetText("MAXED"):SetIcon(nil):SetColor("Gray"):SetEnabled(false, "Already maxed out.")
		else
			local cost = Util.upgradeCost(def, level)
			r.button:SetText(Util.formatNumber(cost)):SetIcon("coin"):SetColor("Green"):SetEnabled(data ~= nil and data.coins >= cost, UIKit.shortfall("coins", cost))
		end
	end
end

----------------------------------------------------------------------
-- VIP & boosts page (only products the creator actually set up are shown)
----------------------------------------------------------------------
local function priceText(infoType, id)
	local key = tostring(infoType) .. id
	if robuxPrices[key] then
		return "R$ " .. robuxPrices[key]
	end
	task.spawn(function()
		local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, id, infoType)
		if ok and info and info.PriceInRobux then
			robuxPrices[key] = info.PriceInRobux
			if UIKit.isOpen(panel) and currentTab == "Boosts" then
				ShopUI.render()
			end
		end
	end)
	return "R$ ..."
end

local function renderBoosts(page)
	page:ClearAllChildren()
	local grid = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = page })
	UIKit.grid(grid, UDim2.new(0.5, -8, 0, 168), 16)
	local any = false
	local order = 0
	local function card(icon, name, desc, owned, id, isPass, accent)
		any = true
		order += 1
		local f = UIKit.card(grid, { order = order, radius = T.Radius.XL, accent = accent })
		local well = create("Frame", { BackgroundColor3 = T.Base, Position = UDim2.fromOffset(14, 14), Size = UDim2.fromOffset(64, 64), ZIndex = 2, Parent = f })
		UIKit.corner(well, T.Radius.L)
		UIKit.stroke(well, 2, accent, true)
		UIKit.icon(well, icon, UDim2.fromScale(0.7, 0.7), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
		UIKit.label(f, string.upper(name), { style = "display", size = UDim2.new(1, -110, 0, 28), pos = UDim2.fromOffset(92, 16), alignX = "Left", color = accent, max = 24, z = 2 })
		UIKit.label(f, desc, { style = "body", size = UDim2.new(1, -110, 0, 40), pos = UDim2.fromOffset(92, 46), alignX = "Left", alignY = "Top", max = 16, z = 2, wrap = true })
		UIKit.Button(f, if owned then "OWNED" else priceText(if isPass then Enum.InfoType.GamePass else Enum.InfoType.Product, id), {
			color = "Green",
			size = UDim2.new(1, -28, 0, 52),
			pos = UDim2.new(0, 14, 1, -64),
			icon = if owned then "check" else nil,
			z = 3,
			enabled = not owned,
			reason = "You already own this!",
			onClick = function()
				if isPass then
					MarketplaceService:PromptGamePassPurchase(player, id)
				else
					MarketplaceService:PromptProductPurchase(player, id)
				end
			end,
		})
	end
	for _, key in { "VIP", "DoubleCoins" } do
		local pass = Config.GamePasses[key]
		if pass.Id ~= 0 then
			card(pass.Icon, pass.Name, pass.Desc, State.hasPass(key), pass.Id, true, if key == "VIP" then T.Accent.Yellow else T.Accent.Cyan)
		end
	end
	for _, key in { "CoinPack", "GemPack" } do
		local pack = Config.Products[key]
		if pack.Id ~= 0 then
			card(pack.Icon, pack.Name, pack.Desc, false, pack.Id, false, if key == "GemPack" then T.Gem else T.Coin)
		end
	end
	if not any then
		local empty = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = page })
		grid:Destroy()
		UIKit.icon(empty, "crown", 72, UDim2.new(0.5, 0, 0.32, 0), { anchor = Vector2.new(0.5, 0.5), color = T.TextDim })
		UIKit.label(empty, "VIP + BOOSTS ARE COMING SOON", { style = "display", size = UDim2.new(1, 0, 0, 30), pos = UDim2.new(0, 0, 0.32, 54), color = T.TextMuted, max = 26 })
		UIKit.label(empty, "Keep grinding, bestie. Coins and gems drop in every match.", { style = "body", size = UDim2.new(1, 0, 0, 22), pos = UDim2.new(0, 0, 0.32, 90), color = T.TextDim })
	end
	boosts.rendered = true
end

----------------------------------------------------------------------
-- panel
----------------------------------------------------------------------
function ShopUI.render()
	if not panel then
		return
	end
	for name, page in pages do
		page.Visible = name == currentTab
	end
	if currentTab == "Weapons" then
		for id in tiles do
			tileStatus(id)
		end
		renderDetail()
	elseif currentTab == "Upgrades" then
		renderUpgrades()
	else
		renderBoosts(pages.Boosts)
	end
	-- badges: something to buy / upgrade on each tab
	local weaponsReady = 0
	for id in Config.Weapons do
		local _, _, _, enabled = weaponAction(id)
		if enabled and (weaponState(id)) then
			weaponsReady += 1
		end
	end
	tabs.setBadge("Weapons", weaponsReady)
end

function ShopUI.setTab(name)
	currentTab = name
	if tabs.selected ~= name then
		tabs.select(name, true)
	end
	ShopUI.render()
end

function ShopUI.open(tab)
	if tab then
		currentTab = tab
		tabs.select(tab, true)
	end
	UIKit.open(panel)
	ShopUI.render()
end

function ShopUI.init()
	computeMaxima()
	local content
	panel, content, panelObj = UIKit.panel("ShopPanel", "SHOP", UDim2.fromOffset(960, 620), { icon = "bag", accent = "Yellow", currency = { "coins", "gems" } })
	tabs = UIKit.tabs(content, {
		{ id = "Weapons", text = "WEAPONS + FORGE", icon = "sword" },
		{ id = "Upgrades", text = "UPGRADES", icon = "hammer" },
		{ id = "Boosts", text = "VIP + BOOSTS", icon = "crown" },
	}, {
		accent = "Pink",
		onChange = function(id)
			ShopUI.setTab(id)
		end,
	})
	panelObj.setTabs(tabs)
	tabs.select(currentTab, true)
	for _, name in { "Weapons", "Upgrades", "Boosts" } do
		pages[name] = create("Frame", { Name = name, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 60), Size = UDim2.new(1, 0, 1, -60), Visible = false, Parent = content })
	end
	buildWeapons(pages.Weapons)
	buildUpgrades(pages.Upgrades)

	local function refresh()
		if UIKit.isOpen(panel) then
			ShopUI.render()
		end
	end
	State.DataChanged:Connect(refresh)
	player:GetAttributeChangedSignal("Pass_VIP"):Connect(refresh)
	player:GetAttributeChangedSignal("Pass_DoubleCoins"):Connect(refresh)
	player:GetAttributeChangedSignal("WeaponSkin"):Connect(refresh)
end

return ShopUI
