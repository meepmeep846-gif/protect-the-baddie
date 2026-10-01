-- Icons: the game's vector icon set, drawn from rounded frames (crisp at any size, tintable,
-- no image uploads). Icons.draw(frame, kind, z, color) fills a square frame.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Icons = {}

local C = Config.Colors

local function darker(c, amount)
	return c:Lerp(Color3.new(0, 0, 0), amount or 0.35)
end

local function lighter(c, amount)
	return c:Lerp(Color3.new(1, 1, 1), amount or 0.35)
end

local function blob(parent, color, size, pos, props)
	props = props or {}
	local f = Instance.new("Frame")
	f.Name = props.name or "Piece"
	f.BackgroundColor3 = color
	f.BackgroundTransparency = props.transparency or 0
	f.BorderSizePixel = 0
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Size = size
	f.Position = pos
	f.Rotation = props.rotation or 0
	f.ZIndex = props.z or 1
	if props.round then
		local corner = Instance.new("UICorner")
		corner.CornerRadius = if props.round == "full" then UDim.new(1, 0) else UDim.new(0, props.round)
		corner.Parent = f
	end
	if props.stroke then
		local s = Instance.new("UIStroke")
		s.Thickness = props.stroke
		s.Color = props.strokeColor or C.Ink
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.LineJoinMode = Enum.LineJoinMode.Round
		s.Parent = f
	end
	f.Parent = parent
	return f
end

local function stroke(parent, thickness, color)
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Color = color
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Parent = parent
	return s
end

-- ring outline (transparent disc with a border stroke)
local function ring(parent, color, size, pos, thickness, z)
	local r = blob(parent, color, size, pos, { round = "full", transparency = 1, z = z })
	local s = Instance.new("UIStroke")
	s.Thickness = thickness
	s.Color = color
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = r
	return r
end

-- right-angled triangle whose 90 degree apex points `dir` degrees (0 = right, 90 = down):
-- a diamond cut in half by a hard-edged UIGradient. `size` is the diamond's side (scale).
local HALF = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.499, 1),
	NumberSequenceKeypoint.new(0.501, 0),
	NumberSequenceKeypoint.new(1, 0),
})
local function tri(parent, color, size, pos, dir, z)
	-- turn the square so one corner points along `dir`; the cut then runs corner to corner
	local f = blob(parent, color, UDim2.fromScale(size, size), pos, { rotation = dir - 45, z = z, name = "Tri" })
	local g = Instance.new("UIGradient")
	g.Transparency = HALF
	g.Rotation = 45
	g.Parent = f
	return f
end

local S = UDim2.fromScale
local ICONS = {}

ICONS.coin = function(f, z)
	blob(f, C.Gold, S(0.92, 0.92), S(0.5, 0.5), { round = "full", stroke = 2, strokeColor = darker(C.Gold, 0.5), z = z })
	blob(f, C.Yellow, S(0.66, 0.66), S(0.5, 0.5), { round = "full", z = z + 1 })
	blob(f, darker(C.Gold, 0.15), S(0.16, 0.42), S(0.5, 0.5), { round = 3, z = z + 2 })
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
	-- lightning: slanted upper stroke, a jog to the right, a slanted lower stroke ending in a point
	color = color or C.Yellow
	local edge = darker(color, 0.5)
	blob(f, color, S(0.24, 0.46), S(0.52, 0.3), { rotation = 28, z = z + 1, stroke = 1.5, strokeColor = edge })
	blob(f, color, S(0.5, 0.16), S(0.5, 0.5), { rotation = -14, z = z + 2, stroke = 1.5, strokeColor = edge })
	blob(f, color, S(0.22, 0.36), S(0.52, 0.66), { rotation = 28, z = z + 1, stroke = 1.5, strokeColor = edge })
	tri(f, color, 0.3, S(0.4, 0.8), 118, z + 1)
	blob(f, color, S(0.16, 0.3), S(0.5, 0.33), { rotation = 28, z = z + 3 })
	blob(f, color, S(0.14, 0.24), S(0.51, 0.65), { rotation = 28, z = z + 3 })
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
	blob(f, lighter(C.Pink, 0.2), S(0.9, 0.2), S(0.5, 0.39), { round = 3, z = z + 1 })
	blob(f, C.Yellow, S(0.16, 0.66), S(0.5, 0.62), { z = z + 2 })
	blob(f, C.Yellow, S(0.3, 0.24), S(0.36, 0.2), { round = "full", rotation = 25, z = z + 2 })
	blob(f, C.Yellow, S(0.3, 0.24), S(0.64, 0.2), { round = "full", rotation = -25, z = z + 2 })
