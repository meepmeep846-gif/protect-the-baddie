-- ArenaBuilder: one round arena per match slot, dressed as one of the 5 maps.
-- Shared skeleton (every map): a floor disc of radius R, an outer wall with 4 gate openings on
-- the axes, a spawn tunnel behind every gate (enemies appear inside it; an invisible
-- player-only barrier keeps players out, so nobody can camp a spawn), an invisible boundary
-- above the wall, and the Baddie's stage in the middle ("Stage" must stay a direct child: the
-- intro cutscene looks for it).
-- Each theme adds its own LAYOUT (defence ring, cover, perches, ramps, bounce pads) and returns
-- the enemy LANES through it (see Lib/ArenaNav): enemies walk lane points with Humanoid:MoveTo,
-- so every lane segment must stay clear of collidable geometry (tools/validate.py checks it).
-- Players standing more than 4.5 studs up are out of melee reach (Matches.ELEVATED).
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local K = require(script.Parent.BuildKit)
local ArenaNav = require(script.Parent.ArenaNav)

local ArenaBuilder = {}

local V, rgb, C, NEON = K.V, K.rgb, K.C, K.NEON
local R = 98 -- arena radius (outer wall centre line)
local GATE_HALF = 9 -- half width of a gate opening / spawn tunnel
local TUNNEL = 26 -- tunnel depth behind the wall line
local SPAWN_DEPTH = 15 -- enemies appear this far behind the wall line
ArenaBuilder.RADIUS = R
ArenaBuilder.BARRIER_GROUP = "ArenaBarrier" -- collides with players, not with the Enemies group

local GATES = { 0, 90, 180, 270 }

local function at(o, angle, radius, y)
	return o + V(math.cos(angle) * radius, y or 0, math.sin(angle) * radius)
end

-- degrees version (layouts are written in degrees)
local function P(o, deg, radius, y)
	return K.polar(o, deg, radius, y)
end

-- the 4 diagonal sectors (props go here)
local DIAGONALS = { math.pi / 4, 3 * math.pi / 4, 5 * math.pi / 4, 7 * math.pi / 4 }

-- a lane from the gate at `G` degrees: `pts` are { degrees relative to the gate, radius }
local function lane(o, G, pts, extra)
	local out = { gate = G, spawn = P(o, G, R + SPAWN_DEPTH), points = {} }
	for _, p in pts do
		table.insert(out.points, P(o, G + p[1], p[2]))
	end
	for k, v in extra or {} do
		out[k] = v
	end
	return out
end

-- the same lane template mirrored (relative angles negated)
local function mirrored(pts)
	local out = {}
	for _, p in pts do
		table.insert(out, { -p[1], p[2] })
	end
	return out
end

-- a flat strip on the floor between two points (paths, lane markings)
local function strip(model, name, a, b, width, color, material, y)
	local from = V(a.X, (y or 0.05), a.Z)
	local to = V(b.X, (y or 0.05), b.Z)
	local len = (to - from).Magnitude
	return K.part(model, name, V(width, 0.1, len + width * 0.5), CFrame.lookAt((from + to) / 2, to), color, material, { canCollide = false, shadow = false })
end

----------------------------------------------------------------------
-- shared skeleton
----------------------------------------------------------------------
-- a gate in the outer wall + the spawn tunnel behind it
local function gateHouse(model, o, G, T)
	local H = T.wallHeight or 12
	local a = math.rad(G)
	local dir = V(math.cos(a), 0, math.sin(a))
	local tan = V(-dir.Z, 0, dir.X)
	local base = o + dir * R
	local function at2(d, x, y)
		return base + dir * d + tan * x + V(0, y, 0)
	end
	local along = function(p)
		return CFrame.lookAt(p, p + dir)
	end
	local width = GATE_HALF * 2
	local tunnelMat = T.tunnelMat or T.wallMat or Enum.Material.Concrete
	local tunnelColor = T.tunnel or T.wall:Lerp(Color3.new(0, 0, 0), 0.35)
	-- tunnel: floor, side walls, roof, back wall
	K.part(model, "TunnelFloor", V(width + 6, 1, TUNNEL + 3), along(at2(TUNNEL / 2 - 1, 0, -0.5)), T.path or T.floor, T.pathMat or T.floorMat)
	for _, side in { -1, 1 } do
		K.part(model, "TunnelWall", V(3, H + 4, TUNNEL), along(at2(TUNNEL / 2 + 1, side * (GATE_HALF + 1.5), (H + 4) / 2)), tunnelColor, tunnelMat)
	end
	K.part(model, "TunnelRoof", V(width + 6, 1.5, TUNNEL), along(at2(TUNNEL / 2 + 1, 0, H + 4.75)), tunnelColor, tunnelMat)
	K.part(model, "TunnelBack", V(width + 6, H + 4, 1.5), along(at2(TUNNEL + 1.5, 0, (H + 4) / 2)), tunnelColor, tunnelMat)
	-- spawn pad: a glowing ring where enemies appear, lit so you can see them coming
	local pad = K.part(model, "SpawnPad", V(0.2, 11, 11), CFrame.new(at2(SPAWN_DEPTH, 0, 0.06)) * K.ROT_UP, T.gateGlow, NEON, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.35 })
	K.light(pad, T.gateGlow, 20, 1.6)
	-- gate frame on the arena side
	for _, side in { -1, 1 } do
		K.part(model, "GatePillar", V(5, H + 9, 5), along(at2(-0.5, side * (GATE_HALF + 2.5), (H + 9) / 2)), T.gate, T.gateMat or Enum.Material.Slate)
	end
	K.part(model, "GateBeam", V(width + 10, 4, 5.4), along(at2(-0.5, 0, H + 7)), T.gate, T.gateMat or Enum.Material.Slate)
	K.part(model, "GateGlow", V(width + 1, 0.8, 5.6), along(at2(-0.5, 0, H + 4.6)), T.gateGlow, NEON, { canCollide = false, shadow = false })
	-- the portal veil enemies walk out of
	K.part(model, "GatePortal", V(width, H + 4, 0.3), along(at2(1.5, 0, (H + 4) / 2)), T.gateGlow, NEON, { transparency = 0.72, canCollide = false, shadow = false })
	-- hazard chevrons on the threshold: "enemies come out here"
	for k = -1, 1 do
		local p = at2(-4, k * 5.5, 0.07)
		K.part(model, "Chevron", V(3.6, 0.1, 1), CFrame.lookAt(p, p - dir) * CFrame.Angles(0, math.rad(35), 0) * CFrame.new(-1.2, 0, 0), T.gateGlow, NEON, { canCollide = false, shadow = false })
		K.part(model, "Chevron", V(3.6, 0.1, 1), CFrame.lookAt(p, p - dir) * CFrame.Angles(0, math.rad(-35), 0) * CFrame.new(1.2, 0, 0), T.gateGlow, NEON, { canCollide = false, shadow = false })
	end
	-- players can't enter the tunnel (enemies walk straight through: see BARRIER_GROUP)
	K.blocker(model, "SpawnBarrier", V(width + 2, 70, 1.5), along(at2(3, 0, 35)), ArenaBuilder.BARRIER_GROUP)
	return P(o, G, R + SPAWN_DEPTH)
