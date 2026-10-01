-- WeaponModels: every weapon is built from Parts here (no uploaded meshes needed).
-- Shared so the server can hand out Tools and the client can build shop previews.
--
-- Conventions: the Handle is the grip at the origin, guns point down -Z with the body above
-- the grip, melee weapons point up +Y. Pieces the client animates are joined to the Handle with
-- a Motor6D called "Anim" (Drum, Barrels, Disco, Pump, Orb); everything else is welded.
-- Melee weapons carry a disabled Trail called "SwingTrail" that the client switches on mid-swing.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)

local WeaponModels = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local NEON = Enum.Material.Neon
local METAL = Enum.Material.Metal
local CYL = Enum.PartType.Cylinder
local BALL = Enum.PartType.Ball
local ROT_Z_AXIS = CFrame.Angles(0, math.rad(90), 0) -- cylinder axis along Z
local ROT_Y_AXIS = CFrame.Angles(0, 0, math.rad(90)) -- cylinder axis along Y
local DARK = rgb(35, 30, 45)
local GOLD = rgb(255, 200, 60)
local WHITE = rgb(255, 255, 255)

local function newPart(name, size, cf, color, opts)
	opts = opts or {}
	local p = Instance.new("Part")
	p.Name = name
	if opts.shape then
		p.Shape = opts.shape
	end
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = opts.material or Enum.Material.SmoothPlastic
	p.Transparency = opts.transparency or 0
	p.Reflectance = opts.reflectance or 0
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.Massless = true
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

-- welded to `attach` (the Handle or an animated piece)
local function piece(tool, attach, name, size, cf, color, opts)
	local p = newPart(name, size, cf, color, opts)
	local w = Instance.new("WeldConstraint")
	w.Part0 = attach
	w.Part1 = p
	w.Parent = p
	p.Parent = tool
	return p
end

-- joined to the Handle with a Motor6D the client drives (spin, slide, bob)
local function animPiece(tool, handle, name, size, cf, color, opts)
	local p = newPart(name, size, cf, color, opts)
	local m = Instance.new("Motor6D")
	m.Name = "Anim"
	m.Part0 = handle
	m.Part1 = p
	m.C0 = cf
	m.C1 = CFrame.identity
	m.Parent = p
	p.Parent = tool
	return p
end

local function muzzle(part, worldPos)
	local a = Instance.new("Attachment")
	a.Name = "Muzzle"
	a.Parent = part
	a.WorldPosition = worldPos
	return a
end

local function light(part, color, range, brightness)
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = range or 6
	l.Brightness = brightness or 2
	l.Parent = part
	return l
end

local function swingTrail(part, fromLocal, toLocal, colorA, colorB)
	local a0 = Instance.new("Attachment")
	a0.Name = "TrailA"
	a0.Position = fromLocal
	a0.Parent = part
	local a1 = Instance.new("Attachment")
	a1.Name = "TrailB"
	a1.Position = toLocal
	a1.Parent = part
	local t = Instance.new("Trail")
	t.Name = "SwingTrail"
	t.Attachment0 = a0
	t.Attachment1 = a1
	t.Color = ColorSequence.new(colorA, colorB or colorA)
	t.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	t.Lifetime = 0.2
	t.LightEmission = 1
	t.FaceCamera = true
	t.MinLength = 0.05
	t.Enabled = false
	t.Parent = part
	return t
end

