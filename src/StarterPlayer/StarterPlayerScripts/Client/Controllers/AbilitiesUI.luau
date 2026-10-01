-- POWER STUDIO: unlock + upgrade the 12 abilities and pick which three go on Q / E / R.
-- Browse + detail like the shop: the loadout strip and ability grid on the left, the selected
-- ability on the right with exactly what its next level changes, its one main action
-- (UNLOCK / UPGRADE) and the three slot buttons to equip it. Every action is only a request;
-- the server checks level, coins and ownership.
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

local AbilitiesUI = {}

local create = UIKit.create
local T = Theme

local PAD_KEYS = { Enum.KeyCode.ButtonX, Enum.KeyCode.ButtonY, Enum.KeyCode.ButtonB }
local LEFT_W = 570

local panel
local selected = "Heal"
local tiles = {} -- [abilityId] = refs
local slots = {} -- [1..3] = refs
local detail: { [string]: any } = {}

-- how each stat reads in the detail card (only stats that exist on the ability are shown)
local STAT_INFO = {
	Damage = { name = "DAMAGE" },
	Amount = { name = "HEAL", unit = "%", mult = 100 },
	Cooldown = { name = "COOLDOWN", unit = "s", lowerBetter = true },
	Charge = { name = "KILLS TO CHARGE", lowerBetter = true },
	Radius = { name = "RADIUS", unit = " studs" },
	Duration = { name = "DURATION", unit = "s" },
	Strikes = { name = "STRIKES" },
	Count = { name = "STARS" },
}
-- per-ability unit overrides (Main Character's "Damage" is a % boost)
local UNIT_OVERRIDE = { Hype = { Damage = "%" } }
local STAT_ORDER = { "Damage", "Amount", "Duration", "Radius", "Strikes", "Count", "Charge", "Cooldown" }
local MAX_STATS = 4

----------------------------------------------------------------------
-- data
----------------------------------------------------------------------
local function abilityState(id)
	local data = State.data
	local def = Config.Abilities[id]
	local level = if data and data.abilities then data.abilities[id] or 0 else 0
	local owned = level > 0
	local levelOk = data ~= nil and ((data.level or 1) >= def.Level or (data.rebirths or 0) > 0)
	local slot = nil
	local loadout = if data and data.loadout then data.loadout else Config.DefaultLoadout
	for i = 1, 3 do
		if loadout[i] == id then
			slot = i
		end
	end
	return owned, math.max(level, 1), levelOk, slot
end

-- icons sit in a dark well ringed with the ability's colour, so same-coloured icons stay readable
local function wellColor(color)
	return color:Lerp(T.Ink, 0.6)
end

local function fmtStat(id, key, v)
	local info = STAT_INFO[key]
	local unit = (UNIT_OVERRIDE[id] and UNIT_OVERRIDE[id][key]) or info.unit or ""
	v *= info.mult or 1
	local text = if math.abs(v - math.floor(v)) < 0.01 then tostring(math.floor(v)) else string.format("%.1f", v)
	return text .. unit
end

-- the stats worth showing for this ability: what levelling changes first, then its cooldown / charge
local function statKeys(id)
	local def = Config.Abilities[id]
	local keys = {}
	for _, k in STAT_ORDER do
		if def[k] ~= nil and STAT_INFO[k] and ((def.PerLevel or {})[k] ~= nil or k == "Cooldown" or k == "Charge") then
			table.insert(keys, k)
		end
	end
	while #keys > MAX_STATS do
		table.remove(keys, (#keys - 1)) -- keep the cooldown / charge row last
	end
	return keys
end

-- the main action for this ability right now: text, color, icon, enabled, reason, onClick
local function abilityAction(id)
	local def = Config.Abilities[id]
	local owned, level, levelOk = abilityState(id)
	local data = State.data
	local coins = if data then data.coins else 0
	if not owned then
		if not levelOk then
			return `REACH LEVEL {def.Level}`, "Gray", "lock", false, `Unlocks at level {def.Level}. You're level {if data then data.level else 1}.`, nil
		end
		return `UNLOCK  {Util.formatNumber(def.Price)}`, "Green", "coin", coins >= def.Price, UIKit.shortfall("coins", def.Price), function()
			Net.get("BuyAbility"):FireServer(id)
		end
	end
	if level >= Config.AbilityMaxLevel then
		return "MAX LEVEL", "Gray", "check", false, `{def.Name} is maxed out.`, nil
	end
	local cost = Util.abilityUpgradeCost(id, level)
	return `UPGRADE  {Util.formatNumber(cost)}`, "Green", "hammer", coins >= cost, UIKit.shortfall("coins", cost), function()
		Net.get("UpgradeAbility"):FireServer(id)
	end
end

----------------------------------------------------------------------
-- loadout strip
----------------------------------------------------------------------
local renderAll

local function select(id)
	if selected == id then
		return
	end
	selected = id
	renderAll()
end

local function buildSlot(parent, slot)
	local card = create("TextButton", {
		Name = "Slot" .. slot,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = T.Raised,
		LayoutOrder = slot,
		Size = UDim2.new(1 / 3, -8, 1, 0),
		SelectionImageObject = UIKit.SelectionRing,
		Parent = parent,
	})
	UIKit.corner(card, T.Radius.L)
	local stroke = UIKit.stroke(card, 3, T.Ink, true)
	UIKit.shade(card, 0.12)
	local well = create("Frame", { Name = "Well", AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(60, 60), BackgroundColor3 = T.Base, ZIndex = 2, Parent = card })
	UIKit.corner(well, "full")
	local wellStroke = UIKit.stroke(well, 3, T.Ink, true)
	local name = UIKit.label(card, "", { style = "display", size = UDim2.new(1, -86, 0, 22), pos = UDim2.fromOffset(78, 18), alignX = "Left", max = 18, z = 2, stroke = 2 })
	local level = UIKit.label(card, "", { style = "small", size = UDim2.new(1, -86, 0, 18), pos = UDim2.fromOffset(78, 44), alignX = "Left", max = 15, z = 2, color = T.TextMuted })
	UIKit.keyCap(card, { key = Config.LoadoutKeys[slot], pad = PAD_KEYS[slot], touchText = tostring(slot), pos = UDim2.new(0, 10, 0, 8), z = 6, bg = T.Accent.Yellow, strokeColor = T.Ink, color = T.Ink })
	local scale = create("UIScale", { Parent = card })
	card.MouseEnter:Connect(function()
		if UIKit.inputMode() ~= "Touch" then
			UIKit.tween(scale, T.Motion.Fast, { Scale = 1.03 })
		end
	end)
	card.MouseLeave:Connect(function()
		UIKit.tween(scale, T.Motion.Fast, { Scale = 1 })
	end)
	card.Activated:Connect(function()
		local data = State.data
		local id = if data and data.loadout then data.loadout[slot] else Config.DefaultLoadout[slot]
		if id and Config.Abilities[id] then
			UIKit.click()
			select(id)
		end
	end)
	slots[slot] = { card = card, stroke = stroke, well = well, wellStroke = wellStroke, name = name, level = level }
end

local function renderSlot(slot)
	local refs = slots[slot]
	local data = State.data
	local id = if data and data.loadout then data.loadout[slot] else Config.DefaultLoadout[slot]
	local def = id and Config.Abilities[id]
	if refs.well:GetAttribute("Ability") ~= (id or "") then
		refs.well:SetAttribute("Ability", id or "")
		for _, c in refs.well:GetChildren() do
			if c:IsA("Frame") then
				c:Destroy()
			end
		end
		if def then
			UIKit.icon(refs.well, def.Icon, UDim2.fromScale(0.68, 0.68), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
			UIKit.punch(refs.well, 1.15, 0.25)
		end
	end
	if not def then
		refs.well.BackgroundColor3 = T.Base
		refs.wellStroke.Color = T.Ink
		refs.name.Text = "EMPTY"
		refs.name.TextColor3 = T.TextDim
		refs.level.Text = "Pick a power, then this slot"
		refs.stroke.Color = T.Ink
		return
	end
	local _, level = abilityState(id)
	refs.well.BackgroundColor3 = wellColor(T.color(def.Color))
	refs.wellStroke.Color = T.color(def.Color)
	refs.name.Text = def.Name
	refs.name.TextColor3 = T.Text
	refs.level.Text = `LV {level} / {Config.AbilityMaxLevel}`
	refs.stroke.Color = if id == selected then T.Selected else T.Ink
	refs.stroke.Thickness = if id == selected then 4 else 3
end

----------------------------------------------------------------------
-- ability grid
----------------------------------------------------------------------
local function buildTile(parent, id)
	local def = Config.Abilities[id]
	local color = T.color(def.Color)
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
	local well = create("Frame", { Name = "Well", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 8), Size = UDim2.fromOffset(56, 56), BackgroundColor3 = wellColor(color), ZIndex = 2, Parent = card })
	UIKit.corner(well, "full")
	UIKit.stroke(well, 3, color, true)
	UIKit.icon(well, def.Icon, UDim2.fromScale(0.68, 0.68), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
	local dim = create("Frame", { Name = "Dim", BackgroundColor3 = T.Ink, BackgroundTransparency = 0.4, Size = UDim2.fromScale(1, 1), ZIndex = 4, Parent = well })
	UIKit.corner(dim, "full")
	local lock = UIKit.icon(well, "lock", 26, UDim2.new(1, 4, 1, 4), { anchor = Vector2.new(1, 1), z = 5 })
	-- two lines for long names: shrinking them to fit one line made them unreadable on phones
	UIKit.label(card, def.Name, { style = "heading", size = UDim2.new(1, -10, 0, 30), pos = UDim2.fromOffset(5, 66), max = 15, z = 2, wrap = true })
	local chip = UIKit.chip(card, "coin", "", { size = UDim2.new(1, -16, 0, 24), pos = UDim2.new(0.5, 0, 1, -30), anchor = Vector2.new(0.5, 0), font = T.Font.Display, max = 15, z = 3, alignX = "Center" })
	chip.Name = "Price"
	local tag = UIKit.chip(card, nil, "", { size = UDim2.new(1, -16, 0, 24), pos = UDim2.new(0.5, 0, 1, -30), anchor = Vector2.new(0.5, 0), font = T.Font.Display, max = 15, z = 3 })
	tag.Name = "Status"
	-- the cap shows/hides itself per input mode, so equipped-or-not is toggled on a holder
	local key = create("Frame", { Name = "SlotKey", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(18, 16), Size = UDim2.fromOffset(26, 22), ZIndex = 6, Visible = false, Parent = card })
	local _, setKey = UIKit.keyCap(key, { key = Enum.KeyCode.Q, pos = UDim2.fromScale(0.5, 0.5), size = UDim2.fromScale(1, 1), z = 6, bg = T.Accent.Yellow, strokeColor = T.Ink, color = T.Ink, max = 15 })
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
			select(id)
		end
	end)
	tiles[id] = { card = card, stroke = stroke, dim = dim, lock = lock, chip = chip, tag = tag, key = key, setKey = setKey, ready = ready }
end

local function renderTile(id)
	local refs = tiles[id]
	local def = Config.Abilities[id]
	local owned, level, levelOk, slot = abilityState(id)
	local data = State.data
	refs.dim.Visible = not owned
	refs.lock.Visible = not owned and not levelOk
	refs.chip.Visible = not owned and levelOk
	refs.tag.Visible = owned or not levelOk
	if owned then
		local maxed = level >= Config.AbilityMaxLevel
		refs.tag.Label.Text = if maxed then "MAX" else `LV {level}`
		refs.tag.Label.TextColor3 = if maxed then T.Accent.Yellow else T.Accent.Cyan
	elseif not levelOk then
		refs.tag.Label.Text = `LEVEL {def.Level}`
		refs.tag.Label.TextColor3 = T.TextDim
	else
		refs.chip.Label.Text = Util.short(def.Price)
		refs.chip.Label.TextColor3 = if data and data.coins >= def.Price then T.Coin else T.TextDim
	end
	-- a dot when it can be unlocked right now (same rule as the lobby's POWERS badge)
	refs.ready.Visible = not owned and levelOk and data ~= nil and data.coins >= def.Price
	-- equipped: a key cap for its slot (Q / E / R, or the gamepad glyph)
	if slot then
		refs.setKey({ key = Config.LoadoutKeys[slot], pad = PAD_KEYS[slot], touchText = tostring(slot) })
	end
	if (slot ~= nil) ~= refs.key.Visible then
		refs.key.Visible = slot ~= nil
	end
	refs.stroke.Color = if selected == id then T.Selected else T.Ink
	refs.stroke.Thickness = if selected == id then 4 else 3
end

----------------------------------------------------------------------
-- detail card
----------------------------------------------------------------------
local function buildDetail(parent)
	local card = UIKit.card(parent, { size = UDim2.new(1, -(LEFT_W + 16), 1, 0), pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0), radius = T.Radius.XL })
	UIKit.padding(card, 14)
	local well = create("Frame", { Name = "Well", BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.new(1, 0, 0, 104), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.L)
	detail.wellGrad = create("UIGradient", { Rotation = 90, Parent = well })
	detail.badge = create("Frame", { Name = "Badge", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(84, 84), BackgroundColor3 = T.Base, ZIndex = 3, Parent = well })
	UIKit.corner(detail.badge, "full")
	detail.badgeStroke = UIKit.stroke(detail.badge, 4, T.Ink, true)
	detail.status = UIKit.chip(well, nil, "", { size = UDim2.fromOffset(96, 24), pos = UDim2.fromOffset(8, 8), font = T.Font.Display, max = 14, z = 4, bg = T.Ink })
	detail.lock = UIKit.icon(well, "lock", 30, UDim2.new(1, -8, 0, 8), { anchor = Vector2.new(1, 0), z = 4 })
	detail.name = UIKit.label(card, "", { style = "display", size = UDim2.new(1, 0, 0, 28), pos = UDim2.fromOffset(0, 112), alignX = "Left", max = 26, stroke = 2.5 })
	detail.desc = UIKit.label(card, "", { style = "body", size = UDim2.new(1, 0, 0, 40), pos = UDim2.fromOffset(0, 142), alignX = "Left", alignY = "Top", max = 17, wrap = true })
	-- stat rows: NAME ........ now  → next
	detail.stats = {}
	local statBox = create("Frame", { Name = "Stats", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 186), Size = UDim2.new(1, 0, 0, 108), Parent = card })
	UIKit.list(statBox, { gap = 4, alignY = "Bottom" })
	for i = 1, MAX_STATS do
		local row = create("Frame", { Name = "Stat" .. i, BackgroundColor3 = T.Base, LayoutOrder = i, Size = UDim2.new(1, 0, 0, 24), Parent = statBox })
		UIKit.corner(row, T.Radius.S)
		local name = UIKit.label(row, "", { style = "micro", size = UDim2.new(0.5, 0, 1, -4), pos = UDim2.fromOffset(10, 2), alignX = "Left", max = 16, color = T.TextMuted })
		local value = UIKit.label(row, "", { style = "number", font = T.Font.BodyHeavy, size = UDim2.new(0.5, -10, 1, -4), pos = UDim2.new(1, -10, 0, 2), anchor = Vector2.new(1, 0), alignX = "Right", max = 16, rich = true })
		detail.stats[i] = { row = row, name = name, value = value }
	end
	detail.pips = create("Frame", { Name = "Pips", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 302), Size = UDim2.new(1, 0, 0, 12), Parent = card })
	UIKit.list(detail.pips, { horizontal = true, gap = 4 })
	detail.pipFrames = {}
	for i = 1, Config.AbilityMaxLevel do
		local pip = create("Frame", { Size = UDim2.new(1 / Config.AbilityMaxLevel, -4, 1, 0), BackgroundColor3 = T.Base, LayoutOrder = i, Parent = detail.pips })
		UIKit.corner(pip, 4)
		detail.pipFrames[i] = pip
	end
	-- equip row: put this ability on Q / E / R
	detail.equipLabel = UIKit.label(card, "EQUIP TO SLOT", { style = "micro", size = UDim2.new(1, 0, 0, 18), pos = UDim2.fromOffset(0, 320), alignX = "Left", max = 16, color = T.TextMuted })
	local equipRow = create("Frame", { Name = "Equip", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 342), Size = UDim2.new(1, 0, 0, 50), Parent = card })
	UIKit.list(equipRow, { horizontal = true, gap = 8 })
	detail.equip = {}
	for slot = 1, 3 do
		local b = UIKit.Button(equipRow, "", {
			name = "EquipSlot" .. slot,
			color = "Purple",
			size = UDim2.new(1 / 3, -6, 1, 0),
			order = slot,
			max = 18,
			onClick = function(btn)
				local id = selected
				local data = State.data
				if not data or not id then
					return
				end
				local _, _, _, onSlot = abilityState(id)
				if onSlot == slot then
					UIKit.toast(`{Config.Abilities[id].Name} is already on this slot.`, "Yellow", "check")
					return
				end
				btn:SetBusy(true)
				Net.get("SetLoadout"):FireServer(slot, id)
				Sound.play("Equip", 0.45, 1.2)
				task.delay(1.2, function()
					btn:SetBusy(false)
				end)
			end,
		})
		UIKit.keyCap(b.Face, { key = Config.LoadoutKeys[slot], pad = PAD_KEYS[slot], touchText = tostring(slot), pos = UDim2.new(0, 6, 0.5, 0), anchor = Vector2.new(0, 0.5), size = UDim2.fromOffset(26, 24), z = b.contentZ + 3, bg = T.Accent.Yellow, strokeColor = T.Ink, color = T.Ink, max = 16 })
		b.Label.AnchorPoint = Vector2.new(1, 0.5)
		b.Label.Position = UDim2.new(1, -6, 0.5, 0)
		b.Label.Size = UDim2.new(1, -40, 0.5, 0)
		detail.equip[slot] = b
	end
	detail.button = UIKit.Button(card, "UNLOCK", {
		name = "Action",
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

local function renderDetail()
	local id = selected
	local def = Config.Abilities[id]
	if not def or not detail.card then
		return
	end
	local owned, level, levelOk, slot = abilityState(id)
	local color = T.color(def.Color)
	detail.wellGrad.Color = ColorSequence.new(color:Lerp(T.Raised, 0.3), color:Lerp(T.Base, 0.65))
	detail.badge.BackgroundColor3 = wellColor(color)
	detail.badgeStroke.Color = color
	if detail.badge:GetAttribute("Icon") ~= id then
		detail.badge:SetAttribute("Icon", id)
		for _, c in detail.badge:GetChildren() do
			if c:IsA("Frame") then
				c:Destroy()
			end
		end
		UIKit.icon(detail.badge, def.Icon, UDim2.fromScale(0.66, 0.66), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 4 })
		UIKit.punch(detail.badge, 1.12, 0.25)
	end
	detail.lock.Visible = not owned
	detail.status.Label.Text = if slot then "EQUIPPED" elseif owned then "OWNED" elseif levelOk then "LOCKED" else `LEVEL {def.Level}`
	detail.status.Label.TextColor3 = if slot then T.Accent.Yellow elseif owned then T.Success else T.TextMuted
	detail.name.Text = def.Name
	detail.name.TextColor3 = color
	detail.desc.Text = Util.abilityDesc(id, level)
	-- stats: current value, and what the next level changes (green)
	local keys = statKeys(id)
	local now = Util.abilityStats(id, level)
	local nextS = if owned and level < Config.AbilityMaxLevel then Util.abilityStats(id, level + 1) else nil
	for i, refs in detail.stats do
		local k = keys[i]
		refs.row.Visible = k ~= nil
		if k then
			refs.name.Text = STAT_INFO[k].name
			local text = fmtStat(id, k, now[k])
			if nextS and nextS[k] ~= now[k] then
				text ..= `  <font color="#{T.Success:ToHex()}">→ {fmtStat(id, k, nextS[k])}</font>`
			end
			refs.value.Text = text
		end
	end
	for i, pip in detail.pipFrames do
		pip.BackgroundColor3 = if owned and i <= level then T.Accent.Yellow else T.Base
	end
	-- equip buttons: which ability is on each slot now
	local data = State.data
	local loadout = if data and data.loadout then data.loadout else Config.DefaultLoadout
	for s, b in detail.equip do
		local here = Config.Abilities[loadout[s]]
		if slot == s then
			b:SetText("ON"):SetColor("Yellow"):SetEnabled(true)
		elseif not owned then
			b:SetText("EQUIP"):SetColor("Purple"):SetEnabled(false, "Unlock this power first.")
		else
			b:SetText("EQUIP"):SetColor("Purple"):SetEnabled(true)
		end
		b:SetSelected(slot == s)
		b:SetTooltip(if here then `Now: {here.Name}` else "Empty slot")
	end
	detail.equipLabel.Text = if slot then "MOVE TO ANOTHER SLOT" else "EQUIP TO SLOT"
	local text, btnColor, icon, enabled, reason, onClick = abilityAction(id)
	detail.button:SetText(text):SetIcon(icon):SetColor(btnColor):SetEnabled(enabled, reason)
	detail.onClick = onClick
end

----------------------------------------------------------------------
renderAll = function()
	if not panel or not UIKit.isOpen(panel) then
		return
	end
	for slot in slots do
		renderSlot(slot)
	end
	for id in tiles do
		renderTile(id)
	end
	renderDetail()
end

function AbilitiesUI.open(id)
	if id and Config.Abilities[id] then
		selected = id
	end
	UIKit.open(panel)
	renderAll()
end

function AbilitiesUI.init()
	local content
	panel, content = UIKit.panel("AbilitiesPanel", "POWER STUDIO", UDim2.fromOffset(960, 620), {
		icon = "bolt",
		accent = "Cyan",
		subtitle = "Unlock powers, level them up, pick your three.",
		currency = { "coins" },
	})
	local left = create("Frame", { Name = "Left", BackgroundTransparency = 1, Size = UDim2.new(0, LEFT_W, 1, 0), Parent = content })
	local strip = create("Frame", { Name = "Loadout", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 84), Parent = left })
	UIKit.list(strip, { horizontal = true, gap = 12 })
	for slot = 1, 3 do
		buildSlot(strip, slot)
	end
	local grid = create("ScrollingFrame", {
		Name = "Grid",
		Position = UDim2.fromOffset(0, 96),
		Size = UDim2.new(1, 0, 1, -96),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent.Cyan,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = left,
	})
	UIKit.grid(grid, UDim2.fromOffset(128, 128), 10)
	UIKit.padding(grid, 0, { top = 4, left = 4, right = 8, bottom = 8 })
	for _, id in Util.sortedKeys(Config.Abilities) do
		buildTile(grid, id)
	end
	buildDetail(content)
	State.DataChanged:Connect(renderAll)
end

return AbilitiesUI
