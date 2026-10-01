-- BADDIE BOUTIQUE: pick the outfit the Baddie wears when YOU lead a squad.
-- Live 3D preview on the left (turns, breathes, drag to spin, changes clothes instantly), outfit
-- grid on the right. Buying / equipping is only a request; the server checks unlocks and coins.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local BaddieModel = require(Shared.BaddieModel)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local OutfitUI = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme
local A = CFrame.Angles

local panel
local selected = Config.DefaultOutfit
local tiles = {} -- [outfitId] = refs
local view: { [string]: any } = {}
local motors = {}
local spin = 0
local animConn = nil

local ACC_ICON = { Crown = "crown", Bow = "gift", Shades = "star", Horns = "bolt", Cap = "shirt", Headphones = "music", Halo = "ring" }

local function hasPass(key)
	return player:GetAttribute("Pass_" .. key) == true
end

local function status(id)
	local def = Config.Outfits[id]
	local data = State.data
	local owned = if data and data.outfits then data.outfits else {}
	local level = if data then data.level or 1 else 1
	local unlocked = BaddieModel.isUnlocked(id, owned, level, hasPass)
	local equipped = data ~= nil and data.outfit == id
	return def, unlocked, equipped
end

-- what the big button does for this outfit: text, color, icon, enabled, reason, onClick, info line
local function outfitAction(id)
	local def, unlocked, equipped = status(id)
	local data = State.data
	if equipped then
		return "EQUIPPED", "Green", "check", false, "She's already wearing it.", nil, "Your squad's Baddie wears this when you lead."
	elseif unlocked then
		return "EQUIP", "Green", "shirt", true, nil, function()
			Net.get("EquipOutfit"):FireServer(id)
			Sound.play("LipPop", 0.5)
		end, "Unlocked! Equip it to dress her up."
	elseif def.PassKey then
		local pass = Config.GamePasses[def.PassKey]
		if pass and pass.Id ~= 0 then
			return "GET VIP", "Yellow", "crown", true, nil, function()
				MarketplaceService:PromptGamePassPurchase(player, pass.Id)
			end, "Comes with the VIP pass."
		end
		return "VIP ONLY", "Gray", "crown", false, "VIP isn't on sale yet.", nil, "Comes with the VIP pass."
	elseif def.Level then
		local lv = if data then data.level or 1 else 1
		return `LEVEL {def.Level}`, "Gray", "lock", false, `Unlocks at level {def.Level}. You're level {lv}.`, nil, `Reach level {def.Level} to unlock it.`
	elseif def.Code then
		return "SECRET CODE", "Gray", "lock", false, "Unlocked with a secret code. Try the CODES button!", nil, "Unlocked with a secret code."
	elseif def.Rebirth then
		return `REBIRTH {def.Rebirth}`, "Gray", "lock", false, "A gift for your first rebirth. Visit the Rebirth Altar!", nil, "A gift for your first rebirth."
	end
	local price = def.Price or 0
	local can = data ~= nil and data.coins >= price
	return `BUY  {Util.formatNumber(price)}`, "Green", "coin", can, UIKit.shortfall("coins", price), function()
		Net.get("BuyOutfit"):FireServer(id)
	end, "Buying equips it right away."
end

----------------------------------------------------------------------
-- grid
----------------------------------------------------------------------
local renderAll

local function swatch(parent, def)
	local sw = create("Frame", { Name = "Swatch", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 10), Size = UDim2.fromOffset(68, 68), BackgroundColor3 = def.Top, ZIndex = 2, Parent = parent })
	UIKit.corner(sw, "full")
	UIKit.stroke(sw, 3, T.Ink, true)
	local bottom = create("Frame", { Position = UDim2.fromScale(0, 0.55), Size = UDim2.fromScale(1, 0.45), BackgroundColor3 = def.Bottom, BorderSizePixel = 0, ZIndex = 2, Parent = sw })
	UIKit.corner(bottom, "full")
	local hair = create("Frame", { Position = UDim2.fromScale(0.15, 0.08), Size = UDim2.fromScale(0.7, 0.22), BackgroundColor3 = def.Hair, BorderSizePixel = 0, ZIndex = 2, Parent = sw })
	UIKit.corner(hair, "full")
	UIKit.icon(parent, ACC_ICON[def.Acc] or "sparkle", 30, UDim2.new(0.5, 22, 0, 54), { z = 4, rotation = 12 })
	return sw
end

