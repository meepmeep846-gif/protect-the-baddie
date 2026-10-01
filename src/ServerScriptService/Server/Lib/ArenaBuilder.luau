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
local SPAWN_DEPTH = 9 -- enemies appear this far behind the wall line (then walk out through the portal)
ArenaBuilder.RADIUS = R
ArenaBuilder.BARRIER_GROUP = "ArenaBarrier" -- collides with players, not with the Enemies group
ArenaBuilder.ENEMY_GUARD_GROUP = "EnemyGuard" -- collides with enemies, not with players (Default)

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
	local wallH = T.wallHeight or 12
	local H = T.gateHeight or wallH -- the opening can be lower than the wall (indoor maps)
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
	-- a lintel closes the wall above a gate that is lower than the wall
	if wallH > H + 9 then
		K.part(model, "GateLintel", V(width + 12, wallH - (H + 9), 3), along(at2(0, 0, H + 9 + (wallH - H - 9) / 2)), T.wall, T.wallMat or Enum.Material.SmoothPlastic)
	end
	-- players can't enter the tunnel (enemies walk straight through: see BARRIER_GROUP)
	K.blocker(model, "SpawnBarrier", V(width + 2, 70, 1.5), along(at2(3, 0, 35)), ArenaBuilder.BARRIER_GROUP)
	return P(o, G, R + SPAWN_DEPTH)
end

-- the gates bosses come through get a red BOSS sign + warning lights (players learn where to
-- set up for a boss wave)
local function bossGate(model, o, G, T)
	local H = T.gateHeight or T.wallHeight or 12
	local a = math.rad(G)
	local dir = V(math.cos(a), 0, math.sin(a))
	local base = o + dir * R
	local pos = base - dir * 3.5 + V(0, H + 7, 0)
	local sign = K.part(model, "BossSign", V(13, 3.2, 0.4), CFrame.lookAt(pos, pos - dir), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "BossSignGlow", V(13.8, 4, 0.2), CFrame.lookAt(pos + dir * 0.25, pos - dir), C.Red, NEON, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 25), "BOSS GATE", UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), C.Red, Enum.Font.LuckiestGuy)
	local tan = V(-dir.Z, 0, dir.X)
	for _, side in { -1, 1 } do
		local lamp = K.ball(model, "BossLamp", 1.8, base - dir * 0.5 + tan * (side * (GATE_HALF + 2.5)) + V(0, H + 10, 0), C.Red, NEON, { canCollide = false, shadow = false })
		K.light(lamp, C.Red, 26, 1.4)
	end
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
	-- nobody leaves the arena: an invisible wall from the top of the real one up to y = 70, on its
	-- inner face (no ledge on top of the wall to camp on)
	K.arcWall(model, "Boundary", o + V(0, H, 0), R - 1, 70 - H, 1, gaps, nil, nil, { invisible = true, maxSeg = 40 })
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

local function tikiTorch(model, pos)
	K.part(model, "Tiki", V(0.5, 6, 0.5), CFrame.new(pos + V(0, 3, 0)), rgb(140, 95, 55), Enum.Material.Wood)
	local bowl = K.part(model, "TikiBowl", V(1.3, 1, 1.3), CFrame.new(pos + V(0, 6.3, 0)), rgb(110, 70, 40), Enum.Material.Wood)
	local flame = Instance.new("Fire")
	flame.Size = 2.5
	flame.Heat = 5
	flame.Parent = bowl
	K.light(bowl, C.Orange, 14, 1.2)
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

local function speakerStack(model, pos, a, color, boxes)
	local cf = CFrame.new(pos) * CFrame.Angles(0, a, 0)
	for i = 0, (boxes or 3) - 1 do
		local box = cf * CFrame.new(0, 2 + i * 4, 0)
		K.part(model, "Speaker", V(4.4, 4, 3.6), box, rgb(20, 18, 25))
		local cone = K.part(model, "Cone", V(0.3, 2.6, 2.6), box * CFrame.new(0, 0, -1.85) * K.ROT_FWD, color, NEON, { shape = K.CYL, canCollide = false })
		cone:SetAttribute("PulseScale", 0.15)
		K.tag(cone, "Pulse")
	end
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
	-- side areas behind the other two gazebos: a duck pond with a little bridge, a playground
	local pond = P(o, 135, 84)
	K.part(model, "PondRim", V(0.6, 17, 17), CFrame.new(pond + V(0, 0.3, 0)) * K.ROT_UP, rgb(170, 160, 150), Enum.Material.Cobblestone, { shape = K.CYL, canCollide = false })
	K.part(model, "Pond", V(0.4, 15, 15), CFrame.new(pond + V(0, 0.45, 0)) * K.ROT_UP, rgb(70, 160, 210), Enum.Material.Glass, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.2 })
	for i = 0, 2 do
		local duck = K.ball(model, "Duck", 1.2, pond + V(math.cos(i * 2.1) * 4, 0.9, math.sin(i * 2.1) * 4), rgb(255, 225, 60), Enum.Material.SmoothPlastic, { canCollide = false })
		duck:SetAttribute("BobAmp", 0.15)
		K.tag(duck, "Bob")
	end
	for _, s2 in { -1, 1 } do
		K.part(model, "LilyPad", V(0.1, 2.2, 2.2), CFrame.new(pond + V(s2 * 3, 0.68, s2 * -2.5)) * K.ROT_UP, rgb(80, 170, 80), Enum.Material.Grass, { shape = K.CYL, canCollide = false, shadow = false })
	end
	local play = P(o, 315, 84)
	local pdir = (play - o).Unit
	local ptan = V(-pdir.Z, 0, pdir.X)
	for _, s2 in { -1, 1 } do
		K.beam(model, "SwingFrame", play + ptan * (s2 * 4) + pdir * 1.6, play + ptan * (s2 * 4) + V(0, 7, 0), 0.4, C.Cyan, Enum.Material.Metal, { canCollide = false })
		K.beam(model, "SwingFrame", play + ptan * (s2 * 4) - pdir * 1.6, play + ptan * (s2 * 4) + V(0, 7, 0), 0.4, C.Cyan, Enum.Material.Metal, { canCollide = false })
	end
	K.beam(model, "SwingBar", play - ptan * 4 + V(0, 7, 0), play + ptan * 4 + V(0, 7, 0), 0.35, C.Pink, Enum.Material.Metal, { canCollide = false })
	for _, s2 in { -1.6, 1.6 } do
		K.beam(model, "SwingChain", play + ptan * s2 + V(0, 7, 0), play + ptan * s2 + V(0, 2, 0), 0.1, rgb(200, 200, 210), Enum.Material.Metal, { canCollide = false, shadow = false })
		local seat = K.part(model, "SwingSeat", V(1.8, 0.25, 0.9), CFrame.lookAt(play + ptan * s2 + V(0, 2, 0), play + ptan * s2 + V(0, 2, 0) + pdir), C.Yellow, Enum.Material.SmoothPlastic, { canCollide = false })
		seat:SetAttribute("MoveOffset", pdir * 0.8)
		seat:SetAttribute("MovePeriod", 2.4)
		K.tag(seat, "Mover")
	end
	K.part(model, "SlideTower", V(3, 4, 3), CFrame.new(play + ptan * 9 + V(0, 2, 0)), C.Purple, Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "Slide", V(2.4, 0.3, 8), CFrame.lookAt(play + ptan * 9 - pdir * 3.6 + V(0, 2.1, 0), play + ptan * 9 - pdir * 7 + V(0, 0.2, 0)), C.Yellow, Enum.Material.SmoothPlastic, { canCollide = false })
	-- neon fireflies drifting round the rim trees
	for _, deg in { 30, 120, 210, 300 } do
		local spot = K.part(model, "Fireflies", V(1, 1, 1), CFrame.new(P(o, deg, 88, 5)), C.White, nil, { transparency = 1, canCollide = false, shadow = false })
		local pe = K.sparkles(spot, if deg % 180 == 30 then C.Pink else C.Cyan, 3, 0.35)
		pe.Speed = NumberRange.new(0.5, 1.2)
		pe.Lifetime = NumberRange.new(2, 4)
		pe.Acceleration = V(0, 0.3, 0)
	end
	-- easter egg: her initials carved in a tree by the pond
	local carving = K.part(model, "Carving", V(1.2, 0.9, 0.1), CFrame.lookAt(P(o, 147, 90.15, 3.4), o + V(0, 3.4, 0)), rgb(255, 120, 190), NEON, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(carving, Enum.NormalId.Front, 40), "B <3", UDim2.fromScale(1, 1), UDim2.new(), rgb(255, 230, 245), Enum.Font.FredokaOne)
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
	-- (posts between the spawn axes and the hedge openings: nothing in a fresh spawn's face)
	for _, deg in { 22.5, 112.5, 202.5, 292.5 } do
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
	-- rooftop billboards: it's her city
	for i, b in { { 20, "SLAY" }, { 110, "BADDIE" }, { 300, "PROTECT HER" } } do
		local pos = P(o, b[1], 175, 62 + i * 6)
		local cf = CFrame.lookAt(pos, V(o.X, pos.Y, o.Z))
		local board = K.part(model, "Billboard", V(30, 10, 1), cf, C.Dark, Enum.Material.SmoothPlastic, { canCollide = false, shadow = false })
		K.part(model, "BillboardGlow", V(31.5, 11.5, 0.4), cf * CFrame.new(0, 0, 0.6), if i == 2 then C.Pink else C.Cyan, NEON, { canCollide = false, shadow = false })
		K.textLabel(K.surfaceGui(board, Enum.NormalId.Front, 8), b[2], UDim2.fromScale(0.92, 0.8), UDim2.fromScale(0.04, 0.1), if i == 2 then C.Pink else C.Yellow, Enum.Font.LuckiestGuy)
		for _, x in { -10, 10 } do
			K.part(model, "BillboardLeg", V(0.8, 6, 0.8), cf * CFrame.new(x, -8, 0.8), rgb(60, 45, 80), Enum.Material.Metal, { canCollide = false, shadow = false })
		end
		-- the building it stands on
		local roof = pos.Y - 11
		K.part(model, "BillboardTower", V(28, roof - o.Y, 24), cf * CFrame.new(0, -5 - 11 - (roof - o.Y) / 2 + 5, 6), rgb(50, 38, 78), Enum.Material.Concrete, { canCollide = false, shadow = false })
		K.part(model, "TowerLights", V(22, 0.8, 0.3), cf * CFrame.new(0, -26, -6.1), if i == 2 then C.Cyan else C.Pink, NEON, { canCollide = false, shadow = false })
	end
end

----------------------------------------------------------------------
-- BEACH PARTY pieces
----------------------------------------------------------------------
-- everything outside the wall sits on this (no more floating in the void)
local function outerGround(model, o, radius, color, material, y)
	K.part(model, "OuterGround", V(2, radius * 2, radius * 2), CFrame.new(o + V(0, (y or -0.2) - 1, 0)) * K.ROT_UP, color, material, { shape = K.CYL, canCollide = false, shadow = false })
end

-- a low, wide sand dune: players can hop on top, enemies walk around it
local function dune(model, pos, radius, color)
	K.part(model, "Dune", V(2.2, radius * 2, radius * 2), CFrame.new(pos + V(0, 1.1, 0)) * K.ROT_UP, color, Enum.Material.Sand, { shape = K.CYL })
	K.part(model, "DuneTop", V(1.2, radius * 1.4, radius * 1.4), CFrame.new(pos + V(0, 2.8, 0)) * K.ROT_UP, color:Lerp(rgb(255, 255, 255), 0.06), Enum.Material.Sand, { shape = K.CYL })
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2 + 0.3
		K.ball(model, "DuneEdge", 3.6, pos + V(math.cos(a) * (radius - 0.6), 0.3, math.sin(a) * (radius - 0.6)), color, Enum.Material.Sand, { canCollide = false, shadow = false })
	end
	for i = 0, 2 do
		local a = i * 2.1 + radius
		K.part(model, "DuneGrass", V(0.25, 2.2, 0.25), CFrame.new(pos + V(math.cos(a) * radius * 0.4, 4, math.sin(a) * radius * 0.4)) * CFrame.Angles(0.25, a, 0.2), rgb(120, 170, 70), Enum.Material.Grass, { canCollide = false, shadow = false })
	end
end

-- lifeguard station: a solid hut you can stand on (perch), ramp up the side
local function lifeguardStation(model, o, deg, radius, rampSide)
	local h = 8
	local center = P(o, deg, radius)
	local out = (center - o).Unit
	local tan = V(-out.Z, 0, out.X)
	local cf = CFrame.lookAt(center, center + out)
	K.part(model, "StationBase", V(11, h - 0.5, 11), cf * CFrame.new(0, (h - 0.5) / 2, 0), rgb(245, 245, 240), Enum.Material.WoodPlanks)
	for i = 0, 2 do
		K.part(model, "StationStripe", V(11.1, 0.7, 11.1), cf * CFrame.new(0, 1.5 + i * 2.2, 0), rgb(240, 70, 70), Enum.Material.WoodPlanks, { canCollide = false })
	end
	K.part(model, "StationDeck", V(12, 0.5, 12), cf * CFrame.new(0, h - 0.25, 0), rgb(200, 150, 100), Enum.Material.WoodPlanks)
	for _, side in { { 0, 1 }, { 0, -1 }, { -rampSide, 0 } } do
		local size = if side[1] ~= 0 then V(0.4, 1.3, 12) else V(12, 1.3, 0.4)
		K.part(model, "Railing", size, cf * CFrame.new(side[1] * 5.8, h + 0.65, side[2] * 5.8), rgb(255, 255, 255), Enum.Material.WoodPlanks)
	end
	-- the little lookout hut + red roof + a rescue buoy
	K.part(model, "LookoutHut", V(5, 4, 5), cf * CFrame.new(-rampSide * 2.5, h + 2, 2.5), rgb(250, 250, 245), Enum.Material.WoodPlanks, { canCollide = false })
	K.part(model, "LookoutRoof", V(7, 0.6, 7), cf * CFrame.new(-rampSide * 2.5, h + 4.4, 2.5), rgb(235, 60, 60), Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "Buoy", V(0.8, 3, 3), cf * CFrame.new(-rampSide * 5.95, h - 2, 0) * K.ROT_FWD * CFrame.Angles(0, math.rad(90), 0), rgb(255, 120, 60), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false })
	local flagPole = K.part(model, "FlagPole", V(0.25, 7, 0.25), cf * CFrame.new(-rampSide * 5.2, h + 3.5, -5.2), rgb(255, 255, 255), Enum.Material.Metal, { canCollide = false })
	K.part(model, "Flag", V(0.1, 1.6, 2.6), flagPole.CFrame * CFrame.new(0, 2.6, 1.3), rgb(255, 210, 60), Enum.Material.Fabric, { canCollide = false })
	local edge = center + tan * (rampSide * 6) + V(0, h, 0)
	K.ramp(model, "Ramp", edge, tan * rampSide, 17, 5.5, rgb(200, 150, 100), Enum.Material.WoodPlanks)
	local padPos = center - out * 9
	local pad = K.part(model, "BouncePad", V(0.6, 5, 5), CFrame.new(padPos + V(0, 0.3, 0)) * K.ROT_UP, C.Cyan, NEON, { shape = K.CYL })
	pad:SetAttribute("BouncePower", 84)
	K.tag(pad, "Bounce")
	K.part(model, "BounceRing", V(0.5, 6.2, 6.2), CFrame.new(padPos + V(0, 0.2, 0)) * K.ROT_UP, rgb(255, 255, 255), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false })