end

ICONS.bag = function(f, z)
	-- shopping bag: handle behind a body with a fold + heart tag
	local handle = darker(C.Pink, 0.25)
	blob(f, handle, S(0.08, 0.3), S(0.36, 0.3), { z = z, round = 2 })
	blob(f, handle, S(0.08, 0.3), S(0.64, 0.3), { z = z, round = 2 })
	blob(f, handle, S(0.36, 0.08), S(0.5, 0.16), { z = z, round = 2 })
	blob(f, C.Pink, S(0.78, 0.6), S(0.5, 0.64), { round = 5, z = z + 1, stroke = 2, strokeColor = darker(C.Pink, 0.5) })
	blob(f, lighter(C.Pink, 0.25), S(0.78, 0.14), S(0.5, 0.4), { round = 3, z = z + 2 })
	blob(f, C.Yellow, S(0.2, 0.2), S(0.43, 0.64), { round = "full", z = z + 3 })
	blob(f, C.Yellow, S(0.2, 0.2), S(0.57, 0.64), { round = "full", z = z + 3 })
	tri(f, C.Yellow, 0.2, S(0.5, 0.7), 90, z + 3)
end

ICONS.users = function(f, z)
	local c1, c2 = C.Cyan, darker(C.Cyan, 0.25)
	blob(f, c2, S(0.3, 0.3), S(0.68, 0.3), { round = "full", z = z })
	blob(f, c2, S(0.46, 0.4), S(0.7, 0.78), { round = "full", z = z })
	blob(f, c1, S(0.34, 0.34), S(0.38, 0.32), { round = "full", z = z + 1 })
	blob(f, c1, S(0.56, 0.44), S(0.38, 0.8), { round = "full", z = z + 1 })
end

ICONS.gem = function(f, z)
	local g = blob(f, C.Cyan, S(0.66, 0.66), S(0.5, 0.5), { rotation = 45, round = 4, z = z, stroke = 2, strokeColor = darker(C.Purple, 0.3) })
	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new(C.Cyan, C.Purple)
	grad.Rotation = 45
	grad.Parent = g
	blob(f, Color3.new(1, 1, 1), S(0.14, 0.14), S(0.42, 0.34), { round = "full", transparency = 0.2, z = z + 1 })
end

ICONS.trophy = function(f, z)
	local gold = C.Yellow
	local r1 = blob(f, gold, S(0.28, 0.3), S(0.22, 0.36), { round = "full", transparency = 1, z = z })
	stroke(r1, 3, darker(gold, 0.2))
	local r2 = blob(f, gold, S(0.28, 0.3), S(0.78, 0.36), { round = "full", transparency = 1, z = z })
	stroke(r2, 3, darker(gold, 0.2))
	blob(f, gold, S(0.56, 0.5), S(0.5, 0.34), { round = 8, z = z + 1 })
	blob(f, gold, S(0.14, 0.2), S(0.5, 0.66), { z = z + 1 })
	blob(f, darker(gold, 0.25), S(0.56, 0.14), S(0.5, 0.82), { round = 3, z = z + 1 })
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
	local edge = darker(C.Orange, 0.25)
	blob(f, c, S(0.9, 0.56), S(0.5, 0.5), { round = 5, z = z, rotation = -12, stroke = 1.5, strokeColor = edge })
	blob(f, C.Ink, S(0.18, 0.18), S(0.07, 0.6), { round = "full", z = z + 1 })
	blob(f, C.Ink, S(0.18, 0.18), S(0.93, 0.4), { round = "full", z = z + 1 })
	for i = 0, 2 do
		blob(f, edge, S(0.05, 0.1), S(0.36 + i * 0.14, 0.53 - i * 0.03), { z = z + 1, rotation = -12 })
	end
end

ICONS.scroll = function(f, z)
	blob(f, Color3.fromRGB(255, 248, 225), S(0.7, 0.86), S(0.5, 0.5), { round = 5, z = z, stroke = 2, strokeColor = darker(C.Orange, 0.3) })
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
	stroke(r, 4, color)
	local r2 = blob(f, color, S(0.46, 0.46), S(0.5, 0.5), { round = "full", transparency = 1, z = z })
	stroke(r2, 3, color)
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
	stroke(ring, 3, C.Gray)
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
	blob(f, C.Ink, S(0.28, 0.28), S(0.5, 0.5), { round = "full", z = z + 2 })
