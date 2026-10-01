-- UIKit: the game's hand-made UI toolkit.
-- Chunky "lipped" buttons, icons drawn from frames (no emoji soup), count-ups, punches,
-- panels with a blurred backdrop. Laid out on a 1280x720 canvas that UIScale fits to any screen.
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local GuiService = game:GetService("GuiService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))
local Sound = require(script.Parent.Sound)

local UIKit = {}
UIKit.C = Config.Colors
UIKit.Font = Enum.Font.FredokaOne
UIKit.TitleFont = Enum.Font.LuckiestGuy

local C = Config.Colors
local player = Players.LocalPlayer
local screen, root, uiScale
local modals = {}
local backdrop, blur
local layoutCallbacks = {}

function UIKit.color(name)
	if typeof(name) == "Color3" then
		return name
	end
	return Config.Colors[name] or Config.Colors.White
end

function UIKit.darker(c, amount)
	return c:Lerp(Color3.new(0, 0, 0), amount or 0.35)
end

function UIKit.lighter(c, amount)
	return c:Lerp(Color3.new(1, 1, 1), amount or 0.35)
end

function UIKit.create(class, props, children)
	local inst = Instance.new(class)
	local parent = nil
	for k, v in props or {} do
		if k == "Parent" then
			parent = v
		else
			inst[k] = v
		end
	end
	for _, child in children or {} do
		child.Parent = inst
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end
local create = UIKit.create

function UIKit.corner(parent, radius)
	return create("UICorner", { CornerRadius = if radius == "full" then UDim.new(1, 0) else UDim.new(0, radius or 12), Parent = parent })
end

function UIKit.stroke(parent, thickness, color, border)
	return create("UIStroke", {
		Thickness = thickness or 2,
		Color = color or C.Dark,
		ApplyStrokeMode = if border then Enum.ApplyStrokeMode.Border else Enum.ApplyStrokeMode.Contextual,
		LineJoinMode = Enum.LineJoinMode.Round,
		Parent = parent,
	})
end

function UIKit.text(parent, text, props)
	props = props or {}
	local label = create("TextLabel", {
		BackgroundTransparency = 1,
		Font = props.font or UIKit.Font,
		Text = text,
		TextColor3 = props.color or C.White,
		TextScaled = true,
		Size = props.size or UDim2.fromScale(1, 1),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		TextXAlignment = props.alignX or Enum.TextXAlignment.Center,
		TextYAlignment = props.alignY or Enum.TextYAlignment.Center,
		RichText = props.rich == true,
		Rotation = props.rotation or 0,
		ZIndex = props.z or 1,
		Name = props.name or "Label",
		LayoutOrder = props.order or 0,
		Parent = parent,
	})
	if props.stroke ~= false then
		UIKit.stroke(label, props.strokeSize or 2, props.strokeColor or C.Ink)
	end
	if props.maxSize then
		create("UITextSizeConstraint", { MaxTextSize = props.maxSize, Parent = label })
	end
	return label
end

function UIKit.title(parent, text, props)
	props = props or {}
	props.font = UIKit.TitleFont
	props.strokeSize = props.strokeSize or 3
	return UIKit.text(parent, text, props)
end

function UIKit.tween(inst, time, props, style, dir)
	local t = TweenService:Create(inst, TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

function UIKit.click()
	Sound.play("Click", nil, Sound.vary(1, 0.05))
end

-- scale punch (needs/creates a UIScale named "Punch")
function UIKit.punch(gui, amount, time)
	local s = gui:FindFirstChild("Punch") or create("UIScale", { Name = "Punch", Parent = gui })
	s.Scale = amount or 1.25
	UIKit.tween(s, time or 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
end

function UIKit.shake(gui, strength, duration)
	local base = gui:GetAttribute("BasePos")
	if not base then
		base = gui.Position
		gui:SetAttribute("BasePos", base)
	end
	local token = (gui:GetAttribute("ShakeToken") or 0) + 1
	gui:SetAttribute("ShakeToken", token)
	task.spawn(function()
		local t0 = os.clock()
		local d = duration or 0.3
		while os.clock() - t0 < d and gui.Parent and gui:GetAttribute("ShakeToken") == token do
			local k = (1 - (os.clock() - t0) / d) * (strength or 6)
			gui.Position = base + UDim2.fromOffset(math.random(-10, 10) / 10 * k, math.random(-10, 10) / 10 * k)
			task.wait()
		end
		if gui:GetAttribute("ShakeToken") == token then
			gui.Position = base
		end
	end)
end

-- animated number: label.Text = format(n) while counting
function UIKit.countUp(label, from, to, duration, format, onDone)
	format = format or function(n)
		return tostring(n)
	end
	local token = (label:GetAttribute("CountToken") or 0) + 1
	label:SetAttribute("CountToken", token)
	local t0 = os.clock()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		if label:GetAttribute("CountToken") ~= token or not label.Parent then
			conn:Disconnect()
			return
		end
		local a = math.clamp((os.clock() - t0) / duration, 0, 1)
		local eased = 1 - (1 - a) ^ 3
		label.Text = format(math.floor(from + (to - from) * eased + 0.5))
		if a >= 1 then
			conn:Disconnect()
			if onDone then
				onDone()
			end
		end
	end)
end

----------------------------------------------------------------------
-- icons, drawn from frames
----------------------------------------------------------------------
local function blob(parent, color, size, pos, props)
	props = props or {}
	local f = create("Frame", {
		Name = props.name or "Piece",
		BackgroundColor3 = color,
		BackgroundTransparency = props.transparency or 0,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = size,
		Position = pos,
		Rotation = props.rotation or 0,
		ZIndex = props.z or 1,
		Parent = parent,
	})
	if props.round then
		UIKit.corner(f, props.round)
	end
	if props.stroke then
		UIKit.stroke(f, props.stroke, props.strokeColor or C.Ink, true)
	end
	return f
end

local S = UDim2.fromScale
local ICONS = {}

ICONS.coin = function(f, z)
	blob(f, C.Gold, S(0.92, 0.92), S(0.5, 0.5), { round = "full", stroke = 2, strokeColor = UIKit.darker(C.Gold, 0.5), z = z })
	blob(f, C.Yellow, S(0.66, 0.66), S(0.5, 0.5), { round = "full", z = z + 1 })
	blob(f, UIKit.darker(C.Gold, 0.15), S(0.16, 0.42), S(0.5, 0.5), { round = 3, z = z + 2 })
	blob(f, Color3.new(1, 1, 1), S(0.18, 0.12), S(0.32, 0.26), { round = "full", transparency = 0.2, rotation = -35, z = z + 3 })
end

ICONS.heart = function(f, z, color)
	color = color or C.Pink
	blob(f, color, S(0.62, 0.62), S(0.5, 0.56), { rotation = 45, z = z })
	blob(f, color, S(0.5, 0.5), S(0.31, 0.37), { round = "full", z = z })
	blob(f, color, S(0.5, 0.5), S(0.69, 0.37), { round = "full", z = z })
	blob(f, Color3.new(1, 1, 1), S(0.16, 0.16), S(0.3, 0.33), { round = "full", transparency = 0.25, z = z + 1 })
end

ICONS.skull = function(f, z)
	local bone = Color3.fromRGB(245, 240, 230)
	blob(f, bone, S(0.82, 0.7), S(0.5, 0.42), { round = "full", z = z })
	blob(f, bone, S(0.5, 0.34), S(0.5, 0.74), { round = 4, z = z })
	blob(f, C.Ink, S(0.22, 0.24), S(0.33, 0.45), { round = "full", z = z + 1 })
	blob(f, C.Ink, S(0.22, 0.24), S(0.67, 0.45), { round = "full", z = z + 1 })
	blob(f, C.Ink, S(0.08, 0.1), S(0.5, 0.62), { round = 2, z = z + 1 })
	for i, x in { 0.38, 0.5, 0.62 } do
		blob(f, C.Ink, S(0.04, 0.14), S(x, 0.82), { z = z + 1, name = "Tooth" .. i })
	end
end

ICONS.bolt = function(f, z, color)
	color = color or C.Yellow
	blob(f, color, S(0.26, 0.55), S(0.58, 0.3), { rotation = 22, z = z })
	blob(f, color, S(0.26, 0.55), S(0.42, 0.7), { rotation = 22, z = z })
	blob(f, color, S(0.5, 0.18), S(0.5, 0.5), { rotation = -10, z = z })
end

ICONS.sparkle = function(f, z, color)
	color = color or C.Yellow
	blob(f, color, S(0.2, 0.95), S(0.5, 0.5), { round = "full", z = z })
	blob(f, color, S(0.95, 0.2), S(0.5, 0.5), { round = "full", z = z })
	blob(f, color, S(0.36, 0.36), S(0.5, 0.5), { rotation = 45, z = z })
end

ICONS.crown = function(f, z)
	local gold = C.Yellow
	blob(f, gold, S(0.84, 0.34), S(0.5, 0.72), { round = 3, z = z })
	for i, x in { 0.2, 0.5, 0.8 } do
		blob(f, gold, S(0.3, 0.3), S(x, if i == 2 then 0.36 else 0.46), { rotation = 45, z = z, name = "Spike" .. i })
	end
	blob(f, C.Pink, S(0.14, 0.14), S(0.5, 0.72), { round = "full", z = z + 1 })
	blob(f, C.Cyan, S(0.1, 0.1), S(0.25, 0.72), { round = "full", z = z + 1 })
	blob(f, C.Cyan, S(0.1, 0.1), S(0.75, 0.72), { round = "full", z = z + 1 })
end

ICONS.gift = function(f, z)
	blob(f, C.Pink, S(0.78, 0.52), S(0.5, 0.68), { round = 3, z = z })
	blob(f, UIKit.lighter(C.Pink, 0.2), S(0.9, 0.2), S(0.5, 0.39), { round = 3, z = z + 1 })
	blob(f, C.Yellow, S(0.16, 0.66), S(0.5, 0.62), { z = z + 2 })
	blob(f, C.Yellow, S(0.3, 0.24), S(0.36, 0.2), { round = "full", rotation = 25, z = z + 2 })
	blob(f, C.Yellow, S(0.3, 0.24), S(0.64, 0.2), { round = "full", rotation = -25, z = z + 2 })
end

ICONS.bag = function(f, z)
	local ring = blob(f, C.Yellow, S(0.44, 0.44), S(0.5, 0.3), { round = "full", transparency = 1, z = z })
	UIKit.stroke(ring, 3, UIKit.darker(C.Yellow, 0.3), true)
	blob(f, C.Yellow, S(0.8, 0.58), S(0.5, 0.66), { round = 6, stroke = 2, strokeColor = UIKit.darker(C.Yellow, 0.45), z = z + 1 })
	blob(f, C.White, S(0.18, 0.18), S(0.5, 0.64), { round = "full", z = z + 2 })
end

ICONS.users = function(f, z)
	local c1, c2 = C.Cyan, UIKit.darker(C.Cyan, 0.25)
	blob(f, c2, S(0.3, 0.3), S(0.68, 0.3), { round = "full", z = z })
	blob(f, c2, S(0.46, 0.4), S(0.7, 0.78), { round = "full", z = z })
	blob(f, c1, S(0.34, 0.34), S(0.38, 0.32), { round = "full", z = z + 1 })
	blob(f, c1, S(0.56, 0.44), S(0.38, 0.8), { round = "full", z = z + 1 })
end

ICONS.gem = function(f, z)
	local g = blob(f, C.Cyan, S(0.66, 0.66), S(0.5, 0.5), { rotation = 45, round = 4, z = z, stroke = 2, strokeColor = UIKit.darker(C.Purple, 0.3) })
	create("UIGradient", { Color = ColorSequence.new(C.Cyan, C.Purple), Rotation = 45, Parent = g })
	blob(f, Color3.new(1, 1, 1), S(0.14, 0.14), S(0.42, 0.34), { round = "full", transparency = 0.2, z = z + 1 })
end

ICONS.trophy = function(f, z)
	local gold = C.Yellow
	local r1 = blob(f, gold, S(0.28, 0.3), S(0.22, 0.36), { round = "full", transparency = 1, z = z })
	UIKit.stroke(r1, 3, UIKit.darker(gold, 0.2), true)
	local r2 = blob(f, gold, S(0.28, 0.3), S(0.78, 0.36), { round = "full", transparency = 1, z = z })
	UIKit.stroke(r2, 3, UIKit.darker(gold, 0.2), true)
	blob(f, gold, S(0.56, 0.5), S(0.5, 0.34), { round = 8, z = z + 1 })
	blob(f, gold, S(0.14, 0.2), S(0.5, 0.66), { z = z + 1 })
	blob(f, UIKit.darker(gold, 0.25), S(0.56, 0.14), S(0.5, 0.82), { round = 3, z = z + 1 })
end

ICONS.shirt = function(f, z, color)
	-- white crop top with a pink stripe + ink outline, so it reads on pink buttons too
	local c = color or Color3.fromRGB(255, 246, 251)
	local ink = { stroke = 1.5, strokeColor = C.Ink }
	blob(f, c, S(0.3, 0.26), S(0.2, 0.3), { rotation = -30, round = 4, z = z, stroke = ink.stroke, strokeColor = ink.strokeColor })
	blob(f, c, S(0.3, 0.26), S(0.8, 0.3), { rotation = 30, round = 4, z = z, stroke = ink.stroke, strokeColor = ink.strokeColor })
	blob(f, c, S(0.56, 0.7), S(0.5, 0.55), { round = 5, z = z + 1, stroke = ink.stroke, strokeColor = ink.strokeColor })
	blob(f, C.Ink, S(0.22, 0.12), S(0.5, 0.2), { round = "full", z = z + 2 })
	blob(f, C.Pink, S(0.56, 0.12), S(0.5, 0.56), { z = z + 2 })
end

ICONS.ticket = function(f, z, color)
	-- golden ticket, tilted a little like it was just pulled out of a pocket
	local c = color or C.Yellow
	local edge = UIKit.darker(C.Orange, 0.25)
	blob(f, c, S(0.9, 0.56), S(0.5, 0.5), { round = 5, z = z, rotation = -12, stroke = 1.5, strokeColor = edge })
	blob(f, C.Ink, S(0.18, 0.18), S(0.07, 0.6), { round = "full", z = z + 1 })
	blob(f, C.Ink, S(0.18, 0.18), S(0.93, 0.4), { round = "full", z = z + 1 })
	for i = 0, 2 do
		blob(f, edge, S(0.05, 0.1), S(0.36 + i * 0.14, 0.53 - i * 0.03), { z = z + 1, rotation = -12 })
	end
end

ICONS.scroll = function(f, z)
	blob(f, Color3.fromRGB(255, 248, 225), S(0.7, 0.86), S(0.5, 0.5), { round = 5, z = z, stroke = 2, strokeColor = UIKit.darker(C.Orange, 0.3) })
	for i = 0, 2 do
		blob(f, C.Green, S(0.12, 0.12), S(0.3, 0.3 + i * 0.2), { round = "full", z = z + 1 })
		blob(f, C.Gray, S(0.32, 0.06), S(0.58, 0.3 + i * 0.2), { round = 2, z = z + 1 })
	end
end

ICONS.music = function(f, z, color)
	color = color or C.White
	blob(f, color, S(0.36, 0.28), S(0.34, 0.76), { round = "full", z = z, rotation = -15 })
	blob(f, color, S(0.1, 0.62), S(0.48, 0.43), { z = z })
	blob(f, color, S(0.34, 0.12), S(0.64, 0.17), { z = z, rotation = 20 })
end

ICONS.sword = function(f, z)
	blob(f, Color3.fromRGB(220, 230, 240), S(0.14, 0.76), S(0.56, 0.42), { rotation = 45, z = z, round = 2 })
	blob(f, C.Yellow, S(0.1, 0.4), S(0.34, 0.66), { rotation = -45, z = z + 1, round = 2 })
	blob(f, C.Orange, S(0.12, 0.3), S(0.24, 0.76), { rotation = 45, z = z + 1, round = 2 })
end

ICONS.ring = function(f, z, color)
	color = color or C.Cyan
	local r = blob(f, color, S(0.84, 0.84), S(0.5, 0.5), { round = "full", transparency = 1, z = z })
	UIKit.stroke(r, 4, color, true)
	local r2 = blob(f, color, S(0.46, 0.46), S(0.5, 0.5), { round = "full", transparency = 1, z = z })
	UIKit.stroke(r2, 3, color, true)
	blob(f, color, S(0.16, 0.16), S(0.5, 0.5), { round = "full", z = z })
end

ICONS.nuke = function(f, z)
	blob(f, C.Yellow, S(0.9, 0.9), S(0.5, 0.5), { round = "full", z = z, stroke = 2, strokeColor = C.Ink })
	for i = 0, 2 do
		local a = math.rad(i * 120 - 90)
		blob(f, C.Ink, S(0.3, 0.3), S(0.5 + math.cos(a) * 0.22, 0.5 + math.sin(a) * 0.22), { round = "full", z = z + 1 })
	end
	blob(f, C.Yellow, S(0.22, 0.22), S(0.5, 0.5), { round = "full", z = z + 2 })
	blob(f, C.Ink, S(0.12, 0.12), S(0.5, 0.5), { round = "full", z = z + 3 })
end

ICONS.lock = function(f, z)
	local ring = blob(f, C.Gray, S(0.46, 0.5), S(0.5, 0.34), { round = "full", transparency = 1, z = z })
	UIKit.stroke(ring, 3, C.Gray, true)
	blob(f, C.Gray, S(0.7, 0.5), S(0.5, 0.68), { round = 4, z = z + 1 })
	blob(f, C.Ink, S(0.12, 0.2), S(0.5, 0.68), { round = 2, z = z + 2 })
end

ICONS.check = function(f, z, color)
	color = color or C.Green
	blob(f, color, S(0.18, 0.42), S(0.34, 0.6), { rotation = -45, z = z, round = 3 })
	blob(f, color, S(0.18, 0.78), S(0.6, 0.46), { rotation = 40, z = z, round = 3 })
end

ICONS.x = function(f, z, color)
	color = color or C.White
	blob(f, color, S(0.18, 0.86), S(0.5, 0.5), { rotation = 45, z = z, round = 3 })
	blob(f, color, S(0.18, 0.86), S(0.5, 0.5), { rotation = -45, z = z, round = 3 })
end

ICONS.play = function(f, z, color)
	-- a play "arrow" built from two bars
	color = color or C.White
	blob(f, color, S(0.18, 0.62), S(0.52, 0.32), { rotation = -60, z = z, round = 3 })
	blob(f, color, S(0.18, 0.62), S(0.52, 0.68), { rotation = 60, z = z, round = 3 })
	blob(f, color, S(0.18, 0.7), S(0.32, 0.5), { z = z, round = 3 })
end

ICONS.gear = function(f, z)
	for i = 0, 3 do
		blob(f, C.Gray, S(0.22, 0.94), S(0.5, 0.5), { rotation = i * 45, z = z, round = 3 })
	end
	blob(f, C.Gray, S(0.66, 0.66), S(0.5, 0.5), { round = "full", z = z + 1 })
	blob(f, C.Panel, S(0.28, 0.28), S(0.5, 0.5), { round = "full", z = z + 2 })
end

ICONS.star = function(f, z, color)
	color = color or C.Yellow
	local edge = UIKit.darker(color, 0.45)
	for i = 0, 4 do
		blob(f, color, S(0.22, 0.56), S(0.5 + math.sin(math.rad(i * 72)) * 0.2, 0.52 - math.cos(math.rad(i * 72)) * 0.2), { rotation = i * 72, z = z, round = 3, stroke = 1.5, strokeColor = edge })
	end
	blob(f, color, S(0.42, 0.42), S(0.5, 0.53), { rotation = 0, round = "full", z = z + 1 })
	blob(f, Color3.new(1, 1, 1), S(0.12, 0.12), S(0.43, 0.43), { round = "full", transparency = 0.2, z = z + 2 })
end

ICONS.dash = function(f, z, color)
	color = color or C.Cyan
	for i = 0, 2 do
		blob(f, color, S(0.5 - i * 0.1, 0.12), S(0.32 + i * 0.06, 0.3 + i * 0.2), { round = "full", z = z, transparency = i * 0.15 })
	end
	blob(f, Color3.new(1, 1, 1), S(0.18, 0.5), S(0.72, 0.42), { rotation = 30, z = z + 1, round = 3 })
	blob(f, Color3.new(1, 1, 1), S(0.18, 0.5), S(0.72, 0.62), { rotation = -30, z = z + 1, round = 3 })
end

ICONS.bomb = function(f, z)
	blob(f, C.Purple, S(0.72, 0.72), S(0.46, 0.56), { round = "full", z = z, stroke = 2, strokeColor = C.Ink })
	blob(f, C.Ink, S(0.16, 0.12), S(0.64, 0.22), { rotation = 40, z = z + 1, round = 2 })
	blob(f, C.Yellow, S(0.16, 0.16), S(0.74, 0.12), { round = "full", z = z + 2 })
	blob(f, C.Pink, S(0.12, 0.12), S(0.36, 0.48), { round = "full", z = z + 1 })
	blob(f, C.Cyan, S(0.1, 0.1), S(0.52, 0.66), { round = "full", z = z + 1 })
	blob(f, Color3.new(1, 1, 1), S(0.08, 0.08), S(0.34, 0.66), { round = "full", z = z + 1 })
end

ICONS.snowflake = function(f, z, color)
	color = color or Color3.fromRGB(200, 240, 255)
	for i = 0, 2 do
		blob(f, color, S(0.12, 0.9), S(0.5, 0.5), { rotation = i * 60, z = z, round = 3 })
	end
	for i = 0, 5 do
		local a = math.rad(i * 60)
		blob(f, color, S(0.08, 0.26), S(0.5 + math.sin(a) * 0.3, 0.5 - math.cos(a) * 0.3), { rotation = i * 60 + 90, z = z, round = 2 })
	end
	blob(f, Color3.new(1, 1, 1), S(0.18, 0.18), S(0.5, 0.5), { round = "full", z = z + 1 })
end

ICONS.shield = function(f, z, color)
	color = color or C.Cyan
	blob(f, color, S(0.74, 0.5), S(0.5, 0.36), { round = 6, z = z, stroke = 2, strokeColor = C.Ink })
	blob(f, color, S(0.52, 0.52), S(0.5, 0.6), { rotation = 45, round = 4, z = z, stroke = 2, strokeColor = C.Ink })
	blob(f, color, S(0.7, 0.36), S(0.5, 0.42), { round = 6, z = z + 1 })
	blob(f, Color3.new(1, 1, 1), S(0.12, 0.42), S(0.5, 0.5), { round = 3, z = z + 2, transparency = 0.15 })
end

ICONS.disco = function(f, z)
	blob(f, Color3.fromRGB(220, 225, 245), S(0.8, 0.8), S(0.5, 0.52), { round = "full", z = z, stroke = 2, strokeColor = C.Ink })
	local tiles = { C.Pink, C.Cyan, C.Purple, C.Yellow }
	for i = 0, 7 do
		local a = math.rad(i * 45)
		blob(f, tiles[i % 4 + 1], S(0.14, 0.14), S(0.5 + math.cos(a) * 0.22, 0.52 + math.sin(a) * 0.22), { z = z + 1, round = 2, rotation = 45 })
	end
	blob(f, Color3.new(1, 1, 1), S(0.16, 0.16), S(0.4, 0.4), { round = "full", z = z + 2 })
	blob(f, C.Gray, S(0.06, 0.16), S(0.5, 0.06), { z = z })
end

ICONS.meteor = function(f, z)
	for i = 0, 2 do
		blob(f, if i == 1 then C.Yellow else C.Orange, S(0.14, 0.55 - i * 0.1), S(0.36 - i * 0.08, 0.36 + i * 0.06), { rotation = 45, round = "full", z = z, transparency = 0.1 + i * 0.2 })
	end
	blob(f, C.Orange, S(0.46, 0.46), S(0.62, 0.62), { round = "full", z = z + 1, stroke = 2, strokeColor = UIKit.darker(C.Orange, 0.5) })
	blob(f, C.Yellow, S(0.22, 0.22), S(0.58, 0.58), { round = "full", z = z + 2 })
end

ICONS.decoy = function(f, z)
	local card = Color3.fromRGB(205, 160, 105)
	blob(f, card, S(0.62, 0.86), S(0.5, 0.5), { round = 4, z = z, stroke = 2, strokeColor = UIKit.darker(card, 0.5) })
	blob(f, Color3.fromRGB(255, 220, 200), S(0.3, 0.3), S(0.5, 0.32), { round = "full", z = z + 1 })
	blob(f, C.Purple, S(0.36, 0.14), S(0.5, 0.2), { round = 3, z = z + 2 })
	blob(f, C.Pink, S(0.38, 0.32), S(0.5, 0.66), { round = 4, z = z + 1 })
end

ICONS.map = function(f, z)
	blob(f, Color3.fromRGB(240, 230, 200), S(0.84, 0.66), S(0.5, 0.52), { round = 4, z = z, rotation = -6, stroke = 2, strokeColor = UIKit.darker(C.Orange, 0.3) })
	blob(f, C.Green, S(0.3, 0.2), S(0.32, 0.46), { round = "full", z = z + 1 })
	blob(f, C.Cyan, S(0.26, 0.18), S(0.66, 0.64), { round = "full", z = z + 1 })
	blob(f, C.Red, S(0.2, 0.2), S(0.62, 0.36), { round = "full", z = z + 2, stroke = 1.5, strokeColor = C.Ink })
end

ICONS.crate = function(f, z, color)
	color = color or C.Pink
	blob(f, color, S(0.78, 0.66), S(0.5, 0.58), { round = 4, z = z, stroke = 2, strokeColor = C.Ink })
	blob(f, UIKit.lighter(color, 0.25), S(0.86, 0.2), S(0.5, 0.3), { round = 3, z = z + 1, stroke = 1.5, strokeColor = C.Ink })
	blob(f, C.Yellow, S(0.14, 0.7), S(0.5, 0.54), { z = z + 2 })
	blob(f, C.Yellow, S(0.24, 0.18), S(0.5, 0.42), { round = 3, z = z + 3 })
end

ICONS.rebirth = function(f, z, color)
	color = color or C.Orange
	local r = blob(f, color, S(0.78, 0.78), S(0.5, 0.5), { round = "full", transparency = 1, z = z })
	UIKit.stroke(r, 5, color, true)
	blob(f, color, S(0.3, 0.3), S(0.8, 0.28), { rotation = 45, z = z + 1, round = 2 })
	blob(f, C.Panel, S(0.22, 0.2), S(0.72, 0.18), { z = z + 2, rotation = 20 })
	blob(f, C.Yellow, S(0.26, 0.26), S(0.5, 0.5), { round = "full", z = z + 1 })
end

ICONS.hammer = function(f, z)
	blob(f, Color3.fromRGB(150, 100, 60), S(0.14, 0.7), S(0.46, 0.58), { rotation = -35, z = z, round = 3 })
	blob(f, Color3.fromRGB(200, 205, 220), S(0.56, 0.26), S(0.62, 0.32), { rotation = -35, z = z + 1, round = 4, stroke = 2, strokeColor = C.Ink })
end

ICONS.fire = function(f, z)
	blob(f, C.Orange, S(0.62, 0.62), S(0.5, 0.62), { round = "full", z = z })
	blob(f, C.Orange, S(0.44, 0.44), S(0.5, 0.38), { rotation = 45, z = z, round = 4 })
	blob(f, C.Yellow, S(0.34, 0.36), S(0.5, 0.66), { round = "full", z = z + 1 })
end

function UIKit.icon(parent, kind, sizePx, pos, props)
	props = props or {}
	local f = create("Frame", {
		Name = "Icon_" .. kind,
		BackgroundTransparency = 1,
		Size = if typeof(sizePx) == "UDim2" then sizePx else UDim2.fromOffset(sizePx, sizePx),
		Position = pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		Rotation = props.rotation or 0,
		ZIndex = props.z or 1,
		LayoutOrder = props.order or 0,
		Parent = parent,
	})
	create("UIAspectRatioConstraint", { AspectRatio = 1, Parent = f })
	local draw = ICONS[kind] or ICONS.sparkle
	draw(f, props.z or 1, props.color)
	return f
end

----------------------------------------------------------------------
-- buttons
----------------------------------------------------------------------
local function lipGradient(parent)
	return create("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
			ColorSequenceKeypoint.new(0.78, Color3.fromRGB(222, 222, 230)),
			ColorSequenceKeypoint.new(0.8, Color3.fromRGB(160, 160, 175)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 150, 165)),
		}),
		Rotation = 90,
		Parent = parent,
	})
