-- Baddie Boutique: pick the outfit the Baddie wears when YOU lead a squad.
-- Live 3D preview (ViewportFrame + WorldModel) that turns, breathes and changes clothes instantly.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local BaddieModel = require(Shared.BaddieModel)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local OutfitUI = {}

local player = Players.LocalPlayer
local C = UIKit.C
local create = UIKit.create
local A = CFrame.Angles

local panel, grid, preview, previewModel, nameLabel, infoLabel, actionBtn
local selected = Config.DefaultOutfit
local motors = {}
local spin = 0

local ACC_ICON = { Crown = "crown", Bow = "gift", Shades = "sparkle", Horns = "bolt", Cap = "shirt", Headphones = "music", Halo = "ring" }

local function hasPass(key)
	return player:GetAttribute("Pass_" .. key) == true
end

local function status(id)
	local def = Config.Outfits[id]
	local data = State.data
	local owned = data and data.outfits or {}
	local level = data and data.level or 1
	local unlocked = BaddieModel.isUnlocked(id, owned, level, hasPass)
	local equipped = data and data.outfit == id
	return def, unlocked, equipped
end

local function lockText(def)
	if def.PassKey then
		return "VIP ONLY"
	elseif def.Level then
		return `LEVEL {def.Level}`
	elseif def.Code then
		return "SECRET CODE"
	elseif def.Rebirth then
		return `REBIRTH {def.Rebirth}`
	end
	return Util.formatNumber(def.Price or 0)
end

local function refreshAction()
	if not actionBtn then
		return
	end
	local def, unlocked, equipped = status(selected)
	nameLabel.Text = string.upper(def.Name)
	if equipped then
		UIKit.setButton(actionBtn, "EQUIPPED", "Gray", true)
		infoLabel.Text = "Your squad's Baddie wears this when you lead."
	elseif unlocked then
		UIKit.setButton(actionBtn, "EQUIP", "Green", false)
		infoLabel.Text = "Unlocked! Tap equip to wear it."
	elseif def.PassKey then
		UIKit.setButton(actionBtn, "GET VIP", "Yellow", false)
		infoLabel.Text = "Comes with the VIP game pass."
	elseif def.Level then
		UIKit.setButton(actionBtn, `LEVEL {def.Level}`, "Gray", true)
		infoLabel.Text = `Reach level {def.Level} to unlock.`
	elseif def.Code then
		UIKit.setButton(actionBtn, "LOCKED", "Gray", true)
		infoLabel.Text = "Unlocked with a secret code. Check the CODES button!"
	elseif def.Rebirth then
		UIKit.setButton(actionBtn, `REBIRTH {def.Rebirth}`, "Gray", true)
		infoLabel.Text = "A gift for your first REBIRTH. Visit the Rebirth Altar!"
	else
		local affordable = State.data and State.data.coins >= def.Price
		UIKit.setButton(actionBtn, "BUY " .. Util.formatNumber(def.Price), if affordable then "Green" else "Orange", false)
		infoLabel.Text = if affordable then "Buying equips it right away." else "Not enough coins yet. Go protect her!"
	end
end

local function select(id)
	selected = id
	if previewModel then
		BaddieModel.applyOutfit(previewModel, id)
	end
	refreshAction()
	for _, c in grid:GetChildren() do
		if c:IsA("TextButton") then
			local st = c:FindFirstChildOfClass("UIStroke")
			if st then
				st.Color = if c.Name == id then C.Yellow else C.Ink
				st.Thickness = if c.Name == id then 4 else 3
			end
		end
	end
end

local function render()
	if not grid then
		return
	end
	for _, c in grid:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	for _, id in Util.sortedKeys(Config.Outfits) do
		local def, unlocked, equipped = status(id)
		local cardBtn = create("TextButton", {
			Name = id,
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = C.PanelLight,
			LayoutOrder = def.Order,
			Parent = grid,
		})
		UIKit.corner(cardBtn, 16)
		UIKit.stroke(cardBtn, 3, C.Ink, true)
		-- colour swatch: top / bottom / hair
		local sw = create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, 10),
			Size = UDim2.fromOffset(70, 70),
			BackgroundColor3 = def.Top,
			Parent = cardBtn,
		})
		UIKit.corner(sw, "full")
		UIKit.stroke(sw, 3, C.Ink, true)
		local bottom = create("Frame", { Position = UDim2.fromScale(0, 0.55), Size = UDim2.fromScale(1, 0.45), BackgroundColor3 = def.Bottom, BorderSizePixel = 0, Parent = sw })
		UIKit.corner(bottom, "full")
		create("Frame", { Position = UDim2.fromScale(0.15, 0.08), Size = UDim2.fromScale(0.7, 0.22), BackgroundColor3 = def.Hair, BorderSizePixel = 0, Parent = sw }, { create("UICorner", { CornerRadius = UDim.new(1, 0) }) })
		UIKit.icon(cardBtn, ACC_ICON[def.Acc] or "sparkle", 30, UDim2.new(0.5, 26, 0, 58), { z = 3, rotation = 12 })
		UIKit.text(cardBtn, def.Name, { size = UDim2.new(1, -10, 0, 22), pos = UDim2.fromOffset(5, 86), maxSize = 20, z = 2 })
		local tag
		if equipped then
			tag = UIKit.title(cardBtn, "EQUIPPED", { size = UDim2.new(1, -10, 0, 18), pos = UDim2.fromOffset(5, 110), color = C.Green, maxSize = 16, z = 2 })
		elseif unlocked then
			tag = UIKit.title(cardBtn, "OWNED", { size = UDim2.new(1, -10, 0, 18), pos = UDim2.fromOffset(5, 110), color = C.Cyan, maxSize = 16, z = 2 })
		else
			local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(5, 108), Size = UDim2.new(1, -10, 0, 22), Parent = cardBtn })
			local isCoins = not (def.PassKey or def.Level or def.Code or def.Rebirth)
			UIKit.icon(row, if isCoins then "coin" else "lock", 20, UDim2.new(0.5, -48, 0.5, 0), { anchor = Vector2.new(0.5, 0.5), z = 3 })
			tag = UIKit.title(row, lockText(def), { size = UDim2.new(1, -30, 1, 0), pos = UDim2.fromOffset(30, 0), color = if isCoins then C.Yellow else C.Gray, maxSize = 16, z = 3 })
		end
		local _ = tag
		cardBtn.Activated:Connect(function()
			UIKit.click()
			UIKit.punch(cardBtn, 1.08, 0.2)
			select(id)
		end)
	end
	select(selected)