end

-- a long raised pier deck against the wall (perch): a ramp at the far end, a bounce pad in front
local function pierDeck(model, o, deg, radius, length, rampSide)
	local h = 6
	local center = P(o, deg, radius)
	local out = (center - o).Unit
	local tan = V(-out.Z, 0, out.X)
	local cf = CFrame.lookAt(center, center + out)
	local plank = rgb(170, 120, 80)
	-- solid pilings block (enemies can't wander underneath, no dead strip behind it), planked top
	local depth = R - 1.5 - radius + 4.5
	K.part(model, "PierBase", V(length, h - 0.5, depth), cf * CFrame.new(0, (h - 0.5) / 2, -(depth / 2 - 4.5)), rgb(120, 85, 60), Enum.Material.WoodPlanks)
	K.part(model, "PierDeck", V(length + 1, 0.5, depth + 1), cf * CFrame.new(0, h - 0.25, -(depth / 2 - 4.5)), plank, Enum.Material.WoodPlanks)
	for i = -2, 2 do
		local post = K.part(model, "PierPost", V(0.7, 4, 0.7), cf * CFrame.new(i * length / 4.4, h + 2, 4.6), rgb(140, 100, 70), Enum.Material.Wood, { canCollide = false })
		if i % 2 == 0 then
			local bulb = K.ball(model, "PierLight", 1, post.CFrame.Position + V(0, 2.3, 0), rgb(255, 230, 160), NEON, { canCollide = false })
			K.light(bulb, rgb(255, 220, 150), 16, 0.8)
		end
	end
	-- string lights along the inner edge
	K.beam(model, "StringLights", (cf * CFrame.new(-length / 2, h + 4.2, 4.6)).Position, (cf * CFrame.new(length / 2, h + 4.2, 4.6)).Position, 0.18, C.Yellow, NEON, { canCollide = false, shadow = false })
	-- the ramp swings ~20 deg in toward the arena: you come down facing the action, and it
	-- doesn't pinch the strip along the wall shut
	local edge = center + tan * (rampSide * (length / 2 + 0.5)) - out * 1 + V(0, h, 0)
	K.ramp(model, "Ramp", edge, (tan * rampSide - out * 0.36).Unit, 13, 6, plank, Enum.Material.WoodPlanks)
	local padPos = center - out * 8 - tan * (rampSide * length * 0.25)
	local pad = K.part(model, "BouncePad", V(0.6, 5, 5), CFrame.new(padPos + V(0, 0.3, 0)) * K.ROT_UP, C.Cyan, NEON, { shape = K.CYL })
	pad:SetAttribute("BouncePower", 78)
	K.tag(pad, "Bounce")
	K.part(model, "BounceRing", V(0.5, 6.2, 6.2), CFrame.new(padPos + V(0, 0.2, 0)) * K.ROT_UP, rgb(255, 255, 255), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false })
end

local function beachChair(model, pos, faceDeg, color)
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg - 90), 0)
	K.part(model, "ChairSeat", V(2.2, 0.3, 3), cf * CFrame.new(0, 0.9, 0), color, Enum.Material.Fabric, { canCollide = false })
	K.part(model, "ChairBack", V(2.2, 0.3, 2.6), cf * CFrame.new(0, 1.7, 1.9) * CFrame.Angles(math.rad(55), 0, 0), color, Enum.Material.Fabric, { canCollide = false })
	K.part(model, "ChairFrame", V(2.4, 0.8, 0.2), cf * CFrame.new(0, 0.4, -1.4), rgb(240, 240, 240), Enum.Material.Metal, { canCollide = false })
end

local function surfboard(model, pos, deg, color)
	K.part(model, "Surfboard", V(1.8, 7.5, 0.3), CFrame.new(pos + V(0, 3.4, 0)) * CFrame.Angles(0, math.rad(deg), math.rad(8)), color, Enum.Material.SmoothPlastic)
	K.part(model, "SurfStripe", V(0.4, 7.4, 0.32), CFrame.new(pos + V(0, 3.4, 0)) * CFrame.Angles(0, math.rad(deg), math.rad(8)), rgb(255, 255, 255), Enum.Material.SmoothPlastic, { canCollide = false })
end

-- a tiki bar section of the defence ring: bamboo counter + thatch skirt
local function tikiRing(model, o, radius, openings)
	local parts = K.arcWall(model, "TikiBar", o, radius, 3.2, 2.6, openings, rgb(150, 105, 60), Enum.Material.Wood, { maxSeg = 8 })
	for _, p in parts do
		K.part(model, "BarTop", V(p.Size.X + 0.2, 0.35, 3.4), p.CFrame * CFrame.new(0, 1.75, 0), rgb(215, 170, 110), Enum.Material.WoodPlanks, { canCollide = false })
		K.part(model, "Thatch", V(p.Size.X + 0.2, 1, 0.5), p.CFrame * CFrame.new(0, 1, -1.45), rgb(225, 190, 110), Enum.Material.Grass, { canCollide = false, shadow = false })
	end
	for deg, half in openings do
		for _, s in { -1, 1 } do
			local a = deg + s * math.deg(math.asin((half + 1.3) / radius))
			tikiTorch(model, P(o, a + s * 3.5, radius))
		end
	end
end

local function beachLayout(model, o, T)
	-- THE DEFENCE RING: a tiki bar around her beach club, openings on the axes
	local openings = { [0] = 7, [90] = 7, [180] = 7, [270] = 7 }
	tikiRing(model, o, 22, openings)
	-- a dune on every avenue splits each gate's enemies; they pinch back together at the bar
	local sand = rgb(238, 214, 160)
	for _, G in GATES do
		dune(model, P(o, G, 58), 8, sand)
	end
	-- perches: two pier decks flanking the sea gate, two lifeguard stations inland
	pierDeck(model, o, 330, 86, 30, -1)
	pierDeck(model, o, 30, 86, 30, 1)
	lifeguardStation(model, o, 135, 64, 1)
	lifeguardStation(model, o, 225, 64, -1)
	local bend = { { 0, R - 10 }, { 12, 74 }, { 17, 58 }, { 11, 42 }, { 0, 30 }, { 0, 14 } }
	local lanes = {}
	for _, G in GATES do
		-- the sea gate (east) + the boardwalk gate (west) open from wave 1; bosses rise from the sea
		local extra = { minWave = if G == 0 or G == 180 then 1 else 3, boss = G == 0 }
		table.insert(lanes, lane(o, G, bend, extra))
		table.insert(lanes, lane(o, G, mirrored(bend), extra))
	end
	return { lanes = lanes, spawnAngles = { 45, 135, 225, 315 }, spawnRadius = 14 }
end

