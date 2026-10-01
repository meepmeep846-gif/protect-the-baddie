-- Animator: procedural animation for every rig in the game (all enemies + bosses, the arena
-- Baddie and the lobby Baddie). Writes Motor6D.Transform every frame on the client only, so it
-- costs the server nothing. It reacts to attributes the server sets:
--   enemies: SpawnT, Atk (+1 per attack), Hurt (+1 per hit), Dead, Charging, Windup
--   Baddie : Mood (Idle | Dance | Hype | Boss | Downed), HitT (+1 per hit)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local BaddieModel = require(Shared.BaddieModel)
local Lib = script.Parent.Parent.Lib
local Sound = require(Lib.Sound)
local State = require(Lib.State)
local UIKit = require(Lib.UIKit)

local Animator = {}

local A = CFrame.Angles
local sin, cos, abs, clamp, exp, pi = math.sin, math.cos, math.abs, math.clamp, math.exp, math.pi
local CULL_DISTANCE = 320

local enemies = {} -- [model] = state
local baddies = {} -- [model] = state

local function now()
	return os.clock()
end

local function smoothstep(x)
	x = clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- attack curve: short wind-up (negative), fast strike (1), eased recovery
local function atkCurve(x)
	if x < 0 or x > 0.62 then
		return 0
	elseif x < 0.16 then
		return -0.35 * (x / 0.16)
	elseif x < 0.28 then
		return -0.35 + 1.35 * ((x - 0.16) / 0.12)
	end
	return 1 - smoothstep((x - 0.28) / 0.34)
end

local function hurtCurve(x)
	if x < 0 or x > 0.32 then
		return 0
	elseif x < 0.05 then
		return x / 0.05
	end
	return (1 - (x - 0.05) / 0.27) ^ 2
end

local function collectMotors(model, root)
	local motors = {}
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			motors[d.Name] = {
				motor = d,
				rootLevel = d.Part0 == root,
				c0 = d.C0,
				c0inv = d.C0:Inverse(),
			}
		end
	end
	return motors
end

-- apply a pose table; `global` (a CFrame in root space) moves the whole rig
local function applyPose(st, pose, global)
	for name, m in st.motors do
		local tf = pose[name] or CFrame.identity
		if global and m.rootLevel then
			tf = m.c0inv * global * m.c0 * tf
		end
		m.motor.Transform = tf
	end
end

local function fade(model, from, to, duration)
	local parts = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			table.insert(parts, d)
		end
	end
	local t0 = now()
	task.spawn(function()
		while model.Parent do
			local a = clamp((now() - t0) / duration, 0, 1)
			for _, p in parts do
				p.LocalTransparencyModifier = from + (to - from) * a
			end
			if a >= 1 then
				break
			end
			task.wait()
		end
	end)
end

----------------------------------------------------------------------
-- voices
----------------------------------------------------------------------
local lastVoice = 0
local function voice(st, kind)
	local t = now()
	if kind ~= "boss" and t - lastVoice < 0.5 then
		return
	end
	lastVoice = t
	local pos = st.root.Position
	local fam = st.family
	local pitch = st.voicePitch
	if kind == "boss" then
		Sound.at(if fam == "Dino" then "BossRoar" else "BossGrowl", pos, 0.9, pitch, 400)
	elseif fam == "Zombie" then
		Sound.at("Zombie" .. math.random(1, 3), pos, 0.4, pitch * Sound.vary(1, 0.08), 150)
	elseif fam == "Dino" then
		Sound.at("DinoRoar", pos, 0.35, pitch * Sound.vary(1.3, 0.1), 150)
	else
		Sound.at(if math.random() < 0.5 then "Quirky" else "Sass", pos, 0.3, pitch * Sound.vary(1.15, 0.12), 130)
	end
end

----------------------------------------------------------------------
-- hurt flash
----------------------------------------------------------------------
local activeFlashes = 0
local function flash(st)
	if activeFlashes > 20 then
		return
	end
	local h = st.flash
	if not h then
		h = Instance.new("Highlight")
		h.FillColor = Color3.new(1, 1, 1)
		h.OutlineTransparency = 1
		h.FillTransparency = 1
		h.DepthMode = Enum.HighlightDepthMode.Occluded
		h.Enabled = false
		h.Adornee = st.model
		h.Parent = st.model
		st.flash = h
	end
	if h.Enabled then
		h.FillTransparency = 0.3
		return
	end
	activeFlashes += 1
	h.Enabled = true
	h.FillTransparency = 0.3
	task.spawn(function()
		local t0 = now()
		while now() - t0 < 0.14 and h.Parent do
			h.FillTransparency = 0.3 + 0.7 * ((now() - t0) / 0.14)
			task.wait()
		end
		if h.Parent then
			h.Enabled = false
		end
		activeFlashes -= 1
	end)
end

----------------------------------------------------------------------
-- ENEMIES
----------------------------------------------------------------------
local STRIDE = { Zombie = 0.55, Runner = 0.75, Biped = 0.7, Dino = 0.6, Quad = 0.5, Crawler = 0.8, Flyer = 0.4, Plane = 0.2, Waddle = 0.9 }

