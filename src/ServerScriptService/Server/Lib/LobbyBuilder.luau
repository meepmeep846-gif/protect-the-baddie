-- LobbyBuilder: BADDIE PLAZA. A round neon plaza with a station for every system:
--   N  the Baddie's stage + the giant title sign      W  5 MAP PORTALS (one per arena theme)
--   E  ARMORY + WEAPON FORGE (upgrades, evolution)    NE POWER STUDIO (abilities)
--   NW BADDIE BOUTIQUE (outfits)                      SE GLAM GACHA (crates)
--   SW REBIRTH ALTAR                                  S  spawn, daily chest, quests, trophies,
--   and the SKY RUNWAY obby (daily gem chest at the top), 4 leaderboards, a pet zombie,
--   a fountain, balloons and floating crystals. Client-side motion uses CollectionService tags:
--   Spin / Orbit / Bob / SpinRing / Mover / Bounce / MapPortal / DanceTile / LobbyPet.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Models = require(Shared.Models)
local WeaponModels = require(Shared.WeaponModels)
local K = require(script.Parent.BuildKit)

local LobbyBuilder = {}

local V, rgb, C, NEON = K.V, K.rgb, K.C, K.NEON
local CENTER = V(0, 0, 0)
local DARKP = rgb(60, 30, 100)
local METAL = Enum.Material.Metal

local function facing(pos, target)
	target = target or CENTER
	return CFrame.lookAt(pos, V(target.X, pos.Y, target.Z))
end

local function polar(angleDeg, radius, y)
	local a = math.rad(angleDeg)
	return V(math.cos(a) * radius, y or 0, math.sin(a) * radius)
end

----------------------------------------------------------------------
-- ground
----------------------------------------------------------------------
local function ground(lobby)
	K.disk(lobby, "Grass", 132, 4, V(0, -4, 0), rgb(120, 205, 120), Enum.Material.Grass)
	K.disk(lobby, "GrassRim", 134, 3.4, V(0, -4.5, 0), C.Cyan, NEON)
	K.disk(lobby, "Curb", 93.5, 4.3, V(0, -4.2, 0), rgb(255, 240, 250), Enum.Material.Marble)
	K.disk(lobby, "Floor", 92, 4.4, V(0, -4.4 + 0.02, 0), rgb(246, 226, 246), Enum.Material.Marble)
	K.disk(lobby, "RimGlow", 92.6, 0.15, V(0, 0.02, 0), C.Pink, NEON, { canCollide = false })
	K.disk(lobby, "RimInner", 91.8, 0.17, V(0, 0.03, 0), rgb(246, 226, 246), Enum.Material.Marble, { canCollide = false })
	-- mosaic rings
	K.disk(lobby, "Band1", 62, 0.18, V(0, 0.04, 0), rgb(255, 196, 228), Enum.Material.Marble, { canCollide = false })
	K.disk(lobby, "Band1Glow", 60.8, 0.19, V(0, 0.05, 0), C.Cyan, NEON, { canCollide = false })
	K.disk(lobby, "Band1In", 60.2, 0.2, V(0, 0.06, 0), rgb(246, 226, 246), Enum.Material.Marble, { canCollide = false })
	K.disk(lobby, "Band2", 26, 0.21, V(0, 0.07, 0), rgb(255, 196, 228), Enum.Material.Marble, { canCollide = false })
	K.disk(lobby, "Band2In", 24.8, 0.22, V(0, 0.08, 0), rgb(250, 238, 250), Enum.Material.Marble, { canCollide = false })
	-- spokes from the middle to every station
	for _, angle in { -135, -90, -45, 0, 45, 135, 180 } do
		local inner, outer = 25, 66
		local mid = polar(angle, (inner + outer) / 2, 0.12)
		K.part(lobby, "Spoke", V(9, 0.1, outer - inner), facing(mid), rgb(235, 170, 215), Enum.Material.Slate, { canCollide = false })
		K.part(lobby, "SpokeEdgeL", V(0.3, 0.12, outer - inner), facing(mid) * CFrame.new(-4.6, 0, 0), C.Pink, NEON, { canCollide = false })
		K.part(lobby, "SpokeEdgeR", V(0.3, 0.12, outer - inner), facing(mid) * CFrame.new(4.6, 0, 0), C.Pink, NEON, { canCollide = false })
	end
	-- invisible boundary
	K.ringWalls(lobby, CENTER, 128, 80, 2, 40, C.White, nil, false)
end

----------------------------------------------------------------------
-- spawn + fountain
----------------------------------------------------------------------
local function spawnArea(lobby, info)
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "LobbySpawn"
	spawn.Size = V(12, 1, 12)
	spawn.CFrame = CFrame.new(0, 0.55, 30)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Color = C.Pink
	spawn.Material = NEON
	spawn.TopSurface = Enum.SurfaceType.Smooth
	spawn.Parent = lobby
	info.spawn = spawn
	K.disk(lobby, "SpawnRing", 8.4, 0.5, V(0, 0, 30), rgb(255, 245, 252), Enum.Material.Marble)
	-- balloon bunches either side of the spawn
	for _, side in { -1, 1 } do
		local post = V(side * 11, 0, 30)
		K.part(lobby, "BalloonPost", V(0.6, 3, 0.6), CFrame.new(post + V(0, 1.5, 0)), C.White, METAL)
		for i = 1, 5 do
			local color = ({ C.Pink, C.Cyan, C.Yellow, C.Purple, C.Green })[i]
			local top = post + V(math.cos(i * 1.3) * 1.8, 9 + (i % 3) * 1.4, math.sin(i * 1.3) * 1.8)
			K.beam(lobby, "String", post + V(0, 3, 0), top - V(0, 1.2, 0), 0.06, C.White, nil, { canCollide = false })
			local b = K.part(lobby, "Balloon", V(2.2, 2.7, 2.2), CFrame.new(top), color, Enum.Material.SmoothPlastic, { shape = K.BALL, reflectance = 0.15, canCollide = false })
			b:SetAttribute("BobAmp", 0.35)
			b:SetAttribute("BobSpeed", 1.2 + i * 0.15)
			K.tag(b, "Bob")
		end
	end
end

