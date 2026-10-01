-- Procedural models: every enemy and boss is a jointed rig built from Parts (see Shared.Rig),
-- so the game works without any uploaded assets and the client can animate every limb.
-- Joint names are the animation contract: LegL/LegR, LegFL/FR/BL/BR, Body, Head, Jaw,
-- ArmL/ArmR, Tail/TailTip, WingL/WingR, Spin (Y spinner), Prop (Z spinner).
-- Models face -Z; y = 0 is the ground.
-- Lives in Shared so the client can build local copies (intro cutscene, previews).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Rig = require(Shared.Rig)
local BaddieModel = require(Shared.BaddieModel)
local WeaponModels = require(Shared.WeaponModels)

local Models = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local NEON = Enum.Material.Neon
local METAL = Enum.Material.Metal
local BALL = Enum.PartType.Ball
local CYL = Enum.PartType.Cylinder
local ROT_Z_AXIS = Rig.ROT_Z_AXIS
local ROT_Y_AXIS = Rig.ROT_Y_AXIS
local WHITE = rgb(255, 255, 255)
local BLACK = rgb(25, 22, 28)

local builders = {}

----------------------------------------------------------------------
-- ZOMBIES
----------------------------------------------------------------------
local ZOMBIE_SKIN = rgb(125, 185, 95)

local function zombieBody(b, shirt, pants, skin)
	b:setRoot(V(2, 2, 1), 2)
	b:bone("LegL", V(-0.5, 2, 0))
	b:bone("LegR", V(0.5, 2, 0))
	b:bone("Body", V(0, 2, 0))
	b:bone("Head", V(0, 4, 0), "Body")
	b:bone("Jaw", V(0, 4.42, -0.4), "Head")
	b:bone("ArmL", V(-1.45, 3.55, 0.3), "Body")
	b:bone("ArmR", V(1.45, 3.55, 0.3), "Body")
	b:add("LeftLeg", V(0.95, 2, 1), V(-0.5, 1, 0), pants, { bone = "LegL" })
	b:add("RightLeg", V(0.95, 2, 1), V(0.5, 1, 0), pants, { bone = "LegR" })
	b:add("ShoeL", V(1, 0.35, 1.2), V(-0.5, 0.17, -0.1), rgb(60, 45, 40), { bone = "LegL" })
	b:add("ShoeR", V(1, 0.35, 1.2), V(0.5, 0.17, -0.1), rgb(60, 45, 40), { bone = "LegR" })
	b:add("Torso", V(2, 2, 1), V(0, 3, 0), shirt, { bone = "Body" })
	b:add("Rip", V(0.6, 0.5, 0.05), V(0.45, 2.55, -0.52), skin, { bone = "Body" })
	b:add("Rip2", V(0.35, 0.3, 0.05), V(-0.55, 3.4, -0.52), skin, { bone = "Body" })
	b:add("LeftArm", V(0.9, 0.9, 2.2), V(-1.45, 3.55, -0.65), skin, { bone = "ArmL" })
	b:add("RightArm", V(0.9, 0.9, 2.2), V(1.45, 3.55, -0.65), skin, { bone = "ArmR" })
	b:add("Head", V(1.25, 1.25, 1.25), V(0, 4.63, 0), skin, { bone = "Head" })
	b:add("EyeL", V(0.26, 0.26, 0.1), V(-0.28, 4.8, -0.63), rgb(255, 40, 40), { bone = "Head", material = NEON })
	b:add("EyeR", V(0.2, 0.2, 0.1), V(0.3, 4.78, -0.63), rgb(255, 40, 40), { bone = "Head", material = NEON })
	b:add("Stitch", V(0.5, 0.06, 0.05), V(0.2, 5.05, -0.63), rgb(40, 30, 30), { bone = "Head", rot = CFrame.Angles(0, 0, math.rad(20)) })
	b:add("Mouth", V(0.62, 0.18, 0.1), V(0, 4.3, -0.63), rgb(40, 20, 20), { bone = "Jaw" })
	b:add("Tooth", V(0.14, 0.12, 0.05), V(0.12, 4.34, -0.69), rgb(240, 235, 200), { bone = "Jaw" })
	b.model:SetAttribute("Rig", "Zombie")
end

builders.Zombie = function(scale)
	local b = Rig.new("Zombie", scale)
	zombieBody(b, rgb(70, 110, 200), rgb(60, 48, 40), ZOMBIE_SKIN)
	return b
end

builders.ZombieRunner = function(scale)
	local b = Rig.new("ZombieRunner", scale * 0.95)
	zombieBody(b, rgb(245, 140, 40), rgb(90, 90, 100), ZOMBIE_SKIN)
	b:add("Headband", V(1.3, 0.25, 1.3), V(0, 5.02, 0), rgb(230, 30, 50), { bone = "Head" })
	b:add("Number", V(0.7, 0.7, 0.05), V(0, 3.2, -0.52), WHITE, { bone = "Body" })
	b.model:SetAttribute("Rig", "Runner")
	return b
end

builders.ZombieBrute = function(scale)
	local b = Rig.new("ZombieBrute", scale * 1.5)
	zombieBody(b, rgb(120, 60, 165), rgb(50, 40, 35), rgb(105, 160, 80))
	b:add("Belly", V(1.6, 1.2, 0.6), V(0, 2.7, -0.6), rgb(105, 160, 80), { bone = "Body" })
	b:add("Bandage", V(1.3, 0.2, 1.3), V(0, 4.9, 0), rgb(230, 225, 210), { bone = "Head", rot = CFrame.Angles(0, 0, math.rad(12)) })
	return b
end

builders.ConeZombie = function(scale)
	local b = Rig.new("ConeZombie", scale)
	zombieBody(b, rgb(90, 160, 200), rgb(60, 48, 40), ZOMBIE_SKIN)
	local orange = rgb(255, 120, 30)
	b:add("ArmorBase", V(1.5, 0.22, 1.5), V(0, 5.34, 0), orange, { bone = "Head", armor = true })
	b:add("ArmorMid", V(1.05, 0.7, 1.05), V(0, 5.78, 0), orange, { bone = "Head", armor = true })
	b:add("ArmorStripe", V(1.1, 0.18, 1.1), V(0, 5.82, 0), WHITE, { bone = "Head", armor = true })
	b:add("ArmorTop", V(0.64, 0.6, 0.64), V(0, 6.4, 0), orange, { bone = "Head", armor = true })
	b:add("ArmorTip", V(0.32, 0.28, 0.32), V(0, 6.83, 0), orange, { bone = "Head", armor = true })
	return b
end

builders.Crawler = function(scale)
	local b = Rig.new("Crawler", scale)
	local skin = rgb(135, 175, 100)
	b:setRoot(V(2, 1.2, 3), 0.3)
	b:bone("Body", V(0, 0.9, 0.4))
	b:bone("Head", V(0, 1.2, -1.1), "Body")
	b:bone("Jaw", V(0, 1.12, -1.7), "Head")
	b:bone("ArmL", V(-0.8, 1.1, -0.9), "Body")
	b:bone("ArmR", V(0.8, 1.1, -0.9), "Body")
	b:bone("LegL", V(-0.45, 0.8, 1.2), "Body")
	b:bone("LegR", V(0.45, 0.8, 1.2), "Body")
	b:add("Torso", V(1.8, 0.9, 2.2), V(0, 0.95, 0.2), rgb(120, 95, 75), { bone = "Body" })
	b:add("Spine", V(0.3, 0.2, 1.8), V(0, 1.45, 0.2), rgb(230, 225, 200), { bone = "Body" })
	b:add("Head", V(1.1, 1.0, 1.1), V(0, 1.35, -1.55), skin, { bone = "Head" })
	b:add("EyeL", V(0.24, 0.24, 0.1), V(-0.25, 1.55, -2.11), rgb(255, 40, 40), { bone = "Head", material = NEON })
	b:add("EyeR", V(0.24, 0.24, 0.1), V(0.25, 1.55, -2.11), rgb(255, 40, 40), { bone = "Head", material = NEON })
	b:add("Mouth", V(0.55, 0.16, 0.1), V(0, 1.12, -2.11), rgb(40, 20, 20), { bone = "Jaw" })
	b:add("LeftArm", V(0.5, 0.5, 1.9), V(-0.8, 0.7, -1.7), skin, { bone = "ArmL", rot = CFrame.Angles(math.rad(-22), 0, 0) })
	b:add("RightArm", V(0.5, 0.5, 1.9), V(0.8, 0.7, -1.7), skin, { bone = "ArmR", rot = CFrame.Angles(math.rad(-22), 0, 0) })
	b:add("LeftLeg", V(0.6, 0.55, 1.9), V(-0.45, 0.45, 2.1), rgb(60, 48, 40), { bone = "LegL" })
	b:add("RightLeg", V(0.6, 0.55, 1.9), V(0.45, 0.45, 2.1), rgb(60, 48, 40), { bone = "LegR" })
	b.model:SetAttribute("Rig", "Crawler")
	return b
