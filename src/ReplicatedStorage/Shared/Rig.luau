-- Rig: builder for procedural, animatable models made of Parts.
-- Visible parts are welded to invisible "bones"; bones are joined with Motor6Ds, so the
-- client can animate any limb with Motor6D.Transform (see client Animator).
-- Conventions: models face -Z, y = 0 is the ground, positions are given at scale 1.
local Rig = {}
Rig.__index = Rig

Rig.ROT_Z_AXIS = CFrame.Angles(0, math.rad(90), 0) -- cylinder axis along Z
Rig.ROT_Y_AXIS = CFrame.Angles(0, 0, math.rad(90)) -- cylinder axis along Y (upright)

local function smooth(p)
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
end

function Rig.new(name, scale, anchored)
	local self = setmetatable({}, Rig)
	self.model = Instance.new("Model")
	self.model.Name = name
	self.scale = scale or 1
	self.anchored = anchored == true
	self.root = nil
	self.hip = 0
	self.bones = {}
	self.model:SetAttribute("Scale", self.scale)
	return self
end

-- the physics root. `hip` = gap between the ground and the root's bottom face.
function Rig:setRoot(size, hip, name)
	local s = self.scale
	local root = Instance.new("Part")
	root.Name = name or "HumanoidRootPart"
	root.Size = size * s
	root.Transparency = 1
	root.CanCollide = true
	root.CanTouch = false
	root.Anchored = self.anchored
	root.CFrame = CFrame.new(0, hip * s + root.Size.Y / 2, 0)
	smooth(root)
	root.Parent = self.model
	self.model.PrimaryPart = root
	self.root = root
	self.hip = hip * s
	self.model:SetAttribute("RootHeight", root.Position.Y)
	return root
end

-- an invisible bone at `pivot`, jointed to `parentName` (or the root) with a Motor6D named `name`
function Rig:bone(name, pivot, parentName)
	local s = self.scale
	local parentPart = if parentName then self.bones[parentName] else self.root
	assert(parentPart, "bone parent missing: " .. tostring(parentName))
	local b = Instance.new("Part")
	b.Name = name .. "Bone"
	b.Size = Vector3.new(0.2, 0.2, 0.2)
	b.Transparency = 1
	b.CanCollide = false
	b.CanTouch = false
	b.CanQuery = false
	b.Massless = true
	b.Anchored = false
	b.CFrame = CFrame.new(pivot * s)
	b.Parent = self.model
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = parentPart
	m.Part1 = b
	m.C0 = parentPart.CFrame:ToObjectSpace(b.CFrame)
	m.C1 = CFrame.identity
	m.Parent = parentPart
	self.bones[name] = b
	return b
end

-- a visible part. opts: bone, class, shape, rot, material, transparency, shadow, slot, acc, neon
function Rig:add(name, size, pos, color, opts)
	opts = opts or {}
	local s = self.scale
	local p = Instance.new(opts.class or "Part")
	p.Name = name
	if opts.shape and p:IsA("Part") then
		p.Shape = opts.shape
	end
	p.Size = size * s
	p.CFrame = CFrame.new(pos * s) * (opts.rot or CFrame.identity)
	p.Color = color
	p.Material = opts.material or Enum.Material.SmoothPlastic
	p.Transparency = opts.transparency or 0
	p.CanCollide = false
	p.CanTouch = false
	p.Massless = true
	p.Anchored = false
	p.CastShadow = opts.shadow ~= false
	smooth(p)
	if opts.slot then
		p:SetAttribute("Slot", opts.slot)
	end
	if opts.acc then
		p:SetAttribute("Acc", opts.acc)
		p:SetAttribute("BaseT", p.Transparency)
	end
	if opts.armor then
		p:SetAttribute("Armor", true)
	end
	p.Parent = self.model
	local anchor = if opts.bone then self.bones[opts.bone] else self.root
	assert(anchor, "part anchor missing for " .. name)
	local w = Instance.new("WeldConstraint")
	w.Part0 = anchor
	w.Part1 = p
	w.Parent = p
	return p
end

function Rig:humanoid()
	local hum = Instance.new("Humanoid")
	hum.RigType = Enum.HumanoidRigType.R15
	hum.HipHeight = self.hip
	hum.RequiresNeck = false
	hum.BreakJointsOnDeath = false
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum.AutoJumpEnabled = false
	hum.Parent = self.model
	for _, state in
		{
			Enum.HumanoidStateType.FallingDown,
			Enum.HumanoidStateType.Ragdoll,
			Enum.HumanoidStateType.Climbing,
			Enum.HumanoidStateType.Swimming,
			Enum.HumanoidStateType.Seated,
		}
	do
		hum:SetStateEnabled(state, false)
	end
	return hum
end

-- cartoon eyes on a flat front face at depth z (welded to `bone`)
function Rig:eyes(x, y, z, size, bone, pupilColor)
	local V = Vector3.new
	local white = Color3.new(1, 1, 1)
	self:add("EyeWhiteL", V(size, size, 0.08), V(-x, y, z), white, { bone = bone })
	self:add("EyeWhiteR", V(size, size, 0.08), V(x, y, z), white, { bone = bone })
	self:add("PupilL", V(size * 0.5, size * 0.5, 0.08), V(-x, y - size * 0.05, z - 0.05), pupilColor or Color3.fromRGB(20, 20, 20), { bone = bone })
	self:add("PupilR", V(size * 0.5, size * 0.5, 0.08), V(x, y - size * 0.05, z - 0.05), pupilColor or Color3.fromRGB(20, 20, 20), { bone = bone })
	self:add("ShineL", V(size * 0.18, size * 0.18, 0.04), V(-x - size * 0.12, y + size * 0.12, z - 0.1), white, { bone = bone, material = Enum.Material.Neon })
	self:add("ShineR", V(size * 0.18, size * 0.18, 0.04), V(x - size * 0.12, y + size * 0.12, z - 0.1), white, { bone = bone, material = Enum.Material.Neon })
end

return Rig