end

local shines = {}

-- props: name, anchor, order, z, radius, textColor, maxText, rich, icon, iconColor, shine, font
function UIKit.button(parent, text, colorName, size, pos, onClick, props)
	props = props or {}
	local color = UIKit.color(colorName)
	local btn = create("TextButton", {
		Name = props.name or "Button",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = color,
		Size = size,
		Position = pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = props.z or 1,
		ClipsDescendants = false,
		Parent = parent,
	})
	UIKit.corner(btn, props.radius or 14)
	UIKit.stroke(btn, 3, UIKit.darker(color, 0.5), true)
	lipGradient(btn)
	local scale = create("UIScale", { Parent = btn })
	local z = (props.z or 1) + 1
	local textLeft = 7
	if props.icon then
		UIKit.icon(btn, props.icon, UDim2.fromScale(1, 0.7), UDim2.new(0, 10, 0.44, 0), { anchor = Vector2.new(0, 0.5), z = z, color = props.iconColor })
		textLeft = 0
	end
	local label = UIKit.text(btn, text, {
		size = if props.icon then UDim2.new(1, -60, 0.76, 0) else UDim2.new(1, -14, 0.76, 0),
		pos = if props.icon then UDim2.new(0, 52, 0.06, 0) else UDim2.new(0, textLeft, 0.06, 0),
		color = props.textColor or C.White,
		strokeSize = 2.5,
		strokeColor = UIKit.darker(color, 0.62),
		maxSize = props.maxText or 34,
		z = z,
		rich = props.rich,
		font = props.font or UIKit.TitleFont,
	})
	if props.shine then
		local shine = create("Frame", {
			Name = "Shine",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0.8, 0),
			ZIndex = z,
			Parent = btn,
		})
		UIKit.corner(shine, props.radius or 14)
		local g = create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.42, 1),
				NumberSequenceKeypoint.new(0.5, 0.2),
				NumberSequenceKeypoint.new(0.58, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Rotation = 20,
			Offset = Vector2.new(-1, 0),
			Parent = shine,
		})
		table.insert(shines, g)
	end
	btn.MouseEnter:Connect(function()
		UIKit.tween(scale, 0.14, { Scale = 1.05 }, Enum.EasingStyle.Back)
		UIKit.tween(btn, 0.14, { Rotation = if (btn:GetAttribute("TiltDir") or 1) > 0 then 1.5 else -1.5 })
	end)
	btn.MouseLeave:Connect(function()
		UIKit.tween(scale, 0.14, { Scale = 1 })
		UIKit.tween(btn, 0.14, { Rotation = 0 })
	end)
	btn.MouseButton1Down:Connect(function()
		UIKit.tween(scale, 0.07, { Scale = 0.92 })
	end)
	btn.MouseButton1Up:Connect(function()
		UIKit.tween(scale, 0.25, { Scale = 1 }, Enum.EasingStyle.Back)
	end)
	if onClick then
		btn.Activated:Connect(function()
			if btn:GetAttribute("Disabled") then
				Sound.play("BonkAlt", 0.25, 1.6)
				UIKit.shake(btn, 4, 0.2)
				return
			end
			UIKit.click()
			onClick(btn)
		end)
	end
	return btn, label
