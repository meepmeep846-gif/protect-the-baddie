-- GLAM GACHA: open crates for weapon skins, trails and kill effects, then equip them in the
-- COLLECTION tab. The server rolls the prize and charges for it; the reel is built around the
-- real result so the animation always lands on what you actually got.
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local State = require(Lib.State)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)

local CratesUI = {}

local create = UIKit.create
local T = Theme

local KINDS = { "Skin", "Trail", "Effect" }
local KIND_ICON = { Skin = "sword", Trail = "dash", Effect = "star" }
local KIND_LABEL = { Skin = "WEAPON SKIN", Trail = "TRAIL", Effect = "KILL EFFECT" }
local KIND_TAB = { Skin = "SKINS", Trail = "TRAILS", Effect = "EFFECTS" }
local KIND_DESC = {
	Skin = "Recolors every weapon you hold.",
	Trail = "Follows you everywhere you go.",
	Effect = "Plays wherever enemies YOU defeat pop.",
}
local RAINBOW = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 80, 80)),
	ColorSequenceKeypoint.new(0.33, Color3.fromRGB(255, 230, 80)),
	ColorSequenceKeypoint.new(0.66, Color3.fromRGB(80, 220, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(220, 80, 255)),
})

local panel, panelObj, tabs
local pages: { [string]: any } = {}
local currentTab = "Crates"
local crateCards = {} -- [crateId] = refs
local pity: { [string]: any } = {}
local kindTabs
local currentKind = "Skin"
local selectedItem: { [string]: string } = { Skin = "", Trail = "", Effect = "" } -- "" = NONE tile
local itemTiles = {} -- [kind] = { [id] = refs }
local grids = {} -- [kind] = ScrollingFrame
local detail: { [string]: any } = {}
local show: { [string]: any } = {} -- the opening overlay
local opening = false

----------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------
local function sortedItems(kind)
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
	return ids
end

local function owns(id)
	local data = State.data
	return data ~= nil and data.cosmetics ~= nil and data.cosmetics[id] == true
end

local function equippedOf(kind)
	local data = State.data
	return if data and data.equipped then data.equipped[kind] or "" else ""
end

-- which crates can drop this rarity
local function dropsFrom(rarity)
	local names = {}
	for _, crateId in Util.sortedKeys(Config.Crates) do
		local crate = Config.Crates[crateId]
		if crate.Odds[rarity] then
			table.insert(names, (string.gsub(crate.Name, " CRATE$", "")))
		end
	end
	return table.concat(names, ", ")
end

local function priceOf(crate)
	if crate.Gems then
		return crate.Gems, "gems", "gem"
	end
	return crate.Coins, "coins", "coin"
end

local function canAfford(crate)
	local data = State.data
	local price, kind = priceOf(crate)
	local have = if data then (if kind == "gems" then data.gems or 0 else data.coins or 0) else 0
	return have >= price
end

-- the round swatch + kind icon that stands for a cosmetic everywhere
local function itemArt(parent, id, size, z)
	local def = Config.Cosmetics[id]
	local swatch = create("Frame", {
		Name = "Art",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = size,
		BackgroundColor3 = def.A,
		ZIndex = z,
		Parent = parent,
	})
	create("UIAspectRatioConstraint", { Parent = swatch })
	UIKit.corner(swatch, "full")
	UIKit.stroke(swatch, 3, def.B, true)
	if def.Special == "Rainbow" then
		create("UIGradient", { Color = RAINBOW, Rotation = 30, Parent = swatch })
	end
	UIKit.icon(swatch, KIND_ICON[def.Kind] or "sparkle", UDim2.fromScale(0.58, 0.58), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = z + 1, color = def.B })
	return swatch
end

-- a rarity-framed card with art, name and rarity (reel, reveal)
local function itemCard(parent, id, size, props)
	props = props or {}
	local def = Config.Cosmetics[id]
	local color = T.rarity(def.Rarity)
	local z = props.z or 1
	local f = create("Frame", {
		Name = id,
		Size = size,
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		BackgroundColor3 = color:Lerp(T.Ink, 0.55),
		ZIndex = z,
		Parent = parent,
	})
	UIKit.corner(f, T.Radius.L)
	UIKit.stroke(f, 3, color, true)
	UIKit.shade(f, 0.18)
	local artHolder = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromScale(0.15, 0.06), Size = UDim2.fromScale(0.7, 0.56), ZIndex = z + 1, Parent = f })
	itemArt(artHolder, id, UDim2.fromScale(1, 1), z + 1)
	UIKit.label(f, def.Name, { style = "heading", size = UDim2.new(1, -10, 0.17, 0), pos = UDim2.new(0, 5, 0.64, 0), max = props.max or 18, z = z + 2 })
	UIKit.label(f, Config.Rarities[def.Rarity].Name, { style = "micro", font = T.Font.Display, size = UDim2.new(1, -10, 0.12, 0), pos = UDim2.new(0, 5, 0.83, 0), max = 14, z = z + 2, color = color })
	return f
