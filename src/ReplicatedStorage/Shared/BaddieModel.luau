-- THE BADDIE 2.0: a fully jointed rig (hips, waist, neck, shoulders, elbows, hair, eyes)
-- so the client can make her pose, take selfies, flip her hair, panic and dance.
-- Every outfit accessory is built in and shown/hidden by applyOutfit, which also works
-- client-side (lobby Baddie wears YOUR outfit, the outfit panel preview).
local Config = require(script.Parent.Config)
local Rig = require(script.Parent.Rig)

local BaddieModel = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local NEON = Enum.Material.Neon
local METAL = Enum.Material.Metal

local SKIN = rgb(255, 205, 170)
local GOLD = rgb(255, 210, 63)
local INK = rgb(25, 18, 30)

function BaddieModel.build(scale, outfitId)
	local b = Rig.new("TheBaddie", scale or 1, true)
	b:setRoot(V(2.4, 0.2, 1.4), 0, "Root")

	-- skeleton
	b:bone("Hips", V(0, 2.35, 0))
	b:bone("LegL", V(-0.45, 2.3, 0), "Hips")
	b:bone("LegR", V(0.45, 2.3, 0), "Hips")
	b:bone("Torso", V(0, 2.6, 0), "Hips")
	b:bone("Head", V(0, 4.3, 0), "Torso")
	b:bone("Hair", V(0, 5.6, 0.45), "Head")
	b:bone("Eyes", V(0, 5.1, -0.7), "Head")
	b:bone("ArmL", V(-1.05, 4.05, 0), "Torso")
	b:bone("ForeL", V(-1.1, 3.1, 0), "ArmL")
	b:bone("ArmR", V(1.05, 4.05, 0), "Torso")
	b:bone("ForeR", V(1.1, 3.1, 0), "ArmR")

	-- legs + platform sneakers
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		local bone = "Leg" .. n
		b:add("Leg" .. n, V(0.72, 2.0, 0.78), V(0.45 * side, 1.3, 0), rgb(80, 110, 190), { bone = bone, slot = "Bottom" })
		b:add("Shoe" .. n, V(0.84, 0.42, 1.16), V(0.45 * side, 0.33, -0.1), rgb(250, 250, 255), { bone = bone, slot = "Shoes" })
		b:add("Sole" .. n, V(0.86, 0.14, 1.18), V(0.45 * side, 0.07, -0.1), rgb(255, 80, 180), { bone = bone, slot = "Sole" })
		b:add("Lace" .. n, V(0.5, 0.08, 0.3), V(0.45 * side, 0.56, -0.42), rgb(255, 255, 255), { bone = bone })
	end

	-- hips / waist
	b:add("Waist", V(1.84, 0.72, 1.0), V(0, 2.45, 0), rgb(80, 110, 190), { bone = "Hips", slot = "Bottom" })
	b:add("Belt", V(1.88, 0.14, 1.04), V(0, 2.82, 0), GOLD, { bone = "Hips", slot = "TopAccent" })

	-- torso (crop jacket)
	local torso = b:add("Torso", V(1.76, 1.5, 0.95), V(0, 3.55, 0), rgb(255, 60, 160), { bone = "Torso", slot = "Top" })
	b:add("Zip", V(0.08, 1.5, 0.05), V(0, 3.55, -0.49), rgb(255, 255, 255), { bone = "Torso", slot = "TopAccent" })
	b:add("CollarL", V(0.55, 0.28, 0.12), V(-0.42, 4.18, -0.47), rgb(255, 255, 255), { bone = "Torso", slot = "TopAccent" })
	b:add("CollarR", V(0.55, 0.28, 0.12), V(0.42, 4.18, -0.47), rgb(255, 255, 255), { bone = "Torso", slot = "TopAccent" })
	b:add("Chain", V(0.9, 0.1, 0.05), V(0, 3.98, -0.5), GOLD, { bone = "Torso", material = NEON })
	b:add("Pendant", V(0.2, 0.2, 0.06), V(0, 3.85, -0.52), rgb(255, 80, 200), { bone = "Torso", material = NEON })
	b:add("Neck", V(0.5, 0.4, 0.5), V(0, 4.4, 0), SKIN, { bone = "Torso" })

	-- arms (2 segments each)
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		b:add("Sleeve" .. n, V(0.6, 1.1, 0.64), V(1.1 * side, 3.55, 0), rgb(255, 60, 160), { bone = "Arm" .. n, slot = "Top" })
		b:add("Cuff" .. n, V(0.64, 0.14, 0.68), V(1.1 * side, 3.05, 0), rgb(255, 255, 255), { bone = "Arm" .. n, slot = "TopAccent" })
		b:add("Forearm" .. n, V(0.52, 0.85, 0.56), V(1.1 * side, 2.62, 0), SKIN, { bone = "Fore" .. n })
		b:add("Hand" .. n, V(0.54, 0.36, 0.56), V(1.1 * side, 2.05, 0), SKIN, { bone = "Fore" .. n })
		b:add("Bracelet" .. n, V(0.58, 0.1, 0.62), V(1.1 * side, 2.3, 0), GOLD, { bone = "Fore" .. n, material = NEON })
		b:add("Nails" .. n, V(0.46, 0.1, 0.05), V(1.1 * side, 1.92, -0.29), rgb(255, 60, 160), { bone = "Fore" .. n, slot = "Lips" })
	end
	-- phone (right hand) and bag (left elbow)
	b:add("Phone", V(0.46, 0.78, 0.1), V(1.1, 2.1, -0.34), rgb(255, 120, 200), { bone = "ForeR", slot = "TopAccent" })
	b:add("Screen", V(0.38, 0.64, 0.03), V(1.1, 2.1, -0.4), rgb(140, 220, 255), { bone = "ForeR", material = NEON })
	b:add("Bag", V(0.78, 0.66, 0.34), V(-1.55, 2.55, 0), rgb(255, 120, 200), { bone = "ForeL", slot = "TopAccent" })
	b:add("BagClasp", V(0.3, 0.14, 0.05), V(-1.55, 2.72, -0.19), GOLD, { bone = "ForeL", material = NEON })
	b:add("BagStrap", V(0.08, 0.5, 0.08), V(-1.3, 3.0, 0), GOLD, { bone = "ForeL" })

	-- head + face
	b:add("Head", V(1.5, 1.45, 1.4), V(0, 5.05, 0), SKIN, { bone = "Head" })
	for _, side in { -1, 1 } do
		local n = if side < 0 then "L" else "R"
		-- eyes live on their own bone: blinking pushes them into the head, lashes stay
		b:add("EyeWhite" .. n, V(0.36, 0.38, 0.05), V(0.33 * side, 5.1, -0.72), rgb(255, 255, 255), { bone = "Eyes" })
		b:add("Iris" .. n, V(0.24, 0.28, 0.05), V(0.31 * side, 5.08, -0.745), rgb(95, 45, 150), { bone = "Eyes" })
		b:add("Glint" .. n, V(0.08, 0.08, 0.02), V(0.27 * side, 5.16, -0.775), rgb(255, 255, 255), { bone = "Eyes", material = NEON })
		b:add("Lash" .. n, V(0.46, 0.08, 0.05), V(0.35 * side, 5.31, -0.73), INK, { bone = "Head" })
		b:add("Flick" .. n, V(0.12, 0.14, 0.05), V(0.6 * side, 5.36, -0.73), INK, { bone = "Head", rot = CFrame.Angles(0, 0, math.rad(-30 * side)) })
		b:add("Brow" .. n, V(0.36, 0.07, 0.04), V(0.33 * side, 5.46, -0.71), rgb(175, 85, 255), { bone = "Head", slot = "Hair" })
		b:add("Blush" .. n, V(0.26, 0.1, 0.03), V(0.52 * side, 4.84, -0.705), rgb(255, 140, 170), { bone = "Head" })
		b:add("Earring" .. n, V(0.12, 0.34, 0.12), V(0.78 * side, 4.68, -0.05), GOLD, { bone = "Head", material = NEON })
		b:add("HairSide" .. n, V(0.24, 1.35, 1.3), V(0.8 * side, 5.15, 0.1), rgb(175, 85, 255), { bone = "Head", slot = "Hair" })
	end
	b:add("Lips", V(0.42, 0.13, 0.05), V(0, 4.62, -0.715), rgb(255, 60, 120), { bone = "Head", slot = "Lips" })
	b:add("HairTop", V(1.62, 0.46, 1.52), V(0, 5.88, 0.02), rgb(175, 85, 255), { bone = "Head", slot = "Hair" })
	b:add("Bangs", V(1.62, 0.3, 0.32), V(0, 5.72, -0.6), rgb(175, 85, 255), { bone = "Head", slot = "Hair" })
	-- long hair on its own bone (hair flips!)
	b:add("HairBack", V(1.62, 2.5, 0.46), V(0, 4.55, 0.76), rgb(175, 85, 255), { bone = "Hair", slot = "Hair" })
	b:add("HairTip", V(1.3, 0.6, 0.4), V(0, 3.1, 0.8), rgb(175, 85, 255), { bone = "Hair", slot = "Hair" })

	-- accessories (applyOutfit shows the equipped one)
	b:add("CrownBase", V(1.05, 0.3, 1.05), V(0, 6.25, 0), GOLD, { bone = "Head", material = METAL, acc = "Crown" })
	for i, x in { -0.35, 0, 0.35 } do
		b:add("CrownSpike" .. i, V(0.22, 0.38, 0.22), V(x, 6.55, -0.4), GOLD, { bone = "Head", material = METAL, acc = "Crown" })
	end
	b:add("CrownGem", V(0.18, 0.18, 0.05), V(0, 6.25, -0.54), rgb(255, 40, 160), { bone = "Head", material = NEON, acc = "Crown" })
	b:add("BowL", V(0.52, 0.46, 0.2), V(-0.36, 6.12, 0.45), rgb(255, 255, 255), { bone = "Head", slot = "TopAccent", acc = "Bow" })
	b:add("BowR", V(0.52, 0.46, 0.2), V(0.36, 6.12, 0.45), rgb(255, 255, 255), { bone = "Head", slot = "TopAccent", acc = "Bow" })
	b:add("BowKnot", V(0.22, 0.26, 0.24), V(0, 6.12, 0.45), rgb(255, 255, 255), { bone = "Head", slot = "Top", acc = "Bow" })
	b:add("CapTop", V(1.7, 0.5, 1.6), V(0, 6.08, 0.02), rgb(20, 20, 25), { bone = "Head", slot = "TopAccent", acc = "Cap" })
	b:add("CapBrim", V(1.5, 0.12, 0.9), V(0, 5.88, -0.98), rgb(20, 20, 25), { bone = "Head", slot = "TopAccent", acc = "Cap" })
	b:add("PhonesBand", V(1.84, 0.18, 0.3), V(0, 6.18, 0), rgb(30, 30, 40), { bone = "Head", acc = "Headphones" })
	b:add("PhonesL", V(0.3, 0.62, 0.62), V(-0.9, 5.15, 0), rgb(255, 60, 200), { bone = "Head", slot = "TopAccent", acc = "Headphones" })
	b:add("PhonesR", V(0.3, 0.62, 0.62), V(0.9, 5.15, 0), rgb(255, 60, 200), { bone = "Head", slot = "TopAccent", acc = "Headphones" })
	b:add("Halo", V(0.12, 1.3, 1.3), V(0, 6.75, 0), GOLD, { bone = "Head", material = NEON, shape = Enum.PartType.Cylinder, rot = Rig.ROT_Y_AXIS, acc = "Halo", shadow = false })
	b:add("HornL", V(0.22, 0.52, 0.22), V(-0.48, 6.28, -0.2), rgb(160, 20, 60), { bone = "Head", rot = CFrame.Angles(0, 0, math.rad(22)), acc = "Horns" })
	b:add("HornR", V(0.22, 0.52, 0.22), V(0.48, 6.28, -0.2), rgb(160, 20, 60), { bone = "Head", rot = CFrame.Angles(0, 0, math.rad(-22)), acc = "Horns" })
	b:add("Shades", V(1.38, 0.34, 0.08), V(0, 5.12, -0.79), rgb(20, 20, 25), { bone = "Head", material = Enum.Material.Glass, acc = "Shades" })
	b:add("ShadesShine", V(0.36, 0.07, 0.02), V(-0.32, 5.21, -0.835), rgb(255, 120, 220), { bone = "Head", material = NEON, acc = "Shades" })

	local sparkles = Instance.new("Sparkles")
	sparkles.SparkleColor = rgb(255, 120, 220)
	sparkles.Parent = torso
	local light = Instance.new("PointLight")
	light.Name = "Glow"
	light.Color = rgb(255, 120, 220)
	light.Range = 12
	light.Brightness = 1.4
	light.Parent = torso

	BaddieModel.applyOutfit(b.model, outfitId or Config.DefaultOutfit)
	return b.model