local function fountain(lobby)
	local o = V(0, 0, -8)
	K.disk(lobby, "FountainBase", 10, 1.6, o, rgb(255, 240, 250), Enum.Material.Marble)
	K.disk(lobby, "FountainRim", 10.3, 0.3, o + V(0, 1.6, 0), C.Pink, NEON)
	K.disk(lobby, "FountainWater", 9.2, 0.2, o + V(0, 1.55, 0), rgb(120, 220, 255), Enum.Material.Glass, { transparency = 0.35, canCollide = false })
	K.disk(lobby, "FountainTier", 4, 4, o + V(0, 1.6, 0), rgb(255, 225, 245), Enum.Material.Marble)
	K.disk(lobby, "FountainBowl", 5.2, 0.8, o + V(0, 5.6, 0), rgb(255, 240, 250), Enum.Material.Marble)
	K.disk(lobby, "FountainWater2", 4.6, 0.15, o + V(0, 6.3, 0), rgb(120, 220, 255), Enum.Material.Glass, { transparency = 0.3, canCollide = false })
	K.disk(lobby, "FountainTop", 1, 3.2, o + V(0, 6.4, 0), rgb(255, 225, 245), Enum.Material.Marble)
	local crown = K.ball(lobby, "FountainGem", 2.2, o + V(0, 10.6, 0), C.Pink, NEON)
	crown:SetAttribute("SpinSpeed", 1.2)
	K.tag(crown, "Spin")
	K.light(crown, C.Pink, 18, 1.5)
	-- water spray
	local att = Instance.new("Attachment")
	att.Position = V(0, 1.2, 0)
	att.Parent = crown
	local spray = Instance.new("ParticleEmitter")
	spray.Color = ColorSequence.new(rgb(200, 240, 255), rgb(150, 220, 255))
	spray.LightEmission = 0.3
	spray.Transparency = NumberSequence.new(0.2, 1)
	spray.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0.15) })
	spray.Speed = NumberRange.new(10, 13)
	spray.SpreadAngle = Vector2.new(22, 22)
	spray.Acceleration = V(0, -32, 0)
	spray.Lifetime = NumberRange.new(0.8, 1)
	spray.Rate = 60
	spray.Parent = att
end

----------------------------------------------------------------------
-- stage, Baddie, title sign
----------------------------------------------------------------------
local function stage(lobby, info)
	-- giant title sign (kept at its old spot: the intro cutscene flies to it)
	K.part(lobby, "SignPillarL", V(3, 32, 3), CFrame.new(-38, 16, -80), DARKP, METAL)
	K.part(lobby, "SignPillarR", V(3, 32, 3), CFrame.new(38, 16, -80), DARKP, METAL)
	K.part(lobby, "SignGlow", V(84, 22, 1), CFrame.new(0, 40, -80.8), C.Pink, NEON)
	local sign = K.part(lobby, "Sign", V(80, 18, 2), CFrame.new(0, 40, -80), C.Dark)
	local sg = K.surfaceGui(sign, Enum.NormalId.Back, 20)
	local title = K.textLabel(sg, Config.GameName, UDim2.fromScale(0.94, 0.62), UDim2.fromScale(0.03, 0.06), C.White, Enum.Font.LuckiestGuy)
	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new(C.Pink, C.Cyan)
	grad.Parent = title
	K.textLabel(sg, Config.Subtitle, UDim2.fromScale(0.8, 0.25), UDim2.fromScale(0.1, 0.7), C.Yellow, Enum.Font.LuckiestGuy)
	for _, x in { -38, 38 } do
		local cap = K.ball(lobby, "SignCap", 4, V(x, 33.5, -80), C.Cyan, NEON)
		K.light(cap, C.Cyan, 20, 1.2)
	end

	-- stage
	K.disk(lobby, "StageStep", 10, 1, V(0, 0, -55), rgb(255, 210, 235), Enum.Material.Marble)
	K.disk(lobby, "StatueBase", 8, 4, V(0, 0, -55), rgb(255, 225, 245), Enum.Material.Marble)
	K.disk(lobby, "StatueRim", 8.4, 0.6, V(0, 3.7, -55), C.Yellow, NEON)
	K.ball(lobby, "StageLightL", 1, V(-7.5, 4.6, -49), C.Pink, NEON)
	K.ball(lobby, "StageLightR", 1, V(7.5, 4.6, -49), C.Cyan, NEON)
	local statue = Models.baddie(3.4)
	statue.Name = "LobbyBaddie"
	statue:PivotTo(CFrame.new(0, 4.3 + 0.34, -55) * CFrame.Angles(0, math.pi, 0))
	statue.Parent = lobby
	CollectionService:AddTag(statue, "LobbyBaddie")
	local plaque = K.part(lobby, "Plaque", V(14, 2.6, 0.6), CFrame.new(0, 2.2, -46.9), C.Dark)
	K.textLabel(K.surfaceGui(plaque, Enum.NormalId.Back, 30), "PROTECT HER AT ALL COSTS", UDim2.fromScale(0.96, 0.8), UDim2.fromScale(0.02, 0.1), C.Yellow, Enum.Font.LuckiestGuy)

	-- catwalk toward the fountain
	K.part(lobby, "Catwalk", V(7, 0.5, 26), CFrame.new(0, 0.25, -33), rgb(255, 255, 255), Enum.Material.Marble)
	for _, x in { -3.6, 3.6 } do
		K.part(lobby, "CatwalkEdge", V(0.3, 0.55, 26), CFrame.new(x, 0.28, -33), C.Pink, NEON, { canCollide = false })
		for i = 0, 5 do
			local bulb = K.ball(lobby, "CatwalkBulb", 0.6, V(x, 0.8, -45 + i * 4.8), C.White, NEON, { canCollide = false })
			bulb.CastShadow = false
		end
	end

	-- speaker towers + spotlights
	for _, side in { -1, 1 } do
		local base = V(side * 15, 0, -60)
		K.part(lobby, "Speaker", V(5, 12, 4), CFrame.new(base + V(0, 6, 0)), rgb(25, 20, 35), Enum.Material.SmoothPlastic)
		for i, y in { 3, 7.5 } do
			local cone = K.part(lobby, "SpeakerCone", V(0.4, 3.2 - i * 0.4, 3.2 - i * 0.4), CFrame.new(base + V(0, y, 2.05)) * K.ROT_FWD, if side < 0 then C.Pink else C.Cyan, NEON, { shape = K.CYL, canCollide = false })
			cone:SetAttribute("PulseScale", 0.12)
			K.tag(cone, "Pulse")
		end
		local lampPos = base + V(-side * 2, 13.5, 1)
		local head = K.part(lobby, "Spot", V(1.6, 1.6, 2.4), CFrame.lookAt(lampPos, V(0, 8, -55)), rgb(40, 40, 50), METAL)
		local spot = Instance.new("SpotLight")
		spot.Color = if side < 0 then C.Pink else C.Cyan
		spot.Range = 40
		spot.Angle = 35
		spot.Brightness = 3
		spot.Face = Enum.NormalId.Front
		spot.Parent = head
	end
end