local function beachDress(model, o, L)
	local wood = rgb(185, 135, 90)
	-- lane paths: boardwalk planks the enemies follow
	for _, ln in L.lanes do
		local pts = { P(o, ln.gate, R - 2) }
		for _, p in ln.points do
			table.insert(pts, p)
		end
		for i = 1, #pts - 1 do
			strip(model, "Boardwalk", pts[i], pts[i + 1], 6, wood, Enum.Material.WoodPlanks, 0.06)
		end
	end
	-- her beach club: wooden deck, cabana canopy, string lights
	K.part(model, "ClubDeck", V(0.25, 40, 40), CFrame.new(o + V(0, 0.06, 0)) * K.ROT_UP, rgb(200, 150, 100), Enum.Material.WoodPlanks, { shape = K.CYL, canCollide = false, shadow = false })
	for _, deg in { 22.5, 112.5, 202.5, 292.5 } do
		K.part(model, "CabanaPost", V(0.8, 13, 0.8), CFrame.new(P(o, deg, 9.5, 6.5)), rgb(170, 125, 75), Enum.Material.Wood, { canCollide = false })
	end
	for i = 0, 7 do
		local a = i * 45
		local cf = CFrame.new(o + V(0, 14.2, 0)) * CFrame.Angles(0, math.rad(a), 0) * CFrame.new(0, 0, -5.5) * CFrame.Angles(math.rad(22), 0, 0)
		K.part(model, "Thatch", V(8.6, 0.5, 12), cf, rgb(225, 190, 110):Lerp(rgb(200, 160, 90), (i % 2) * 0.5), Enum.Material.Grass, { canCollide = false })
	end
	local topper = K.ball(model, "CabanaTop", 2.4, o + V(0, 16.6, 0), C.Cyan, NEON, { canCollide = false })
	K.light(topper, rgb(255, 230, 180), 30, 1.4)
	for _, deg in { 22.5, 112.5, 202.5, 292.5 } do
		local a, b = P(o, deg, 9.5, 12), P(o, deg + 90, 9.5, 12)
		K.beam(model, "StringLights", a, b, 0.15, C.Pink, NEON, { canCollide = false, shadow = false })
	end
	-- the lagoon: shallow water lapping in through the sea gate (walk right through it)
	local lagoonC, lagoonR = P(o, 0, R + 40), 70
	K.part(model, "Lagoon", V(0.2, lagoonR * 2, lagoonR * 2), CFrame.new(lagoonC + V(0, 0.12, 0)) * K.ROT_UP, rgb(30, 175, 215), Enum.Material.Glass, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.25 })
	K.part(model, "WetSand", V(0.15, lagoonR * 2 + 7, lagoonR * 2 + 7), CFrame.new(lagoonC + V(0, 0.07, 0)) * K.ROT_UP, rgb(195, 160, 110), Enum.Material.Sand, { shape = K.CYL, canCollide = false, shadow = false })
	for i = -3, 3 do
		local a = math.rad(180 + i * 11)
		local p1 = lagoonC + V(math.cos(a - 0.08) * (lagoonR + 0.6), 0, math.sin(a - 0.08) * (lagoonR + 0.6))
		local p2 = lagoonC + V(math.cos(a + 0.08) * (lagoonR + 0.6), 0, math.sin(a + 0.08) * (lagoonR + 0.6))
		local foam = strip(model, "Foam", p1, p2, 1.1, rgb(255, 255, 255), Enum.Material.SmoothPlastic, 0.18)
		foam:SetAttribute("BobAmp", 0.06)
		K.tag(foam, "Bob")
	end
	-- beach life between the lanes: umbrellas, towels, chairs, a volleyball court
	local colors = { C.Pink, C.Cyan, C.Yellow, C.Orange }
	for k, deg in { 38, 52, 128, 142, 218, 232 } do
		local r = if k % 2 == 0 then 44 else 50
		umbrella(model, P(o, deg, r), colors[k % 4 + 1])
		towel(model, P(o, deg + 3, r - 4), math.rad(deg), colors[(k + 1) % 4 + 1])
		beachChair(model, P(o, deg - 4, r - 3), deg + 180, colors[(k + 2) % 4 + 1])
	end
	-- volleyball court on the north-east sand
	local court = P(o, 315, 50)
	local cdir = (court - o).Unit
	local ctan = V(-cdir.Z, 0, cdir.X)
	for _, s in { -1, 1 } do
		K.part(model, "NetPost", V(0.5, 8, 0.5), CFrame.new(court + ctan * (s * 8) + V(0, 4, 0)), rgb(250, 250, 250), Enum.Material.Metal)
	end
	K.part(model, "Net", V(16, 2.4, 0.1), CFrame.lookAt(court + V(0, 6.6, 0), court + V(0, 6.6, 0) + cdir), rgb(255, 255, 255), Enum.Material.Fabric, { canCollide = false, transparency = 0.35 })
	K.ball(model, "BeachBall", 2, court + cdir * 4 + V(0, 1, 0), C.Pink, Enum.Material.SmoothPlastic, { canCollide = false })
	for _, s in { -1, 1 } do
		strip(model, "CourtLine", court + ctan * (s * 8) - cdir * 9, court + ctan * (s * 8) + cdir * 9, 0.3, rgb(255, 255, 255), Enum.Material.SmoothPlastic, 0.08)
	end
	-- seagulls wheeling over the sea side (the client flies them: Orbit)
	for i = 1, 4 do
		local gull = K.part(model, "Seagull", V(2.2, 0.2, 0.8), CFrame.new(P(o, 0, 70, 30)), rgb(250, 250, 250), Enum.Material.SmoothPlastic, { canCollide = false, shadow = false })
		gull:SetAttribute("Center", P(o, 0, 75, 28 + i * 3))
		gull:SetAttribute("Radius", 18 + i * 8)
		gull:SetAttribute("Speed", (if i % 2 == 0 then -1 else 1) * 0.4)
		gull:SetAttribute("Phase", i * 2.3)
		gull:SetAttribute("Wobble", 1.5)
		K.tag(gull, "Orbit")
	end
	-- the PARTY: a beach DJ booth with a light-up dance floor (the client flashes the tiles)
	local dj = P(o, 243, 83)
	local djcf = CFrame.lookAt(dj, V(o.X, dj.Y, o.Z))
	K.part(model, "DJStage", V(14, 1.2, 7), djcf * CFrame.new(0, 0.6, 1), rgb(160, 115, 75), Enum.Material.WoodPlanks)
	K.part(model, "DJDesk", V(8, 3, 2), djcf * CFrame.new(0, 2.7, 0.5), rgb(30, 28, 36), Enum.Material.SmoothPlastic)
	K.part(model, "DJDeskGlow", V(8.2, 0.3, 2.2), djcf * CFrame.new(0, 4.25, 0.5), C.Cyan, NEON, { canCollide = false, shadow = false })
	for _, x in { -5.6, 5.6 } do
		speakerStack(model, (djcf * CFrame.new(x, 1.2, 2)).Position, math.rad(90 - 243), if x > 0 then C.Pink else C.Cyan, 2)
	end
	local djSign = K.part(model, "DJSign", V(12, 2.6, 0.4), djcf * CFrame.new(0, 10.6, 3.6), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "DJSignGlow", V(12.8, 3.4, 0.2), djcf * CFrame.new(0, 10.6, 3.85), C.Pink, NEON, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(djSign, Enum.NormalId.Front, 30), "BEACH PARTY", UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), C.Yellow, Enum.Font.LuckiestGuy)
	for _, x in { -6, 6 } do
		K.part(model, "DJSignPost", V(0.5, 9.4, 0.5), djcf * CFrame.new(x, 4.7, 3.8), rgb(120, 85, 55), Enum.Material.Wood, { canCollide = false })
	end
	for x = -1, 1 do
		for z = 1, 3 do
			local t = K.part(model, "DanceTile", V(3.8, 0.1, 3.8), djcf * CFrame.new(x * 4, 0.12, -2.5 - z * 4), if (x + z) % 2 == 0 then C.Pink else C.Cyan, NEON, { canCollide = false, shadow = false })
			t:SetAttribute("Phase", (x * 3 + z * 5) % 7)
			K.tag(t, "DanceTile")
		end
	end
	-- sandcastles + surfboards on the south-west dunes
	sandcastle(model, P(o, 200, 76))
	-- easter egg: somebody wrote in the sand by the castle
	local writing = K.part(model, "SandWriting", V(9, 0.06, 3), CFrame.lookAt(P(o, 207, 70, 0.04), o + V(0, 0.04, 0)), rgb(225, 195, 140), Enum.Material.Sand, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(writing, Enum.NormalId.Top, 20), "THE BADDIE WAS HERE", UDim2.fromScale(1, 1), UDim2.new(), rgb(170, 130, 90), Enum.Font.Fondamento, rgb(200, 165, 115))
	sandcastle(model, P(o, 160, 78))
	for i, deg in { 112, 116, 120 } do
		surfboard(model, P(o, deg, 90), deg + 90, colors[i])
	end
	-- palms around the rim (clear of the avenues)
	for q = 0, 3 do
		for k, d in { 24, 36, 56, 66 } do
			local deg = q * 90 + d
			-- (no palms by the pier decks: they'd box in the strip behind the ramps)
			if not (q == 0 and d <= 56) and not (q == 3 and d >= 36) then
				K.palm(model, P(o, deg, 90 - (k % 2) * 3), (P(o, deg, 1) - o).Unit * -0.35, 6 + (k % 2))
			end
		end
	end
	-- tiki torches + crates at the land gate (west) boardwalk entrance
	crate(model, P(o, 196, 84), 0.3)
	crate(model, P(o, 164, 84), -0.4)
	-- outside: ocean to the east, the beach + palm forest to the west, islands, a lighthouse
	outerGround(model, o, 255, rgb(40, 150, 210), Enum.Material.SmoothPlastic, -1.2)
	K.part(model, "BeachLand", V(2, 300, 300), CFrame.new(o + V(-95, -1.05, 0)) * K.ROT_UP, rgb(232, 210, 150), Enum.Material.Sand, { shape = K.CYL, canCollide = false, shadow = false })
	K.part(model, "Shallows", V(2, 316, 316), CFrame.new(o + V(-95, -1.15, 0)) * K.ROT_UP, rgb(110, 210, 230), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false, shadow = false })
	for i = 0, 9 do
		local deg = 110 + i * 14
		K.palm(model, P(o, deg, 120 + (i % 3) * 14, -1), V(math.cos(i), 0, math.sin(i)) * 0.4, 7 + i % 3)
	end
	for _, isle in { { 20, 175, 22 }, { -35, 205, 16 }, { 55, 215, 12 } } do
		-- a sand dome mostly under the water line
		local size = isle[3] * 2.4
		local top = P(o, isle[1], isle[2], -1.2 + isle[3] * 0.22)
		K.ball(model, "Island", size, top - V(0, size / 2, 0), rgb(232, 210, 150), Enum.Material.Sand, { canCollide = false, shadow = false })
		K.palm(model, top - V(0, 0.4, 0), V(0.3, 0, 0.2), 6)
	end
	-- lighthouse on a rock
	local lh = P(o, 62, 150, -1)
	K.part(model, "LighthouseRock", V(18, 6, 16), CFrame.new(lh + V(0, 2, 0)), rgb(110, 105, 100), Enum.Material.Rock, { canCollide = false })
	for i = 0, 5 do
		K.part(model, "Lighthouse", V(4, 7 - i * 0.3, 7 - i * 0.3), CFrame.new(lh + V(0, 8.5 + i * 4, 0)) * K.ROT_UP, if i % 2 == 0 then rgb(250, 250, 250) else rgb(230, 60, 60), Enum.Material.SmoothPlastic, { shape = K.CYL, canCollide = false })
	end
	local lamp = K.ball(model, "LighthouseLamp", 4, lh + V(0, 33, 0), rgb(255, 245, 190), NEON, { canCollide = false })
	K.light(lamp, rgb(255, 240, 180), 40, 1.5)
	-- a sailboat drifting off the sea gate
	local boat = P(o, 8, 160, -1)
	K.part(model, "Hull", V(6, 3, 18), CFrame.lookAt(boat, boat + V(1, 0, 0.3)) * CFrame.new(0, 1, 0), rgb(250, 250, 250), Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "Mast", V(0.5, 20, 0.5), CFrame.new(boat + V(0, 12, 0)), rgb(200, 170, 130), Enum.Material.Wood, { canCollide = false })
	K.part(model, "Sail", V(0.2, 16, 9), CFrame.lookAt(boat + V(0, 12, 0), boat + V(1, 12, 0.3)) * CFrame.new(0, 0, 4.6) * CFrame.Angles(0, math.rad(90), 0), C.Pink, Enum.Material.Fabric, { canCollide = false, class = "WedgePart" })
end

----------------------------------------------------------------------
-- GLAM MALL pieces
----------------------------------------------------------------------
local MALL_STORES = {
	{ "SLAY", C.Pink }, { "DRIP", C.Cyan }, { "BOBA", rgb(190, 140, 90) }, { "NAILS", C.Purple },
	{ "GLAM", C.Yellow }, { "SNEAKS", C.Green }, { "PETS", C.Orange }, { "SALE!", C.Red },
}
local MEZZ_H = 9 -- mezzanine floor height (a perch all the way round)
local MEZZ_IN = 86 -- inner edge of the mezzanine

-- a shop front on the mezzanine's face, facing the atrium
local function shopFront(model, o, deg, store)
	local name, color = store[1], store[2]
	local pos = P(o, deg, MEZZ_IN - 0.2)
	local cf = CFrame.lookAt(pos, V(o.X, pos.Y, o.Z))
	K.part(model, "ShopGlow", V(14, 6, 0.2), cf * CFrame.new(0, 3.6, 0.05), color:Lerp(rgb(255, 255, 255), 0.65), NEON, { canCollide = false, shadow = false })
	K.part(model, "ShopWindow", V(14, 6, 0.2), cf * CFrame.new(0, 3.6, -0.15), rgb(200, 230, 255), Enum.Material.Glass, { canCollide = false, shadow = false, transparency = 0.45, reflectance = 0.25 })
	K.part(model, "ShopFrame", V(15, 0.5, 0.5), cf * CFrame.new(0, 6.8, -0.25), rgb(240, 225, 190), Enum.Material.Metal, { canCollide = false })
	for _, x in { -7.3, 7.3 } do
		K.part(model, "ShopFrame", V(0.5, 7, 0.5), cf * CFrame.new(x, 3.5, -0.25), rgb(240, 225, 190), Enum.Material.Metal, { canCollide = false })
	end
	-- mannequins in the window
	for _, x in { -4, 0, 4 } do
		K.part(model, "Mannequin", V(1.1, 3.4, 0.7), cf * CFrame.new(x, 2.4, 0.25), rgb(250, 245, 245), Enum.Material.SmoothPlastic, { canCollide = false })
		K.ball(model, "MannequinHead", 0.9, (cf * CFrame.new(x, 4.6, 0.25)).Position, rgb(250, 245, 245), Enum.Material.SmoothPlastic, { canCollide = false })
		K.part(model, "Outfit", V(1.3, 1.8, 0.8), cf * CFrame.new(x, 2.9, 0.2), color, Enum.Material.Fabric, { canCollide = false })
	end
	local sign = K.part(model, "ShopSign", V(10, 1.8, 0.4), cf * CFrame.new(0, 8, -0.4), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "ShopSignGlow", V(10.6, 2.4, 0.2), cf * CFrame.new(0, 8, -0.15), color, NEON, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 30), name, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), color, Enum.Font.LuckiestGuy)
end

-- big store signs on the upper floor (outer wall, above the mezzanine)
local function upperSign(model, o, deg, store)
	local pos = P(o, deg, R - 1.7)
	local cf = CFrame.lookAt(pos, V(o.X, pos.Y, o.Z))
	local sign = K.part(model, "UpperSign", V(16, 4, 0.5), cf * CFrame.new(0, MEZZ_H + 9, 0), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	K.part(model, "UpperSignGlow", V(17, 5, 0.2), cf * CFrame.new(0, MEZZ_H + 9, 0.3), store[2], NEON, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 25), store[1], UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), store[2], Enum.Font.LuckiestGuy)
	K.part(model, "UpperWindow", V(18, 6, 0.2), cf * CFrame.new(0, MEZZ_H + 3.6, 0.3), store[2]:Lerp(rgb(255, 255, 255), 0.7), NEON, { canCollide = false, shadow = false, transparency = 0.2 })
end

