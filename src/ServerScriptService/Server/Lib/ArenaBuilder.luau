-- ArenaBuilder: one round arena per match slot, dressed as one of the 5 maps.
-- Every theme shares the same skeleton (radius, 4 gates on the axes, spawn spots, the Baddie's
-- stage in the middle) so the enemy AI and the cutscenes work everywhere; only the look and the
-- props change. Props stay on the diagonals so the gate -> Baddie lanes are always clear.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local K = require(script.Parent.BuildKit)

local ArenaBuilder = {}

local V, rgb, C, NEON = K.V, K.rgb, K.C, K.NEON
local R = 98 -- arena radius
ArenaBuilder.RADIUS = R

local function at(o, angle, radius, y)
	return o + V(math.cos(angle) * radius, y or 0, math.sin(angle) * radius)
end

-- the 4 diagonal sectors (props go here)
local DIAGONALS = { math.pi / 4, 3 * math.pi / 4, 5 * math.pi / 4, 7 * math.pi / 4 }

----------------------------------------------------------------------
-- shared skeleton
----------------------------------------------------------------------
local function skeleton(model, o, T)
	K.part(model, "Floor", V(4, R * 2 + 6, R * 2 + 6), CFrame.new(o + V(0, -2, 0)) * K.ROT_UP, T.floor, T.floorMat, { shape = K.CYL })
	K.part(model, "Plaza", V(0.2, 34, 34), CFrame.new(o + V(0, 0.03, 0)) * K.ROT_UP, T.plaza, T.plazaMat, { shape = K.CYL, canCollide = false })
	K.part(model, "StageRim", V(1, 13, 13), CFrame.new(o + V(0, 0.45, 0)) * K.ROT_UP, T.rim, NEON, { shape = K.CYL })
	K.part(model, "Stage", V(1.1, 12, 12), CFrame.new(o + V(0, 0.5, 0)) * K.ROT_UP, T.stage, Enum.Material.Marble, { shape = K.CYL })
	K.ringWalls(model, o, R, T.wallHeight or 12, 3, 40, T.wall, T.trim, true, T.wallMat)

	local gates = {}
	for g = 0, 3 do
		local a = g * math.pi / 2
		local dir = V(math.cos(a), 0, math.sin(a))
		local tangent = V(-dir.Z, 0, dir.X)
		local pathCenter = o + dir * 57.5 + V(0, 0.04, 0)
		K.part(model, "Path", V(9, 0.2, 77), CFrame.lookAt(pathCenter, pathCenter + dir), T.path, T.pathMat, { canCollide = false })
		if T.pathEdge then
			for _, side in { -1, 1 } do
				K.part(model, "PathEdge", V(0.35, 0.22, 77), CFrame.lookAt(pathCenter, pathCenter + dir) * CFrame.new(side * 4.6, 0.01, 0), T.pathEdge, NEON, { canCollide = false })
			end
		end
		local gatePos = o + dir * (R - 2)
		local gcf = CFrame.lookAt(gatePos, o)
		for _, side in { -1, 1 } do
			K.part(model, "GatePillar", V(4, 18, 4), CFrame.new(gatePos + tangent * 8 * side + V(0, 9, 0)), T.gate, T.gateMat or Enum.Material.Slate)
		end
		K.part(model, "GateBeam", V(20, 3, 4), CFrame.lookAt(gatePos + V(0, 19, 0), gatePos + V(0, 19, 0) + dir), T.gate, T.gateMat or Enum.Material.Slate)
		K.part(model, "GateGlow", V(12, 1, 4.2), CFrame.lookAt(gatePos + V(0, 17, 0), gatePos + V(0, 17, 0) + dir), T.gateGlow, NEON)
		K.part(model, "GatePortal", V(0.5, 14, 14), gcf * CFrame.new(0, 7.5, -1.5) * K.ROT_FWD, T.gateGlow, NEON, { shape = K.CYL, transparency = 0.4, canCollide = false })
		table.insert(gates, o + dir * (R - 12))
	end

	local spawns = {}
	for s = 0, 3 do
		local a = math.pi / 4 + s * math.pi / 2
		local dir = V(math.cos(a), 0, math.sin(a))
		local pos = o + dir * 16 + V(0, 3, 0)
		table.insert(spawns, CFrame.lookAt(pos, pos + dir))
	end
	return gates, spawns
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
-- themes
----------------------------------------------------------------------
local THEMES = {}

THEMES.NeonPark = {
	floor = rgb(95, 195, 90), floorMat = Enum.Material.Grass,
	plaza = rgb(245, 225, 180), plazaMat = Enum.Material.Sand,
	stage = rgb(255, 170, 215), rim = C.Pink,
	wall = rgb(70, 35, 105), trim = C.Pink,
	path = rgb(215, 190, 140), pathMat = Enum.Material.Sand,
	gate = rgb(40, 20, 60), gateGlow = C.Red,
	dress = function(model, o)
		for d, a in DIAGONALS do
			for _, r in { 42, 66 } do
				crate(model, at(o, a, r), a)
			end
			K.lamp(model, at(o, a + 0.35, 84), if d % 2 == 0 then C.Pink else C.Cyan)
			K.lamp(model, at(o, a - 0.35, 84), if d % 2 == 0 then C.Cyan else C.Pink)
		end
	end,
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
	local gates, spawns = skeleton(model, origin, T)
	T.dress(model, origin)
	arena.gates = gates
	arena.spawns = spawns
	arena.baddieCFrame = CFrame.new(origin + V(0, 1.05, 0))
	arena.radius = R
	arena.mapId = mapId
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