local function buildTile(grid, id)
	local def = Config.Outfits[id]
	local tile = create("TextButton", {
		Name = id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = T.Raised,
		LayoutOrder = def.Order,
		SelectionImageObject = UIKit.SelectionRing,
		Parent = grid,
	})
	UIKit.corner(tile, T.Radius.L)
	local stroke = UIKit.stroke(tile, 3, T.Ink, true)
	UIKit.shade(tile, 0.12)
	swatch(tile, def)
	local dim = create("Frame", { Name = "Dim", BackgroundColor3 = T.Ink, BackgroundTransparency = 0.45, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 10), Size = UDim2.fromOffset(68, 68), ZIndex = 5, Parent = tile })
	UIKit.corner(dim, "full")
	UIKit.label(tile, def.Name, { style = "heading", size = UDim2.new(1, -10, 0, 20), pos = UDim2.fromOffset(5, 86), max = 16, z = 2 })
	local chip, chipLabel = UIKit.chip(tile, "coin", "", { name = "Status", size = UDim2.new(1, -16, 0, 26), pos = UDim2.new(0.5, 0, 1, -32), anchor = Vector2.new(0.5, 0), font = T.Font.Display, max = 15, z = 3, alignX = "Center" })
	local scale = create("UIScale", { Parent = tile })
	tile.MouseEnter:Connect(function()
		if UIKit.inputMode() ~= "Touch" then
			UIKit.tween(scale, T.Motion.Fast, { Scale = 1.04 })
		end
	end)
	tile.MouseLeave:Connect(function()
		UIKit.tween(scale, T.Motion.Fast, { Scale = 1 })
	end)
	tile.Activated:Connect(function()
		if selected ~= id then
			UIKit.click()
			selected = id
			renderAll()
		end
	end)
	tiles[id] = { tile = tile, stroke = stroke, dim = dim, chip = chip, chipLabel = chipLabel }
end

local function renderTile(id)
	local refs = tiles[id]
	local def, unlocked, equipped = status(id)
	local data = State.data
	refs.dim.Visible = not unlocked
	-- the chip's icon is fixed at build time; rebuild it only when its kind changes
	local kind, text, color
	if equipped then
		kind, text, color = "check", "WEARING", T.Success
	elseif unlocked then
		kind, text, color = "shirt", "OWNED", T.Info
	elseif def.PassKey then
		kind, text, color = "crown", "VIP", T.Accent.Yellow
	elseif def.Level then
		kind, text, color = "lock", `LEVEL {def.Level}`, T.TextDim
	elseif def.Code then
		kind, text, color = "lock", "CODE", T.TextDim
	elseif def.Rebirth then
		kind, text, color = "lock", `REBIRTH {def.Rebirth}`, T.TextDim
	else
		local can = data ~= nil and data.coins >= (def.Price or 0)
		kind, text, color = "coin", Util.short(def.Price or 0), if can then T.Coin else T.TextDim
	end
	if refs.chip:GetAttribute("Kind") ~= kind then
		refs.chip:SetAttribute("Kind", kind)
		refs.chip:Destroy()
		local chip, label = UIKit.chip(refs.tile, kind, "", { name = "Status", size = UDim2.new(1, -16, 0, 26), pos = UDim2.new(0.5, 0, 1, -32), anchor = Vector2.new(0.5, 0), font = T.Font.Display, max = 15, z = 3, alignX = "Center", iconColor = if kind == "check" then T.Success else nil })
		chip:SetAttribute("Kind", kind)
		refs.chip, refs.chipLabel = chip, label
	end
	refs.chipLabel.Text = text
	refs.chipLabel.TextColor3 = color
	refs.stroke.Color = if selected == id then T.Selected elseif equipped then T.Success else T.Ink
	refs.stroke.Thickness = if selected == id then 4 else 3
end

----------------------------------------------------------------------
-- preview
----------------------------------------------------------------------
local function buildPreview(card)
	local vp = create("ViewportFrame", {
		Name = "Preview",
		Size = UDim2.new(1, 0, 0, 300),
		BackgroundColor3 = Color3.new(1, 1, 1),
		Ambient = Color3.fromRGB(190, 170, 210),
		LightColor = Color3.fromRGB(255, 240, 250),
		LightDirection = Vector3.new(-0.4, -1, -0.6),
		ZIndex = 2,
		Parent = card,
	})
	UIKit.corner(vp, T.Radius.L)
	create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 200, 235), Color3.fromRGB(150, 120, 220)), Rotation = 90, Parent = vp })
	UIKit.label(vp, "DRAG TO SPIN", { style = "micro", font = T.Font.Display, size = UDim2.new(1, 0, 0, 19), pos = UDim2.new(0, 0, 1, -24), max = 16, z = 3, color = T.Ink, stroke = 0 })
	local world = Instance.new("WorldModel")
	world.Parent = vp
	local model = BaddieModel.build(1, selected)
	model:PivotTo(CFrame.new(0, 0, 0))
	model.Parent = world
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			motors[d.Name] = d
		elseif d:IsA("Sparkles") or d:IsA("PointLight") then
			d:Destroy()
		end
	end
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	cam.CFrame = CFrame.lookAt(Vector3.new(0, 4.2, -15), Vector3.new(0, 3.4, 0))
	cam.Parent = vp
	vp.CurrentCamera = cam
	view.vp = vp
	view.model = model
	view.outfit = selected
	-- drag to spin
	local dragging, lastX = false, 0
	vp.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			lastX = input.Position.X
		end
	end)
	vp.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	vp.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			spin += (input.Position.X - lastX) * 0.02
			lastX = input.Position.X
		end
	end)