end

local function skeleton(model, o, T)
	local H = T.wallHeight or 12
	K.part(model, "Floor", V(4, R * 2 + 6, R * 2 + 6), CFrame.new(o + V(0, -2, 0)) * K.ROT_UP, T.floor, T.floorMat, { shape = K.CYL })
	K.part(model, "Plaza", V(0.2, (T.plazaRadius or 17) * 2, (T.plazaRadius or 17) * 2), CFrame.new(o + V(0, 0.03, 0)) * K.ROT_UP, T.plaza, T.plazaMat, { shape = K.CYL, canCollide = false })
	K.part(model, "StageRim", V(1, 13, 13), CFrame.new(o + V(0, 0.45, 0)) * K.ROT_UP, T.rim, NEON, { shape = K.CYL })
	K.part(model, "Stage", V(1.1, 12, 12), CFrame.new(o + V(0, 0.5, 0)) * K.ROT_UP, T.stage, Enum.Material.Marble, { shape = K.CYL })
	local gaps = {}
	for _, g in GATES do
		gaps[g] = GATE_HALF
	end
	K.arcWall(model, "Wall", o, R, H, 3, gaps, T.wall, T.wallMat or Enum.Material.SmoothPlastic, { trim = T.trim, maxSeg = 16 })
	-- nobody leaves the arena: an invisible wall from the top of the real one up to y = 70
	K.arcWall(model, "Boundary", o + V(0, H, 0), R, 70 - H, 1, gaps, nil, nil, { invisible = true, maxSeg = 40 })
	local gates = {}
	for _, g in GATES do
		table.insert(gates, gateHouse(model, o, g, T))
	end
	return gates
end

-- player spawn spots (CFrames facing out from the middle)
local function spawnSpots(o, angles, radius)
	local spawns = {}
	for _, deg in angles do
		local pos = P(o, deg, radius, 3)
		table.insert(spawns, CFrame.lookAt(pos, pos + (pos - V(o.X, pos.Y, o.Z)).Unit))
	end
	return spawns
end

-- maps without their own layout: straight lanes down the axes, props on the diagonals
local function defaultLayout(model, o, T)
	local lanes = {}
	for _, G in GATES do
		table.insert(lanes, lane(o, G, { { 0, R - 8 }, { 0, 30 } }))
	end
	return { lanes = lanes, spawnAngles = { 45, 135, 225, 315 }, spawnRadius = 16 }
end

----------------------------------------------------------------------
-- props
----------------------------------------------------------------------
local function crate(model, pos, a)
	K.part(model, "Crate", V(5, 5, 5), CFrame.new(pos + V(0, 2.5, 0)) * CFrame.Angles(0, a, 0), rgb(170, 120, 70), Enum.Material.WoodPlanks)
	K.part(model, "Crate", V(3.5, 3.5, 3.5), CFrame.new(pos + V(2.5, 1.75, 3)) * CFrame.Angles(0, a + 0.4, 0), rgb(150, 105, 60), Enum.Material.WoodPlanks)
end

local function umbrella(model, pos, color)
	K.part(model, "UmbrellaPole", V(0.35, 8, 0.35), CFrame.new(pos + V(0, 4, 0)), rgb(240, 240, 240), Enum.Material.Metal)
	for i = 0, 7 do
		local a = i / 8 * math.pi * 2
		local cf = CFrame.new(pos + V(0, 7.6, 0)) * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, -2.2) * CFrame.Angles(math.rad(18), 0, 0)
		K.part(model, "Canopy", V(3.6, 0.2, 4.6), cf, if i % 2 == 0 then color else C.White, Enum.Material.Fabric, { canCollide = false })
	end
	K.ball(model, "UmbrellaTop", 0.6, pos + V(0, 8.4, 0), color)
end

local function towel(model, pos, a, color)
	K.part(model, "Towel", V(3, 0.1, 6), CFrame.new(pos + V(0, 0.08, 0)) * CFrame.Angles(0, a, 0), color, Enum.Material.Fabric, { canCollide = false })
	K.part(model, "TowelStripe", V(3.02, 0.12, 0.8), CFrame.new(pos + V(0, 0.09, 0)) * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, 1.8), C.White, Enum.Material.Fabric, { canCollide = false })
end

local function sandcastle(model, pos)
	local sand = rgb(225, 195, 130)
	K.part(model, "Castle", V(6, 3, 6), CFrame.new(pos + V(0, 1.5, 0)), sand, Enum.Material.Sand)
	for _, c in { V(-2.6, 0, -2.6), V(2.6, 0, -2.6), V(-2.6, 0, 2.6), V(2.6, 0, 2.6) } do
		K.part(model, "Tower", V(4.5, 1.8, 1.8), CFrame.new(pos + c + V(0, 2.2, 0)) * K.ROT_UP, sand, Enum.Material.Sand, { shape = K.CYL })
	end
	K.part(model, "Keep", V(3, 3, 3), CFrame.new(pos + V(0, 4.5, 0)), sand, Enum.Material.Sand)
	K.part(model, "Flag", V(0.1, 0.9, 1.4), CFrame.new(pos + V(0, 7, 0.6)), C.Pink, Enum.Material.Fabric, { canCollide = false })
	K.part(model, "FlagPole", V(0.12, 2.4, 0.12), CFrame.new(pos + V(0, 6.6, 0)), C.White, nil, { canCollide = false })
end

local function lifeguardTower(model, pos, facingPos)
	local cf = CFrame.lookAt(pos, V(facingPos.X, pos.Y, facingPos.Z))
	for _, x in { -2, 2 } do
		for _, z in { -2, 2 } do
			K.part(model, "Leg", V(0.5, 8, 0.5), cf * CFrame.new(x, 4, z), C.White, Enum.Material.WoodPlanks)
		end
	end
	K.part(model, "Deck", V(5.4, 0.5, 5.4), cf * CFrame.new(0, 8, 0), rgb(255, 120, 90), Enum.Material.WoodPlanks)
	K.part(model, "Hut", V(4.6, 3.4, 4.6), cf * CFrame.new(0, 10, 0.4), C.White, Enum.Material.WoodPlanks)
	K.part(model, "Roof", V(6, 0.5, 6), cf * CFrame.new(0, 12, 0.2), rgb(255, 80, 80), Enum.Material.SmoothPlastic)
	K.part(model, "Ramp", V(2.4, 0.4, 9), cf * CFrame.new(0, 4, -6.4) * CFrame.Angles(math.rad(-58), 0, 0), C.White, Enum.Material.WoodPlanks)
end