-- an escalator up to the mezzanine: a ramp with steel sides + neon handrails. It really runs:
-- an anchored part with a velocity is a conveyor (up or down), no script needed
local function escalator(model, o, deg, goingUp)
	local top = P(o, deg, MEZZ_IN, MEZZ_H)
	local down = -(top - V(o.X, top.Y, o.Z)).Unit
	local length = 20
	local ramp = K.ramp(model, "Escalator", top, down, length, 7, rgb(120, 125, 140), Enum.Material.DiamondPlate)
	local surfaceUp = (V(0, MEZZ_H, 0) - down * length).Unit
	ramp.AssemblyLinearVelocity = surfaceUp * (if goingUp then 9 else -9)
	ramp:SetAttribute("Escalator", if goingUp then "Up" else "Down")
	local side = V(-down.Z, 0, down.X)
	for _, s in { -1, 1 } do
		local a = top + side * (s * 3.9) + V(0, 1.4, 0)
		local b = top + down * length + side * (s * 3.9) + V(0, 1.4 - MEZZ_H, 0)
		K.beam(model, "EscalatorSide", a - V(0, 1.2, 0), b - V(0, 1.2, 0), 0.8, rgb(235, 235, 245), Enum.Material.Metal, { canCollide = false })
		K.beam(model, "Handrail", a, b, 0.3, C.Pink, NEON, { canCollide = false, shadow = false })
	end
end

-- a kiosk island in the middle of an aisle
local function mallKiosk(model, pos, faceDeg, store, text)
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg - 90), 0)
	K.part(model, "KioskBase", V(9, 3.6, 14), cf * CFrame.new(0, 1.8, 0), rgb(250, 245, 250), Enum.Material.Marble)
	K.part(model, "KioskTrim", V(9.2, 0.4, 14.2), cf * CFrame.new(0, 3.7, 0), store[2], NEON, { canCollide = false, shadow = false })
	for _, x in { -3.8, 3.8 } do
		for _, z in { -6.3, 6.3 } do
			K.part(model, "KioskPost", V(0.4, 4.4, 0.4), cf * CFrame.new(x, 6.1, z), rgb(235, 220, 180), Enum.Material.Metal, { canCollide = false })
		end
	end
	K.part(model, "KioskRoof", V(10, 0.6, 15), cf * CFrame.new(0, 8.5, 0), store[2]:Lerp(rgb(255, 255, 255), 0.3), Enum.Material.SmoothPlastic, { canCollide = false })
	local sign = K.part(model, "KioskSign", V(0.4, 1.6, 8), cf * CFrame.new(0, 9.7, 0), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	for _, face in { Enum.NormalId.Left, Enum.NormalId.Right } do
		K.textLabel(K.surfaceGui(sign, face, 30), text, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), store[2], Enum.Font.LuckiestGuy)
	end
	for i = -1, 1 do
		K.part(model, "Merch", V(1.2, 1, 1.2), cf * CFrame.new(-2.5, 4.4, i * 4), MALL_STORES[(i + 3) % #MALL_STORES + 1][2], Enum.Material.SmoothPlastic, { canCollide = false })
	end
end

-- a marble planter island with an indoor palm
local function mallPlanter(model, pos, faceDeg)
	local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg - 90), 0)
	K.part(model, "PlanterIsland", V(9, 2.4, 8), cf * CFrame.new(0, 1.2, 0), rgb(245, 240, 245), Enum.Material.Marble)
	K.part(model, "PlanterTrim", V(9.3, 0.3, 8.3), cf * CFrame.new(0, 2.5, 0), C.Yellow, Enum.Material.Metal, { canCollide = false })
	K.part(model, "PlanterSoil", V(8.4, 0.2, 7.4), cf * CFrame.new(0, 2.45, 0), rgb(70, 55, 45), Enum.Material.Ground, { canCollide = false })
	K.palm(model, (cf * CFrame.new(0, 2.4, 0)).Position, V(0.2, 0, 0.1), 4)
	for _, x in { -3, 3 } do
		K.ball(model, "Shrub", 2.6, (cf * CFrame.new(x, 3.4, 2.4)).Position, rgb(70, 165, 85), Enum.Material.Grass, { canCollide = false })
	end
end

-- a glass-topped display counter (part of the diagonal partitions; players hop them)
local function displayCounter(model, a, b)
	local len = (b - a).Magnitude
	local cf = CFrame.lookAt((a + b) / 2, b)
	K.part(model, "Counter", V(3, 2.6, len), cf * CFrame.new(0, 1.3, 0), rgb(250, 245, 250), Enum.Material.Marble)
	K.part(model, "CounterGlass", V(2.6, 0.8, len - 0.4), cf * CFrame.new(0, 3, 0), rgb(210, 235, 255), Enum.Material.Glass, { transparency = 0.5, reflectance = 0.2 })
	K.part(model, "CounterGlow", V(2.2, 0.15, len - 0.8), cf * CFrame.new(0, 2.65, 0), C.Pink, NEON, { canCollide = false, shadow = false })
	for i = -1, 1, 2 do
		K.part(model, "Jewel", V(0.6, 0.6, 0.6), cf * CFrame.new(0, 2.9, i * len / 4) * CFrame.Angles(0, 0.7, 0.7), if i > 0 then C.Cyan else C.Yellow, NEON, { canCollide = false, shadow = false })
	end
end

local function mallLayout(model, o, T)
	-- the mezzanine: a balcony ring right round the atrium (gaps at the 4 corridors)
	local gaps = {}
	for _, G in GATES do
		gaps[G] = 14
	end
	local mezzR = (MEZZ_IN + R - 1.5) / 2
	K.arcWall(model, "Mezzanine", o, mezzR, MEZZ_H, R - 1.5 - MEZZ_IN, gaps, rgb(245, 235, 245), Enum.Material.Marble, { maxSeg = 12 })
	K.arcWall(model, "MezzanineFloor", o + V(0, MEZZ_H, 0), mezzR, 0.2, R - 1.5 - MEZZ_IN, gaps, rgb(235, 220, 235), Enum.Material.Marble, { maxSeg = 12, canCollide = false })
	K.arcWall(model, "MezzanineTrim", o + V(0, MEZZ_H - 0.5, 0), MEZZ_IN + 0.15, 0.45, 0.4, gaps, C.Pink, NEON, { maxSeg = 12, canCollide = false })
	local railGaps = {}
	for _, G in GATES do
		railGaps[G] = 14
		railGaps[G + 45] = 4
	end
	for _, p in K.arcWall(model, "GlassRail", o + V(0, MEZZ_H, 0), MEZZ_IN + 0.4, 2.6, 0.4, railGaps, rgb(210, 235, 255), Enum.Material.Glass, { maxSeg = 12 }) do
		p.Transparency = 0.55
		p.CastShadow = false
	end
	for gi, G in GATES do
		escalator(model, o, G + 45, gi % 2 == 1)
	end
	-- THE DEFENCE RING: a marble fountain basin around her runway, openings on the axes
	local basin = K.arcWall(model, "FountainBasin", o, 21, 3.2, 2.5, { [0] = 7, [90] = 7, [180] = 7, [270] = 7 }, rgb(250, 245, 250), Enum.Material.Marble, { maxSeg = 8 })
	for _, p in basin do
		K.part(model, "BasinTrim", V(p.Size.X, 0.3, 2.8), p.CFrame * CFrame.new(0, 1.75, 0), C.Yellow, Enum.Material.Metal, { canCollide = false })
	end
	-- display-counter partitions on the diagonals split the floor into four store halls
	for _, G in GATES do
		local d = G + 45
		displayCounter(model, P(o, d, 29), P(o, d, 41))
		displayCounter(model, P(o, d, 47), P(o, d, 59))
	end
	-- aisles: a kiosk then a planter island force a single-file S-weave down every aisle
	local function lat(l, r)
		return math.deg(math.asin(l / r))
	end
	local lanes = {}
	for gi, G in GATES do
		local s = if gi % 2 == 0 then -1 else 1
		mallKiosk(model, P(o, G + lat(7 * s, 66), 66), G, MALL_STORES[gi * 2 - 1], ({ "BOBA BAR", "PRETZELS", "PHONE CASES", "CANDY" })[gi])
		mallPlanter(model, P(o, G + lat(-7 * s, 40), 40), G)
		local pts = {
			{ 0, R - 10 },
			{ lat(-6.5 * s, 76), 76 },
			{ lat(-6.5 * s, 56), 56 },
			{ lat(6.5 * s, 46), 46 },
			{ lat(6.5 * s, 32), 32 },
			{ 0, 26 },
			{ 0, 14 },
		}
		-- the east + west corridors open first; bosses stride in from the north + south
		table.insert(lanes, lane(o, G, pts, { minWave = if G == 0 or G == 180 then 1 else 3, boss = G == 90 or G == 270 }))
	end
	return { lanes = lanes, spawnAngles = { 45, 135, 225, 315 }, spawnRadius = 13 }
end

