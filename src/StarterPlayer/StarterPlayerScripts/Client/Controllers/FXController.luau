-- World juice: tracers, damage numbers, explosions, projectiles, danger telegraphs, armor chunks,
-- camera shake, speech bubbles, confetti, and the sounds that go with all of it.
-- Nothing here affects gameplay. (HUD reactions live in MatchUI / Celebrations.)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Sound = require(Lib.Sound)
local Settings = require(Lib.Settings)

local FX = {}

local player = Players.LocalPlayer
local folder
local ROT_UP = CFrame.Angles(0, 0, math.rad(90))
local C = Config.Colors

local function fxPart(props)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		p[k] = v
	end
	p.Parent = folder
	return p
end

local function camDistance(pos)
	local cam = workspace.CurrentCamera
	return if cam then (cam.CFrame.Position - pos).Magnitude else 0
end

function FX.tracer(from, to, color, thick)
	local len = (to - from).Magnitude
	if len < 0.2 then
		return
	end
	local w = thick or 0.18
	local p = fxPart({
		Color = color or C.Cyan,
		Size = Vector3.new(w, w, len),
		CFrame = CFrame.lookAt(from, to) * CFrame.new(0, 0, -len / 2),
	})
	local life = if thick and thick > 0.3 then 0.35 else 0.12
	UIKit.tween(p, life, { Transparency = 1, Size = Vector3.new(w * 0.2, w * 0.2, len) })
	Debris:AddItem(p, life + 0.05)
	-- tiny impact spark at the end
	local spark = fxPart({ Shape = Enum.PartType.Ball, Color = color or C.Cyan, Size = Vector3.one * (w * 4), Position = to })
	UIKit.tween(spark, 0.12, { Size = Vector3.one * 0.05, Transparency = 1 })
	Debris:AddItem(spark, 0.15)
end

function FX.muzzleFlash(pos, color)
	local p = fxPart({ Shape = Enum.PartType.Ball, Color = color, Size = Vector3.new(1, 1, 1), Position = pos })
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 8
	light.Brightness = 3
	light.Parent = p
	UIKit.tween(p, 0.08, { Size = Vector3.new(0.1, 0.1, 0.1), Transparency = 1 })
	Debris:AddItem(p, 0.1)
end

local function floatingText(pos, text, color, props)
	props = props or {}
	local att = Instance.new("Attachment")
	att.WorldPosition = pos + Vector3.new(math.random(-12, 12) / 10, math.random(0, 10) / 10, math.random(-12, 12) / 10)
	att.Parent = workspace.Terrain
	local bb = Instance.new("BillboardGui")
	local base = props.size or Vector2.new(110, 42)
	bb.Size = UDim2.fromOffset(base.X * 1.7, base.Y * 1.7)
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.MaxDistance = 220
	bb.Parent = att
	local label = UIKit.text(bb, text, {
		color = color,
		strokeSize = props.stroke or 2.5,
		font = props.font or UIKit.TitleFont,
		rotation = props.rotation or math.random(-8, 8),
	})
	UIKit.tween(bb, 0.22, { Size = UDim2.fromOffset(base.X, base.Y) }, Enum.EasingStyle.Back)
	local drift = Vector3.new(math.random(-10, 10) / 10, 3.2, 0)
	UIKit.tween(bb, 0.8, { StudsOffsetWorldSpace = drift }, Enum.EasingStyle.Quad)
	task.delay(0.45, function()
		UIKit.tween(label, 0.35, { TextTransparency = 1 })
		local s = label:FindFirstChildOfClass("UIStroke")
		if s then
			UIKit.tween(s, 0.35, { Transparency = 1 })
		end
	end)
	Debris:AddItem(att, 0.85)
end
FX.floatingText = floatingText

function FX.damageNumber(pos, amount, crit, armored)
	if not Settings.get("DamageNumbers") then
		return
	end
	if crit then
		floatingText(pos, "CRIT " .. tostring(amount), C.Yellow, { size = Vector2.new(170, 58), stroke = 3 })
	elseif armored then
		floatingText(pos, tostring(amount), C.Gray, { size = Vector2.new(80, 30) })
	else
		local big = amount >= 100
		floatingText(pos, tostring(amount), if big then C.Orange else C.White, { size = if big then Vector2.new(130, 48) else Vector2.new(100, 38) })
	end