end

function UIKit.setButton(btn, text, colorName, disabled)
	local color = UIKit.color(colorName)
	btn.BackgroundColor3 = color
	btn:SetAttribute("Disabled", disabled == true)
	local label = btn:FindFirstChild("Label")
	if label then
		label.Text = text
		local s = label:FindFirstChildOfClass("UIStroke")
		if s then
			s.Color = UIKit.darker(color, 0.62)
		end
	end
	local border = btn:FindFirstChildOfClass("UIStroke")
	if border then
		border.Color = UIKit.darker(color, 0.5)
	end
end

-- a little red "!" / number badge on the corner of any button
function UIKit.badge(parent)
	local b = create("Frame", {
		Name = "Badge",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -4, 0, 4),
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = C.Red,
		Visible = false,
		ZIndex = 20,
		Parent = parent,
	})
	UIKit.corner(b, "full")
	UIKit.stroke(b, 2.5, C.White, true)
	UIKit.text(b, "!", { size = UDim2.new(1, -6, 1, -6), pos = UDim2.fromOffset(3, 3), z = 21, font = UIKit.TitleFont, stroke = false })
	return b
end

function UIKit.setBadge(b, value)
	local show = value ~= nil and value ~= false and value ~= 0
	if show and not b.Visible then
		UIKit.punch(b, 1.6, 0.4)
	end
	b.Visible = show
	if show then
		b.Label.Text = if typeof(value) == "number" then tostring(value) else "!"
	end