----------------------------------------------------------------------
-- WEST: the map portals
----------------------------------------------------------------------
local function mapPortals(lobby, info)
	local model = K.model(lobby, "MapPortals")
	local ids = Util.sortedKeys(Config.Maps)
	local n = #ids
	for i, mapId in ids do
		local def = Config.Maps[mapId]
		local angle = 180 + (i - (n + 1) / 2) * 16
		local pos = polar(angle, 76)
		local cf = facing(pos)
		local portal = K.model(model, "Portal_" .. mapId)
		K.part(portal, "Base", V(17, 1, 9), cf * CFrame.new(0, 0.5, 0), DARKP, METAL)
		K.part(portal, "BaseGlow", V(17.2, 0.3, 0.4), cf * CFrame.new(0, 1, -4.4), def.Color, NEON, { canCollide = false })
		for _, side in { -1, 1 } do
			K.part(portal, "Pillar", V(2, 19, 2), cf * CFrame.new(side * 8.6, 10, 0), rgb(35, 25, 55), METAL)
			K.ball(portal, "PillarCap", 2.6, (cf * CFrame.new(side * 8.6, 20.2, 0)).Position, def.Color, NEON)
		end
		local ringCf = cf * CFrame.new(0, 10.5, 0)
		K.arch(portal, ringCf, 7.6, 22, def.Color, rgb(255, 255, 255), 1.2)
		local disk = K.part(portal, "Disk", V(0.4, 14.4, 14.4), ringCf * K.ROT_FWD, def.Color, NEON, { shape = K.CYL, transparency = 0.45, canCollide = false })
		disk:SetAttribute("MapId", mapId)
		disk:SetAttribute("Level", def.Level)
		K.tag(disk, "MapPortal")
		if mapId == Config.DefaultMap then
			K.tag(disk, "PortalDisk") -- the intro cutscene flies past this one
		end
		local swirl = Instance.new("ParticleEmitter")
		swirl.Color = ColorSequence.new(def.Color, C.White)
		swirl.LightEmission = 1
		swirl.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.8), NumberSequenceKeypoint.new(1, 0) })
		swirl.Transparency = NumberSequence.new(0.2, 1)
		swirl.Speed = NumberRange.new(2, 5)
		swirl.Lifetime = NumberRange.new(0.8, 1.6)
		swirl.Rate = 20
		swirl.RotSpeed = NumberRange.new(-180, 180)
		swirl.SpreadAngle = Vector2.new(180, 180)
		swirl.Parent = disk
		local nameSign = K.part(portal, "NameSign", V(15, 3, 0.5), cf * CFrame.new(0, 22.4, 0), C.Dark)
		K.part(portal, "NameGlow", V(15.6, 3.6, 0.3), cf * CFrame.new(0, 22.4, 0.3), def.Color, NEON)
		local g = K.surfaceGui(nameSign, Enum.NormalId.Front, 30)
		K.textLabel(g, def.Name, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), C.White, Enum.Font.LuckiestGuy, def.Color:Lerp(Color3.new(0, 0, 0), 0.6))
		local lvSign = K.part(portal, "LevelSign", V(6, 1.6, 0.4), cf * CFrame.new(0, 2.6, -3.6), C.Dark)
		K.textLabel(K.surfaceGui(lvSign, Enum.NormalId.Front, 30), if def.Level <= 1 then "OPEN" else `LV {def.Level}+`, UDim2.fromScale(0.9, 0.8), UDim2.fromScale(0.05, 0.1), C.Yellow, Enum.Font.LuckiestGuy)
		K.station(portal, cf * CFrame.new(0, 3, -4.5), "Play", def.Name, "Squad", { Map = mapId })
	end
	-- header
	local header = K.part(model, "Header", V(44, 6, 1), facing(V(-96, 31, 0)) * CFrame.new(0, 0, 0), C.Dark)
	K.part(model, "HeaderGlow", V(45.5, 7.5, 0.4), facing(V(-96, 31, 0)) * CFrame.new(0, 0, 0.6), C.Pink, NEON)
	K.textLabel(K.surfaceGui(header, Enum.NormalId.Front, 20), "CHOOSE YOUR ARENA", UDim2.fromScale(0.94, 0.84), UDim2.fromScale(0.03, 0.08), C.Yellow, Enum.Font.LuckiestGuy)
	for _, z in { -20, 20 } do
		K.part(model, "HeaderLeg", V(1.5, 28, 1.5), CFrame.new(-96.5, 14, z), DARKP, METAL)
	end
end

----------------------------------------------------------------------
-- EAST: armory + weapon forge
----------------------------------------------------------------------
local function weaponDisplay(parent, weaponId, cf, evolved)
	local ok, tool = pcall(WeaponModels.tool, weaponId, { evolved = evolved })
	if not ok then
		return
	end
	local display = Instance.new("Model")
	display.Name = "Display_" .. weaponId
	for _, d in tool:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
		elseif d:IsA("Trail") then
			d.Enabled = false
		end
	end
	for _, d in tool:GetChildren() do
		if d:IsA("BasePart") then
			d.Parent = display
		end
	end
	display.PrimaryPart = display:FindFirstChild("Handle")
	display:PivotTo(cf)
	display.Parent = parent
	tool:Destroy()
	return display
end

local function armory(lobby)
	local pos = V(78, 0, -15)
	local cf = facing(pos)
	local m = K.model(lobby, "Armory")
	K.part(m, "Floor", V(26, 0.6, 16), cf * CFrame.new(0, 0.3, 0), rgb(60, 45, 85), Enum.Material.DiamondPlate)
	K.part(m, "BackWall", V(26, 15, 1), cf * CFrame.new(0, 7.5, 7.6), rgb(90, 50, 150))
	for _, side in { -1, 1 } do
		K.part(m, "SideWall", V(1, 15, 16), cf * CFrame.new(side * 12.6, 7.5, 0), rgb(80, 45, 135))
		K.part(m, "SideTrim", V(1.3, 0.5, 16.2), cf * CFrame.new(side * 12.6, 15, 0), C.Pink, NEON)
	end
	K.part(m, "Roof", V(28, 1, 18.5), cf * CFrame.new(0, 15.5, 0.4), rgb(35, 25, 55))
	K.part(m, "RoofTrim", V(28.2, 0.5, 0.5), cf * CFrame.new(0, 15.5, -8.9), C.Cyan, NEON)
	for i = 0, 9 do
		K.part(m, "Awning", V(2.75, 0.5, 6), cf * CFrame.new(-12.4 + i * 2.75, 14, -10.4) * CFrame.Angles(math.rad(-18), 0, 0), if i % 2 == 0 then C.Pink else C.White, nil, { canCollide = false })
	end
	K.part(m, "Counter", V(20, 4, 3), cf * CFrame.new(0, 2, -4.5), rgb(255, 245, 250))
	K.part(m, "CounterTrim", V(20.3, 0.4, 3.3), cf * CFrame.new(0, 4.1, -4.5), C.Pink, NEON)
	-- the wall of guns
	local wall = { "Blaster", "RapidBlaster", "FreezeRay", "GlitterShotgun", "ZapWand", "BoomCannon", "Railgun", "DiscoMinigun" }
	for i, id in wall do
		local col = (i - 1) % 4
		local row = (i - 1) // 4
		weaponDisplay(m, id, cf * CFrame.new(-8.4 + col * 5.6, 10.6 - row * 4.2, 6.7) * CFrame.Angles(0, math.rad(90), 0))
	end
	for i, id in { "NeonKatana", "GoldenHammer" } do
		weaponDisplay(m, id, cf * CFrame.new(-6 + (i - 1) * 12, 5.5, -4.6) * CFrame.Angles(0, 0, math.rad(-15)))
	end
	K.sign(m, "Sign", V(16, 3.6, 0.6), cf * CFrame.new(0, 18.2, -7.5), "ARMORY", C.Yellow, C.Dark, Enum.NormalId.Front, C.Pink)
	K.station(m, cf * CFrame.new(0, 3, -8), "Shop", "Weapons", "Shop")