end

local function buildPreview(parent)
	preview = create("ViewportFrame", {
		Size = UDim2.new(1, 0, 1, 0),
		BackgroundColor3 = C.Ink,
		Ambient = Color3.fromRGB(190, 170, 210),
		LightColor = Color3.fromRGB(255, 240, 250),
		LightDirection = Vector3.new(-0.4, -1, -0.6),
		Parent = parent,
	})
	UIKit.corner(preview, 18)
	create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(255, 200, 235), Color3.fromRGB(150, 120, 220)), Rotation = 90, Parent = preview })
	local world = Instance.new("WorldModel")
	world.Parent = preview
	previewModel = BaddieModel.build(1, selected)
	previewModel:PivotTo(CFrame.new(0, 0, 0))
	previewModel.Parent = world
	for _, d in previewModel:GetDescendants() do
		if d:IsA("Motor6D") then
			motors[d.Name] = d
		elseif d:IsA("Sparkles") or d:IsA("PointLight") then
			d:Destroy()
		end
	end
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	cam.CFrame = CFrame.lookAt(Vector3.new(0, 4.2, -15), Vector3.new(0, 3.4, 0))
	cam.Parent = preview
	preview.CurrentCamera = cam
	-- drag to spin
	local dragging, lastX = false, 0
	preview.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			lastX = input.Position.X
		end
	end)
	preview.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	preview.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			spin += (input.Position.X - lastX) * 0.02
			lastX = input.Position.X
		end
	end)
end

function OutfitUI.open()
	if State.data and State.data.outfit then
		selected = State.data.outfit
	end
	render()
	UIKit.open(panel)
end

function OutfitUI.init()
	local content
	panel, content = UIKit.panel("OutfitPanel", "BADDIE BOUTIQUE", UDim2.fromOffset(880, 540), { icon = "shirt", accent = "Pink" })
	local left = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0, 300, 1, 0), Parent = content })
	local pv = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 300), Parent = left })
	buildPreview(pv)
	nameLabel = UIKit.title(left, "PINK DIVA", { size = UDim2.new(1, 0, 0, 34), pos = UDim2.fromOffset(0, 306), color = C.Pink, maxSize = 32 })
	infoLabel = UIKit.text(left, "", { size = UDim2.new(1, 0, 0, 22), pos = UDim2.fromOffset(0, 342), color = C.Gray, maxSize = 18 })
	actionBtn = UIKit.button(left, "EQUIP", "Green", UDim2.new(1, -20, 0, 64), UDim2.new(0, 10, 1, -70), function()
		local def, unlocked, equipped = status(selected)
		if equipped then
			return
		end
		if unlocked then
			Net.get("EquipOutfit"):FireServer(selected)
			Sound.play("LipPop", 0.5)
		elseif def.PassKey then
			local pass = Config.GamePasses[def.PassKey]
			if pass and pass.Id ~= 0 then
				game:GetService("MarketplaceService"):PromptGamePassPurchase(player, pass.Id)
			else
				UIKit.toast("Creator: set the VIP pass Id in Shared > Config", "Purple")
			end
		elseif not (def.Level or def.Code or def.Rebirth) then
			Net.get("BuyOutfit"):FireServer(selected)
		end
	end, { shine = true, icon = "shirt" })

	local right = create("ScrollingFrame", {
		Position = UDim2.new(0, 316, 0, 0),
		Size = UDim2.new(1, -316, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.Pink,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	create("UIPadding", { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6), Parent = right })
	grid = right
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(160, 140),
		CellPadding = UDim2.fromOffset(10, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})

	State.DataChanged:Connect(function()
		if panel.Visible then
			render()
		end
	end)
	player:GetAttributeChangedSignal("Pass_VIP"):Connect(function()
		if panel.Visible then
			render()
		end
	end)
end

function OutfitUI.start()
	RunService.RenderStepped:Connect(function(dt)
		if not panel.Visible or not previewModel then
			return
		end
		local t = os.clock()
		spin += dt * 0.5
		previewModel:PivotTo(CFrame.Angles(0, math.sin(spin) * 0.9, 0))
		local w = math.sin(t * 1.1)
		local set = function(name, cf)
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
	end)
end

return OutfitUI