end

function FX.ring(pos, radius, color, duration, thickness)
	local p = fxPart({
		Shape = Enum.PartType.Cylinder,
		Color = color,
		Transparency = 0.2,
		Size = Vector3.new(thickness or 0.4, 2, 2),
		CFrame = CFrame.new(pos) * ROT_UP,
	})
	UIKit.tween(p, duration or 0.4, { Size = Vector3.new(thickness or 0.4, radius * 2, radius * 2), Transparency = 1 })
	Debris:AddItem(p, (duration or 0.4) + 0.05)
end

function FX.sphere(pos, radius, color, duration)
	local p = fxPart({ Shape = Enum.PartType.Ball, Color = color, Transparency = 0.25, Size = Vector3.new(1, 1, 1), Position = pos })
	UIKit.tween(p, duration or 0.35, { Size = Vector3.new(radius * 2, radius * 2, radius * 2), Transparency = 1 })
	Debris:AddItem(p, (duration or 0.35) + 0.05)
end

function FX.burst(pos, color, count, speed, props)
	props = props or {}
	local att = Instance.new("Attachment")
	att.WorldPosition = pos
	att.Parent = workspace.Terrain
	local pe = Instance.new("ParticleEmitter")
	pe.Color = ColorSequence.new(color)
	pe.LightEmission = props.light or 0.6
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, props.size or 0.9), NumberSequenceKeypoint.new(1, 0) })
	pe.Speed = NumberRange.new(speed or 12, (speed or 12) * 1.8)
	pe.Lifetime = NumberRange.new(props.life or 0.35, (props.life or 0.35) * 2)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Acceleration = props.gravity or Vector3.zero
	pe.RotSpeed = NumberRange.new(-200, 200)
	pe.Rate = 0
	pe.Drag = props.drag or 3
	if props.texture then
		pe.Texture = props.texture
	end
	pe.Parent = att
	pe:Emit(count or 16)
	Debris:AddItem(att, 2)
end

-- flying chunks (real parts, client-only physics)
function FX.chunks(pos, color, count, size)
	for _ = 1, count do
		local p = Instance.new("Part")
		p.Size = Vector3.one * (size or 0.5) * (0.6 + math.random() * 0.8)
		p.Color = color
		p.Material = Enum.Material.SmoothPlastic
		p.CanCollide = true
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.CFrame = CFrame.new(pos) * CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
		p.CollisionGroup = "Enemies"
		p.Parent = folder
		p.AssemblyLinearVelocity = Vector3.new(math.random(-18, 18), 22 + math.random() * 14, math.random(-18, 18))
		p.AssemblyAngularVelocity = Vector3.new(math.random(-15, 15), math.random(-15, 15), math.random(-15, 15))
		task.delay(1.2, function()
			UIKit.tween(p, 0.4, { Transparency = 1 })
		end)
		Debris:AddItem(p, 1.7)
	end
end

local shakeUntil, shakePower = 0, 0
function FX.shake(power, duration)
	if not Settings.get("Shake") then
		return
	end
	shakePower = math.max(shakePower, power or 0.6)
	shakeUntil = math.max(shakeUntil, os.clock() + (duration or 0.4))
end

-- camera shake that falls off with distance from the camera
function FX.shakeAt(pos, power, duration, range)
	local d = camDistance(pos)
	local k = 1 - math.clamp(d / (range or 120), 0, 1)
	if k > 0.05 then
		FX.shake(power * k, duration)
	end
end

function FX.flash(color, from, duration)
	if not Settings.get("Flashes") then
		return
	end
	local _, root = UIKit.screen()
	local f = Instance.new("Frame")
	f.BackgroundColor3 = color
	f.BackgroundTransparency = from or 0.3
	f.BorderSizePixel = 0
	f.Size = UDim2.fromScale(2, 2)
	f.Position = UDim2.fromScale(-0.5, -0.5)
	f.ZIndex = 100
	f.Parent = root
	UIKit.tween(f, duration or 0.5, { BackgroundTransparency = 1 })
	Debris:AddItem(f, (duration or 0.5) + 0.05)