end

builders.Spitter = function(scale)
	local b = Rig.new("Spitter", scale)
	zombieBody(b, rgb(200, 190, 60), rgb(70, 60, 50), rgb(140, 190, 80))
	b:add("Sac", V(0.95, 0.95, 0.95), V(0, 4.05, -0.6), rgb(150, 255, 60), { bone = "Jaw", material = NEON, shape = BALL })
	b:add("Drip", V(0.12, 0.4, 0.12), V(0.2, 3.6, -0.9), rgb(150, 255, 60), { bone = "Jaw", material = NEON })
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Nurse = function(scale)
	local b = Rig.new("Nurse", scale)
	zombieBody(b, rgb(240, 240, 245), rgb(240, 240, 245), rgb(150, 190, 120))
	b:add("Skirt", V(2.3, 0.9, 1.3), V(0, 2.05, 0), rgb(240, 240, 245), { bone = "Body" })
	b:add("Cap", V(1.0, 0.4, 0.6), V(0, 5.4, -0.15), WHITE, { bone = "Head" })
	b:add("CrossH", V(0.34, 0.1, 0.05), V(0, 5.42, -0.47), rgb(230, 30, 50), { bone = "Head" })
	b:add("CrossV", V(0.1, 0.34, 0.05), V(0, 5.42, -0.47), rgb(230, 30, 50), { bone = "Head" })
	b:add("Hair", V(1.35, 0.9, 0.4), V(0, 4.9, 0.55), rgb(60, 40, 30), { bone = "Head" })
	b:add("Syringe", V(0.25, 0.25, 1.3), V(1.45, 3.55, -2.3), rgb(120, 255, 150), { bone = "ArmR", material = Enum.Material.Glass, transparency = 0.2 })
	b:add("Needle", V(0.06, 0.06, 0.6), V(1.45, 3.55, -3.2), rgb(210, 210, 220), { bone = "ArmR", material = METAL })
	return b
end

builders.ZombieKing = function(scale)
	local b = Rig.new("ZombieKing", scale * 2.6)
	zombieBody(b, rgb(90, 20, 40), rgb(40, 30, 30), rgb(100, 150, 80))
	b:add("Belly", V(1.6, 1.2, 0.6), V(0, 2.7, -0.6), rgb(100, 150, 80), { bone = "Body" })
	local gold = rgb(255, 205, 60)
	b:add("CrownBase", V(1.35, 0.35, 1.35), V(0, 5.42, 0), gold, { bone = "Head", material = METAL })
	for i, x in { -0.5, 0, 0.5 } do
		b:add("CrownSpike" .. i, V(0.25, 0.45, 0.25), V(x, 5.8, -0.55), gold, { bone = "Head", material = METAL })
	end
	b:add("CrownGem", V(0.22, 0.22, 0.06), V(0, 5.42, -0.7), rgb(255, 40, 80), { bone = "Head", material = NEON })
	b:add("Cape", V(2.2, 3.2, 0.15), V(0, 2.9, 0.6), rgb(200, 20, 40), { bone = "Body", material = Enum.Material.Fabric })
	b:add("Collar", V(2.4, 0.5, 1.3), V(0, 4.05, 0.1), WHITE, { bone = "Body", material = Enum.Material.Fabric })
	return b
end

builders.DJDecay = function(scale)
	local b = Rig.new("DJDecay", scale * 2.4)
	zombieBody(b, rgb(25, 25, 35), rgb(30, 30, 40), rgb(110, 170, 90))
	local neon = rgb(255, 60, 200)
	b:add("Trim", V(2.05, 0.16, 1.05), V(0, 2.1, 0), neon, { bone = "Body", material = NEON })
	b:add("Hood", V(1.45, 0.9, 0.5), V(0, 4.45, 0.75), rgb(25, 25, 35), { bone = "Head" })
	b:add("Chain", V(1.2, 0.12, 0.06), V(0, 3.7, -0.53), rgb(255, 210, 63), { bone = "Body", material = NEON })
	b:add("PhonesBand", V(1.5, 0.18, 0.3), V(0, 5.35, 0), BLACK, { bone = "Head" })
	b:add("PhonesL", V(0.3, 0.62, 0.62), V(-0.74, 4.7, 0), neon, { bone = "Head", material = NEON })
	b:add("PhonesR", V(0.3, 0.62, 0.62), V(0.74, 4.7, 0), neon, { bone = "Head", material = NEON })
	b:add("Deck", V(2.9, 0.4, 1.2), V(0, 3.25, -1.75), rgb(40, 40, 50), { bone = "Body" })
	b:add("DeckGlow", V(2.95, 0.1, 1.25), V(0, 3.05, -1.75), rgb(41, 224, 255), { bone = "Body", material = NEON })
	for i, x in { -0.75, 0.75 } do
		b:add("Record" .. i, V(0.08, 0.95, 0.95), V(x, 3.49, -1.75), BLACK, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
		b:add("Label" .. i, V(0.1, 0.3, 0.3), V(x, 3.5, -1.75), neon, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS, material = NEON })
	end
	b:add("Slider", V(0.3, 0.1, 0.5), V(0, 3.49, -1.75), rgb(41, 224, 255), { bone = "Body", material = NEON })
	return b
end

----------------------------------------------------------------------
-- DINOS
----------------------------------------------------------------------
local function dinoBody(b, body, belly, accent, big)
	b:setRoot(V(2, 2, 3), 2.2)
	local headSize = if big then V(1.8, 1.6, 2.4) else V(1.2, 1.1, 1.8)
	local headY = if big then 4.4 else 4.1
	b:bone("LegL", V(-0.62, 2.6, 0.3))
	b:bone("LegR", V(0.62, 2.6, 0.3))
	b:bone("Body", V(0, 3, 0.4))
	b:bone("Head", V(0, headY - 0.2, -1.6), "Body")
	b:bone("Jaw", V(0, headY - headSize.Y / 2, -1.7), "Head")
	b:bone("Tail", V(0, 3.2, 1.5), "Body")
	b:bone("TailTip", V(0, 3.5, 4.2), "Tail")
	b:bone("ArmL", V(-0.7, 2.95, -1.35), "Body")
	b:bone("ArmR", V(0.7, 2.95, -1.35), "Body")
	b:add("Body", V(1.7, 1.7, 3.3), V(0, 3, 0), body, { bone = "Body" })
	b:add("Belly", V(1.4, 0.3, 2.6), V(0, 2.1, -0.1), belly, { bone = "Body" })
	b:add("Stripe", V(0.5, 0.2, 3), V(0, 3.9, 0), accent, { bone = "Body" })
	b:add("Head", headSize, V(0, headY, -2.3), body, { bone = "Head" })
	b:add("Teeth", V(headSize.X * 0.8, 0.15, 0.2), V(0, headY - headSize.Y / 2 - 0.02, -2.3 - headSize.Z / 2 + 0.2), rgb(255, 255, 240), { bone = "Head" })
	b:add("Jaw", V(headSize.X * 0.85, 0.45, headSize.Z * 0.8), V(0, headY - headSize.Y / 2 - 0.2, -2.4), belly, { bone = "Jaw" })
	b:add("LowerTeeth", V(headSize.X * 0.7, 0.12, 0.16), V(0, headY - headSize.Y / 2 + 0.06, -2.3 - headSize.Z / 2 + 0.35), rgb(255, 255, 240), { bone = "Jaw" })
	b:add("EyeL", V(0.1, 0.28, 0.28), V(-headSize.X / 2 - 0.01, headY + 0.25, -2.6), rgb(255, 230, 40), { bone = "Head", material = NEON })
	b:add("EyeR", V(0.1, 0.28, 0.28), V(headSize.X / 2 + 0.01, headY + 0.25, -2.6), rgb(255, 230, 40), { bone = "Head", material = NEON })
	b:add("Nostril", V(0.5, 0.08, 0.05), V(0, headY + 0.2, -2.3 - headSize.Z / 2 - 0.01), rgb(40, 30, 30), { bone = "Head" })
	b:add("Tail", V(0.9, 0.9, 3), V(0, 3.25, 2.9), body, { bone = "Tail", rot = CFrame.Angles(math.rad(-8), 0, 0) })
	b:add("TailTip", V(0.55, 0.55, 1.6), V(0, 3.55, 4.95), body, { bone = "TailTip", rot = CFrame.Angles(math.rad(-12), 0, 0) })
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		b:add("Thigh" .. n, V(0.75, 1.4, 1.1), V(0.62 * side, 1.95, 0.3), body, { bone = "Leg" .. n })
		b:add("Shin" .. n, V(0.5, 1.4, 0.5), V(0.62 * side, 0.75, 0.6), body, { bone = "Leg" .. n })
		b:add("Foot" .. n, V(0.75, 0.3, 1.2), V(0.62 * side, 0.15, 0.2), belly, { bone = "Leg" .. n })
		b:add("Claw" .. n, V(0.7, 0.14, 0.2), V(0.62 * side, 0.1, -0.45), rgb(240, 235, 220), { bone = "Leg" .. n })
		b:add("Arm" .. n, V(0.3, 0.8, 0.3), V(0.7 * side, 2.6, -1.35), body, { bone = "Arm" .. n })
	end
	if big then
		for i = 1, 5 do
			b:add("Spike" .. i, V(0.3, 0.8, 0.5), V(0, 4.1, -1.6 + i * 0.7), accent, { bone = "Body", rot = CFrame.Angles(math.rad(20), 0, 0) })
		end
	end
	b.model:SetAttribute("Rig", "Dino")
