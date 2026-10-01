-- WorldFX: everything that makes the world feel alive, on the client only.
--   * tagged motion: Spin, SpinModel, Orbit, Bob, SpinRing, Pulse, Mover, DanceTile, Flicker
--   * Sky Runway bounce pads, map-portal locks, the pet zombie, frozen enemies (ice shells)
--   * per-map lighting (each arena theme has its own sky), lobby fireworks
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)
local Animator = require(script.Parent.Animator)

local WorldFX = {}

local player = Players.LocalPlayer
local C = Config.Colors
local V = Vector3.new

local movers = {} -- [instance] = { kind, base, ... }
local portals = {} -- [disk] = { billboard, baseColor }
local iceShells = {} -- [model] = shell part
local folder

----------------------------------------------------------------------
-- tagged motion
----------------------------------------------------------------------
local function register(kind, inst)
	if movers[inst] then
		return
	end
	local entry = { kind = kind, phase = math.random() * 10 }
	if inst:IsA("Model") then
		entry.base = inst:GetPivot()
	elseif inst:IsA("BasePart") then
		entry.base = inst.CFrame
		entry.size = inst.Size
		entry.color = inst.Color
	else
		return
	end
	movers[inst] = entry
	inst.Destroying:Connect(function()
		movers[inst] = nil
	end)
end

