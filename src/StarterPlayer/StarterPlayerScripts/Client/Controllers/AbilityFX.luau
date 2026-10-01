-- AbilityFX: what every client sees + hears when someone in the squad uses an ability.
-- The server resolves the ability, then sends "Ability" (caster, id, payload) to the squad; we
-- play the caster's body animation (WeaponAnims) and the VFX / sounds here. A few abilities send
-- follow-up events while they run: Meteor, Strike, TurretShot, ShieldHit, DecoyHit, PropPoof.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)
local WeaponAnims = require(script.Parent.WeaponAnims)

local AbilityFX = {}

local player = Players.LocalPlayer
local C = Config.Colors
local V = Vector3.new
local rgb = Color3.fromRGB
local ICE = rgb(170, 230, 255)
local GLITTER = { C.Pink, C.Yellow, C.Cyan, C.Purple, Color3.new(1, 1, 1) }

local folder

-- which body animation the caster plays
local ANIM = {
	Heal = "cast",
	Shockwave = "slam",
	Nuke = "point",
	Dash = "dashpose",
	GlitterBomb = "throw",
	Freeze = "slam",
	Shield = "cast",
	Hype = "hype",
	Turret = "throw",
	Meteor = "point",
	Storm = "cast",
	Decoy = "throw",
}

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

local function rootOf(char)
	return char and char:FindFirstChild("HumanoidRootPart")
end

local function emitter(parent, props)
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = props.texture or "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = props.color or ColorSequence.new(C.Pink)
	pe.LightEmission = props.light or 1
	pe.Size = props.size or NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 0) })
	pe.Lifetime = props.life or NumberRange.new(0.5, 1)
	pe.Speed = props.speed or NumberRange.new(2, 5)
	pe.SpreadAngle = props.spread or Vector2.new(180, 180)
	pe.Acceleration = props.accel or Vector3.zero
	pe.Rate = props.rate or 20
	pe.Parent = parent
	return pe
end

----------------------------------------------------------------------
-- building blocks
----------------------------------------------------------------------
-- a ring of ice spikes bursting out of the ground
local function iceSpikes(pos, radius, count)
	for i = 1, count do
		local a = i / count * math.pi * 2 + math.random() * 0.3
		local r = radius * (0.35 + math.random() * 0.6)
		local base = pos + V(math.cos(a) * r, 0, math.sin(a) * r)
		local h = 2.5 + math.random() * 3
		local spike = fxPart({
			Material = Enum.Material.Ice,
			Color = ICE,
			Transparency = 0.15,
			Size = V(1.2, 0.2, 1.2),
			CFrame = CFrame.new(base) * CFrame.Angles(math.random() * 0.5 - 0.25, a, math.random() * 0.5 - 0.25),
		})
		UIKit.tween(spike, 0.15, { Size = V(1.2, h, 1.2), CFrame = spike.CFrame * CFrame.new(0, h / 2, 0) }, Enum.EasingStyle.Back)
		task.delay(1.6 + math.random() * 0.6, function()
			UIKit.tween(spike, 0.4, { Transparency = 1, Size = V(0.4, h * 0.6, 0.4) })
		end)
		Debris:AddItem(spike, 2.8)
	end
end

local function heartsTo(from, to, count)
	for i = 1, count do
		task.delay(i * 0.05, function()
			local p = fxPart({ Shape = Enum.PartType.Ball, Color = if i % 2 == 0 then C.Pink else C.Green, Size = V(0.8, 0.8, 0.8), Position = from })
			local mid = (from + to) / 2 + V(math.random(-4, 4), 6 + math.random() * 3, math.random(-4, 4))
			task.spawn(function()
				local t0 = os.clock()
				while true do
					local a = math.clamp((os.clock() - t0) / 0.45, 0, 1)
					local q1 = from:Lerp(mid, a)
					local q2 = mid:Lerp(to, a)
					p.Position = q1:Lerp(q2, a)
					if a >= 1 then
						break
					end
					RunService.RenderStepped:Wait()
				end
				FX.burst(to, C.Pink, 4, 6, { size = 0.5, life = 0.4 })
				p:Destroy()
			end)
		end)
	end
end

-- a shockwave of crystal shards rolling outward (Shockwave / Freeze)
local function groundWave(pos, radius, color, thick)
	FX.ring(pos, radius, color, 0.45, thick or 0.8)
	FX.ring(pos, radius * 0.7, Color3.new(1, 1, 1), 0.3, 0.4)
	FX.burst(pos + V(0, 0.6, 0), rgb(200, 190, 175), 18, 16, { size = 1.6, life = 0.5, light = 0, gravity = V(0, -6, 0) })
	FX.chunks(pos + V(0, 0.6, 0), rgb(130, 120, 110), 6, 0.6)
end