end

builders.Raptor = function(scale)
	local b = Rig.new("Raptor", scale)
	dinoBody(b, rgb(80, 160, 70), rgb(230, 220, 160), rgb(255, 140, 40), false)
	b:add("Feathers", V(0.3, 0.6, 1.2), V(0, 4.75, -1.9), rgb(255, 140, 40), { bone = "Head", rot = CFrame.Angles(math.rad(25), 0, 0) })
	return b
end

builders.Compy = function(scale)
	local b = Rig.new("Compy", scale * 0.55)
	dinoBody(b, rgb(150, 200, 60), rgb(250, 240, 190), rgb(60, 120, 40), false)
	return b
end

builders.Dilo = function(scale)
	local b = Rig.new("Dilo", scale * 1.05)
	dinoBody(b, rgb(60, 130, 120), rgb(240, 230, 170), rgb(255, 220, 40), false)
	local frill = rgb(255, 210, 40)
	b:add("FrillL", V(0.12, 1.3, 1.1), V(-0.8, 4.2, -1.85), frill, { bone = "Head", rot = CFrame.Angles(0, math.rad(-25), math.rad(-20)) })
	b:add("FrillR", V(0.12, 1.3, 1.1), V(0.8, 4.2, -1.85), frill, { bone = "Head", rot = CFrame.Angles(0, math.rad(25), math.rad(20)) })
	b:add("CrestL", V(0.12, 0.5, 1.2), V(-0.25, 4.85, -2.3), rgb(230, 60, 60), { bone = "Head" })
	b:add("CrestR", V(0.12, 0.5, 1.2), V(0.25, 4.85, -2.3), rgb(230, 60, 60), { bone = "Head" })
	b:add("Venom", V(0.4, 0.4, 0.4), V(0, 3.55, -3.2), rgb(200, 255, 60), { bone = "Jaw", material = NEON, shape = BALL })
	return b
end

builders.MegaRex = function(scale)
	local b = Rig.new("MegaRex", scale * 2.6)
	dinoBody(b, rgb(150, 30, 35), rgb(240, 190, 150), rgb(40, 20, 20), true)
	b:add("Scar", V(0.08, 0.9, 0.08), V(0.91, 4.6, -2.4), rgb(240, 200, 190), { bone = "Head", rot = CFrame.Angles(math.rad(30), 0, 0) })
	return b
end

builders.Spino = function(scale)
	local b = Rig.new("Spino", scale * 2.6)
	dinoBody(b, rgb(55, 75, 110), rgb(220, 200, 160), rgb(255, 120, 40), true)
	local sail = rgb(255, 110, 40)
	for i = 1, 7 do
		local h = 1.0 + math.sin(i / 8 * math.pi) * 1.8
		b:add("Sail" .. i, V(0.2, h, 0.5), V(0, 3.9 + h / 2, -1.5 + i * 0.45), if i % 2 == 0 then sail else rgb(255, 170, 60), { bone = "Body" })
	end
	b:add("Snout", V(1.2, 0.9, 1.6), V(0, 4.2, -4.2), rgb(55, 75, 110), { bone = "Head" })
	b:add("SnoutTeeth", V(1.0, 0.14, 1.4), V(0, 3.72, -4.2), rgb(255, 255, 240), { bone = "Head" })
	return b
end

-- four-legged builders
local function quadLegs(b, color, spread, z, hip, legSize)
	for _, info in { { "FL", -1, -1 }, { "FR", 1, -1 }, { "BL", -1, 1 }, { "BR", 1, 1 } } do
		local x = spread * info[2]
		local zz = z * info[3]
		b:bone("Leg" .. info[1], V(x, hip, zz))
		b:add("Leg" .. info[1], legSize, V(x, legSize.Y / 2, zz), color, { bone = "Leg" .. info[1] })
		b:add("Toe" .. info[1], V(legSize.X + 0.1, 0.2, 0.3), V(x, 0.1, zz - legSize.Z / 2), rgb(240, 235, 220), { bone = "Leg" .. info[1] })
	end
end

builders.Trike = function(scale)
	local b = Rig.new("Trike", scale)
	local body = rgb(70, 140, 150)
	local frill = rgb(255, 140, 40)
	local horn = rgb(250, 245, 225)
	b:setRoot(V(3, 2.4, 4.5), 1.8)
	b:bone("Body", V(0, 2.6, 0))
	b:bone("Head", V(0, 3.2, -2.2), "Body")
	b:bone("Tail", V(0, 3, 2.3), "Body")
	quadLegs(b, body, 1.1, 1.6, 1.9, V(0.9, 1.9, 0.9))
	b:add("Body", V(3, 2.4, 4.6), V(0, 3, 0), body, { bone = "Body" })
	b:add("Back", V(2.4, 0.4, 3.6), V(0, 4.3, 0.2), rgb(55, 115, 125), { bone = "Body" })
	b:add("Head", V(2, 1.6, 1.8), V(0, 3.2, -3.0), body, { bone = "Head" })
	b:add("Frill", V(3.4, 2.6, 0.4), V(0, 4.0, -2.2), frill, { bone = "Head" })
	b:add("FrillSpots", V(2.6, 0.3, 0.42), V(0, 4.8, -2.2), rgb(255, 210, 63), { bone = "Head" })
	b:add("HornL", V(0.3, 0.3, 1.8), V(-0.6, 4.1, -4.1), horn, { bone = "Head", rot = CFrame.Angles(math.rad(20), 0, 0) })
	b:add("HornR", V(0.3, 0.3, 1.8), V(0.6, 4.1, -4.1), horn, { bone = "Head", rot = CFrame.Angles(math.rad(20), 0, 0) })
	b:add("NoseHorn", V(0.3, 0.3, 0.9), V(0, 3.3, -4.2), horn, { bone = "Head" })
	b:add("EyeL", V(0.1, 0.3, 0.3), V(-1.01, 3.5, -3.3), rgb(20, 20, 20), { bone = "Head" })
	b:add("EyeR", V(0.1, 0.3, 0.3), V(1.01, 3.5, -3.3), rgb(20, 20, 20), { bone = "Head" })
	b:add("Tail", V(1, 1, 2), V(0, 3, 3.2), body, { bone = "Tail" })
	b.model:SetAttribute("Rig", "Quad")
	return b
end