end

function BaddieModel.applyOutfit(model, outfitId)
	local def = Config.Outfits[outfitId] or Config.Outfits[Config.DefaultOutfit]
	model:SetAttribute("Outfit", outfitId)
	for _, p in model:GetDescendants() do
		if not p:IsA("BasePart") then
			continue
		end
		local slot = p:GetAttribute("Slot")
		if slot and def[slot] then
			p.Color = def[slot]
			if slot == "Top" or slot == "TopAccent" then
				p.Material = if def.Neon then NEON elseif def.Shiny then Enum.Material.Foil else Enum.Material.SmoothPlastic
			end
		end
		local acc = p:GetAttribute("Acc")
		if acc then
			local shown = acc == def.Acc
			p.Transparency = if shown then (p:GetAttribute("BaseT") or 0) else 1
			p.CastShadow = shown
		end
	end
	local torso = model:FindFirstChild("Torso")
	local glow = torso and torso:FindFirstChild("Glow")
	if glow then
		glow.Color = def.Top:Lerp(Color3.new(1, 1, 1), 0.3)
	end
end

-- true if `data` (profile or client snapshot) unlocks this outfit
function BaddieModel.isUnlocked(outfitId, owned, level, hasPass)
	local def = Config.Outfits[outfitId]
	if not def then
		return false
	end
	if def.PassKey then
		return hasPass(def.PassKey)
	end
	if def.Level then
		return (level or 1) >= def.Level
	end
	if def.Rebirth then
		return owned[outfitId] == true
	end
	if (def.Price or 0) <= 0 and not def.Code then
		return true
	end
	return owned[outfitId] == true
end

return BaddieModel