----------------------------------------------------------------------
-- shield bubble around the Baddie
----------------------------------------------------------------------
local bubble, bubbleUntil = nil, 0

local function shieldBubble(pos, duration)
	bubbleUntil = math.max(bubbleUntil, os.clock() + duration)
	if bubble and bubble.Parent then
		return
	end
	bubble = fxPart({
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.ForceField,
		Color = C.Cyan,
		Transparency = 0,
		Size = V(1, 1, 1),
		Position = pos + V(0, 3, 0),
	})
	local inner = fxPart({ Shape = Enum.PartType.Ball, Material = Enum.Material.Glass, Color = C.Cyan, Transparency = 0.85, Size = V(1, 1, 1), Position = pos + V(0, 3, 0) })
	local light = Instance.new("PointLight")
	light.Color = C.Cyan
	light.Range = 22
	light.Brightness = 1.5
	light.Parent = bubble
	UIKit.tween(bubble, 0.35, { Size = V(19, 19, 19) }, Enum.EasingStyle.Back)
	UIKit.tween(inner, 0.35, { Size = V(18.5, 18.5, 18.5) }, Enum.EasingStyle.Back)
	local b = bubble
	task.spawn(function()
		while b.Parent and os.clock() < bubbleUntil do
			local s = 19 + math.sin(os.clock() * 6) * 0.4
			b.Size = V(s, s, s)
			task.wait()
		end
		if b.Parent then
			FX.burst(b.Position, C.Cyan, 30, 20, { size = 0.8, life = 0.5 })
			Sound.at("Pop", b.Position, 0.6, 0.7, 200)
			UIKit.tween(b, 0.25, { Size = V(24, 24, 24), Transparency = 1 })
			UIKit.tween(inner, 0.25, { Size = V(23, 23, 23), Transparency = 1 })
			Debris:AddItem(b, 0.3)
			Debris:AddItem(inner, 0.3)
		end
		if bubble == b then
			bubble = nil
		end
	end)
end

----------------------------------------------------------------------
-- hype aura (on any player who popped MAIN CHARACTER)
----------------------------------------------------------------------
local function hypeAura(char, duration)
	local root = rootOf(char)
	if not root then
		return
	end
	local att = Instance.new("Attachment")
	att.Name = "HypeAura"
	att.Parent = root
	local a = emitter(att, {
		color = ColorSequence.new(C.Pink, C.Yellow),
		rate = 30,
		speed = NumberRange.new(2, 4),
		life = NumberRange.new(0.5, 0.9),
		accel = V(0, 6, 0),
	})
	local ring = emitter(att, {
		texture = "rbxasset://textures/particles/fire_main.dds",
		color = ColorSequence.new(C.Pink, C.Purple),
		rate = 22,
		size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.4), NumberSequenceKeypoint.new(1, 0) }),
		speed = NumberRange.new(0.5, 1.5),
		life = NumberRange.new(0.4, 0.7),
		accel = V(0, 8, 0),
		light = 0.8,
	})
	local light = Instance.new("PointLight")
	light.Color = C.Pink
	light.Range = 12
	light.Brightness = 2
	light.Parent = att
	task.delay(duration, function()
		a.Enabled = false
		ring.Enabled = false
		light.Enabled = false
		Debris:AddItem(att, 1.2)
	end)
end

----------------------------------------------------------------------
-- per-ability visuals
----------------------------------------------------------------------
local VISUALS = {}

VISUALS.Heal = function(char, p)
	local root = rootOf(char)
	if root and p.to then
		heartsTo(root.Position + V(0, 2, 0), p.to, 8)
	end
	Sound.at("Shimmer", if root then root.Position else p.to, 0.5, 1.1, 180)
end

VISUALS.Shockwave = function(char, p)
	task.delay(0.22, function()
		local pos = p.pos - V(0, 2.6, 0)
		groundWave(pos, p.radius, C.Cyan, 0.9)
		FX.sphere(p.pos, p.radius * 0.55, C.Cyan, 0.25)
		FX.shakeAt(p.pos, 0.9, 0.35, 90)
		Sound.at("Slam", p.pos, 0.7, 0.85, 180)
		Sound.at("ExplosionAlt", p.pos, 0.35, 1.5, 150)
	end)
end

VISUALS.Nuke = function(char)
	local root = rootOf(char)
	if root then
		FX.burst(root.Position + V(0, 4, 0), C.Yellow, 20, 18, { size = 0.6, life = 0.4 })
		Sound.at("Charge", root.Position, 0.5, 1.2, 200)
	end
end