end

----------------------------------------------------------------------
-- crates page
----------------------------------------------------------------------
local function buildCrates(page)
	local row = create("Frame", { Name = "Crates", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, -54), Parent = page })
	UIKit.list(row, { horizontal = true, gap = 14, alignX = "Center" })
	for _, crateId in Util.sortedKeys(Config.Crates) do
		local crate = Config.Crates[crateId]
		local card = UIKit.card(row, { name = crateId, size = UDim2.new(1 / 3, -10, 1, 0), order = crate.Order, accent = crate.Color, strokeSize = 4, radius = T.Radius.XL })
		UIKit.padding(card, 12)
		local well = create("Frame", { Name = "Well", BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.new(1, 0, 0, 132), ZIndex = 2, Parent = card })
		UIKit.corner(well, T.Radius.L)
		create("UIGradient", { Rotation = 90, Color = ColorSequence.new(crate.Color:Lerp(T.Raised, 0.2), crate.Color:Lerp(T.Base, 0.7)), Parent = well })
		local icon = UIKit.icon(well, "crate", 104, UDim2.fromScale(0.5, 0.52), { anchor = Vector2.new(0.5, 0.5), z = 3, color = crate.Color })
		UIKit.label(card, crate.Name, { style = "display", size = UDim2.new(1, 0, 0, 28), pos = UDim2.fromOffset(0, 140), max = 26, stroke = 2.5 })
		-- odds as bars
		local odds = create("Frame", { Name = "Odds", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 176), Size = UDim2.new(1, 0, 0, 130), Parent = card })
		UIKit.list(odds, { gap = 4 })
		local total = 0
		for _, w in crate.Odds do
			total += w
		end
		for k, rarity in Config.RarityOrder do
			local w = crate.Odds[rarity]
			if not w then
				continue
			end
			local color = T.rarity(rarity)
			local r = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), LayoutOrder = k, Parent = odds })
			UIKit.label(r, Config.Rarities[rarity].Name, { style = "micro", font = T.Font.Display, size = UDim2.new(0, 96, 1, -4), pos = UDim2.fromOffset(0, 2), alignX = "Left", max = 14, color = color })
			local track = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 100, 0.5, 0), Size = UDim2.new(1, -156, 0, 10), Parent = r })
			UIKit.corner(track, "full")
			local fill = create("Frame", { BackgroundColor3 = color, Size = UDim2.fromScale(math.max(0.04, math.sqrt(w / total)), 1), Parent = track })
			UIKit.corner(fill, "full")
			UIKit.label(r, string.format("%g%%", math.floor(w / total * 1000 + 0.5) / 10), { style = "number", font = T.Font.BodyHeavy, size = UDim2.new(0, 50, 1, -2), pos = UDim2.new(1, 0, 0, 1), anchor = Vector2.new(1, 0), alignX = "Right", max = 15 })
		end
		local price, kind, picon = priceOf(crate)
		local button = UIKit.Button(card, `OPEN  {Util.formatNumber(price)}`, {
			name = "Open",
			color = "Green",
			icon = picon,
			size = UDim2.new(1, 0, 0, 58),
			pos = UDim2.new(0, 0, 1, -58),
			shine = true,
			onClick = function()
				CratesUI.beginOpening(crateId)
			end,
		})
		local _ = kind
		crateCards[crateId] = { card = card, button = button, icon = icon }
	end
	-- pity tracker
	local row2 = create("Frame", { Name = "Pity", BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 42), Parent = page })
	UIKit.corner(row2, T.Radius.M)
	UIKit.stroke(row2, 2, T.Ink, true)
	UIKit.icon(row2, "star", 28, UDim2.new(0, 10, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
	pity.label = UIKit.label(row2, "", { style = "small", size = UDim2.new(0.56, -48, 1, -12), pos = UDim2.fromOffset(46, 6), alignX = "Left", max = 16, rich = true })
	pity.bar = UIKit.bar(row2, { pos = UDim2.new(0.56, 0, 0.5, 0), anchor = Vector2.new(0, 0.5), size = UDim2.new(0.44, -14, 0, 14), color = T.Accent.Yellow, radius = 7, strokeSize = 2, maxText = 1 })
	pity.bar.label.Visible = false
end

local function renderCrates()
	for crateId, refs in crateCards do
		local crate = Config.Crates[crateId]
		local price, kind = priceOf(crate)
		local afford = canAfford(crate)
		local short = UIKit.shortfall(kind, price)
		local reason = if short and kind == "gems" then short .. ". Elites, bosses + quests drop them!" else short
		refs.button:SetEnabled(afford and not opening, if opening then "Already opening one!" else reason)
	end
	local data = State.data
	local count = if data then data.pity or 0 else 0
	local left = math.max(1, Config.CratePity - count)
	pity.label.Text = `<b>LEGENDARY+</b> guaranteed within <font color="#{T.Accent.Yellow:ToHex()}"><b>{left}</b></font> Glam / Mythic crates`
	pity.bar.set(math.clamp(count / Config.CratePity, 0, 1))
end

----------------------------------------------------------------------
-- collection page: kind tabs, grid (left) + detail (right)
----------------------------------------------------------------------
local renderCollection

local function selectItem(kind, id)
	if selectedItem[kind] == id then
		return
	end
	selectedItem[kind] = id
	renderCollection()
end

local function hoverScale(button)
	local scale = create("UIScale", { Parent = button })
	button.MouseEnter:Connect(function()
		if UIKit.inputMode() ~= "Touch" then
			UIKit.tween(scale, T.Motion.Fast, { Scale = 1.04 })
		end
	end)
	button.MouseLeave:Connect(function()
		UIKit.tween(scale, T.Motion.Fast, { Scale = 1 })
	end)
end

local function buildItemTile(grid, kind, id, order)
	local def = Config.Cosmetics[id]
	local color = if def then T.rarity(def.Rarity) else T.TextDim
	local tile = create("TextButton", {
		Name = if id == "" then "None" else id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = if def then color:Lerp(T.Ink, 0.6) else T.Base,
		LayoutOrder = order,
		SelectionImageObject = UIKit.SelectionRing,
		Parent = grid,
	})
	UIKit.corner(tile, T.Radius.L)
	local stroke = UIKit.stroke(tile, 3, T.Ink, true)
	UIKit.shade(tile, 0.14)
	local artHolder = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 10), Size = UDim2.fromOffset(64, 64), ZIndex = 2, Parent = tile })
	if def then
		itemArt(artHolder, id, UDim2.fromScale(1, 1), 2)
	else
		local ring = create("Frame", { BackgroundColor3 = T.Ink, Size = UDim2.fromScale(1, 1), ZIndex = 2, Parent = artHolder })
		UIKit.corner(ring, "full")
		UIKit.stroke(ring, 3, T.TextDim, true)
		UIKit.icon(ring, "x", UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3, color = T.TextDim })
	end
	UIKit.label(tile, if def then def.Name else "NONE", { style = "heading", size = UDim2.new(1, -10, 0, 18), pos = UDim2.fromOffset(5, 80), max = 15, z = 2 })
	UIKit.label(tile, if def then Config.Rarities[def.Rarity].Name else "DEFAULT LOOK", { style = "micro", font = T.Font.Display, size = UDim2.new(1, -10, 0, 14), pos = UDim2.fromOffset(5, 100), max = 12, z = 2, color = color })
	local dim = create("Frame", { Name = "Dim", BackgroundColor3 = T.Ink, BackgroundTransparency = 0.4, Size = UDim2.fromScale(1, 1), ZIndex = 6, Visible = false, Parent = tile })
	UIKit.corner(dim, T.Radius.L)
	UIKit.icon(dim, "lock", 30, UDim2.fromScale(0.5, 0.36), { anchor = Vector2.new(0.5, 0.5), z = 7 })
	local on = UIKit.chip(tile, "check", "ON", { name = "On", size = UDim2.fromOffset(58, 22), pos = UDim2.fromOffset(6, 6), bg = T.Success, color = T.Ink, iconColor = T.Ink, font = T.Font.Display, max = 13, z = 8 })
	on.Visible = false
	hoverScale(tile)
	tile.Activated:Connect(function()
		if selectedItem[kind] ~= id then
			UIKit.click()
			selectItem(kind, id)
		end
	end)
	itemTiles[kind][id] = { tile = tile, stroke = stroke, dim = dim, on = on }
