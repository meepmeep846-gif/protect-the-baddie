-- Shop panel: Weapons | Upgrades | VIP & Boosts. Buying just sends a request; the server decides.
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local WeaponModels = require(Shared.WeaponModels)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)

local ShopUI = {}

local player = Players.LocalPlayer
local C = UIKit.C
local create = UIKit.create

local panel, content, list
local tabButtons = {}
local currentTab = "Weapons"
local robuxPrices = {}
local previews = {} -- spinning 3D weapon models on the weapon cards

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

local function clear()
	previews = {}
	for _, c in list:GetChildren() do
		if not c:IsA("UIGridLayout") and not c:IsA("UIListLayout") and not c:IsA("UIPadding") then
			c:Destroy()
		end
	end
	for _, c in list:GetChildren() do
		if c:IsA("UIGridLayout") or c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
end

local function priceText(infoType, id)
	if id == 0 then
		return "SET ID IN CONFIG"
	end
	local key = tostring(infoType) .. id
	if robuxPrices[key] then
		return "R$ " .. robuxPrices[key]
	end
	task.spawn(function()
		local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, id, infoType)
		if ok and info and info.PriceInRobux then
			robuxPrices[key] = info.PriceInRobux
			if panel.Visible and currentTab == "Boosts" then
				ShopUI.render()
			end
		end
	end)
	return "R$ BUY"
end

local function card(order, accent)
	local f = create("Frame", { BackgroundColor3 = C.PanelLight, LayoutOrder = order, Parent = list })
	UIKit.corner(f, 16)
	UIKit.stroke(f, 3, accent, true)
	return f
end

local function weaponPreview(parent, id, order, opts)
	local vp = create("ViewportFrame", {
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 98),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.25,
		Ambient = Color3.fromRGB(175, 170, 195),
		LightColor = Color3.new(1, 1, 1),
		LightDirection = Vector3.new(-0.6, -1, -0.4),
		Parent = parent,
	})
	UIKit.corner(vp, 12)
	local ok, model = pcall(WeaponModels.preview, id, opts)
	if not ok then
		return
	end
	local cf, size = model:GetBoundingBox()
	local center = cf.Position
	model.PrimaryPart = nil
	model.WorldPivot = CFrame.new(center)
	model.Parent = vp
	local cam = Instance.new("Camera")
	cam.FieldOfView = 32
	local dist = math.max(size.X, size.Y, size.Z) / (2 * math.tan(math.rad(16))) * 1.1
	cam.CFrame = CFrame.lookAt(center + Vector3.new(dist, dist * 0.18, 0), center)
	cam.Parent = vp
	vp.CurrentCamera = cam
	table.insert(previews, { model = model, center = center, phase = order * 0.7, card = parent })
end

local function statsText(def)
	local kind = KIND_LABEL[def.Kind] or string.upper(def.Kind)
	if def.Kind == "Spread" then
		return `DMG {def.Damage} x{def.Pellets}  •  {def.Cooldown}s\n{math.floor(def.Damage * def.Pellets / def.Cooldown)} DPS  •  {kind}`
	elseif def.Kind == "Chain" then
		return `DMG {def.Damage}  •  {def.Chains} jumps\n{kind}`
	elseif def.Kind == "Boomerang" then
		return `DMG {def.Damage} x2  •  {def.Cooldown}s\nhits on the way back  •  {kind}`
	elseif def.Kind == "Cone" then
		return `DMG {def.Damage}  •  every {def.Cooldown}s\n{math.floor(def.Damage / def.Cooldown)} DPS to ALL  •  {kind}`
	end
	return `DMG {def.Damage}  •  {def.Cooldown}s\n{math.floor(def.Damage / def.Cooldown)} DPS  •  {kind}`
end

local function levelPips(parent, level, maxLevel, evolved, y)
	local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(8, y), Size = UDim2.new(1, -16, 0, 20), Parent = parent })
	UIKit.title(row, if evolved then "EVO" else `Lv {level}`, { size = UDim2.fromOffset(48, 20), alignX = Enum.TextXAlignment.Left, color = if evolved then C.Pink else C.Cyan, maxSize = 18, strokeSize = 2 })
	local pips = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(50, 4), Size = UDim2.new(1, -50, 0, 12), Parent = row })
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 2), Parent = pips })
	for i = 1, maxLevel do
		local pip = create("Frame", {
			Size = UDim2.new(1 / maxLevel, -2, 1, 0),
			BackgroundColor3 = if evolved then C.Pink elseif i <= level then C.Yellow else C.Dark,
			Parent = pips,
		})
		UIKit.corner(pip, 3)
	end
	return row