builders.Ankylo = function(scale)
	local b = Rig.new("Ankylo", scale * 1.05)
	local body = rgb(150, 120, 80)
	local plate = rgb(95, 75, 55)
	b:setRoot(V(3.2, 2, 4.6), 1.3)
	b:bone("Body", V(0, 2.2, 0))
	b:bone("Head", V(0, 2.4, -2.4), "Body")
	b:bone("Tail", V(0, 2.5, 2.3), "Body")
	b:bone("TailTip", V(0, 2.5, 5.2), "Tail")
	quadLegs(b, body, 1.2, 1.6, 1.4, V(0.9, 1.4, 0.9))
	b:add("Body", V(3.2, 1.9, 4.8), V(0, 2.5, 0), body, { bone = "Body" })
	b:add("Shell", V(3.5, 0.9, 4.6), V(0, 3.6, 0), plate, { bone = "Body" })
	for i = 0, 3 do
		for _, x in { -1.1, 0, 1.1 } do
			b:add("Stud", V(0.45, 0.5, 0.45), V(x, 4.2, -1.6 + i * 1.1), rgb(225, 210, 170), { bone = "Body" })
		end
	end
	for _, side in { -1, 1 } do
		for i = 0, 2 do
			b:add("SideSpike", V(0.7, 0.3, 0.3), V(1.95 * side, 2.9, -1.2 + i * 1.3), rgb(225, 210, 170), { bone = "Body" })
		end
	end
	b:add("Head", V(1.6, 1.1, 1.3), V(0, 2.4, -3.0), body, { bone = "Head" })
	b:add("HeadPlate", V(1.7, 0.3, 1.2), V(0, 3.05, -3.0), plate, { bone = "Head" })
	b:add("Beak", V(1.1, 0.5, 0.4), V(0, 2.1, -3.75), rgb(225, 210, 170), { bone = "Head" })
	b:add("EyeL", V(0.1, 0.25, 0.25), V(-0.81, 2.6, -3.2), rgb(20, 20, 20), { bone = "Head" })
	b:add("EyeR", V(0.1, 0.25, 0.25), V(0.81, 2.6, -3.2), rgb(20, 20, 20), { bone = "Head" })
	b:add("Tail", V(0.8, 0.8, 3), V(0, 2.5, 3.8), body, { bone = "Tail" })
	b:add("Club", V(1.6, 1.1, 1.3), V(0, 2.5, 5.6), plate, { bone = "TailTip" })
	b:add("ClubSpikes", V(2.1, 0.3, 0.4), V(0, 2.5, 5.6), rgb(225, 210, 170), { bone = "TailTip" })
	b.model:SetAttribute("Rig", "Quad")
	return b
end

builders.Ptero = function(scale)
	local b = Rig.new("Ptero", scale)
	local skin = rgb(90, 150, 170)
	local membrane = rgb(255, 140, 90)
	local beak = rgb(255, 205, 70)
	b:setRoot(V(2, 1.4, 2.6), 7)
	b:bone("Body", V(0, 7.7, 0))
	b:bone("Head", V(0, 8.2, -1.3), "Body")
	b:bone("Jaw", V(0, 8.05, -2.3), "Head")
	b:bone("WingL", V(-0.65, 8.0, -0.2), "Body")
	b:bone("WingR", V(0.65, 8.0, -0.2), "Body")
	b:bone("LegL", V(-0.4, 7.2, 0.6), "Body")
	b:bone("LegR", V(0.4, 7.2, 0.6), "Body")
	b:add("Body", V(1.3, 1.1, 2.6), V(0, 7.7, 0), skin, { bone = "Body" })
	b:add("Belly", V(1.0, 0.2, 2.0), V(0, 7.15, 0), rgb(230, 225, 200), { bone = "Body" })
	b:add("Head", V(0.9, 0.9, 1.3), V(0, 8.3, -1.8), skin, { bone = "Head" })
	b:add("Crest", V(0.2, 0.8, 1.6), V(0, 8.85, -1.1), membrane, { bone = "Head", rot = CFrame.Angles(math.rad(20), 0, 0) })
	b:add("Beak", V(0.5, 0.35, 1.8), V(0, 8.3, -3.2), beak, { bone = "Head" })
	b:add("LowerBeak", V(0.44, 0.2, 1.5), V(0, 8.02, -3.0), beak, { bone = "Jaw" })
	b:add("EyeL", V(0.08, 0.22, 0.22), V(-0.46, 8.45, -2.1), rgb(20, 20, 20), { bone = "Head" })
	b:add("EyeR", V(0.08, 0.22, 0.22), V(0.46, 8.45, -2.1), rgb(20, 20, 20), { bone = "Head" })
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		b:add("WingArm" .. n, V(4.5, 0.25, 0.4), V(2.9 * side, 8.0, -0.3), skin, { bone = "Wing" .. n })
		b:add("Membrane" .. n, V(4.4, 0.12, 2.0), V(2.9 * side, 7.95, 0.8), membrane, { bone = "Wing" .. n })
		b:add("WingTip" .. n, V(1.2, 0.2, 0.9), V(5.4 * side, 8.0, 0.2), skin, { bone = "Wing" .. n })
		b:add("Leg" .. n, V(0.2, 1.0, 0.2), V(0.4 * side, 6.7, 0.6), skin, { bone = "Leg" .. n })
		b:add("Foot" .. n, V(0.4, 0.15, 0.5), V(0.4 * side, 6.2, 0.45), beak, { bone = "Leg" .. n })
	end
	b:add("Tail", V(0.25, 0.25, 1.4), V(0, 7.8, 1.9), skin, { bone = "Body" })
	b.model:SetAttribute("Rig", "Flyer")
	return b
end

----------------------------------------------------------------------
-- BRAINROTS (original characters)
----------------------------------------------------------------------
-- thin cartoon legs with sneakers; bones LegL/LegR at hip height `h`
local function toonLegs(b, x, h, legColor, shoeColor, soleColor)
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		b:bone("Leg" .. n, V(x * side, h, 0))
		b:add("Leg" .. n, V(0.3, h - 0.2, 0.3), V(x * side, (h + 0.2) / 2 + 0.1, 0), legColor, { bone = "Leg" .. n })
		b:add("Shoe" .. n, V(0.62, 0.36, 0.95), V(x * side, 0.2, -0.15), shoeColor, { bone = "Leg" .. n })
		if soleColor then
			b:add("Sole" .. n, V(0.64, 0.1, 0.97), V(x * side, 0.05, -0.15), soleColor, { bone = "Leg" .. n })
		end
	end
end