end

local function buildDetail(page)
	local card = UIKit.card(page, { size = UDim2.new(0, 330, 1, 0), pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0), radius = T.Radius.XL })
	UIKit.padding(card, 14)
	local well = create("Frame", { Name = "Well", BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.new(1, 0, 0, 150), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.L)
	detail.wellGrad = create("UIGradient", { Rotation = 90, Parent = well })
	detail.art = create("Frame", { Name = "ArtHolder", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(110, 110), ZIndex = 3, Parent = well })
	detail.kind = UIKit.chip(well, nil, "", { size = UDim2.fromOffset(124, 24), pos = UDim2.fromOffset(8, 8), font = T.Font.Display, max = 13, z = 5, bg = T.Ink })
	detail.lock = UIKit.icon(well, "lock", 30, UDim2.new(1, -8, 0, 8), { anchor = Vector2.new(1, 0), z = 5 })
	detail.name = UIKit.label(card, "", { style = "display", size = UDim2.new(1, 0, 0, 30), pos = UDim2.fromOffset(0, 160), alignX = "Left", max = 28, stroke = 2.5 })
	detail.rarity = UIKit.label(card, "", { style = "label", font = T.Font.Display, size = UDim2.new(1, 0, 0, 20), pos = UDim2.fromOffset(0, 194), alignX = "Left", max = 18 })
	detail.desc = UIKit.label(card, "", { style = "body", size = UDim2.new(1, 0, 0, 44), pos = UDim2.fromOffset(0, 222), alignX = "Left", alignY = "Top", max = 17, wrap = true })
	detail.note = UIKit.label(card, "", { style = "small", size = UDim2.new(1, 0, 0, 40), pos = UDim2.fromOffset(0, 272), alignX = "Left", alignY = "Top", max = 15, wrap = true, color = T.TextMuted })
	detail.button = UIKit.Button(card, "EQUIP", {
		name = "Action",
		color = "Purple",
		size = UDim2.new(1, 0, 0, 58),
		pos = UDim2.new(0, 0, 1, -58),
		onClick = function(b)
			if detail.onClick then
				b:SetBusy(true)
				detail.onClick()
				task.delay(1.2, function()
					b:SetBusy(false)
				end)
			end
		end,
	})
end

local function renderDetail()
	local kind = currentKind
	local id = selectedItem[kind]
	local def = Config.Cosmetics[id]
	local equipped = equippedOf(kind)
	local color = if def then T.rarity(def.Rarity) else T.TextDim
	detail.wellGrad.Color = ColorSequence.new(color:Lerp(T.Raised, 0.35), color:Lerp(T.Base, 0.75))
	if detail.art:GetAttribute("Item") ~= id then
		detail.art:SetAttribute("Item", id)
		detail.art:ClearAllChildren()
		if def then
			itemArt(detail.art, id, UDim2.fromScale(1, 1), 4)
		else
			UIKit.icon(detail.art, "x", UDim2.fromScale(0.6, 0.6), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 4, color = T.TextDim })
		end
		UIKit.punch(detail.art, 1.12, 0.25)
	end
	detail.kind.Label.Text = KIND_LABEL[kind]
	if not def then
		detail.lock.Visible = false
		detail.name.Text = "NONE"
		detail.name.TextColor3 = T.Text
		detail.rarity.Text = "DEFAULT LOOK"
		detail.rarity.TextColor3 = T.TextDim
		detail.desc.Text = `No {string.lower(KIND_TAB[kind])} equipped.`
		detail.note.Text = ""
		if equipped == "" then
			detail.button:SetText("EQUIPPED"):SetIcon(nil):SetColor("Green"):SetEnabled(false, "Already using the default look.")
			detail.onClick = nil
		else
			detail.button:SetText("TAKE OFF"):SetIcon(nil):SetColor("Purple"):SetEnabled(true)
			detail.onClick = function()
				Net.get("EquipCosmetic"):FireServer(kind, "")
			end
		end
		return
	end
	local have = owns(id)
	detail.lock.Visible = not have
	detail.name.Text = def.Name
	detail.name.TextColor3 = color
	detail.rarity.Text = Config.Rarities[def.Rarity].Name
	detail.rarity.TextColor3 = color
	detail.desc.Text = KIND_DESC[kind]
	if not have then
		detail.note.Text = `Drops from: {dropsFrom(def.Rarity)} crates`
		detail.button:SetText("NOT FOUND YET"):SetIcon("lock"):SetColor("Gray"):SetEnabled(false, `Open {dropsFrom(def.Rarity)} crates to find it.`)
		detail.onClick = nil
	elseif equipped == id then
		detail.note.Text = "You're wearing this one."
		detail.button:SetText("TAKE OFF"):SetIcon(nil):SetColor("Purple"):SetEnabled(true)
		detail.onClick = function()
			Net.get("EquipCosmetic"):FireServer(kind, "")
		end
	else
		local cur = Config.Cosmetics[equipped]
		detail.note.Text = if cur then `Replaces {cur.Name}.` else ""
		detail.button:SetText("EQUIP"):SetIcon(nil):SetColor("Green"):SetEnabled(true)
		detail.onClick = function()
			Net.get("EquipCosmetic"):FireServer(kind, id)
			Sound.play("Equip", 0.4, 1.2)
		end
	end