local function tikiTorch(model, pos)
	K.part(model, "Tiki", V(0.5, 6, 0.5), CFrame.new(pos + V(0, 3, 0)), rgb(140, 95, 55), Enum.Material.Wood)
	local bowl = K.part(model, "TikiBowl", V(1.3, 1, 1.3), CFrame.new(pos + V(0, 6.3, 0)), rgb(110, 70, 40), Enum.Material.Wood)
	local flame = Instance.new("Fire")
	flame.Size = 2.5
	flame.Heat = 5
	flame.Parent = bowl
	K.light(bowl, C.Orange, 14, 1.2)
end

local function planter(model, pos)
	K.part(model, "Planter", V(4, 2, 4), CFrame.new(pos + V(0, 1, 0)), rgb(250, 245, 250), Enum.Material.Marble)
	K.part(model, "PlanterTrim", V(4.2, 0.3, 4.2), CFrame.new(pos + V(0, 2.1, 0)), C.Yellow, Enum.Material.Metal)
	K.ball(model, "Shrub", 3.6, pos + V(0, 3.6, 0), rgb(70, 170, 80), Enum.Material.Grass)
	K.ball(model, "Shrub", 2.4, pos + V(0.6, 5.2, 0.3), rgb(90, 190, 95), Enum.Material.Grass)
end

local function kiosk(model, pos, a, color, text)
	local cf = CFrame.new(pos) * CFrame.Angles(0, a, 0)
	K.part(model, "KioskBase", V(7, 3.6, 4), cf * CFrame.new(0, 1.8, 0), C.White, Enum.Material.SmoothPlastic)
	K.part(model, "KioskTrim", V(7.2, 0.4, 4.2), cf * CFrame.new(0, 3.7, 0), color, NEON)
	for _, x in { -3.2, 3.2 } do
		K.part(model, "KioskPost", V(0.4, 4, 0.4), cf * CFrame.new(x, 5.6, 0), rgb(60, 50, 70), Enum.Material.Metal)
	end
	K.part(model, "KioskRoof", V(8, 0.6, 5), cf * CFrame.new(0, 7.8, 0), color, Enum.Material.SmoothPlastic)
	local sign = K.part(model, "KioskSign", V(6, 1.4, 0.3), cf * CFrame.new(0, 8.9, -2.2), C.Dark)
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 30), text, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), color, Enum.Font.LuckiestGuy)
end

local function storefront(model, o, angle, color, text)
	-- a shop facade standing against the wall, facing the middle
	local pos = at(o, angle, R - 4.5)
	local cf = CFrame.lookAt(pos, V(o.X, pos.Y, o.Z))
	K.part(model, "Facade", V(16, 13, 1), cf * CFrame.new(0, 6.5, 0), color:Lerp(Color3.new(1, 1, 1), 0.55), Enum.Material.SmoothPlastic)
	K.part(model, "Window", V(12, 6, 0.3), cf * CFrame.new(0, 4, -0.6), rgb(200, 230, 255), Enum.Material.Glass, { transparency = 0.25, reflectance = 0.3 })
	K.part(model, "WindowFrame", V(12.6, 0.4, 0.5), cf * CFrame.new(0, 7.2, -0.6), C.White, Enum.Material.Metal)
	local sign = K.part(model, "StoreSign", V(10, 2.6, 0.4), cf * CFrame.new(0, 10.3, -0.8), C.Dark)
	K.part(model, "StoreSignGlow", V(10.6, 3.2, 0.2), cf * CFrame.new(0, 10.3, -0.5), color, NEON)
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 30), text, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), color, Enum.Font.LuckiestGuy)
	for i = 0, 4 do
		K.part(model, "Awning", V(3.2, 0.3, 2.6), cf * CFrame.new(-6.4 + i * 3.2, 8.2, -1.8) * CFrame.Angles(math.rad(-20), 0, 0), if i % 2 == 0 then color else C.White, nil, { canCollide = false })
	end
end

local function gravestone(model, pos, a)
	local cf = CFrame.new(pos) * CFrame.Angles(0, a, math.rad(math.random(-8, 8)))
	local stone = rgb(120, 115, 130)
	K.part(model, "Grave", V(3, 3.6, 0.8), cf * CFrame.new(0, 1.8, 0), stone, Enum.Material.Slate)
	K.part(model, "GraveTop", V(0.8, 3, 3), cf * CFrame.new(0, 3.6, 0) * CFrame.Angles(0, math.rad(90), 0), stone, Enum.Material.Slate, { shape = K.CYL })
	K.part(model, "Dirt", V(3, 0.3, 4.5), cf * CFrame.new(0, 0.1, -2.6), rgb(60, 45, 40), Enum.Material.Ground, { canCollide = false })
end

local function deadTree(model, pos)
	local bark = rgb(55, 40, 45)
	K.part(model, "Trunk", V(1.6, 10, 1.6), CFrame.new(pos + V(0, 5, 0)), bark, Enum.Material.Wood)
	for i = 1, 5 do
		local a = i * 1.3
		local from = pos + V(0, 5 + i * 1.1, 0)
		local to = from + V(math.cos(a) * 4, 2.5, math.sin(a) * 4)
		K.beam(model, "Branch", from, to, 0.6 - i * 0.06, bark, Enum.Material.Wood)
		K.beam(model, "Twig", to, to + V(math.cos(a + 1) * 1.6, 1.4, math.sin(a + 1) * 1.6), 0.25, bark, Enum.Material.Wood, { canCollide = false })
	end
end

local function pumpkin(model, pos)
	local p = K.ball(model, "Pumpkin", 2.2, pos + V(0, 1, 0), rgb(255, 120, 20), Enum.Material.SmoothPlastic)
	K.part(model, "PumpkinStem", V(0.3, 0.6, 0.3), CFrame.new(pos + V(0, 2.3, 0)), rgb(60, 120, 40))
	K.light(p, C.Orange, 8, 1)
	local eye = K.part(model, "PumpkinFace", V(1.2, 0.5, 0.1), CFrame.new(pos + V(0, 1.2, 0)) * CFrame.new(0, 0, -1.05), rgb(255, 230, 90), NEON, { canCollide = false })
	eye.CastShadow = false
end

local function coffin(model, pos, a)
	local cf = CFrame.new(pos) * CFrame.Angles(0, a, 0)
	K.part(model, "Coffin", V(2.6, 1.4, 6), cf * CFrame.new(0, 0.7, 0), rgb(60, 35, 45), Enum.Material.Wood)
	K.part(model, "CoffinLid", V(2.8, 0.3, 6.2), cf * CFrame.new(0.4, 1.5, 0) * CFrame.Angles(0, 0, math.rad(12)), rgb(80, 45, 60), Enum.Material.Wood)
	K.part(model, "Cross", V(0.2, 0.25, 2), cf * CFrame.new(0.4, 1.7, 0) * CFrame.Angles(0, 0, math.rad(12)), C.Purple, NEON, { canCollide = false })
