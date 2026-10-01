-- POWER STUDIO: unlock + upgrade the 12 abilities and build your 3-slot loadout (Q / E / R).
-- Tap an ability's EQUIP, then tap the slot it should go in.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local AbilitiesUI = {}

local C = UIKit.C
local create = UIKit.create

local panel, content, slotRow, grid, hint
local picked = nil

local function iconColor(def)
	return if def.Icon == "ring" or def.Icon == "dash" then C.White else nil
end

local function owned(data, id)
	return data and data.abilities and (data.abilities[id] or 0) > 0
end

local function canUnlock(data, def)
	return data and (data.level >= def.Level or (data.rebirths or 0) > 0)
end

local function pips(parent, level, y)
	local row = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, y), Size = UDim2.fromOffset(90, 10), Parent = parent })
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 4), Parent = row })
	for i = 1, Config.AbilityMaxLevel do
		local pip = create("Frame", { Size = UDim2.fromOffset(14, 10), BackgroundColor3 = if i <= level then C.Yellow else C.Ink, Parent = row })
		UIKit.corner(pip, 4)
	end
end

local render

local function renderSlots(data)
	for _, c in slotRow:GetChildren() do
		if not c:IsA("UIListLayout") then
			c:Destroy()
		end
	end
	local loadout = (data and data.loadout) or Config.DefaultLoadout
	for slot = 1, 3 do
		local id = loadout[slot]
		local def = id and Config.Abilities[id]
		local btn = UIKit.button(slotRow, "", if def then def.Color else "PanelLight", UDim2.fromOffset(170, 112), nil, function()
			if picked then
				Net.get("SetLoadout"):FireServer(slot, picked)
				Sound.play("Equip", 0.45, 1.2)
				picked = nil
			else
				UIKit.toast("Tap EQUIP on an ability first, then this slot.", "Cyan", "bolt")
			end
		end, { order = slot, radius = 20 })
		if def then
			UIKit.icon(btn, def.Icon, 50, UDim2.new(0, 14, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3, color = iconColor(def) })
			UIKit.title(btn, def.Name, { size = UDim2.new(1, -82, 0, 26), pos = UDim2.fromOffset(72, 22), z = 3, maxSize = 20, alignX = Enum.TextXAlignment.Left })
			UIKit.text(btn, `Lv {data and data.abilities[id] or 1}`, { size = UDim2.new(1, -82, 0, 20), pos = UDim2.fromOffset(72, 52), z = 3, maxSize = 18, alignX = Enum.TextXAlignment.Left })
		end
		local key = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(1, -8, 0, 8), Size = UDim2.fromOffset(34, 30), BackgroundColor3 = C.Ink, ZIndex = 6, Parent = btn })
		UIKit.corner(key, 8)
		UIKit.stroke(key, 2, C.White, true)
		UIKit.title(key, Config.LoadoutKeys[slot].Name, { z = 7, maxSize = 20, strokeSize = 0 })
		if picked then
			local glow = UIKit.stroke(btn, 0, C.Yellow, true)
			glow.Name = "PickGlow"
			task.spawn(function()
				while glow.Parent and picked do
					glow.Thickness = 4 + math.sin(os.clock() * 8) * 2
					task.wait()
				end
				if glow.Parent then
					glow.Thickness = 0
				end
			end)
		end
	end
	hint.Text = if picked then `Now tap a slot for {Config.Abilities[picked].Name}` else "Tap EQUIP on any ability, then tap a slot. Upgrade to Lv 5 for big boosts!"
	hint.TextColor3 = if picked then C.Yellow else C.Gray
end