VISUALS.Dash = function(char, p)
	local from, to = p.from, p.to
	if not from or not to then
		return
	end
	-- afterimage streak along the path
	local len = (to - from).Magnitude
	local streak = fxPart({ Color = C.Cyan, Size = V(3.5, 0.3, len), CFrame = CFrame.lookAt(from, to) * CFrame.new(0, -1.5, -len / 2), Transparency = 0.2 })
	UIKit.tween(streak, 0.4, { Transparency = 1, Size = V(0.4, 0.1, len) })
	Debris:AddItem(streak, 0.45)
	for i = 1, 6 do
		FX.burst(from:Lerp(to, i / 6), if i % 2 == 0 then C.Cyan else C.Pink, 5, 10, { size = 0.5, life = 0.3 })
	end
	FX.slash(CFrame.lookAt(to + V(0, 1, 0), to + V(0, 1, 0) + (to - from).Unit), C.Cyan, 7)
	Sound.at("Dash", from, 0.5, 1.15, 160)
	Sound.at("Slash", to, 0.5, 1.1, 160)
end

VISUALS.GlitterBomb = function(char, p)
	if not (p.from and p.to) then
		return
	end
	Sound.at("Whoosh", p.from, 0.4, 1.3, 140)
	FX.lob(p.from, p.to, p.flight or 0.6, C.Pink)
	task.delay(p.flight or 0.6, function()
		local pos = p.to + V(0, 1, 0)
		FX.sphere(pos, p.radius or 12, C.Pink, 0.3)
		FX.ring(p.to + V(0, 0.2, 0), p.radius or 12, C.Purple, 0.4, 0.6)
		for _, c in GLITTER do
			FX.burst(pos, c, 14, 22, { size = 0.6, life = 0.7, gravity = V(0, -20, 0), drag = 1.5, texture = "rbxasset://textures/particles/sparkles_main.dds" })
		end
		FX.shakeAt(pos, 0.7, 0.3, 90)
		Sound.at("ExplosionAlt", pos, 0.5, 1.4, 200)
		Sound.at("Sparkle", pos, 0.6, 1, 200)
	end)
end

VISUALS.Freeze = function(char, p)
	task.delay(0.22, function()
		local pos = p.pos - V(0, 2.6, 0)
		FX.ring(pos, p.radius, ICE, 0.5, 0.8)
		FX.ring(pos, p.radius * 0.6, Color3.new(1, 1, 1), 0.35, 0.5)
		FX.burst(p.pos, Color3.new(1, 1, 1), 30, 20, { size = 0.6, life = 0.8, gravity = V(0, -6, 0) })
		FX.burst(p.pos, ICE, 20, 26, { size = 0.9, life = 0.6 })
		iceSpikes(pos, p.radius, 14)
		Sound.at("Freeze", p.pos, 0.7, 1, 200)
		if char == player.Character then
			FX.flash(ICE, 0.75, 0.4)
		end
	end)
end

VISUALS.Shield = function(char, p)
	shieldBubble(p.pos, p.duration or 5)
	Sound.at("Shimmer", p.pos, 0.6, 0.85, 220)
	Sound.at("MagicWhoosh", p.pos, 0.4, 1, 200)
end

VISUALS.Hype = function(char, p)
	hypeAura(char, p.duration or 7)
	local root = rootOf(char)
	if root then
		FX.burst(root.Position, C.Pink, 30, 18, { size = 0.7, life = 0.6 })
		FX.ring(root.Position - V(0, 2.8, 0), 10, C.Pink, 0.4, 0.5)
		Sound.at("PowerUp", root.Position, 0.6, 1, 200)
	end
	if char == player.Character then
		FX.flash(C.Pink, 0.65, 0.5)
		Sound.play("LipPop", 0.5)
		UIKit.toast("MAIN CHARACTER ENERGY! +damage +fire rate", "Pink", "star")
	end
end

VISUALS.Turret = function(char, p)
	if p.pos then
		FX.ring(p.pos + V(0, 0.3, 0), 6, C.Purple, 0.4, 0.4)
		FX.burst(p.pos + V(0, 2, 0), C.Purple, 20, 12, { size = 0.6 })
		Sound.at("MagicWhoosh", p.pos, 0.5, 1.2, 160)
		Sound.at("Quirky", p.pos, 0.4, 1.3, 160)
	end
end

VISUALS.Meteor = function(char, p)
	local root = rootOf(char)
	if root then
		Sound.at("Charge", root.Position, 0.5, 0.9, 200)
		FX.burst(root.Position + V(0, 5, 0), C.Orange, 16, 14, { size = 0.6, life = 0.5 })
	end
	if p.pos then
		FX.telegraph(p.pos, nil, p.area or 16, nil, 0.8)
	end
end

VISUALS.Storm = function(char)
	local root = rootOf(char)
	if root then
		FX.burst(root.Position + V(0, 4, 0), C.Yellow, 24, 16, { size = 0.6, life = 0.4 })
		Sound.at("Zap", root.Position, 0.5, 0.8, 200)
	end
	if char == player.Character then
		FX.flash(rgb(40, 30, 80), 0.6, 0.4)
	end
