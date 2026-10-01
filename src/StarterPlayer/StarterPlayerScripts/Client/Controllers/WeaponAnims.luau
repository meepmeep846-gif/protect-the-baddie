-- WeaponAnims: procedural body + weapon animations for every player holding a weapon.
-- Runs on each client for every character in range, so everyone sees everyone's recoil,
-- pump-action, swings, slams and slashes without uploading a single animation asset.
--
-- How: in PreSimulation (after the default Animate script has posed the body) we rotate a few
-- joints on top of that pose. Offsets are authored in "body space" (pitch/yaw/roll around the
-- torso's axes) and converted into each Motor6D's own frame, so R15 and R6 both work.
-- Weapon parts joined with an "Anim" Motor6D (Drum, Barrels, Disco, Pump, Orb) spin/slide too.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Sound = require(script.Parent.Parent.Lib.Sound)
local FX = require(script.Parent.FXController)

local WeaponAnims = {}

local V = Vector3.new
local ZERO = Vector3.zero
local sin, pi, exp = math.sin, math.pi, math.exp
local CULL = 170
local player = Players.LocalPlayer

local chars = {} -- [character] = state

local function now()
	return os.clock()
end

----------------------------------------------------------------------
-- curve helpers
----------------------------------------------------------------------
-- 0 -> 1 in `rise` seconds, then eases back to 0 over `fall`
local function kick(t, rise, fall)
	if t < 0 then
		return 0
	elseif t < rise then
		return t / rise
	end
	local a = (t - rise) / fall
	if a >= 1 then
		return 0
	end
	return (1 - a) ^ 2
end

-- keyframes { {time, value}, ... } with smoothstep between keys (numbers or Vector3s)
local function keys(t, k)
	if t <= k[1][1] then
		return k[1][2]
	end
	for i = 2, #k do
		if t <= k[i][1] then
			local a = (t - k[i - 1][1]) / (k[i][1] - k[i - 1][1])
			a = a * a * (3 - 2 * a)
			return k[i - 1][2] + (k[i][2] - k[i - 1][2]) * a
		end
	end
	return k[#k][2]
end

local function recoilGrip(k, back, flip)
	return CFrame.new(0, 0, -k * back) * CFrame.Angles(-k * flip, 0, 0)
end

----------------------------------------------------------------------
-- animations (body-space angles: X = pitch (arm up / lean back), Y = yaw (turn left), Z = roll)
----------------------------------------------------------------------
local K = {
	pump = { { 0.2, 0 }, { 0.32, 1 }, { 0.48, 0 } },
	wandSh = { { 0, ZERO }, { 0.08, V(1.25, 0.1, 0) }, { 0.17, V(-0.25, -0.1, 0) }, { 0.42, ZERO } },
	wandEl = { { 0, ZERO }, { 0.08, V(0.5, 0, 0) }, { 0.17, V(-0.2, 0, 0) }, { 0.42, ZERO } },
	wandWaist = { { 0, ZERO }, { 0.08, V(0, -0.18, 0) }, { 0.17, V(0, 0.12, 0) }, { 0.42, ZERO } },
	wandGrip = { { 0, 0 }, { 0.08, -0.6 }, { 0.17, 0.35 }, { 0.42, 0 } },
	throwSh = { { 0, ZERO }, { 0.13, V(1.6, 0.3, 0) }, { 0.27, V(-0.7, -0.2, 0) }, { 0.5, ZERO } },
	throwWaist = { { 0, ZERO }, { 0.13, V(0.12, 0.35, 0) }, { 0.27, V(-0.15, -0.35, 0) }, { 0.5, ZERO } },
	throwNeck = { { 0, ZERO }, { 0.13, V(0, -0.2, 0) }, { 0.27, V(0, 0.2, 0) }, { 0.5, ZERO } },
	swingSh = { { 0, ZERO }, { 0.1, V(0.5, -1.0, 0) }, { 0.22, V(0.25, 1.25, 0) }, { 0.45, ZERO } },
	swingWaist = { { 0, ZERO }, { 0.1, V(0, -0.4, 0) }, { 0.22, V(0, 0.5, 0) }, { 0.45, ZERO } },
	swingNeck = { { 0, ZERO }, { 0.1, V(0, 0.2, 0) }, { 0.22, V(0, -0.25, 0) }, { 0.45, ZERO } },
	swingGrip = { { 0, 0 }, { 0.1, -0.6 }, { 0.22, 0.9 }, { 0.45, 0 } },
	smashSh = { { 0, ZERO }, { 0.15, V(1.5, 0, 0) }, { 0.26, V(-0.9, 0, 0) }, { 0.45, V(-0.9, 0, 0) }, { 0.65, ZERO } },
	smashWaist = { { 0, ZERO }, { 0.15, V(0.28, 0, 0) }, { 0.26, V(-0.5, 0, 0) }, { 0.45, V(-0.5, 0, 0) }, { 0.65, ZERO } },
	smashNeck = { { 0, ZERO }, { 0.15, V(0.2, 0, 0) }, { 0.26, V(-0.2, 0, 0) }, { 0.65, ZERO } },
	smashGrip = { { 0, 0 }, { 0.15, -0.8 }, { 0.26, 1.0 }, { 0.45, 1.0 }, { 0.65, 0 } },
	reapSh = { { 0, ZERO }, { 0.16, V(-0.9, 0.9, 0) }, { 0.32, V(1.5, -1.6, 0.4) }, { 0.52, V(0.9, -2.2, 0) }, { 0.75, ZERO } },
	reapWaist = { { 0, ZERO }, { 0.16, V(0, 0.7, 0) }, { 0.32, V(0.15, -1.4, 0) }, { 0.52, V(0, -2.4, 0) }, { 0.75, ZERO } },
	reapNeck = { { 0, ZERO }, { 0.16, V(0, -0.3, 0) }, { 0.32, V(-0.15, 0.5, 0) }, { 0.52, V(0, 0.8, 0) }, { 0.75, ZERO } },
	reapGrip = { { 0, 0 }, { 0.16, -0.5 }, { 0.32, 1.1 }, { 0.52, 1.1 }, { 0.75, 0 } },
	sniperEl = { { 0, ZERO }, { 0.09, V(0.45, 0, 0) }, { 0.24, V(0.75, 0, 0) }, { 0.44, V(0.2, 0, 0) }, { 0.55, ZERO } },
	slashSh = { { 0, ZERO }, { 0.07, V(1.6, -0.5, 0.3) }, { 0.16, V(-0.3, 1.0, -0.2) }, { 0.38, ZERO } },
	slashWaist = { { 0, ZERO }, { 0.07, V(0, -0.35, 0) }, { 0.16, V(0, 0.5, 0) }, { 0.38, ZERO } },
	slashGrip = { { 0, 0 }, { 0.07, -0.7 }, { 0.16, 0.9 }, { 0.38, 0 } },
	equipSh = { { 0, V(-1.4, 0, 0) }, { 0.2, V(0.25, 0, 0) }, { 0.34, V(-0.08, 0, 0) }, { 0.5, ZERO } },
	-- abilities
	castK = { { 0, 0 }, { 0.16, 1 }, { 0.55, 1 }, { 0.78, 0 } },
	slamArms = { { 0, ZERO }, { 0.14, V(2.2, 0, 0) }, { 0.24, V(-0.5, 0, 0) }, { 0.42, V(-0.5, 0, 0) }, { 0.62, ZERO } },
	slamWaist = { { 0, ZERO }, { 0.14, V(0.2, 0, 0) }, { 0.24, V(-0.45, 0, 0) }, { 0.42, V(-0.45, 0, 0) }, { 0.62, ZERO } },
	pointSh = { { 0, ZERO }, { 0.18, V(2.7, 0, 0.2) }, { 0.45, V(2.7, 0, 0.2) }, { 0.62, V(1.3, 0, 0) }, { 0.85, ZERO } },
	pointNeck = { { 0, ZERO }, { 0.18, V(-0.35, 0, 0) }, { 0.45, V(-0.35, 0, 0) }, { 0.85, ZERO } },
	dashK = { { 0, 0 }, { 0.06, 1 }, { 0.3, 1 }, { 0.45, 0 } },
	hypeK = { { 0, 0 }, { 0.15, 1 }, { 0.85, 1 }, { 1.05, 0 } },
	equipWaist = { { 0, V(0, 0.25, 0) }, { 0.3, ZERO } },
	equipSpin = { { 0, 0 }, { 0.34, 2 * pi } },
}

local ANIMS = {
	pistol = {
		dur = 0.3,
		f = function(t)
			local k = kick(t, 0.035, 0.26)
			return {
				RShoulder = V(0.38 * k, 0.02 * k, 0),
				RElbow = V(0.22 * k, 0, 0),
				LShoulder = V(0.18 * k, -0.12 * k, 0),
				Waist = V(0.06 * k, -0.05 * k, 0),
				Neck = V(0.05 * k, 0.03 * k, 0),
			}, recoilGrip(k, 0.35, 0.45) * CFrame.Angles(0, 0, k * 0.14)
		end,
	},
	smg = {
		dur = 0.12,
		f = function(t, inst)
			local k = kick(t, 0.02, 0.1)
			return {
				RShoulder = V(0.12 * k, inst.r * 0.05 * k, 0),
				LShoulder = V(0.04 * k, 0, 0),
				Waist = V(0.03 * k, inst.r * 0.02 * k, 0),
			}, recoilGrip(k, 0.18, 0.15)
		end,
	},
	minigun = {
		dur = 0.08,
		f = function(t, inst)
			local k = kick(t, 0.015, 0.065)
			return {
				RShoulder = V(0.05 * k, inst.r * 0.03 * k, 0),
				Waist = V(0, inst.r * 0.015 * k, 0),
			}, recoilGrip(k, 0.12, 0.05)
		end,
	},
	heavy = {
		dur = 0.6,
		f = function(t)
			local k = kick(t, 0.05, 0.55)
			return { RShoulder = V(0.75 * k, 0, 0), LShoulder = V(0.55 * k, 0, 0), Waist = V(0.32 * k, 0, 0), Neck = V(0.22 * k, 0, 0) },
				recoilGrip(k, 0.7, 0.55)
		end,
	},
	rail = {
		dur = 0.5,
		f = function(t)
			local k = kick(t, 0.04, 0.45)
			return {
				RShoulder = V(0.5 * k, 0, 0),
				LShoulder = V(0.3 * k, 0, 0),
				Waist = V(0.2 * k, 0.08 * k, 0.04 * k),
				Neck = V(0.1 * k, -0.05 * k, 0),
			}, recoilGrip(k, 0.5, 0.4) * CFrame.Angles(0, 0, -k * 0.1)
		end,
	},
	shotgun = {
		dur = 0.75,
		events = { { 0.24, "pump" } },
		f = function(t)
			local k = kick(t, 0.04, 0.3)
			local p = keys(t, K.pump)
			return {
				RShoulder = V(0.6 * k, 0, 0),
				LShoulder = V(0.45 * k - 0.25 * p, 0, 0),
				LElbow = V(0.7 * p, 0, 0),
				Waist = V(0.18 * k, -0.06 * k, 0),
			}, recoilGrip(k, 0.6, 0.55), p
		end,
	},
	flamer = {
		dur = 0.15,
		f = function(t)
			local k = kick(t, 0.02, 0.12)
			return { RShoulder = V(0.06 * k, 0, 0) }, recoilGrip(k, 0.1, 0.05)
		end,
	},
	wand = {
		dur = 0.42,
		f = function(t)
			return { RShoulder = keys(t, K.wandSh), RElbow = keys(t, K.wandEl), Waist = keys(t, K.wandWaist) }, CFrame.Angles(keys(t, K.wandGrip), 0, 0)
		end,
	},
	throw = {
		dur = 0.5,
		f = function(t)
			return { RShoulder = keys(t, K.throwSh), Waist = keys(t, K.throwWaist), Neck = keys(t, K.throwNeck) }
		end,
	},
	catch = {
		dur = 0.35,
		events = { { 0, "catch" } },
		f = function(t)
			local k = kick(t, 0.05, 0.3)
			return { RShoulder = V(0.9 * k, 0, 0), Waist = V(0.1 * k, 0, 0) }, CFrame.Angles(0, k * 1.2, 0)
		end,
	},
	swing = {
		dur = 0.45,
		trail = { 0.08, 0.3 },
		f = function(t)
			return { RShoulder = keys(t, K.swingSh), Waist = keys(t, K.swingWaist), Neck = keys(t, K.swingNeck) }, CFrame.Angles(keys(t, K.swingGrip), 0, 0)
		end,
	},
	smash = {
		dur = 0.65,
		trail = { 0.12, 0.3 },
		events = { { 0.26, "slam" } },
		f = function(t)
			local sh = keys(t, K.smashSh)
			return { RShoulder = sh, LShoulder = sh + V(0.6, 0, 0), Waist = keys(t, K.smashWaist), Neck = keys(t, K.smashNeck) },
				CFrame.Angles(keys(t, K.smashGrip), 0, 0)
		end,
	},
	slash = {
		dur = 0.38,
		trail = { 0.04, 0.24 },
		events = { { 0.09, "slash" } },
		f = function(t)
			return { RShoulder = keys(t, K.slashSh), Waist = keys(t, K.slashWaist) }, CFrame.Angles(keys(t, K.slashGrip), 0, 0)
		end,
	},
	reap = {
		dur = 0.75,
		trail = { 0.14, 0.5 },
		events = { { 0.2, "slash" } },
		f = function(t)
			return { RShoulder = keys(t, K.reapSh), Waist = keys(t, K.reapWaist), Neck = keys(t, K.reapNeck) },
				CFrame.Angles(keys(t, K.reapGrip), 0, 0)
		end,
	},
	bazooka = {
		dur = 0.85,
		events = { { 0.3, "pump" } },
		f = function(t)
			local k = kick(t, 0.05, 0.5)
			local p = keys(t, K.pump)
			return {
				RShoulder = V(0.9 * k - 0.15 * p, 0, 0),
				LShoulder = V(0.7 * k - 0.2 * p, 0, 0),
				LElbow = V(0.5 * p, 0, 0),
				Waist = V(0.3 * k - 0.1 * p, 0, 0),
				Neck = V(0.18 * k, 0, 0),
			}, recoilGrip(k, 0.9, 0.7), p
		end,
	},
	vacuum = {
		dur = 0.13,
		f = function(t)
			local k = kick(t, 0.02, 0.11)
			return { RShoulder = V(0.08 * k, 0, 0) }, recoilGrip(k, 0.12, 0.06)
		end,
	},
	sniper = {
		dur = 0.55,
		f = function(t)
			local k = kick(t, 0.04, 0.45)
			return {
				RShoulder = V(0.45 * k, 0, 0),
				LElbow = keys(t, K.sniperEl),
				Waist = V(0.12 * k, 0.05 * k, 0),
				Neck = V(0.08 * k, 0, 0),
			}, recoilGrip(k, 0.55, 0.4)
		end,
	},
	cast = {
		dur = 0.78,
		f = function(t)
			local k = keys(t, K.castK)
			return { RShoulder = V(1.4 * k, 0, 0.3 * k), LShoulder = V(2.5 * k, 0, -0.35 * k), Waist = V(-0.14 * k, 0, 0), Neck = V(-0.3 * k, 0, 0) }
		end,
	},
	slam = {
		dur = 0.62,
		f = function(t)
			local arms = keys(t, K.slamArms)
			return { RShoulder = arms * 0.7, LShoulder = arms, Waist = keys(t, K.slamWaist), Neck = keys(t, K.slamWaist) * -0.4 }
		end,
	},
	point = {
		dur = 0.85,
		f = function(t)
			return { RShoulder = keys(t, K.pointSh), Neck = keys(t, K.pointNeck), Waist = keys(t, K.pointNeck) * 0.4 }
		end,
	},
	dashpose = {
		dur = 0.45,
		trail = { 0, 0.4 },
		f = function(t)
			local k = keys(t, K.dashK)
			return { Waist = V(-0.38 * k, 0, 0), RShoulder = V(-0.7 * k, 0, 0), LShoulder = V(-0.9 * k, 0, 0), Neck = V(0.25 * k, 0, 0) }
		end,
	},
	hype = {
		dur = 1.05,
		f = function(t)
			local k = keys(t, K.hypeK)
			local bounce = sin(t * 14) * 0.08 * k
			return {
				RShoulder = V(2.6 * k, 0, 0.25 * k),
				LShoulder = V(0.35 * k, 0, -0.9 * k),
				LElbow = V(1.2 * k, 0, 0),
				Waist = V(bounce, 0, 0.12 * k),
				Neck = V(-0.15 * k, 0, -0.15 * k),
			}
		end,
	},
	equip = {
		dur = 0.5,
		events = { { 0, "equip" } },
		f = function(t, inst)
			local spin = keys(t, K.equipSpin)
			local grip = if inst.melee then CFrame.Angles(0, spin, 0) else CFrame.Angles(-spin, 0, 0)
			return { RShoulder = keys(t, K.equipSh), Waist = keys(t, K.equipWaist) }, grip
		end,
	},
}

-- how the off hand holds each weapon type (added on top of the walk/idle pose)
local HOLD = {
	smg = { LShoulder = V(1.1, -0.45, 0), LElbow = V(0.7, 0, 0) },
	minigun = { LShoulder = V(1.3, -0.55, 0), LElbow = V(0.5, 0, 0), RShoulder = V(-0.3, 0, 0), Waist = V(-0.06, 0, 0) },
	heavy = { LShoulder = V(1.25, -0.45, 0), LElbow = V(0.6, 0, 0) },
	rail = { LShoulder = V(1.3, -0.4, 0), LElbow = V(0.4, 0, 0) },
	shotgun = { LShoulder = V(1.35, -0.35, 0), LElbow = V(0.3, 0, 0) },
	flamer = { LShoulder = V(1.2, -0.5, 0), LElbow = V(0.6, 0, 0) },
	smash = { LShoulder = V(0.9, -0.6, 0), LElbow = V(0.5, 0, 0) },
	slash = { LShoulder = V(0.8, -0.65, 0), LElbow = V(0.9, 0, 0) },
	reap = { LShoulder = V(0.7, -0.55, 0), LElbow = V(0.65, 0, 0) },
	bazooka = { LShoulder = V(1.3, -0.5, 0), LElbow = V(0.55, 0, 0) },
	vacuum = { LShoulder = V(1.15, -0.5, 0), LElbow = V(0.55, 0, 0) },
	sniper = { LShoulder = V(1.3, -0.4, 0), LElbow = V(0.4, 0, 0) },
}

-- while the trigger is held
local LOOP = {
	flamer = function(t)
		return { Waist = V(0, sin(t * 7) * 0.12, 0), RShoulder = V(0, sin(t * 7) * 0.08, 0) }
	end,
	minigun = function(t)
		return { Waist = V(sin(t * 55) * 0.015, 0, 0), RShoulder = V(sin(t * 61) * 0.03, 0, 0), LShoulder = V(sin(t * 57) * 0.03, 0, 0) }
	end,
	smg = function(t)
		return { RShoulder = V(sin(t * 48) * 0.02, 0, 0) }
	end,
	vacuum = function(t)
		return { Waist = V(0, sin(t * 6) * 0.14, 0), RShoulder = V(sin(t * 9) * 0.05, 0, 0), LShoulder = V(sin(t * 8) * 0.04, 0, 0) }
	end,
}

----------------------------------------------------------------------
-- rigs
----------------------------------------------------------------------
local R15 = {
	Waist = { "UpperTorso", "Waist" },
	Neck = { "Head", "Neck" },
	RShoulder = { "RightUpperArm", "RightShoulder" },
	RElbow = { "RightLowerArm", "RightElbow" },
	LShoulder = { "LeftUpperArm", "LeftShoulder" },
	LElbow = { "LeftLowerArm", "LeftElbow" },
}
local R6 = {
	Waist = { "HumanoidRootPart", "RootJoint" },
	Neck = { "Torso", "Neck" },
	RShoulder = { "Torso", "Right Shoulder" },
	LShoulder = { "Torso", "Left Shoulder" },
}

local function findJoints(char, hum)
	local map = if hum.RigType == Enum.HumanoidRigType.R15 then R15 else R6
	local joints = {}
	for name, path in map do
		local part = char:FindFirstChild(path[1])
		local m = part and part:FindFirstChild(path[2])
		-- classic rigs use Motor6Ds; the avatar joint upgrade swaps them for AnimationConstraints
		-- (same Transform property, but the joint frame comes from Attachment0)
		local c0 = nil
		if m and m:IsA("Motor6D") then
			c0 = m.C0
		elseif m and m:IsA("AnimationConstraint") then
			local a0 = m.Attachment0
			c0 = if a0 then a0.CFrame else CFrame.identity
		end
		if m and c0 then
			local r0 = c0.Rotation
			joints[name] = { motor = m :: any, r0 = r0, r0inv = r0:Inverse(), written = nil, base = CFrame.identity }
		end
	end
	return joints
end

-- avatar loading swaps body parts (and their Motor6Ds) after spawn: re-find joints when stale
local function jointsValid(st)
	local n = 0
	for _, j in st.joints do
		local part = j.motor.Parent
		if not part or part.Parent ~= st.char then
			return false
		end
		n += 1
	end
	return n > 0
end

local function applyJoint(j, angles)
	local m = j.motor
	if not m.Parent then
		return
	end
	local cur = m.Transform
	-- if nothing else wrote this joint since our last frame, keep building on the same base
	local base = if j.written and cur == j.written then j.base else cur
	if angles == ZERO then
		if j.written then
			m.Transform = base
			j.written = nil
		end
		return
	end
	local T = j.r0inv * CFrame.Angles(angles.X, angles.Y, angles.Z) * j.r0 * base
	m.Transform = T
	j.written = T
	j.base = base
end

----------------------------------------------------------------------
-- per character state
----------------------------------------------------------------------
local function toolParts(tool)
	local parts = { motors = {}, base = {} }
	for _, d in tool:GetDescendants() do
		if d:IsA("Motor6D") and d.Name == "Anim" and d.Parent then
			parts.motors[d.Parent.Name] = d
		elseif d:IsA("Trail") and d.Name == "SwingTrail" then
			parts.trail = d
		end
	end
	parts.coils = {}
	for i = 1, 3 do
		local c = tool:FindFirstChild("Coil" .. i)
		if c then
			table.insert(parts.coils, c)
		end
	end
	parts.ring = tool:FindFirstChild("Ring")
	parts.neon = {}
	for _, d in tool:GetDescendants() do
		if d:IsA("BasePart") and d.Material == Enum.Material.Neon then
			table.insert(parts.neon, d)
		end
	end
	parts.rainbow = tool:GetAttribute("Rainbow") == true
	local orb = tool:FindFirstChild("Orb")
	parts.orbLight = orb and orb:FindFirstChildOfClass("PointLight")
	return parts
end

local function stateFor(char)
	local st = chars[char]
	if st then
		return st
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum then
		return nil
	end
	st = {
		char = char,
		hum = hum,
		joints = findJoints(char, hum),
		anims = {},
		firingUntil = 0,
		spinning = false,
		spin = { Drum = 0, Barrels = 0, Disco = 0 },
		speed = { Drum = 0, Barrels = 0 },
		pump = 0,
		hiddenUntil = 0,
		hidden = false,
		coilT = -10,
		orbFlare = -10,
		gripDirty = false,
		jointCheck = -10,
	}
	chars[char] = st
	return st
end

local function handOf(char)
	return char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm")
end

local function setHidden(st, hidden)
	if st.hidden == hidden or not st.tool then
		return
	end
	st.hidden = hidden
	for _, d in st.tool:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = if hidden then 1 else 0
		end
	end
end

local function onEvent(st, inst, name)
	local char = st.char
	local root = char:FindFirstChild("HumanoidRootPart")
	local hand = handOf(char)
	local def = inst.weapon and Config.Weapons[inst.weapon]
	local color = if def then def.Color else Config.Colors.Pink
	local mine = char == player.Character
	if name == "pump" and hand then
		Sound.at("Pump", hand.Position, if mine then 0.5 else 0.3, Sound.vary(1, 0.05), 90)
		FX.burst(hand.Position, Color3.fromRGB(255, 200, 80), 3, 6, { size = 0.25, life = 0.4, gravity = V(0, -30, 0) })
	elseif name == "slam" and root then
		local look = V(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
		look = if look.Magnitude > 0.01 then look.Unit else V(0, 0, -1)
		local ground = root.Position + look * 4.5 - V(0, st.hum.HipHeight + root.Size.Y / 2, 0)
		FX.slam(ground, 9, color)
	elseif name == "slash" and root then
		local cf = CFrame.lookAt(root.Position + V(0, 0.8, 0), root.Position + V(0, 0.8, 0) + root.CFrame.LookVector)
		FX.slash(cf, color, 7)
		Sound.at("Slash", root.Position, if mine then 0.55 else 0.35, Sound.vary(1, 0.08), 110)
	elseif name == "equip" and hand then
		FX.sparkleAt(hand.Position, color)
		if mine then
			local heavy = def and (def.Kind == "Explosive" or def.Anim == "minigun" or def.Anim == "rail" or def.Anim == "shotgun" or def.Anim == "sniper")
			Sound.play(if def and def.Kind == "Melee" then "Swing" elseif heavy then "EquipHeavy" else "Equip", 0.4, Sound.vary(1.1, 0.05))
		end
	elseif name == "catch" and hand then
		FX.sparkleAt(hand.Position, color)
		if mine then
			Sound.play("Pop", 0.35, 1.3)
		end
	end
end

----------------------------------------------------------------------
-- public
----------------------------------------------------------------------
function WeaponAnims.play(char, animName, weaponId)
	local def = ANIMS[animName]
	if not char or not def then
		return
	end
	local st = stateFor(char)
	if not st then
		return
	end
	local wdef = weaponId and Config.Weapons[weaponId]
	table.insert(st.anims, {
		name = animName,
		def = def,
		t0 = now(),
		r = math.random() * 2 - 1,
		fired = 0,
		weapon = weaponId,
		melee = wdef and wdef.Kind == "Melee",
	})
	-- never stack more than a few copies of the same rapid-fire animation
	if #st.anims > 6 then
		table.remove(st.anims, 1)
	end
end

-- one shot / swing of a weapon (local prediction or another player's shot)
function WeaponAnims.fire(char, weaponId)
	local def = Config.Weapons[weaponId]
	if not char or not def then
		return
	end
	local st = stateFor(char)
	if not st then
		return
	end
	WeaponAnims.play(char, def.Anim or "pistol", weaponId)
	st.firingUntil = now() + math.max(def.Cooldown * 1.6, 0.22)
	if def.Anim == "rail" or def.Anim == "sniper" then
		st.coilT = now()
	elseif def.Anim == "wand" then
		st.orbFlare = now()
	elseif def.Anim == "throw" then
		st.hiddenUntil = now() + (def.FlightTime or 0.9)
		task.delay(def.FlightTime or 0.9, function()
			if st.tool then
				WeaponAnims.play(char, "catch", weaponId)
			end
		end)
	end
end

function WeaponAnims.setSpinning(char, spinning)
	local st = char and stateFor(char)
	if st then
		st.spinning = spinning
	end
end

local function onToolEquipped(char, tool)
	local st = stateFor(char)
	if not st then
		return
	end
	st.tool = tool
	st.weaponId = tool:GetAttribute("WeaponId")
	st.toolParts = toolParts(tool)
	st.hold = HOLD[tool:GetAttribute("Anim") or ""]
	st.loop = LOOP[tool:GetAttribute("Anim") or ""]
	st.hidden = false
	st.hiddenUntil = 0
	WeaponAnims.play(char, "equip", st.weaponId)
end

local function onToolRemoved(char, tool)
	local st = chars[char]
	if not st or st.tool ~= tool then
		return
	end
	st.tool = nil
	st.toolParts = nil
	st.hold = nil
	st.loop = nil
	st.spinning = false
	for i = #st.anims, 1, -1 do
		if st.anims[i].name ~= "equip" then
			table.remove(st.anims, i)
		end
	end
end

local function hookCharacter(char)
	char.ChildAdded:Connect(function(child)
		if child:IsA("Tool") and child:GetAttribute("WeaponId") then
			task.defer(onToolEquipped, char, child)
		end
	end)
	char.ChildRemoved:Connect(function(child)
		if child:IsA("Tool") then
			onToolRemoved(char, child)
		end
	end)
	for _, child in char:GetChildren() do
		if child:IsA("Tool") and child:GetAttribute("WeaponId") then
			task.defer(onToolEquipped, char, child)
		end
	end
end

local function hookPlayer(p)
	p.CharacterAdded:Connect(hookCharacter)
	if p.Character then
		hookCharacter(p.Character)
	end
end

----------------------------------------------------------------------
-- per frame
----------------------------------------------------------------------
local function addInto(total, add)
	for name, v in add do
		total[name] = (total[name] or ZERO) + v
	end
end

local function updateTool(st, t, dt, firing)
	local parts = st.toolParts
	if not parts then
		return
	end
	local m = parts.motors
	if m.Drum then
		local target = if firing then 18 else 0
		st.speed.Drum += (target - st.speed.Drum) * (1 - exp(-dt * 6))
		st.spin.Drum += st.speed.Drum * dt
		m.Drum.Transform = CFrame.Angles(st.spin.Drum, 0, 0)
	end
	if m.Barrels then
		local target = if st.spinning or firing then 32 else 0
		st.speed.Barrels += (target - st.speed.Barrels) * (1 - exp(-dt * (if target > 0 then 4 else 2)))
		st.spin.Barrels += st.speed.Barrels * dt
		m.Barrels.Transform = CFrame.Angles(st.spin.Barrels, 0, 0)
		if parts.ring then
			local hue = (t * (0.3 + st.speed.Barrels * 0.03)) % 1
			parts.ring.Color = Color3.fromHSV(hue, 0.6, 1)
		end
	end
	if m.Disco then
		st.spin.Disco += (1.5 + st.speed.Barrels * 0.12) * dt
		m.Disco.Transform = CFrame.Angles(0, st.spin.Disco, 0)
	end
	if m.Pump then
		m.Pump.Transform = CFrame.new(0, 0, st.pump * 0.38)
	end
	if m.Orb then
		local flare = kick(t - st.orbFlare, 0.03, 0.35)
		m.Orb.Transform = CFrame.new(0, sin(t * 3) * 0.07 + flare * 0.15, 0) * CFrame.Angles(0, t * 1.5 + flare * 4, 0)
		if parts.orbLight then
			parts.orbLight.Brightness = 2 + flare * 6
			parts.orbLight.Range = 7 + flare * 8
		end
	end
	if parts.rainbow then
		for i, p in parts.neon do
			p.Color = Color3.fromHSV((t * 0.35 + i * 0.09) % 1, 0.7, 1)
		end
	end
	if #parts.coils > 0 then
		local since = t - st.coilT
		for i, coil in parts.coils do
			coil.Transparency = if since < 0.2 + i * 0.25 then 0.75 else 0
		end
	end
end

local function step(dt)
	local t = now()
	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero
	for char, st in chars do
		if not char.Parent or not st.hum.Parent then
			chars[char] = nil
			continue
		end
		local root = char:FindFirstChild("HumanoidRootPart")
		if not root or (root.Position - camPos).Magnitude > CULL then
			continue
		end
		local total = {}
		local grip = CFrame.identity
		local trailOn = false
		st.pump = 0
		local firing = t < st.firingUntil
		if st.hold and st.hum.Health > 0 then
			addInto(total, st.hold)
			-- gentle breathing sway so a held weapon never looks frozen
			addInto(total, { RShoulder = V(sin(t * 1.7) * 0.025, 0, 0), Waist = V(0, sin(t * 1.1) * 0.02, 0) })
		end
		if st.loop and (firing or st.spinning) then
			addInto(total, st.loop(t))
		end
		for i = #st.anims, 1, -1 do
			local inst = st.anims[i]
			local at = t - inst.t0
			local def = inst.def
			if at > def.dur then
				table.remove(st.anims, i)
				continue
			end
			if def.events then
				while inst.fired < #def.events and at >= def.events[inst.fired + 1][1] do
					inst.fired += 1
					onEvent(st, inst, def.events[inst.fired][2])
				end
			end
			local angles, g, pump = def.f(at, inst)
			if angles then
				addInto(total, angles)
			end
			if g then
				grip *= g
			end
			if pump then
				st.pump = math.max(st.pump, pump)
			end
			if def.trail and at >= def.trail[1] and at <= def.trail[2] then
				trailOn = true
			end
		end
		if not jointsValid(st) and t - st.jointCheck > 0.5 then
			st.jointCheck = t
			st.joints = findJoints(char, st.hum)
		end
		for name, j in st.joints do
			applyJoint(j, total[name] or ZERO)
		end
		-- weapon grip (recoil kick, twirls, swing tilt)
		local tool = st.tool
		local hand = handOf(char)
		local rightGrip = hand and hand:FindFirstChild("RightGrip")
		if tool and rightGrip and rightGrip:IsA("Weld") then
			if grip ~= CFrame.identity then
				rightGrip.C1 = tool.Grip * grip
				st.gripDirty = true
			elseif st.gripDirty then
				rightGrip.C1 = tool.Grip
				st.gripDirty = false
			end
		end
		if tool then
			setHidden(st, t < st.hiddenUntil)
			if st.toolParts and st.toolParts.trail then
				st.toolParts.trail.Enabled = trailOn
			end
			updateTool(st, t, dt, firing)
		end
	end
end

function WeaponAnims.init()
	for _, p in Players:GetPlayers() do
		hookPlayer(p)
	end
	Players.PlayerAdded:Connect(hookPlayer)
	RunService.PreSimulation:Connect(step)
	if RunService:IsStudio() then
		-- Studio-only peek at the animation state (used by playtest tooling)
		local fn = Instance.new("BindableFunction")
		fn.Name = "PTB_WeaponAnimsDebug"
		fn.OnInvoke = function()
			local out = {}
			for char, st in chars do
				local names = {}
				for n, j in st.joints do
					local ok = j.motor.Parent ~= nil and j.motor.Parent.Parent == char
					table.insert(names, n .. (if ok then "" else "(stale)"))
				end
				table.insert(
					out,
					string.format(
						"%s tool=%s hold=%s anims=%d joints=%s",
						char.Name,
						tostring(st.tool),
						tostring(st.hold ~= nil),
						#st.anims,
						table.concat(names, ",")
					)
				)
			end
			return table.concat(out, "\n")
		end
		fn.Parent = ReplicatedStorage
	end
end

return WeaponAnims