local function poseEnemy(st, t, dt)
	local root = st.root
	local vel = root.AssemblyLinearVelocity
	local speed = if st.forceSpeed then st.forceSpeed elseif root.Anchored then 0 else Vector3.new(vel.X, 0, vel.Z).Magnitude
	st.speed += (speed - st.speed) * (1 - exp(-dt * 8))
	local sp = st.speed / (st.scale ^ 0.5)
	local move = clamp(sp / 9, 0, 1.3)
	st.phase += dt * (1.2 + st.speed * (STRIDE[st.kind] or 0.6) / st.scale)
	local ph = st.phase
	local seed = st.seed
	local s = st.scale
	local atk = atkCurve(t - st.atkT)
	local hurt = hurtCurve(t - st.hurtT)
	local lean = if st.charging then -0.28 else 0
	local pose = {}
	local kind = st.kind

	if kind == "Zombie" or kind == "Runner" then
		local amp = if kind == "Runner" then 0.95 else 0.6
		pose.LegL = A(sin(ph) * amp * move, 0, 0)
		pose.LegR = A(-sin(ph) * amp * move, 0, 0)
		pose.Body = CFrame.new(0, abs(sin(ph)) * 0.12 * s * move, 0)
			* A(-0.08 * move + lean + sin(t * 1.3 + seed) * 0.03 + hurt * 0.3 - atk * 0.15, sin(ph) * 0.06 * move, sin(ph) * 0.08 * move + sin(t * 0.9 + seed) * 0.05)
		local armIdle = sin(t * 2 + seed) * 0.08
		pose.ArmL = A(armIdle + sin(ph) * 0.12 * move + atk * 0.9 - hurt * 0.4, 0, 0)
		pose.ArmR = A(-armIdle - sin(ph) * 0.12 * move + atk * 0.9 - hurt * 0.4, 0, 0)
		pose.Head = A(sin(t * 1.7 + seed) * 0.1 + hurt * 0.35, sin(t * 0.8 + seed) * 0.3, sin(t * 1.1 + seed) * 0.12)
		pose.Jaw = A(-(0.08 + 0.08 * sin(t * 9 + seed)) - abs(atk) * 0.5, 0, 0)
	elseif kind == "Biped" or kind == "Waddle" then
		local waddle = kind == "Waddle"
		pose.LegL = A(sin(ph) * 0.75 * move, 0, 0)
		pose.LegR = A(-sin(ph) * 0.75 * move, 0, 0)
		local roll = if waddle then sin(ph) * 0.22 * clamp(move + 0.2, 0, 1) else sin(ph) * 0.07 * move
		pose.Body = CFrame.new(0, abs(sin(ph)) * 0.22 * s * move + sin(t * 2.4 + seed) * 0.04 * s, 0)
			* A(-0.08 * move + lean + hurt * 0.3 - atk * 0.2, 0, roll)
		local sw = -sin(ph) * 0.6 * move
		pose.ArmL = A(sw + sin(t * 2 + seed) * 0.08 - hurt * 0.3, 0, -0.08 - abs(atk) * 0.3)
		pose.ArmR = A(-sw - atk * 1.6 - hurt * 0.3, 0, 0.08)
		pose.Head = A(sin(t * 1.5 + seed) * 0.08 + hurt * 0.3, sin(t * 0.7 + seed) * 0.25, 0)
		pose.Jaw = A(-abs(atk) * 0.6 - (if waddle and (t + seed) % 3 < 0.25 then 0.4 else 0), 0, 0)
		pose.Spin = A(0, t * 14, 0)
		pose.Tail = A(0, sin(ph * 0.5) * 0.3, 0)
	elseif kind == "Dino" then
		local amp = 0.7
		pose.LegL = A(sin(ph) * amp * move, 0, 0)
		pose.LegR = A(-sin(ph) * amp * move, 0, 0)
		local roar = if st.windup then 1 else 0
		pose.Body = CFrame.new(0, abs(cos(ph)) * 0.18 * s * move, 0)
			* A(sin(ph * 2) * 0.03 - 0.05 * move + lean + hurt * 0.2 + roar * 0.25 - atk * 0.1, sin(ph) * 0.04 * move, 0)
		pose.Head = A(-sin(ph * 2) * 0.05 - atk * 0.35 + hurt * 0.25 + roar * 0.5, sin(t * 0.6 + seed) * 0.2 * (1 - clamp(move, 0, 1)), 0)
		pose.Jaw = A(-0.05 - abs(atk) * 0.75 - roar * (0.7 + sin(t * 30) * 0.08), 0, 0)
		pose.Tail = A(0.05 * sin(t * 2), sin(ph * 0.5 + t * 1.5) * 0.3, 0)
		pose.TailTip = A(0, sin(ph * 0.5 + t * 1.5 - 0.8) * 0.45, 0)
		pose.ArmL = A(sin(t * 6 + seed) * 0.2 + atk * 0.5, 0, 0)
		pose.ArmR = A(-sin(t * 6 + seed) * 0.2 + atk * 0.5, 0, 0)
	elseif kind == "Quad" then
		local amp = 0.5
		pose.LegFL = A(sin(ph) * amp * move, 0, 0)
		pose.LegBR = A(sin(ph) * amp * move, 0, 0)
		pose.LegFR = A(-sin(ph) * amp * move, 0, 0)
		pose.LegBL = A(-sin(ph) * amp * move, 0, 0)
		pose.Body = CFrame.new(0, abs(sin(ph)) * 0.12 * s * move + sin(t * 2 + seed) * 0.05 * s, 0) * A(hurt * 0.15 + lean * 0.5, 0, sin(ph) * 0.04 * move)
		pose.Head = CFrame.new(0, 0, -atk * 0.9) * A(-atk * 0.35 + sin(t * 1.2 + seed) * 0.05, sin(t * 0.7 + seed) * 0.2, 0)
		pose.Tail = A(0, sin(t * 2 + ph * 0.5) * 0.35, 0)
		pose.TailTip = A(0, sin(t * 2 + ph * 0.5 - 1) * 0.4 + atk * 1.2, 0)
		pose.ArmR = A(-atk * 1.3, 0, 0)
	elseif kind == "Crawler" then
		pose.ArmL = A(sin(ph) * 0.55 * move + atk * 0.8, 0, 0)
		pose.ArmR = A(-sin(ph) * 0.55 * move + atk * 0.8, 0, 0)
		pose.LegL = A(sin(ph) * 0.15 * move, sin(ph) * 0.2, 0)
		pose.LegR = A(-sin(ph) * 0.15 * move, -sin(ph) * 0.2, 0)
		pose.Body = CFrame.new(0, abs(sin(ph)) * 0.1 * s * move, 0) * A(hurt * 0.25, sin(ph) * 0.12 * move, sin(ph) * 0.08 * move)
		pose.Head = A(sin(t * 3 + seed) * 0.12 + atk * 0.3, sin(t * 1.1 + seed) * 0.25, 0)
		pose.Jaw = A(-0.1 - 0.1 * sin(t * 14 + seed) - abs(atk) * 0.5, 0, 0)
	elseif kind == "Flyer" then
		local flap = sin(t * 7 + seed)
		pose.WingL = A(0, 0, -flap * 0.65)
		pose.WingR = A(0, 0, flap * 0.65)
		local dive = clamp(atk, 0, 1)
		pose.Body = CFrame.new(0, flap * 0.35 * s - dive * 3 * s, -dive * 1.5 * s) * A(-dive * 0.5 + hurt * 0.3, 0, sin(t * 0.8 + seed) * 0.12)
		pose.Head = A(sin(t * 1.3 + seed) * 0.1, sin(t * 0.6 + seed) * 0.3, 0)
		pose.Jaw = A(-abs(atk) * 0.6, 0, 0)
		pose.LegL = A(0.3 + sin(t * 3) * 0.1, 0, 0)
		pose.LegR = A(0.3 + sin(t * 3 + 1) * 0.1, 0, 0)
	elseif kind == "Plane" then
		pose.Prop = A(0, 0, t * 26)
		pose.Body = CFrame.new(0, sin(t * 1.7) * 0.4 * s, 0) * A(sin(t * 1.3) * 0.05 + hurt * 0.1, 0, sin(t * 0.9) * 0.14)
		pose.Jaw = A(-abs(atk) * 0.5 - (if sin(t * 2.3) > 0.96 then 0.3 else 0), 0, 0)
		pose.Tail = A(0, sin(t * 1.5) * 0.08, 0)
	end

	-- whole-rig offsets: spawn rise, death tumble
	local global = nil
	local since = workspace:GetServerTimeNow() - st.spawnT
	if since < 0.55 and since >= 0 then
		local e = 1 - (1 - since / 0.55) ^ 3
		if st.flyer then
			global = CFrame.new(0, (1 - e) * 12 * s, 0)
		else
			global = CFrame.new(0, -(1 - e) * st.height * 0.9, 0) * A(0, (1 - e) * 1.2, 0)
		end
	end
	if st.deadT then
		local d = clamp((t - st.deadT) / 0.45, 0, 1)
		local e = d * d
		if st.flyer then
			global = CFrame.new(0, -e * st.hover, 0) * A(e * 0.8, e * 3, e * 0.6)
		else
			global = CFrame.new(0, -e * st.height * 0.25, e * 0.6 * s) * A(e * 1.35, 0, e * 0.35 * st.deathSide)
		end
		-- squash on the way down
		pose.Jaw = A(-0.6, 0, 0)
	end
	applyPose(st, pose, global)
