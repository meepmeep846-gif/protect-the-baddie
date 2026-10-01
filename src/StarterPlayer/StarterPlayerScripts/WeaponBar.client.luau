-- LEMONADE_UI_SCALE_CONVERTER (managed by Lemonade, do not edit or remove)
-- Rewrites pixel (Offset) sizing on every GuiObject under the ScreenGuis this
-- script creates into Scale relative to the parent, so the UI keeps its
-- authored proportions on phones, tablets and other resolutions. Absolute
-- geometry is read first and written second, so the result is pixel-identical
-- at the viewport it was built for.
local lemonadeUiScale_LAYOUT_CLASSES = { "UIListLayout", "UIGridLayout", "UIPageLayout", "UITableLayout" }

local function lemonadeUiScale_resolve(udim: UDim, extent: number): number
	return udim.Scale * extent + udim.Offset
end

local function lemonadeUiScale_hasLayout(parent: Instance): boolean
	for _, className in lemonadeUiScale_LAYOUT_CLASSES do
		if parent:FindFirstChildWhichIsA(className) then
			return true
		end
	end
	return false
end

local function lemonadeUiScale_contentBox(parent: GuiBase2d): (Vector2, Vector2)
	local size = parent.AbsoluteSize
	local origin = parent.AbsolutePosition
	local padding = parent:FindFirstChildWhichIsA("UIPadding")
	if not padding then
		return origin, size
	end
	local left = lemonadeUiScale_resolve(padding.PaddingLeft, size.X)
	local right = lemonadeUiScale_resolve(padding.PaddingRight, size.X)
	local top = lemonadeUiScale_resolve(padding.PaddingTop, size.Y)
	local bottom = lemonadeUiScale_resolve(padding.PaddingBottom, size.Y)
	return origin + Vector2.new(left, top), size - Vector2.new(left + right, top + bottom)
end

local function lemonadeUiScale_toScale(absolute: Vector2, content: Vector2): UDim2
	return UDim2.fromScale(absolute.X / content.X, absolute.Y / content.Y)
end

local function lemonadeUiScale_planObject(object: GuiObject, plan: { () -> () })
	local parent = object.Parent
	if not (parent and parent:IsA("GuiBase2d")) then
		return
	end
	if parent:FindFirstChildWhichIsA("UIGridLayout") then
		return
	end
	local contentOrigin, content = lemonadeUiScale_contentBox(parent)
	if content.X <= 0 or content.Y <= 0 then
		return
	end
	local absoluteSize = object.AbsoluteSize
	local size = object.Size
	local automatic = object.AutomaticSize
	local scaled = lemonadeUiScale_toScale(absoluteSize, content)
	local keepX = automatic == Enum.AutomaticSize.X or automatic == Enum.AutomaticSize.XY
	local keepY = automatic == Enum.AutomaticSize.Y or automatic == Enum.AutomaticSize.XY
	local newSize = UDim2.new(if keepX then size.X else scaled.X, if keepY then size.Y else scaled.Y)
	local positionManaged = lemonadeUiScale_hasLayout(parent)
	local anchored = object.AbsolutePosition - contentOrigin + object.AnchorPoint * absoluteSize
	local newPosition = lemonadeUiScale_toScale(anchored, content)
	local pureOffset = size.X.Scale == 0 and size.Y.Scale == 0 and absoluteSize.X > 0 and absoluteSize.Y > 0
	local fixedShape = pureOffset and automatic == Enum.AutomaticSize.None
	local aspect = if fixedShape and not object:FindFirstChildWhichIsA("UIAspectRatioConstraint")
		then absoluteSize.X / absoluteSize.Y
		else nil
	table.insert(plan, function()
		object.Size = newSize
		if not positionManaged then
			object.Position = newPosition
		end
		if aspect then
			local constraint = Instance.new("UIAspectRatioConstraint")
			constraint.AspectRatio = aspect
			constraint.Parent = object
		end
	end)
end

