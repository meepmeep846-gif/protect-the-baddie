-- GLAM GACHA: buy crates with coins / gems and watch the reel spin, then equip what you got in
-- the COLLECTION tab (weapon skins, trails, kill effects). The server picks the prize; the reel
-- is built around it so the animation always lands on the real result.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)

local CratesUI = {}

local player = Players.LocalPlayer
local C = UIKit.C
local create = UIKit.create

local panel, content, list
local tabButtons = {}
local tab = "Crates"
local overlay, reelClip, reelStrip, overlayTitle, resultCard, resultName, resultRarity, resultNote, okBtn, waitingCrate
local opening = false

local KIND_ICON = { Skin = "sword", Trail = "dash", Effect = "sparkle" }
local KIND_LABEL = { Skin = "WEAPON SKIN", Trail = "TRAIL", Effect = "KILL EFFECT" }

local function rarityColor(r)
	local def = Config.Rarities[r]
	return if def then def.Color else C.Gray
end

local function clearList()
	for _, c in list:GetChildren() do
		if not c:IsA("UIPadding") then
			c:Destroy()
		end
	end
end

-- a little item tile (used by the reel, the result card and the collection)
local function itemTile(parent, itemId, size, props)
	props = props or {}
	local def = Config.Cosmetics[itemId]
	local color = rarityColor(def and def.Rarity)
	local f = create("Frame", {
		Size = size,
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		BackgroundColor3 = color:Lerp(C.Ink, 0.45),
		LayoutOrder = props.order or 0,
		ZIndex = props.z or 1,
		Parent = parent,
	})
	UIKit.corner(f, 14)
	UIKit.stroke(f, 3, color, true)
	create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(150, 140, 170)), Parent = f })
	if def then
		local swatch = create("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.08, 0), Size = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = def.A, ZIndex = (props.z or 1) + 1, Parent = f })
		create("UIAspectRatioConstraint", { Parent = swatch })
		UIKit.corner(swatch, "full")
		UIKit.stroke(swatch, 3, def.B, true)
		if def.Special == "Rainbow" then
			create("UIGradient", {
				Color = ColorSequence.new({
					ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 80)),
					ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 230, 80)),
					ColorSequenceKeypoint.new(0.66, Color3.fromRGB(80, 220, 255)),
					ColorSequenceKeypoint.new(1, Color3.fromRGB(220, 80, 255)),
				}),
				Parent = swatch,
			})
		end
		UIKit.icon(swatch, KIND_ICON[def.Kind] or "sparkle", UDim2.fromScale(0.6, 0.6), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = (props.z or 1) + 2, color = def.B })
		UIKit.title(f, def.Name, { size = UDim2.new(1, -8, 0.2, 0), pos = UDim2.new(0, 4, 0.62, 0), z = (props.z or 1) + 2, maxSize = props.maxText or 18 })
		UIKit.text(f, Config.Rarities[def.Rarity].Name, { size = UDim2.new(1, -8, 0.14, 0), pos = UDim2.new(0, 4, 0.82, 0), color = color, z = (props.z or 1) + 2, maxSize = 14 })
	end
	return f
end

----------------------------------------------------------------------
-- crates tab
----------------------------------------------------------------------
local function priceOf(crate)
	if crate.Gems then
		return crate.Gems, "gem"
	end
	return crate.Coins, "coin"
end