end

function FX.explosion(pos, radius, color, silent)
	local ex = Instance.new("Explosion")
	ex.Position = pos
	ex.BlastRadius = math.min(radius, 20)
	ex.BlastPressure = 0
	ex.DestroyJointRadiusPercent = 0
	ex.ExplosionType = Enum.ExplosionType.NoCraters
	ex.Parent = workspace
	FX.sphere(pos, radius, color or C.Orange, 0.3)
	FX.burst(pos, Color3.fromRGB(80, 70, 80), 14, 10, { size = 2.2, life = 0.6, light = 0, gravity = Vector3.new(0, 6, 0) })
	if not silent then
		Sound.at(if math.random() < 0.5 then "Explosion" else "ExplosionAlt", pos, 0.6, Sound.vary(1, 0.1), 300)
	end
end

function FX.confetti(pos)
	if not pos then
		local char = player.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then
			return
		end
		pos = root.Position + Vector3.new(0, 4, 0)
	end
	for _, c in { C.Pink, C.Cyan, C.Yellow, C.Green, C.Purple } do
		FX.burst(pos, c, 16, 18, { size = 0.5, life = 0.9, light = 0.3, gravity = Vector3.new(0, -25, 0), drag = 1.5 })
	end
	Sound.play("Sparkle", 0.5)
end

-- arcing projectile (spit, venom)
function FX.lob(from, to, flight, color)
	local ball = fxPart({ Shape = Enum.PartType.Ball, Color = color, Size = Vector3.one * 1.2, Position = from })
	local trail = Instance.new("ParticleEmitter")
	trail.Color = ColorSequence.new(color)
	trail.LightEmission = 0.7
	trail.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0) })
	trail.Lifetime = NumberRange.new(0.25, 0.4)
	trail.Speed = NumberRange.new(0, 1)
	trail.Rate = 60
	trail.Parent = ball
	local height = math.clamp((to - from).Magnitude * 0.25, 4, 14)
	Sound.at("Pop", from, 0.35, Sound.vary(0.6, 0.1), 140)
	task.spawn(function()
		local t0 = os.clock()
		while true do
			local a = math.clamp((os.clock() - t0) / flight, 0, 1)
			local p = from:Lerp(to, a) + Vector3.new(0, math.sin(a * math.pi) * height, 0)
			ball.Position = p
			if a >= 1 then
				break
			end
			RunService.RenderStepped:Wait()
		end
		ball:Destroy()
	end)
end

function FX.splat(pos, radius, color)
	local puddle = fxPart({
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = color,
		Transparency = 0.25,
		Size = Vector3.new(0.15, 1, 1),
		CFrame = CFrame.new(pos + Vector3.new(0, -0.35, 0)) * ROT_UP,
	})
	UIKit.tween(puddle, 0.15, { Size = Vector3.new(0.15, radius * 2, radius * 2) })
	task.delay(0.6, function()
		UIKit.tween(puddle, 0.5, { Transparency = 1 })
	end)
	Debris:AddItem(puddle, 1.2)
	FX.burst(pos + Vector3.new(0, 0.5, 0), color, 18, 14, { size = 0.7, gravity = Vector3.new(0, -40, 0), life = 0.4 })
	Sound.at("Bite", pos, 0.3, Sound.vary(1.5, 0.1), 120)
end