end

renderCollection = function()
	if not panel or not UIKit.isOpen(panel) or currentTab ~= "Collection" then
		return
	end
	for _, kind in KINDS do
		grids[kind].Visible = kind == currentKind
		local equipped = equippedOf(kind)
		local have, total = 0, 0
		for id, refs in itemTiles[kind] do
			local owned = id == "" or owns(id)
			if id ~= "" then
				total += 1
				have += if owned then 1 else 0
			end
			refs.dim.Visible = not owned
			refs.on.Visible = equipped == id
			local sel = selectedItem[kind] == id
			refs.stroke.Color = if sel then T.Selected elseif equipped == id then T.Success else T.Ink
			refs.stroke.Thickness = if sel then 4 else 3
		end
		local btn = kindTabs.buttons[kind]
		if btn then
			btn:SetText(`{KIND_TAB[kind]}  {have}/{total}`):SetColor(if kind == currentKind then "Purple" else "Raised"):SetSelected(kind == currentKind)
		end
	end
	renderDetail()
end

local function buildCollection(page)
	local left = create("Frame", { Name = "Left", BackgroundTransparency = 1, Size = UDim2.new(1, -346, 1, 0), Parent = page })
	-- kind switcher: a row of small buttons (L1/R1 stay on the main tabs)
	local bar = create("Frame", { Name = "Kinds", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 40), Parent = left })
	UIKit.list(bar, { horizontal = true, gap = 8 })
	kindTabs = { buttons = {} }
	for i, kind in KINDS do
		kindTabs.buttons[kind] = UIKit.Button(bar, KIND_TAB[kind], {
			name = "Kind_" .. kind,
			color = "Raised",
			icon = KIND_ICON[kind],
			size = UDim2.new(1 / 3, -6, 1, 0),
			order = i,
			max = 16,
			onClick = function()
				currentKind = kind
				renderCollection()
			end,
		})
	end
	for _, kind in KINDS do
		local grid = create("ScrollingFrame", {
			Name = "Grid_" .. kind,
			Position = UDim2.fromOffset(0, 50),
			Size = UDim2.new(1, 0, 1, -50),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			ScrollBarImageColor3 = T.Accent.Purple,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			Visible = false,
			Parent = left,
		})
		UIKit.grid(grid, UDim2.fromOffset(128, 122), 10)
		UIKit.padding(grid, 0, { top = 4, left = 4, right = 8, bottom = 8 })
		grids[kind] = grid
		itemTiles[kind] = {}
		buildItemTile(grid, kind, "", 0)
		for i, id in sortedItems(kind) do
			buildItemTile(grid, kind, id, i)
		end
	end
	buildDetail(page)
