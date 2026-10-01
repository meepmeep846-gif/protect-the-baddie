-- WeaponBar: the hotbar that replaces Roblox's default backpack during matches.
--   * every owned weapon (the equipped one included, so slot numbers never shift) in a fixed
--     order, with live 3D previews, the number key, and the equipped weapon raised + named
--   * 1-9 / 0 equip, L1 / R1 cycle on a controller, tap on touch
--   * ARSENAL: the whole collection in a pop-up grid (non-modal, the fight goes on)
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local WeaponModels = require(Shared.WeaponModels)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local WeaponBar = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme

local MAX_SLOTS = 7 -- visible on the bar; the rest live in the arsenal (keys still reach 1-0)
local SLOT = 62

local KEY_SLOTS = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
	[Enum.KeyCode.Six] = 6,
	[Enum.KeyCode.Seven] = 7,
	[Enum.KeyCode.Eight] = 8,
	[Enum.KeyCode.Nine] = 9,
	[Enum.KeyCode.Zero] = 10,
}

local holder, bar, nameLabel, levelLabel, allButton, hintL, hintR
local arsenal, arsenalGrid, arsenalCount
local slots = {} -- [i] = refs
local cards = {} -- [weaponId] = refs
local containerMaid = UIKit.Maid.new()

----------------------------------------------------------------------
-- data
----------------------------------------------------------------------
local function skin()
	return player:GetAttribute("WeaponSkin")
end

local function isEvolved(id)
	local data = State.data
	return data ~= nil and data.evolved ~= nil and data.evolved[id] == true
end

local function levelOf(id)
	local data = State.data
	return if data and data.weaponLevels then data.weaponLevels[id] or 1 else 1
end

local function displayName(id)
	local stats = Util.weaponStats(id, levelOf(id), isEvolved(id))
	return stats and stats.Name or (Config.Weapons[id] and Config.Weapons[id].Name) or id
end

local function orderOf(tool)
	local def = Config.Weapons[tool:GetAttribute("WeaponId")]
	return def and def.Order or 999
end

-- every weapon tool you own: backpack + the one in your hands
local function ownedTools()
	local out = {}
	local bp = player:FindFirstChildOfClass("Backpack")
	if bp then
		for _, t in bp:GetChildren() do
			if t:IsA("Tool") and t:GetAttribute("WeaponId") then
				table.insert(out, t)
			end
		end
	end
	local char = player.Character
	if char then
		for _, t in char:GetChildren() do
			if t:IsA("Tool") and t:GetAttribute("WeaponId") then
				table.insert(out, t)
			end
		end
	end
	table.sort(out, function(a, b)
		return orderOf(a) < orderOf(b)
	end)
	return out
end

local function equippedTool()
	local char = player.Character
	local t = char and char:FindFirstChildOfClass("Tool")
	if t and t:GetAttribute("WeaponId") then
		return t
	end
	return nil
end

local function equip(tool)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not (hum and tool and tool.Parent) or hum.Health <= 0 then
		return
	end
	if tool.Parent == char then
		hum:UnequipTools()
	else
		hum:EquipTool(tool)
		Sound.play("Equip", 0.35, Sound.vary(1.1, 0.05), 0.08)
	end
end

local function equipIndex(i)
	local tool = ownedTools()[i]
	if tool then
		equip(tool)
	end
end

local function cycle(dir)
	local tools = ownedTools()
	if #tools == 0 then
		return
	end
	local current = equippedTool()
	local i = if current then table.find(tools, current) or 0 else 0
	local nextI = ((i - 1 + dir) % #tools) + 1
	if current == nil and dir < 0 then
		nextI = #tools
	end
	equip(tools[nextI])
end

----------------------------------------------------------------------
-- previews
----------------------------------------------------------------------
-- drop a live 3D weapon model into a ViewportFrame (skipped if it already shows this weapon)
local function mountPreview(vp, id)
	local key = id .. ":" .. tostring(isEvolved(id)) .. ":" .. tostring(skin() or "")
	if vp:GetAttribute("PreviewKey") == key then
		return
	end
	vp:ClearAllChildren()
	local ok, model = pcall(WeaponModels.preview, id, { evolved = isEvolved(id), skin = skin() })
	if ok and model then
		local cf, size = model:GetBoundingBox()
		local center = cf.Position
		model.PrimaryPart = nil
		model.WorldPivot = CFrame.new(center)
		model.Parent = vp
		local cam = Instance.new("Camera")
		cam.FieldOfView = 30
		local dist = math.max(size.X, size.Y, size.Z) / (2 * math.tan(math.rad(15))) * 1.12
		cam.CFrame = CFrame.lookAt(center + Vector3.new(dist, dist * 0.15, dist * 0.2), center)
		cam.Parent = vp
		vp.CurrentCamera = cam
	end
	vp:SetAttribute("PreviewKey", key)
end

local function faceColors(color)
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, T.lighter(color, 0.35)),
		ColorSequenceKeypoint.new(1, T.darker(color, 0.25)),
	})