builders.Toastino = function(scale)
	local b = Rig.new("Toastino", scale)
	local bread = rgb(235, 195, 125)
	local crust = rgb(160, 95, 40)
	b:setRoot(V(2, 2, 0.6), 1.6)
	toonLegs(b, 0.5, 1.6, BLACK, WHITE, rgb(255, 80, 180))
	b:bone("Body", V(0, 1.6, 0))
	b:bone("ArmL", V(-1.35, 3.3, 0), "Body")
	b:bone("ArmR", V(1.35, 3.3, 0), "Body")
	b:bone("Spin", V(0, 0.9, 0))
	b:add("Head", V(2.6, 3, 0.6), V(0, 3.1, 0), bread, { bone = "Body" })
	b:add("CrustL", V(0.25, 3, 0.7), V(-1.3, 3.1, 0), crust, { bone = "Body" })
	b:add("CrustR", V(0.25, 3, 0.7), V(1.3, 3.1, 0), crust, { bone = "Body" })
	b:add("CrustBottom", V(2.8, 0.25, 0.7), V(0, 1.6, 0), crust, { bone = "Body" })
	b:add("TopL", V(0.7, 1.7, 1.7), V(-0.65, 4.4, 0), crust, { bone = "Body", shape = CYL, rot = ROT_Z_AXIS })
	b:add("TopR", V(0.7, 1.7, 1.7), V(0.65, 4.4, 0), crust, { bone = "Body", shape = CYL, rot = ROT_Z_AXIS })
	b:add("TopFill", V(0.6, 1.5, 1.5), V(-0.65, 4.4, -0.06), bread, { bone = "Body", shape = CYL, rot = ROT_Z_AXIS })
	b:add("TopFill2", V(0.6, 1.5, 1.5), V(0.65, 4.4, -0.06), bread, { bone = "Body", shape = CYL, rot = ROT_Z_AXIS })
	b:eyes(0.5, 3.5, -0.34, 0.55, "Body")
	b:add("Mouth", V(0.9, 0.22, 0.08), V(0, 2.7, -0.34), rgb(200, 40, 60), { bone = "Body" })
	b:add("Butter", V(0.7, 0.12, 0.5), V(0.3, 4.95, 0), rgb(255, 240, 150), { bone = "Body" })
	b:add("ArmL", V(0.3, 1.2, 0.3), V(-1.55, 3, 0), BLACK, { bone = "ArmL", rot = CFrame.Angles(0, 0, math.rad(-30)) })
	b:add("ArmR", V(0.3, 1.2, 0.3), V(1.55, 3, 0), BLACK, { bone = "ArmR", rot = CFrame.Angles(0, 0, math.rad(30)) })
	b:add("Tornado", V(2.4, 2.4, 2.4), V(0, 0.9, 0), rgb(200, 210, 230), {
		bone = "Spin",
		shape = CYL,
		rot = ROT_Y_AXIS,
		transparency = 0.65,
		material = Enum.Material.Glass,
		shadow = false,
	})
	b:add("Swirl", V(0.2, 2.6, 0.3), V(1.1, 0.9, 0), rgb(230, 235, 245), { bone = "Spin", transparency = 0.4, shadow = false })
	b:add("Swirl2", V(0.2, 2.2, 0.3), V(-1.0, 1.0, 0.4), rgb(230, 235, 245), { bone = "Spin", transparency = 0.4, shadow = false })
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Fridge = function(scale)
	local b = Rig.new("Fridge", scale)
	local white = rgb(240, 245, 250)
	local steel = rgb(170, 175, 185)
	b:setRoot(V(2.6, 3, 1.8), 1.2)
	b:bone("LegL", V(-0.7, 1.2, 0))
	b:bone("LegR", V(0.7, 1.2, 0))
	b:bone("Body", V(0, 1.2, 0))
	b:bone("Jaw", V(0, 4.4, -1.0), "Body")
	b:bone("ArmL", V(-1.72, 4.8, 0), "Body")
	b:bone("ArmR", V(1.72, 4.8, 0), "Body")
	b:add("LegL", V(0.5, 1.2, 0.5), V(-0.7, 0.6, 0), steel, { bone = "LegL" })
	b:add("LegR", V(0.5, 1.2, 0.5), V(0.7, 0.6, 0), steel, { bone = "LegR" })
	b:add("Head", V(3, 5, 2), V(0, 3.7, 0), white, { bone = "Body" })
	b:add("DoorLine", V(2.9, 0.08, 0.05), V(0, 4.8, -1.02), steel, { bone = "Body" })
	b:add("HandleTop", V(0.15, 1.2, 0.15), V(1.15, 5.6, -1.1), steel, { bone = "Body", material = METAL })
	b:add("HandleBottom", V(0.15, 1.4, 0.15), V(1.15, 3.6, -1.1), steel, { bone = "Body", material = METAL })
	b:add("EyeL", V(0.35, 0.45, 0.08), V(-0.5, 5.6, -1.03), rgb(20, 20, 20), { bone = "Body" })
	b:add("EyeR", V(0.35, 0.45, 0.08), V(0.5, 5.6, -1.03), rgb(20, 20, 20), { bone = "Body" })
	b:add("BrowL", V(0.6, 0.12, 0.08), V(-0.5, 6.0, -1.03), rgb(20, 20, 20), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(-18)) })
	b:add("BrowR", V(0.6, 0.12, 0.08), V(0.5, 6.0, -1.03), rgb(20, 20, 20), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(18)) })
	b:add("Teeth", V(1.4, 0.16, 0.09), V(0, 4.3, -1.04), WHITE, { bone = "Body" })
	b:add("Mouth", V(1.6, 0.55, 0.08), V(0, 4.05, -1.03), rgb(30, 20, 30), { bone = "Jaw" })
	b:add("LowTeeth", V(1.3, 0.14, 0.09), V(0, 3.85, -1.05), WHITE, { bone = "Jaw" })
	b:add("MagnetA", V(0.35, 0.35, 0.08), V(-0.9, 3.0, -1.03), rgb(255, 80, 180), { bone = "Body" })
	b:add("MagnetB", V(0.35, 0.35, 0.08), V(-0.4, 2.5, -1.03), rgb(80, 200, 255), { bone = "Body" })
	b:add("MagnetC", V(0.35, 0.35, 0.08), V(0.3, 2.9, -1.03), rgb(255, 220, 60), { bone = "Body" })
	b:add("ArmL", V(0.4, 1.6, 0.4), V(-1.72, 4, 0), steel, { bone = "ArmL" })
	b:add("ArmR", V(0.4, 1.6, 0.4), V(1.72, 4, 0), steel, { bone = "ArmR" })
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Pizza = function(scale)
	local b = Rig.new("Pizza", scale)
	local cheese = rgb(255, 205, 70)
	local pep = rgb(200, 40, 40)
	b:setRoot(V(2, 2, 0.6), 1.6)
	toonLegs(b, 0.45, 1.6, BLACK, rgb(230, 40, 40), WHITE)
	b:bone("Body", V(0, 1.6, 0))
	b:bone("ArmL", V(-1.4, 4.4, 0), "Body")
	b:bone("ArmR", V(1.4, 4.4, 0), "Body")
	local W, H, T = 1.5, 3.4, 0.4
	local rightRot = CFrame.fromMatrix(Vector3.zero, V(0, 0, -1), V(0, -1, 0), V(-1, 0, 0))
	local leftRot = CFrame.fromMatrix(Vector3.zero, V(0, 0, 1), V(0, -1, 0), V(1, 0, 0))
	b:add("SliceR", V(T, H, W), V(W / 2, 1.6 + H / 2, 0), cheese, { bone = "Body", class = "WedgePart", rot = rightRot })
	b:add("Head", V(T, H, W), V(-W / 2, 1.6 + H / 2, 0), cheese, { bone = "Body", class = "WedgePart", rot = leftRot })
	b:add("Crust", V(3.2, 0.6, 0.6), V(0, 5.2, 0), rgb(200, 130, 50), { bone = "Body" })
	for i, p in { V(-0.75, 4.05, -0.22), V(0.7, 4.1, -0.22), V(0, 2.55, -0.22) } do
		b:add("Pepperoni" .. i, V(0.08, 0.55, 0.55), p, pep, { bone = "Body", shape = CYL, rot = ROT_Z_AXIS })
	end
	b:eyes(0.35, 4.6, -0.24, 0.42, "Body")
	b:add("Mouth", V(0.5, 0.14, 0.06), V(0, 3.35, -0.24), rgb(120, 20, 20), { bone = "Body" })
	b:add("ArmL", V(0.3, 1.1, 0.3), V(-1.4, 4, 0), BLACK, { bone = "ArmL" })
	b:add("ArmR", V(0.3, 1.1, 0.3), V(1.4, 4, 0), BLACK, { bone = "ArmR" })
	b:add("Fuse", V(0.15, 0.8, 0.15), V(0, 5.9, 0), BLACK, { bone = "Body" })
	local spark = b:add("Spark", V(0.4, 0.4, 0.4), V(0, 6.35, 0), rgb(255, 150, 30), { bone = "Body", shape = BALL, material = NEON })
	local sparkles = Instance.new("Sparkles")
	sparkles.SparkleColor = rgb(255, 170, 40)
	sparkles.Parent = spark
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Sharkini = function(scale)
	local b = Rig.new("Sharkini", scale)
	local grey = rgb(110, 140, 170)
	local belly = rgb(235, 240, 245)
	local shoe = rgb(60, 120, 255)
	b:setRoot(V(2, 2, 1.2), 1.4)
	toonLegs(b, 0.5, 1.5, grey, shoe, WHITE)
	b:bone("Body", V(0, 1.5, 0))
	b:bone("Jaw", V(0, 3.75, -0.85), "Body")
	b:bone("ArmL", V(-1.0, 3.2, 0), "Body")
	b:bone("ArmR", V(1.0, 3.2, 0), "Body")
	b:bone("Tail", V(0, 2.0, 0.8), "Body")
	b:add("Head", V(1.9, 3.2, 1.7), V(0, 3.1, 0), grey, { bone = "Body" })
	b:add("Belly", V(1.4, 2.2, 0.1), V(0, 2.8, -0.86), belly, { bone = "Body" })
	b:add("Snout", V(1.7, 1.0, 1.0), V(0, 4.55, -0.9), grey, { bone = "Body" })
	b:add("Nose", V(1.2, 0.7, 0.5), V(0, 4.5, -1.5), grey, { bone = "Body" })
	b:add("EyeL", V(0.1, 0.34, 0.34), V(-0.86, 4.7, -0.9), BLACK, { bone = "Body" })
	b:add("EyeR", V(0.1, 0.34, 0.34), V(0.86, 4.7, -0.9), BLACK, { bone = "Body" })
	b:add("Teeth", V(1.3, 0.16, 0.12), V(0, 3.98, -0.93), WHITE, { bone = "Body" })
	b:add("Mouth", V(1.4, 0.5, 0.1), V(0, 3.7, -0.9), rgb(90, 20, 40), { bone = "Jaw" })
	b:add("LowTeeth", V(1.2, 0.14, 0.12), V(0, 3.55, -0.95), WHITE, { bone = "Jaw" })
	b:add("Fin", V(0.25, 1.3, 0.9), V(0, 4.9, 0.45), grey, { bone = "Body", rot = CFrame.Angles(math.rad(30), 0, 0) })
	b:add("FinL", V(0.2, 0.9, 0.6), V(-1.1, 2.9, 0), grey, { bone = "ArmL", rot = CFrame.Angles(0, 0, math.rad(-20)) })
	b:add("FinR", V(0.2, 0.9, 0.6), V(1.1, 2.9, 0), grey, { bone = "ArmR", rot = CFrame.Angles(0, 0, math.rad(20)) })
	b:add("Tail", V(0.3, 1.4, 1.0), V(0, 1.9, 1.3), grey, { bone = "Tail", rot = CFrame.Angles(math.rad(40), 0, 0) })
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Bonkolini = function(scale)
	local b = Rig.new("Bonkolini", scale * 1.1)
	local wood = rgb(150, 100, 60)
	local rings = rgb(225, 185, 125)
	b:setRoot(V(2, 2, 2), 1.4)
	b:bone("LegL", V(-0.5, 1.5, 0))
	b:bone("LegR", V(0.5, 1.5, 0))
	b:add("LegL", V(0.4, 1.4, 0.4), V(-0.5, 0.8, 0), rgb(110, 70, 40), { bone = "LegL" })
	b:add("LegR", V(0.4, 1.4, 0.4), V(0.5, 0.8, 0), rgb(110, 70, 40), { bone = "LegR" })
	b:add("FootL", V(0.6, 0.25, 0.8), V(-0.5, 0.12, -0.15), rgb(110, 70, 40), { bone = "LegL" })
	b:add("FootR", V(0.6, 0.25, 0.8), V(0.5, 0.12, -0.15), rgb(110, 70, 40), { bone = "LegR" })
	b:bone("Body", V(0, 1.5, 0))
	b:bone("ArmL", V(-1.1, 3.8, 0), "Body")
	b:bone("ArmR", V(1.1, 3.8, 0), "Body")
	b:add("Head", V(4, 2.2, 2.2), V(0, 3.4, 0), wood, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS, material = Enum.Material.Wood })
	b:add("Rings", V(0.1, 2.0, 2.0), V(0, 5.42, 0), rings, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS, material = Enum.Material.Wood })
	b:add("Branch", V(0.3, 0.9, 0.3), V(0.7, 5.8, 0.2), rgb(110, 70, 40), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(-25)) })
	b:add("Leaf", V(0.6, 0.1, 0.4), V(0.95, 6.25, 0.2), rgb(90, 200, 80), { bone = "Body" })
	b:eyes(0.42, 4.3, -1.1, 0.42, "Body")
	b:add("BrowL", V(0.5, 0.12, 0.08), V(-0.42, 4.65, -1.12), rgb(60, 35, 20), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(-22)) })
	b:add("BrowR", V(0.5, 0.12, 0.08), V(0.42, 4.65, -1.12), rgb(60, 35, 20), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(22)) })
	b:add("Mouth", V(0.9, 0.2, 0.08), V(0, 3.55, -1.1), rgb(60, 25, 20), { bone = "Body" })
	b:add("ArmL", V(0.35, 1.5, 0.35), V(-1.35, 3.1, 0), rgb(110, 70, 40), { bone = "ArmL" })
	b:add("ArmR", V(0.35, 1.5, 0.35), V(1.35, 3.1, 0), rgb(110, 70, 40), { bone = "ArmR" })
	b:add("Bat", V(3.2, 0.55, 0.55), V(1.45, 3.9, -0.45), rgb(230, 190, 130), { bone = "ArmR", shape = CYL, rot = ROT_Y_AXIS, material = Enum.Material.Wood })
	b:add("BatTape", V(0.6, 0.6, 0.6), V(1.45, 2.65, -0.45), rgb(230, 40, 60), { bone = "ArmR", shape = CYL, rot = ROT_Y_AXIS })
	b.model:SetAttribute("Rig", "Biped")
	return b