local function renderCrates(data)
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	for i, crateId in Util.sortedKeys(Config.Crates) do
		local crate = Config.Crates[crateId]
		local f = create("Frame", { Size = UDim2.fromOffset(262, 380), BackgroundColor3 = crate.Color:Lerp(C.Panel, 0.6), LayoutOrder = i, Parent = list })
		UIKit.corner(f, 18)
		UIKit.stroke(f, 4, crate.Color, true)
		create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(160, 150, 190)), Parent = f })
		UIKit.icon(f, "crate", 110, UDim2.new(0.5, 0, 0, 12), { anchor = Vector2.new(0.5, 0), z = 3, color = crate.Color })
		UIKit.title(f, crate.Name, { size = UDim2.new(1, -16, 0, 32), pos = UDim2.fromOffset(8, 128), color = C.White, maxSize = 28 })
		local odds = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(20, 166), Size = UDim2.new(1, -40, 0, 120), Parent = f })
		create("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = odds })
		local total = 0
		for _, w in crate.Odds do
			total += w
		end
		for k, rarity in Config.RarityOrder do
			local w = crate.Odds[rarity]
			if w then
				local row = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), LayoutOrder = k, Parent = odds })
				UIKit.title(row, Config.Rarities[rarity].Name, { size = UDim2.new(0.6, 0, 1, 0), alignX = Enum.TextXAlignment.Left, color = rarityColor(rarity), maxSize = 18, strokeSize = 2 })
				UIKit.text(row, string.format("%g%%", math.floor(w / total * 1000 + 0.5) / 10), { size = UDim2.new(0.4, 0, 1, 0), pos = UDim2.fromScale(0.6, 0), alignX = Enum.TextXAlignment.Right, maxSize = 18 })
			end
		end
		local price, picon = priceOf(crate)
		local have = if picon == "gem" then (data and data.gems or 0) else (data and data.coins or 0)
		local affordable = have >= price
		UIKit.button(f, `OPEN  {Util.formatNumber(price)}`, if affordable then "Green" else "Orange", UDim2.new(1, -24, 0, 58), UDim2.new(0, 12, 1, -70), function()
			if opening then
				return
			end
			if not affordable then
				UIKit.toast(if picon == "gem" then `You need {price} gems! Elites, bosses + quests drop them.` else `You need {Util.formatNumber(price)} coins!`, "Red", picon)
				Sound.play("BonkAlt", 0.3, 1.5)
				return
			end
			CratesUI.beginOpening(crateId)
		end, { icon = picon, shine = affordable, maxText = 26 })
	end
	local pity = Config.CratePity - (data and data.pity or 0)
	UIKit.text(content, `Guaranteed LEGENDARY+ within {math.max(1, pity)} more Glam / Mythic crates  •  Duplicates turn into coins`, {
		name = "PityNote",
		size = UDim2.new(1, 0, 0, 24),
		pos = UDim2.new(0, 0, 1, -24),
		color = C.Yellow,
		maxSize = 18,
	})
end

----------------------------------------------------------------------
-- collection tab
----------------------------------------------------------------------
local function renderCollection(data)
	create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	local order = 0
	for _, kind in { "Skin", "Trail", "Effect" } do
		order += 1
		UIKit.title(list, KIND_LABEL[kind] .. "S", { size = UDim2.new(1, -10, 0, 30), order = order, alignX = Enum.TextXAlignment.Left, color = C.Cyan, maxSize = 26 })
		order += 1
		local grid = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -10, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order, Parent = list })
		create("UIGridLayout", { CellSize = UDim2.fromOffset(150, 176), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
		local equipped = data and data.equipped and data.equipped[kind] or ""
		-- "none" tile
		local none = create("Frame", { BackgroundColor3 = C.Ink, LayoutOrder = 0, Parent = grid })
		UIKit.corner(none, 14)
		UIKit.stroke(none, 3, if equipped == "" then C.Green else C.Gray, true)
		UIKit.title(none, "NONE", { size = UDim2.new(1, -10, 0, 40), pos = UDim2.fromOffset(5, 40), color = C.Gray, maxSize = 28 })
		local nb = UIKit.button(none, if equipped == "" then "ON" else "USE", if equipped == "" then "Gray" else "Purple", UDim2.new(1, -16, 0, 40), UDim2.new(0, 8, 1, -48), function()
			Net.get("EquipCosmetic"):FireServer(kind, "")
		end, { maxText = 20 })
		nb:SetAttribute("Disabled", equipped == "")
		local ids = {}
		for id, def in Config.Cosmetics do
			if def.Kind == kind then
				table.insert(ids, id)
			end
		end
		table.sort(ids, function(a, b)
			local ra, rb = Config.Rarities[Config.Cosmetics[a].Rarity].Order, Config.Rarities[Config.Cosmetics[b].Rarity].Order
			if ra == rb then
				return a < b
			end
			return ra < rb
		end)
		for i, id in ids do
			local have = data and data.cosmetics and data.cosmetics[id]
			local tile = itemTile(grid, id, UDim2.fromOffset(150, 176), { order = i, maxText = 16 })
			if have then
				local on = equipped == id
				local b = UIKit.button(tile, if on then "EQUIPPED" else "EQUIP", if on then "Green" else "Purple", UDim2.new(1, -16, 0, 34), UDim2.new(0, 8, 0, 4), function()
					Net.get("EquipCosmetic"):FireServer(kind, id)
					Sound.play("Equip", 0.4, 1.2)
				end, { maxText = 16, z = 5 })
				b:SetAttribute("Disabled", on)
			else
				-- not owned yet: dim it with a lock
				local shade = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = C.Ink, BackgroundTransparency = 0.35, ZIndex = 8, Parent = tile })
				UIKit.corner(shade, 14)
				UIKit.icon(shade, "lock", 40, UDim2.fromScale(0.5, 0.4), { anchor = Vector2.new(0.5, 0.5), z = 9 })
			end
		end
	end