local function lemonadeUiScale_planHelpers(object: GuiBase2d, plan: { () -> () })
	local _, content = lemonadeUiScale_contentBox(object)
	local size = object.AbsoluteSize
	for _, child in object:GetChildren() do
		if child:IsA("UIGridLayout") then
			local cell = Vector2.new(
				lemonadeUiScale_resolve(child.CellSize.X, content.X),
				lemonadeUiScale_resolve(child.CellSize.Y, content.Y)
			)
			local gap = Vector2.new(
				lemonadeUiScale_resolve(child.CellPadding.X, content.X),
				lemonadeUiScale_resolve(child.CellPadding.Y, content.Y)
			)
			table.insert(plan, function()
				child.CellSize = lemonadeUiScale_toScale(cell, content)
				child.CellPadding = lemonadeUiScale_toScale(gap, content)
			end)
		elseif child:IsA("UIListLayout") then
			local extent = if child.FillDirection == Enum.FillDirection.Horizontal then content.X else content.Y
			local gap = lemonadeUiScale_resolve(child.Padding, extent)
			table.insert(plan, function()
				child.Padding = UDim.new(gap / extent, 0)
			end)
		elseif child:IsA("UIPadding") then
			local left = lemonadeUiScale_resolve(child.PaddingLeft, size.X)
			local right = lemonadeUiScale_resolve(child.PaddingRight, size.X)
			local top = lemonadeUiScale_resolve(child.PaddingTop, size.Y)
			local bottom = lemonadeUiScale_resolve(child.PaddingBottom, size.Y)
			table.insert(plan, function()
				child.PaddingLeft = UDim.new(left / size.X, 0)
				child.PaddingRight = UDim.new(right / size.X, 0)
				child.PaddingTop = UDim.new(top / size.Y, 0)
				child.PaddingBottom = UDim.new(bottom / size.Y, 0)
			end)
		elseif child:IsA("UICorner") then
			local shortest = math.min(size.X, size.Y)
			local radius = lemonadeUiScale_resolve(child.CornerRadius, shortest)
			table.insert(plan, function()
				child.CornerRadius = UDim.new(radius / shortest, 0)
			end)
		end
	end
end

local function lemonadeUiScale_hasOwnScale(screenGui: ScreenGui): boolean
	for _, descendant in screenGui:GetDescendants() do
		if descendant:IsA("UIScale") and not descendant.Parent:IsA("GuiButton") then
			return true
		end
	end
	return false
end

local function lemonadeUiScale_convert(screenGui: ScreenGui)
	if screenGui.AbsoluteSize.X <= 0 or screenGui.AbsoluteSize.Y <= 0 then
		return
	end
	-- A UIScale is the tree's own responsiveness: AbsoluteSize already carries
	-- its factor, so rewriting to Scale would apply it twice on the next
	-- viewport change while fixed TextSizes only get it once.
	if lemonadeUiScale_hasOwnScale(screenGui) then
		return
	end
	local plan: { () -> () } = {}
	for _, descendant in screenGui:GetDescendants() do
		if descendant:IsA("GuiObject") then
			lemonadeUiScale_planObject(descendant, plan)
			if descendant.AbsoluteSize.X > 0 and descendant.AbsoluteSize.Y > 0 then
				lemonadeUiScale_planHelpers(descendant, plan)
			end
		end
	end
	for _, apply in plan do
		apply()
	end
end

local lemonadeUiScale_RunService = game:GetService("RunService")
if lemonadeUiScale_RunService:IsRunning() and lemonadeUiScale_RunService:IsClient() then
	local playerGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	playerGui.ChildAdded:Connect(function(child)
		if not child:IsA("ScreenGui") then
			return
		end
		task.defer(function()
			lemonadeUiScale_RunService.RenderStepped:Wait()
			lemonadeUiScale_convert(child)
		end)
	end)
end

-- layout: hud-zone-system
-- WEAPONBAR: replaces the default Roblox hotbar + backpack during matches.
-- Bottom-left zone: slots with live 3D previews of every owned weapon (same models as the shop),
-- number keys 1-9/0 to equip, and an ARSENAL panel that shows the whole collection as a grid.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local StarterGui = game:GetService("StarterGui")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Util = require(Shared:WaitForChild("Util"))
local WeaponModels = require(Shared:WaitForChild("WeaponModels"))

local client = script.Parent:WaitForChild("Client")
local Lib = client:WaitForChild("Lib")
local UIKit = require(Lib:WaitForChild("UIKit"))
local State = require(Lib:WaitForChild("State"))

local SLOT = 74
local MAX_SLOTS = 10
local STUDS = "rbxassetid://92521981645530"

local player = Players.LocalPlayer
local C = UIKit.C
local create = UIKit.create

local holder, hotbarRow, arsenalBtn
local panel, panelCount, panelGrid
local slots = {} -- [i] = slot refs
local cards = {} -- [weaponId] = card refs
local refreshHotbar, refreshArsenal