local function mallDress(model, o, L)
	-- the marble floor gets an inlaid pattern: dark bands + a starburst between the aisles
	local floorTone = rgb(222, 212, 228)
	-- (largest first: each smaller disc pair sits a hair higher)
	for k, band in { { 84, 2 }, { 62, 2 }, { 30, 2.4 } } do
		local r, w = band[1], band[2]
		K.part(model, "Inlay", V(0.1, (r + w) * 2, (r + w) * 2), CFrame.new(o + V(0, 0.03 + k * 0.004, 0)) * K.ROT_UP, if k == 3 then rgb(235, 200, 120) else rgb(120, 95, 140), Enum.Material.Marble, { shape = K.CYL, canCollide = false, shadow = false })
		K.part(model, "InlayFill", V(0.1, r * 2, r * 2), CFrame.new(o + V(0, 0.032 + k * 0.004, 0)) * K.ROT_UP, floorTone, Enum.Material.Marble, { shape = K.CYL, canCollide = false, shadow = false })
	end
	for i = 0, 7 do
		local deg = i * 45 + 22.5
		strip(model, "InlayRay", P(o, deg, 33), P(o, deg, 82), 1.2, rgb(120, 95, 140), Enum.Material.Marble, 0.05)
	end
	-- aisle runners: carpet down each lane
	for _, ln in L.lanes do
		local pts = { P(o, ln.gate, R - 2) }
		for _, p in ln.points do
			table.insert(pts, p)
		end
		for i = 1, #pts - 2 do
			strip(model, "Runner", pts[i], pts[i + 1], 5, rgb(205, 60, 120), Enum.Material.Fabric, 0.07)
		end
	end
	-- her runway + fountain inside the basin
	K.part(model, "FountainWater", V(0.2, 39, 39), CFrame.new(o + V(0, 0.15, 0)) * K.ROT_UP, rgb(120, 210, 255), Enum.Material.Glass, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.35 })
	K.part(model, "Runway", V(6, 0.3, 36), CFrame.new(o + V(0, 0.2, 0)), rgb(255, 120, 190), Enum.Material.Fabric, { canCollide = false, shadow = false })
	K.part(model, "RunwayCross", V(36, 0.28, 6), CFrame.new(o + V(0, 0.19, 0)), rgb(255, 120, 190), Enum.Material.Fabric, { canCollide = false, shadow = false })
	for _, deg in { 22.5, 112.5, 202.5, 292.5 } do
		local jet = K.part(model, "FountainJet", V(9, 1.2, 1.2), CFrame.new(P(o, deg, 17, 4.5)) * K.ROT_UP, rgb(200, 240, 255), Enum.Material.Glass, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.3 })
		jet:SetAttribute("PulseScale", 0.25)
		K.tag(jet, "Pulse")
		K.ball(model, "JetSpray", 2.4, P(o, deg, 17, 9.2), rgb(220, 245, 255), Enum.Material.Glass, { canCollide = false, shadow = false, transparency = 0.4 })
	end
	-- shop fronts under the mezzanine + big signs above it
	local s = 0
	for _, G in GATES do
		for _, off in { 25, 65 } do
			s += 1
			shopFront(model, o, G + off, MALL_STORES[s])
			upperSign(model, o, G + off, MALL_STORES[(s + 3) % #MALL_STORES + 1])
		end
	end
	-- a food court on the mezzanine: cafe tables + umbrellas between the shops
	for k, deg in { 22, 68, 158, 202, 248, 292, 338 } do
		local tp = P(o, deg, MEZZ_IN + 5, MEZZ_H)
		K.part(model, "CafeTable", V(0.3, 3.2, 3.2), CFrame.new(tp + V(0, 2.5, 0)) * K.ROT_UP, rgb(250, 245, 250), Enum.Material.Marble, { shape = K.CYL, canCollide = false })
		K.part(model, "CafeLeg", V(0.3, 2.4, 0.3), CFrame.new(tp + V(0, 1.2, 0)), rgb(220, 200, 150), Enum.Material.Metal, { canCollide = false })
		K.part(model, "CafeUmbrella", V(0.25, 5.6, 5.6), CFrame.new(tp + V(0, 6.2, 0)) * K.ROT_UP, MALL_STORES[k % #MALL_STORES + 1][2], Enum.Material.Fabric, { shape = K.CYL, canCollide = false })
		K.part(model, "CafePole", V(0.2, 4, 0.2), CFrame.new(tp + V(0, 4.2, 0)), rgb(240, 240, 240), Enum.Material.Metal, { canCollide = false, shadow = false })
		for _, s2 in { -1, 1 } do
			K.part(model, "CafeChair", V(1.2, 1.6, 1.2), CFrame.new(P(o, deg + s2 * 2.4, MEZZ_IN + 5, MEZZ_H + 0.8)), rgb(240, 215, 230), Enum.Material.SmoothPlastic, { canCollide = false })
		end
	end
	-- easter egg: a velvet-rope VIP corner up on the mezzanine
	local vip = P(o, 112, MEZZ_IN + 3, MEZZ_H)
	local vcf = CFrame.lookAt(vip, V(o.X, vip.Y, o.Z))
	local vipSign = K.part(model, "VIPSign", V(6, 1.6, 0.3), vcf * CFrame.new(0, 3.6, 3.2), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	K.textLabel(K.surfaceGui(vipSign, Enum.NormalId.Front, 30), "BADDIE VIP", UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), C.Yellow, Enum.Font.LuckiestGuy)
	for _, x in { -3, 3 } do
		K.part(model, "RopePost", V(0.4, 2.4, 0.4), vcf * CFrame.new(x, 1.2, -1), rgb(255, 210, 90), Enum.Material.Metal, { canCollide = false })
	end
	K.beam(model, "VelvetRope", (vcf * CFrame.new(-3, 2, -1)).Position, (vcf * CFrame.new(3, 2, -1)).Position, 0.25, rgb(170, 20, 60), Enum.Material.Fabric, { canCollide = false, shadow = false })
	K.part(model, "VIPCouch", V(6, 1.6, 2.2), vcf * CFrame.new(0, 0.8, 1.6), rgb(150, 40, 120), Enum.Material.Fabric)
	-- benches by the counters, shopping bags, a sale bin in every hall
	for gi, G in GATES do
		local d = G + 45
		bench(model, P(o, d + 7, 34), d + 97, rgb(235, 220, 180))
		bench(model, P(o, d - 7, 34), d - 97, rgb(235, 220, 180))
		for i = 0, 2 do
			K.part(model, "Bag", V(1.4, 1.8, 0.7), CFrame.new(P(o, d + 12 + i * 1.6, 75, 0.9)) * CFrame.Angles(0, i, 0), MALL_STORES[(i + gi) % #MALL_STORES + 1][2], Enum.Material.SmoothPlastic, { canCollide = false })
		end
		local bin = P(o, d - 12, 74)
		K.part(model, "SaleBin", V(5, 2.4, 5), CFrame.new(bin + V(0, 1.2, 0)), rgb(255, 80, 80), Enum.Material.SmoothPlastic)
		K.part(model, "SaleBinGoods", V(4.4, 0.6, 4.4), CFrame.new(bin + V(0, 2.5, 0)), MALL_STORES[gi + 2][2], Enum.Material.Fabric, { canCollide = false })
	end
	-- glass roof on a steel frame (the frame's shadows sweep the floor)
	local roofY = 34
	K.part(model, "GlassRoof", V(0.6, R * 2 + 4, R * 2 + 4), CFrame.new(o + V(0, roofY + 0.6, 0)) * K.ROT_UP, rgb(200, 230, 255), Enum.Material.Glass, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.6 })
	for i = 0, 11 do
		local deg = i * 30 + 15
		K.beam(model, "RoofBeam", P(o, deg, 4, roofY), P(o, deg, R + 1, roofY), 1.1, rgb(235, 235, 245), Enum.Material.Metal, { canCollide = false })
	end
	for _, r in { 40, 72 } do
		K.arcWall(model, "RoofRing", o + V(0, roofY - 0.6, 0), r, 1.2, 1.1, nil, rgb(235, 235, 245), Enum.Material.Metal, { maxSeg = 20, canCollide = false })
	end
	-- the chandelier over her: crystal rings that slowly turn
	local chand = K.model(model, "Chandelier")
	K.part(chand, "ChandelierRod", V(0.4, 7, 0.4), CFrame.new(o + V(0, roofY - 3.5, 0)), rgb(240, 220, 160), Enum.Material.Metal, { canCollide = false })
	for k, r in { 6, 4 } do
		local y = roofY - 7 - k * 2
		for i = 0, 11 do
			local a = i / 12 * math.pi * 2
			K.ball(chand, "Crystal", 0.9, o + V(math.cos(a) * r, y, math.sin(a) * r), rgb(230, 245, 255), Enum.Material.Glass, { canCollide = false, shadow = false, transparency = 0.15 })
		end
		K.part(chand, "ChandelierRing", V(0.4, r * 2 + 0.6, r * 2 + 0.6), CFrame.new(o + V(0, y + 0.6, 0)) * K.ROT_UP, rgb(255, 225, 140), NEON, { shape = K.CYL, canCollide = false, shadow = false, transparency = 0.3 })
	end
	local core = K.ball(chand, "ChandelierCore", 2.6, o + V(0, roofY - 13, 0), rgb(255, 245, 210), NEON, { canCollide = false })
	K.light(core, rgb(255, 235, 200), 40, 1.6)
	chand:SetAttribute("Center", o + V(0, roofY - 9, 0))
	chand:SetAttribute("Axis", V(0, 1, 0))
	chand:SetAttribute("SpinSpeed", 0.25)
	K.tag(chand, "SpinRing")
	-- sale banners hanging from the roof
	for i, deg in { 45, 135, 225, 315 } do
		local pos = P(o, deg, 58, roofY - 10)
		local cf = CFrame.lookAt(pos, V(o.X, pos.Y, o.Z))
		local banner = K.part(model, "Banner", V(7, 14, 0.2), cf, if i % 2 == 0 then C.Pink else C.Purple, Enum.Material.Fabric, { canCollide = false })
		K.textLabel(K.surfaceGui(banner, Enum.NormalId.Front, 20), ({ "BLACK FRIDAY", "70% OFF", "MEGA SALE", "SLAY ALL DAY" })[i], UDim2.fromScale(0.9, 0.5), UDim2.fromScale(0.05, 0.25), C.Yellow, Enum.Font.LuckiestGuy)
		K.beam(model, "BannerWire", pos + V(0, 7, 0), pos + V(0, 10, 0), 0.12, rgb(200, 200, 210), Enum.Material.Metal, { canCollide = false })
	end
	-- warm downlights in the shop windows' glow do the rest; a few spots over the halls
	for _, G in GATES do
		local lamp = K.part(model, "Downlight", V(0.5, 3, 3), CFrame.new(P(o, G + 45, 64, roofY - 1)) * K.ROT_UP, rgb(255, 245, 225), NEON, { shape = K.CYL, canCollide = false, shadow = false })
		local spot = K.light(lamp, rgb(255, 240, 220), 40, 1.2, "SpotLight")
		spot.Angle = 70
		spot.Face = Enum.NormalId.Left -- the upright cylinder's -X face points down
	end
end

----------------------------------------------------------------------
-- HAUNTED PROM pieces
----------------------------------------------------------------------
local GRAVE = rgb(118, 112, 132)

-- a bare tree whose branches never block anyone (only the trunk collides)
local function spookyTree(model, pos, height, seed)
	local bark = rgb(48, 36, 44)
	K.part(model, "Trunk", V(height, 1.7, 1.7), CFrame.new(pos + V(0, height / 2, 0)) * K.ROT_UP, bark, Enum.Material.Wood, { shape = K.CYL })
	for i = 1, 5 do
		local a = i * 1.37 + seed
		local from = pos + V(0, height * 0.5 + i * height * 0.09, 0)
		local to = from + V(math.cos(a) * 4.5, 2.4 + (i % 2), math.sin(a) * 4.5)
		K.beam(model, "Branch", from, to, 0.62 - i * 0.07, bark, Enum.Material.Wood, { canCollide = false })
		K.beam(model, "Twig", to, to + V(math.cos(a + 1.1) * 2, 1.6, math.sin(a + 1.1) * 2), 0.25, bark, Enum.Material.Wood, { canCollide = false, shadow = false })
	end
end

-- a row of headstones along a line (each one a little crooked)
local function graveRow(model, a, b, count, faceDeg)
	for i = 0, count - 1 do
		local t = (i + 0.5) / count
		local pos = a:Lerp(b, t)
		local tilt = (((i * 37) % 9) - 4) * 2
		local cf = CFrame.new(pos) * CFrame.Angles(0, math.rad(-faceDeg - 90), math.rad(tilt))
		if i % 3 == 1 then
			-- a cross instead of a slab
			K.part(model, "GraveCross", V(0.7, 4.2, 0.7), cf * CFrame.new(0, 2.1, 0), GRAVE, Enum.Material.Slate)
			K.part(model, "GraveCrossBar", V(2.6, 0.6, 0.6), cf * CFrame.new(0, 3, 0), GRAVE, Enum.Material.Slate, { canCollide = false })
		else
			K.part(model, "Grave", V(2.6, 3.2, 0.7), cf * CFrame.new(0, 1.6, 0), GRAVE, Enum.Material.Slate)
			K.part(model, "GraveTop", V(0.7, 2.6, 2.6), cf * CFrame.new(0, 3.2, 0) * CFrame.Angles(0, math.rad(90), 0), GRAVE, Enum.Material.Slate, { shape = K.CYL, canCollide = false })
		end
		K.part(model, "GraveDirt", V(2.6, 0.2, 4), cf * CFrame.new(0, 0.1, -2.4), rgb(55, 42, 40), Enum.Material.Ground, { canCollide = false, shadow = false })
	end
end

-- a low stone wall with iron spikes: the pinwheel's fence arms (players hop, enemies follow)
local function ironFence(model, a, b)
	local len = (b - a).Magnitude
	local cf = CFrame.lookAt((a + b) / 2, b)
	-- 3.2 high: above a normal enemy's root (they can't step over), still a hop for players
	K.part(model, "FenceBase", V(1.6, 3.2, len + 1.2), cf * CFrame.new(0, 1.6, 0), rgb(70, 62, 78), Enum.Material.Cobblestone)
	K.part(model, "FenceRail", V(0.3, 0.3, len + 1), cf * CFrame.new(0, 5.4, 0), rgb(25, 22, 30), Enum.Material.Metal, { canCollide = false, shadow = false })
	local n = math.max(2, math.floor(len / 2.2))
	for i = 0, n do
		local z = -len / 2 + i * len / n
		K.part(model, "FenceSpike", V(0.25, 2.8, 0.25), cf * CFrame.new(0, 4.6, z), rgb(25, 22, 30), Enum.Material.Metal, { canCollide = false, shadow = false })
	end
end

-- a mausoleum you can climb (perch): stone block, columns, a peaked facade, glowing windows
local function crypt(model, o, deg, radius, rampSide)
	local h = 8
	local center = P(o, deg, radius)
	local out = (center - o).Unit
	local tan = V(-out.Z, 0, out.X)
	local cf = CFrame.lookAt(center, center + out) -- local +Z faces the middle of the arena
	local stone = rgb(85, 78, 98)
	K.part(model, "Crypt", V(12, h, 12), cf * CFrame.new(0, h / 2, 0), stone, Enum.Material.Slate)
	K.part(model, "CryptRoof", V(13, 0.6, 13), cf * CFrame.new(0, h + 0.3, 0), rgb(60, 55, 72), Enum.Material.Slate)
	K.part(model, "CryptDoor", V(4, 5.5, 0.3), cf * CFrame.new(0, 2.75, 6.05), rgb(30, 25, 38), Enum.Material.Wood, { canCollide = false })
	K.part(model, "CryptDoorGlow", V(4.4, 5.9, 0.2), cf * CFrame.new(0, 2.9, 6), C.Purple, NEON, { canCollide = false, shadow = false })
	for _, x in { -4.6, 4.6 } do
		K.part(model, "CryptColumn", V(8, 1.2, 1.2), cf * CFrame.new(x, 4, 6.4) * K.ROT_UP, rgb(150, 140, 160), Enum.Material.Marble, { shape = K.CYL, canCollide = false })
		K.part(model, "CryptWindow", V(0.2, 2.4, 1.2), cf * CFrame.new(x * 1.3, 5, 0), rgb(140, 255, 140), NEON, { canCollide = false, shadow = false })
	end
	-- peaked pediment over the door (decor; the flat roof is the perch)
	for _, s in { -1, 1 } do
		K.part(model, "Pediment", V(7, 0.6, 1), cf * CFrame.new(s * 3, h + 1.2, 6.3) * CFrame.Angles(0, 0, math.rad(s * -20)), rgb(110, 100, 125), Enum.Material.Slate, { canCollide = false })
	end
	for _, side in { { 1, 0 }, { 0, 1 }, { 0, -1 } } do
		local x, z = side[1] * -rampSide * 6.2, side[2] * 6.2
		local size = if side[1] ~= 0 then V(0.4, 1.4, 12.4) else V(12.4, 1.4, 0.4)
		K.part(model, "Railing", size, cf * CFrame.new(x, h + 1.3, z), rgb(30, 26, 36), Enum.Material.Metal)
	end
	local lantern = K.part(model, "CryptLantern", V(1, 1.4, 1), cf * CFrame.new(rampSide * 5.6, h + 2.6, 5.6), rgb(150, 255, 150), NEON, { canCollide = false })
	K.light(lantern, rgb(140, 255, 160), 22, 1.3)
	K.tag(lantern, "Flicker")
	local edge = center + tan * (rampSide * 6) + V(0, h + 0.6, 0)
	K.ramp(model, "CryptStairs", edge, tan * rampSide, 17, 5, rgb(95, 88, 108), Enum.Material.Cobblestone)
end

-- the pinwheel: arm k sits midway between lane k and lane k+1, spiralling with them
local SPIRAL = 50 -- degrees a lane turns between r = 74 and r = 30
local function spiralDeg(r)
	return SPIRAL * math.clamp((74 - r) / 44, 0, 1)
end

local function hauntedLayout(model, o, T)
	-- THE DEFENCE RING: a broken stone balustrade round the dance floor, openings 50 deg
	-- round from each gate (every lane has to wind there)
	local openings = {}
	for _, G in GATES do
		openings[G + SPIRAL] = 7
	end
	local rail = K.arcWall(model, "Balustrade", o, 24, 3.2, 2.4, openings, rgb(150, 140, 165), Enum.Material.Marble, { maxSeg = 8 })
	for _, p in rail do
		K.part(model, "BalustradeCap", V(p.Size.X + 0.2, 0.4, 2.9), p.CFrame * CFrame.new(0, 1.8, 0), rgb(185, 175, 200), Enum.Material.Marble, { canCollide = false })
	end
	for deg, half in openings do
		for _, s in { -1, 1 } do
			local p = P(o, deg + s * (math.deg(math.asin((half + 1.2) / 24)) + 2.5), 24)
			K.part(model, "GatePost", V(2.8, 5.4, 2.8), CFrame.new(p + V(0, 2.7, 0)), rgb(110, 100, 125), Enum.Material.Slate)
			local flame = K.ball(model, "Candle", 1.2, p + V(0, 6.1, 0), rgb(170, 120, 255), NEON, { canCollide = false })
			K.light(flame, C.Purple, 16, 1.1)
			K.tag(flame, "Flicker")
		end
	end
	-- the four fence arms + a crypt where each arm meets the outer wall
	for k, G in GATES do
		local arm = G + 45
		local pts = {}
		for r = 80, 32, -8 do
			table.insert(pts, P(o, arm + spiralDeg(r), r))
		end
		for i = 1, #pts - 1 do
			ironFence(model, pts[i], pts[i + 1])
		end
		crypt(model, o, arm, 87, if k % 2 == 0 then 1 else -1)
	end
	-- lanes: in through the gate, then wind clockwise round the graveyard to an opening
	local pts = { { 0, R - 10 }, { 0, 74 } }
	for r = 64, 34, -10 do
		table.insert(pts, { spiralDeg(r), r })
	end
	table.insert(pts, { SPIRAL, 27 })
	table.insert(pts, { SPIRAL, 14 })
	local lanes = {}
	for _, G in GATES do
		local main = G == 90 or G == 270
		table.insert(lanes, lane(o, G, pts, { minWave = if main then 1 else 3, boss = main }))
	end
	-- spawn on the dance floor between the openings
	local spawnAngles = {}
	for _, G in GATES do
		table.insert(spawnAngles, G + SPIRAL + 45)
	end
	return { lanes = lanes, spawnAngles = spawnAngles, spawnRadius = 13 }
end

local function hauntedDress(model, o, L)
	-- cobbled paths along the lanes (where the dead walk)
	for _, ln in L.lanes do
		local pts = { P(o, ln.gate, R - 2) }
		for _, p in ln.points do
			table.insert(pts, p)
		end
		for i = 1, #pts - 2 do
			strip(model, "Path", pts[i], pts[i + 1], 7, rgb(78, 70, 76), Enum.Material.Cobblestone, 0.06)
		end
	end
	-- the haunted dance floor (the client makes the tiles flash) + the disco ball
	local tile = 4
	for x = -4, 4 do
		for z = -4, 4 do
			-- (above the plaza disc, whose top is at 0.13: the tiles used to be buried in it)
			local p = o + V(x * tile, 0.2, z * tile)
			if V(x, 0, z).Magnitude * tile < 19 and V(x, 0, z).Magnitude * tile > 7 then
				local t = K.part(model, "DanceTile", V(tile - 0.15, 0.08, tile - 0.15), CFrame.new(p), if (x + z) % 2 == 0 then C.Purple else C.Pink, NEON, { canCollide = false, shadow = false })
				t:SetAttribute("Phase", (x * 3 + z * 5) % 7)
				K.tag(t, "DanceTile")
			end
		end
	end
	local disco = K.ball(model, "DiscoBall", 5, o + V(0, 24, 0), rgb(220, 220, 255), Enum.Material.Glass, { canCollide = false })
	disco.Reflectance = 0.6
	disco:SetAttribute("SpinSpeed", 1)
	K.tag(disco, "Spin")
	K.light(disco, C.Purple, 44, 2)
	K.sparkles(disco, C.Pink, 10, 0.8)
	K.beam(model, "DiscoChain", o + V(0, 26.5, 0), o + V(0, 40, 0), 0.2, rgb(160, 160, 170), Enum.Material.Metal, { canCollide = false })
	-- a neon moon gate behind her with "PROM NIGHT" over it
	local arch = K.model(model, "PromArch")
	K.arch(arch, CFrame.new(o + V(0, 9.4, -7)), 8.6, 12, C.Purple, rgb(120, 255, 140), 0.8)
	for _, p in arch:GetChildren() do
		p.CanCollide = false
		p.CanQuery = false
		p.CastShadow = false
	end
	local sign = K.part(model, "PromSign", V(11, 2.4, 0.3), CFrame.new(o + V(0, 20.2, -7)), C.Dark, Enum.Material.SmoothPlastic, { canCollide = false })
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Back, 30), "PROM NIGHT", UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), C.Pink, Enum.Font.Creepster)
	K.textLabel(K.surfaceGui(sign, Enum.NormalId.Front, 30), "PROM NIGHT", UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), C.Pink, Enum.Font.Creepster)
	-- graveyard rows in every corridor (beside the lanes, never on them)
	for k, G in GATES do
		for _, row in { { 20, 82, 66 }, { 32, 60, 46 } } do
			local d, r1, r2 = row[1], row[2], row[3]
			graveRow(model, P(o, G + d + spiralDeg(r1), r1), P(o, G + d + spiralDeg(r2), r2), 4, G + 180)
		end
		spookyTree(model, P(o, G - 22 + spiralDeg(70), 70), 12, k)
		spookyTree(model, P(o, G + 28 + spiralDeg(46), 44), 10, k + 2)
		pumpkin(model, P(o, G - 12, 82))
		pumpkin(model, P(o, G + 12, 82))
		coffin(model, P(o, G + 30 + spiralDeg(38), 37), math.rad(G + 30))
		-- ground fog drifting through each corridor
		local fogPart = K.part(model, "Fog", V(1, 1, 1), CFrame.new(P(o, G + 22 + spiralDeg(56), 56, 0.5)), C.White, nil, { transparency = 1, canCollide = false })
		local fog = Instance.new("ParticleEmitter")
		fog.Texture = "rbxasset://textures/particles/smoke_main.dds"
		fog.Color = ColorSequence.new(rgb(190, 170, 230))
		fog.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.4, 0.78), NumberSequenceKeypoint.new(1, 1) })
		fog.Size = NumberSequence.new(9, 16)
		fog.Speed = NumberRange.new(1, 2)
		fog.SpreadAngle = Vector2.new(180, 10)
		fog.Lifetime = NumberRange.new(6, 9)
		fog.Rate = 3
		fog.Parent = fogPart
	end
	-- easter egg: one headstone near her balustrade has opinions
	local ex = P(o, 250 + SPIRAL, 31)
	local excf = CFrame.lookAt(ex, V(o.X, ex.Y, o.Z))
	local exGrave = K.part(model, "ExGrave", V(3, 3.4, 0.7), excf * CFrame.new(0, 1.7, 0) * CFrame.Angles(0, 0, math.rad(6)), GRAVE, Enum.Material.Slate)
	K.textLabel(K.surfaceGui(exGrave, Enum.NormalId.Front, 30), "RIP\nMY EX", UDim2.fromScale(0.9, 0.7), UDim2.fromScale(0.05, 0.15), rgb(235, 230, 245), Enum.Font.Creepster)
	K.part(model, "Roses", V(1.6, 0.4, 0.6), excf * CFrame.new(0, 0.2, -0.8), rgb(200, 30, 60), Enum.Material.SmoothPlastic, { canCollide = false })
	-- bats circling over the graveyard (the client flies them: Orbit)
	for i = 1, 5 do
		local bat = K.part(model, "Bat", V(2.6, 0.25, 1.1), CFrame.new(o + V(0, 30, 0)), rgb(22, 16, 28), Enum.Material.SmoothPlastic, { canCollide = false, shadow = false })
		bat:SetAttribute("Center", o + V(0, 26 + i * 2.5, 0))
		bat:SetAttribute("Radius", 30 + i * 9)
		bat:SetAttribute("Speed", (if i % 2 == 0 then -1 else 1) * (0.55 - i * 0.05))
		bat:SetAttribute("Phase", i * 1.7)
		bat:SetAttribute("Wobble", 2.5)
		K.tag(bat, "Orbit")
	end
	-- iron spikes along the top of the outer wall
	for i = 0, 47 do
		local deg = i * 7.5
		local near = false
		for _, G in GATES do
			if math.abs(((deg - G + 180) % 360) - 180) < 12 then
				near = true
			end
		end
		if not near then
			K.part(model, "WallSpike", V(0.35, 3, 0.35), CFrame.new(P(o, deg, R, 11.5)), rgb(25, 22, 30), Enum.Material.Metal, { canCollide = false, shadow = false })
		end
	end
	-- outside: dark lawn, a haunted manor with a clock tower, a chapel spire, bare trees
	outerGround(model, o, 255, rgb(35, 42, 40), Enum.Material.Grass, -0.3)
	local manor = P(o, 270, 165)
	local mcf = CFrame.lookAt(manor, V(o.X, manor.Y, o.Z))
	K.part(model, "Manor", V(110, 46, 30), mcf * CFrame.new(0, 23, 0), rgb(40, 34, 52), Enum.Material.Slate, { canCollide = false, shadow = false })
	K.part(model, "ManorRoof", V(114, 14, 32), mcf * CFrame.new(0, 50, 0), rgb(30, 26, 40), Enum.Material.Slate, { canCollide = false, shadow = false, class = "WedgePart" })
	for row = 0, 2 do
		for col = -4, 4 do
			if (row + col) % 3 ~= 0 then
				K.part(model, "ManorWindow", V(5, 7, 0.4), mcf * CFrame.new(col * 11.5, 10 + row * 13, -15.1), if (row * 5 + col) % 4 == 0 then rgb(140, 255, 150) else rgb(255, 215, 120), NEON, { canCollide = false, shadow = false })
			end
		end
	end
	K.part(model, "ClockTower", V(18, 80, 18), mcf * CFrame.new(0, 40, 6), rgb(45, 38, 58), Enum.Material.Slate, { canCollide = false, shadow = false })
	local clock = K.part(model, "ClockFace", V(0.5, 12, 12), mcf * CFrame.new(0, 66, -3.2) * K.ROT_FWD, rgb(255, 240, 190), NEON, { shape = K.CYL, canCollide = false, shadow = false })
	K.light(clock, rgb(255, 230, 170), 60, 1)
	for i, w in { 15, 10, 5 } do
		K.part(model, "TowerSpire", V(w, 8, w), mcf * CFrame.new(0, 80 + i * 8 - 4, 6), rgb(30, 26, 40), Enum.Material.Slate, { canCollide = false, shadow = false })
	end
	local chapel = P(o, 25, 175)
	K.part(model, "Chapel", V(24, 30, 36), CFrame.lookAt(chapel, V(o.X, 0, o.Z)) * CFrame.new(0, 15, 0), rgb(50, 44, 62), Enum.Material.Slate, { canCollide = false, shadow = false })
	K.part(model, "ChapelSpire", V(8, 60, 8), CFrame.new(chapel + V(0, 30, 0)), rgb(40, 35, 52), Enum.Material.Slate, { canCollide = false, shadow = false })
	for i = 0, 13 do
		local deg = i * 25.7 + 8
		if math.abs(((deg - 270 + 180) % 360) - 180) > 30 then
			spookyTree(model, P(o, deg, 118 + (i % 3) * 16, -0.3), 18 + (i % 4) * 3, i)
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and (d.Name == "Branch" or d.Name == "Twig" or d.Name == "Trunk") and (d.CFrame.Position - o).Magnitude > R + 5 then
			d.CanCollide = false
			d.CastShadow = false
		end
	end