end

-- chubby cartoon star: five triangle points around a round core (scale = overall size)
local function starShape(f, color, scale, z, cx, cy)
	cx, cy = cx or 0.5, cy or 0.55
	for i = 0, 4 do
		local deg = i * 72 - 90
		local a = math.rad(deg)
		local d = 0.27 * scale
		tri(f, color, 0.34 * scale, S(cx + math.cos(a) * d, cy + math.sin(a) * d), deg, z)
	end
	-- core fills the pentagon between the point bases (circumradius 0.334s) inside the valleys (0.365s)
	blob(f, color, S(0.69 * scale, 0.69 * scale), S(cx, cy), { round = "full", z = z })
end

-- a cluster of stars, like the sparkles emoji (a 4-point star can't be drawn sharp enough)
ICONS.sparkle = function(f, z, color)
	color = color or C.Yellow
	starShape(f, darker(color, 0.55), 0.8, z, 0.4, 0.6)
	starShape(f, color, 0.68, z + 1, 0.4, 0.6)
	starShape(f, darker(color, 0.55), 0.4, z, 0.78, 0.24)
	starShape(f, color, 0.32, z + 1, 0.78, 0.24)
	starShape(f, color, 0.24, z + 1, 0.84, 0.74)
end

ICONS.star = function(f, z, color)
	color = color or C.Yellow
	starShape(f, darker(color, 0.55), 1.08, z)
	starShape(f, color, 0.92, z + 1)
	blob(f, Color3.new(1, 1, 1), S(0.11, 0.11), S(0.44, 0.47), { round = "full", transparency = 0.3, z = z + 2 })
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
	blob(f, C.Orange, S(0.46, 0.46), S(0.62, 0.62), { round = "full", z = z + 1, stroke = 2, strokeColor = darker(C.Orange, 0.5) })
	blob(f, C.Yellow, S(0.22, 0.22), S(0.58, 0.58), { round = "full", z = z + 2 })
end

ICONS.decoy = function(f, z)
	local card = Color3.fromRGB(205, 160, 105)
	blob(f, card, S(0.62, 0.86), S(0.5, 0.5), { round = 4, z = z, stroke = 2, strokeColor = darker(card, 0.5) })
	blob(f, Color3.fromRGB(255, 220, 200), S(0.3, 0.3), S(0.5, 0.32), { round = "full", z = z + 1 })
	blob(f, C.Purple, S(0.36, 0.14), S(0.5, 0.2), { round = 3, z = z + 2 })
	blob(f, C.Pink, S(0.38, 0.32), S(0.5, 0.66), { round = 4, z = z + 1 })
end

ICONS.map = function(f, z)
	blob(f, Color3.fromRGB(240, 230, 200), S(0.84, 0.66), S(0.5, 0.52), { round = 4, z = z, rotation = -6, stroke = 2, strokeColor = darker(C.Orange, 0.3) })
	blob(f, C.Green, S(0.3, 0.2), S(0.32, 0.46), { round = "full", z = z + 1 })
	blob(f, C.Cyan, S(0.26, 0.18), S(0.66, 0.64), { round = "full", z = z + 1 })
	blob(f, C.Red, S(0.2, 0.2), S(0.62, 0.36), { round = "full", z = z + 2, stroke = 1.5, strokeColor = C.Ink })
end

ICONS.crate = function(f, z, color)
	color = color or C.Pink
	blob(f, color, S(0.78, 0.66), S(0.5, 0.58), { round = 4, z = z, stroke = 2, strokeColor = C.Ink })
	blob(f, lighter(color, 0.25), S(0.86, 0.2), S(0.5, 0.3), { round = 3, z = z + 1, stroke = 1.5, strokeColor = C.Ink })
	blob(f, C.Yellow, S(0.14, 0.7), S(0.5, 0.54), { z = z + 2 })
	blob(f, C.Yellow, S(0.24, 0.18), S(0.5, 0.42), { round = 3, z = z + 3 })
end

ICONS.rebirth = function(f, z, color)
	-- circular "go again" arrow around a glowing core
	color = color or C.Orange
	ring(f, color, S(0.7, 0.7), S(0.5, 0.52), 5, z)
	tri(f, color, 0.34, S(0.78, 0.26), 100, z + 1)
	blob(f, C.Yellow, S(0.28, 0.28), S(0.5, 0.52), { round = "full", z = z + 1, stroke = 1.5, strokeColor = darker(C.Orange, 0.4) })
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

ICONS.info = function(f, z, color)
	color = color or C.Cyan
	blob(f, color, S(0.9, 0.9), S(0.5, 0.5), { round = "full", z = z, stroke = 2, strokeColor = darker(color, 0.5) })
	blob(f, Color3.new(1, 1, 1), S(0.16, 0.16), S(0.5, 0.28), { round = "full", z = z + 1 })
	blob(f, Color3.new(1, 1, 1), S(0.15, 0.36), S(0.5, 0.64), { round = 3, z = z + 1 })
end

ICONS.chevron = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	blob(f, color, S(0.18, 0.5), S(0.52, 0.33), { rotation = -45, z = z, round = 3 })
	blob(f, color, S(0.18, 0.5), S(0.52, 0.67), { rotation = 45, z = z, round = 3 })
end

ICONS.back = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	blob(f, color, S(0.18, 0.5), S(0.48, 0.33), { rotation = 45, z = z, round = 3 })
	blob(f, color, S(0.18, 0.5), S(0.48, 0.67), { rotation = -45, z = z, round = 3 })
end

ICONS.plus = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	blob(f, color, S(0.2, 0.8), S(0.5, 0.5), { z = z, round = 3 })
	blob(f, color, S(0.8, 0.2), S(0.5, 0.5), { z = z, round = 3 })
end

ICONS.minus = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	blob(f, color, S(0.8, 0.2), S(0.5, 0.5), { z = z, round = 3 })
end

ICONS.volume = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	blob(f, color, S(0.18, 0.3), S(0.18, 0.5), { z = z, round = 2 })
	tri(f, color, 0.46, S(0.55, 0.5), 180, z)
	blob(f, color, S(0.08, 0.28), S(0.7, 0.5), { z = z, round = 3 })
	blob(f, color, S(0.08, 0.52), S(0.86, 0.5), { z = z, round = 3 })
end

ICONS.clock = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	ring(f, color, S(0.82, 0.82), S(0.5, 0.5), 3, z)
	blob(f, color, S(0.12, 0.32), S(0.5, 0.36), { z = z, round = 2 })
	blob(f, color, S(0.26, 0.12), S(0.6, 0.5), { z = z, round = 2 })
end

ICONS.controller = function(f, z, color)
	color = color or Color3.new(1, 1, 1)
	blob(f, color, S(0.86, 0.46), S(0.5, 0.5), { z = z, round = 8 })
	blob(f, color, S(0.3, 0.36), S(0.22, 0.66), { z = z, round = "full" })
	blob(f, color, S(0.3, 0.36), S(0.78, 0.66), { z = z, round = "full" })
	blob(f, C.Ink, S(0.08, 0.24), S(0.3, 0.48), { z = z + 1 })
	blob(f, C.Ink, S(0.24, 0.08), S(0.3, 0.48), { z = z + 1 })
	blob(f, C.Ink, S(0.1, 0.1), S(0.68, 0.42), { z = z + 1, round = "full" })
	blob(f, C.Ink, S(0.1, 0.1), S(0.78, 0.54), { z = z + 1, round = "full" })
end

ICONS.target = function(f, z, color)
	color = color or C.Red
	ring(f, color, S(0.86, 0.86), S(0.5, 0.5), 3, z)
	ring(f, color, S(0.46, 0.46), S(0.5, 0.5), 3, z)
	blob(f, color, S(0.14, 0.14), S(0.5, 0.5), { round = "full", z = z })
end

ICONS.settings = ICONS.gear
ICONS.close = ICONS.x
ICONS.power = ICONS.bolt

function Icons.list()
	local out = {}
	for k in ICONS do
		table.insert(out, k)
	end
	table.sort(out)
	return out
end

function Icons.has(kind)
	return ICONS[kind] ~= nil
end

-- draw `kind` into a (square) frame; unknown kinds fall back to a sparkle
function Icons.draw(frame, kind, z, color)
	local draw = ICONS[kind] or ICONS.sparkle
	draw(frame, z or 1, color)
end

Icons.darker = darker
Icons.lighter = lighter

return Icons