end

----------------------------------------------------------------------
-- hotbar slots
----------------------------------------------------------------------
local function buildSlot(i)
	local btn = create("TextButton", {
		Name = "Slot" .. i,
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(SLOT, SLOT + 8),
		LayoutOrder = i,
		Visible = false,
		SelectionImageObject = UIKit.SelectionRing,
		Parent = bar,
	})
	local face = create("Frame", {
		Name = "Face",
		BackgroundColor3 = Color3.new(1, 1, 1),
		Size = UDim2.fromOffset(SLOT, SLOT),
		Position = UDim2.fromOffset(0, 8),
		ZIndex = 2,
		Parent = btn,
	})
	UIKit.corner(face, T.Radius.M)
	local stroke = UIKit.stroke(face, 3, T.Ink, true)
	local grad = create("UIGradient", { Rotation = 90, Parent = face })
	local vp = create("ViewportFrame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(3, 3),
		Size = UDim2.new(1, -6, 1, -6),
		Ambient = Color3.fromRGB(190, 180, 210),
		LightColor = Color3.new(1, 1, 1),
		LightDirection = Vector3.new(-0.6, -1, -0.4),
		ZIndex = 3,
		Parent = face,
	})
	local key = create("Frame", { Name = "Key", BackgroundColor3 = T.Ink, Position = UDim2.fromOffset(-5, -5), Size = UDim2.fromOffset(22, 22), ZIndex = 5, Parent = face })
	UIKit.corner(key, T.Radius.S)
	UIKit.label(key, tostring(i % 10), { style = "hud", font = T.Font.Display, size = UDim2.fromScale(0.8, 0.8), pos = UDim2.fromScale(0.5, 0.52), anchor = Vector2.new(0.5, 0.5), max = 14, z = 6, stroke = 0 })
	local evo = UIKit.icon(face, "star", 20, UDim2.new(1, -2, 0, -6), { anchor = Vector2.new(1, 0), z = 6 })
	evo.Visible = false
	btn.Activated:Connect(function()
		equipIndex(i)
	end)
	local scale = create("UIScale", { Parent = btn })
	btn.MouseEnter:Connect(function()
		if UIKit.inputMode() ~= "Touch" then
			UIKit.tween(scale, T.Motion.Fast, { Scale = 1.06 })
			local s = slots[i]
			if s and s.id then
				UIKit.showTooltip(btn, `<b>{displayName(s.id)}</b>  Lv {levelOf(s.id)}\n{Config.Weapons[s.id].Desc}`)
			end
		end
	end)
	btn.MouseLeave:Connect(function()
		UIKit.tween(scale, T.Motion.Fast, { Scale = 1 })
		UIKit.hideTooltip(btn)
	end)
	slots[i] = { btn = btn, face = face, stroke = stroke, grad = grad, vp = vp, key = key, evo = evo, id = nil, equipped = nil }
end