end

----------------------------------------------------------------------
-- LAVA RAVE pieces
----------------------------------------------------------------------
local LAVA = rgb(255, 110, 25)
local BASALT = rgb(52, 44, 46)
local MOAT_IN, MOAT_OUT = 28, 38 -- the lava moat ring
local MESA_H = 9

-- a box given in a quadrant's (u, v) frame: u along gate G's avenue, v along gate G+90's
local function quadBox(model, name, o, G, u0, u1, v0, v1, h, color, material)
	local du = V(math.cos(math.rad(G)), 0, math.sin(math.rad(G)))
	local dv = V(math.cos(math.rad(G + 90)), 0, math.sin(math.rad(G + 90)))
	local c = o + du * ((u0 + u1) / 2) + dv * ((v0 + v1) / 2) + V(0, h / 2, 0)
	-- right-handed frame: X = du, Y = up, Z = du x up = dv
	local cf = CFrame.fromMatrix(c, du, V(0, 1, 0), dv)
	return K.part(model, name, V(u1 - u0, h, v1 - v0), cf, color, material)
end

local function quadPoint(o, G, u, v, y)
	local du = V(math.cos(math.rad(G)), 0, math.sin(math.rad(G)))
	local dv = V(math.cos(math.rad(G + 90)), 0, math.sin(math.rad(G + 90)))
	return o + du * u + dv * v + V(0, y or 0, 0)