local function abilityCard(data, id, order)
	local def = Config.Abilities[id]
	local level = if owned(data, id) then data.abilities[id] else 1
	local isOwned = owned(data, id)
	local equipped = false
	for _, l in (data and data.loadout) or {} do
		if l == id then
			equipped = true
		end
	end
	local f = create("Frame", { BackgroundColor3 = if isOwned then C.PanelLight else C.Panel, LayoutOrder = order, Parent = grid })
	UIKit.corner(f, 16)
	UIKit.stroke(f, if picked == id then 5 else 3, if picked == id then C.Yellow elseif equipped then C.Green else UIKit.color(def.Color), true)
	local iconBack = create("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 10), Size = UDim2.fromOffset(70, 70), BackgroundColor3 = UIKit.color(def.Color), Parent = f })
	UIKit.corner(iconBack, 35)
	UIKit.stroke(iconBack, 3, C.Ink, true)
	UIKit.icon(iconBack, def.Icon, 48, UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 2, color = iconColor(def) })
	if not isOwned then
		iconBack.BackgroundTransparency = 0.5
	end
	UIKit.title(f, def.Name, { size = UDim2.new(1, -12, 0, 24), pos = UDim2.fromOffset(6, 84), maxSize = 20, color = UIKit.color(def.Color) })
	UIKit.text(f, Util.abilityDesc(id, level), { size = UDim2.new(1, -16, 0, 44), pos = UDim2.fromOffset(8, 110), maxSize = 15 })
	if isOwned then
		pips(f, level, 158)
	end
	if equipped then
		UIKit.title(f, "EQUIPPED", { size = UDim2.fromOffset(110, 20), pos = UDim2.new(0, 6, 0, 6), color = C.Green, maxSize = 16, alignX = Enum.TextXAlignment.Left, rotation = -6 })
	end
	if not isOwned then
		if not canUnlock(data, def) then
			local b = UIKit.button(f, `LEVEL {def.Level}`, "Gray", UDim2.new(1, -16, 0, 44), UDim2.new(0, 8, 1, -52), function() end, { icon = "lock" })
			b:SetAttribute("Disabled", true)
		else
			local affordable = data and data.coins >= def.Price
			UIKit.button(f, Util.formatNumber(def.Price), if affordable then "Green" else "Orange", UDim2.new(1, -16, 0, 44), UDim2.new(0, 8, 1, -52), function()
				Net.get("BuyAbility"):FireServer(id)
			end, { icon = "coin", shine = affordable })
		end
	else
		local maxed = level >= Config.AbilityMaxLevel
		local cost = Util.abilityUpgradeCost(id, level)
		local up = UIKit.button(f, if maxed then "MAX" else Util.short(cost), if maxed then "Gray" elseif data.coins >= cost then "Green" else "Orange", UDim2.new(0.58, -10, 0, 44), UDim2.new(0, 8, 1, -52), function()
			Net.get("UpgradeAbility"):FireServer(id)
		end, { icon = if maxed then nil else "hammer", maxText = 22 })
		up:SetAttribute("Disabled", maxed)
		UIKit.button(f, if picked == id then "PICKED" else "EQUIP", if picked == id then "Yellow" else "Purple", UDim2.new(0.42, -8, 0, 44), UDim2.new(0.58, 0, 1, -52), function()
			picked = if picked == id then nil else id
			render()
		end, { maxText = 20 })
	end
end

render = function()
	if not panel then
		return
	end
	local data = State.data
	renderSlots(data)
	for _, c in grid:GetChildren() do
		if not c:IsA("UIGridLayout") and not c:IsA("UIPadding") then
			c:Destroy()
		end
	end
	for i, id in Util.sortedKeys(Config.Abilities) do
		abilityCard(data, id, i)
	end
	if data then
		UIKit.getPanel(panel).setTitle(`POWER STUDIO  •  {Util.formatNumber(data.coins)} COINS`)
	end
end

function AbilitiesUI.open()
	picked = nil
	UIKit.open(panel)
	render()
end

function AbilitiesUI.init()
	panel, content = UIKit.panel("AbilitiesPanel", "POWER STUDIO", UDim2.fromOffset(900, 590), { icon = "bolt", accent = "Cyan" })
	UIKit.title(content, "YOUR LOADOUT", { size = UDim2.fromOffset(240, 26), color = C.Cyan, alignX = Enum.TextXAlignment.Left, maxSize = 24 })
	slotRow = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 32), Size = UDim2.new(1, 0, 0, 114), Parent = content })
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder, Parent = slotRow })
	hint = UIKit.text(content, "", { size = UDim2.new(0, 300, 0, 60), pos = UDim2.new(1, -300, 0, 50), color = C.Gray, maxSize = 18 })
	grid = create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 156),
		Size = UDim2.new(1, 0, 1, -156),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.Cyan,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	create("UIGridLayout", { CellSize = UDim2.fromOffset(196, 222), CellPadding = UDim2.fromOffset(10, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = grid })
	create("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingBottom = UDim.new(0, 8), Parent = grid })
	State.DataChanged:Connect(function()
		if panel.Visible then
			render()
		end
	end)
end

return AbilitiesUI