end

local function forge(lobby)
	local pos = V(78, 0, 18)
	local cf = facing(pos)
	local m = K.model(lobby, "Forge")
	K.disk(m, "Floor", 11, 0.6, pos, rgb(70, 60, 70), Enum.Material.Cobblestone)
	K.disk(m, "FloorRim", 11.3, 0.3, pos + V(0, 0.4, 0), C.Orange, NEON, { canCollide = false })
	-- furnace
	local furnace = K.part(m, "Furnace", V(10, 9, 6), cf * CFrame.new(0, 4.5, 5), rgb(60, 55, 60), Enum.Material.Slate)
	K.part(m, "FurnaceMouth", V(5, 3.6, 0.3), cf * CFrame.new(0, 3.4, 1.9), rgb(255, 120, 30), NEON)
	K.part(m, "Chimney", V(3.5, 10, 3.5), cf * CFrame.new(0, 14, 6), rgb(55, 50, 55), Enum.Material.Slate)
	local fireAtt = Instance.new("Attachment")
	fireAtt.Position = V(0, -1, -2.8)
	fireAtt.Parent = furnace
	local fire = Instance.new("Fire")
	fire.Size = 6
	fire.Heat = 6
	fire.Color = rgb(255, 140, 40)
	fire.SecondaryColor = rgb(255, 60, 30)
	fire.Parent = fireAtt
	K.light(furnace, rgb(255, 140, 40), 24, 2.5)
	-- anvil + hammer
	local anvilCf = cf * CFrame.new(0, 0, -3)
	K.part(m, "AnvilFoot", V(3, 1, 2), anvilCf * CFrame.new(0, 0.9, 0), rgb(50, 50, 60), METAL)
	K.part(m, "AnvilNeck", V(1.6, 1.6, 1.2), anvilCf * CFrame.new(0, 2.2, 0), rgb(60, 60, 70), METAL)
	local anvilTop = K.part(m, "AnvilTop", V(4.4, 1, 1.8), anvilCf * CFrame.new(0, 3.5, 0), rgb(75, 75, 90), METAL)
	K.part(m, "AnvilHorn", V(1.6, 0.7, 1), anvilCf * CFrame.new(-2.9, 3.6, 0) * CFrame.Angles(0, 0, math.rad(10)), rgb(75, 75, 90), METAL)
	K.part(m, "HammerHandle", V(0.35, 0.35, 3.2), anvilCf * CFrame.new(1, 4.2, 0.2) * CFrame.Angles(0, math.rad(30), 0), rgb(130, 90, 50), Enum.Material.Wood)
	K.part(m, "HammerHead", V(1.4, 0.9, 0.9), anvilCf * CFrame.new(0.3, 4.3, -1.1) * CFrame.Angles(0, math.rad(30), 0), C.Yellow, METAL)
	local sparkAtt = Instance.new("Attachment")
	sparkAtt.Position = V(0, 0.6, 0)
	sparkAtt.Parent = anvilTop
	local sparks = Instance.new("ParticleEmitter")
	sparks.Color = ColorSequence.new(rgb(255, 230, 120), rgb(255, 120, 30))
	sparks.LightEmission = 1
	sparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) })
	sparks.Speed = NumberRange.new(8, 14)
	sparks.SpreadAngle = Vector2.new(50, 50)
	sparks.Acceleration = V(0, -40, 0)
	sparks.Lifetime = NumberRange.new(0.4, 0.8)
	sparks.Rate = 12
	sparks.Parent = sparkAtt
	-- an evolved weapon floating over the anvil, slowly spinning
	local evo = weaponDisplay(m, "Railgun", anvilCf * CFrame.new(0, 7.5, 0), true)
	if evo and evo.PrimaryPart then
		evo.PrimaryPart:SetAttribute("SpinSpeed", 0.8)
		K.tag(evo, "SpinModel")
		K.sparkles(evo.PrimaryPart, C.Yellow, 6, 0.5)
	end
	K.sign(m, "Sign", V(14, 3, 0.6), cf * CFrame.new(0, 11.5, 1.8), "WEAPON FORGE", C.Orange, C.Dark, Enum.NormalId.Front, C.Orange)
	K.billboard(anvilTop, "UPGRADE + EVOLVE", C.Yellow, 6.5, UDim2.fromScale(13, 2.6), 90)
	K.station(m, cf * CFrame.new(0, 3, -6.5), "Upgrade", "Weapon Forge", "Forge")
end