end

----------------------------------------------------------------------
-- the opening show
----------------------------------------------------------------------
local TILE = 140
local GAP = 10
local WIN_INDEX = 36
local REEL_W = 900
local SPIN_TIME = 4.6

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
	local z = T.Layer.Takeover
	local overlay = create("TextButton", {
		Name = "CrateOverlay",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundColor3 = T.Ink,
		BackgroundTransparency = 0.18,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = z,
		Parent = root,
	})
	show.overlay = overlay
	show.title = UIKit.label(overlay, "", { style = "display", size = UDim2.fromOffset(800, 60), pos = UDim2.new(0.5, 0, 0.14, 0), anchor = Vector2.new(0.5, 0), max = 56, z = z + 5, color = T.Accent.Yellow, stroke = 4 })
	show.crate = UIKit.icon(overlay, "crate", 170, UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = z + 2 })
	local clip = create("Frame", {
		Name = "Reel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(REEL_W, TILE + 30),
		BackgroundColor3 = T.Base,
		ClipsDescendants = true,
		Visible = false,
		ZIndex = z + 1,
		Parent = overlay,
	})
	UIKit.corner(clip, T.Radius.XL)
	UIKit.stroke(clip, 5, T.Accent.Yellow, true)
	show.clip = clip
	show.strip = create("Frame", { Name = "Strip", BackgroundTransparency = 1, Size = UDim2.fromOffset(10, TILE), Position = UDim2.fromOffset(0, 15), ZIndex = z + 2, Parent = clip })
	local marker = create("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, -6), Size = UDim2.new(0, 6, 1, 12), BackgroundColor3 = T.Accent.Yellow, ZIndex = z + 9, Parent = clip })
	UIKit.corner(marker, 3)
	for _, side in { 0, 1 } do
		local fade = create("Frame", { Position = UDim2.fromScale(side * 0.82, 0), Size = UDim2.fromScale(0.18, 1), BackgroundColor3 = T.Ink, BorderSizePixel = 0, ZIndex = z + 8, Parent = clip })
		create("UIGradient", { Transparency = NumberSequence.new(if side == 0 then 0 else 1, if side == 0 then 1 else 0), Parent = fade })
	end
	show.skip = UIKit.label(overlay, "TAP TO SKIP", { style = "label", size = UDim2.fromOffset(400, 24), pos = UDim2.new(0.5, 0, 0.5, TILE / 2 + 34), anchor = Vector2.new(0.5, 0), max = 18, z = z + 5, color = T.TextMuted })
	show.result = create("Frame", { Name = "Result", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.46), Size = UDim2.fromOffset(240, 280), BackgroundTransparency = 1, Visible = false, ZIndex = z + 3, Parent = overlay })
	show.pop = create("UIScale", { Name = "Pop", Parent = show.result })
	show.rays = create("Frame", { Name = "Rays", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.46), Size = UDim2.fromOffset(440, 440), BackgroundTransparency = 1, Visible = false, ZIndex = z + 1, Parent = overlay })
	for i = 0, 5 do
		local ray = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 46, 1, 0), Rotation = i * 30, BackgroundColor3 = T.Text, BackgroundTransparency = 0.82, BorderSizePixel = 0, ZIndex = z + 1, Parent = show.rays })
		create("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0), NumberSequenceKeypoint.new(1, 1) }), Rotation = 90, Parent = ray })
	end
	show.name = UIKit.label(overlay, "", { style = "display", size = UDim2.fromOffset(800, 52), pos = UDim2.new(0.5, 0, 0.14, 0), anchor = Vector2.new(0.5, 0), max = 48, z = z + 5, stroke = 4 })
	show.rarity = UIKit.label(overlay, "", { style = "display", size = UDim2.fromOffset(700, 40), pos = UDim2.new(0.5, 0, 0.46, 158), anchor = Vector2.new(0.5, 0), max = 36, z = z + 5, stroke = 3 })
	show.note = UIKit.label(overlay, "", { style = "heading", size = UDim2.fromOffset(700, 28), pos = UDim2.new(0.5, 0, 0.46, 202), anchor = Vector2.new(0.5, 0), max = 22, z = z + 5 })
	local buttons = create("Frame", { Name = "Buttons", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -24), Size = UDim2.fromOffset(540, 64), Visible = false, ZIndex = z + 5, Parent = overlay })
	UIKit.list(buttons, { horizontal = true, gap = 16, alignX = "Center" })
	show.buttons = buttons
	show.ok = UIKit.Button(buttons, "NICE!", {
		name = "Nice",
		color = "Green",
		size = UDim2.fromOffset(240, 64),
		order = 1,
		z = z + 6,
		shine = true,
		onClick = function()
			CratesUI.closeShow()
		end,
	})
	show.again = UIKit.Button(buttons, "OPEN ANOTHER", {
		name = "Again",
		color = "Purple",
		size = UDim2.fromOffset(260, 64),
		order = 2,
		z = z + 6,
		onClick = function()
			if show.crateId then
				CratesUI.beginOpening(show.crateId)
			end
		end,
	})
	-- tap anywhere during the spin to jump to the result
	overlay.Activated:Connect(function()
		if show.spinning then
			show.skipRequested = true
		end
	end)