end

function CratesUI.render()
	if not panel then
		return
	end
	clearList()
	local old = content:FindFirstChild("PityNote")
	if old then
		old:Destroy()
	end
	local data = State.data
	if tab == "Crates" then
		renderCrates(data)
	else
		renderCollection(data)
	end
	for name, btn in tabButtons do
		UIKit.setButton(btn, btn:GetAttribute("Caption"), if name == tab then "Purple" else "PanelLight", false)
	end
	if data then
		UIKit.getPanel(panel).setTitle(`GLAM GACHA  •  {Util.formatNumber(data.gems or 0)} GEMS`)
	end
end

----------------------------------------------------------------------
-- the opening show
----------------------------------------------------------------------
local TILE = 140
local GAP = 10
local WIN_INDEX = 36

local function weightedPick(crate)
	local total = 0
	for _, w in crate.Odds do
		total += w
	end
	local r = math.random() * total
	local rarity = Config.RarityOrder[1]
	for _, rr in Config.RarityOrder do
		local w = crate.Odds[rr]
		if w then
			r -= w
			if r <= 0 then
				rarity = rr
				break
			end
		end
	end
	local pool = {}
	for id, def in Config.Cosmetics do
		if def.Rarity == rarity then
			table.insert(pool, id)
		end
	end
	return pool[math.random(#pool)]
end

local function buildOverlay()
	local _, root = UIKit.screen()
	overlay = create("TextButton", {
		Name = "CrateOverlay",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.25,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 90,
		Parent = root,
	})
	overlayTitle = UIKit.title(overlay, "OPENING...", { anchor = Vector2.new(0.5, 0), pos = UDim2.new(0.5, 0, 0.12, 0), size = UDim2.fromOffset(700, 64), color = C.Yellow, strokeSize = 4, maxSize = 60, z = 92 })
	waitingCrate = UIKit.icon(overlay, "crate", 160, UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 92 })
	reelClip = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(900, TILE + 30),
		BackgroundColor3 = C.Panel,
		ClipsDescendants = true,
		Visible = false,
		ZIndex = 91,
		Parent = overlay,
	})
	UIKit.corner(reelClip, 20)
	UIKit.stroke(reelClip, 5, C.Yellow, true)
	reelStrip = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(10, TILE), Position = UDim2.fromOffset(0, 15), ZIndex = 92, Parent = reelClip })
	local marker = create("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, -6), Size = UDim2.new(0, 6, 1, 12), BackgroundColor3 = C.Yellow, ZIndex = 99, Parent = reelClip })
	UIKit.corner(marker, 3)
	for _, y in { 0, 1 } do
		local tri = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, y, 0), Size = UDim2.fromOffset(26, 26), Rotation = 45, BackgroundColor3 = C.Yellow, ZIndex = 99, Parent = reelClip })
		UIKit.stroke(tri, 2, C.Ink, true)
	end
	-- fade the edges of the reel
	for _, side in { 0, 1 } do
		local fade = create("Frame", { Position = UDim2.fromScale(side * 0.82, 0), Size = UDim2.fromScale(0.18, 1), BackgroundColor3 = C.Ink, ZIndex = 97, Parent = reelClip })
		create("UIGradient", { Transparency = NumberSequence.new(if side == 0 then 0 else 1, if side == 0 then 1 else 0), Parent = fade })
	end
	resultCard = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.48), Size = UDim2.fromOffset(260, 300), BackgroundTransparency = 1, Visible = false, ZIndex = 93, Parent = overlay })
	create("UIScale", { Name = "Pop", Parent = resultCard })
	resultRarity = UIKit.title(overlay, "", { anchor = Vector2.new(0.5, 0), pos = UDim2.new(0.5, 0, 0.74, 0), size = UDim2.fromOffset(700, 56), strokeSize = 4, maxSize = 52, z = 95 })
	resultName = UIKit.title(overlay, "", { anchor = Vector2.new(0.5, 0), pos = UDim2.new(0.5, 0, 0.2, 0), size = UDim2.fromOffset(800, 50), strokeSize = 4, maxSize = 46, z = 95 })
	resultNote = UIKit.text(overlay, "", { anchor = Vector2.new(0.5, 0), pos = UDim2.new(0.5, 0, 0.82, 0), size = UDim2.fromOffset(700, 30), color = C.White, maxSize = 26, z = 95 })
	okBtn = UIKit.button(overlay, "NICE!", "Green", UDim2.fromOffset(240, 64), UDim2.new(0.5, 0, 0.88, 0), function()
		overlay.Visible = false
		opening = false
		CratesUI.render()
	end, { anchor = Vector2.new(0.5, 0), z = 96, shine = true })
	okBtn.Visible = false