end

-- the mesa in the quadrant between gates G and G+90: three basalt blocks whose sides are the
-- canyon walls of both avenues (22 studs apart); the top is a perch with a ramp + a bounce pad
local function mesa(model, o, G, k)
	local h = MESA_H
	local rock = rgb(96, 72, 64):Lerp(rgb(112, 80, 66), (k % 2) * 0.5)
	quadBox(model, "Mesa", o, G, 46, 80, 11, 32, h, rock, Enum.Material.Basalt)
	quadBox(model, "Mesa", o, G, 11, 32, 46, 80, h, rock, Enum.Material.Basalt)
	quadBox(model, "Mesa", o, G, 32, 60, 32, 60, h, rock, Enum.Material.Basalt)
	-- glowing rims along the canyon edges: you can read the perches from anywhere
	for _, e in { { 46, 80, 11, 11.6 }, { 11, 11.6, 46, 80 } } do
		local strip2 = quadBox(model, "MesaRim", o, G, e[1], e[2], e[3], e[4], 0.3, LAVA, NEON)
		strip2.CFrame += V(0, h + 0.1, 0)
		strip2.CanCollide = false
		strip2.CastShadow = false
	end
	-- glowing seams + crust on top
	for _, b in { { 46, 80, 11, 32 }, { 11, 32, 46, 80 }, { 32, 60, 32, 60 } } do
		quadBox(model, "MesaCrust", o, G, b[1] + 0.5, b[2] - 0.5, b[3] + 0.5, b[4] - 0.5, 0.25, rgb(70, 58, 56), Enum.Material.CrackedLava).CFrame += V(0, h, 0)
	end
	-- the ramp: up the outer face of the middle block
	local top = quadPoint(o, G, 60, 46, h)
	local du = V(math.cos(math.rad(G)), 0, math.sin(math.rad(G)))
	K.ramp(model, "MesaRamp", top, du, 17, 7, rgb(70, 58, 56), Enum.Material.Basalt)
	-- a lava-vent bounce pad by the inner corner, launching onto the mesa
	local padPos = quadPoint(o, G, 29.5, 29.5)
	local pad = K.part(model, "BouncePad", V(0.6, 5, 5), CFrame.new(padPos + V(0, 0.3, 0)) * K.ROT_UP, LAVA, NEON, { shape = K.CYL })
	pad:SetAttribute("BouncePower", 86)
	K.tag(pad, "Bounce")
	K.part(model, "BounceRing", V(0.5, 6.4, 6.4), CFrame.new(padPos + V(0, 0.2, 0)) * K.ROT_UP, rgb(30, 25, 28), Enum.Material.Basalt, { shape = K.CYL, canCollide = false })
	-- glowing crystal clusters on the plateau
	for i, uv in { { 56, 22 }, { 22, 58 }, { 52, 40 } } do
		local base = quadPoint(o, G, uv[1], uv[2], h)
		local color = if (i + k) % 2 == 0 then rgb(255, 120, 200) else rgb(255, 170, 60)
		for j = 0, 2 do
			local tilt = CFrame.Angles(math.rad(-15 + j * 15), j * 2.1, math.rad(10 - j * 8))
			K.part(model, "Crystal", V(1.1 + j * 0.3, 4 + j * 1.6, 1.1 + j * 0.3), CFrame.new(base + V(j - 1, 2 + j * 0.8, (j % 2) * 0.8)) * tilt, color, NEON, { canCollide = false, shadow = false, transparency = 0.15 })
		end
		if i == 1 then
			K.light(K.part(model, "CrystalGlow", V(0.5, 0.5, 0.5), CFrame.new(base + V(0, 3, 0)), color, NEON, { canCollide = false, transparency = 1 }), color, 18, 1.2)
		end
	end
	if k == 1 then
		-- a dino nest (eggs the size of a player) on one mesa
		local nest = quadPoint(o, G, 40, 46, h)
		K.part(model, "Nest", V(1.2, 8, 8), CFrame.new(nest + V(0, 0.6, 0)) * K.ROT_UP, rgb(120, 90, 60), Enum.Material.Wood, { shape = K.CYL, canCollide = false })
		for e = 0, 2 do
			local a = e * 2.1
			local egg = K.ball(model, "DinoEgg", 2.8, nest + V(math.cos(a) * 1.8, 2.3, math.sin(a) * 1.8), rgb(240, 228, 196), Enum.Material.SmoothPlastic, { canCollide = false })
			K.ball(model, "EggSpot", 0.7, egg.CFrame.Position + V(math.cos(a) * 1.15, 0.5, math.sin(a) * 1.15), rgb(120, 170, 90), Enum.Material.SmoothPlastic, { canCollide = false, shadow = false })
		end
	end
	-- decor on the plateau: a glowing lava pool, boulders, a crystal
	local pool = quadPoint(o, G, 50, 50, h + 0.15)
	K.part(model, "MesaLava", V(0.2, 9, 9), CFrame.new(pool) * K.ROT_UP, LAVA, NEON, { shape = K.CYL, canCollide = false, shadow = false })
	for i, uv in { { 72, 22 }, { 22, 72 }, { 40, 56 } } do
		local p = quadPoint(o, G, uv[1], uv[2], h)
		K.part(model, "Boulder", V(3 + i, 2.4 + i * 0.5, 3.4 + i), CFrame.new(p + V(0, 1, 0)) * CFrame.Angles(0.3 * i, i * 1.3, 0.2), rock:Lerp(rgb(0, 0, 0), 0.15), Enum.Material.Rock, { canCollide = false })
	end
end

-- a stone bridge over the moat on an avenue
local function lavaBridge(model, o, G)
	local a, b = P(o, G, MOAT_OUT + 1.5), P(o, G, MOAT_IN - 1.5)
	local len = (b - a).Magnitude
	local cf = CFrame.lookAt((a + b) / 2, b)
	K.part(model, "Bridge", V(14, 0.4, len), cf * CFrame.new(0, 0.2, 0), rgb(95, 85, 85), Enum.Material.Cobblestone, { canCollide = false })
	for _, s in { -1, 1 } do
		K.part(model, "BridgeRail", V(0.8, 1.6, len), cf * CFrame.new(s * 7.4, 0.8, 0), rgb(70, 62, 64), Enum.Material.Basalt, { canCollide = false })
		K.part(model, "BridgeGlow", V(0.3, 0.2, len), cf * CFrame.new(s * 7.4, 1.65, 0), LAVA, NEON, { canCollide = false, shadow = false })
		for _, z in { -len / 2, len / 2 } do
			local post = K.part(model, "BridgePost", V(1.4, 3.4, 1.4), cf * CFrame.new(s * 7.4, 1.7, z), rgb(70, 62, 64), Enum.Material.Basalt, { canCollide = false })
			K.light(K.ball(model, "BridgeTorch", 1, post.CFrame.Position + V(0, 2.2, 0), LAVA, NEON, { canCollide = false }), LAVA, 14, 1.1)
		end
		-- enemies can't step off the bridge into the moat (players can)
		K.blocker(model, "BridgeGuard", V(1, 20, len + 1), cf * CFrame.new(s * 7.2, 10, 0), ArenaBuilder.ENEMY_GUARD_GROUP)
	end
end

local function lavaLayout(model, o, T)
	-- THE DEFENCE RING: a lava moat round her DJ floor. Enemies can only cross on the 4 bridges
	-- (invisible enemy guards line the banks); players can run straight over the crust.
	local bridges = { [0] = 7, [90] = 7, [180] = 7, [270] = 7 }
	K.part(model, "LavaMoat", V(0.12, MOAT_OUT * 2, MOAT_OUT * 2), CFrame.new(o + V(0, 0.05, 0)) * K.ROT_UP, rgb(255, 120, 40), Enum.Material.CrackedLava, { shape = K.CYL, canCollide = false, shadow = false })
	K.part(model, "DJFloor", V(0.12, MOAT_IN * 2, MOAT_IN * 2), CFrame.new(o + V(0, 0.07, 0)) * K.ROT_UP, rgb(40, 34, 38), Enum.Material.DiamondPlate, { shape = K.CYL, canCollide = false, shadow = false })
	for _, r in { MOAT_IN, MOAT_OUT } do
		K.arcWall(model, "MoatGlow", o, r, 0.3, 0.5, bridges, LAVA, NEON, { maxSeg = 10, canCollide = false })
		K.arcWall(model, "MoatGuard", o, r, 20, 1, bridges, nil, nil, { invisible = true, group = ArenaBuilder.ENEMY_GUARD_GROUP, maxSeg = 12 })
	end
	for _, G in GATES do
		lavaBridge(model, o, G)
	end
	-- easter egg: a sign on the bank (the crust is perfectly safe to walk on... probably)
	local signPos = P(o, 30, MOAT_OUT + 2.5)
	local ns = K.part(model, "NoSwimSign", V(4, 2.4, 0.3), CFrame.lookAt(signPos + V(0, 3.4, 0), V(o.X, signPos.Y + 3.4, o.Z)), rgb(250, 220, 60), Enum.Material.SmoothPlastic, { canCollide = false })
	K.textLabel(K.surfaceGui(ns, Enum.NormalId.Front, 30), "NO SWIMMING", UDim2.fromScale(0.92, 0.8), UDim2.fromScale(0.04, 0.1), rgb(40, 30, 30), Enum.Font.LuckiestGuy, rgb(250, 220, 60))
	K.part(model, "NoSwimPost", V(0.4, 3, 0.4), CFrame.new(signPos + V(0, 1.5, 0)), rgb(70, 62, 64), Enum.Material.Metal, { canCollide = false })
	-- glowing vents + embers on the moat
	for i = 0, 3 do
		local vent = K.part(model, "LavaVent", V(0.2, 5, 5), CFrame.new(P(o, i * 90 + 45, (MOAT_IN + MOAT_OUT) / 2, 0.12)) * K.ROT_UP, rgb(255, 180, 60), NEON, { shape = K.CYL, canCollide = false, shadow = false })
		K.light(vent, LAVA, 22, 1.6)
		local embers = Instance.new("ParticleEmitter")
		embers.Color = ColorSequence.new(rgb(255, 210, 90), rgb(255, 60, 20))
		embers.LightEmission = 1
		embers.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
		embers.Speed = NumberRange.new(4, 9)
		embers.SpreadAngle = Vector2.new(30, 30)
		embers.EmissionDirection = Enum.NormalId.Right
		embers.Lifetime = NumberRange.new(1, 2.2)
		embers.Rate = 8
		embers.Parent = vent
	end
	-- the mesas: canyon walls along every avenue, perches on top
	for k, G in GATES do
		mesa(model, o, G, k)
	end
	-- lanes: straight down each canyon and over its bridge (the intro cutscene films the
	-- south canyon, so that one must stay straight)
	local lanes = {}
	for _, G in GATES do
		local main = G == 90 or G == 270
		table.insert(lanes, lane(o, G, { { 0, R - 10 }, { 0, 60 }, { 0, MOAT_OUT + 4 }, { 0, MOAT_IN - 6 }, { 0, 14 } }, { minWave = if main then 1 else 3, boss = main }))
	end
	return { lanes = lanes, spawnAngles = { 45, 135, 225, 315 }, spawnRadius = 13 }
end