local function stepMotion(dt)
	local t = os.clock()
	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero
	for inst, e in movers do
		if not inst.Parent then
			movers[inst] = nil
			continue
		end
		local pos = e.base.Position
		if (pos - camPos).Magnitude > 450 then
			continue
		end
		local kind = e.kind
		if kind == "Spin" then
			local speed = inst:GetAttribute("SpinSpeed") or 1
			local bob = (inst:GetAttribute("BobAmp") or 0) * math.sin(t * 1.6 + e.phase)
			inst.CFrame = CFrame.new(pos + V(0, bob, 0)) * CFrame.Angles(0, t * speed + e.phase, 0) * e.base.Rotation
		elseif kind == "SpinModel" then
			local pp = inst.PrimaryPart
			local speed = (pp and pp:GetAttribute("SpinSpeed")) or 1
			local bob = ((pp and pp:GetAttribute("BobAmp")) or 0.3) * math.sin(t * 1.6 + e.phase)
			inst:PivotTo(CFrame.new(pos + V(0, bob, 0)) * CFrame.Angles(0, t * speed + e.phase, 0) * e.base.Rotation)
		elseif kind == "Orbit" then
			local center = inst:GetAttribute("Center") or pos
			local r = inst:GetAttribute("Radius") or 4
			local speed = inst:GetAttribute("Speed") or 1
			local a = t * speed + (inst:GetAttribute("Phase") or 0)
			local wob = (inst:GetAttribute("Wobble") or 0) * math.sin(a * 2)
			inst.CFrame = CFrame.new(center + V(math.cos(a) * r, wob, math.sin(a) * r))
		elseif kind == "Bob" then
			local amp = inst:GetAttribute("BobAmp") or 0.4
			local speed = inst:GetAttribute("BobSpeed") or 1.4
			inst.CFrame = e.base * CFrame.new(0, math.sin(t * speed + e.phase) * amp, 0) * CFrame.Angles(0, 0, math.sin(t * speed * 0.7 + e.phase) * 0.06)
		elseif kind == "SpinRing" then
			local center = inst:GetAttribute("Center") or pos
			local axis = inst:GetAttribute("Axis") or V(0, 1, 0)
			local speed = inst:GetAttribute("SpinSpeed") or 1
			local rot = CFrame.fromAxisAngle(axis, t * speed)
			inst:PivotTo(CFrame.new(center) * rot * (CFrame.new(center):Inverse() * e.base))
		elseif kind == "Pulse" then
			local s = 1 + math.max(0, math.sin(t * 8 + e.phase)) * (inst:GetAttribute("PulseScale") or 0.1)
			inst.Size = V(e.size.X, e.size.Y * s, e.size.Z * s)
		elseif kind == "Mover" then
			local offset = inst:GetAttribute("MoveOffset") or V(0, 0, 3)
			local period = inst:GetAttribute("MovePeriod") or 3
			inst.CFrame = e.base + offset * math.sin(t / period * math.pi * 2)
		elseif kind == "DanceTile" then
			local step = math.floor(t * 2.2) + (inst:GetAttribute("Phase") or 0)
			local palette = { C.Purple, C.Pink, C.Cyan, Color3.fromRGB(120, 255, 120), C.Yellow, C.Orange, C.Purple }
			inst.Color = palette[step % #palette + 1]
		elseif kind == "Flicker" then
			-- a sputtering flame / failing bulb: mostly on, now and then a quick dip
			local n = math.sin(t * 13 + e.phase) * math.sin(t * 7.3 + e.phase * 2) * math.sin(t * 2.1 + e.phase)
			local dim = if n > 0.35 then 0.35 else 1
			inst.Transparency = if dim < 1 then 0.45 else 0
			local light = inst:FindFirstChildWhichIsA("Light")
			if light then
				e.lightBase = e.lightBase or light.Brightness
				light.Brightness = e.lightBase * dim
			end
		end
	end
end

----------------------------------------------------------------------
-- bounce pads (Sky Runway)
----------------------------------------------------------------------
local lastBounce = 0
local function hookBounce(part)
	if not part:IsA("BasePart") then
		return
	end
	part.Touched:Connect(function(hit)
		local char = player.Character
		if not char or not hit:IsDescendantOf(char) then
			return
		end
		local t = os.clock()
		if t - lastBounce < 0.5 then
			return
		end
		lastBounce = t
		local root = char:FindFirstChild("HumanoidRootPart")
		if root then
			local v = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = V(v.X, part:GetAttribute("BouncePower") or 75, v.Z)
			FX.burst(part.Position + V(0, 1, 0), C.Green, 14, 12, { size = 0.6, life = 0.4 })
			Sound.play("Pop", 0.5, 0.8)
			Sound.play("Whoosh", 0.35, 1.4)
		end
	end)
end

----------------------------------------------------------------------
-- map portals: show a lock on maps the player can't pick yet
----------------------------------------------------------------------
local function unlockLevel()
	local d = State.data
	if not d then
		return 1
	end
	return if (d.rebirths or 0) > 0 then 999 else d.level or 1
end

local function refreshPortal(disk, info)
	local need = disk:GetAttribute("Level") or 1
	local locked = unlockLevel() < need
	disk.Transparency = if locked then 0.8 else 0.45
	disk.Color = if locked then Color3.fromRGB(90, 85, 110) else info.baseColor
	info.bb.Enabled = locked
end

local function hookPortal(disk)
	if portals[disk] or not disk:IsA("BasePart") then
		return
	end
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(150, 120)
	bb.Adornee = disk
	bb.LightInfluence = 0
	bb.MaxDistance = 120
	bb.Enabled = false
	bb.Parent = disk
	UIKit.icon(bb, "lock", 64, UDim2.new(0.5, 0, 0, 0), { anchor = Vector2.new(0.5, 0) })
	UIKit.title(bb, `LEVEL {disk:GetAttribute("Level") or 1}`, { size = UDim2.new(1, 0, 0, 40), pos = UDim2.fromOffset(0, 70), color = C.Yellow, strokeSize = 3 })
	local info = { bb = bb, baseColor = disk.Color }
	portals[disk] = info
	refreshPortal(disk, info)
end

----------------------------------------------------------------------
-- frozen enemies get a block of ice around them
----------------------------------------------------------------------
local function setFrozen(model, frozen)
	local shell = iceShells[model]
	if frozen and not shell then
		local ok, cf, size = pcall(model.GetBoundingBox, model)
		if not ok then
			return
		end
		shell = Instance.new("Part")
		shell.Anchored = true
		shell.CanCollide = false
		shell.CanQuery = false
		shell.CanTouch = false
		shell.CastShadow = false
		shell.Material = Enum.Material.Ice
		shell.Color = Color3.fromRGB(170, 230, 255)
		shell.Transparency = 0.35
		shell.Size = size * 0.2
		shell.CFrame = cf
		shell.Parent = folder
		UIKit.tween(shell, 0.15, { Size = size + V(0.8, 0.6, 0.8) }, Enum.EasingStyle.Back)
		iceShells[model] = shell
	elseif not frozen and shell then
		iceShells[model] = nil
		FX.burst(shell.Position, Color3.fromRGB(200, 240, 255), 12, 12, { size = 0.5, life = 0.4 })
		Sound.at("Pop", shell.Position, 0.3, 1.6, 100, 0.1)
		shell:Destroy()
	end
end

local function hookEnemy(model)
	if not model:IsA("Model") then
		return
	end
	model:GetAttributeChangedSignal("Frozen"):Connect(function()
		setFrozen(model, model:GetAttribute("Frozen") == true)
	end)
	model:GetAttributeChangedSignal("Dead"):Connect(function()
		setFrozen(model, false)
	end)
	model.AncestryChanged:Connect(function(_, parent)
		if not parent then
			setFrozen(model, false)
		end
	end)
end

----------------------------------------------------------------------
-- per-map lighting
----------------------------------------------------------------------
local currentLook = nil
local LOOK_TWEEN = TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

-- the server's setupLighting() creates one of each of these (client-side edits stay local)
local function lightingEffect(className)
	for _, child in Lighting:GetChildren() do
		if child.ClassName == className then
			return child
		end
	end
	return nil
end

-- the lobby keeps whatever the server set up (snapshotted before the first map look is applied)
local lobbyLook = nil
local function snapshotLook()
	local atmo = lightingEffect("Atmosphere")
	local cc = lightingEffect("ColorCorrectionEffect")
	local bloom = lightingEffect("BloomEffect")
	local rays = lightingEffect("SunRaysEffect")
	local sky = lightingEffect("Sky")
	return {
		ClockTime = Lighting.ClockTime,
		Brightness = Lighting.Brightness,
		Ambient = Lighting.Ambient,
		OutdoorAmbient = Lighting.OutdoorAmbient,
		Diffuse = Lighting.EnvironmentDiffuseScale,
		Specular = Lighting.EnvironmentSpecularScale,
		AtmoColor = atmo and atmo.Color,
		AtmoDecay = atmo and atmo.Decay,
		AtmoDensity = atmo and atmo.Density,
		AtmoHaze = atmo and atmo.Haze,
		AtmoGlare = atmo and atmo.Glare,
		Tint = cc and cc.TintColor,
		Saturation = cc and cc.Saturation,
		Contrast = cc and cc.Contrast,
		CCBrightness = cc and cc.Brightness,
		Bloom = bloom and bloom.Intensity,
		SunRays = rays and rays.Intensity,
		Stars = sky and sky.StarCount,
		SunSize = sky and sky.SunAngularSize,
		MoonSize = sky and sky.MoonAngularSize,
	}
end

-- Config.Maps[mapId].Lighting: ClockTime, Brightness, Ambient, OutdoorAmbient, Atmo*, Tint,
-- Saturation, Contrast + optional Bloom, SunRays, Diffuse, Specular, Stars, SunSize, MoonSize.
-- `mapId` "Lobby" restores the snapshot.
local function applyLook(mapId)
	-- the very first call sees the untouched server lighting: that's the lobby look
	lobbyLook = lobbyLook or snapshotLook()
	local L
	if mapId == "Lobby" then
		L = lobbyLook
	else
		local def = Config.Maps[mapId]
		L = def and def.Lighting
	end
	if not L or currentLook == mapId then
		return
	end
	local instant = currentLook == nil
	currentLook = mapId
	local function set(inst, props)
		if not inst then
			return
		end
		if instant then
			for k, v in props do
				inst[k] = v
			end
		else
			TweenService:Create(inst, LOOK_TWEEN, props):Play()
		end
	end
	-- time of day snaps (tweening ClockTime would spin the sun across the sky); the player is
	-- being teleported at that moment anyway
	Lighting.ClockTime = L.ClockTime or 14
	set(Lighting, {
		Brightness = L.Brightness or 2,
		Ambient = L.Ambient or Color3.fromRGB(110, 100, 120),
		OutdoorAmbient = L.OutdoorAmbient or Color3.fromRGB(150, 140, 160),
		EnvironmentDiffuseScale = L.Diffuse or 0.6,
		EnvironmentSpecularScale = L.Specular or 0.6,
	})
	set(lightingEffect("Atmosphere"), {
		Color = L.AtmoColor or Color3.fromRGB(200, 210, 230),
		Decay = L.AtmoDecay or Color3.fromRGB(120, 130, 170),
		Density = L.AtmoDensity or 0.3,
		Haze = L.AtmoHaze or 1,
		Glare = L.AtmoGlare or 0.3,
	})
	set(lightingEffect("ColorCorrectionEffect"), {
		TintColor = L.Tint or Color3.new(1, 1, 1),
		Saturation = L.Saturation or 0,
		Contrast = L.Contrast or 0,
		Brightness = L.CCBrightness or 0.02,
	})
	set(lightingEffect("BloomEffect"), { Intensity = L.Bloom or 0.7 })
	set(lightingEffect("SunRaysEffect"), { Intensity = L.SunRays or 0.06 })
	local sky = lightingEffect("Sky")
	if sky then
		sky.StarCount = L.Stars or 3000
		sky.SunAngularSize = L.SunSize or 21
		sky.MoonAngularSize = L.MoonSize or 11
	end
end

local function myArenaMap()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return nil
	end
	for _, arena in CollectionService:GetTagged("Arena") do
		local origin = arena:GetAttribute("Origin")
		if typeof(origin) == "Vector3" and (root.Position - origin).Magnitude < 160 then
			return arena:GetAttribute("MapId")
		end
	end
	return nil
end

local function refreshLook()
	if State.inMatch then
		local m = State.match
		applyLook((m and m.map) or myArenaMap() or Config.DefaultMap)
	else
		applyLook("Lobby")
	end
end

----------------------------------------------------------------------
-- fireworks
----------------------------------------------------------------------
local FIREWORK_COLORS = { C.Pink, C.Cyan, C.Yellow, C.Purple, C.Green, C.Orange }

function WorldFX.firework(from, height, color)
	color = color or FIREWORK_COLORS[math.random(#FIREWORK_COLORS)]
	local rocket = Instance.new("Part")
	rocket.Anchored = true
	rocket.CanCollide = false
	rocket.CanQuery = false
	rocket.CanTouch = false
	rocket.CastShadow = false
	rocket.Material = Enum.Material.Neon
	rocket.Color = color
	rocket.Size = V(0.5, 1.4, 0.5)
	rocket.CFrame = CFrame.new(from)
	rocket.Parent = folder
	local att0 = Instance.new("Attachment")
	att0.Position = V(0, -0.6, 0)
	att0.Parent = rocket
	local spark = Instance.new("ParticleEmitter")
	spark.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	spark.Color = ColorSequence.new(Color3.fromRGB(255, 230, 150))
	spark.LightEmission = 1
	spark.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
	spark.Lifetime = NumberRange.new(0.3, 0.6)
	spark.Speed = NumberRange.new(0.5, 2)
	spark.Rate = 60
	spark.Parent = att0
	local top = from + V(math.random(-6, 6), height, math.random(-6, 6))
	Sound.at("FireworkLaunch", from, 0.25, Sound.vary(1, 0.1), 260, 0.15)
	local flight = 1.1 + math.random() * 0.4
	task.spawn(function()
		local t0 = os.clock()
		while true do
			local a = math.clamp((os.clock() - t0) / flight, 0, 1)
			local e = 1 - (1 - a) ^ 2
			rocket.CFrame = CFrame.lookAt(from:Lerp(top, e), top) * CFrame.Angles(math.rad(-90), 0, 0)
			if a >= 1 then
				break
			end
			RunService.RenderStepped:Wait()
		end
		rocket:Destroy()
		local second = FIREWORK_COLORS[math.random(#FIREWORK_COLORS)]
		FX.burst(top, color, 60, 34, { size = 0.9, life = 1.1, gravity = V(0, -12, 0), drag = 1.2, light = 1, texture = "rbxasset://textures/particles/sparkles_main.dds" })
		FX.burst(top, second, 30, 20, { size = 0.6, life = 1.3, gravity = V(0, -10, 0), drag = 1.4, light = 1 })
		local flash = Instance.new("Part")
		flash.Anchored = true
		flash.CanCollide = false
		flash.CanQuery = false
		flash.Transparency = 1
		flash.Size = V(1, 1, 1)
		flash.Position = top
		flash.Parent = folder
		local light = Instance.new("PointLight")
		light.Color = color
		light.Range = 60
		light.Brightness = 4
		light.Parent = flash
		TweenService:Create(light, TweenInfo.new(0.8), { Brightness = 0 }):Play()
		Debris:AddItem(flash, 0.9)
		Sound.at("Firework", top, 0.35, Sound.vary(1, 0.12), 500, 0.1)
	end)
end

local function lobbyFireworks(count)
	for i = 1, count do
		task.delay((i - 1) * 0.35, function()
			local a = math.random() * math.pi * 2
			local r = 60 + math.random() * 40
			WorldFX.firework(V(math.cos(a) * r, 2, math.sin(a) * r), 45 + math.random() * 30)
		end)
	end
end

----------------------------------------------------------------------
function WorldFX.init()
	folder = Instance.new("Folder")
	folder.Name = "WorldFX"
	folder.Parent = workspace

	for _, kind in { "Spin", "SpinModel", "Orbit", "Bob", "SpinRing", "Pulse", "Mover", "DanceTile", "Flicker" } do
		for _, inst in CollectionService:GetTagged(kind) do
			register(kind, inst)
		end
		CollectionService:GetInstanceAddedSignal(kind):Connect(function(inst)
			task.defer(register, kind, inst)
		end)
	end
	for _, p in CollectionService:GetTagged("Bounce") do
		hookBounce(p)
	end
	CollectionService:GetInstanceAddedSignal("Bounce"):Connect(hookBounce)
	for _, d in CollectionService:GetTagged("MapPortal") do
		hookPortal(d)
	end
	CollectionService:GetInstanceAddedSignal("MapPortal"):Connect(function(d)
		task.defer(hookPortal, d)
	end)
	for _, m in CollectionService:GetTagged("Enemy") do
		hookEnemy(m)
	end
	CollectionService:GetInstanceAddedSignal("Enemy"):Connect(hookEnemy)
	local function hookPet(m)
		task.defer(function()
			if m:IsA("Model") then
				Animator.track(m, 0)
			end
		end)
	end
	for _, m in CollectionService:GetTagged("LobbyPet") do
		hookPet(m)
	end
	CollectionService:GetInstanceAddedSignal("LobbyPet"):Connect(hookPet)

	State.DataChanged:Connect(function()
		for disk, info in portals do
			if disk.Parent then
				refreshPortal(disk, info)
			end
		end
	end)
	State.InMatchChanged:Connect(function()
		task.delay(0.3, refreshLook)
	end)
	State.MatchChanged:Connect(function(m)
		if m and m.map and currentLook ~= m.map then
			applyLook(m.map)
		end
	end)

	Net.get("FX").OnClientEvent:Connect(function(kind, a)
		if kind == "Fireworks" and not State.inMatch then
			lobbyFireworks(math.clamp(tonumber(a) or 4, 1, 12))
		end
	end)

	RunService.RenderStepped:Connect(stepMotion)
end

function WorldFX.start()
	task.wait(2)
	refreshLook()
	-- ambient fireworks over the plaza + the pet zombie lunging at the bars
	while true do
		task.wait(6 + math.random() * 7)
		if not State.inMatch then
			lobbyFireworks(math.random(1, 3))
			for _, pet in CollectionService:GetTagged("LobbyPet") do
				Animator.attack(pet)
			end
		end
	end
end

return WorldFX