end

local function banana(name, scale)
	local b = Rig.new(name, scale)
	local yellow = rgb(255, 225, 60)
	local brown = rgb(110, 80, 40)
	b:setRoot(V(1.8, 2.2, 1.2), 1.3)
	toonLegs(b, 0.4, 1.3, BLACK, rgb(255, 60, 60), WHITE)
	b:bone("Body", V(0, 1.3, 0))
	b:bone("ArmL", V(-0.75, 3.2, 0), "Body")
	b:bone("ArmR", V(0.75, 3.2, 0), "Body")
	b:add("BodyLow", V(1.3, 1.3, 1.1), V(0, 2.0, 0.25), yellow, { bone = "Body", rot = CFrame.Angles(math.rad(15), 0, 0) })
	b:add("Head", V(1.4, 1.6, 1.2), V(0, 3.3, 0), yellow, { bone = "Body" })
	b:add("BodyTop", V(1.1, 1.2, 1.0), V(0, 4.5, 0.3), yellow, { bone = "Body", rot = CFrame.Angles(math.rad(20), 0, 0) })
	b:add("Stem", V(0.4, 0.6, 0.4), V(0, 5.3, 0.6), brown, { bone = "Body", rot = CFrame.Angles(math.rad(25), 0, 0) })
	b:add("Tip", V(0.5, 0.3, 0.5), V(0, 1.35, 0.4), brown, { bone = "Body" })
	b:add("Spot", V(0.25, 0.25, 0.05), V(0.45, 2.3, -0.33), brown, { bone = "Body" })
	b:eyes(0.3, 3.6, -0.62, 0.4, "Body")
	b:add("Mouth", V(0.7, 0.15, 0.08), V(0, 2.95, -0.63), rgb(120, 30, 30), { bone = "Body" })
	b:add("EarL", V(0.2, 0.45, 0.45), V(-0.8, 3.55, 0), brown, { bone = "Body" })
	b:add("EarR", V(0.2, 0.45, 0.45), V(0.8, 3.55, 0), brown, { bone = "Body" })
	b:add("ArmL", V(0.25, 1.1, 0.25), V(-0.85, 2.7, 0), BLACK, { bone = "ArmL" })
	b:add("ArmR", V(0.25, 1.1, 0.25), V(0.85, 2.7, 0), BLACK, { bone = "ArmR" })
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Bananino = function(scale)
	return banana("Bananino", scale * 1.1)
end

builders.MiniBanana = function(scale)
	return banana("MiniBanana", scale * 0.6)
end