end

----------------------------------------------------------------------
-- progress bar with a trailing "ghost" (damage) fill
----------------------------------------------------------------------
function UIKit.bar(parent, props)
	local back = create("Frame", {
		Name = props.name or "Bar",
		AnchorPoint = props.anchor or Vector2.zero,
		Position = props.pos or UDim2.new(),
		Size = props.size,
		BackgroundColor3 = C.Ink,
		ZIndex = props.z or 1,
		Parent = parent,
	})
	UIKit.corner(back, props.radius or 10)
	UIKit.stroke(back, props.strokeSize or 3, props.strokeColor or C.Ink, true)
	local z = (props.z or 1)
	local ghost = create("Frame", { Name = "Ghost", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = z + 1, Parent = back })
	UIKit.corner(ghost, props.radius or 10)
	local fill = create("Frame", { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = props.color or C.Pink, BorderSizePixel = 0, ZIndex = z + 2, Parent = back })
	UIKit.corner(fill, props.radius or 10)
	lipGradient(fill)
	local label = UIKit.text(back, props.text or "", { size = UDim2.new(1, -16, 0.8, 0), pos = UDim2.new(0, 8, 0.1, 0), z = z + 3, maxSize = props.maxText or 22 })
	local bar = { back = back, fill = fill, ghost = ghost, label = label, value = 1 }
	function bar.set(frac, instant)
		frac = math.clamp(frac, 0, 1)
		local old = bar.value
		bar.value = frac
		if instant then
			fill.Size = UDim2.fromScale(frac, 1)
			ghost.Size = UDim2.fromScale(frac, 1)
			return
		end
		UIKit.tween(fill, 0.18, { Size = UDim2.fromScale(frac, 1) })
		if frac < old then
			task.delay(0.35, function()
				if bar.value == frac then
					UIKit.tween(ghost, 0.4, { Size = UDim2.fromScale(frac, 1) })
				end
			end)
		else
			ghost.Size = UDim2.fromScale(frac, 1)
		end
	end
	return bar