-- danger zones: a circle (dir == nil) or a lane (dir given) that fills up, then vanishes
function FX.telegraph(pos, dir, sizeA, sizeB, time)
	time = time or 1
	local ground = pos + Vector3.new(0, 0.12, 0)
	local outline, fill
	if dir then
		local length, width = sizeA, sizeB or 8
		local cf = CFrame.lookAt(ground, ground + dir) * CFrame.new(0, 0, -length / 2)
		outline = fxPart({ Color = C.Red, Transparency = 0.6, Size = Vector3.new(width, 0.1, length), CFrame = cf })
		fill = fxPart({ Color = C.Red, Transparency = 0.35, Size = Vector3.new(width, 0.12, 0.1), CFrame = CFrame.lookAt(ground, ground + dir) })
		UIKit.tween(fill, time, { Size = Vector3.new(width, 0.12, length), CFrame = cf }, Enum.EasingStyle.Linear)
	else
		local r = sizeA
		outline = fxPart({ Shape = Enum.PartType.Cylinder, Color = C.Red, Transparency = 0.6, Size = Vector3.new(0.1, r * 2, r * 2), CFrame = CFrame.new(ground) * ROT_UP })
		fill = fxPart({ Shape = Enum.PartType.Cylinder, Color = C.Red, Transparency = 0.35, Size = Vector3.new(0.12, 0.5, 0.5), CFrame = CFrame.new(ground) * ROT_UP })
		UIKit.tween(fill, time, { Size = Vector3.new(0.12, r * 2, r * 2) }, Enum.EasingStyle.Linear)
	end
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < time and outline.Parent do
			outline.Transparency = 0.45 + math.sin((os.clock() - t0) * 18) * 0.2
			task.wait()
		end
		outline:Destroy()
		fill:Destroy()
	end)
end

----------------------------------------------------------------------
-- weapon VFX
----------------------------------------------------------------------
local GLITTER = { C.Pink, C.Yellow, Color3.fromRGB(255, 255, 255), C.Cyan }

-- shotgun: one thin tracer per pellet + a glitter pop at every end point
function FX.pellets(from, ends, color)
	for i, to in ends do
		FX.tracer(from, to, if i % 2 == 0 then Color3.fromRGB(255, 240, 250) else color, 0.1)
		if i % 2 == 1 then
			FX.burst(to, GLITTER[(i % #GLITTER) + 1], 4, 8, { size = 0.35, life = 0.3, light = 1 })
		end
	end
	FX.burst(from, color, 10, 14, { size = 0.45, life = 0.25, light = 1 })
end

-- flamethrower: a short cone of hot-pink flame particles
function FX.flame(from, dir, range, color)
	local att = Instance.new("Attachment")
	att.WorldCFrame = CFrame.lookAt(from, from + dir)
	att.Parent = workspace.Terrain
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/fire_main.dds"
	pe.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 240, 200)),
		ColorSequenceKeypoint.new(0.35, color),
		ColorSequenceKeypoint.new(1, C.Pink),
	})
	pe.LightEmission = 0.9
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(0.5, 2.6), NumberSequenceKeypoint.new(1, 3.4) })
	pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(0.7, 0.4), NumberSequenceKeypoint.new(1, 1) })
	pe.Speed = NumberRange.new(range * 1.9, range * 2.3)
	pe.Lifetime = NumberRange.new(0.32, 0.45)
	pe.SpreadAngle = Vector2.new(16, 16)
	pe.Drag = 2
	pe.RotSpeed = NumberRange.new(-180, 180)
	pe.Rotation = NumberRange.new(0, 360)
	pe.EmissionDirection = Enum.NormalId.Front
	pe.Rate = 0
	pe.Parent = att
	pe:Emit(9)
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = 12
	l.Brightness = 2
	l.Parent = att
	Debris:AddItem(att, 0.8)
	task.delay(0.12, function()
		l.Enabled = false
	end)
end

local function jagged(a, b, color, width, life)
	local dist = (b - a).Magnitude
	local segments = math.clamp(math.floor(dist / 3), 3, 9)
	local dir = (b - a).Unit
	local side = dir:Cross(Vector3.yAxis)
	side = if side.Magnitude > 0.01 then side.Unit else Vector3.xAxis
	local up = side:Cross(dir).Unit
	local prev = a
	for i = 1, segments do
		local p = a:Lerp(b, i / segments)
		if i < segments then
			local j = dist * 0.06
			p += side * (math.random() - 0.5) * 2 * j + up * (math.random() - 0.5) * 2 * j
		end
		local len = (p - prev).Magnitude
		local seg = fxPart({ Color = color, Size = Vector3.new(width, width, len), CFrame = CFrame.lookAt(prev, p) * CFrame.new(0, 0, -len / 2) })
		local core = fxPart({ Color = Color3.new(1, 1, 1), Size = Vector3.new(width * 0.4, width * 0.4, len), CFrame = seg.CFrame })
		UIKit.tween(seg, life, { Transparency = 1 })
		UIKit.tween(core, life, { Transparency = 1 })
		Debris:AddItem(seg, life + 0.05)
		Debris:AddItem(core, life + 0.05)
		prev = p
	end