end

local function onEnemyAdded(model)
	if enemies[model] or not model:IsA("Model") then
		return
	end
	local root = model.PrimaryPart or model:WaitForChild("HumanoidRootPart", 5)
	if not root or not model.Parent then
		return
	end
	local motors = collectMotors(model, root)
	local _, size = model:GetBoundingBox()
	local st = {
		model = model,
		root = root,
		motors = motors,
		kind = model:GetAttribute("Rig") or "Biped",
		family = model:GetAttribute("Family") or "Zombie",
		boss = model:GetAttribute("IsBoss") == true,
		flyer = model:GetAttribute("Flyer") == true or model:GetAttribute("Rig") == "Plane",
		scale = model:GetAttribute("Scale") or 1,
		spawnT = model:GetAttribute("SpawnT") or 0,
		height = size.Y,
		hover = (model:GetAttribute("RootHeight") or 3),
		phase = math.random() * 10,
		seed = math.random() * 100,
		speed = 0,
		atkT = -10,
		hurtT = -10,
		deadT = nil,
		deathSide = if math.random() < 0.5 then -1 else 1,
		charging = model:GetAttribute("Charging") == true,
		windup = model:GetAttribute("Windup") == true,
		voicePitch = 1 / math.max(0.6, (model:GetAttribute("Scale") or 1) ^ 0.35),
	}
	enemies[model] = st
	model:GetAttributeChangedSignal("Atk"):Connect(function()
		st.atkT = now()
		local d = (st.root.Position - (workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position or st.root.Position)).Magnitude
		if d < 120 then
			if st.family == "Dino" then
				Sound.at("Bite", st.root.Position, 0.35, Sound.vary(st.voicePitch, 0.1), 120)
			elseif st.family == "Zombie" then
				Sound.at("Swing", st.root.Position, 0.25, Sound.vary(0.7 * st.voicePitch, 0.1), 100)
			else
				Sound.at("BonkAlt", st.root.Position, 0.25, Sound.vary(st.voicePitch, 0.1), 100)
			end
		end
	end)
	model:GetAttributeChangedSignal("Hurt"):Connect(function()
		st.hurtT = now()
		flash(st)
	end)
	model:GetAttributeChangedSignal("Charging"):Connect(function()
		st.charging = model:GetAttribute("Charging") == true
	end)
	model:GetAttributeChangedSignal("Windup"):Connect(function()
		st.windup = model:GetAttribute("Windup") == true
	end)
	model:GetAttributeChangedSignal("Dead"):Connect(function()
		if model:GetAttribute("Dead") and not st.deadT then
			st.deadT = now()
			Sound.at("Pop", st.root.Position, 0.4, Sound.vary(if st.boss then 0.6 else 1.1, 0.1), 160)
			if math.random() < 0.35 or st.boss then
				voice(st, if st.boss then "boss" else "normal")
			end
			fade(model, 0, 1, 0.75)
		end
	end)
	-- spawn voice
	if workspace:GetServerTimeNow() - st.spawnT < 1 then
		if st.boss then
			voice(st, "boss")
		elseif math.random() < 0.3 then
			voice(st, "normal")
		end
	end