end

local function speakerStack(model, pos, a, color)
	local cf = CFrame.new(pos) * CFrame.Angles(0, a, 0)
	for i = 0, 2 do
		local box = cf * CFrame.new(0, 2 + i * 4, 0)
		K.part(model, "Speaker", V(4.4, 4, 3.6), box, rgb(20, 18, 25))
		local cone = K.part(model, "Cone", V(0.3, 2.6, 2.6), box * CFrame.new(0, 0, -1.85) * K.ROT_FWD, color, NEON, { shape = K.CYL, canCollide = false })
		cone:SetAttribute("PulseScale", 0.15)
		K.tag(cone, "Pulse")
	end
end

local function rock(model, pos, size, color)
	K.part(model, "Rock", V(size, size * 0.8, size * 1.1), CFrame.new(pos + V(0, size * 0.3, 0)) * CFrame.Angles(math.random() * 0.5, math.random() * 6, math.random() * 0.5), color, Enum.Material.Rock)
end

local function lavaPool(model, pos, radius)
	local pool = K.part(model, "Lava", V(0.25, radius * 2, radius * 2), CFrame.new(pos + V(0, 0.1, 0)) * K.ROT_UP, rgb(255, 110, 20), NEON, { shape = K.CYL, canCollide = false })
	K.part(model, "LavaCrust", V(0.2, radius * 2 + 1.2, radius * 2 + 1.2), CFrame.new(pos + V(0, 0.06, 0)) * K.ROT_UP, rgb(40, 30, 30), Enum.Material.Basalt, { shape = K.CYL, canCollide = false })
	K.light(pool, rgb(255, 120, 30), 18, 2)
	local embers = Instance.new("ParticleEmitter")
	embers.Color = ColorSequence.new(rgb(255, 200, 80), rgb(255, 60, 20))
	embers.LightEmission = 1
	embers.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 0) })
	embers.Speed = NumberRange.new(3, 7)
	embers.SpreadAngle = Vector2.new(25, 25)
	embers.EmissionDirection = Enum.NormalId.Right
	embers.Lifetime = NumberRange.new(1, 2)
	embers.Rate = 10
	embers.Parent = pool
end

----------------------------------------------------------------------
-- NEON PARK pieces
----------------------------------------------------------------------
local function bench(model, pos, faceDeg, color)
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg - 90), 0)
	K.part(model, "BenchSeat", V(6, 0.4, 1.8), cf * CFrame.new(0, 1.6, 0), rgb(150, 100, 60), Enum.Material.WoodPlanks)
	K.part(model, "BenchBack", V(6, 1.6, 0.35), cf * CFrame.new(0, 2.6, 0.8) * CFrame.Angles(math.rad(-10), 0, 0), rgb(150, 100, 60), Enum.Material.WoodPlanks)
	for _, x in { -2.5, 2.5 } do
		K.part(model, "BenchLeg", V(0.4, 1.6, 1.6), cf * CFrame.new(x, 0.8, 0), color, Enum.Material.Metal)
	end
end

local function parkTree(model, pos, height, leaf)
	K.part(model, "Trunk", V(height, 1.5, 1.5), CFrame.new(pos + V(0, height / 2, 0)) * K.ROT_UP, rgb(105, 75, 55), Enum.Material.Wood, { shape = K.CYL })
	K.ball(model, "Canopy", 9, pos + V(0, height + 2.5, 0), leaf, Enum.Material.Grass, { canCollide = false })
	K.ball(model, "Canopy", 6.5, pos + V(2.6, height + 0.8, 1.4), leaf:Lerp(rgb(255, 255, 255), 0.08), Enum.Material.Grass, { canCollide = false })
	K.ball(model, "Canopy", 6, pos + V(-2.4, height + 1.2, -1.8), leaf:Lerp(rgb(0, 0, 0), 0.08), Enum.Material.Grass, { canCollide = false })
end

local function flowerBox(model, pos, faceDeg, color)
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg), 0)
	K.part(model, "Planter", V(3, 2.2, 8), cf * CFrame.new(0, 1.1, 0), rgb(235, 230, 240), Enum.Material.Concrete)
	K.part(model, "PlanterSoil", V(2.6, 0.3, 7.6), cf * CFrame.new(0, 2.25, 0), rgb(80, 55, 45), Enum.Material.Ground, { canCollide = false })
	for i = -1, 1 do
		K.ball(model, "Bloom", 1.8, (cf * CFrame.new(0, 2.8, i * 2.4)).Position, if i == 0 then color else rgb(255, 245, 250), Enum.Material.SmoothPlastic, { canCollide = false })
	end
	K.ball(model, "Bush", 2.4, (cf * CFrame.new(0, 2.7, 3.2)).Position, rgb(70, 165, 85), Enum.Material.Grass, { canCollide = false })
	K.ball(model, "Bush", 2.4, (cf * CFrame.new(0, 2.7, -3.2)).Position, rgb(70, 165, 85), Enum.Material.Grass, { canCollide = false })
end

-- raised gazebo deck: a perch (out of melee reach) with a ramp + a bounce pad
local function gazebo(model, o, deg, radius, rampSide, color)
	local h = 6.5
	local center = P(o, deg, radius)
	local out = (center - o).Unit
	local tan = V(-out.Z, 0, out.X)
	local cf = CFrame.lookAt(center, center + out)
	K.part(model, "DeckBase", V(14, h - 0.6, 14), cf * CFrame.new(0, (h - 0.6) / 2, 0), rgb(235, 225, 240), Enum.Material.Concrete)
	K.part(model, "Deck", V(15, 0.6, 15), cf * CFrame.new(0, h - 0.3, 0), rgb(150, 105, 70), Enum.Material.WoodPlanks)
	K.part(model, "DeckTrim", V(15.2, 0.25, 15.2), cf * CFrame.new(0, h - 0.7, 0), color, NEON, { canCollide = false, shadow = false })
	-- railings on the three sides without the ramp
	for _, side in { { 0, 1 }, { 0, -1 }, { -rampSide, 0 } } do
		local off = V(side[1] * 7.2, 0, side[2] * 7.2)
		local size = if side[1] ~= 0 then V(0.4, 1.3, 15) else V(15, 1.3, 0.4)
		K.part(model, "Railing", size, cf * CFrame.new(off.X, h + 0.65, off.Z), rgb(255, 255, 255), Enum.Material.Metal)
	end
	-- corner posts + a neon canopy (decor only: nobody can get stuck on it)
	for _, x in { -6.8, 6.8 } do
		for _, z in { -6.8, 6.8 } do
			K.part(model, "GazeboPost", V(0.7, 8.5, 0.7), cf * CFrame.new(x, h + 4.25, z), rgb(255, 255, 255), Enum.Material.Metal, { canCollide = false })
		end
	end
	K.part(model, "GazeboRoof", V(2, 17, 17), cf * CFrame.new(0, h + 9, 0) * K.ROT_UP, color:Lerp(rgb(255, 255, 255), 0.25), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false })
	K.part(model, "GazeboRim", V(0.5, 17.6, 17.6), cf * CFrame.new(0, h + 8.1, 0) * K.ROT_UP, color, NEON, { shape = K.CYL, canCollide = false, shadow = false })
	local tip = K.ball(model, "GazeboTip", 1.6, (cf * CFrame.new(0, h + 10.6, 0)).Position, color, NEON, { canCollide = false })
	K.light(tip, color, 26, 1.4)
	-- ramp down one side (tangential, away from the lanes)
	local edge = center + tan * (rampSide * 7.5) + V(0, h, 0)
	K.ramp(model, "Ramp", edge, tan * rampSide, 15, 6, rgb(150, 105, 70), Enum.Material.WoodPlanks)
	for _, s in { -1, 1 } do
		K.beam(model, "RampRail", edge + out * (s * 3.1) + V(0, 1.2, 0), edge + tan * (rampSide * 15) + out * (s * 3.1) + V(0, 1.2 - h, 0), 0.3, rgb(255, 255, 255), Enum.Material.Metal, { canCollide = false })
	end
	-- bounce pad on the inner side (towards the action)
	local padPos = center - out * 10.5
	local pad = K.part(model, "BouncePad", V(0.6, 5, 5), CFrame.new(padPos + V(0, 0.3, 0)) * K.ROT_UP, C.Green, NEON, { shape = K.CYL })
	pad:SetAttribute("BouncePower", 78)
	K.tag(pad, "Bounce")
	K.part(model, "BounceRing", V(0.5, 6.2, 6.2), CFrame.new(padPos + V(0, 0.2, 0)) * K.ROT_UP, rgb(30, 30, 40), Enum.Material.Metal, { shape = K.CYL, canCollide = false })