end

----------------------------------------------------------------------
-- screen + scaling
----------------------------------------------------------------------
function UIKit.screen()
	if screen then
		return screen, root
	end
	screen = create("ScreenGui", {
		Name = "BaddieUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		IgnoreGuiInset = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	root = create("Frame", {
		Name = "Root",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Parent = screen,
	})
	uiScale = create("UIScale", { Parent = root })
	local function update()
		local vp = screen.AbsoluteSize
		if vp.X < 2 then
			local cam = workspace.CurrentCamera
			vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
		end
		local s = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.5, 1.4)
		uiScale.Scale = s
		root.Size = UDim2.fromScale(1 / s, 1 / s)
		for _, fn in layoutCallbacks do
			task.spawn(fn)
		end
	end
	update()
	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(update)
	return screen, root
end

-- phones: the safe area is short, so HUD clusters go compact and may use the top-bar row
function UIKit.isCompact()
	UIKit.screen()
	return screen.AbsoluteSize.Y > 1 and screen.AbsoluteSize.Y < 500
end

-- height of Roblox's top bar in design units (our safe area starts below it)
function UIKit.topInset()
	UIKit.screen()
	return GuiService:GetGuiInset().Y / uiScale.Scale
end

-- run fn now and whenever the screen size changes (rotation, window resize)
function UIKit.onLayout(fn)
	UIKit.screen()
	table.insert(layoutCallbacks, fn)
	fn()