local KEY_SLOTS = {
	[Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4, [Enum.KeyCode.Five] = 5, [Enum.KeyCode.Six] = 6,
	[Enum.KeyCode.Seven] = 7, [Enum.KeyCode.Eight] = 8, [Enum.KeyCode.Nine] = 9,
	[Enum.KeyCode.Zero] = 10,
}

-- chunky press feedback for the custom buttons (slots, cards, close, toggle)
local function pressFeedback(button)
	local scale = create("UIScale", { Parent = button })
	button.MouseEnter:Connect(function()
		UIKit.tween(scale, 0.1, { Scale = 1.06 })
	end)
	button.MouseLeave:Connect(function()
		UIKit.tween(scale, 0.1, { Scale = 1 })
	end)
	button.MouseButton1Down:Connect(function()
		UIKit.tween(scale, 0.08, { Scale = 0.94 })
	end)
	button.MouseButton1Up:Connect(function()
		UIKit.tween(scale, 0.15, { Scale = 1.06 })
	end)
end

local function skin()
	return player:GetAttribute("WeaponSkin")
end

local function weaponOrder(tool)
	local def = Config.Weapons[tool:GetAttribute("WeaponId")]
	return def and def.Order or 999
end

local function ownedTools()
	local bp = player:FindFirstChildOfClass("Backpack")
	local out = {}
	if bp then
		for _, t in bp:GetChildren() do
			if t:IsA("Tool") and t:GetAttribute("WeaponId") then
				table.insert(out, t)
			end
		end
		table.sort(out, function(a, b)
			return weaponOrder(a) < weaponOrder(b)
		end)
	end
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

local function isEvolved(id)
	local data = State.data
	return data ~= nil and data.evolved ~= nil and data.evolved[id] == true
end

local function displayName(id)
	local data = State.data
	local level = if data and data.weaponLevels then data.weaponLevels[id] or 1 else 1
	local stats = Util.weaponStats(id, level, isEvolved(id))
	return stats and stats.Name or (Config.Weapons[id] and Config.Weapons[id].Name) or id
end

-- faces per weapon: white shine -> weapon color (3-stop, like the shop's accent cards)
local function faceGradient(face, color)
	for _, c in face:GetChildren() do
		if c:IsA("UIGradient") then
			c:Destroy()
		end
	end
	return create("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)),
			ColorSequenceKeypoint.new(0.1, UIKit.lighter(color, 0.35)),
			ColorSequenceKeypoint.new(1, color),
		}),
		Parent = face,
	})
end

local function studsOverlay(parent, tileSize, z)
	return create("ImageLabel", {
		Name = "Studs",
		BackgroundTransparency = 1,
		Image = STUDS,
		ImageTransparency = 0.55,
		ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.fromOffset(tileSize, tileSize),
		Size = UDim2.fromScale(1, 1),
		ZIndex = z,
		Parent = parent,
	})
end

-- drop a live 3D weapon model into a ViewportFrame (cached per viewport via an attribute)
local function mountPreview(vp, id, evolved, ctxKey)
	local key = ctxKey .. ":" .. id .. ":" .. tostring(evolved == true) .. ":" .. tostring(skin() or "")
	if vp:GetAttribute("PreviewKey") == key then
		return
	end
	for _, c in vp:GetChildren() do
		c:Destroy()
	end
	local ok, model = pcall(WeaponModels.preview, id, { evolved = evolved, skin = skin() })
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

local function equip(tool)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not (hum and tool and tool.Parent) then
		return
	end
	if tool.Parent == char then
		hum:UnequipTools()
	else
		hum:EquipTool(tool)
	end
end

local function equipById(id)
	for _, t in ownedTools() do
		if t:GetAttribute("WeaponId") == id then
			equip(t)
			return
		end
	end
end

----------------------------------------------------------------------
-- hotbar slots (bottom-left zone)
----------------------------------------------------------------------
local function refreshSlot(i, tool)
	local s = slots[i]
	if not s then
		return
	end
	for _, c in s.conns do
		c:Disconnect()
	end
	s.conns = {}
	if not tool then
		s.btn.Visible = false
		return
	end
	local id = tool:GetAttribute("WeaponId")
	local def = Config.Weapons[id]
	if not def then
		s.btn.Visible = false
		return
	end
	s.btn.Visible = true
	faceGradient(s.face, def.Color)
	mountPreview(s.vp, id, isEvolved(id), "slot" .. i)
	s.name.Text = displayName(id)
	if equippedTool() == tool then
		s.border.Color = Color3.new(1, 1, 1)
		s.border.Thickness = 4
	else
		s.border.Color = C.Ink
		s.border.Thickness = 4
	end
	table.insert(s.conns, tool.AncestryChanged:Connect(function()
		task.defer(refreshHotbar)
	end))