end

local function resetOverlay(crateId)
	local crate = Config.Crates[crateId]
	overlay.Visible = true
	overlayTitle.Text = (crate and crate.Name or "CRATE") .. "..."
	overlayTitle.TextColor3 = C.Yellow
	waitingCrate.Visible = true
	reelClip.Visible = false
	resultCard.Visible = false
	resultRarity.Text = ""
	resultName.Text = ""
	resultNote.Text = ""
	okBtn.Visible = false
end

function CratesUI.beginOpening(crateId)
	opening = true
	resetOverlay(crateId)
	Sound.play("Charge", 0.5, 1.3)
	Net.get("OpenCrate"):FireServer(crateId)
	-- shake the crate while we wait for the server
	task.spawn(function()
		local t0 = os.clock()
		while opening and waitingCrate.Visible and os.clock() - t0 < 6 do
			waitingCrate.Rotation = math.sin(os.clock() * 40) * 8
			task.wait()
		end
		waitingCrate.Rotation = 0
		if opening and waitingCrate.Visible then
			-- no answer: give up quietly
			overlay.Visible = false
			opening = false
		end
	end)
end

local function spinReel(crateId, itemId, rarity, isNew, refund)
	local crate = Config.Crates[crateId]
	waitingCrate.Visible = false
	reelClip.Visible = true
	overlayTitle.Text = "SPINNING..."
	for _, c in reelStrip:GetChildren() do
		c:Destroy()
	end
	local count = WIN_INDEX + 5
	for i = 1, count do
		local id = if i == WIN_INDEX then itemId else weightedPick(crate)
		itemTile(reelStrip, id, UDim2.fromOffset(TILE, TILE), { pos = UDim2.fromOffset((i - 1) * (TILE + GAP), 0), z = 93, maxText = 15 })
	end
	local center = 450 -- half the reel width (design units)
	local jitter = (math.random() - 0.5) * TILE * 0.6
	local finalX = -((WIN_INDEX - 1) * (TILE + GAP) + TILE / 2 - center + jitter)
	reelStrip.Position = UDim2.fromOffset(0, 15)
	local duration = 4.6
	local t0 = os.clock()
	local lastTick = 0
	local conn
	conn = RunService.RenderStepped:Connect(function()
		local a = math.clamp((os.clock() - t0) / duration, 0, 1)
		local e = 1 - (1 - a) ^ 4
		local x = finalX * e
		reelStrip.Position = UDim2.fromOffset(x, 15)
		local tickIndex = math.floor((-x + center) / (TILE + GAP))
		if tickIndex ~= lastTick then
			lastTick = tickIndex
			Sound.play("Click", 0.35, 1 + a * 0.4, 0.02)
		end
		if a >= 1 then
			conn:Disconnect()
			-- reveal
			local color = rarityColor(rarity)
			local def = Config.Cosmetics[itemId]
			reelClip.Visible = false
			for _, c in resultCard:GetChildren() do
				if not c:IsA("UIScale") then
					c:Destroy()
				end
			end
			itemTile(resultCard, itemId, UDim2.fromScale(1, 1), { z = 94, maxText = 28 })
			resultCard.Visible = true
			resultCard.Pop.Scale = 0.2
			UIKit.tween(resultCard.Pop, 0.45, { Scale = 1 }, Enum.EasingStyle.Back)
			overlayTitle.Text = ""
			resultName.Text = if def then def.Name else itemId
			resultName.TextColor3 = color
			resultRarity.Text = Config.Rarities[rarity].Name .. (if def then "  " .. KIND_LABEL[def.Kind] else "")
			resultRarity.TextColor3 = color
			UIKit.punch(resultRarity, 2.2, 0.4)
			resultNote.Text = if isNew then "NEW! Equip it in the COLLECTION tab." else `Duplicate: +{Util.formatNumber(refund)} coins`
			resultNote.TextColor3 = if isNew then C.Green else C.Yellow
			okBtn.Visible = true
			local big = Config.Rarities[rarity].Order >= Config.Rarities.Epic.Order
			Sound.play(if big then "Achievement" else "Reward", 0.6)
			if big then
				FX.flash(color, 0.5, 0.6)
				Sound.play("Applause", 0.35)
			end
			FX.confetti()
			if Config.Rarities[rarity].Order >= Config.Rarities.Legendary.Order then
				task.delay(0.4, FX.confetti)
				task.delay(0.8, FX.confetti)
			end
		end
	end)