end

local function foodTruck(model, pos, faceDeg, color, text)
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg - 90), 0)
	K.part(model, "TruckBody", V(14, 7, 6), cf * CFrame.new(0, 4.5, 0), color, Enum.Material.SmoothPlastic)
	K.part(model, "TruckCab", V(4, 5, 6), cf * CFrame.new(-8.5, 3.5, 0), color:Lerp(rgb(0, 0, 0), 0.2), Enum.Material.SmoothPlastic)
	K.part(model, "TruckWindow", V(8, 2.6, 0.2), cf * CFrame.new(0.5, 5, -3.05), rgb(255, 240, 200), NEON, { canCollide = false })
	K.part(model, "TruckAwning", V(9, 0.3, 3), cf * CFrame.new(0.5, 7.2, -4.3) * CFrame.Angles(math.rad(-15), 0, 0), rgb(255, 255, 255), Enum.Material.Fabric, { canCollide = false })
	for _, x in { -6, 5 } do
		for _, z in { -3, 3 } do
			K.part(model, "Wheel", V(0.8, 2.4, 2.4), cf * CFrame.new(x, 1.2, z) * K.ROT_FWD * CFrame.Angles(0, math.rad(90), 0), rgb(30, 30, 35), Enum.Material.SmoothPlastic, { shape = K.CYL })
		end
	end
	local sign = K.part(model, "TruckSign", V(8, 1.8, 0.3), cf * CFrame.new(0.5, 9, -1.6), C.Dark)
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 30), text, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), color:Lerp(rgb(255, 255, 255), 0.3), Enum.Font.LuckiestGuy)
end

-- outside the wall: a slowly turning neon Ferris wheel (client spins it: SpinRing)
local function ferrisWheel(model, center, faceDir)
	local wheel = K.model(model, "FerrisWheel")
	local r = 34
	local hub = center + V(0, r + 8, 0)
	local face = CFrame.lookAt(hub, hub + faceDir)
	local colors = { C.Pink, C.Cyan, C.Yellow, C.Purple }
	K.arch(wheel, face, r, 24, C.Pink, C.Cyan, 1.4)
	for i = 0, 7 do
		local a = i / 8 * math.pi * 2
		local rim = (face * CFrame.new(math.cos(a) * r, math.sin(a) * r, 0)).Position
		K.beam(wheel, "Spoke", hub, rim, 0.5, rgb(240, 235, 255), Enum.Material.Metal, { canCollide = false })
		K.part(wheel, "Cabin", V(3.4, 3.8, 3.4), CFrame.new(rim - V(0, 3, 0)), colors[i % 4 + 1], Enum.Material.SmoothPlastic, { canCollide = false })
	end
	local hubPart = K.ball(wheel, "Hub", 4, hub, rgb(255, 255, 255), NEON, { canCollide = false })
	K.light(hubPart, C.Pink, 40, 2)
	for _, f in { -1, 1 } do
		for _, s in { -1, 1 } do
			local foot = (face * CFrame.new(s * 20, -(r + 8), f * 4)).Position
			K.beam(model, "WheelLeg", foot, hub + faceDir * (f * 3), 1.4, rgb(70, 50, 100), Enum.Material.Metal, { canCollide = false })
		end
	end
	wheel:SetAttribute("Center", hub)
	wheel:SetAttribute("Axis", faceDir)
	wheel:SetAttribute("SpinSpeed", 0.12)
	K.tag(wheel, "SpinRing")
	for _, p in wheel:GetDescendants() do
		if p:IsA("BasePart") then
			p.CanCollide = false
			p.CanQuery = false
		end
	end
end

-- a ring of simple city blocks far outside the wall, neon window bands facing the arena
local function hash(i, k)
	local x = math.sin(i * 12.9898 + k * 78.233) * 43758.5453
	return x - math.floor(x)
end

local function skyline(model, o, seed)
	local function range(i, k, lo, hi)
		return lo + (hi - lo) * hash(i + seed * 31, k)
	end
	local palette = { rgb(55, 40, 85), rgb(45, 35, 70), rgb(70, 50, 95), rgb(40, 45, 80) }
	local glow = { C.Pink, C.Cyan, C.Purple, C.Yellow }
	for i = 0, 21 do
		local deg = i / 22 * 360 + range(i, 1, -4, 4)
		local dist = range(i, 2, 190, 250)
		local h = range(i, 3, 45, 120)
		local w = range(i, 4, 22, 36)
		local base = P(o, deg, dist)
		local cf = CFrame.lookAt(base, V(o.X, base.Y, o.Z))
		K.part(model, "Tower", V(w, h, w * 0.8), cf * CFrame.new(0, h / 2 - 2, 0), palette[i % 4 + 1], Enum.Material.Concrete, { canCollide = false, shadow = false })
		for k = 1, math.floor(h / 38) do
			K.part(model, "TowerLights", V(w * 0.8, 0.8, 0.3), cf * CFrame.new(0, k * 32, -w * 0.4 - 0.1), glow[(i + k) % 4 + 1], NEON, { canCollide = false, shadow = false })
		end
	end