end

local function renderWeapons(data)
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(196, 336),
		CellPadding = UDim2.fromOffset(10, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = list,
	})
	local skin = player:GetAttribute("WeaponSkin")
	for _, id in Util.sortedKeys(Config.Weapons) do
		local base = Config.Weapons[id]
		local owned = if base.PassKey then State.hasPass(base.PassKey) else (data and data.weapons[id] == true)
		local level = if data and data.weaponLevels then data.weaponLevels[id] or 1 else 1
		local evolved = data and data.evolved and data.evolved[id] == true
		local def = Util.weaponStats(id, level, evolved)
		local maxLevel = Config.WeaponLevels.MaxLevel
		local f = card(base.Order, if evolved then C.Pink else base.Color)
		weaponPreview(f, id, base.Order, { evolved = evolved, skin = if owned then skin else nil })
		UIKit.title(f, def.Name, { size = UDim2.new(1, -16, 0, 28), pos = UDim2.fromOffset(8, 110), color = def.Color, maxSize = 24, strokeSize = 2 })
		UIKit.text(f, base.Desc, { size = UDim2.new(1, -16, 0, 34), pos = UDim2.fromOffset(8, 138), color = C.White, maxSize = 16 })
		UIKit.text(f, statsText(def), {
			size = UDim2.new(1, -16, 0, 36),
			pos = UDim2.fromOffset(8, 174),
			color = C.Cyan,
			maxSize = 15,
		})
		if owned then
			levelPips(f, level, maxLevel, evolved, 214)
			local evo = Config.WeaponEvo[id]
			if evolved then
				UIKit.text(f, evo and evo.Desc or "", { size = UDim2.new(1, -16, 0, 22), pos = UDim2.fromOffset(8, 238), color = C.Pink, maxSize = 16 })
			elseif level >= maxLevel and evo then
				UIKit.text(f, `EVOLVE: {evo.Desc}`, { size = UDim2.new(1, -16, 0, 22), pos = UDim2.fromOffset(8, 238), color = C.Pink, maxSize = 15 })
			else
				UIKit.text(f, `Next: +{math.floor(Config.WeaponLevels.DamagePerLevel * 100)}% dmg, faster`, { size = UDim2.new(1, -16, 0, 22), pos = UDim2.fromOffset(8, 238), color = C.Gray, maxSize = 15 })
			end
		end
		local btnText, btnColor, disabled, icon, onClick
		if owned then
			if evolved then
				btnText, btnColor, disabled, icon = "EVOLVED", "Pink", true, "star"
			elseif level >= maxLevel then
				local coins, gems = Util.evolveCost(id)
				local can = data and data.coins >= coins and (data.gems or 0) >= gems
				btnText, btnColor, disabled, icon = `{Util.short(coins)} + {gems}`, if can then "Pink" else "Orange", false, "sparkle"
				onClick = function()
					Net.get("EvolveWeapon"):FireServer(id)
				end
			else
				local cost = Util.weaponUpgradeCost(id, level)
				local affordable = data and data.coins >= cost
				btnText, btnColor, disabled, icon = Util.formatNumber(cost), if affordable then "Green" else "Orange", false, "hammer"
				onClick = function()
					Net.get("UpgradeWeapon"):FireServer(id)
				end
			end
		elseif base.PassKey then
			btnText, btnColor, disabled, icon = "VIP ONLY", "Yellow", false, "crown"
			onClick = function()
				ShopUI.setTab("Boosts")
			end
		else
			local affordable = data and data.coins >= base.Price
			btnText, btnColor, disabled, icon = Util.formatNumber(base.Price), if affordable then "Green" else "Orange", false, "coin"
			onClick = function()
				Net.get("BuyWeapon"):FireServer(id)
			end
		end
		local btn = UIKit.button(f, btnText, btnColor, UDim2.new(1, -20, 0, 50), UDim2.new(0, 10, 1, -60), onClick or function() end, { icon = icon, maxText = 24 })
		btn:SetAttribute("Disabled", disabled)
		if not owned and not base.PassKey then
			UIKit.title(f, "BUY", { size = UDim2.fromOffset(60, 22), pos = UDim2.new(1, -70, 1, -84), color = C.Green, maxSize = 18 })
		elseif owned and not evolved and level < maxLevel then
			UIKit.title(f, "UPGRADE", { size = UDim2.fromOffset(90, 22), pos = UDim2.new(1, -100, 1, -84), color = C.Green, maxSize = 18 })
		elseif owned and not evolved then
			UIKit.title(f, "EVOLVE!", { size = UDim2.fromOffset(90, 22), pos = UDim2.new(1, -100, 1, -84), color = C.Pink, maxSize = 18 })
		end
		-- hovering a card makes its weapon spin faster
		f.MouseEnter:Connect(function()
			f:SetAttribute("Hot", true)
		end)
		f.MouseLeave:Connect(function()
			f:SetAttribute("Hot", nil)
		end)
	end