end

-- chain lightning: a jagged bolt from the wand to each target in turn, flickering twice
function FX.lightning(from, points, color)
	task.spawn(function()
		for flicker = 1, 2 do
			local prev = from
			for _, p in points do
				jagged(prev, p, color, if flicker == 1 then 0.32 else 0.2, 0.12)
				prev = p
			end
			task.wait(0.06)
		end
	end)
	for i, p in points do
		FX.sphere(p, 2.2, color, 0.22)
		FX.burst(p, color, 8, 16, { size = 0.4, life = 0.25, light = 1 })
		if i > 1 then
			Sound.at("Zap", p, 0.25, Sound.vary(1.3 + i * 0.08, 0.05), 120, 0.05)
		end
	end
	local l = fxPart({ Transparency = 1, Size = Vector3.one, Position = from })
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 18
	light.Brightness = 4
	light.Parent = l
	Debris:AddItem(l, 0.15)
end

-- designer boomerang: a spinning purse flies out, then homes back to the thrower's hand
local function purseModel(color)
	local m = Instance.new("Model")
	local bag = fxPart({ Material = Enum.Material.SmoothPlastic, Color = color, Size = Vector3.new(1.5, 1.05, 0.55), CFrame = CFrame.new() })
	bag.Parent = m
	local flap = fxPart({ Material = Enum.Material.SmoothPlastic, Color = Color3.fromRGB(220, 50, 140), Size = Vector3.new(1.52, 0.42, 0.57), CFrame = CFrame.new(0, 0.33, 0) })
	flap.Parent = m
	local clasp = fxPart({ Color = C.Yellow, Size = Vector3.new(0.3, 0.22, 0.6), CFrame = CFrame.new(0, 0.2, 0) })
	clasp.Parent = m
	for _, side in { -1, 1 } do
		local strap = fxPart({ Material = Enum.Material.Metal, Color = C.Gold, Size = Vector3.new(0.12, 0.62, 0.12), CFrame = CFrame.new(side * 0.5, 0.75, 0) * CFrame.Angles(0, 0, side * math.rad(35)) })
		strap.Parent = m
	end
	m.PrimaryPart = bag
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(-0.7, 0, 0)
	a0.Parent = bag
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0.7, 0, 0)
	a1.Parent = bag
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(color, C.Yellow)
	trail.Transparency = NumberSequence.new(0.3, 1)
	trail.Lifetime = 0.25
	trail.LightEmission = 1
	trail.Parent = bag
	m.Parent = folder
	return m
end