----------------------------------------------------------------------
-- NE: power studio (abilities)
----------------------------------------------------------------------
local function powerStudio(lobby)
	local pos = V(50, 0, -50)
	local cf = facing(pos)
	local m = K.model(lobby, "PowerStudio")
	K.disk(m, "Base", 12, 1, pos, rgb(235, 245, 255), Enum.Material.Marble)
	K.disk(m, "BaseRim", 12.4, 0.4, pos + V(0, 0.8, 0), C.Cyan, NEON)
	K.disk(m, "Pad", 5, 0.3, pos + V(0, 1, 0), C.Purple, NEON)
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2 + math.pi / 6
		local p = pos + V(math.cos(a) * 10, 0, math.sin(a) * 10)
		K.part(m, "Pillar", V(1.6, 13, 1.6), CFrame.new(p + V(0, 7, 0)), rgb(250, 250, 255), Enum.Material.Marble)
		K.ball(m, "PillarOrb", 2, p + V(0, 14.3, 0), if i % 2 == 0 then C.Cyan else C.Purple, NEON)
	end
	local halo = K.model(m, "Halo")
	K.arch(halo, CFrame.new(pos + V(0, 15.5, 0)) * CFrame.Angles(math.rad(90), 0, 0), 10, 28, C.Cyan, C.Purple, 0.8)
	-- ability orbs orbiting the middle
	local colors = { C.Pink, C.Cyan, C.Yellow, C.Purple, C.Orange, C.Green }
	for i, color in colors do
		local orb = K.ball(m, "AbilityOrb", 1.6, pos + V(0, 6, 0), color, NEON, { canCollide = false })
		orb:SetAttribute("Center", pos + V(0, 6, 0))
		orb:SetAttribute("Radius", 4.5)
		orb:SetAttribute("Speed", 1.3)
		orb:SetAttribute("Phase", i / #colors * math.pi * 2)
		orb:SetAttribute("Wobble", 1.2)
		K.tag(orb, "Orbit")
		K.light(orb, color, 8, 1)
	end
	local core = K.part(m, "Core", V(2.6, 2.6, 2.6), CFrame.new(pos + V(0, 6, 0)) * CFrame.Angles(math.rad(45), 0, math.rad(45)), rgb(255, 255, 255), NEON, { canCollide = false })
	core:SetAttribute("SpinSpeed", 2)
	K.tag(core, "Spin")
	K.sparkles(core, C.Cyan, 10, 0.5)
	K.billboard(core, "POWER STUDIO", C.Cyan, 12, UDim2.fromScale(15, 3.4), 140)
	K.station(m, cf * CFrame.new(0, 3, -7), "Abilities", "Power Studio", "Abilities")
end

----------------------------------------------------------------------
-- NW: boutique (outfits)
----------------------------------------------------------------------
local function boutique(lobby)
	local pos = V(-50, 0, -50)
	local cf = facing(pos)
	local m = K.model(lobby, "Boutique")
	K.disk(m, "Rug", 9, 0.25, pos, C.Pink, Enum.Material.Fabric)
	K.disk(m, "RugRim", 9.4, 0.2, pos, C.Yellow, NEON, { canCollide = false })
	K.part(m, "BackWall", V(18, 13, 1), cf * CFrame.new(0, 6.5, 7), rgb(255, 230, 245))
	K.part(m, "BackTrim", V(18.4, 0.5, 1.3), cf * CFrame.new(0, 13, 7), C.Pink, NEON)
	K.part(m, "MirrorFrame", V(5.4, 9.4, 0.6), cf * CFrame.new(0, 5.6, 6.2), C.Yellow, METAL)
	K.part(m, "Mirror", V(4.6, 8.6, 0.2), cf * CFrame.new(0, 5.6, 5.8), rgb(210, 235, 255), Enum.Material.Glass, { transparency = 0.1, reflectance = 0.4 })
	for i = 0, 6 do
		K.ball(m, "MirrorBulb", 0.55, (cf * CFrame.new(-2.7 + i * 0.9, 10.6, 5.9)).Position, C.White, NEON)
	end
	for _, side in { -1, 1 } do
		local rack = cf * CFrame.new(side * 6.5, 0, 2)
		K.part(m, "RackBar", V(0.3, 0.3, 6), rack * CFrame.new(0, 6, 0), DARKP, METAL)
		K.part(m, "RackLegA", V(0.3, 6, 0.3), rack * CFrame.new(0, 3, -3), DARKP, METAL)
		K.part(m, "RackLegB", V(0.3, 6, 0.3), rack * CFrame.new(0, 3, 3), DARKP, METAL)
		for i, color in { C.Pink, C.Cyan, C.Yellow, C.Purple, rgb(30, 25, 35) } do
			K.part(m, "Garment", V(0.4, 2.6, 1.0), rack * CFrame.new(0, 4.5, -2.5 + i * 0.95), color, Enum.Material.Fabric, { canCollide = false })
		end
	end
	-- a mannequin in the window
	local man = cf * CFrame.new(0, 0, -2)
	K.disk(m, "Plinth", 1.6, 0.6, man.Position, C.White, Enum.Material.Marble)
	K.part(m, "Body", V(1.6, 2.6, 0.9), man * CFrame.new(0, 2.6, 0), C.Pink, Enum.Material.Fabric)
	K.part(m, "Skirt", V(2, 1.4, 1.2), man * CFrame.new(0, 1.3, 0), C.Purple, Enum.Material.Fabric)
	K.ball(m, "Head", 1.3, (man * CFrame.new(0, 4.6, 0)).Position, rgb(245, 240, 240))
	K.sign(m, "Sign", V(14, 2.6, 0.5), cf * CFrame.new(0, 14.8, 7), "BADDIE BOUTIQUE", C.Pink, C.Dark, Enum.NormalId.Front)
	K.station(m, cf * CFrame.new(0, 3, -4), "Open", "Baddie Outfits", "Outfits")
end

----------------------------------------------------------------------
-- SE: glam gacha (crates)
----------------------------------------------------------------------
local function gacha(lobby)
	local pos = V(50, 0, 50)
	local cf = facing(pos)
	local m = K.model(lobby, "GlamGacha")
	K.disk(m, "Base", 11, 0.6, pos, rgb(255, 235, 250), Enum.Material.Marble)
	K.disk(m, "BaseRim", 11.3, 0.3, pos + V(0, 0.4, 0), C.Purple, NEON, { canCollide = false })
	local body = cf * CFrame.new(0, 0, 2)
	K.part(m, "Machine", V(9, 7, 8), body * CFrame.new(0, 3.5, 0), C.Pink)
	K.part(m, "MachineTrim", V(9.3, 0.5, 8.3), body * CFrame.new(0, 7.1, 0), C.Yellow, NEON)
	K.part(m, "Chute", V(3, 2.4, 0.5), body * CFrame.new(-2, 2, -4.1), rgb(40, 30, 50))
	K.part(m, "Slot", V(1.4, 0.4, 0.3), body * CFrame.new(2.4, 4.8, -4.05), C.Yellow, NEON)
	local knob = K.part(m, "Knob", V(0.8, 2.6, 2.6), body * CFrame.new(2.4, 3, -4.2) * K.ROT_FWD, rgb(255, 255, 255), nil, { shape = K.CYL })
	knob:SetAttribute("SpinSpeed", 0.6)
	local domePos = (body * CFrame.new(0, 12, 0)).Position
	K.ball(m, "Dome", 10, domePos, rgb(220, 240, 255), Enum.Material.Glass, { transparency = 0.55 })
	for i = 1, 14 do
		local a = i * 2.4
		local r = 1 + (i % 4) * 0.8
		local p = domePos + V(math.cos(a) * r, -2.6 + (i % 5) * 0.8, math.sin(a) * r)
		K.ball(m, "Capsule", 1.6, p, ({ C.Pink, C.Cyan, C.Yellow, C.Purple, C.Green })[(i % 5) + 1], NEON, { canCollide = false })
	end
	K.part(m, "DomeCap", V(1, 3, 3), CFrame.new(domePos + V(0, 5.2, 0)) * K.ROT_UP, C.Yellow, METAL, { shape = K.CYL })
	-- the three crates hovering on pedestals
	for i, crateId in Util.sortedKeys(Config.Crates) do
		local def = Config.Crates[crateId]
		local x = (i - 2) * 6.5
		local ped = cf * CFrame.new(x, 0, -6.5)
		K.disk(m, "Pedestal", 1.6, 2, ped.Position, rgb(255, 255, 255), Enum.Material.Marble)
		K.disk(m, "PedestalGlow", 1.7, 0.25, ped.Position + V(0, 2, 0), def.Color, NEON)
		local crate = K.model(m, "Crate_" .. crateId)
		local center = ped.Position + V(0, 4, 0)
		local box = K.part(crate, "Box", V(2.6, 2.6, 2.6), CFrame.new(center), def.Color:Lerp(Color3.new(1, 1, 1), 0.15), Enum.Material.SmoothPlastic, { canCollide = false })
		for _, e in { V(1, 1, 0), V(-1, 1, 0), V(1, -1, 0), V(-1, -1, 0) } do
			K.part(crate, "EdgeZ", V(0.3, 0.3, 2.7), CFrame.new(center + e * 1.3), C.White, NEON, { canCollide = false })
		end
		for _, e in { V(0, 1, 1), V(0, -1, 1), V(0, 1, -1), V(0, -1, -1) } do
			K.part(crate, "EdgeX", V(2.7, 0.3, 0.3), CFrame.new(center + e * 1.3), C.White, NEON, { canCollide = false })
		end
		K.part(crate, "Ribbon", V(0.5, 2.7, 2.7), CFrame.new(center), C.Yellow, NEON, { canCollide = false })
		crate.PrimaryPart = box
		box:SetAttribute("SpinSpeed", 0.9 + i * 0.2)
		box:SetAttribute("BobAmp", 0.4)
		K.tag(crate, "SpinModel")
		K.sparkles(box, def.Color, 4 + i * 3, 0.5)
		K.light(box, def.Color, 10, 1)
	end
	K.billboard(m:FindFirstChild("DomeCap") :: BasePart, "GLAM GACHA", C.Pink, 4, UDim2.fromScale(14, 3.4), 140)
	K.station(m, cf * CFrame.new(0, 3, -9), "Open", "Crates", "Crates")
end

----------------------------------------------------------------------
-- SW: rebirth altar
----------------------------------------------------------------------
local function rebirthAltar(lobby)
	local pos = V(-50, 0, 50)
	local cf = facing(pos)
	local m = K.model(lobby, "RebirthAltar")
	local gold = rgb(255, 200, 60)
	K.disk(m, "Tier1", 11, 1, pos, rgb(60, 40, 70), Enum.Material.Slate)
	K.disk(m, "Tier1Rim", 11.3, 0.3, pos + V(0, 0.8, 0), C.Orange, NEON, { canCollide = false })
	K.disk(m, "Tier2", 8, 1, pos + V(0, 1, 0), rgb(75, 50, 85), Enum.Material.Slate)
	K.disk(m, "Tier2Rim", 8.3, 0.3, pos + V(0, 1.8, 0), gold, NEON, { canCollide = false })
	K.disk(m, "Tier3", 5, 1, pos + V(0, 2, 0), rgb(90, 60, 100), Enum.Material.Slate)
	K.disk(m, "Pad", 3.6, 0.2, pos + V(0, 3, 0), C.Orange, NEON)
	for i = 0, 3 do
		local a = i / 4 * math.pi * 2 + math.pi / 4
		local p = pos + V(math.cos(a) * 9.5, 1, math.sin(a) * 9.5)
		K.part(m, "Obelisk", V(1.6, 9, 1.6), CFrame.new(p + V(0, 4.5, 0)), rgb(50, 35, 60), Enum.Material.Slate)
		local flame = K.ball(m, "Flame", 1.4, p + V(0, 9.8, 0), C.Orange, NEON, { canCollide = false })
		local fire = Instance.new("Fire")
		fire.Size = 3
		fire.Heat = 4
		fire.Color = rgb(255, 140, 40)
		fire.SecondaryColor = gold
		fire.Parent = flame
	end
	local center = pos + V(0, 9, 0)
	local crystal = K.part(m, "PhoenixCrystal", V(2.6, 4.4, 2.6), CFrame.new(center), C.Orange, NEON, { canCollide = false })
	crystal:SetAttribute("SpinSpeed", 1.4)
	crystal:SetAttribute("BobAmp", 0.6)
	K.tag(crystal, "Spin")
	K.light(crystal, C.Orange, 20, 2)
	K.sparkles(crystal, gold, 12, 0.7)
	for i, r in { 4.2, 5.4, 6.6 } do
		local ring = K.model(m, "Halo" .. i)
		K.arch(ring, CFrame.new(center), r, 18 + i * 4, if i % 2 == 0 then gold else C.Orange, C.Yellow, 0.35)
		ring:SetAttribute("Center", center)
		ring:SetAttribute("Axis", ({ V(1, 0, 0), V(0, 0, 1), V(1, 0, 1).Unit })[i])
		ring:SetAttribute("SpinSpeed", 0.8 + i * 0.35)
		K.tag(ring, "SpinRing")
	end
	K.billboard(crystal, "REBIRTH ALTAR", C.Orange, 7, UDim2.fromScale(15, 3.4), 140)
	K.station(m, cf * CFrame.new(0, 4, -5), "Rebirth", "Rebirth Altar", "Rebirth")
end

----------------------------------------------------------------------
-- S: daily chest, quest board, trophy hall
----------------------------------------------------------------------
local function nearSpawn(lobby)
	local spawnPos = V(0, 0, 30)
	-- daily chest
	local chestCf = facing(V(-18, 0, 36), spawnPos)
	local chest = K.model(lobby, "DailyChest")
	K.disk(chest, "Rug", 5, 0.2, chestCf.Position, C.Yellow, Enum.Material.Fabric)
	K.part(chest, "Box", V(6, 3.4, 4), chestCf * CFrame.new(0, 1.9, 0), rgb(150, 90, 45), Enum.Material.Wood)
	local lid = K.part(chest, "Lid", V(6.2, 1.4, 4.2), chestCf * CFrame.new(0, 4.3, 0), rgb(170, 105, 55), Enum.Material.Wood)
	CollectionService:AddTag(lid, "ChestLid")
	K.part(chest, "BandA", V(0.6, 4.9, 4.3), chestCf * CFrame.new(-2, 2.7, 0), C.Yellow, NEON)
	K.part(chest, "BandB", V(0.6, 4.9, 4.3), chestCf * CFrame.new(2, 2.7, 0), C.Yellow, NEON)
	local lock = K.part(chest, "Lock", V(1, 1.2, 0.4), chestCf * CFrame.new(0, 3.6, -2.2), C.Yellow, NEON)
	K.light(lock, C.Yellow, 14, 1)
	K.billboard(lock, "DAILY REWARD", C.Yellow, 4, UDim2.fromScale(10, 2.6))
	K.station(chest, chestCf * CFrame.new(0, 2, -3), "Claim", "Daily Reward", "Daily")

	-- quest board
	local questCf = facing(V(26, 0, 12), spawnPos)
	local quest = K.model(lobby, "QuestBoard")
	K.part(quest, "PostL", V(0.8, 10, 0.8), questCf * CFrame.new(-5.2, 5, 0), DARKP, METAL)
	K.part(quest, "PostR", V(0.8, 10, 0.8), questCf * CFrame.new(5.2, 5, 0), DARKP, METAL)
	K.part(quest, "Board", V(10, 6.5, 0.5), questCf * CFrame.new(0, 6.5, 0), rgb(150, 100, 60), Enum.Material.WoodPlanks)
	K.part(quest, "Trim", V(10.4, 0.4, 0.7), questCf * CFrame.new(0, 9.9, 0), C.Cyan, NEON)
	for i, x in { -3.3, -1.1, 1.1, 3.3 } do
		K.part(quest, "Note" .. i, V(1.9, 2.4, 0.1), questCf * CFrame.new(x, 6.5, -0.3) * CFrame.Angles(0, 0, math.rad((i - 2.5) * 4)), if i == 4 then rgb(200, 240, 255) else rgb(255, 250, 225), nil, { canCollide = false })
		K.part(quest, "Pin" .. i, V(0.3, 0.3, 0.2), questCf * CFrame.new(x, 7.6, -0.38), C.Red, NEON, { canCollide = false })
	end
	local qa = K.part(quest, "TitleAnchor", V(1, 1, 1), questCf * CFrame.new(0, 11.5, 0), C.White, nil, { transparency = 1, canCollide = false })
	K.billboard(qa, "QUESTS", C.Cyan, 0.5, UDim2.fromScale(9, 2.6))
	K.station(quest, questCf * CFrame.new(0, 2, -2), "Open", "Daily + Weekly Quests", "Quests")

	-- trophy hall (achievements)
	local trophyCf = facing(V(-26, 0, 12), spawnPos)
	local hall = K.model(lobby, "TrophyHall")
	K.disk(hall, "Plinth", 4.2, 3, trophyCf.Position, rgb(255, 255, 255), Enum.Material.Marble)
	K.disk(hall, "PlinthGlow", 4.4, 0.3, trophyCf.Position + V(0, 3, 0), C.Yellow, NEON)
	local gold = rgb(255, 200, 60)
	local base = trophyCf.Position + V(0, 3, 0)
	K.disk(hall, "TrophyFoot", 1.8, 0.8, base, gold, METAL)
	K.disk(hall, "TrophyStem", 0.5, 2.4, base + V(0, 0.8, 0), gold, METAL)
	local cup = K.part(hall, "TrophyCup", V(3.2, 3.6, 3.2), CFrame.new(base + V(0, 5, 0)), gold, METAL, { shape = K.BALL, reflectance = 0.3 })
	K.disk(hall, "TrophyRim", 1.7, 0.4, base + V(0, 6.2, 0), gold, METAL)
	for _, side in { -1, 1 } do
		local h = K.part(hall, "Handle", V(0.4, 2, 2), CFrame.new(base + V(side * 2, 5.2, 0)), gold, METAL, { shape = K.CYL })
		h.CFrame = CFrame.new(base + V(side * 2, 5.2, 0)) * CFrame.Angles(0, math.rad(90), 0)
	end
	K.sparkles(cup, C.Yellow, 8, 0.6)
	K.light(cup, C.Yellow, 14, 1)
	K.billboard(cup, "ACHIEVEMENTS", C.Yellow, 4.5, UDim2.fromScale(12, 2.8))
	K.station(hall, trophyCf * CFrame.new(0, 3, -5), "Open", "Achievements", "Achievements")
end

----------------------------------------------------------------------
-- leaderboards (high up between the stations, like stadium screens)
----------------------------------------------------------------------
local BOARDS = {
	{ key = "Endless", angle = -28, title = "ENDLESS RECORD", color = C.Cyan },
	{ key = "BestWave", angle = 28, title = "BEST WAVE", color = C.Yellow },
	{ key = "Kills", angle = 152, title = "TOTAL KILLS", color = C.Red },
	{ key = "Rebirths", angle = -152, title = "MOST REBIRTHS", color = C.Orange },
}

local function leaderboards(lobby, info)
	local boards = {}
	for _, b in BOARDS do
		local pos = polar(b.angle, 106, 34)
		local cf = facing(pos)
		K.part(lobby, "BoardGlow", V(24, 30, 0.6), cf * CFrame.new(0, 0, 0.6), b.color, NEON)
		local board = K.part(lobby, "Board_" .. b.key, V(22, 28, 1), cf, C.Dark)
		for _, side in { -1, 1 } do
			K.part(lobby, "BoardLeg", V(1.5, 21, 1.5), cf * CFrame.new(side * 8, -24.5, 1), DARKP, METAL)
		end
		local g = K.surfaceGui(board, Enum.NormalId.Front, 25)
		K.textLabel(g, b.title, UDim2.new(1, -40, 0, 80), UDim2.fromOffset(20, 16), b.color, Enum.Font.LuckiestGuy)
		local list = Instance.new("Frame")
		list.Name = "List"
		list.BackgroundTransparency = 1
		list.Size = UDim2.new(1, -40, 1, -120)
		list.Position = UDim2.fromOffset(20, 106)
		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 6)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = list
		list.Parent = g
		boards[b.key] = list
	end
	info.boards = boards