end

function refreshHotbar()
	if not hotbarRow then
		return
	end
	local tools = ownedTools()
	for i = 1, MAX_SLOTS do
		refreshSlot(i, tools[i])
	end
	refreshArsenal()
end

local function buildSlot(i)
	local btn = create("TextButton", {
		Name = "Slot" .. i,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.1,
		Size = UDim2.fromOffset(SLOT, SLOT),
		LayoutOrder = i,
		Visible = false,
		ZIndex = 6,
		Parent = hotbarRow,
	})
	UIKit.corner(btn, 12)
	local border = UIKit.stroke(btn, 4, C.Ink, true)
	local face = create("Frame", {
		Name = "Face",
		BackgroundColor3 = C.Gray,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0.9, 0),
		Position = UDim2.new(0, 0, 0.05, 0),
		ZIndex = 7,
		Parent = btn,
	})
	UIKit.corner(face, 10)
	studsOverlay(face, 68, 8)
	local vp = create("ViewportFrame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(4, 3),
		Size = UDim2.new(1, -8, 1, -22),
		ZIndex = 9,
		Parent = face,
	})
	local name = UIKit.text(face, "", {
		size = UDim2.new(1, -6, 0, 14),
		pos = UDim2.new(0, 3, 1, -16),
		maxSize = 12,
		strokeSize = 2,
		z = 10,
	})
	UIKit.title(face, tostring(i % 10), {
		size = UDim2.fromOffset(20, 16),
		pos = UDim2.fromOffset(4, 2),
		alignX = Enum.TextXAlignment.Left,
		maxSize = 13,
		strokeSize = 2,
		z = 10,
	})
	btn.Activated:Connect(function()
		local tool = ownedTools()[i]
		if tool then
			equip(tool)
		end
	end)
	pressFeedback(btn)
	slots[i] = { btn = btn, vp = vp, name = name, face = face, border = border, conns = {} }
end

----------------------------------------------------------------------
-- arsenal panel (the inventory)
----------------------------------------------------------------------
local CARD_W, CARD_H = 172, 232

local function buildCard(id)
	local def = Config.Weapons[id]
	local card = create("TextButton", {
		Name = "Card_" .. id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.Ink,
		LayoutOrder = def.Order,
		Visible = false,
		ZIndex = 42,
		Parent = panelGrid,
	})
	UIKit.corner(card, 14)
	local border = UIKit.stroke(card, 4, C.Ink, true)
	local face = create("Frame", {
		Name = "Face",
		BackgroundColor3 = C.Gray,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0.94, 0),
		Position = UDim2.new(0, 0, 0.03, 0),
		ZIndex = 43,
		Parent = card,
	})
	UIKit.corner(face, 12)
	studsOverlay(face, 110, 44)
	local vp = create("ViewportFrame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 116),
		ZIndex = 46,
		Parent = face,
	})
	local name = UIKit.title(face, "", {
		size = UDim2.new(1, -12, 0, 22),
		pos = UDim2.fromOffset(6, 128),
		color = C.White,
		maxSize = 18,
		strokeSize = 2,
		z = 46,
	})
	local lvl = UIKit.text(face, "", {
		size = UDim2.new(1, -12, 0, 16),
		pos = UDim2.fromOffset(6, 150),
		maxSize = 14,
		strokeSize = 2,
		z = 46,
	})
	local action = UIKit.text(face, "", {
		size = UDim2.new(1, -12, 0, 20),
		pos = UDim2.new(0, 6, 1, -26),
		maxSize = 16,
		strokeSize = 2.5,
		z = 46,
	})
	card.Activated:Connect(function()
		equipById(id)
	end)
	pressFeedback(card)
	cards[id] = { btn = card, vp = vp, name = name, lvl = lvl, action = action, border = border, face = face }
end