end

function UIKit.scale()
	UIKit.screen()
	return uiScale.Scale
end

-- world position -> offset inside `root` (design units), nil if behind the camera
function UIKit.worldToRoot(pos)
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	local v, onScreen = cam:WorldToScreenPoint(pos)
	if v.Z < 0 then
		return nil
	end
	UIKit.screen()
	local screenPos = Vector2.new(v.X, v.Y) - root.AbsolutePosition
	return screenPos / uiScale.Scale, onScreen
end

-- absolute (pixel) center of a gui -> design units inside root
function UIKit.screenToRoot(v)
	UIKit.screen()
	return (v - root.AbsolutePosition) / uiScale.Scale
end

function UIKit.guiToRoot(gui)
	UIKit.screen()
	local c = gui.AbsolutePosition + gui.AbsoluteSize / 2 - root.AbsolutePosition
	return c / uiScale.Scale
end

----------------------------------------------------------------------
-- modal panels (blurred backdrop)
----------------------------------------------------------------------
local function ensureBackdrop()
	if backdrop then
		return
	end
	local _, r = UIKit.screen()
	backdrop = create("TextButton", {
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 18,
		Parent = r,
	})
	backdrop.Activated:Connect(function()
		UIKit.closeAll()
	end)
	blur = Instance.new("BlurEffect")
	blur.Name = "PanelBlur"
	blur.Size = 0
	blur.Parent = Lighting