end

local function resetShow(crateId)
	local crate = Config.Crates[crateId]
	show.crateId = crateId
	show.overlay.Visible = true
	show.title.Text = (if crate then crate.Name else "CRATE") .. "..."
	show.crate.Visible = true
	show.crate.Rotation = 0
	show.clip.Visible = false
	show.skip.Visible = false
	show.result.Visible = false
	show.rays.Visible = false
	show.name.Text = ""
	show.rarity.Text = ""
	show.note.Text = ""
	show.buttons.Visible = false
	show.spinning = false
	show.skipRequested = false
end

-- the OPEN ANOTHER button: same crate, enabled only if you can still pay for it
function CratesUI.updateAgain()
	local crate = Config.Crates[show.crateId or ""]
	show.again.Instance.Visible = crate ~= nil
	if crate then
		local price, kind = priceOf(crate)
		show.again:SetText(`AGAIN  {Util.formatNumber(price)}`):SetIcon(if kind == "gems" then "gem" else "coin")
		show.again:SetEnabled(canAfford(crate), UIKit.shortfall(kind, price))
	end
end

function CratesUI.closeShow()
	show.overlay.Visible = false
	show.spinning = false
	opening = false
	CratesUI.render()
end

function CratesUI.beginOpening(crateId)
	local crate = Config.Crates[crateId]
	if opening or not crate then
		return
	end
	if not canAfford(crate) then
		local price, kind = priceOf(crate)
		UIKit.toast(UIKit.shortfall(kind, price), "Red", "lock")
		return
	end
	opening = true
	show.token = (show.token or 0) + 1
	local token = show.token
	resetShow(crateId)
	Sound.play("Charge", 0.5, 1.3)
	Net.get("OpenCrate"):FireServer(crateId)
	-- shake the crate while the server rolls
	task.spawn(function()
		local t0 = os.clock()
		while show.token == token and show.crate.Visible and os.clock() - t0 < 6 do
			show.crate.Rotation = math.sin(os.clock() * 40) * 8
			task.wait()
		end
		show.crate.Rotation = 0
		if show.token == token and show.crate.Visible and show.overlay.Visible then
			-- no answer: say so instead of vanishing
			UIKit.toast("The crate didn't open. Give it another try!", "Red", "crate")
			CratesUI.closeShow()
		end
	end)