local function refreshSlots()
	if not bar then
		return
	end
	local tools = ownedTools()
	local equipped = equippedTool()
	local equippedId = equipped and equipped:GetAttribute("WeaponId")
	for i = 1, MAX_SLOTS do
		local s = slots[i]
		local tool = tools[i]
		local id = tool and tool:GetAttribute("WeaponId")
		local def = id and Config.Weapons[id]
		s.btn.Visible = def ~= nil
		if def then
			if s.id ~= id then
				s.id = id
				s.grad.Color = faceColors(def.Color)
			end
			mountPreview(s.vp, id)
			s.evo.Visible = isEvolved(id)
			local on = tool == equipped
			if s.equipped ~= on then
				s.equipped = on
				s.stroke.Color = if on then T.Text else T.Ink
				s.stroke.Thickness = if on then 4 else 3
				UIKit.tween(s.face, T.Motion.Fast, { Position = UDim2.fromOffset(0, if on then 0 else 8) }, Enum.EasingStyle.Back)
				s.key.BackgroundColor3 = if on then T.Selected else T.Ink
			end
		else
			s.id = nil
			s.equipped = nil
		end
	end
	allButton.Instance.Visible = #tools > 0
	allButton:SetText(if #tools > MAX_SLOTS then `+{#tools - MAX_SLOTS}` else "ALL")
	if equippedId then
		nameLabel.Text = string.upper(displayName(equippedId))
		nameLabel.TextColor3 = if isEvolved(equippedId) then T.Accent.Pink else T.Text
		levelLabel.Text = if isEvolved(equippedId) then "EVOLVED" else `LV {levelOf(equippedId)}`
		nameLabel.Parent.Visible = not (arsenal and arsenal.Visible)
	else
		nameLabel.Parent.Visible = #tools > 0 and not (arsenal and arsenal.Visible)
		nameLabel.Text = if #tools > 0 then "PICK A WEAPON" else ""
		nameLabel.TextColor3 = T.TextMuted
		levelLabel.Text = if UIKit.inputMode() == "Gamepad" then "L1 / R1" elseif UIKit.inputMode() == "Mouse" then "1 - 9" else "TAP"
	end
end

----------------------------------------------------------------------
-- arsenal (the whole collection)
----------------------------------------------------------------------
local function buildCard(id)
	local def = Config.Weapons[id]
	local card = create("TextButton", {
		Name = "Card_" .. id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = T.Raised,
		LayoutOrder = def.Order,
		SelectionImageObject = UIKit.SelectionRing,
		ZIndex = 2,
		Parent = arsenalGrid,
	})
	UIKit.corner(card, T.Radius.L)
	local border = UIKit.stroke(card, 3, T.Ink, true)
	local well = create("Frame", { BackgroundColor3 = Color3.new(1, 1, 1), Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 0, 96), ZIndex = 3, Parent = card })
	UIKit.corner(well, T.Radius.M)
	create("UIGradient", { Rotation = 90, Color = faceColors(def.Color), Parent = well })
	local vp = create("ViewportFrame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Ambient = Color3.fromRGB(190, 180, 210), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-0.6, -1, -0.4), ZIndex = 4, Parent = well })
	local name = UIKit.label(card, "", { style = "heading", size = UDim2.new(1, -12, 0, 22), pos = UDim2.fromOffset(6, 110), max = 17, z = 3 })
	local lvl = UIKit.label(card, "", { style = "small", size = UDim2.new(1, -12, 0, 16), pos = UDim2.fromOffset(6, 134), max = 14, z = 3 })
	local action = UIKit.label(card, "", { style = "display", size = UDim2.new(1, -12, 0, 18), pos = UDim2.new(0, 6, 1, -24), max = 15, z = 3, stroke = 2 })
	card.Activated:Connect(function()
		-- cards only ever equip (the hotbar keys toggle, like Roblox's own backpack)
		local current = equippedTool()
		if current and current:GetAttribute("WeaponId") == id then
			UIKit.punch(card, 1.05, 0.2)
			return
		end
		for i, t in ownedTools() do
			if t:GetAttribute("WeaponId") == id then
				equipIndex(i)
				break
			end
		end
	end)
	cards[id] = { btn = card, vp = vp, name = name, lvl = lvl, action = action, border = border }
end

local function refreshArsenal()
	if not (arsenal and arsenal.Visible) then
		return
	end
	local tools = ownedTools()
	local owned = {}
	for _, t in tools do
		owned[t:GetAttribute("WeaponId")] = true
	end
	local equipped = equippedTool()
	local equippedId = equipped and equipped:GetAttribute("WeaponId")
	arsenalCount.Text = `{#tools} WEAPON{if #tools == 1 then "" else "S"}`
	for _, id in Util.sortedKeys(Config.Weapons) do
		if owned[id] and not cards[id] then
			buildCard(id)
		end
		local r = cards[id]
		if r then
			r.btn.Visible = owned[id] == true
			if owned[id] then
				mountPreview(r.vp, id)
				r.name.Text = displayName(id)
				r.lvl.Text = if isEvolved(id) then "EVOLVED" else `Lv {levelOf(id)}`
				r.lvl.TextColor3 = if isEvolved(id) then T.Accent.Pink else T.TextMuted
				local on = id == equippedId
				r.border.Color = if on then T.Selected else T.Ink
				r.border.Thickness = if on then 4 else 3
				r.action.Text = if on then "EQUIPPED" elseif UIKit.inputMode() == "Touch" then "TAP TO EQUIP" else "EQUIP"
				r.action.TextColor3 = if on then T.Success else T.Text
			end
		end
	end
end

local function buildArsenal()
	arsenal = create("Frame", {
		Name = "Arsenal",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -128),
		Size = UDim2.fromOffset(640, 410),
		BackgroundColor3 = T.Surface,
		Visible = false,
		ZIndex = T.Layer.HudOverlay + 10,
		Parent = holder,
	})
	arsenal:SetAttribute("AllowOverlap", true)
	UIKit.corner(arsenal, T.Radius.XL)
	UIKit.stroke(arsenal, T.Stroke.Thick, T.Ink, true)
	local header = create("Frame", { BackgroundColor3 = T.Accent.Purple, Size = UDim2.new(1, 0, 0, 58), ZIndex = T.Layer.HudOverlay + 11, Parent = arsenal })
	UIKit.corner(header, T.Radius.XL)
	UIKit.shade(header, 0.22)
	create("Frame", { BackgroundColor3 = T.Accent.Purple, BorderSizePixel = 0, Position = UDim2.new(0, 0, 1, -22), Size = UDim2.new(1, 0, 0, 22), ZIndex = T.Layer.HudOverlay + 11, Parent = header })
	UIKit.icon(header, "sword", 40, UDim2.new(0, 14, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = T.Layer.HudOverlay + 12 })
	UIKit.label(header, "ARSENAL", { style = "title", size = UDim2.new(0.5, -60, 0, 34), pos = UDim2.new(0, 62, 0.5, 0), anchor = Vector2.new(0, 0.5), alignX = "Left", max = 30, z = T.Layer.HudOverlay + 12, strokeColor = T.inkFor(T.Accent.Purple) })
	arsenalCount = UIKit.label(header, "", { style = "display", size = UDim2.fromOffset(160, 22), pos = UDim2.new(1, -70, 0.5, 0), anchor = Vector2.new(1, 0.5), alignX = "Right", max = 18, z = T.Layer.HudOverlay + 12, stroke = 2 })
	local close = UIKit.iconButton(header, "x", "Red", 42, UDim2.new(1, -10, 0.5, -2), function()
		WeaponBar.setArsenal(false)
	end, { anchor = Vector2.new(1, 0.5), z = T.Layer.HudOverlay + 13 })
	local _ = close
	arsenalGrid = create("ScrollingFrame", {
		Name = "Grid",
		Position = UDim2.fromOffset(12, 68),
		Size = UDim2.new(1, -24, 1, -80),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent.Purple,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ZIndex = T.Layer.HudOverlay + 11,
		Parent = arsenal,
	})
	UIKit.grid(arsenalGrid, UDim2.fromOffset(142, 178), 10)
	UIKit.padding(arsenalGrid, 0, { top = 4, left = 4, right = 4, bottom = 8 })
end

function WeaponBar.setArsenal(on)
	if arsenal.Visible == on then
		return
	end
	arsenal.Visible = on
	-- the arsenal marks what's equipped itself; the name row would just peek out underneath
	if nameLabel.Text ~= "" then
		nameLabel.Parent.Visible = not on
	end
	if on then
		refreshArsenal()
		UIKit.punch(arsenal, 1.04, 0.25)
		Sound.play("Panel", 0.3, 1.1)
	end
	UIKit.hideTooltip()
end

----------------------------------------------------------------------
-- default backpack / health suppression
----------------------------------------------------------------------
-- our hotbar + health bar replace Roblox's; the intro cinematic re-enables every CoreGui,
-- so this runs again whenever something might have turned them back on
local function suppressCoreGui()
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
	end)