end

----------------------------------------------------------------------
-- THE BADDIE
----------------------------------------------------------------------
local ACTIONS = { "Selfie", "HairFlip", "Pose", "Wave", "Nails", "Kiss" }
local ACTION_TIME = { Selfie = 2.4, HairFlip = 1.2, Pose = 1.8, Wave = 1.8, Nails = 2.0, Kiss = 1.3 }

local function speak(head, text)
	if not head then
		return
	end
	pcall(function()
		TextChatService:DisplayBubble(head, text)
	end)
end

local function phoneFlash(st)
	local phone = st.model:FindFirstChild("Screen")
	if not phone then
		return
	end
	Sound.at("Camera", phone.Position, 0.5, 1, 120)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Shape = Enum.PartType.Ball
	p.Color = Color3.new(1, 1, 1)
	p.Size = Vector3.one * 0.5
	p.Position = phone.Position
	p.Parent = workspace.Terrain
	local light = Instance.new("PointLight")
	light.Range = 18 * st.scale
	light.Brightness = 6
	light.Parent = p
	task.spawn(function()
		local t0 = now()
		while now() - t0 < 0.25 do
			local a = (now() - t0) / 0.25
			p.Size = Vector3.one * (0.5 + a * 3 * st.scale)
			p.Transparency = a
			light.Brightness = 6 * (1 - a)
			task.wait()
		end
		p:Destroy()
	end)
end

local function heartBurst(st)
	local head = st.model:FindFirstChild("Lips") or st.model:FindFirstChild("Head")
	if not head then
		return
	end
	local att = Instance.new("Attachment")
	att.WorldPosition = head.Position
	att.Parent = workspace.Terrain
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(Config.Colors.Pink)
	pe.LightEmission = 0.8
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6 * st.scale), NumberSequenceKeypoint.new(1, 0) })
	pe.Speed = NumberRange.new(4 * st.scale, 8 * st.scale)
	pe.Lifetime = NumberRange.new(0.6, 1)
	pe.SpreadAngle = Vector2.new(35, 35)
	pe.EmissionDirection = Enum.NormalId.Front
	pe.Rate = 0
	pe.Parent = att
	att.WorldCFrame = CFrame.lookAt(head.Position, head.Position - st.root.CFrame.LookVector * -1)
	pe:Emit(14)
	task.delay(1.5, function()
		att:Destroy()
	end)
end