builders.Cactuso = function(scale)
	local b = Rig.new("Cactuso", scale * 1.05)
	local green = rgb(70, 170, 80)
	local darkGreen = rgb(45, 125, 60)
	local pot = rgb(205, 105, 65)
	b:setRoot(V(2, 2, 2), 1.0)
	b:bone("LegL", V(-0.5, 1.1, 0))
	b:bone("LegR", V(0.5, 1.1, 0))
	b:add("LegL", V(0.35, 1.0, 0.35), V(-0.5, 0.55, 0), pot, { bone = "LegL" })
	b:add("LegR", V(0.35, 1.0, 0.35), V(0.5, 0.55, 0), pot, { bone = "LegR" })
	b:bone("Body", V(0, 1.1, 0))
	b:bone("ArmL", V(-0.8, 4.2, 0), "Body")
	b:bone("ArmR", V(0.8, 4.2, 0), "Body")
	b:add("Pot", V(2.0, 1.4, 2.0), V(0, 1.75, 0), pot, { bone = "Body" })
	b:add("PotRim", V(2.3, 0.35, 2.3), V(0, 2.5, 0), rgb(225, 125, 80), { bone = "Body" })
	b:add("Soil", V(1.9, 0.1, 1.9), V(0, 2.65, 0), rgb(90, 60, 40), { bone = "Body" })
	b:add("Head", V(1.6, 3.4, 1.6), V(0, 4.35, 0), green, { bone = "Body" })
	for i, x in { -0.45, 0, 0.45 } do
		b:add("Stripe" .. i, V(0.1, 3.2, 0.05), V(x, 4.35, -0.81), darkGreen, { bone = "Body" })
	end
	b:eyes(0.36, 5.1, -0.84, 0.38, "Body")
	b:add("Mouth", V(0.36, 0.3, 0.06), V(0, 4.45, -0.84), rgb(90, 20, 30), { bone = "Body" })
	b:add("BlushL", V(0.24, 0.1, 0.03), V(-0.55, 4.75, -0.82), rgb(255, 130, 170), { bone = "Body" })
	b:add("BlushR", V(0.24, 0.1, 0.03), V(0.55, 4.75, -0.82), rgb(255, 130, 170), { bone = "Body" })
	for i, off in { V(-0.3, 0, 0), V(0.3, 0, 0), V(0, 0, -0.3), V(0, 0, 0.3) } do
		b:add("Petal" .. i, V(0.4, 0.18, 0.4), V(0, 6.12, 0) + off, rgb(255, 90, 180), { bone = "Body" })
	end
	b:add("FlowerCore", V(0.28, 0.24, 0.28), V(0, 6.2, 0), rgb(255, 220, 60), { bone = "Body" })
	for i, p in { V(-0.81, 3.4, -0.3), V(0.81, 3.8, 0.2), V(-0.81, 5.2, 0.3), V(0.81, 5.6, -0.2), V(0.5, 3.2, -0.82), V(-0.5, 5.9, -0.82) } do
		b:add("Spike" .. i, V(0.3, 0.07, 0.07), p, WHITE, { bone = "Body" })
	end
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		b:add("Arm" .. n, V(1.0, 0.6, 0.6), V(1.25 * side, 4.2, 0), green, { bone = "Arm" .. n })
		b:add("ArmUp" .. n, V(0.6, 1.3, 0.6), V(1.75 * side, 4.75, 0), green, { bone = "Arm" .. n })
	end
	b.model:SetAttribute("Rig", "Biped")
	return b
end