-- the standard gun frame: metal receiver + upper housing, top rail with notches, magazine,
-- trigger group, shrouded barrel with neon tip and energy stripe. Returns body + barrel parts.
local function gunBody(tool, handle, def, opts)
	local length = opts.length or 1.6
	local bodyColor = opts.bodyColor or def.Color
	local upperColor = opts.bodyColor and DARK or DARK
	local body = piece(tool, handle, "Body", V(0.46, 0.5, length * 0.62), CFrame.new(0, 0.58, -length * 0.18), bodyColor)
	piece(tool, handle, "Upper", V(0.42, 0.22, length * 0.55), CFrame.new(0, 0.86, -length * 0.2), upperColor, { material = METAL })
	piece(tool, handle, "Rail", V(0.14, 0.05, length * 0.5), CFrame.new(0, 1.0, -length * 0.2), DARK, { material = METAL })
	for i = 0, 3 do
		piece(tool, handle, "RailNotch" .. i, V(0.18, 0.04, 0.06), CFrame.new(0, 1.02, -length * 0.38 + i * 0.16), DARK, { material = METAL })
	end
	piece(tool, handle, "Mag", V(0.3, 0.6, 0.26), CFrame.new(0, 0.05, -0.25) * CFrame.Angles(math.rad(12), 0, 0), DARK, { material = METAL })
	piece(tool, handle, "MagBase", V(0.34, 0.1, 0.3), CFrame.new(0, -0.26, -0.32) * CFrame.Angles(math.rad(12), 0, 0), bodyColor)
	piece(tool, handle, "TriggerGuard", V(0.12, 0.05, 0.3), CFrame.new(0, 0.32, 0.02), DARK, { material = METAL })
	piece(tool, handle, "Trigger", V(0.08, 0.16, 0.06), CFrame.new(0, 0.4, 0.05), DARK, { material = METAL })
	local barrelLen = opts.barrel or 0.9
	local width = opts.barrelWidth or 0.3
	local barrelZ = -length + 0.35 - barrelLen / 2
	local barrel = piece(tool, handle, "Barrel", V(barrelLen, width, width), CFrame.new(0, 0.62, barrelZ) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	local tipZ = barrelZ - barrelLen / 2
	piece(tool, handle, "Shroud", V(barrelLen * 0.45, width + 0.08, width + 0.08), CFrame.new(0, 0.62, barrelZ + barrelLen * 0.2) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "Tip", V(0.14, width + 0.02, width + 0.02), CFrame.new(0, 0.62, tipZ) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	muzzle(barrel, V(0, 0.62, tipZ - 0.1))
	piece(tool, handle, "Stripe", V(0.48, 0.08, length * 0.45), CFrame.new(0, 0.8, -length * 0.15), WHITE, { material = NEON })
	return body, barrel
end

----------------------------------------------------------------------
-- builders
----------------------------------------------------------------------
local builders = {}

builders.Blaster = function(tool, handle, def)
	gunBody(tool, handle, def, { length = 1.6, barrel = 0.9 })
	piece(tool, handle, "SightFront", V(0.1, 0.14, 0.1), CFrame.new(0, 1.12, -0.85), def.Color, { material = NEON })
	piece(tool, handle, "SightRear", V(0.2, 0.1, 0.08), CFrame.new(0, 1.1, 0.2), DARK, { material = METAL })
	piece(tool, handle, "EjectionPort", V(0.05, 0.12, 0.3), CFrame.new(0.24, 0.7, 0.02), DARK, { material = METAL })
end

builders.VipBlaster = function(tool, handle, def)
	gunBody(tool, handle, def, { length = 1.8, barrel = 1.0, bodyColor = GOLD })
	for i = -1, 1 do
		piece(tool, handle, "Crown" .. i + 2, V(0.1, 0.34 - math.abs(i) * 0.09, 0.1), CFrame.new(i * 0.14, 1.22, 0.12), rgb(255, 240, 150), { material = NEON })
	end
	piece(tool, handle, "Engraving", V(0.5, 0.05, 0.8), CFrame.new(0, 0.88, -0.4), rgb(255, 245, 190), { material = NEON })
	piece(tool, handle, "Inlay", V(0.34, 0.06, 0.3), CFrame.new(0, 0.36, 0.22), rgb(255, 245, 190), { material = NEON })
end

builders.RapidBlaster = function(tool, handle, def)
	gunBody(tool, handle, def, { length = 2.0, barrel = 1.0 })
	local drum = animPiece(tool, handle, "Drum", V(0.5, 0.9, 0.9), CFrame.new(0, 0.2, -0.9), DARK, { shape = CYL, material = METAL })
	for i = 0, 2 do
		local a = i / 3 * math.pi * 2
		piece(tool, drum, "DrumDot" .. i, V(0.52, 0.16, 0.16), CFrame.new(0, 0.2 + math.cos(a) * 0.3, -0.9 + math.sin(a) * 0.3), def.Color, { material = NEON })
	end
	piece(tool, handle, "ForeGrip", V(0.24, 0.45, 0.26), CFrame.new(0, 0.28, -1.35) * CFrame.Angles(math.rad(-10), 0, 0), DARK, { material = METAL })
	piece(tool, handle, "VentL", V(0.06, 0.16, 0.5), CFrame.new(-0.26, 0.68, -0.6), DARK, { material = METAL })
	piece(tool, handle, "VentR", V(0.06, 0.16, 0.5), CFrame.new(0.26, 0.68, -0.6), DARK, { material = METAL })
end

builders.FreezeRay = function(tool, handle, def)
	gunBody(tool, handle, def, { length = 1.8, barrel = 0.8, bodyColor = rgb(230, 245, 255) })
	piece(tool, handle, "Tank", V(1.1, 0.5, 0.5), CFrame.new(0, 1.14, -0.45) * ROT_Z_AXIS, def.Color, { shape = CYL, material = Enum.Material.Glass, transparency = 0.3 })
	piece(tool, handle, "TankCapF", V(0.1, 0.56, 0.56), CFrame.new(0, 1.14, -1.0) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "TankCapB", V(0.1, 0.56, 0.56), CFrame.new(0, 1.14, 0.1) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "Core", V(0.26, 0.26, 0.26), CFrame.new(0, 1.14, -0.45), rgb(200, 250, 255), { shape = BALL, material = NEON })
	for i, z in { -1.45, -1.25 } do
		piece(tool, handle, "IceRing" .. i, V(0.08, 0.48, 0.48), CFrame.new(0, 0.62, z) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	end
	piece(tool, handle, "FrostVent", V(0.34, 0.06, 0.5), CFrame.new(0, 0.42, -0.7), rgb(170, 220, 255), { material = NEON })
end

builders.GlitterShotgun = function(tool, handle, def)
	local pink = def.Color
	piece(tool, handle, "Body", V(0.5, 0.46, 1.3), CFrame.new(0, 0.62, -0.3), pink)
	piece(tool, handle, "Receiver", V(0.54, 0.3, 0.6), CFrame.new(0, 0.86, 0.1), rgb(90, 75, 100), { material = METAL })
	piece(tool, handle, "Stock", V(0.4, 0.5, 0.9), CFrame.new(0, 0.5, 0.75) * CFrame.Angles(-0.18, 0, 0), rgb(200, 70, 150))
	piece(tool, handle, "StockPad", V(0.44, 0.6, 0.12), CFrame.new(0, 0.4, 1.18) * CFrame.Angles(-0.18, 0, 0), rgb(120, 40, 90))
	local barrelL
	for i, side in { -1, 1 } do
		local b = piece(tool, handle, "Barrel" .. i, V(1.7, 0.24, 0.24), CFrame.new(side * 0.14, 0.74, -1.7) * ROT_Z_AXIS, rgb(60, 50, 70), { shape = CYL, material = METAL })
		piece(tool, handle, "Ring" .. i, V(0.1, 0.28, 0.28), CFrame.new(side * 0.14, 0.74, -2.5) * ROT_Z_AXIS, rgb(255, 230, 250), { shape = CYL, material = NEON })
		piece(tool, handle, "Bead" .. i, V(0.06, 0.1, 0.1), CFrame.new(side * 0.14, 0.88, -2.42), rgb(255, 230, 250), { material = NEON })
		barrelL = barrelL or b
	end
	muzzle(barrelL, V(0, 0.74, -2.62))
	local pump = animPiece(tool, handle, "Pump", V(0.4, 0.24, 0.8), CFrame.new(0, 0.46, -1.45), rgb(70, 55, 80))
	piece(tool, pump, "PumpGlow", V(0.42, 0.06, 0.6), CFrame.new(0, 0.5, -1.45), pink, { material = NEON })
	piece(tool, handle, "Gem", V(0.2, 0.2, 0.2), CFrame.new(0, 0.95, -0.4) * CFrame.Angles(0, math.rad(45), math.rad(45)), rgb(255, 250, 255), { material = NEON })
end

builders.BoomCannon = function(tool, handle, def)
	local tube = piece(tool, handle, "Tube", V(2.6, 0.9, 0.9), CFrame.new(0, 0.75, -0.8) * ROT_Z_AXIS, def.Color, { shape = CYL })
	piece(tool, handle, "Rim", V(0.2, 1.02, 1.02), CFrame.new(0, 0.75, -2.1) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "MuzzleBand", V(0.14, 0.96, 0.96), CFrame.new(0, 0.75, -1.95) * ROT_Z_AXIS, WHITE, { shape = CYL, material = NEON })
	piece(tool, handle, "Band", V(0.18, 0.97, 0.97), CFrame.new(0, 0.75, -0.6) * ROT_Z_AXIS, WHITE, { shape = CYL, material = NEON })
	piece(tool, handle, "Breech", V(0.35, 1.05, 1.05), CFrame.new(0, 0.75, 0.55) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	for i = 0, 3 do
		local a = i * math.pi / 2 + math.pi / 4
		piece(tool, handle, "Fin" .. i, V(0.1, 0.42, 0.6), CFrame.new(math.cos(a) * 0.52, 0.75 + math.sin(a) * 0.52, 0.35) * CFrame.Angles(0, 0, a), DARK)
	end
	piece(tool, handle, "GripBack", V(0.3, 0.5, 0.3), CFrame.new(0, 0.35, 0.85) * CFrame.Angles(math.rad(15), 0, 0), DARK)
	piece(tool, handle, "Fuse", V(0.06, 0.35, 0.06), CFrame.new(0, 1.38, 0.72) * CFrame.Angles(math.rad(-20), 0, 0), rgb(255, 120, 60), { material = NEON })
	muzzle(tube, V(0, 0.75, -2.3))
end

builders.PurseBoomerang = function(tool, handle, def)
	-- held by the strap; the bag hangs under the hand
	handle.Size = V(0.7, 0.18, 0.18)
	handle.Color = GOLD
	handle.Material = METAL
	local bag = piece(tool, handle, "Bag", V(1.5, 1.05, 0.55), CFrame.new(0, -1.05, 0), def.Color)
	piece(tool, bag, "Seam", V(1.52, 0.06, 0.57), CFrame.new(0, -0.55, 0), rgb(220, 50, 140))
	piece(tool, handle, "Flap", V(1.52, 0.42, 0.57), CFrame.new(0, -0.72, 0), rgb(220, 50, 140))
	piece(tool, handle, "Clasp", V(0.3, 0.22, 0.08), CFrame.new(0, -0.86, -0.3), GOLD, { material = NEON })
	piece(tool, handle, "Logo", V(0.5, 0.06, 0.04), CFrame.new(0, -1.25, -0.29), rgb(255, 240, 250), { material = NEON })
	piece(tool, handle, "LogoFrame", V(0.56, 0.02, 0.1), CFrame.new(0, -1.25, -0.3), GOLD, { material = NEON })
	piece(tool, handle, "Zipper", V(1.3, 0.05, 0.06), CFrame.new(0, -0.75, 0.29), rgb(255, 240, 250), { material = NEON })
	piece(tool, handle, "ZipperPull", V(0.06, 0.16, 0.06), CFrame.new(0.42, -0.83, 0.3), GOLD, { material = METAL })
	for i, side in { -1, 1 } do
		piece(tool, handle, "Strap" .. i, V(0.12, 0.62, 0.12), CFrame.new(side * 0.5, -0.32, 0) * CFrame.Angles(0, 0, side * math.rad(35)), GOLD, { material = METAL })
		piece(tool, handle, "Buckle" .. i, V(0.16, 0.1, 0.16), CFrame.new(side * 0.32, -0.56, 0) * CFrame.Angles(0, 0, side * math.rad(35)), rgb(230, 180, 90), { material = METAL })
	end
	muzzle(bag, V(0, -1.05, 0))
end

builders.HairsprayFlamer = function(tool, handle, def)
	local pink = rgb(255, 110, 190)
	piece(tool, handle, "Can", V(2.0, 0.8, 0.8), CFrame.new(0, 0.75, -0.6) * ROT_Z_AXIS, pink, { shape = CYL })
	piece(tool, handle, "Label", V(0.7, 0.82, 0.82), CFrame.new(0, 0.75, -0.4) * ROT_Z_AXIS, WHITE, { shape = CYL })
	piece(tool, handle, "LabelStripe", V(0.72, 0.14, 0.86), CFrame.new(0, 0.75, -0.4) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	piece(tool, handle, "Cap", V(0.38, 0.6, 0.6), CFrame.new(0, 0.75, -1.78) * ROT_Z_AXIS, WHITE, { shape = CYL })
	local nozzle = piece(tool, handle, "Nozzle", V(0.2, 0.2, 0.3), CFrame.new(0, 0.95, -1.98), DARK)
	piece(tool, handle, "NozzleSide", V(0.14, 0.14, 0.3), CFrame.new(0, 0.62, -1.95), DARK)
	local pilot = piece(tool, handle, "Pilot", V(0.22, 0.22, 0.22), CFrame.new(0, 0.5, -2.05), def.Color, { shape = BALL, material = NEON })
	piece(tool, handle, "Lighter", V(0.18, 0.4, 0.18), CFrame.new(0, 0.35, -1.85), rgb(60, 60, 70), { material = METAL })
	piece(tool, handle, "LighterWheel", V(0.2, 0.08, 0.08), CFrame.new(0, 0.56, -1.85), rgb(180, 180, 190), { material = METAL })
	light(pilot, def.Color, 5, 1.5)
	local fire = Instance.new("Fire")
	fire.Size = 1
	fire.Heat = 3
	fire.Color = def.Color
	fire.SecondaryColor = rgb(255, 80, 180)
	fire.Parent = pilot
	muzzle(nozzle, V(0, 0.95, -2.2))
end

builders.ZapWand = function(tool, handle, def)
	handle.Size = V(0.26, 0.7, 0.3)
	handle.Color = rgb(90, 40, 140)
	local purple = rgb(120, 60, 200)
	piece(tool, handle, "Shaft", V(0.18, 0.18, 2.1), CFrame.new(0, 0.3, -0.85), purple)
	piece(tool, handle, "Core", V(0.08, 0.08, 1.9), CFrame.new(0, 0.3, -0.8), def.Color, { material = NEON })
	for i, z in { -0.3, -1.4 } do
		piece(tool, handle, "Band" .. i, V(0.24, 0.24, 0.12), CFrame.new(0, 0.3, z), GOLD, { material = METAL })
	end
	piece(tool, handle, "Pommel", V(0.3, 0.3, 0.3), CFrame.new(0, 0.3, 0.35), GOLD, { shape = BALL, material = METAL })
	local orb = animPiece(tool, handle, "Orb", V(0.62, 0.62, 0.62), CFrame.new(0, 0.3, -2.1), def.Color, { shape = BALL, material = NEON })
	for i = 0, 3 do
		local a = i * math.pi / 2
		piece(tool, orb, "Spike" .. i, V(0.1, 0.45, 0.1), CFrame.new(math.cos(a) * 0.38, 0.3 + math.sin(a) * 0.38, -2.1) * CFrame.Angles(0, 0, a - math.pi / 2), GOLD, { material = NEON })
	end
	for i = 0, 2 do
		local a = i * math.pi * 2 / 3 + math.pi / 6
		piece(tool, orb, "MiniSpike" .. i, V(0.07, 0.26, 0.07), CFrame.new(math.cos(a) * 0.3, 0.3 + math.sin(a) * 0.3, -2.1) * CFrame.Angles(0, 0, a - math.pi / 2), WHITE, { material = NEON })
	end
	light(orb, def.Color, 7, 2)
	muzzle(orb, V(0, 0.3, -2.1))
end

builders.Railgun = function(tool, handle, def)
	gunBody(tool, handle, def, { length = 1.8, barrel = 2.2, barrelWidth = 0.26, bodyColor = rgb(40, 35, 60) })
	for i = 1, 3 do
		piece(tool, handle, "Coil" .. i, V(0.12, 0.42, 0.42), CFrame.new(0, 0.62, -1.7 - i * 0.45) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	end
	piece(tool, handle, "Battery", V(0.4, 0.4, 0.6), CFrame.new(0, 1.05, 0.1), def.Color, { material = NEON, transparency = 0.2 })
	piece(tool, handle, "RailTop", V(0.06, 0.08, 2.2), CFrame.new(-0.16, 0.62, -1.9), rgb(200, 200, 210), { material = METAL })
	piece(tool, handle, "RailBottom", V(0.06, 0.08, 2.2), CFrame.new(0.16, 0.62, -1.9), rgb(200, 200, 210), { material = METAL })
	piece(tool, handle, "Vent", V(0.3, 0.2, 0.4), CFrame.new(0, 0.86, -0.2), DARK, { material = METAL })
end

builders.NeonKatana = function(tool, handle, def)
	handle.Size = V(0.26, 1.1, 0.26)
	handle.Color = rgb(30, 25, 40)
	piece(tool, handle, "Wrap", V(0.28, 0.9, 0.28), CFrame.new(0, 0, 0), rgb(255, 60, 180), { transparency = 0.5 })
	for i = 0, 4 do
		piece(tool, handle, "WrapBand" .. i, V(0.3, 0.04, 0.3), CFrame.new(0, -0.4 + i * 0.2, 0), rgb(40, 30, 50))
	end
	piece(tool, handle, "Pommel", V(0.34, 0.34, 0.34), CFrame.new(0, -0.62, 0), GOLD, { shape = BALL, material = METAL })
	piece(tool, handle, "Guard", V(0.8, 0.12, 0.42), CFrame.new(0, 0.6, 0), GOLD, { material = METAL })
	piece(tool, handle, "GuardGem", V(0.14, 0.14, 0.14), CFrame.new(0, 0.6, -0.24), def.Color, { shape = BALL, material = NEON })
	local blade = piece(tool, handle, "Blade", V(0.09, 3.4, 0.32), CFrame.new(0, 2.38, 0), def.Color, { material = NEON })
	piece(tool, handle, "Spine", V(0.06, 3.3, 0.1), CFrame.new(0, 2.33, 0.15), rgb(180, 240, 255), { material = NEON })
	piece(tool, handle, "Edge", V(0.1, 3.3, 0.07), CFrame.new(0, 2.33, -0.18), WHITE, { material = NEON })
	piece(tool, handle, "BladeTip", V(0.09, 0.4, 0.4), CFrame.new(0, 4.05, 0.02) * CFrame.Angles(math.rad(45), 0, 0), def.Color, { material = NEON })
	light(blade, def.Color, 6, 1.5)
	swingTrail(blade, V(0, -1.4, 0), V(0, 1.8, 0), def.Color, rgb(255, 80, 200))
end

builders.DiscoMinigun = function(tool, handle, def)
	local purple = rgb(70, 40, 110)
	piece(tool, handle, "Body", V(0.85, 0.75, 1.3), CFrame.new(0, 0.72, -0.3), purple)
	piece(tool, handle, "SideGlowL", V(0.05, 0.2, 1.1), CFrame.new(-0.44, 0.72, -0.3), def.Color, { material = NEON })
	piece(tool, handle, "SideGlowR", V(0.05, 0.2, 1.1), CFrame.new(0.44, 0.72, -0.3), def.Color, { material = NEON })
	piece(tool, handle, "CarryHandle", V(0.16, 0.16, 0.7), CFrame.new(0, 1.25, 0.05), DARK, { material = METAL })
	piece(tool, handle, "RearGrip", V(0.26, 0.5, 0.3), CFrame.new(0, 0.3, 0.35) * CFrame.Angles(math.rad(20), 0, 0), DARK, { material = METAL })
	local hub = animPiece(tool, handle, "Barrels", V(1.9, 0.42, 0.42), CFrame.new(0, 0.72, -1.9) * ROT_Z_AXIS, rgb(80, 80, 95), { shape = CYL, material = METAL })
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2
		piece(tool, hub, "Barrel" .. i, V(1.95, 0.15, 0.15), CFrame.new(math.cos(a) * 0.27, 0.72 + math.sin(a) * 0.27, -1.92) * ROT_Z_AXIS, rgb(50, 50, 60), { shape = CYL, material = METAL })
		piece(tool, hub, "MuzzleRing" .. i, V(0.08, 0.18, 0.18), CFrame.new(math.cos(a) * 0.27, 0.72 + math.sin(a) * 0.27, -2.85) * ROT_Z_AXIS, def.Color, { material = NEON })
	end
	piece(tool, hub, "Ring", V(0.12, 0.82, 0.82), CFrame.new(0, 0.72, -2.75) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	muzzle(hub, V(0, 0.72, -2.95))
	animPiece(tool, handle, "Disco", V(0.62, 0.62, 0.62), CFrame.new(0, 1.62, -0.45), rgb(220, 220, 235), { shape = BALL, material = Enum.Material.Foil, reflectance = 0.6 })
	piece(tool, handle, "MirrorStrut", V(0.1, 0.42, 0.1), CFrame.new(0, 1.38, -0.45), DARK, { material = METAL })
end

builders.BonkBat = function(tool, handle, def)
	handle.Size = V(0.3, 1.1, 0.3)
	handle.Color = DARK
	local bat = piece(tool, handle, "Bat", V(3, 0.6, 0.6), CFrame.new(0, 2.05, 0) * ROT_Y_AXIS, def.Color, { shape = CYL, material = Enum.Material.Wood })
	piece(tool, handle, "Tape", V(0.3, 0.64, 0.64), CFrame.new(0, 2.9, 0) * ROT_Y_AXIS, rgb(255, 60, 160), { shape = CYL })
	piece(tool, handle, "TapeEnd", V(0.16, 0.62, 0.62), CFrame.new(0, 3.25, 0) * ROT_Y_AXIS, rgb(255, 60, 160), { shape = CYL })
	piece(tool, handle, "Knob", V(0.2, 0.8, 0.8), CFrame.new(0, 0.55, 0) * ROT_Y_AXIS, DARK, { shape = CYL, material = Enum.Material.Wood })
	piece(tool, handle, "Sticker1", V(0.35, 0.05, 0.2), CFrame.new(0, 1.6, 0.31), WHITE, { material = NEON })
	piece(tool, handle, "Sticker2", V(0.2, 0.05, 0.35), CFrame.new(0.55, 1.75, 0.31), rgb(120, 255, 160), { material = NEON })
	-- bat's local X runs along its length (cylinder axis)
	swingTrail(bat, V(-0.9, 0, 0), V(1.5, 0, 0), WHITE, rgb(255, 140, 200))
end

builders.GoldenHammer = function(tool, handle, def)
	handle.Size = V(0.35, 1.2, 0.35)
	handle.Color = rgb(90, 50, 30)
	piece(tool, handle, "Shaft", V(0.3, 2.6, 0.3), CFrame.new(0, 1.8, 0), rgb(110, 65, 35))
	piece(tool, handle, "ShaftBand", V(0.34, 0.15, 0.34), CFrame.new(0, 1.1, 0), GOLD, { material = METAL })
	piece(tool, handle, "GripWrap", V(0.36, 0.9, 0.36), CFrame.new(0, 0.2, 0), rgb(255, 80, 200), { transparency = 0.4 })
	local head = piece(tool, handle, "HammerHead", V(1.4, 1.2, 2.3), CFrame.new(0, 3.4, 0), def.Color, { material = METAL })
	piece(tool, handle, "Band", V(1.45, 0.25, 2.35), CFrame.new(0, 3.4, 0), rgb(255, 80, 200), { material = NEON })
	piece(tool, handle, "FaceL", V(0.1, 1.1, 2.2), CFrame.new(-0.72, 3.4, 0), rgb(255, 230, 140), { material = METAL })
	piece(tool, handle, "FaceR", V(0.1, 1.1, 2.2), CFrame.new(0.72, 3.4, 0), rgb(255, 230, 140), { material = METAL })
	piece(tool, handle, "HeadGem", V(0.4, 0.4, 0.4), CFrame.new(0, 4.08, 0) * CFrame.Angles(0, math.rad(45), math.rad(45)), WHITE, { material = NEON })
	light(head, def.Color, 6, 1)
	swingTrail(head, V(0, 0, -1.1), V(0, 0, 1.1), def.Color, WHITE)
end

builders.NebulaScythe = function(tool, handle, def)
	handle.Size = V(0.28, 1.0, 0.28)
	handle.Color = rgb(25, 20, 40)
	piece(tool, handle, "Shaft", V(0.2, 2.2, 0.2), CFrame.new(0, 1.1, 0), rgb(60, 40, 110), { material = METAL })
	piece(tool, handle, "Pommel", V(0.4, 0.4, 0.4), CFrame.new(0, -0.62, 0), def.Color, { shape = BALL, material = NEON })
	piece(tool, handle, "Collar", V(0.3, 0.24, 0.3), CFrame.new(0, 1.95, 0), GOLD, { material = METAL })
	-- rune ring around the shaft; the client spins the "Disco" motor constantly
	local ring = animPiece(tool, handle, "Disco", V(0.14, 0.95, 0.95), CFrame.new(0, 1.5, 0) * ROT_Y_AXIS, GOLD, { shape = CYL, material = METAL })
	for i = 0, 5 do
		local a = i / 6 * math.pi * 2
		piece(tool, ring, "Rune" .. i, V(0.1, 0.22, 0.1), CFrame.new(math.cos(a) * 0.55, 1.5, math.sin(a) * 0.55) * CFrame.Angles(0, -a, 0), def.Color, { material = NEON })
	end
	-- crescent blade faked from three angled segments
	local segs = {
		{ 0.8, 2.5, 18, 1.7 },
		{ 1.85, 2.95, 42, 1.5 },
		{ 2.7, 3.7, 72, 1.3 },
	}
	local last
	for i, s in segs do
		local cf = CFrame.new(s[1], s[2], 0) * CFrame.Angles(0, 0, math.rad(s[3]))
		piece(tool, handle, "Blade" .. i, V(s[4], 0.3, 0.12), cf, def.Color, { material = NEON })
		last = piece(tool, handle, "Edge" .. i, V(s[4] * 0.96, 0.1, 0.14), cf * CFrame.new(0, 0.16, 0), WHITE, { material = NEON })
	end
	light(last, def.Color, 6, 1.5)
	swingTrail(last, V(-0.7, 0, 0), V(0.7, 0, 0), def.Color, rgb(255, 100, 220))
end

builders.MeteorBazooka = function(tool, handle, def)
	piece(tool, handle, "Body", V(0.6, 0.85, 2.6), CFrame.new(0, 0.75, -0.5), def.Color)
	piece(tool, handle, "UnderTube", V(2.4, 0.55, 0.55), CFrame.new(0, 0.32, -0.7) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "Mouth", V(0.3, 1.05, 1.05), CFrame.new(0, 0.75, -1.95) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "MouthGlow", V(0.12, 0.95, 0.95), CFrame.new(0, 0.75, -1.85) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	-- sliding reload clamp (client drives the "Pump" motor after each shot)
	local pump = animPiece(tool, handle, "Pump", V(0.75, 0.8, 0.35), CFrame.new(0, 0.75, -0.4), rgb(70, 60, 90), { material = METAL })
	piece(tool, pump, "PumpGlow", V(0.77, 0.12, 0.37), CFrame.new(0, 0.75, -0.4), def.Color, { material = NEON })
	-- loaded meteor sticking out the back
	piece(tool, handle, "Rocket", V(0.8, 0.5, 0.5), CFrame.new(0, 0.75, 0.95) * ROT_Z_AXIS, rgb(90, 85, 100), { shape = CYL })
	piece(tool, handle, "RocketTip", V(0.25, 0.34, 0.34), CFrame.new(0, 0.75, 1.45) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	for i = 0, 2 do
		local a = i * math.pi * 2 / 3
		piece(tool, handle, "Fin" .. i, V(0.1, 0.4, 0.5), CFrame.new(0, 0.75 + math.cos(a) * 0.45, 0.75 + math.sin(a) * 0.45) * CFrame.Angles(a, 0, 0), DARK)
	end
	piece(tool, handle, "Scope", V(0.18, 0.18, 0.55), CFrame.new(0.4, 1.25, -0.35), DARK, { material = METAL })
	piece(tool, handle, "ShoulderPad", V(0.4, 0.6, 0.5), CFrame.new(0, 1.05, 0.4), rgb(70, 55, 75))
	local body = tool:FindFirstChild("Body")
	muzzle(body, V(0, 0.75, -2.2))
end

builders.VoidVacuum = function(tool, handle, def)
	piece(tool, handle, "Body", V(0.55, 0.8, 1.5), CFrame.new(0, 0.6, -0.2), rgb(50, 40, 80))
	piece(tool, handle, "Tank", V(0.9, 0.62, 0.62), CFrame.new(0, 1.12, 0.1) * ROT_Z_AXIS, def.Color, { shape = CYL, material = Enum.Material.Glass, transparency = 0.35 })
	piece(tool, handle, "Core", V(0.28, 0.28, 0.28), CFrame.new(0, 1.12, 0.1), rgb(190, 120, 255), { shape = BALL, material = NEON })
	light(tool:FindFirstChild("Core"), rgb(170, 90, 255), 6, 1.5)
	-- coiled hose looping from the back down to the grip
	for i, cf in {
		CFrame.new(0, 0.75, 0.65) * CFrame.Angles(math.rad(90), 0, 0),
		CFrame.new(0.45, 0.35, 0.75) * CFrame.Angles(math.rad(70), math.rad(40), 0),
		CFrame.new(0.15, -0.15, 0.55) * CFrame.Angles(math.rad(30), math.rad(-60), 0),
	} do
		piece(tool, handle, "Hose" .. i, V(0.14, 0.55, 0.14), cf, rgb(35, 30, 50), { shape = CYL })
	end
	piece(tool, handle, "Intake", V(0.35, 1.0, 1.0), CFrame.new(0, 0.6, -1.35) * ROT_Z_AXIS, DARK, { shape = CYL, material = METAL })
	piece(tool, handle, "IntakeGlow", V(0.1, 0.9, 0.9), CFrame.new(0, 0.6, -1.28) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	-- impeller fan: the client spins the "Drum" motor while firing
	local fan = animPiece(tool, handle, "Drum", V(0.12, 0.72, 0.72), CFrame.new(0, 0.6, -1.45) * ROT_Z_AXIS, rgb(200, 160, 255), { shape = CYL, material = NEON })
	for i = 0, 3 do
		local a = i * math.pi / 2
		piece(tool, fan, "FanBlade" .. i, V(0.05, 0.52, 0.14), CFrame.new(0, 0.6, -1.45) * CFrame.Angles(0, 0, a) * CFrame.new(0, 0.24, 0) * CFrame.Angles(math.rad(35), 0, 0), rgb(150, 220, 255), { material = NEON })
	end
	muzzle(fan, V(0, 0.6, -1.7))
end

builders.PrismSniper = function(tool, handle, def)
	gunBody(tool, handle, def, { length = 2.2, barrel = 2.4, barrelWidth = 0.22, bodyColor = rgb(30, 28, 48) })
	for i = 1, 3 do
		piece(tool, handle, "Coil" .. i, V(0.1, 0.4, 0.4), CFrame.new(0, 0.62, -2.3 - i * 0.42) * ROT_Z_AXIS, def.Color, { shape = CYL, material = NEON })
	end
	piece(tool, handle, "Scope", V(0.16, 0.16, 0.7), CFrame.new(0, 1.1, -0.55), DARK, { material = METAL })
	piece(tool, handle, "Lens", V(0.14, 0.2, 0.2), CFrame.new(0, 1.1, -0.92), def.Color, { shape = CYL, material = NEON })
	piece(tool, handle, "Prism", V(0.3, 0.3, 0.3), CFrame.new(0, 1.02, 0.15) * CFrame.Angles(0, math.rad(45), math.rad(45)), WHITE, { material = NEON })
	piece(tool, handle, "Stock", V(0.4, 0.5, 0.85), CFrame.new(0, 0.42, 0.75), rgb(40, 36, 60))
	piece(tool, handle, "Grip2", V(0.22, 0.5, 0.3), CFrame.new(0, 0.2, 0.25), DARK)
	piece(tool, handle, "Bipod" .. 1, V(0.08, 0.5, 0.08), CFrame.new(-0.2, 0.3, -1.7) * CFrame.Angles(0, 0, math.rad(30)), DARK, { material = METAL })
	piece(tool, handle, "Bipod" .. 2, V(0.08, 0.5, 0.08), CFrame.new(0.2, 0.3, -1.7) * CFrame.Angles(0, 0, math.rad(-30)), DARK, { material = METAL })
	local barrel = tool:FindFirstChild("Barrel")
	muzzle(barrel, V(0, 0.62, -3.7))
end

----------------------------------------------------------------------
-- public
----------------------------------------------------------------------
----------------------------------------------------------------------
-- evolution + skins (applied on top of any weapon's base build)
----------------------------------------------------------------------
local SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"

local function sparkles(part, color, rate)
	local pe = Instance.new("ParticleEmitter")
	pe.Name = "Sparkles"
	pe.Texture = SPARKLE
	pe.Color = ColorSequence.new(color, WHITE)
	pe.LightEmission = 1
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	pe.Lifetime = NumberRange.new(0.4, 0.8)
	pe.Speed = NumberRange.new(0.5, 1.5)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Rate = rate or 6
	pe.Parent = part
	return pe
end

-- evolved weapons: every glowing piece takes the evo color, plus an aura, a light and a halo ring
local function applyEvolution(tool, handle, weaponId)
	local evo = Config.WeaponEvo[weaponId]
	if not evo then
		return
	end
	for _, d in tool:GetDescendants() do
		if d:IsA("BasePart") and d.Material == NEON then
			d.Color = evo.Color
		end
	end
	local ring = piece(tool, handle, "EvoRing", V(0.12, 0.9, 0.9), CFrame.new(0, 0.1, 0) * ROT_Y_AXIS, evo.Color, { shape = CYL, material = NEON })
	ring.Transparency = 0.2
	sparkles(handle, evo.Color, 8)
	light(handle, evo.Color, 7, 1.4)
	tool:SetAttribute("Evolved", true)
end

local SKIN_MATERIAL = {
	Metal = Enum.Material.Metal,
	Glass = Enum.Material.Glass,
	Ice = Enum.Material.Ice,
}

-- skins recolor the whole weapon: body -> A, glowing bits -> B
local function applySkin(tool, handle, skinId)
	local skin = Config.Cosmetics[skinId]
	if not skin or skin.Kind ~= "Skin" then
		return
	end
	local material = skin.Material and SKIN_MATERIAL[skin.Material]
	for _, d in tool:GetDescendants() do
		if d:IsA("BasePart") and d.Name ~= "EvoRing" then
			if d.Material == NEON then
				d.Color = skin.B
			else
				d.Color = skin.A
				if material then
					d.Material = material
					if skin.Material == "Metal" then
						d.Reflectance = 0.25
					elseif skin.Material == "Glass" then
						d.Transparency = math.max(d.Transparency, 0.15)
						d.Reflectance = 0.2
					end
				end
			end
		end
	end
	if skin.Special == "Sparkle" then
		sparkles(handle, skin.B, 5)
	end
	tool:SetAttribute("Skin", skinId)
	if skin.Special == "Rainbow" then
		tool:SetAttribute("Rainbow", true) -- the client cycles the hue (WeaponAnims)
	end
end

-- opts: { level = n, evolved = bool, skin = cosmeticId }
function WeaponModels.tool(weaponId, opts)
	opts = opts or {}
	local def = Config.Weapons[weaponId]
	assert(def, "Unknown weapon " .. tostring(weaponId))
	local evo = Config.WeaponEvo[weaponId]
	local evolved = opts.evolved == true and evo ~= nil
	local level = opts.level or 1
	local tool = Instance.new("Tool")
	tool.Name = if evolved then evo.Name else def.Name
	tool.ToolTip = (if evolved then "EVOLVED  •  " else `Lv {level}  •  `) .. def.Desc
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	tool:SetAttribute("WeaponId", weaponId)
	tool:SetAttribute("Anim", def.Anim)
	tool:SetAttribute("Level", level)

	local handle = newPart("Handle", V(0.35, 0.9, 0.45), CFrame.new(), DARK)
	handle.Parent = tool

	local build = builders[weaponId]
	if build then
		build(tool, handle, def)
	elseif def.Kind == "Melee" then
		builders.BonkBat(tool, handle, def)
	else
		gunBody(tool, handle, def, { length = 1.6, barrel = 0.9 })
	end

	if evolved then
		applyEvolution(tool, handle, weaponId)
	end
	if typeof(opts.skin) == "string" then
		applySkin(tool, handle, opts.skin)
	end

	if weaponId == "PurseBoomerang" then
		tool.Grip = CFrame.new(0, 0, 0)
	elseif def.Kind == "Melee" then
		tool.Grip = CFrame.new(0, -0.2, 0)
	else
		tool.Grip = CFrame.new(0, -0.1, 0.1)
	end
	return tool
end

-- a static copy for ViewportFrames (shop cards, previews)
function WeaponModels.preview(weaponId, opts)
	local tool = WeaponModels.tool(weaponId, opts)
	local model = Instance.new("Model")
	model.Name = weaponId
	for _, child in tool:GetChildren() do
		child.Parent = model
	end
	model.PrimaryPart = model:FindFirstChild("Handle")
	tool:Destroy()
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
		elseif d:IsA("Fire") or d:IsA("PointLight") or d:IsA("Trail") or d:IsA("ParticleEmitter") then
			d:Destroy()
		end
	end
	return model
end

return WeaponModels