end

function CratesUI.open(which)
	if which then
		tab = which
	end
	UIKit.open(panel)
	CratesUI.render()
end

function CratesUI.init()
	panel, content = UIKit.panel("CratesPanel", "GLAM GACHA", UDim2.fromOffset(900, 560), { icon = "crate", accent = "Purple" })
	local tabs = create("Frame", { Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, Parent = content })
	for i, info in { { "Crates", "CRATES" }, { "Collection", "COLLECTION" } } do
		local name = info[1]
		local btn = UIKit.button(tabs, info[2], "PanelLight", UDim2.new(0.5, -6, 1, 0), UDim2.new((i - 1) * 0.5, if i == 1 then 0 else 6, 0, 0), function()
			tab = name
			CratesUI.render()
		end, { maxText = 24 })
		btn:SetAttribute("Caption", info[2])
		tabButtons[name] = btn
	end
	list = create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 56),
		Size = UDim2.new(1, 0, 1, -84),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.Purple,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	create("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), Parent = list })
	buildOverlay()
	State.DataChanged:Connect(function()
		if panel.Visible and not opening then
			CratesUI.render()
		end
	end)
	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c, d, e)
		if kind == "CrateResult" then
			if overlay.Visible then
				spinReel(a, b, c, d, e)
			end
		elseif kind == "CrateFail" then
			overlay.Visible = false
			opening = false
		end
	end)
	local _ = player
end

return CratesUI