end

-- idle pose + slow turn, only while the boutique is open
local function animate(dt)
	local model = view.model
	if not model then
		return
	end
	local t = os.clock()
	spin += dt * 0.5
	model:PivotTo(A(0, math.sin(spin) * 0.9, 0))
	local w = math.sin(t * 1.1)
	local function set(name, cf)
		local m = motors[name]
		if m then
			m.Transform = cf
		end
	end
	set("Hips", CFrame.new(w * 0.06, 0, 0) * A(0, 0, w * 0.05))
	set("Torso", A(0.02 + math.sin(t * 2.2) * 0.015, 0, -w * 0.04))
	set("Head", A(math.sin(t * 0.9) * 0.05, math.sin(t * 0.45) * 0.2, 0.12))
	set("ArmL", A(0, 0, -0.55))
	set("ForeL", A(0, 0, 1.2))
	set("ArmR", A(0, 0, 0.55))
	set("ForeR", A(0, 0, -1.2))
	set("Hair", A(math.sin(t * 1.3) * 0.05, 0, 0))
	set("Eyes", if (t % 3.5) < 0.12 then CFrame.new(0, 0, 0.12) else CFrame.identity)
end

local function buildDetail(parent)
	local card = UIKit.card(parent, { name = "Detail", size = UDim2.new(0, 330, 1, 0), radius = T.Radius.XL })
	UIKit.padding(card, 14)
	buildPreview(card)
	view.name = UIKit.label(card, "", { style = "display", size = UDim2.new(1, 0, 0, 32), pos = UDim2.fromOffset(0, 310), max = 30, stroke = 2.5 })
	view.info = UIKit.label(card, "", { style = "body", size = UDim2.new(1, 0, 0, 44), pos = UDim2.fromOffset(0, 346), alignY = "Top", max = 17, wrap = true, color = T.TextMuted })
	view.button = UIKit.Button(card, "EQUIP", {
		name = "Action",
		color = "Green",
		size = UDim2.new(1, 0, 0, 58),
		pos = UDim2.new(0, 0, 1, -58),
		shine = true,
		onClick = function(b)
			if view.onClick then
				b:SetBusy(true)
				view.onClick()
				task.delay(1.2, function()
					b:SetBusy(false)
				end)
			end
		end,
	})
end

local function renderDetail()
	local def = Config.Outfits[selected]
	if not def then
		return
	end
	if view.outfit ~= selected and view.model then
		view.outfit = selected
		BaddieModel.applyOutfit(view.model, selected)
	end
	view.name.Text = string.upper(def.Name)
	view.name.TextColor3 = def.Top:Lerp(T.Text, 0.25)
	local text, color, icon, enabled, reason, onClick, info = outfitAction(selected)
	view.button:SetText(text):SetIcon(icon):SetColor(color):SetEnabled(enabled, reason)
	view.onClick = onClick
	view.info.Text = info
end

----------------------------------------------------------------------
renderAll = function()
	if not panel or not UIKit.isOpen(panel) then
		return
	end
	for id in tiles do
		renderTile(id)
	end
	renderDetail()
end

function OutfitUI.open()
	if State.data and State.data.outfit and Config.Outfits[State.data.outfit] then
		selected = State.data.outfit
	end
	UIKit.open(panel)
	renderAll()
end

function OutfitUI.init()
	local content
	panel, content = UIKit.panel("OutfitPanel", "BADDIE BOUTIQUE", UDim2.fromOffset(960, 620), {
		icon = "shirt",
		accent = "Pink",
		subtitle = "Dress up the Baddie your squad protects when you lead.",
		currency = { "coins" },
		onOpen = function()
			if not animConn then
				animConn = RunService.RenderStepped:Connect(animate)
			end
		end,
		onClose = function()
			if animConn then
				animConn:Disconnect()
				animConn = nil
			end
		end,
	})
	buildDetail(content)
	local grid = create("ScrollingFrame", {
		Name = "Grid",
		Position = UDim2.new(0, 346, 0, 0),
		Size = UDim2.new(1, -346, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent.Pink,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	UIKit.grid(grid, UDim2.fromOffset(128, 150), 10)
	UIKit.padding(grid, 0, { top = 4, left = 4, right = 8, bottom = 8 })
	for _, id in Util.sortedKeys(Config.Outfits) do
		buildTile(grid, id)
	end
	State.DataChanged:Connect(renderAll)
	player:GetAttributeChangedSignal("Pass_VIP"):Connect(renderAll)
end

return OutfitUI