end

local function renderUpgrades(data)
	create("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	for _, id in Util.sortedKeys(Config.Upgrades) do
		local def = Config.Upgrades[id]
		local level = if data then data.upgrades[id] or 0 else 0
		local f = card(def.Order, C.Pink)
		f.Size = UDim2.new(1, -12, 0, 104)
		UIKit.icon(f, def.Icon, 34, UDim2.fromOffset(12, 8), { z = 2 })
		UIKit.title(f, def.Name, {
			size = UDim2.new(0.6, -46, 0, 34),
			pos = UDim2.fromOffset(54, 8),
			alignX = Enum.TextXAlignment.Left,
			color = C.Yellow,
			maxSize = 28,
		})
		UIKit.text(f, def.Desc, {
			size = UDim2.new(0.62, 0, 0, 24),
			pos = UDim2.fromOffset(14, 44),
			alignX = Enum.TextXAlignment.Left,
			maxSize = 20,
		})
		local bar = create("Frame", {
			Position = UDim2.fromOffset(14, 76),
			Size = UDim2.new(0.62, 0, 0, 16),
			BackgroundTransparency = 1,
			Parent = f,
		})
		create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4), Parent = bar })
		for i = 1, def.MaxLevel do
			local seg = create("Frame", {
				Size = UDim2.new(1 / def.MaxLevel, -4, 1, 0),
				BackgroundColor3 = if i <= level then C.Pink else C.Dark,
				Parent = bar,
			})
			UIKit.corner(seg, 4)
		end
		local maxed = level >= def.MaxLevel
		local cost = Util.upgradeCost(def, level)
		local affordable = data and data.coins >= cost
		local btn = UIKit.button(
			f,
			if maxed then "MAXED" else Util.formatNumber(cost),
			if maxed then "Gray" elseif affordable then "Green" else "Orange",
			UDim2.new(0.3, 0, 0, 60),
			UDim2.new(0.68, 0, 0.5, -30),
			function()
				Net.get("BuyUpgrade"):FireServer(id)
			end,
			{ icon = if maxed then nil else "coin" }
		)
		btn:SetAttribute("Disabled", maxed)
		UIKit.text(f, `Lv {level}/{def.MaxLevel}`, {
			size = UDim2.new(0.3, 0, 0, 22),
			pos = UDim2.new(0.68, 0, 1, -24),
			color = C.Cyan,
			maxSize = 18,
		})
	end
end