end

local function hookContainers()
	containerMaid:clean()
	local function watch(container, onlyTools)
		containerMaid:give(container.ChildAdded:Connect(function(c)
			if not onlyTools or c:IsA("Tool") then
				task.defer(refreshSlots)
				task.defer(refreshArsenal)
			end
		end))
		containerMaid:give(container.ChildRemoved:Connect(function(c)
			if not onlyTools or c:IsA("Tool") then
				task.defer(refreshSlots)
				task.defer(refreshArsenal)
			end
		end))
	end
	local bp = player:FindFirstChildOfClass("Backpack")
	if bp then
		watch(bp, false)
	end
	if player.Character then
		watch(player.Character, true)
	end
	refreshSlots()
end

----------------------------------------------------------------------
-- layout
----------------------------------------------------------------------
local function applyLayout()
	local mode = UIKit.inputMode()
	hintL.Visible = mode == "Gamepad"
	hintR.Visible = mode == "Gamepad"
	-- desktop: between your health (left) and the abilities (right); touch: centred, clear of the thumbstick
	bar.Position = UDim2.new(0.5, 0, 1, if UIKit.isCompact() then -10 else -30)
	nameLabel.Parent.Position = UDim2.new(0.5, 0, 1, if UIKit.isCompact() then -86 else -106)
	refreshSlots()
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function WeaponBar.init()
	local _, root = UIKit.screen()
	holder = create("Frame", { Name = "WeaponBar", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = State.inMatch, ZIndex = T.Layer.Hud, Parent = root })
	bar = create("Frame", { Name = "Hotbar", AnchorPoint = Vector2.new(0.5, 1), Size = UDim2.fromOffset(600, SLOT + 8), BackgroundTransparency = 1, Parent = holder })
	UIKit.list(bar, { horizontal = true, gap = 6, alignX = "Center", alignY = "Bottom" })
	-- controller hints at both ends of the bar (L1 / R1 cycle)
	hintL = create("ImageLabel", { Name = "L1", BackgroundTransparency = 1, Image = UserInputService:GetImageForKeyCode(Enum.KeyCode.ButtonL1) or "", Size = UDim2.fromOffset(30, 30), LayoutOrder = 0, Visible = false, Parent = bar })
	hintR = create("ImageLabel", { Name = "R1", BackgroundTransparency = 1, Image = UserInputService:GetImageForKeyCode(Enum.KeyCode.ButtonR1) or "", Size = UDim2.fromOffset(30, 30), LayoutOrder = 100, Visible = false, Parent = bar })
	for i = 1, MAX_SLOTS do
		buildSlot(i)
	end
	allButton = UIKit.Button(bar, "ALL", { color = "Purple", size = UDim2.fromOffset(SLOT, SLOT + 4), order = 99, radius = T.Radius.M, depth = 4, max = 18, tooltip = "Your whole arsenal", onClick = function()
		WeaponBar.setArsenal(not arsenal.Visible)
	end })
	-- equipped weapon name above the bar
	local nameRow = create("Frame", { Name = "Equipped", AnchorPoint = Vector2.new(0.5, 1), Size = UDim2.fromOffset(420, 24), BackgroundTransparency = 1, Parent = holder })
	UIKit.list(nameRow, { horizontal = true, gap = 12, alignX = "Center", alignY = "Center" })
	nameLabel = create("TextLabel", { BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), Font = T.Font.Display, TextSize = 22, TextColor3 = T.Text, Text = "", LayoutOrder = 1, Parent = nameRow })
	UIKit.stroke(nameLabel, 2.5, T.Ink)
	levelLabel = create("TextLabel", { BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 20), Font = T.Font.Display, TextSize = 16, TextColor3 = T.Accent.Cyan, Text = "", LayoutOrder = 2, Parent = nameRow })
	UIKit.stroke(levelLabel, 2, T.Ink)
	buildArsenal()
	UIKit.onLayout(applyLayout)

	-- number keys 1-9 / 0, L1 / R1
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or not State.inMatch or not holder.Visible then
			return
		end
		local i = KEY_SLOTS[input.KeyCode]
		if i then
			equipIndex(i)
		elseif input.KeyCode == Enum.KeyCode.ButtonL1 and not UIKit.anyOpen() then
			cycle(-1)
		elseif input.KeyCode == Enum.KeyCode.ButtonR1 and not UIKit.anyOpen() then
			cycle(1)
		elseif input.KeyCode == Enum.KeyCode.DPadUp and not UIKit.anyOpen() then
			WeaponBar.setArsenal(not arsenal.Visible)
		elseif input.KeyCode == Enum.KeyCode.ButtonB and arsenal.Visible then
			WeaponBar.setArsenal(false)
		end
	end)

	State.InMatchChanged:Connect(function(inMatch)
		holder.Visible = inMatch
		if not inMatch then
			WeaponBar.setArsenal(false)
		else
			suppressCoreGui()
			task.defer(hookContainers)
		end
	end)
	player.CharacterAdded:Connect(function()
		suppressCoreGui()
		task.defer(hookContainers)
	end)
	player.ChildAdded:Connect(function(c)
		if c:IsA("Backpack") then
			task.defer(hookContainers)
		end
	end)
	player:GetAttributeChangedSignal("PTB_IntroDone"):Connect(suppressCoreGui)
	player:GetAttributeChangedSignal("WeaponSkin"):Connect(function()
		refreshSlots()
		refreshArsenal()
	end)
	local dataSig = nil
	State.DataChanged:Connect(function(data)
		-- names / levels / evolutions only; coins changing every kill shouldn't touch the bar
		local sig = ""
		for _, id in Util.sortedKeys(data.weaponLevels or {}) do
			sig ..= `{id}{data.weaponLevels[id]}{data.evolved and data.evolved[id] and "e" or ""};`
		end
		if sig ~= dataSig then
			dataSig = sig
			refreshSlots()
			refreshArsenal()
		end
	end)
	suppressCoreGui()
	hookContainers()
end

return WeaponBar