function refreshArsenal()
	if not (panel and panel.Visible) then
		return
	end
	for _, r in cards do
		r.btn.Visible = false
	end
	local tools = ownedTools()
	local byId = {}
	for _, t in tools do
		byId[t:GetAttribute("WeaponId")] = t
	end
	local equipped = equippedTool()
	local equippedId = equipped and equipped:GetAttribute("WeaponId") or nil
	panelCount.Text = tostring(#tools) .. " GUNS"
	for _, id in Util.sortedKeys(Config.Weapons) do
		if byId[id] then
			local r = cards[id]
			if not r then
				buildCard(id)
				r = cards[id]
			end
			r.btn.Visible = true
			faceGradient(r.face, Config.Weapons[id].Color)
			mountPreview(r.vp, id, isEvolved(id), "arsenal")
			r.name.Text = displayName(id)
			local data = State.data
			local level = if data and data.weaponLevels then data.weaponLevels[id] or 1 else 1
			r.lvl.Text = if isEvolved(id) then "EVOLVED" else `Lv {level}`
			r.lvl.TextColor3 = if isEvolved(id) then Color3.new(1, 1, 1) else Color3.fromRGB(30, 20, 50)
			if id == equippedId then
				r.border.Color = Color3.new(1, 1, 1)
				r.border.Thickness = 4
				r.action.Text = "EQUIPPED"
				r.action.TextColor3 = Color3.fromRGB(24, 110, 40)
			else
				r.border.Color = C.Ink
				r.border.Thickness = 4
				r.action.Text = "TAP TO EQUIP"
				r.action.TextColor3 = C.White
			end
		end
	end
end

local function buildPanel()
	panel = create("Frame", {
		Name = "ArsenalPanel",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 16, 1, -102),
		Size = UDim2.fromOffset(566, 500),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.4,
		Visible = false,
		ZIndex = 40,
		Parent = holder,
	})
	UIKit.corner(panel, 18)
	UIKit.stroke(panel, 4, Color3.new(0, 0, 0), true)

	local band = create("Frame", {
		Name = "TitleBar",
		BackgroundColor3 = C.Ink,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 60),
		ZIndex = 41,
		Parent = panel,
	})
	UIKit.corner(band, 18)
	local bandFace = create("Frame", {
		Name = "Face",
		BackgroundColor3 = C.Purple,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0.88, 0),
		ZIndex = 42,
		Parent = band,
	})
	UIKit.corner(bandFace, 18)
	studsOverlay(bandFace, 78, 43)
	UIKit.icon(bandFace, "sword", UDim2.fromOffset(46, 46), UDim2.new(0, 12, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 44 })
	UIKit.title(bandFace, "ARSENAL", {
		size = UDim2.new(0.5, -60, 0.8, 0),
		pos = UDim2.new(0, 66, 0.1, 0),
		alignX = Enum.TextXAlignment.Left,
		maxSize = 28,
		z = 44,
	})
	panelCount = UIKit.text(bandFace, "", {
		size = UDim2.new(0.28, -60, 0.7, 0),
		pos = UDim2.new(0.6, -40, 0.15, 0),
		maxSize = 18,
		strokeSize = 2.5,
		z = 44,
	})
	-- close button: bright red face, fully inside the band, owns the right corner
	local close = create("TextButton", {
		Name = "Close",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Color3.fromRGB(120, 14, 14),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(38, 38),
		ZIndex = 45,
		Parent = band,
	})
	UIKit.corner(close, 8)
	UIKit.stroke(close, 4, Color3.new(0, 0, 0), true)
	local closeFace = create("Frame", {
		Name = "Face",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0.9, 0),
		ZIndex = 46,
		Parent = close,
	})
	UIKit.corner(closeFace, 8)
	create("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.fromRGB(255, 130, 130), Color3.fromRGB(239, 28, 28)),
		Parent = closeFace,
	})
	UIKit.text(closeFace, "X", { size = UDim2.fromScale(0.7, 0.7), pos = UDim2.fromScale(0.15, 0.15), z = 47, strokeSize = 2.5 })
	close.Activated:Connect(function()
		panel.Visible = false
	end)
	pressFeedback(close)

	local scroll = create("ScrollingFrame", {
		Name = "Grid",
		Position = UDim2.new(0, 10, 0, 70),
		Size = UDim2.new(1, -20, 1, -80),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.Yellow,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ZIndex = 41,
		Parent = panel,
	})
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(CARD_W, CARD_H),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = scroll,
	})
	panelGrid = scroll
end

local function togglePanel()
	panel.Visible = not panel.Visible
	if panel.Visible then
		refreshArsenal()
		UIKit.punch(panel, 1.04, 0.25)
	end
end

----------------------------------------------------------------------
-- visibility + default-hotbar suppression
----------------------------------------------------------------------
local function suppressBackpack()
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
end

-- the default hotbar must never appear next to the custom one: cinematics
-- re-enable every CoreGui, and the PTB_IntroDone hook only fires once, so
-- keep re-asserting the kill for the whole session
task.spawn(function()
	while true do
		suppressBackpack()
		task.wait(0.5)
	end
end)