-- little music notes that float off her while she dances
local NOTE_COLORS = { Config.Colors.Pink, Config.Colors.Cyan, Config.Colors.Yellow, Config.Colors.Purple }
local function musicNote(st)
	local head = st.model:FindFirstChild("Head")
	if not head then
		return
	end
	local s = st.scale
	local side = if math.random() < 0.5 then -1 else 1
	local att = Instance.new("Attachment")
	att.WorldPosition = head.Position + st.root.CFrame.RightVector * side * 1.3 * s + Vector3.new(0, 0.4 * s, 0)
	att.Parent = workspace.Terrain
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(30, 30)
	bb.LightInfluence = 0
	bb.MaxDistance = 140
	bb.Adornee = att
	bb.Parent = att
	local icon = UIKit.icon(bb, "music", UDim2.fromScale(1, 1), nil, {
		color = NOTE_COLORS[math.random(#NOTE_COLORS)],
		rotation = side * -14,
	})
	UIKit.tween(bb, 1.4, { StudsOffsetWorldSpace = Vector3.new(side * 0.9 * s, 2.4 * s, 0) }, Enum.EasingStyle.Quad)
	task.delay(0.85, function()
		for _, piece in icon:GetDescendants() do
			if piece:IsA("Frame") then
				UIKit.tween(piece, 0.45, { BackgroundTransparency = 1 })
			end
		end
	end)
	task.delay(1.45, function()
		att:Destroy()
	end)
end

local function nearestEnemy(st)
	local arena = st.model.Parent
	local folder = arena and arena:FindFirstChild("Enemies")
	if not folder then
		return nil, math.huge
	end
	local best, bestD = nil, math.huge
	local p = st.root.Position
	for _, m in folder:GetChildren() do
		local r = m.PrimaryPart
		if r and not m:GetAttribute("Dead") then
			local d = Vector3.new(r.Position.X - p.X, 0, r.Position.Z - p.Z).Magnitude
			if d < bestD then
				best, bestD = r.Position, d
			end
		end
	end
	return best, bestD
end

-- where the Baddie should look: you (every client sees her facing them)
local function localFocus()
	local char = Players.LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if hrp then
		return hrp.Position
	end
	local cam = workspace.CurrentCamera
	return cam and cam.CFrame.Position
end

local DANCE_STYLES = 5
local BEAT = pi / 6.4 -- one bounce of abs(sin(t * 6.4)) ~ 122 bpm
local BAR16 = BEAT * 16

local function poseBaddie(st, t, dt)
	local s = st.scale
	local mood = st.mood
	local pose = {}

	-- periodic checks (threats, idle actions, blinks)
	if t >= st.nextCheck then
		st.nextCheck = t + 0.25
		if not st.lobby then
			st.threat, st.threatDist = nearestEnemy(st)
			local hp, maxHp = st.model:GetAttribute("Health"), st.model:GetAttribute("MaxHealth")
			st.hpFrac = if hp and maxHp and maxHp > 0 then hp / maxHp else 1
		end
	end
	-- she keeps dancing while you protect her... until she's low and something is in her face
	local scared = not st.lobby
		and (mood == "Idle" or (mood == "Dance" and st.hpFrac < 0.3))
		and st.threatDist < Config.Baddie.ScaredRadius
	if mood == "Idle" and not scared and not st.action and t >= st.nextAction then
		st.action = ACTIONS[math.random(#ACTIONS)]
		st.actionT = t
		st.actionFired = false
		st.nextAction = t + ACTION_TIME[st.action] + (if st.lobby then 2 + math.random() * 3 else 4 + math.random() * 5)
		if st.action == "Kiss" then
			Sound.at("LipPop", st.root.Position + Vector3.new(0, 6 * s, 0), 0.5, 1, 90)
		elseif st.action == "HairFlip" then
			Sound.at("Whoosh", st.root.Position + Vector3.new(0, 6 * s, 0), 0.3, 1.2, 90)
		end
	end
	if st.action and (mood ~= "Idle" or scared or t - st.actionT > ACTION_TIME[st.action]) then
		st.action = nil
	end
	if t >= st.nextBlink then
		st.blinkT = t
		st.nextBlink = t + 2 + math.random() * 3.5
	end

	-- base idle: weight shift, breathing, sassy head tilt, hand on hip, phone in hand
	local w = sin(t * 1.1)
	pose.Hips = CFrame.new(w * 0.06 * s, 0, 0) * A(0, sin(t * 0.55) * 0.08, w * 0.05)
	pose.LegL = A(0, 0, -0.04 - w * 0.03)
	pose.LegR = A(0, 0, 0.04 - w * 0.03)
	pose.Torso = A(0.02 + sin(t * 2.2) * 0.015, 0, -w * 0.04)
	pose.Head = A(sin(t * 0.9) * 0.05, sin(t * 0.45) * 0.15, 0.1 + 0.05 * sin(t * 0.7))
	pose.Hair = A(sin(t * 1.3) * 0.04, 0, sin(t * 1.1) * 0.04)
	pose.ArmL = A(0, 0, -0.55)
	pose.ForeL = A(0, 0, 1.2)
	pose.ArmR = A(0.15, 0, 0.12)
	pose.ForeR = A(1.1 + sin(t * 1.4) * 0.05, 0, 0)

	local k = 10
	if mood == "Downed" then
		pose.Hips = CFrame.new(0, -1.55 * s, 0.25 * s)
		pose.LegL = A(1.45, 0, -0.12)
		pose.LegR = A(1.45, 0, 0.12)
		pose.Torso = A(-0.35, 0, 0.05)
		pose.Head = A(-0.4, 0, 0.18)
		pose.Hair = A(0.15, 0, 0)
		pose.ArmL = A(0.35, 0, -0.15)
		pose.ForeL = A(0.4, 0, 0)
		pose.ArmR = A(0.35, 0, 0.15)
		pose.ForeR = A(0.4, 0, 0)
		pose.Eyes = CFrame.new(0, 0, 0.12 * s)
		k = 5
	elseif mood == "Dance" and not scared then
		-- she grooves through the whole wave; the move changes every 16 beats (~122 bpm)
		local b = t * 6.4
		local beat = abs(sin(b))
		local elapsed = t - st.danceStart
		local style = (st.danceStyle - 1 + math.floor(elapsed / BAR16)) % DANCE_STYLES + 1
		if style == 1 then
			-- hands in the air, bounce
			pose.Hips = CFrame.new(0, -beat * 0.25 * s, 0) * A(0, sin(b * 0.5) * 0.45, 0)
			pose.ArmL = A(0, 0, -2.6 + sin(b) * 0.35)
			pose.ForeL = A(0, 0, 0.3)
			pose.ArmR = A(0, 0, 2.6 + sin(b + pi) * 0.35)
			pose.ForeR = A(0, 0, -0.3)
			pose.Head = A(sin(b * 2) * 0.12, 0, sin(b) * 0.18)
			pose.LegL = A(sin(b) * 0.18, 0, -0.05)
			pose.LegR = A(-sin(b) * 0.18, 0, 0.05)
		elseif style == 2 then
			-- hip sway + finger points
			pose.Hips = CFrame.new(sin(b * 0.5) * 0.3 * s, -beat * 0.15 * s, 0) * A(0, 0, sin(b * 0.5) * 0.18)
			local up = sin(b * 0.5) > 0
			pose.ArmL = if up then A(0, 0, -2.5) else A(0.3, 0, -0.5)
			pose.ForeL = if up then A(0, 0, 0.1) else A(0, 0, 1.2)
			pose.ArmR = if up then A(0.15, 0, 0.5) else A(0, 0, 2.5)
			pose.ForeR = if up then A(0, 0, -1.2) else A(0, 0, -0.1)
			pose.Head = A(0, sin(b * 0.5) * 0.3, sin(b) * 0.1)
		elseif style == 3 then
			-- shoulder shimmy, knees bopping
			local shimmy = sin(b * 4)
			pose.Hips = CFrame.new(0, -beat * 0.14 * s, 0) * A(0, 0, sin(b) * 0.06)
			pose.Torso = A(0.08, shimmy * 0.16, 0)
			pose.ArmL = A(0.9, 0, -0.35 + shimmy * 0.1)
			pose.ForeL = A(1.2, 0, 0)
			pose.ArmR = A(0.9, 0, 0.35 + shimmy * 0.1)
			pose.ForeR = A(1.2, 0, 0)
			pose.Head = A(0, -shimmy * 0.08, sin(b) * 0.2)
			pose.LegL = A(math.max(0, sin(b)) * 0.3, 0, -0.05)
			pose.LegR = A(math.max(0, -sin(b)) * 0.3, 0, 0.05)
		elseif style == 4 then
			-- side step, clap on every beat
			local clap = beat ^ 6
			local step = sin(b * 0.5)
			pose.Hips = CFrame.new(step * 0.4 * s, -beat * 0.12 * s, 0) * A(0, step * 0.2, 0)
			pose.ArmL = A(1.35, 0, -0.5 + 0.42 * clap)
			pose.ForeL = A(0.5, 0, 0)
			pose.ArmR = A(1.35, 0, 0.5 - 0.42 * clap)
			pose.ForeR = A(0.5, 0, 0)
			pose.Head = A(beat * 0.12, 0, step * 0.15)
			pose.LegL = A(0, 0, -0.05 - math.max(0, step) * 0.25)
			pose.LegR = A(0, 0, 0.05 + math.max(0, -step) * 0.25)
		else
			-- spin, then strike a pose (hand on hip, other arm up)
			local inBar = (elapsed / BEAT) % 8
			if inBar < 2 then
				local a = smoothstep(inBar / 2)
				pose.Hips = CFrame.new(0, sin(a * pi) * 0.3 * s, 0) * A(0, a * 2 * pi, 0)
				pose.ArmL = A(0, 0, -1.45)
				pose.ArmR = A(0, 0, 1.45)
				pose.Head = A(-0.1, 0, 0)
				local barIndex = math.floor(elapsed / (BEAT * 8))
				if st.spinBar ~= barIndex then
					st.spinBar = barIndex
					Sound.at("Whoosh", st.root.Position + Vector3.new(0, 5 * s, 0), 0.25, 1.3, 90)
				end
			else
				pose.Hips = CFrame.new(0, -beat * 0.1 * s, 0) * A(0, 0.25, sin(b * 0.5) * 0.12)
				pose.ArmL = A(0, 0, -0.55)
				pose.ForeL = A(0, 0, 1.2)
				pose.ArmR = A(0, 0, 2.7 + sin(b) * 0.12)
				pose.ForeR = A(0, 0, -0.2)
				pose.Head = A(-0.12, -0.25, -0.15 + sin(b) * 0.05)
				pose.LegR = A(-0.2, 0, 0.12)
			end
		end
		pose.Hair = A(-beat * 0.3, 0, sin(b * 0.5) * 0.2)
		if not st.lobby and t >= st.nextNote then
			st.nextNote = t + 0.8 + math.random() * 0.7
			musicNote(st)
		end
		k = 16
	elseif mood == "Hype" then
		local b = t * 8
		pose.Hips = CFrame.new(0, abs(sin(b)) * 0.9 * s, 0)
		pose.ArmL = A(0, 0, -2.75)
		pose.ForeL = A(0, 0, sin(b * 2) * 0.35)
		pose.ArmR = A(0, 0, 2.75)
		pose.ForeR = A(0, 0, -sin(b * 2) * 0.35)
		pose.LegL = A(-abs(sin(b)) * 0.4, 0, -0.1)
		pose.LegR = A(-abs(sin(b)) * 0.4, 0, 0.1)
		pose.Head = A(-0.2, 0, sin(b) * 0.1)
		pose.Hair = A(-abs(sin(b)) * 0.5, 0, 0)
		k = 18
	elseif mood == "Boss" then
		local shake = sin(t * 45) * 0.03
		pose.Hips = CFrame.new(shake * s, -0.1 * s, 0.15 * s)
		pose.Torso = A(0.25, 0, shake)
		pose.ArmL = A(1.25, 0, -0.55)
		pose.ForeL = A(1.9, 0, 0.9)
		pose.ArmR = A(1.25, 0, 0.55)
		pose.ForeR = A(1.9, 0, -0.9)
		pose.Head = A(0.2, 0, shake * 2)
		k = 14
	elseif scared then
		local shake = sin(t * 38) * 0.025
		local rel = st.root.CFrame:PointToObjectSpace(st.threat)
		local yaw = clamp(math.atan2(-rel.X, -rel.Z), -1.2, 1.2)
		pose.Hips = CFrame.new(shake * s, -0.12 * s, 0) * A(0, yaw * 0.3, 0)
		pose.Torso = A(0.12, yaw * 0.3, shake)
		pose.Head = A(0.1, yaw * 0.4, 0)
		pose.ArmL = A(1.9, 0, -0.35)
		pose.ForeL = A(1.2, 0, 0.5)
		pose.ArmR = A(1.9, 0, 0.35)
		pose.ForeR = A(1.2, 0, -0.5)
		pose.LegL = A(0.12, 0, -0.08)
		pose.LegR = A(0.12, 0, 0.08)
		k = 14
	elseif st.action then
		local a = t - st.actionT
		local dur = ACTION_TIME[st.action]
		local env = smoothstep(a / 0.3) * (1 - smoothstep((a - dur + 0.35) / 0.35))
		if st.action == "Selfie" then
			pose.ArmR = A(2.3 * env + 0.15, 0, 0.25 * env + 0.12)
			pose.ForeR = A(0.4 * env + 1.1 * (1 - env), 0, 0)
			pose.ArmL = A(0.2 * env, 0, -0.3 * env - 0.55 * (1 - env))
			pose.ForeL = A(2.3 * env, 0, 0.3 * env + 1.2 * (1 - env))
			pose.Head = A(0.2 * env, 0.25 * env, 0.25 * env)
			pose.Hips = pose.Hips * A(0, 0, 0.08 * env)
			if not st.actionFired and a > 1.1 then
				st.actionFired = true
				phoneFlash(st)
			end
		elseif st.action == "HairFlip" then
			local flip = sin(clamp(a / 0.6, 0, 1) * pi)
			pose.Head = A(-0.35 * flip, 0.1, 0.3 * flip)
			pose.Hair = A(-0.95 * flip, 0, 0.35 * flip)
			pose.ArmR = A(1.8 * env, 0, 0.6 * env)
			pose.ForeR = A(1.3 * env + 1.1 * (1 - env), 0, 0)
			pose.Torso = A(-0.1 * flip, 0, 0.08 * flip)
		elseif st.action == "Pose" then
			pose.ArmR = A(0, 0, 0.55 * env + 0.12 * (1 - env))
			pose.ForeR = A(1.1 * (1 - env), 0, -1.2 * env)
			pose.Hips = pose.Hips * A(0, 0.3 * env, 0.12 * env)
			pose.Head = A(-0.12 * env, -0.3 * env, -0.15 * env)
			pose.LegR = A(-0.25 * env, 0, 0.1)
		elseif st.action == "Wave" then
			pose.ArmL = A(0, 0, -0.55 - 1.9 * env)
			pose.ForeL = A(0, 0, (1 - env) * 1.2 + env * (sin(a * 14) * 0.45 - 0.2))
			pose.Head = A(0, 0, -0.15 * env)
		elseif st.action == "Nails" then
			pose.ArmL = A(0.4 * env, 0, -0.55 * (1 - env) - 0.2 * env)
			pose.ForeL = A(1.9 * env, 0, 1.2 * (1 - env) + 0.6 * env)
			pose.Head = A(0.25 * env, -0.35 * env, 0)
		elseif st.action == "Kiss" then
			local extend = smoothstep((a - 0.5) / 0.3)
			pose.ArmR = A(1.3 * env + 0.3 * extend, 0, 0.2 * env)
			pose.ForeR = A(1.5 * env * (1 - extend) + 0.3 * extend, 0, 0)
			pose.Head = A(-0.1 * env, 0, 0.15 * env)
			if not st.actionFired and a > 0.55 then
				st.actionFired = true
				heartBurst(st)
			end
		end
	end

	-- turn to face the local player (slow, like she's keeping an eye on her bodyguard)
	local focus = localFocus()
	if focus and mood ~= "Downed" then
		local rel = st.root.CFrame:PointToObjectSpace(focus)
		if rel.X * rel.X + rel.Z * rel.Z > 4 then
			local want = math.atan2(-rel.X, -rel.Z)
			local diff = (want - st.faceYaw + pi) % (2 * pi) - pi
			st.faceYaw += diff * (1 - exp(-dt * (if scared then 1.2 else 2.4)))
		end
	end
	pose.Hips = A(0, st.faceYaw, 0) * (pose.Hips or CFrame.identity)

	-- hit flinch (additive)
	local hit = hurtCurve(t - st.hitT)
	if hit > 0 then
		pose.Torso = (pose.Torso or CFrame.identity) * A(0.25 * hit, 0, 0.1 * hit)
		pose.Head = (pose.Head or CFrame.identity) * A(0.3 * hit, 0, -0.2 * hit)
	end

	-- blend toward the target pose
	local alpha = 1 - exp(-dt * k)
	for name, m in st.motors do
		if name ~= "Eyes" then
			local target = pose[name] or CFrame.identity
			local cur = st.current[name] or CFrame.identity
			cur = cur:Lerp(target, alpha)
			st.current[name] = cur
			m.motor.Transform = cur
		end
	end
	-- blinking is instant (and eyes stay shut while flinching / downed)
	local eyes = st.motors.Eyes
	if eyes then
		local closed = (t - st.blinkT) < 0.12 or hit > 0.3
		eyes.motor.Transform = pose.Eyes or (if closed then CFrame.new(0, 0, 0.12 * s) else CFrame.identity)
	end
end

local function onBaddieAdded(model, isLobby)
	if baddies[model] or not model:IsA("Model") then
		return
	end
	local root = model.PrimaryPart or model:WaitForChild("Root", 5)
	if not root or not model.Parent then
		return
	end
	local st = {
		model = model,
		root = root,
		motors = collectMotors(model, root),
		scale = model:GetAttribute("Scale") or 1,
		lobby = isLobby == true,
		mood = model:GetAttribute("Mood") or "Idle",
		current = {},
		hitT = -10,
		blinkT = -10,
		nextBlink = now() + 1,
		nextCheck = 0,
		nextAction = now() + 2 + math.random() * 2,
		nextLine = now() + 6,
		threat = nil,
		threatDist = math.huge,
		danceStyle = 1,
		danceStart = now(),
		nextNote = 0,
		hpFrac = 1,
		faceYaw = 0,
	}
	baddies[model] = st
	model:GetAttributeChangedSignal("Mood"):Connect(function()
		st.mood = model:GetAttribute("Mood") or "Idle"
		st.action = nil
		if st.mood == "Dance" then
			st.danceStyle = math.random(1, DANCE_STYLES)
			st.danceStart = now()
		elseif st.mood == "Hype" then
			Sound.at("Applause", root.Position, 0.35, 1, 200)
		end
	end)
	model:GetAttributeChangedSignal("HitT"):Connect(function()
		st.hitT = now()
	end)
	if isLobby then
		-- the lobby Baddie wears YOUR equipped outfit
		local function dress()
			local data = State.data
			if data and data.outfit then
				BaddieModel.applyOutfit(model, data.outfit)
			end
		end
		dress()
		State.DataChanged:Connect(dress)
	end
end

----------------------------------------------------------------------
-- lobby props
----------------------------------------------------------------------
local portalDisks = {}

-- cutscene helpers --------------------------------------------------
-- animate a local-only enemy model (not tagged, so no health bar); `speed` fakes its walk speed
function Animator.track(model, speed)
	onEnemyAdded(model)
	local st = enemies[model]
	if st then
		st.forceSpeed = speed
	end
	return st ~= nil
end

function Animator.setSpeed(model, speed)
	local st = enemies[model]
	if st then
		st.forceSpeed = speed
	end
end

function Animator.attack(model)
	local st = enemies[model]
	if st then
		st.atkT = now()
	end
end

-- make a Baddie (lobby or arena) do one of her moves right now: Selfie, HairFlip, Pose, Wave, Nails, Kiss
function Animator.cue(model, action)
	local st = baddies[model]
	if not st or not ACTION_TIME[action] then
		return
	end
	st.action = action
	st.actionT = now()
	st.actionFired = false
	st.nextAction = now() + ACTION_TIME[action] + 3
	if action == "Kiss" then
		Sound.at("LipPop", st.root.Position + Vector3.new(0, 6 * st.scale, 0), 0.5, 1, 90)
	elseif action == "HairFlip" then
		Sound.at("Whoosh", st.root.Position + Vector3.new(0, 6 * st.scale, 0), 0.3, 1.2, 90)
	end
end

function Animator.say(model, text)
	speak(model and model:FindFirstChild("Head"), text)
end

function Animator.openChest()
	for _, lid in CollectionService:GetTagged("ChestLid") do
		if lid:IsA("BasePart") and not lid:GetAttribute("Opening") then
			lid:SetAttribute("Opening", true)
			local base = lid.CFrame
			local hinge = base * CFrame.new(0, -lid.Size.Y / 2, lid.Size.Z / 2)
			local rel = hinge:ToObjectSpace(base)
			task.spawn(function()
				local t0 = now()
				while now() - t0 < 1.6 do
					local a = (now() - t0) / 1.6
					local open = sin(clamp(a * 2.2, 0, 1) * pi / 2) * (1 - smoothstep((a - 0.7) / 0.3))
					lid.CFrame = hinge * A(open * 1.9, 0, 0) * rel
					task.wait()
				end
				lid.CFrame = base
				lid:SetAttribute("Opening", nil)
			end)
		end
	end
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
local function step(dt)
	local t = now()
	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero
	for model, st in enemies do
		if not model.Parent then
			enemies[model] = nil
		elseif (st.root.Position - camPos).Magnitude < CULL_DISTANCE then
			poseEnemy(st, t, dt)
		end
	end
	for model, st in baddies do
		if not model.Parent then
			baddies[model] = nil
		elseif (st.root.Position - camPos).Magnitude < CULL_DISTANCE then
			poseBaddie(st, t, dt)
			if st.lobby and t >= st.nextLine then
				st.nextLine = t + 14 + math.random() * 10
				if (st.root.Position - camPos).Magnitude < 90 and not State.inMatch then
					speak(model:FindFirstChild("Head"), Config.Baddie.Quotes.Lobby[math.random(#Config.Baddie.Quotes.Lobby)])
				end
			end
		end
	end
	for disk in portalDisks do
		if disk.Parent then
			disk.Transparency = 0.45 + sin(t * 3) * 0.12
		else
			portalDisks[disk] = nil
		end
	end
end

function Animator.init()
	for _, m in CollectionService:GetTagged("Enemy") do
		task.spawn(onEnemyAdded, m)
	end
	CollectionService:GetInstanceAddedSignal("Enemy"):Connect(function(m)
		task.spawn(onEnemyAdded, m)
	end)
	for _, m in CollectionService:GetTagged("Baddie") do
		task.spawn(onBaddieAdded, m, false)
	end
	CollectionService:GetInstanceAddedSignal("Baddie"):Connect(function(m)
		task.spawn(onBaddieAdded, m, false)
	end)
	for _, m in CollectionService:GetTagged("LobbyBaddie") do
		task.spawn(onBaddieAdded, m, true)
	end
	CollectionService:GetInstanceAddedSignal("LobbyBaddie"):Connect(function(m)
		task.spawn(onBaddieAdded, m, true)
	end)
	for _, d in CollectionService:GetTagged("PortalDisk") do
		portalDisks[d] = true
	end
	CollectionService:GetInstanceAddedSignal("PortalDisk"):Connect(function(d)
		portalDisks[d] = true
	end)
	RunService.PreSimulation:Connect(step)
end

return Animator