end

----------------------------------------------------------------------
-- S: the SKY RUNWAY obby (daily chest at the top)
----------------------------------------------------------------------
local function obby(lobby, info)
	local m = K.model(lobby, "SkyRunway")
	local center = V(0, 0, 100)
	local radius = 15
	local start = V(0, 0, 77)
	K.disk(m, "StartPad", 5, 0.6, start, C.Cyan, NEON)
	K.arch(m, CFrame.lookAt(start + V(0, 8, 0), start + V(0, 8, -10)), 7, 20, C.Cyan, C.Pink, 0.9)
	for _, d in m:GetChildren() do
		if d:IsA("BasePart") and d.Name == "Ring" then
			d.CanCollide = false
		end
	end
	local startSign = K.part(m, "StartSign", V(14, 2.8, 0.5), CFrame.lookAt(start + V(0, 14.5, 0), start + V(0, 14.5, -10)), C.Dark)
	K.textLabel(K.surfaceGui(startSign, Enum.NormalId.Front, 30), "SKY RUNWAY  •  FREE GEMS DAILY", UDim2.fromScale(0.96, 0.8), UDim2.fromScale(0.02, 0.1), C.Cyan, Enum.Font.LuckiestGuy)
	local colors = { C.Pink, C.Cyan, C.Yellow, C.Purple, C.Green }
	local steps = 20
	local y = 2.4
	local angle = math.rad(-90) -- first step is between the start pad and the tower
	for i = 1, steps do
		local small = i % 4 == 0
		local size = if small then 4 else 6
		local p = center + V(math.cos(angle) * radius, y, math.sin(angle) * radius)
		local color = colors[(i - 1) % #colors + 1]
		local plat = K.part(m, "Step" .. i, V(size, 1, size), CFrame.new(p) * CFrame.Angles(0, -angle, 0), rgb(255, 250, 255), Enum.Material.SmoothPlastic)
		K.part(m, "StepGlow" .. i, V(size + 0.3, 0.3, size + 0.3), CFrame.new(p - V(0, 0.55, 0)) * CFrame.Angles(0, -angle, 0), color, NEON, { canCollide = false })
		if i == 6 or i == 13 then
			plat.Color = C.Green
			plat.Material = NEON
			plat:SetAttribute("BouncePower", 78)
			K.tag(plat, "Bounce")
			K.billboard(plat, "BOUNCE!", C.Green, 2.5, UDim2.fromScale(5, 1.6), 60)
		elseif i == 9 or i == 16 then
			plat:SetAttribute("MoveOffset", V(0, 0, 0) + (CFrame.Angles(0, -angle, 0)).LookVector * 3)
			plat:SetAttribute("MovePeriod", 2.6)
			K.tag(plat, "Mover")
		end
		local gap = if i == 6 or i == 13 then 3 else 0
		y += 2.9 + gap
		angle += math.rad(if small then 30 else 34)
	end
	-- top: the treasure platform
	local topY = y + 0.6
	local top = center + V(0, topY, 0)
	K.disk(m, "Summit", 8, 1, top - V(0, 0.5, 0), rgb(255, 245, 250), Enum.Material.Marble)
	K.disk(m, "SummitRim", 8.3, 0.4, top + V(0, 0.3, 0), C.Yellow, NEON, { canCollide = false })
	local chestCf = CFrame.lookAt(top + V(0, 0.5, 0), V(0, top.Y + 0.5, 0))
	local box = K.part(m, "SkyChest", V(4.4, 2.6, 3), chestCf * CFrame.new(0, 1.3, 0), rgb(255, 200, 60), Enum.Material.Metal, { reflectance = 0.2 })
	K.part(m, "SkyChestLid", V(4.6, 1, 3.2), chestCf * CFrame.new(0, 3.1, 0), rgb(255, 220, 90), Enum.Material.Metal)
	K.part(m, "SkyChestBand", V(0.5, 3.8, 3.3), chestCf * CFrame.new(0, 1.9, 0), C.Pink, NEON)
	K.sparkles(box, C.Yellow, 16, 0.7)
	K.light(box, C.Yellow, 18, 2)
	local trigger = K.part(m, "SkyChestTrigger", V(8, 6, 8), chestCf * CFrame.new(0, 2.5, 0), C.White, nil, { transparency = 1, canCollide = false, canTouch = true })
	info.obbyChest = trigger
	K.billboard(box, "SKY CHEST  •  GEMS", C.Yellow, 5, UDim2.fromScale(12, 2.6), 200)
	-- a flag up top so people can see the goal from the plaza
	K.part(m, "FlagPole", V(0.4, 10, 0.4), CFrame.new(top + V(5, 5, 0)), C.White, METAL)
	K.part(m, "Flag", V(0.2, 3, 5), CFrame.new(top + V(5, 8.6, 2.5)), C.Pink, Enum.Material.Fabric)
end

----------------------------------------------------------------------
-- pet zombie + decorations
----------------------------------------------------------------------
local function petZombie(lobby)
	local pos = V(-30, 0, -22)
	local cf = facing(pos, V(0, 0, 30))
	local m = K.model(lobby, "PetZombie")
	K.part(m, "Floor", V(9, 0.6, 9), cf * CFrame.new(0, 0.3, 0), rgb(60, 50, 70), Enum.Material.DiamondPlate)
	K.part(m, "Roof", V(9, 0.6, 9), cf * CFrame.new(0, 9.3, 0), rgb(60, 50, 70), Enum.Material.DiamondPlate)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			K.part(m, "Post", V(0.6, 9, 0.6), cf * CFrame.new(sx * 4.2, 4.8, sz * 4.2), rgb(80, 80, 90), Enum.Material.Metal)
		end
	end
	for i = -3, 3 do
		K.part(m, "BarF", V(0.25, 8.4, 0.25), cf * CFrame.new(i * 1.2, 4.8, -4.2), rgb(90, 90, 100), Enum.Material.Metal)
		K.part(m, "BarB", V(0.25, 8.4, 0.25), cf * CFrame.new(i * 1.2, 4.8, 4.2), rgb(90, 90, 100), Enum.Material.Metal)
		K.part(m, "BarL", V(0.25, 8.4, 0.25), cf * CFrame.new(-4.2, 4.8, i * 1.2), rgb(90, 90, 100), Enum.Material.Metal)
		K.part(m, "BarR", V(0.25, 8.4, 0.25), cf * CFrame.new(4.2, 4.8, i * 1.2), rgb(90, 90, 100), Enum.Material.Metal)
	end
	local ok, zombie, hum, root = pcall(Models.enemy, "Zombie", 1)
	if ok and zombie and root then
		local rootH = zombie:GetAttribute("RootHeight") or 3
		zombie:PivotTo(cf * CFrame.new(0, 0.6 + rootH, 0))
		for _, d in zombie:GetDescendants() do
			if d:IsA("BasePart") then
				d.CanCollide = false
			end
		end
		root.Anchored = true
		if hum then
			hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		end
		zombie.Name = "PetZombie"
		zombie.Parent = m
		CollectionService:AddTag(zombie, "LobbyPet")
	end
	K.sign(m, "Sign", V(9, 1.8, 0.4), cf * CFrame.new(0, 10.6, -4.3), "PET ZOMBIE  •  DO NOT FEED", C.Green, C.Dark, Enum.NormalId.Front)
end

local function decorations(lobby)
	-- lamps around the plaza edge
	for i = 0, 11 do
		local a = (i + 0.5) / 12 * 360
		K.lamp(lobby, polar(a, 89), if i % 2 == 0 then C.Pink else C.Cyan)
	end
	-- palms on the grass ring
	for i = 0, 13 do
		local a = i / 14 * 360 + 7
		if math.abs(((a - 90 + 180) % 360) - 180) > 18 then -- keep the obby side clear
			local p = polar(a, 112 + (i % 3) * 5)
			K.palm(lobby, p, -p.Unit * 0.4, 6 + i % 2)
		end
	end
	-- flower beds between stations
	local flowers = { C.Pink, C.Yellow, C.White, C.Purple, rgb(255, 120, 120) }
	for i = 0, 7 do
		local a = i / 8 * 360 + 22.5
		local c = polar(a, 62)
		K.disk(lobby, "Bed", 3.4, 0.7, c, rgb(110, 75, 50), Enum.Material.Ground)
		for k = 1, 7 do
			local fa = k / 7 * math.pi * 2
			local fp = c + V(math.cos(fa) * 2.1, 1.1, math.sin(fa) * 2.1)
			K.ball(lobby, "Flower", 0.9, fp, flowers[(k + i) % #flowers + 1], Enum.Material.SmoothPlastic, { canCollide = false })
			K.part(lobby, "Stem", V(0.15, 0.7, 0.15), CFrame.new(fp - V(0, 0.5, 0)), rgb(60, 160, 70), nil, { canCollide = false })
		end
		K.ball(lobby, "Bush", 2.4, c + V(0, 1.2, 0), rgb(80, 180, 90), Enum.Material.Grass, { canCollide = false })
	end
	-- benches removed
	-- floating crystals high above the plaza
	for i = 0, 7 do
		local a = i / 8 * 360
		local p = polar(a, 70, 38 + (i % 3) * 5)
		local c = K.part(lobby, "SkyCrystal", V(3, 5, 3), CFrame.new(p) * CFrame.Angles(0, 0, 0), ({ C.Pink, C.Cyan, C.Purple, C.Yellow })[i % 4 + 1], NEON, { canCollide = false, shadow = false })
		c:SetAttribute("SpinSpeed", 0.6 + (i % 3) * 0.2)
		c:SetAttribute("BobAmp", 1.2)
		K.tag(c, "Spin")
	end
end

----------------------------------------------------------------------
function LobbyBuilder.build(root)
	local lobby = Instance.new("Model")
	lobby.Name = "Lobby"
	lobby.Parent = root
	local info = { model = lobby }
	ground(lobby)
	spawnArea(lobby, info)
	fountain(lobby)
	stage(lobby, info)
	mapPortals(lobby, info)
	armory(lobby)
	forge(lobby)
	powerStudio(lobby)
	boutique(lobby)
	gacha(lobby)
	rebirthAltar(lobby)
	nearSpawn(lobby)
	leaderboards(lobby, info)
	obby(lobby, info)
	petZombie(lobby)
	decorations(lobby)
	return info
end

return LobbyBuilder