local function renderBoosts()
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(300, 150),
		CellPadding = UDim2.fromOffset(12, 12),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = list,
	})
	local order = 0
	local function boostCard(icon, name, desc, owned, id, isPass)
		order += 1
		local f = card(order, C.Yellow)
		UIKit.icon(f, icon, 36, UDim2.fromOffset(10, 8), { z = 2 })
		UIKit.title(f, name, { size = UDim2.new(1, -60, 0, 34), pos = UDim2.fromOffset(52, 8), color = C.Yellow, maxSize = 28, alignX = Enum.TextXAlignment.Left })
		UIKit.text(f, desc, { size = UDim2.new(1, -16, 0, 40), pos = UDim2.fromOffset(8, 44), maxSize = 18 })
		local text = if owned then "OWNED" else priceText(if isPass then Enum.InfoType.GamePass else Enum.InfoType.Product, id)
		local btn = UIKit.button(f, text, if owned then "Gray" elseif id == 0 then "Purple" else "Green", UDim2.new(1, -20, 0, 48), UDim2.new(0, 10, 1, -56), function()
			if id == 0 then
				UIKit.toast("Creator: put your ID in ReplicatedStorage > Shared > Config", "Purple")
				return
			end
			if isPass then
				MarketplaceService:PromptGamePassPurchase(player, id)
			else
				MarketplaceService:PromptProductPurchase(player, id)
			end
		end)
		btn:SetAttribute("Disabled", owned)
	end
	for _, key in { "DoubleCoins", "VIP" } do
		local pass = Config.GamePasses[key]
		boostCard(pass.Icon, pass.Name, pass.Desc, State.hasPass(key), pass.Id, true)
	end
	local pack = Config.Products.CoinPack
	boostCard(pack.Icon, pack.Name, pack.Desc, false, pack.Id, false)
	local gemPack = Config.Products.GemPack
	boostCard(gemPack.Icon, gemPack.Name, gemPack.Desc, false, gemPack.Id, false)
	local revive = Config.Products.ReviveBaddie
	order += 1
	local f = card(order, C.Pink)
	UIKit.icon(f, revive.Icon, 36, UDim2.fromOffset(10, 8), { z = 2 })
	UIKit.title(f, revive.Name, { size = UDim2.new(1, -60, 0, 34), pos = UDim2.fromOffset(52, 8), color = C.Pink, maxSize = 28, alignX = Enum.TextXAlignment.Left })
	UIKit.text(f, "Pops up when the Baddie falls mid-run. " .. revive.Desc, { size = UDim2.new(1, -16, 0, 70), pos = UDim2.fromOffset(8, 48), maxSize = 18 })
end

function ShopUI.render()
	if not panel then
		return
	end
	clear()
	local data = State.data
	if currentTab == "Weapons" then
		renderWeapons(data)
	elseif currentTab == "Upgrades" then
		renderUpgrades(data)
	else
		renderBoosts()
	end
	for name, btn in tabButtons do
		UIKit.setButton(btn, btn:GetAttribute("Caption"), if name == currentTab then "Pink" else "PanelLight", false)
	end
	if data then
		UIKit.getPanel(panel).setTitle(`SHOP  •  {Util.formatNumber(data.coins)} COINS  •  {Util.formatNumber(data.gems or 0)} GEMS`)
	end
end

function ShopUI.setTab(name)
	currentTab = name
	list.CanvasPosition = Vector2.zero
	ShopUI.render()
end

function ShopUI.open(tab)
	if tab then
		currentTab = tab
	end
	UIKit.open(panel)
	ShopUI.render()
end

function ShopUI.init()
	panel, content = UIKit.panel("ShopPanel", "SHOP", UDim2.fromOffset(860, 560), { icon = "bag", accent = "Yellow" })
	local tabs = create("Frame", { Size = UDim2.new(1, 0, 0, 48), BackgroundTransparency = 1, Parent = content })
	for i, info in { { "Weapons", "WEAPONS + FORGE" }, { "Upgrades", "UPGRADES" }, { "Boosts", "VIP & BOOSTS" } } do
		local name = info[1]
		local btn = UIKit.button(tabs, info[2], "PanelLight", UDim2.new(1 / 3, -8, 1, 0), UDim2.new((i - 1) / 3, 4, 0, 0), function()
			ShopUI.setTab(name)
		end, { maxText = 24 })
		btn:SetAttribute("Caption", info[2])
		tabButtons[name] = btn
	end
	list = create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 1, -58),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.Pink,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	create("UIPadding", {
		PaddingTop = UDim.new(0, 4),
		PaddingLeft = UDim.new(0, 4),
		PaddingRight = UDim.new(0, 4),
		PaddingBottom = UDim.new(0, 8),
		Parent = list,
	})
	State.DataChanged:Connect(function()
		if panel.Visible then
			ShopUI.render()
		end
	end)
	local spin = 0
	RunService.RenderStepped:Connect(function(dt)
		if not panel.Visible or #previews == 0 then
			return
		end
		spin += dt
		for _, pv in previews do
			local hot = pv.card:GetAttribute("Hot")
			pv.phase += dt * (if hot then 3.2 else 0.7)
			pv.model:PivotTo(CFrame.new(pv.center) * CFrame.Angles(0, pv.phase, 0) * CFrame.Angles(0, 0, math.sin(spin * 1.3 + pv.phase) * 0.06))
		end
	end)
	player:GetAttributeChangedSignal("Pass_VIP"):Connect(function()
		if panel.Visible then
			ShopUI.render()
		end
	end)
	player:GetAttributeChangedSignal("Pass_DoubleCoins"):Connect(function()
		if panel.Visible then
			ShopUI.render()
		end
	end)
end

return ShopUI