local function lavaDress(model, o, L)
	-- glowing cracks across the canyons + the DJ floor rings
	for i = 0, 15 do
		local a = i / 16 * math.pi * 2 + 0.1
		local from = at(o, a, 42 + (i % 3) * 4, 0.06)
		local to = at(o, a + 0.05, 86 - (i % 4) * 5, 0.06)
		K.beam(model, "Crack", from, to, 0.35, LAVA, NEON, { canCollide = false, shadow = false })
	end
	for _, r in { 10, 16, 22 } do
		K.arcWall(model, "FloorRing", o, r, 0.12, 0.35, nil, if r == 16 then C.Pink else LAVA, NEON, { maxSeg = 10, canCollide = false })
	end
	-- speaker stacks on her DJ floor (between the bridges)
	-- low speaker stacks on the moat's inner bank (out of the spawns' line of sight)
	for d, deg in { 67.5, 157.5, 247.5, 337.5 } do
		-- cones face in, at the dance floor (a black box back is all you'd see otherwise)
		speakerStack(model, P(o, deg, MOAT_IN - 3.5), math.rad(90 - deg), if d % 2 == 0 then C.Orange else C.Pink, 2)
	end
	-- the light truss over the DJ floor with moving heads (client spins the heads)
	K.arcWall(model, "Truss", o + V(0, 22, 0), 20, 1, 1, nil, rgb(60, 60, 70), Enum.Material.Metal, { maxSeg = 10, canCollide = false })
	for i = 0, 7 do
		local deg = i * 45 + 22.5
		if i % 2 == 0 then
			K.part(model, "TrussLeg", V(22, 1, 1), CFrame.new(P(o, deg, 20, 11)) * K.ROT_UP, rgb(60, 60, 70), Enum.Material.Metal, { canCollide = false })
		end
		local head = K.part(model, "MovingHead", V(1.6, 1.6, 2.4), CFrame.new(P(o, deg, 20, 21)), if i % 2 == 0 then C.Pink else C.Cyan, NEON, { canCollide = false, shadow = false })
		head:SetAttribute("SpinSpeed", if i % 2 == 0 then 1.4 else -1.4)
		K.tag(head, "Spin")
	end
	-- lava gutters along the foot of every canyon wall: the canyons glow their way to the bridges
	for _, G in GATES do
		for _, side in { -1, 1 } do
			local lat = side * 10.2
			local a = P(o, G + math.deg(math.asin(lat / 46)), 46)
			local b = P(o, G + math.deg(math.asin(lat / 80)), 80)
			local gutter = strip(model, "LavaGutter", a, b, 1.3, LAVA, NEON, 0.09)
			gutter.Size = V(1.3, 0.1, (b - a).Magnitude)
		end
	end
	-- the fossil rib arch over the east canyon (a landmark: "THE RIBCAGE")
	for i = 0, 5 do
		local r = 56 + i * 5
		local base = P(o, 0, r)
		local dir = (base - o).Unit
		local side = V(-dir.Z, 0, dir.X)
		for _, s in { -1, 1 } do
			local foot = base + side * (s * 10.5) + V(0, MESA_H, 0)
			local mid = base + side * (s * 6) + V(0, MESA_H + 9 - i * 0.6, 0)
			K.beam(model, "Rib", foot, mid, 1.4, rgb(235, 225, 200), Enum.Material.SmoothPlastic, { canCollide = false })
			K.beam(model, "Rib", mid, base + V(0, MESA_H + 11 - i * 0.7, 0), 1.1, rgb(235, 225, 200), Enum.Material.SmoothPlastic, { canCollide = false })
		end
	end
	K.beam(model, "Spine", P(o, 0, 54, MESA_H + 11.5), P(o, 0, 84, MESA_H + 7.5), 1.6, rgb(225, 215, 190), Enum.Material.SmoothPlastic, { canCollide = false })
	local skull = P(o, 0, 50, MESA_H + 10)
	K.part(model, "Skull", V(5, 4, 7), CFrame.lookAt(skull, o + V(0, MESA_H + 6, 0)), rgb(240, 232, 210), Enum.Material.SmoothPlastic, { canCollide = false })
	for _, s in { -1, 1 } do
		local eye = K.ball(model, "SkullEye", 1.2, (CFrame.lookAt(skull, o + V(0, MESA_H + 6, 0)) * CFrame.new(s * 1.4, 0.6, -3.4)).Position, LAVA, NEON, { canCollide = false })
		eye.CastShadow = false
	end
	-- laser pylons on the mesas, beams criss-crossing the sky
	local tips = {}
	for k, G in GATES do
		local p = quadPoint(o, G, 66, 26, MESA_H)
		K.part(model, "Pylon", V(1.6, 16, 1.6), CFrame.new(p + V(0, 8, 0)), rgb(30, 25, 30), Enum.Material.Metal, { canCollide = false })
		local tip = K.ball(model, "PylonTip", 2, p + V(0, 16.5, 0), if k % 2 == 0 then C.Pink else C.Cyan, NEON, { canCollide = false })
		K.light(tip, tip.Color, 18, 1.4)
		table.insert(tips, tip)
	end
	for i = 1, 4 do
		local a, b = tips[i], tips[(i + 1) % 4 + 1]
		K.beam(model, "Laser", a.CFrame.Position, b.CFrame.Position, 0.22, a.Color, NEON, { canCollide = false, shadow = false })
	end
	-- dino bones scattered in the canyons' mouths (decor)
	for _, G in GATES do
		K.part(model, "Bone", V(0.7, 0.7, 4.2), CFrame.new(P(o, G + 9, 86, 0.35)) * CFrame.Angles(0, math.rad(G + 30), 0), rgb(240, 235, 220), nil, { canCollide = false })
		K.ball(model, "BoneEnd", 1.1, P(o, G + 9, 86, 0.4) + V(1.2, 0, 1.2), rgb(240, 235, 220), nil, { canCollide = false })
	end
	-- outside: a basalt plain with lava rivers, the DJ mega-stage and an erupting volcano
	outerGround(model, o, 255, rgb(40, 34, 36), Enum.Material.Basalt, -0.2)
	for i = 0, 5 do
		local a = i * 60 + 20
		strip(model, "LavaRiver", P(o, a, 110), P(o, a + 12, 250), 9, LAVA, NEON, -0.15)
	end
	-- the mega-stage behind the north wall (gate at 270 deg)
	local stagePos = P(o, 270, 150)
	local scf = CFrame.lookAt(stagePos, V(o.X, stagePos.Y, o.Z))
	K.part(model, "MegaStage", V(90, 10, 30), scf * CFrame.new(0, 5, 0), rgb(25, 22, 28), Enum.Material.Metal, { canCollide = false, shadow = false })
	K.part(model, "MegaScreen", V(60, 30, 2), scf * CFrame.new(0, 32, 8), rgb(20, 16, 22), Enum.Material.Metal, { canCollide = false, shadow = false })
	local screen = K.part(model, "MegaScreenGlow", V(56, 26, 0.5), scf * CFrame.new(0, 32, 6.8), rgb(255, 90, 40), NEON, { canCollide = false, shadow = false })
	K.textLabel(K.surfaceGui(screen, Enum.NormalId.Front, 6), "LAVA RAVE", UDim2.fromScale(0.9, 0.5), UDim2.fromScale(0.05, 0.25), rgb(255, 240, 200), Enum.Font.LuckiestGuy)
	for _, s in { -1, 1 } do
		for i = 0, 3 do
			local box = K.part(model, "MegaSpeaker", V(12, 10, 10), scf * CFrame.new(s * 40, 15 + i * 10, 0), rgb(20, 18, 24), Enum.Material.Metal, { canCollide = false, shadow = false })
			local cone = K.part(model, "MegaCone", V(0.4, 7, 7), box.CFrame * CFrame.new(0, 0, -5.2) * K.ROT_FWD, if i % 2 == 0 then LAVA else C.Pink, NEON, { shape = K.CYL, canCollide = false, shadow = false })
			cone:SetAttribute("PulseScale", 0.12)
			K.tag(cone, "Pulse")
		end
	end
	-- the volcano (south-west), smoking
	local vpos = P(o, 135, 205)
	for i, layer in { { 120, 22 }, { 90, 20 }, { 62, 18 }, { 38, 14 } } do
		K.part(model, "Volcano", V(layer[2], layer[1], layer[1]), CFrame.new(vpos + V(0, (i - 1) * 18 + layer[2] / 2, 0)) * K.ROT_UP, rgb(60, 45, 42):Lerp(rgb(30, 24, 26), i / 5), Enum.Material.Basalt, { shape = K.CYL, canCollide = false, shadow = false })
	end
	local crater = K.part(model, "Crater", V(1, 30, 30), CFrame.new(vpos + V(0, 68.6, 0)) * K.ROT_UP, LAVA, NEON, { shape = K.CYL, canCollide = false, shadow = false })
	K.light(crater, LAVA, 60, 3)
	local smoke = Instance.new("ParticleEmitter")
	smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
	smoke.Color = ColorSequence.new(rgb(90, 70, 70), rgb(40, 34, 36))
	smoke.Size = NumberSequence.new(14, 40)
	smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) })
	smoke.Speed = NumberRange.new(8, 14)
	smoke.Lifetime = NumberRange.new(8, 12)
	smoke.SpreadAngle = Vector2.new(15, 15)
	smoke.EmissionDirection = Enum.NormalId.Right
	smoke.Rate = 2
	smoke.Parent = crater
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
	floor = rgb(240, 220, 165), floorMat = Enum.Material.Sand,
	plaza = rgb(200, 150, 100), plazaMat = Enum.Material.WoodPlanks, plazaRadius = 20,
	stage = rgb(255, 230, 150), rim = C.Cyan,
	wall = rgb(190, 145, 95), trim = C.Cyan, wallMat = Enum.Material.WoodPlanks, wallHeight = 10,
	tunnel = rgb(120, 85, 55), tunnelMat = Enum.Material.WoodPlanks,
	path = rgb(185, 135, 90), pathMat = Enum.Material.WoodPlanks,
	gate = rgb(150, 100, 60), gateMat = Enum.Material.Wood, gateGlow = C.Cyan,
	layout = beachLayout,
	dress = beachDress,
}

THEMES.GlamMall = {
	floor = rgb(222, 212, 228), floorMat = Enum.Material.Marble,
	plaza = rgb(255, 215, 235), plazaMat = Enum.Material.Marble, plazaRadius = 20,
	stage = rgb(255, 245, 210), rim = C.Yellow,
	wall = rgb(250, 240, 250), trim = C.Yellow, wallMat = Enum.Material.Marble, wallHeight = 26, gateHeight = 14,
	tunnel = rgb(225, 210, 225), tunnelMat = Enum.Material.Marble,
	path = rgb(225, 215, 235), pathMat = Enum.Material.Marble,
	gate = rgb(70, 55, 90), gateMat = Enum.Material.Metal, gateGlow = C.Yellow,
	layout = mallLayout,
	dress = mallDress,
}

THEMES.HauntedProm = {
	floor = rgb(46, 58, 50), floorMat = Enum.Material.Grass,
	plaza = rgb(28, 24, 38), plazaMat = Enum.Material.Slate, plazaRadius = 22,
	stage = rgb(80, 60, 110), rim = C.Purple,
	wall = rgb(42, 36, 54), trim = C.Purple, wallMat = Enum.Material.Cobblestone, wallHeight = 10,
	tunnel = rgb(30, 26, 40), tunnelMat = Enum.Material.Slate,
	path = rgb(78, 70, 76), pathMat = Enum.Material.Cobblestone,
	gate = rgb(30, 26, 38), gateMat = Enum.Material.Slate, gateGlow = rgb(140, 255, 150),
	layout = hauntedLayout,
	dress = hauntedDress,
}

THEMES.LavaRave = {
	floor = rgb(50, 43, 46), floorMat = Enum.Material.Basalt,
	plaza = rgb(36, 30, 34), plazaMat = Enum.Material.DiamondPlate, plazaRadius = 12,
	stage = rgb(255, 150, 70), rim = C.Orange,
	wall = rgb(66, 54, 52), trim = C.Orange, wallMat = Enum.Material.Basalt, wallHeight = 16,
	tunnel = rgb(40, 33, 34), tunnelMat = Enum.Material.Basalt,
	path = rgb(60, 52, 55), pathMat = Enum.Material.Slate,
	gate = rgb(40, 32, 35), gateMat = Enum.Material.Basalt, gateGlow = C.Orange,
	layout = lavaLayout,
	dress = lavaDress,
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
	-- (a frame between phases: an arena can be rebuilt while other matches are running)
	local gates = skeleton(model, origin, T)
	task.wait()
	local L = (T.layout or defaultLayout)(model, origin, T)
	task.wait()
	T.dress(model, origin, L)
	local bossGates = {}
	for _, ln in L.lanes do
		if ln.boss and not bossGates[ln.gate] then
			bossGates[ln.gate] = true
			bossGate(model, origin, ln.gate, T)
		end
	end
	-- performance: nothing far outside the wall needs physics or shadows; tiny bits need no shadow
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local size = d.Size
			if math.max(size.X, size.Y, size.Z) < 1.6 then
				d.CastShadow = false
			end
			local off = d.CFrame.Position - origin
			if V(off.X, 0, off.Z).Magnitude > R + 30 then
				d.CastShadow = false
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
			end
		end
	end
	task.wait()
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
	-- if this fails halfway, the next match that wants the slot rebuilds it again
	arena.mapId = nil
	for _, child in arena.model:GetChildren() do
		if child ~= arena.enemiesFolder then
			child:Destroy()
		end
	end
	fill(arena, mapId)
end

return ArenaBuilder