end

local function reveal(itemId, rarity, isNew, refund)
	local def = Config.Cosmetics[itemId]
	local color = T.rarity(rarity)
	show.spinning = false
	show.clip.Visible = false
	show.skip.Visible = false
	show.title.Text = ""
	show.result:ClearAllChildren()
	show.pop = create("UIScale", { Name = "Pop", Scale = 0.2, Parent = show.result })
	itemCard(show.result, itemId, UDim2.fromScale(1, 1), { z = T.Layer.Takeover + 3, max = 26 })
	show.result.Visible = true
	UIKit.tween(show.pop, 0.45, { Scale = 1 }, Enum.EasingStyle.Back)
	local big = Config.Rarities[rarity].Order >= Config.Rarities.Epic.Order
	show.rays.Visible = big
	for _, ray in show.rays:GetChildren() do
		ray.BackgroundColor3 = color
	end
	show.name.Text = if def then def.Name else itemId
	show.name.TextColor3 = color
	show.rarity.Text = Config.Rarities[rarity].Name .. (if def then "  •  " .. KIND_LABEL[def.Kind] else "")
	show.rarity.TextColor3 = color
	UIKit.punch(show.rarity, 1.6, 0.4)
	show.note.Text = if isNew then "NEW! Equip it in the COLLECTION tab." else `Already had it: +{Util.formatNumber(refund or 0)} coins`
	show.note.TextColor3 = if isNew then T.Success else T.Coin
	show.buttons.Visible = true
	CratesUI.updateAgain()
	UIKit.focus(show.ok.Instance)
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
	-- the prize lands in the collection: preselect it there
	if def and isNew then
		selectedItem[def.Kind] = itemId
		currentKind = def.Kind
	end
end