function FX.boomerang(from, to, flight, color, character, onCaught)
	local m = purseModel(color)
	task.spawn(function()
		local t0 = os.clock()
		local lastSparkle = 0
		while true do
			local t = os.clock() - t0
			local a = math.clamp(t / flight, 0, 1)
			local pos
			if a < 0.5 then
				local k = a / 0.5
				pos = from:Lerp(to, 1 - (1 - k) ^ 2)
			else
				local k = (a - 0.5) / 0.5
				local hand = character and character:FindFirstChild("RightHand") or character and character:FindFirstChild("Right Arm")
				local back = if hand then hand.Position else from
				pos = to:Lerp(back, k * k)
			end
			m:PivotTo(CFrame.new(pos) * CFrame.Angles(0, t * 24, 0) * CFrame.Angles(0, 0, math.rad(80)))
			if t - lastSparkle > 0.08 then
				lastSparkle = t
				FX.burst(pos, GLITTER[math.random(#GLITTER)], 2, 4, { size = 0.3, life = 0.3, light = 1 })
			end
			if a >= 1 then
				break
			end
			RunService.RenderStepped:Wait()
		end
		m:Destroy()
		if onCaught then
			onCaught()
		end
	end)
end

-- katana: a bright crescent arc in front of the swing + a little afterimage ring
function FX.slash(cf, color, radius, flip)
	radius = radius or 7
	local pieces = 11
	local sweep = math.rad(150)
	local dirSign = if flip then -1 else 1
	for i = 0, pieces - 1 do
		local a = -sweep / 2 + sweep * (i / (pieces - 1))
		local thick = 0.35 + math.sin((i / (pieces - 1)) * math.pi) * 0.55
		local arcCf = cf * CFrame.Angles(0, 0, dirSign * math.rad(35)) * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -radius)
		local p = fxPart({ Color = if i % 3 == 0 then Color3.new(1, 1, 1) else color, Size = Vector3.new(radius * sweep / pieces * 1.15, thick * 0.35, thick), CFrame = arcCf })
		UIKit.tween(p, 0.22, { Transparency = 1, Size = Vector3.new(p.Size.X, 0.05, thick * 1.6) })
		Debris:AddItem(p, 0.25)
	end
	FX.burst((cf * CFrame.new(0, 0, -radius * 0.7)).Position, color, 10, 18, { size = 0.4, life = 0.25, light = 1 })
end

-- hammer: ground ring, dust and flying rocks
function FX.slam(pos, radius, color)
	FX.ring(pos + Vector3.new(0, 0.2, 0), radius, color, 0.4, 0.6)
	FX.ring(pos + Vector3.new(0, 0.2, 0), radius * 0.6, Color3.new(1, 1, 1), 0.25, 0.3)
	FX.burst(pos + Vector3.new(0, 0.5, 0), Color3.fromRGB(190, 170, 150), 14, 10, { size = 1.6, life = 0.6, light = 0, gravity = Vector3.new(0, -4, 0) })
	FX.chunks(pos + Vector3.new(0, 0.6, 0), Color3.fromRGB(120, 110, 100), 5, 0.6)
	FX.shakeAt(pos, 0.9, 0.3, 80)
	Sound.at("Slam", pos, 0.55, Sound.vary(1, 0.06), 160)
end

-- equip flourish: sparkles at the hand
function FX.sparkleAt(pos, color)
	FX.burst(pos, color, 10, 8, { size = 0.45, life = 0.35, light = 1, texture = "rbxasset://textures/particles/sparkles_main.dds" })
end

----------------------------------------------------------------------
-- kill effects (cosmetics from crates: play where the owner's kills pop)
----------------------------------------------------------------------
local lastKillFx = 0
function FX.killEffect(pos, effectId)
	local def = Config.Cosmetics[effectId]
	if not def or def.Kind ~= "Effect" then
		return
	end
	local t = os.clock()
	if t - lastKillFx < 0.04 or camDistance(pos) > 220 then
		return
	end
	lastKillFx = t
	local A, B = def.A, def.B
	if effectId == "EffectConfetti" then
		for _, c in { C.Pink, C.Cyan, C.Yellow, C.Green } do
			FX.burst(pos, c, 6, 16, { size = 0.4, life = 0.7, gravity = Vector3.new(0, -30, 0), drag = 1.5, light = 0.3 })
		end
	elseif effectId == "EffectBubbles" then
		FX.burst(pos, A, 10, 6, { size = 1, life = 1, gravity = Vector3.new(0, 8, 0), drag = 2, light = 0.4 })
	elseif effectId == "EffectHearts" then
		FX.burst(pos, A, 12, 9, { size = 0.8, life = 0.8, gravity = Vector3.new(0, 10, 0), texture = "rbxasset://textures/particles/sparkles_main.dds" })
		floatingText(pos, "<3", A, { size = Vector2.new(70, 40) })
	elseif effectId == "EffectCoins" then
		FX.chunks(pos, A, 5, 0.45)
		FX.burst(pos, A, 10, 12, { size = 0.5, life = 0.5 })
	elseif effectId == "EffectGhost" then
		local ghost = fxPart({ Shape = Enum.PartType.Ball, Material = Enum.Material.ForceField, Color = B, Size = Vector3.new(2.4, 3, 2.4), Position = pos, Transparency = 0.1 })
		UIKit.tween(ghost, 1, { Position = pos + Vector3.new(0, 7, 0), Transparency = 1, Size = Vector3.new(3, 4, 3) })
		Debris:AddItem(ghost, 1.05)
		FX.burst(pos, B, 10, 6, { size = 0.6, life = 0.6 })
	elseif effectId == "EffectLightning" then
		FX.lightning(pos + Vector3.new(math.random(-4, 4), 45, math.random(-4, 4)), { pos }, A)
		FX.ring(pos - Vector3.new(0, 1.5, 0), 6, B, 0.3, 0.4)
	elseif effectId == "EffectBlackHole" then
		local hole = fxPart({ Shape = Enum.PartType.Ball, Material = Enum.Material.SmoothPlastic, Color = A, Size = Vector3.new(5, 5, 5), Position = pos })
		UIKit.tween(hole, 0.45, { Size = Vector3.new(0.2, 0.2, 0.2) }, Enum.EasingStyle.Back, Enum.EasingDirection.In)
		Debris:AddItem(hole, 0.5)
		FX.ring(pos, 7, B, 0.45, 0.5)
		FX.burst(pos, B, 16, 4, { size = 0.6, life = 0.5, drag = 6 })
	end
end

local function speak(head, text)
	if not head or not head:IsA("BasePart") then
		return
	end
	local ok = pcall(function()
		TextChatService:DisplayBubble(head, text)
	end)
	if not ok then
		pcall(function()
			game:GetService("Chat"):Chat(head, text)
		end)
	end
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function FX.init()
	folder = Instance.new("Folder")
	folder.Name = "ClientFX"
	folder.Parent = workspace

	-- the Baddie's speech bubbles: on-brand, short-lived, and never stacked up into the HUD
	local bubbles = TextChatService:FindFirstChildOfClass("BubbleChatConfiguration")
	if bubbles then
		for prop, value in
			{
				MaxBubbles = 2,
				BubbleDuration = 5,
				BackgroundColor3 = Color3.fromRGB(255, 240, 250),
				TextColor3 = Color3.fromRGB(70, 20, 60),
				FontFace = Font.fromEnum(Enum.Font.FredokaOne),
				TextSize = 17,
			} :: { [string]: any }
		do
			pcall(function()
				(bubbles :: any)[prop] = value
			end)
		end
	end

	RunService.RenderStepped:Connect(function()
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum then
			return
		end
		local t = os.clock()
		if t < shakeUntil then
			local p = shakePower * math.clamp((shakeUntil - t) * 2, 0.2, 1)
			hum.CameraOffset = Vector3.new((math.random() - 0.5) * p, (math.random() - 0.5) * p, (math.random() - 0.5) * p)
		elseif hum.CameraOffset ~= Vector3.zero then
			hum.CameraOffset = Vector3.zero
			shakePower = 0
		end
	end)

	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c, d, e)
		if kind == "Hit" then
			FX.damageNumber(a, b, c, d)
			Sound.play(if c then "Bonk" else "Pop", if c then 0.4 else 0.18, Sound.vary(if d then 0.8 else 1.6, 0.08), 0.05)
		elseif kind == "Coin" then
			floatingText(a, `+{b}`, C.Yellow, { size = Vector2.new(90, 36) })
		elseif kind == "Boom" then
			FX.explosion(a, b, c)
			FX.shakeAt(a, 0.8, 0.3, 90)
		elseif kind == "Shockwave" then
			FX.ring(a - Vector3.new(0, 2.5, 0), b, c, 0.4)
			FX.sphere(a, b * 0.6, c, 0.25)
			FX.shake(0.4, 0.2)
			Sound.at("Whoosh", a, 0.6, 0.8, 150)
			Sound.at("ExplosionAlt", a, 0.35, 1.6, 150)
		elseif kind == "Stomp" then
			FX.ring(a - Vector3.new(0, 3, 0), b, C.Red, 0.5, 0.8)
			FX.burst(a - Vector3.new(0, 3, 0), Color3.fromRGB(150, 120, 90), 30, 25, { size = 2, life = 0.5, light = 0 })
			FX.shakeAt(a, 1.6, 0.5, 150)
			Sound.at("ExplosionAlt", a, 0.9, 0.45, 300)
		elseif kind == "Nuke" then
			FX.flash(Color3.new(1, 1, 1), 0, 1.2)
			FX.explosion(a + Vector3.new(0, 6, 0), 20, C.Yellow, true)
			FX.ring(a + Vector3.new(0, 0.5, 0), 100, C.Yellow, 0.9, 1)
			FX.shake(2.2, 1)
			Sound.play("Explosion", 0.9, 0.5)
			Sound.play("ExplosionAlt", 0.7, 0.7)
			Sound.duck(0.7, 1.5)
		elseif kind == "Heal" then
			FX.burst(a, C.Green, 30, 10)
			FX.burst(a, C.Pink, 20, 8)
			FX.ring(a - Vector3.new(0, 4, 0), 14, C.Green, 0.6)
			Sound.at("Sparkle", a, 0.6, 1, 200)
		elseif kind == "HealPulse" then
			FX.ring(a - Vector3.new(0, 2.5, 0), b, C.Green, 0.6, 0.3)
			FX.burst(a + Vector3.new(0, 2, 0), C.Green, 10, 6)
			Sound.at("Sparkle", a, 0.3, 1.4, 120)
		elseif kind == "Poof" then
			FX.burst(a, b or C.White, if c then 80 else 16, if c then 30 else 13)
			if typeof(d) == "string" then
				FX.killEffect(a, d)
			end
			if c then
				FX.shake(1.2, 0.7)
				FX.explosion(a, 12, b)
				FX.confetti(a + Vector3.new(0, 4, 0))
			end
		elseif kind == "Summon" then
			FX.ring(a - Vector3.new(0, 3, 0), 16, b or C.Purple, 0.5)
			FX.burst(a, b or C.Purple, 24, 14)
		elseif kind == "Roar" then
			Sound.at(if b == "Dino" then "BossRoar" else "BossGrowl", a, 0.9, Sound.vary(0.9, 0.05), 400)
			FX.shakeAt(a, 0.7, 0.6, 160)
		elseif kind == "Rally" then
			FX.ring(a - Vector3.new(0, 3, 0), 40, C.Purple, 0.8, 0.6)
			FX.ring(a - Vector3.new(0, 3, 0), 30, C.Pink, 0.6, 0.6)
			Sound.at("Quirky", a, 0.8, 0.8, 300)
		elseif kind == "Lob" then
			FX.lob(a, b, c, d)
		elseif kind == "Splat" then
			FX.splat(a, b, c)
		elseif kind == "Telegraph" then
			FX.telegraph(a, b, c, d, e)
		elseif kind == "ArmorBreak" then
			FX.chunks(a, b or C.Orange, 6, 0.6)
			FX.burst(a, b or C.Orange, 14, 12)
			Sound.at("BonkAlt", a, 0.6, 0.8, 140)
		elseif kind == "Dash" then
			FX.burst(a - Vector3.new(0, 2, 0), Color3.fromRGB(200, 190, 170), 14, 10, { size = 1.4, light = 0, life = 0.4 })
			Sound.at("Whoosh", a, 0.45, 1.2, 120)
		elseif kind == "Blink" then
			FX.burst(a, C.Purple, 18, 12)
			FX.burst(b, C.Purple, 18, 12)
			FX.tracer(a + Vector3.new(0, 2, 0), b + Vector3.new(0, 2, 0), C.Purple, 0.5)
			Sound.at("Whoosh", b, 0.4, 1.8, 120)
		elseif kind == "BossDown" then
			Sound.play("Achievement", 0.6)
			Sound.duck(0.5, 2)
		elseif kind == "Quote" then
			speak(a, b)
		elseif kind == "Shake" then
			FX.shake(a, b)
		elseif kind == "Knock" then
			local char = player.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			if root and typeof(a) == "Vector3" then
				root.AssemblyLinearVelocity = a
			end
			FX.flash(C.Red, 0.55, 0.4)
			FX.shake(0.8, 0.3)
			Sound.play("Bonk", 0.5, 0.8)
		elseif kind == "Hurt" then
			FX.flash(C.Red, 0.72, 0.3)
			Sound.play("Bite", 0.25, Sound.vary(0.9, 0.08), 0.25)
		elseif kind == "Thorns" then
			FX.flash(C.Green, 0.75, 0.25)
			Sound.play("BonkAlt", 0.35, 1.4)
		elseif kind == "Confetti" then
			FX.confetti()
		end
	end)
end

return FX