end

local function neonParkLayout(model, o, T)
	local hedge = rgb(60, 150, 75)
	-- THE DEFENCE RING: a hedge around her plaza, chokepoints on the diagonals
	local openings = { [45] = 7.5, [135] = 7.5, [225] = 7.5, [315] = 7.5 }
	K.arcWall(model, "Hedge", o, 24, 3.2, 2.6, openings, hedge, Enum.Material.Grass, { maxSeg = 9 })
	for deg in openings do
		for _, s in { -1, 1 } do
			-- topiary posts frame every opening
			local p = P(o, deg + s * 22.5, 24)
			K.part(model, "HedgePost", V(3.2, 4.4, 3.2), CFrame.new(p + V(0, 2.2, 0)), hedge:Lerp(rgb(0, 0, 0), 0.1), Enum.Material.Grass)
			local ball = K.ball(model, "PostLight", 1.6, p + V(0, 5.2, 0), C.Pink, NEON, { canCollide = false })
			K.light(ball, C.Pink, 14, 0.9)
		end
	end
	-- the four gazebo perches between the lanes
	for i, deg in { 45, 135, 225, 315 } do
		gazebo(model, o, deg, 66, if i % 2 == 0 then 1 else -1, if i % 2 == 0 then C.Cyan else C.Pink)
	end
	-- lanes: down the avenue, then fork around the hedge to a diagonal opening
	local fork = { { 0, R - 10 }, { 0, 60 }, { 18, 45 }, { 36, 35 }, { 45, 25 }, { 45, 14 } }
	local lanes = {}
	for _, G in GATES do
		-- waves 1-2 only come from the north + south gates; bosses use them too
		local main = G == 90 or G == 270
		local extra = { minWave = if main then 1 else 3, boss = main }
		table.insert(lanes, lane(o, G, fork, extra))
		table.insert(lanes, lane(o, G, mirrored(fork), extra))
	end
	return { lanes = lanes, spawnAngles = { 0, 90, 180, 270 }, spawnRadius = 14 }
end

local function neonParkDress(model, o, L)
	local paving = rgb(225, 205, 175)
	local edge = C.Pink
	-- lane paths: avenue + the two forks to the hedge openings (readable enemy routes)
	for _, ln in L.lanes do
		local pts = { P(o, ln.gate, R - 2) }
		for _, p in ln.points do
			table.insert(pts, p)
		end
		for i = 1, #pts - 1 do
			strip(model, "Path", pts[i], pts[i + 1], 9, paving, Enum.Material.Pavement, 0.05)
		end
	end
	-- neon edging along every avenue
	for _, G in GATES do
		for _, s in { -1, 1 } do
			strip(model, "PathEdge", P(o, G + s * 3.2, 92), P(o, G + s * 5.5, 62), 0.35, edge, NEON, 0.12)
		end
	end
	-- benches + flower boxes beside the avenues (cover that never blocks a lane)
	local blooms = { C.Pink, C.Yellow, C.Cyan, C.Purple }
	for gi, G in GATES do
		for _, s in { -1, 1 } do
			bench(model, P(o, G + s * 9.5, 78), G - s * 90, C.Dark)
			flowerBox(model, P(o, G + s * 12, 62), G, blooms[gi])
			K.lamp(model, P(o, G + s * 8.2, 86), if s > 0 then C.Pink else C.Cyan, 11)
			K.lamp(model, P(o, G + s * 7.5, 70), if s > 0 then C.Cyan else C.Pink, 11)
		end
	end
	-- trees around the rim, clear of the avenues and the gazebo ramps
	local leaves = { rgb(70, 170, 90), rgb(90, 190, 95), rgb(60, 150, 100) }
	for q = 0, 3 do
		for k, d in { 22, 33, 57, 68 } do
			parkTree(model, P(o, q * 90 + d, 88 + (k % 2) * 3), 7 + (k % 3), leaves[(q + k) % 3 + 1])
		end
	end
	-- food trucks parked against the wall behind two gazebos
	foodTruck(model, P(o, 45, 89), 45 + 180, C.Pink, "BADDIE BOBA")
	foodTruck(model, P(o, 225, 89), 225 + 180, C.Cyan, "TACO TUESDAY")
	-- inside the hedge: flower beds + her bandstand (neon crown on four slim posts)
	for _, deg in { 0, 90, 180, 270 } do
		K.part(model, "FlowerBed", V(0.3, 6, 6), CFrame.new(P(o, deg, 19.5, 0.15)) * K.ROT_UP, rgb(80, 60, 50), Enum.Material.Ground, { shape = K.CYL, canCollide = false })
		for i = 0, 4 do
			local fp = P(o, deg + (i - 2) * 6, 19.5 + (i % 2) * 1.2, 0.8)
			K.ball(model, "Flower", 1.2, fp, blooms[i % 4 + 1], Enum.Material.SmoothPlastic, { canCollide = false })
		end
	end
	local crownY = 15
	for _, deg in { 0, 90, 180, 270 } do
		K.part(model, "BandstandPost", V(0.8, crownY, 0.8), CFrame.new(P(o, deg, 9.5, crownY / 2)), rgb(255, 255, 255), Enum.Material.Metal, { canCollide = false })
	end
	K.part(model, "Crown", V(0.8, 21, 21), CFrame.new(o + V(0, crownY, 0)) * K.ROT_UP, C.Pink, NEON, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.15 })
	K.part(model, "CrownInner", V(0.9, 19.4, 19.4), CFrame.new(o + V(0, crownY, 0)) * K.ROT_UP, rgb(255, 230, 245), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false, transparency = 0.55 })
	for i = 0, 7 do
		local a = i / 8 * 360
		local spike = K.part(model, "CrownSpike", V(1.2, 3.4, 1.2), CFrame.new(P(o, a, 10, crownY + 2)) * CFrame.Angles(0, math.rad(-a), 0) * CFrame.Angles(0, 0, math.rad(45)), if i % 2 == 0 then C.Yellow else C.Pink, NEON, { canCollide = false, shadow = false })
		spike:SetAttribute("PulseScale", 0.12)
		K.tag(spike, "Pulse")
	end
	local heart = K.ball(model, "CrownGem", 2.6, o + V(0, crownY + 3, 0), C.Pink, NEON, { canCollide = false })
	heart:SetAttribute("SpinSpeed", 0.8)
	heart:SetAttribute("BobAmp", 0.5)
	K.tag(heart, "Spin")
	K.light(heart, C.Pink, 34, 1.8)
	-- beyond the wall: trees peeking over, the Ferris wheel and the city skyline
	for i = 0, 15 do
		local deg = i * 22.5 + 11
		if i % 4 ~= 1 then
			K.ball(model, "OuterTree", 22, P(o, deg, 112 + (i % 3) * 6, 12 + (i % 2) * 3), leaves[i % 3 + 1]:Lerp(rgb(30, 20, 60), 0.25), Enum.Material.Grass, { canCollide = false, shadow = false })
		end
	end
	ferrisWheel(model, P(o, 225, 150), (P(o, 225, 1) - o).Unit)
	skyline(model, o, 7)