local function spinReel(crateId, itemId, rarity, isNew, refund)
	local crate = Config.Crates[crateId]
	if not crate or not Config.Cosmetics[itemId] or not Config.Rarities[rarity] then
		CratesUI.closeShow()
		return
	end
	-- a result can land after the wait timed out: show it anyway (it's already yours)
	if not show.overlay.Visible then
		opening = true
		resetShow(crateId)
	end
	show.token = (show.token or 0) + 1
	local token = show.token
	show.crate.Visible = false
	show.clip.Visible = true
	show.skip.Visible = true
	show.title.Text = "SPINNING..."
	show.spinning = true
	show.skipRequested = false
	show.strip:ClearAllChildren()
	for i = 1, WIN_INDEX + 5 do
		local id = if i == WIN_INDEX then itemId else weightedPick(crate)
		itemCard(show.strip, id, UDim2.fromOffset(TILE, TILE), { pos = UDim2.fromOffset((i - 1) * (TILE + GAP), 0), z = T.Layer.Takeover + 3, max = 15 })
	end
	local center = REEL_W / 2
	local jitter = (math.random() - 0.5) * TILE * 0.6
	local finalX = -((WIN_INDEX - 1) * (TILE + GAP) + TILE / 2 - center + jitter)
	show.strip.Position = UDim2.fromOffset(0, 15)
	local t0 = os.clock()
	local lastTick = 0
	local conn
	conn = RunService.RenderStepped:Connect(function()
		if show.token ~= token then
			conn:Disconnect()
			return
		end
		if show.skipRequested then
			t0 = os.clock() - SPIN_TIME
		end
		local a = math.clamp((os.clock() - t0) / SPIN_TIME, 0, 1)
		local e = 1 - (1 - a) ^ 4
		local x = finalX * e
		show.strip.Position = UDim2.fromOffset(x, 15)
		local tickIndex = math.floor((-x + center) / (TILE + GAP))
		if tickIndex ~= lastTick and not show.skipRequested then
			lastTick = tickIndex
			Sound.play("Click", 0.35, 1 + a * 0.4, 0.02)
		end
		if a >= 1 then
			conn:Disconnect()
			reveal(itemId, rarity, isNew, refund)
		end
	end)
end

----------------------------------------------------------------------
function CratesUI.render()
	if not panel or not UIKit.isOpen(panel) then
		return
	end
	for name, page in pages do
		page.Visible = name == currentTab
	end
	if currentTab == "Crates" then
		renderCrates()
	else
		renderCollection()
	end
	-- a dot on CRATES when one can be opened right now
	local any = false
	for _, crate in Config.Crates do
		if canAfford(crate) then
			any = true
		end
	end
	tabs.setBadge("Crates", if any then "!" else nil)
end

function CratesUI.setTab(name)
	currentTab = name
	if tabs.selected ~= name then
		tabs.select(name, true)
	end
	CratesUI.render()
end

function CratesUI.open(which)
	if which then
		currentTab = which
		tabs.select(which, true)
	end
	UIKit.open(panel)
	CratesUI.render()
end

function CratesUI.init()
	local content
	panel, content, panelObj = UIKit.panel("CratesPanel", "GLAM GACHA", UDim2.fromOffset(960, 620), {
		icon = "crate",
		accent = "Purple",
		subtitle = "Weapon skins, trails + kill effects. Duplicates turn into coins.",
		currency = { "coins", "gems" },
	})
	tabs = UIKit.tabs(content, {
		{ id = "Crates", text = "CRATES", icon = "crate" },
		{ id = "Collection", text = "COLLECTION", icon = "shirt" },
	}, {
		accent = "Purple",
		onChange = function(id)
			CratesUI.setTab(id)
		end,
	})
	panelObj.setTabs(tabs)
	tabs.select(currentTab, true)
	for _, name in { "Crates", "Collection" } do
		pages[name] = create("Frame", { Name = name, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 60), Size = UDim2.new(1, 0, 1, -60), Visible = false, Parent = content })
	end
	buildCrates(pages.Crates)
	buildCollection(pages.Collection)
	buildOverlay()
	State.DataChanged:Connect(function()
		if show.buttons.Visible then
			CratesUI.updateAgain()
		end
		if not opening then
			CratesUI.render()
		end
	end)
	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c, d, e)
		if kind == "CrateResult" then
			spinReel(a, b, c, d, e)
		elseif kind == "CrateFail" then
			if show.overlay.Visible then
				CratesUI.closeShow()
			end
		end
	end)
end

return CratesUI