end

VISUALS.Decoy = function(char, p)
	if p.pos then
		FX.confetti(p.pos + V(0, 3, 0))
		FX.floatingText(p.pos + V(0, 8, 0), "CARDBOARD BADDIE!", C.Pink, { size = Vector2.new(220, 50) })
		Sound.at("Quirky", p.pos, 0.6, 1, 200)
	end
end

----------------------------------------------------------------------
-- follow-up events
----------------------------------------------------------------------
local function meteor(spot, fall, radius)
	local startPos = spot + V(18, 70, 10)
	local rock = fxPart({ Shape = Enum.PartType.Ball, Color = C.Orange, Size = V(3.2, 3.2, 3.2), Position = startPos })
	local core = fxPart({ Shape = Enum.PartType.Ball, Color = C.Yellow, Size = V(2, 2, 2), Position = startPos })
	local fire = emitter(rock, {
		texture = "rbxasset://textures/particles/fire_main.dds",
		color = ColorSequence.new(rgb(255, 230, 120), C.Orange),
		rate = 80,
		size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 3), NumberSequenceKeypoint.new(1, 0.4) }),
		speed = NumberRange.new(1, 3),
		life = NumberRange.new(0.25, 0.4),
		light = 1,
	})
	fire.LightInfluence = 0
	FX.telegraph(spot, nil, radius, nil, fall)
	task.spawn(function()
		local t0 = os.clock()
		while true do
			local a = math.clamp((os.clock() - t0) / fall, 0, 1)
			local pos = startPos:Lerp(spot, a * a)
			rock.Position = pos
			core.Position = pos
			if a >= 1 then
				break
			end
			RunService.RenderStepped:Wait()
		end
		rock:Destroy()
		core:Destroy()
		FX.explosion(spot + V(0, 1, 0), radius, C.Orange, true)
		FX.ring(spot + V(0, 0.2, 0), radius * 1.4, C.Yellow, 0.35, 0.5)
		FX.shakeAt(spot, 0.8, 0.25, 110)
		Sound.at("BigImpact", spot, 0.35, Sound.vary(1.1, 0.1), 260, 0.08)
	end)
end

local function strike(pos)
	local top = pos + V(math.random(-6, 6), 75, math.random(-6, 6))
	FX.lightning(top, { pos + V(0, 0.5, 0) }, C.Yellow)
	FX.ring(pos + V(0, 0.2, 0), 7, C.Yellow, 0.3, 0.5)
	FX.burst(pos + V(0, 1, 0), rgb(255, 255, 200), 14, 18, { size = 0.6, life = 0.35 })
	FX.shakeAt(pos, 0.6, 0.2, 120)
	Sound.at("Thunder", pos, 0.5, Sound.vary(1, 0.1), 300, 0.08)
end

local turretHue = 0
local function turretShot(from, to)
	turretHue = (turretHue + 0.13) % 1
	local color = Color3.fromHSV(turretHue, 0.6, 1)
	FX.tracer(from, to, color, 0.16)
	FX.muzzleFlash(from, color)
	Sound.at("Shoot", from, 0.14, 1.7, 120, 0.06)
end

----------------------------------------------------------------------
function AbilityFX.init()
	folder = Instance.new("Folder")
	folder.Name = "AbilityFX"
	folder.Parent = workspace

	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c)
		if kind == "Ability" then
			local caster, id, payload = a, b, c
			if typeof(caster) ~= "Instance" or not caster:IsA("Player") or typeof(id) ~= "string" then
				return
			end
			local char = (caster :: Player).Character
			if char and ANIM[id] then
				WeaponAnims.play(char, ANIM[id])
			end
			local visual = VISUALS[id]
			if visual then
				local ok, err = pcall(visual, char, if typeof(payload) == "table" then payload else {})
				if not ok then
					warn("[AbilityFX] " .. tostring(err))
				end
			end
		elseif kind == "Meteor" then
			meteor(a, b or 0.55, c or 7)
		elseif kind == "Strike" then
			strike(a)
		elseif kind == "TurretShot" then
			turretShot(a, b)
		elseif kind == "ShieldHit" then
			FX.ring(a - V(0, 3.5, 0), 9.5, C.Cyan, 0.3, 0.4)
			Sound.at("Pop", a, 0.25, 1.6, 120, 0.2)
		elseif kind == "DecoyHit" then
			FX.burst(a, rgb(200, 160, 110), 6, 10, { size = 0.5, light = 0, life = 0.4, gravity = V(0, -20, 0) })
			Sound.at("BonkAlt", a, 0.25, 1.4, 100, 0.2)
		elseif kind == "PropPoof" then
			FX.burst(a, b or C.Purple, 26, 16, { size = 0.7 })
			Sound.at("Pop", a, 0.5, 0.8, 160)
		end
	end)
end

return AbilityFX