local function hookContainers()
	local bp = player:FindFirstChildOfClass("Backpack")
	if bp and not bp:GetAttribute("PTB_Hooked") then
		bp:SetAttribute("PTB_Hooked", true)
		bp.ChildAdded:Connect(function()
			task.defer(refreshHotbar)
		end)
		bp.ChildRemoved:Connect(function()
			task.defer(refreshHotbar)
		end)
	end
	local char = player.Character
	if char and not char:GetAttribute("PTB_Hooked") then
		char:SetAttribute("PTB_Hooked", true)
		char.ChildAdded:Connect(function(c)
			if c:IsA("Tool") then
				task.defer(refreshHotbar)
			end
		end)
		char.ChildRemoved:Connect(function(c)
			if c:IsA("Tool") then
				task.defer(refreshHotbar)
			end
		end)
	end
end

local _, root = UIKit.screen()

holder = create("Frame", {
	Name = "WeaponBar",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Visible = State.inMatch,
	Parent = root,
})
hotbarRow = create("Frame", {
	Name = "Slots",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 16, 1, -14),
	Size = UDim2.new(0, MAX_SLOTS * (SLOT + 6) + 140, 0, SLOT),
	BackgroundTransparency = 1,
	Parent = holder,
})
create("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	Padding = UDim.new(0, 6),
	SortOrder = Enum.SortOrder.LayoutOrder,
	Parent = hotbarRow,
})
for i = 1, MAX_SLOTS do
	buildSlot(i)
end
-- arsenal toggle
arsenalBtn = create("TextButton", {
	Name = "ArsenalToggle",
	Text = "",
	AutoButtonColor = false,
	BackgroundColor3 = C.Ink,
	Size = UDim2.fromOffset(SLOT, SLOT),
	LayoutOrder = 99,
	ZIndex = 6,
	Parent = hotbarRow,
})
UIKit.corner(arsenalBtn, 12)
UIKit.stroke(arsenalBtn, 4, Color3.new(0, 0, 0), true)
local btnFace = create("Frame", {
	Name = "Face",
	BackgroundColor3 = C.Purple,
	BorderSizePixel = 0,
	Size = UDim2.new(1, 0, 0.9, 0),
	Position = UDim2.new(0, 0, 0.05, 0),
	ZIndex = 7,
	Parent = arsenalBtn,
})
UIKit.corner(btnFace, 10)
studsOverlay(btnFace, 68, 8)
UIKit.icon(btnFace, "bag", UDim2.fromScale(0.62, 0.62), UDim2.fromScale(0.5, 0.4), { anchor = Vector2.new(0.5, 0.5), z = 9 })
UIKit.text(btnFace, "ALL", {
	size = UDim2.new(1, -8, 0, 14),
	pos = UDim2.new(0, 4, 1, -16),
	maxSize = 12,
	strokeSize = 2,
	z = 9,
})
arsenalBtn.Activated:Connect(togglePanel)
pressFeedback(arsenalBtn)

buildPanel()

-- number keys 1-9 / 0
UserInputService.InputBegan:Connect(function(input, processed)
	if processed or not State.inMatch or not holder.Visible then
		return
	end
	local i = KEY_SLOTS[input.KeyCode]
	if i then
		local tool = ownedTools()[i]
		if tool then
			equip(tool)
		end
	end
end)

State.InMatchChanged:Connect(function(inMatch)
	holder.Visible = inMatch
	if not inMatch then
		panel.Visible = false
	else
		suppressBackpack()
		task.defer(function()
			hookContainers()
			refreshHotbar()
		end)
	end
end)

player.CharacterAdded:Connect(function()
	suppressBackpack()
	task.defer(function()
		hookContainers()
		refreshHotbar()
	end)
end)
-- the intro cinematic re-enables every CoreGui; take the backpack away again after it
player:GetAttributeChangedSignal("PTB_IntroDone"):Connect(function()
	if player:GetAttribute("PTB_IntroDone") then
		suppressBackpack()
		refreshHotbar()
	end
end)
player.ChildAdded:Connect(function(c)
	if c:IsA("Backpack") then
		task.defer(function()
			hookContainers()
			refreshHotbar()
		end)
	end
end)
State.DataChanged:Connect(function()
	if holder.Visible then
		refreshHotbar()
	end
end)

if State.inMatch then
	suppressBackpack()
end
hookContainers()
refreshHotbar()