builders.Ninjaccino = function(scale)
	local b = Rig.new("Ninjaccino", scale)
	local cup = rgb(245, 245, 240)
	local coffee = rgb(90, 55, 35)
	local band = rgb(220, 30, 40)
	b:setRoot(V(1.8, 2, 1.8), 1.3)
	toonLegs(b, 0.45, 1.3, BLACK, BLACK, band)
	b:bone("Body", V(0, 1.3, 0))
	b:bone("ArmL", V(-0.95, 3.0, 0), "Body")
	b:bone("ArmR", V(0.95, 3.0, 0), "Body")
	b:add("Head", V(2.6, 1.9, 1.9), V(0, 2.7, 0), cup, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("Sleeve", V(0.9, 2.0, 2.0), V(0, 2.4, 0), rgb(160, 110, 70), { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("Coffee", V(0.1, 1.7, 1.7), V(0, 4.02, 0), coffee, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("Foam", V(0.12, 0.7, 0.7), V(0, 4.04, 0), rgb(240, 220, 190), { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("Band", V(0.35, 2.0, 2.0), V(0, 3.45, 0), band, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("Tail1", V(0.15, 0.3, 1.1), V(0.3, 3.4, 1.4), band, { bone = "Body", rot = CFrame.Angles(math.rad(-15), math.rad(15), 0) })
	b:add("Tail2", V(0.15, 0.3, 1.0), V(-0.2, 3.3, 1.35), band, { bone = "Body", rot = CFrame.Angles(math.rad(-30), math.rad(-10), 0) })
	b:add("EyeL", V(0.42, 0.14, 0.08), V(-0.4, 3.45, -1.02), WHITE, { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(-10)) })
	b:add("EyeR", V(0.42, 0.14, 0.08), V(0.4, 3.45, -1.02), WHITE, { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(10)) })
	b:add("PupilL", V(0.14, 0.12, 0.04), V(-0.32, 3.44, -1.07), BLACK, { bone = "Body" })
	b:add("PupilR", V(0.14, 0.12, 0.04), V(0.32, 3.44, -1.07), BLACK, { bone = "Body" })
	b:add("ArmL", V(0.25, 1.0, 0.25), V(-1.05, 2.5, 0), BLACK, { bone = "ArmL" })
	b:add("ArmR", V(0.25, 1.0, 0.25), V(1.05, 2.5, 0), BLACK, { bone = "ArmR" })
	b:add("Spoon", V(0.12, 0.12, 2.2), V(1.05, 2.1, -1.0), rgb(210, 215, 225), { bone = "ArmR", material = METAL })
	b:add("SpoonBowl", V(0.35, 0.1, 0.5), V(1.05, 2.1, -2.2), rgb(210, 215, 225), { bone = "ArmR", material = METAL })
	b.model:SetAttribute("Rig", "Runner")
	return b
end

builders.Duckini = function(scale)
	local b = Rig.new("Duckini", scale * 1.05)
	local yellow = rgb(255, 220, 50)
	local orange = rgb(255, 140, 30)
	b:setRoot(V(2, 2, 2), 0.9)
	b:bone("LegL", V(-0.5, 0.9, 0.2))
	b:bone("LegR", V(0.5, 0.9, 0.2))
	b:add("LegL", V(0.2, 0.8, 0.2), V(-0.5, 0.5, 0.2), orange, { bone = "LegL" })
	b:add("LegR", V(0.2, 0.8, 0.2), V(0.5, 0.5, 0.2), orange, { bone = "LegR" })
	b:add("FootL", V(0.7, 0.15, 0.9), V(-0.5, 0.08, -0.1), orange, { bone = "LegL" })
	b:add("FootR", V(0.7, 0.15, 0.9), V(0.5, 0.08, -0.1), orange, { bone = "LegR" })
	b:bone("Body", V(0, 0.9, 0))
	b:bone("Head", V(0, 2.9, -0.8), "Body")
	b:bone("Jaw", V(0, 3.35, -1.65), "Head")
	b:bone("ArmL", V(-1.2, 2.5, 0), "Body")
	b:bone("ArmR", V(1.2, 2.5, 0), "Body")
	b:add("Body", V(2.4, 1.9, 2.8), V(0, 2.0, 0.2), yellow, { bone = "Body" })
	b:add("TailFeather", V(0.8, 0.6, 0.6), V(0, 2.8, 1.65), yellow, { bone = "Body", rot = CFrame.Angles(math.rad(35), 0, 0) })
	b:add("Head", V(1.6, 1.5, 1.5), V(0, 3.6, -0.9), yellow, { bone = "Head" })
	b:add("Beak", V(1.1, 0.3, 0.7), V(0, 3.5, -1.95), orange, { bone = "Head" })
	b:add("LowerBeak", V(1.0, 0.2, 0.6), V(0, 3.26, -1.9), orange, { bone = "Jaw" })
	b:add("Shades", V(1.55, 0.36, 0.08), V(0, 3.88, -1.67), BLACK, { bone = "Head", material = Enum.Material.Glass })
	b:add("ShadesShine", V(0.4, 0.07, 0.02), V(-0.35, 3.97, -1.72), rgb(255, 60, 200), { bone = "Head", material = NEON })
	b:add("String", V(0.06, 0.4, 0.06), V(0, 4.55, -0.9), BLACK, { bone = "Head" })
	local ball = b:add("DiscoBall", V(1.1, 1.1, 1.1), V(0, 5.2, -0.9), rgb(220, 225, 235), { bone = "Head", shape = BALL, material = Enum.Material.Foil })
	local sparkles = Instance.new("Sparkles")
	sparkles.SparkleColor = rgb(255, 120, 255)
	sparkles.Parent = ball
	local light = Instance.new("PointLight")
	light.Name = "Disco"
	light.Color = rgb(255, 80, 220)
	light.Range = 16
	light.Brightness = 2
	light.Parent = ball
	b:add("WingL", V(0.3, 1.1, 1.4), V(-1.3, 2.2, 0.1), yellow, { bone = "ArmL" })
	b:add("WingR", V(0.3, 1.1, 1.4), V(1.3, 2.2, 0.1), yellow, { bone = "ArmR" })
	b.model:SetAttribute("Rig", "Waddle")
	return b
end

builders.Meatballo = function(scale)
	local b = Rig.new("Meatballo", scale * 2.2)
	local meat = rgb(125, 62, 38)
	local noodle = rgb(250, 215, 120)
	b:setRoot(V(4, 4, 4), 2.6)
	for _, info in { { "FL", -0.9, -0.5 }, { "FR", 0.9, -0.5 }, { "BL", -0.9, 0.7 }, { "BR", 0.9, 0.7 } } do
		b:bone("Leg" .. info[1], V(info[2], 2.7, info[3]))
		b:add("Noodle" .. info[1], V(0.3, 2.8, 0.3), V(info[2], 1.3, info[3]), noodle, { bone = "Leg" .. info[1] })
	end
	b:bone("Body", V(0, 2.7, 0))
	b:bone("ArmR", V(2.4, 4.4, -0.6), "Body")
	b:add("Head", V(5.2, 5.2, 5.2), V(0, 5.1, 0), meat, { bone = "Body", shape = BALL, material = Enum.Material.Slate })
	b:add("Sauce", V(0.7, 3.8, 3.8), V(0, 7.35, 0), rgb(210, 30, 30), { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("HatBand", V(2.2, 2.2, 2.2), V(0, 8.6, 0), WHITE, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
	b:add("HatPuff", V(3, 3, 3), V(0, 10.1, 0), WHITE, { bone = "Body", shape = BALL })
	b:add("EyeL", V(1, 1, 1), V(-0.85, 5.9, -2.2), WHITE, { bone = "Body", shape = BALL })
	b:add("EyeR", V(1, 1, 1), V(0.85, 5.9, -2.2), WHITE, { bone = "Body", shape = BALL })
	b:add("PupilL", V(0.5, 0.5, 0.5), V(-0.85, 5.9, -2.65), rgb(20, 20, 20), { bone = "Body", shape = BALL })
	b:add("PupilR", V(0.5, 0.5, 0.5), V(0.85, 5.9, -2.65), rgb(20, 20, 20), { bone = "Body", shape = BALL })
	b:add("Mustache", V(2.4, 0.45, 0.35), V(0, 5.0, -2.55), rgb(25, 20, 20), { bone = "Body" })
	b:add("MustacheL", V(0.9, 0.4, 0.3), V(-1.5, 5.25, -2.4), rgb(25, 20, 20), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(35)) })
	b:add("MustacheR", V(0.9, 0.4, 0.3), V(1.5, 5.25, -2.4), rgb(25, 20, 20), { bone = "Body", rot = CFrame.Angles(0, 0, math.rad(-35)) })
	b:add("ForkShaft", V(0.25, 5, 0.25), V(3.1, 5.2, -0.6), rgb(200, 205, 215), { bone = "ArmR", material = METAL })
	for i, x in { -0.3, 0, 0.3 } do
		b:add("Tine" .. i, V(0.1, 1, 0.1), V(3.1 + x, 8.1, -0.6), rgb(200, 205, 215), { bone = "ArmR", material = METAL })
	end
	b:add("ForkBase", V(0.8, 0.2, 0.2), V(3.1, 7.6, -0.6), rgb(200, 205, 215), { bone = "ArmR", material = METAL })
	b:add("Hand", V(0.6, 0.6, 0.6), V(2.7, 4.4, -0.6), meat, { bone = "ArmR", shape = BALL })
	b.model:SetAttribute("Rig", "Quad")
	return b
end

builders.Aeroplano = function(scale)
	local b = Rig.new("Aeroplano", scale * 1.9)
	local green = rgb(70, 140, 70)
	local belly = rgb(225, 215, 150)
	local metal = rgb(170, 175, 190)
	local red = rgb(220, 40, 40)
	b:setRoot(V(3, 2, 6), 7)
	b:bone("Body", V(0, 8, 0))
	b:bone("Jaw", V(0, 7.75, -3.3), "Body")
	b:bone("Prop", V(0, 8, -6.1), "Body")
	b:bone("Tail", V(0, 8.1, 3.4), "Body")
	b:add("Head", V(2.2, 1.8, 7), V(0, 8, 0), green, { bone = "Body" })
	b:add("Belly", V(1.8, 0.2, 6.4), V(0, 7.05, 0), belly, { bone = "Body" })
	b:add("Snout", V(1.6, 0.8, 2.6), V(0, 8.2, -4.6), green, { bone = "Body" })
	b:add("NoseCone", V(0.5, 0.95, 0.95), V(0, 8.05, -5.9), red, { bone = "Body", shape = CYL, rot = ROT_Z_AXIS })
	b:add("Teeth", V(1.4, 0.15, 2.2), V(0, 7.74, -4.5), WHITE, { bone = "Body" })
	b:add("LowerJaw", V(1.5, 0.45, 2.4), V(0, 7.45, -4.5), belly, { bone = "Jaw" })
	b:add("EyeBumpL", V(0.55, 0.5, 0.55), V(-0.55, 9.05, -3.0), green, { bone = "Body" })
	b:add("EyeBumpR", V(0.55, 0.5, 0.55), V(0.55, 9.05, -3.0), green, { bone = "Body" })
	b:add("EyeL", V(0.36, 0.3, 0.08), V(-0.55, 9.1, -3.29), rgb(255, 230, 40), { bone = "Body", material = NEON })
	b:add("EyeR", V(0.36, 0.3, 0.08), V(0.55, 9.1, -3.29), rgb(255, 230, 40), { bone = "Body", material = NEON })
	b:add("SlitL", V(0.07, 0.28, 0.04), V(-0.55, 9.1, -3.34), BLACK, { bone = "Body" })
	b:add("SlitR", V(0.07, 0.28, 0.04), V(0.55, 9.1, -3.34), BLACK, { bone = "Body" })
	for i = 0, 3 do
		b:add("Ridge" .. i, V(0.4, 0.3, 0.6), V(0, 9.0, -0.5 + i * 1.2), rgb(45, 100, 50), { bone = "Body" })
	end
	b:add("Cockpit", V(1.2, 0.7, 1.4), V(0, 9.15, -1.4), rgb(120, 220, 255), { bone = "Body", material = Enum.Material.Glass, transparency = 0.3 })
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		b:add("Wing" .. n, V(7, 0.3, 2.4), V(4.6 * side, 8.0, -0.5), metal, { bone = "Body", material = METAL })
		b:add("WingStripe" .. n, V(7, 0.32, 0.4), V(4.6 * side, 8.0, -1.4), red, { bone = "Body" })
		b:add("Roundel" .. n, V(0.05, 1.4, 1.4), V(6.0 * side, 8.17, -0.4), red, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
		b:add("RoundelIn" .. n, V(0.06, 0.6, 0.6), V(6.0 * side, 8.18, -0.4), WHITE, { bone = "Body", shape = CYL, rot = ROT_Y_AXIS })
		for j, x in { 2.6, 4.8 } do
			b:add("Bomb" .. n .. j, V(0.9, 0.9, 0.9), V(x * side, 7.3, -0.3), BLACK, { bone = "Body", shape = BALL })
		end
	end
	b:add("TailBody", V(1.2, 1.2, 3.5), V(0, 8.1, 5.0), green, { bone = "Tail" })
	b:add("Fin", V(0.2, 2.0, 1.5), V(0, 9.3, 6.2), metal, { bone = "Tail", material = METAL })
	b:add("Stabilizer", V(3.4, 0.2, 1.2), V(0, 8.2, 6.3), metal, { bone = "Tail", material = METAL })
	b:add("Hub", V(0.5, 0.5, 0.5), V(0, 8.05, -6.2), BLACK, { bone = "Prop", shape = BALL })
	b:add("BladeA", V(0.32, 3.6, 0.14), V(0, 8.05, -6.25), rgb(60, 60, 70), { bone = "Prop" })
	b:add("BladeB", V(3.6, 0.32, 0.14), V(0, 8.05, -6.25), rgb(60, 60, 70), { bone = "Prop" })
	b.model:SetAttribute("Rig", "Plane")
	return b
end

----------------------------------------------------------------------
-- Public: enemy
----------------------------------------------------------------------
function Models.enemy(builderName, scale)
	local build = builders[builderName] or builders.Zombie
	local b = build(scale or 1)
	local hum = b:humanoid()
	for _, d in b.model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = "Enemies"
		end
	end
	return b.model, hum, b.root
end

function Models.hasBuilder(name)
	return builders[name] ~= nil
end

----------------------------------------------------------------------
-- Public: THE BADDIE (see Shared.BaddieModel)
----------------------------------------------------------------------
function Models.baddie(scale, outfitId)
	return BaddieModel.build(scale, outfitId)
end

----------------------------------------------------------------------
-- Public: weapon tools (built by Shared.WeaponModels so the shop can preview them too)
----------------------------------------------------------------------
function Models.weaponTool(weaponId, opts)
	return WeaponModels.tool(weaponId, opts)
end

return Models