end

local function anyOpen()
	for _, m in modals do
		if m.Visible then
			return true
		end
	end
	return false
end

local function refreshBackdrop()
	ensureBackdrop()
	local open = anyOpen()
	if open then
		backdrop.Visible = true
		UIKit.tween(backdrop, 0.2, { BackgroundTransparency = 0.55 })
		UIKit.tween(blur, 0.25, { Size = 14 })
	else
		UIKit.tween(backdrop, 0.15, { BackgroundTransparency = 1 })
		UIKit.tween(blur, 0.2, { Size = 0 })
		task.delay(0.16, function()
			if not anyOpen() then
				backdrop.Visible = false
			end
		end)
	end
end

-- props: icon, accent (color name)
function UIKit.panel(name, title, size, props)
	props = props or {}
	local _, r = UIKit.screen()
	ensureBackdrop()
	local accent = UIKit.color(props.accent or "Pink")
	local frame = create("Frame", {
		Name = name,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.53),
		Size = size,
		BackgroundColor3 = C.Panel,
		Visible = false,
		ZIndex = 20,
		Parent = r,
	})
	UIKit.corner(frame, 22)
	UIKit.stroke(frame, 4, C.Ink, true)
	create("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), Color3.fromRGB(175, 165, 205)),
		Rotation = 90,
		Parent = frame,
	})
	create("UIScale", { Name = "PopScale", Parent = frame })
	-- header band
	local header = create("Frame", {
		Name = "Header",
		BackgroundColor3 = accent,
		Size = UDim2.new(1, 0, 0, 64),
		ZIndex = 21,
		Parent = frame,
	})
	UIKit.corner(header, 22)
	lipGradient(header)
	create("Frame", { -- square off the header's bottom corners
		BackgroundColor3 = accent,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 1, -22),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = 21,
		Parent = header,
	}, { create("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(150, 150, 165)), Rotation = 90 }) })
	local titleLeft = 24
	if props.icon then
		UIKit.icon(header, props.icon, 46, UDim2.fromOffset(18, 9), { z = 23, rotation = -8 })
		titleLeft = 74
	end
	UIKit.title(frame, title, {
		size = UDim2.new(1, -titleLeft - 90, 0, 44),
		pos = UDim2.fromOffset(titleLeft, 10),
		alignX = Enum.TextXAlignment.Left,
		color = C.White,
		strokeColor = UIKit.darker(accent, 0.6),
		maxSize = 40,
		z = 23,
		name = "Title",
	})
	local close = UIKit.button(frame, "", "Red", UDim2.fromOffset(48, 48), UDim2.new(1, -62, 0, 8), function()
		UIKit.close(frame)
	end, { z = 24, radius = 24, name = "Close" })
	UIKit.icon(close, "x", 22, UDim2.fromScale(0.5, 0.46), { anchor = Vector2.new(0.5, 0.5), z = 26 })
	local content = create("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 78),
		Size = UDim2.new(1, -40, 1, -94),
		ZIndex = 21,
		Parent = frame,
	})
	table.insert(modals, frame)
	return frame, content
end

UIKit.PanelOpened = nil -- optional callback(frame)

function UIKit.open(frame)
	for _, m in modals do
		if m ~= frame then
			m.Visible = false
		end
	end
	local wasOpen = frame.Visible
	frame:SetAttribute("CloseToken", (frame:GetAttribute("CloseToken") or 0) + 1)
	frame.Visible = true
	local s = frame:FindFirstChild("PopScale")
	if s and not wasOpen then
		s.Scale = 0.55
		UIKit.tween(s, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
		Sound.play("Panel", nil, Sound.vary(1.05, 0.03))
	end
	refreshBackdrop()
end

function UIKit.close(frame)
	if not frame.Visible then
		return
	end
	local s = frame:FindFirstChild("PopScale")
	if s then
		local token = (frame:GetAttribute("CloseToken") or 0) + 1
		frame:SetAttribute("CloseToken", token)
		UIKit.tween(s, 0.12, { Scale = 0.85 })
		task.delay(0.12, function()
			if frame:GetAttribute("CloseToken") ~= token then
				return
			end
			frame.Visible = false
			s.Scale = 1
			refreshBackdrop()
		end)
	else
		frame.Visible = false
		refreshBackdrop()
	end
end

function UIKit.closeAll()
	for _, m in modals do
		m.Visible = false
	end
	refreshBackdrop()
end

function UIKit.toggle(frame)
	if frame.Visible then
		UIKit.close(frame)
	else
		UIKit.open(frame)
	end
end

----------------------------------------------------------------------
-- toasts
----------------------------------------------------------------------
local toastHolder
local toastBottom = 140

-- toasts sit at the bottom in the lobby and above the ability bar in a match
function UIKit.setToastOffset(px)
	toastBottom = px
	if toastHolder then
		toastHolder.Position = UDim2.new(0.5, 0, 1, -px)
	end
end
local ICON_FOR_COLOR = { Yellow = "coin", Green = "check", Red = "x", Pink = "heart", Cyan = "sparkle", Purple = "sparkle", Orange = "bolt" }

function UIKit.toast(msg, colorName, icon)
	local _, r = UIKit.screen()
	if not toastHolder then
		toastHolder = create("Frame", {
			Name = "Toasts",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -toastBottom),
			Size = UDim2.fromOffset(660, 230),
			ZIndex = 60,
			Parent = r,
		})
		create("UIListLayout", {
			VerticalAlignment = Enum.VerticalAlignment.Bottom,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = toastHolder,
		})
	end
	local color = UIKit.color(colorName)
	local holder = create("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(640, 46),
		LayoutOrder = math.floor(os.clock() * 100),
		Parent = toastHolder,
	})
	local pill = create("Frame", {
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.08,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 1.6, 0),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 60,
		Parent = holder,
	})
	UIKit.corner(pill, 23)
	UIKit.stroke(pill, 3, color, true)
	UIKit.icon(pill, icon or ICON_FOR_COLOR[colorName] or "sparkle", 30, UDim2.new(0, 12, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 61 })
	local label = UIKit.text(pill, msg, { size = UDim2.new(1, -70, 1, -12), pos = UDim2.fromOffset(52, 6), color = color, maxSize = 24, z = 61 })
	UIKit.tween(pill, 0.3, { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Back)
	Sound.play("Toast", nil, Sound.vary(1, 0.04), 0.1)
	task.delay(3.2, function()
		UIKit.tween(pill, 0.25, { BackgroundTransparency = 1, Position = UDim2.fromScale(0.5, -0.3) })
		UIKit.tween(label, 0.25, { TextTransparency = 1 })
		local st = label:FindFirstChildOfClass("UIStroke")
		if st then
			UIKit.tween(st, 0.25, { Transparency = 1 })
		end
		task.wait(0.26)
		holder:Destroy()
	end)
	local count = 0
	for _, c in toastHolder:GetChildren() do
		if c:IsA("Frame") then
			count += 1
		end
	end
	if count > 4 then
		for _, c in toastHolder:GetChildren() do
			if c:IsA("Frame") then
				c:Destroy()
				break
			end
		end
	end
end

----------------------------------------------------------------------
-- shared animation loop (button shines)
----------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(2.6)
		for i = #shines, 1, -1 do
			local g = shines[i]
			if not g.Parent then
				table.remove(shines, i)
			elseif g.Parent.Parent and g.Parent.Parent:IsA("GuiObject") and g.Parent.Parent.Visible then
				g.Offset = Vector2.new(-1, 0)
				UIKit.tween(g, 0.7, { Offset = Vector2.new(1, 0) }, Enum.EasingStyle.Sine)
			end
		end
	end
end)

return UIKit