end

----------------------------------------------------------------------
-- themes
----------------------------------------------------------------------
local THEMES = {}

THEMES.NeonPark = {
	floor = rgb(95, 185, 90), floorMat = Enum.Material.Grass,
	plaza = rgb(245, 230, 200), plazaMat = Enum.Material.Pavement, plazaRadius = 21,
	stage = rgb(255, 170, 215), rim = C.Pink,
	wall = rgb(70, 40, 105), trim = C.Pink, wallMat = Enum.Material.Brick, wallHeight = 12,
	tunnel = rgb(45, 30, 70),
	path = rgb(215, 195, 160), pathMat = Enum.Material.Pavement,
	gate = rgb(40, 25, 65), gateMat = Enum.Material.Brick, gateGlow = C.Pink,
	layout = neonParkLayout,
	dress = neonParkDress,
}

THEMES.BeachParty = {
	floor = rgb(240, 220, 160), floorMat = Enum.Material.Sand,
	plaza = rgb(195, 145, 95), plazaMat = Enum.Material.WoodPlanks,
	stage = rgb(255, 230, 150), rim = C.Cyan,
	wall = rgb(165, 115, 75), trim = C.Cyan, wallMat = Enum.Material.WoodPlanks, wallHeight = 9,
	path = rgb(185, 135, 90), pathMat = Enum.Material.WoodPlanks,
	gate = rgb(150, 100, 60), gateMat = Enum.Material.Wood, gateGlow = C.Cyan,
	dress = function(model, o)
		local colors = { C.Pink, C.Cyan, C.Yellow, C.Orange }
		for d, a in DIAGONALS do
			K.palm(model, at(o, a + 0.18, 48), V(math.cos(a), 0, math.sin(a)) * 0.4, 6)
			K.palm(model, at(o, a - 0.22, 76), V(-math.cos(a), 0, -math.sin(a)) * 0.3, 7)
			umbrella(model, at(o, a, 36), colors[d])
			towel(model, at(o, a + 0.12, 32), a, colors[(d % 4) + 1])
			towel(model, at(o, a - 0.12, 32), a + 0.2, colors[((d + 1) % 4) + 1])
			if d % 2 == 0 then
				sandcastle(model, at(o, a, 60))
			else
				lifeguardTower(model, at(o, a, 66), o)
			end
			-- a shallow tide pool + beach ball
			K.part(model, "Tide", V(0.15, 14, 14), CFrame.new(at(o, a, 84, 0.08)) * K.ROT_UP, rgb(110, 210, 255), Enum.Material.Glass, { shape = K.CYL, transparency = 0.3, canCollide = false })
			K.ball(model, "BeachBall", 2, at(o, a + 0.25, 44, 1), colors[((d + 2) % 4) + 1])
			for _, off in { -0.12, 0.12 } do
				tikiTorch(model, at(o, a + off, R - 6))
			end
		end
	end,
}

local STORES = {
	{ "SLAY", C.Pink }, { "DRIP", C.Cyan }, { "BOBA", rgb(190, 140, 90) }, { "NAILS", C.Purple },
	{ "GLAM", C.Yellow }, { "SALE!", C.Red }, { "SNEAKS", C.Green }, { "PETS", C.Orange },
}

THEMES.GlamMall = {
	floor = rgb(236, 228, 240), floorMat = Enum.Material.Marble,
	plaza = rgb(255, 205, 230), plazaMat = Enum.Material.Marble,
	stage = rgb(255, 245, 210), rim = C.Yellow,
	wall = rgb(250, 240, 250), trim = C.Yellow, wallHeight = 14,
	path = rgb(225, 215, 235), pathMat = Enum.Material.Slate, pathEdge = C.Pink,
	gate = rgb(70, 55, 90), gateMat = Enum.Material.Metal, gateGlow = C.Yellow,
	dress = function(model, o)
		local s = 0
		for d, a in DIAGONALS do
			for _, off in { -0.28, 0.28 } do
				s += 1
				storefront(model, o, a + off, STORES[s][2], STORES[s][1])
			end
			kiosk(model, at(o, a, 58), a + math.pi / 2, STORES[(d * 2) % #STORES + 1][2], ({ "BOBA BAR", "PRETZELS", "PHONE CASES", "CANDY" })[d])
			planter(model, at(o, a + 0.25, 40))
			planter(model, at(o, a - 0.25, 40))
			-- fountain on every diagonal
			local f = at(o, a, 32)
			K.part(model, "FountainBase", V(1.2, 9, 9), CFrame.new(f + V(0, 0.6, 0)) * K.ROT_UP, C.White, Enum.Material.Marble, { shape = K.CYL })
			K.part(model, "FountainWater", V(0.2, 8, 8), CFrame.new(f + V(0, 1.2, 0)) * K.ROT_UP, rgb(130, 215, 255), Enum.Material.Glass, { shape = K.CYL, transparency = 0.3, canCollide = false })
			K.part(model, "FountainSpout", V(3, 1, 1), CFrame.new(f + V(0, 2.2, 0)) * K.ROT_UP, C.Yellow, Enum.Material.Metal, { shape = K.CYL })
			-- shopping bags
			for i = 0, 2 do
				K.part(model, "Bag", V(1.4, 1.8, 0.7), CFrame.new(at(o, a + 0.06 * i, 50, 0.9)) * CFrame.Angles(0, i, 0), STORES[(i + d) % #STORES + 1][2], Enum.Material.SmoothPlastic)
			end
			K.lamp(model, at(o, a, 80), C.Yellow, 10)
		end
	end,
}

THEMES.HauntedProm = {
	floor = rgb(50, 62, 50), floorMat = Enum.Material.Grass,
	plaza = rgb(30, 25, 40), plazaMat = Enum.Material.SmoothPlastic,
	stage = rgb(80, 60, 110), rim = C.Purple,
	wall = rgb(30, 25, 40), trim = C.Purple, wallMat = Enum.Material.Slate, wallHeight = 10,
	path = rgb(75, 65, 70), pathMat = Enum.Material.Cobblestone,
	gate = rgb(25, 20, 30), gateGlow = C.Purple,
	dress = function(model, o)
		-- the haunted dance floor around the Baddie (the client makes the tiles flash)
		local tile = 4
		for x = -3, 3 do
			for z = -3, 3 do
				local p = o + V(x * tile, 0.06, z * tile)
				if (Vector3.new(x, 0, z)).Magnitude * tile < 16 then
					local t = K.part(model, "DanceTile", V(tile - 0.15, 0.08, tile - 0.15), CFrame.new(p), if (x + z) % 2 == 0 then C.Purple else C.Pink, NEON, { canCollide = false })
					t:SetAttribute("Phase", (x * 3 + z * 5) % 7)
					K.tag(t, "DanceTile")
				end
			end
		end
		local disco = K.ball(model, "DiscoBall", 5, o + V(0, 26, 0), rgb(220, 220, 255), Enum.Material.Glass, { canCollide = false })
		disco.Reflectance = 0.6
		disco:SetAttribute("SpinSpeed", 1)
		K.tag(disco, "Spin")
		K.light(disco, C.Purple, 40, 2)
		K.sparkles(disco, C.Pink, 12, 0.8)
		for d, a in DIAGONALS do
			for i = 0, 3 do
				gravestone(model, at(o, a + (i - 1.5) * 0.12, 46 + (i % 2) * 5), a + math.pi / 2)
			end
			deadTree(model, at(o, a + 0.3, 68))
			deadTree(model, at(o, a - 0.32, 78))
			coffin(model, at(o, a, 62), a)
			pumpkin(model, at(o, a + 0.15, 36))
			pumpkin(model, at(o, a - 0.15, 37))
			K.lamp(model, at(o, a, 86), if d % 2 == 0 then C.Purple else rgb(120, 255, 120), 11)
			-- ground fog
			local fogPart = K.part(model, "Fog", V(1, 1, 1), CFrame.new(at(o, a, 58, 0.5)), C.White, nil, { transparency = 1, canCollide = false })
			local fog = Instance.new("ParticleEmitter")
			fog.Texture = "rbxasset://textures/particles/smoke_main.dds"
			fog.Color = ColorSequence.new(rgb(190, 170, 230))
			fog.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.4, 0.75), NumberSequenceKeypoint.new(1, 1) })
			fog.Size = NumberSequence.new(8, 14)
			fog.Speed = NumberRange.new(1, 2)
			fog.SpreadAngle = Vector2.new(180, 10)
			fog.Lifetime = NumberRange.new(5, 8)
			fog.Rate = 3
			fog.Parent = fogPart
		end
	end,
}

THEMES.LavaRave = {
	floor = rgb(48, 42, 46), floorMat = Enum.Material.Basalt,
	plaza = rgb(30, 26, 30), plazaMat = Enum.Material.DiamondPlate,
	stage = rgb(255, 150, 70), rim = C.Orange,
	wall = rgb(70, 55, 50), trim = C.Orange, wallMat = Enum.Material.Rock, wallHeight = 16,
	path = rgb(60, 52, 55), pathMat = Enum.Material.Slate, pathEdge = C.Orange,
	gate = rgb(40, 32, 35), gateMat = Enum.Material.Basalt, gateGlow = C.Orange,
	dress = function(model, o)
		-- glowing cracks across the floor (flat, walk right over them)
		for i = 0, 15 do
			local a = i / 16 * math.pi * 2 + 0.1
			local from = at(o, a, 20 + (i % 3) * 6, 0.05)
			local to = at(o, a + 0.12, 50 + (i % 4) * 8, 0.05)
			K.beam(model, "Crack", from, to, 0.35, rgb(255, 110, 20), NEON, { canCollide = false, shadow = false })
		end
		for d, a in DIAGONALS do
			lavaPool(model, at(o, a, 56), 7)
			rock(model, at(o, a + 0.25, 74), 7, rgb(70, 55, 50))
			rock(model, at(o, a - 0.22, 80), 9, rgb(60, 48, 45))
			rock(model, at(o, a + 0.12, 38), 4, rgb(80, 60, 55))
			speakerStack(model, at(o, a, 86), a + math.pi / 2, if d % 2 == 0 then C.Orange else C.Pink)
			-- laser pylons with a beam across the sky
			local p1 = at(o, a + 0.4, 88)
			K.part(model, "Pylon", V(1.6, 20, 1.6), CFrame.new(p1 + V(0, 10, 0)), rgb(30, 25, 30), Enum.Material.Metal)
			local tip = K.ball(model, "PylonTip", 2, p1 + V(0, 20.5, 0), if d % 2 == 0 then C.Pink else C.Cyan, NEON)
			K.light(tip, tip.Color, 16, 1.5)
			local p2 = at(o, a + 0.4 + math.pi * 0.5, 88) + V(0, 20.5, 0)
			K.beam(model, "Laser", p1 + V(0, 20.5, 0), p2, 0.25, if d % 2 == 0 then C.Pink else C.Cyan, NEON, { canCollide = false, shadow = false })
			-- bones
			K.part(model, "Bone", V(0.6, 0.6, 4), CFrame.new(at(o, a - 0.1, 46, 0.3)) * CFrame.Angles(0, a, 0), rgb(240, 235, 220), nil, { canCollide = false })
		end
	end,
}

----------------------------------------------------------------------
-- public
----------------------------------------------------------------------
-- map ids in menu order (arena slot i starts dressed as the i-th map)
function ArenaBuilder.mapOrder()
	local ids = {}
	for id in THEMES do
		if Config.Maps[id] then
			table.insert(ids, id)
		end
	end
	table.sort(ids, function(a, b)
		return (Config.Maps[a].Order or 99) < (Config.Maps[b].Order or 99)
	end)
	return ids
end

-- dress `arena.model` as `mapId` and (re)fill the arena table's layout fields
local function fill(arena, mapId)
	local T = THEMES[mapId]
	local model, origin = arena.model, arena.origin
	model:SetAttribute("MapId", mapId)
	local gates = skeleton(model, origin, T)
	local L = (T.layout or defaultLayout)(model, origin, T)
	T.dress(model, origin, L)
	arena.gates = gates
	arena.lanes = L.lanes
	arena.spawns = spawnSpots(origin, L.spawnAngles, L.spawnRadius)
	arena.baddieCFrame = CFrame.new(origin + V(0, 1.05, 0))
	arena.radius = R
	arena.mapId = mapId
	ArenaNav.build(arena)
end

function ArenaBuilder.build(parent, index, origin, mapId)
	mapId = if THEMES[mapId] then mapId else Config.DefaultMap
	local model = Instance.new("Model")
	model.Name = "Arena" .. index
	model:SetAttribute("Origin", origin)
	local enemies = Instance.new("Folder")
	enemies.Name = "Enemies"
	enemies.Parent = model
	local arena = {
		index = index,
		origin = origin,
		model = model,
		enemiesFolder = enemies,
	}
	fill(arena, mapId)
	model.Parent = parent
	CollectionService:AddTag(model, "Arena")
	return arena
end

-- re-dress an idle arena slot as another map, in place: the arena table, its model and its
-- Enemies folder stay the same objects (matches + clients keep their references)
function ArenaBuilder.rebuild(arena, mapId)
	mapId = if THEMES[mapId] then mapId else Config.DefaultMap
	for _, child in arena.model:GetChildren() do
		if child ~= arena.enemiesFolder then
			child:Destroy()
		end
	end
	fill(arena, mapId)
end

return ArenaBuilder
