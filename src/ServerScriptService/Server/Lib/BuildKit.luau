-- BuildKit: tiny helpers for building the world out of Parts (lobby + arenas).
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local K = {}

K.V = Vector3.new
K.rgb = Color3.fromRGB
K.C = Config.Colors
K.NEON = Enum.Material.Neon
K.CYL = Enum.PartType.Cylinder
K.BALL = Enum.PartType.Ball
K.ROT_UP = CFrame.Angles(0, 0, math.rad(90)) -- cylinder axis vertical
K.ROT_FWD = CFrame.Angles(0, math.rad(90), 0) -- cylinder axis along Z

local V = K.V
local C = K.C

-- opts: class, shape, transparency, canCollide, shadow, reflectance, tag, name
function K.part(parent, name, size, cf, color, material, opts)
	opts = opts or {}
	local p = Instance.new(opts.class or "Part")
	if opts.shape then
		p.Shape = opts.shape
	end
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Transparency = opts.transparency or 0
	p.Reflectance = opts.reflectance or 0
	p.CanCollide = opts.canCollide ~= false
	p.CastShadow = opts.shadow ~= false
	if opts.canCollide == false then
		p.CanTouch = opts.canTouch == true
		p.CanQuery = false
	end
	if opts.tag then
		CollectionService:AddTag(p, opts.tag)
	end
	p.Parent = parent
	return p
end

-- vertical cylinder sitting on y (top at y + height)
function K.disk(parent, name, radius, height, pos, color, material, opts)
	opts = opts or {}
	opts.shape = K.CYL
	return K.part(parent, name, V(height, radius * 2, radius * 2), CFrame.new(pos + V(0, height / 2, 0)) * K.ROT_UP, color, material, opts)
end

function K.ball(parent, name, diameter, pos, color, material, opts)
	local o = opts or {}
	o.shape = K.BALL
	return K.part(parent, name, V(diameter, diameter, diameter), CFrame.new(pos), color, material, o)
end

-- a beam-like part between two points
function K.beam(parent, name, a, b, thickness, color, material, opts)
	local len = (b - a).Magnitude
	return K.part(parent, name, V(thickness, thickness, len), CFrame.lookAt(a, b) * CFrame.new(0, 0, -len / 2), color, material, opts)
end

function K.model(parent, name)
	local m = Instance.new("Model")
	m.Name = name
	m.Parent = parent
	return m
end

function K.light(parent, color, range, brightness, kind)
	local l = Instance.new(kind or "PointLight")
	l.Color = color
	l.Range = range or 14
	l.Brightness = brightness or 1
	l.Parent = parent
	return l
end

function K.textLabel(parent, text, size, pos, color, font, strokeColor)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Size = size
	l.Position = pos or UDim2.new()
	l.Font = font or Enum.Font.FredokaOne
	l.Text = text
	l.TextScaled = true
	l.TextColor3 = color or C.White
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = strokeColor or C.Dark
	stroke.Parent = l
	l.Parent = parent
	return l
end

function K.surfaceGui(p, face, pps)
	local g = Instance.new("SurfaceGui")
	g.Face = face
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = pps or 20
	g.LightInfluence = 0
	g.Parent = p
	return g
end

function K.billboard(adornee, text, color, height, size, maxDistance)
	local g = Instance.new("BillboardGui")
	g.Size = size or UDim2.fromScale(12, 3.5)
	g.StudsOffsetWorldSpace = V(0, height or 6, 0)
	g.MaxDistance = maxDistance or 160
	g.LightInfluence = 0
	g.Adornee = adornee
	K.textLabel(g, text, UDim2.fromScale(1, 1), nil, color, Enum.Font.LuckiestGuy)
	g.Parent = adornee
	return g
end

-- a flat sign board with text on the given face
function K.sign(parent, name, size, cf, text, textColor, boardColor, face, glowColor)
	local board = K.part(parent, name, size, cf, boardColor or C.Dark)
	if glowColor then
		K.part(parent, name .. "Glow", size + V(0.6, 0.6, -size.Z * 0.5), cf * CFrame.new(0, 0, if face == Enum.NormalId.Front then size.Z * 0.3 else -size.Z * 0.3), glowColor, K.NEON)
	end
	local g = K.surfaceGui(board, face or Enum.NormalId.Front, 30)
	K.textLabel(g, text, UDim2.fromScale(0.94, 0.86), UDim2.fromScale(0.03, 0.07), textColor or C.Yellow, Enum.Font.LuckiestGuy)
	return board
end

function K.prompt(p, action, objectText, panel, attrs)
	local pr = Instance.new("ProximityPrompt")
	pr.ActionText = action
	pr.ObjectText = objectText
	pr.HoldDuration = 0
	pr.MaxActivationDistance = 14
	pr.RequiresLineOfSight = false
	pr.KeyboardKeyCode = Enum.KeyCode.F
	pr:SetAttribute("Panel", panel)
	for k, v in attrs or {} do
		pr:SetAttribute(k, v)
	end
	pr.Parent = p
	return pr
end

-- invisible trigger + prompt at a station
function K.station(parent, cf, action, objectText, panel, attrs)
	local trigger = K.part(parent, "PromptPart", V(4, 4, 4), cf, C.White, nil, { transparency = 1, canCollide = false })
	K.prompt(trigger, action, objectText, panel, attrs)
	return trigger
end

function K.ringWalls(parent, center, radius, height, thickness, segments, color, trimColor, visible, material)
	for i = 0, segments - 1 do
		local a = (i / segments) * math.pi * 2
		local pos = center + V(math.cos(a) * radius, height / 2, math.sin(a) * radius)
		local segLen = 2 * math.pi * radius / segments + 0.8
		local cf = CFrame.lookAt(pos, V(center.X, pos.Y, center.Z))
		K.part(parent, "Wall", V(segLen, height, thickness), cf, color, material or Enum.Material.SmoothPlastic, {
			transparency = if visible then 0 else 1,
			shadow = visible,
		})
		if trimColor then
			K.part(parent, "WallTrim", V(segLen, 0.6, thickness + 0.3), cf * CFrame.new(0, height / 2 + 0.3, 0), trimColor, K.NEON)
		end
	end
end

function K.lamp(parent, pos, color, height)
	height = height or 12
	K.part(parent, "LampPole", V(0.8, height, 0.8), CFrame.new(pos + V(0, height / 2, 0)), K.rgb(40, 30, 60), Enum.Material.Metal)
	K.part(parent, "LampCap", V(2, 0.4, 2), CFrame.new(pos + V(0, height + 0.2, 0)), K.rgb(40, 30, 60), Enum.Material.Metal)
	local bulb = K.ball(parent, "LampBulb", 2.4, pos + V(0, height + 1.4, 0), color, K.NEON)
	K.light(bulb, color, 22, 1.2)
	return bulb
end

function K.palm(parent, pos, lean, height)
	local trunkColor = K.rgb(150, 105, 60)
	local segs = height or 6
	local top = pos
	for i = 0, segs - 1 do
		local seg = pos + V(lean.X * i * i * 0.12, 1.5 + i * 2.8, lean.Z * i * i * 0.12)
		K.part(parent, "Trunk", V(1.5 - i * 0.08, 3, 1.5 - i * 0.08), CFrame.new(seg), trunkColor, Enum.Material.Wood)
		top = seg
	end
	top += V(0, 1.6, 0)
	for i = 0, 6 do
		local a = i / 7 * math.pi * 2
		local dir = V(math.cos(a), 0, math.sin(a))
		local cf = CFrame.lookAt(top + dir * 3, top + dir * 6 + V(0, -2.2, 0))
		K.part(parent, "Leaf", V(1.6, 0.25, 7), cf, K.rgb(60, 200, 90), Enum.Material.Grass, { canCollide = false })
	end
	K.ball(parent, "Coconut", 1, top + V(0.6, -0.8, 0.3), K.rgb(110, 70, 40))
end

-- round neon arch (portal ring) facing `cf.LookVector`
function K.arch(parent, centerCf, radius, segments, colorA, colorB, thickness)
	for i = 0, segments - 1 do
		local a = i / segments * math.pi * 2
		local cf = centerCf * CFrame.new(math.cos(a) * radius, math.sin(a) * radius, 0) * CFrame.Angles(0, 0, a + math.pi / 2)
		K.part(parent, "Ring", V(2 * math.pi * radius / segments + 0.3, thickness or 1.3, thickness or 1.3), cf, if i % 2 == 0 then colorA else colorB, K.NEON)
	end
end

function K.sparkles(parent, color, rate, size)
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(color, Color3.new(1, 1, 1))
	pe.LightEmission = 1
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size or 0.6), NumberSequenceKeypoint.new(1, 0) })
	pe.Lifetime = NumberRange.new(0.8, 1.6)
	pe.Speed = NumberRange.new(1, 3)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Rate = rate or 8
	pe.Parent = parent
	return pe
end

function K.tag(inst, tagName)
	CollectionService:AddTag(inst, tagName)
	return inst
end

-- point at `deg` degrees around `center` (0 = +X, 90 = +Z), `radius` out, `y` up
function K.polar(center, deg, radius, y)
	local a = math.rad(deg)
	return center + V(math.cos(a) * radius, y or 0, math.sin(a) * radius)
end

-- a walkable ramp from the ground up to `top` (the middle of the platform edge it meets),
-- running `length` studs along flat `downhill` (pointing away from the platform)
function K.ramp(parent, name, top, downhill, length, width, color, material, opts)
	local h = top.Y
	local d = V(downhill.X, 0, downhill.Z).Unit
	local center = V(top.X, h / 2, top.Z) + d * (length / 2)
	local o = opts or {}
	o.class = "WedgePart"
	-- a WedgePart is tall at local +Z and slopes down toward its LookVector (-Z)
	return K.part(parent, name, V(width, h, length), CFrame.lookAt(center, center + d), color, material, o)
end

-- invisible, query-less collider (boundaries, player-only barriers)
function K.blocker(parent, name, size, cf, group)
	local p = K.part(parent, name, size, cf, C.White, nil, { transparency = 1, shadow = false })
	p.CanQuery = false
	p.CanTouch = false
	if group then
		p.CollisionGroup = group
	end
	return p
end

-- a ring of wall segments at `radius` around `center` (segments stand on center.Y), with
-- openings: gaps = { [deg] = half width in studs }. opts: trim (neon cap colour), maxSeg,
-- invisible, group, canCollide, name
function K.arcWall(parent, name, center, radius, height, thickness, gaps, color, material, opts)
	opts = opts or {}
	local maxSeg = opts.maxSeg or 16
	local cuts = {}
	for deg, half in gaps or {} do
		local w = math.deg(math.asin(math.clamp((half + thickness / 2) / radius, 0, 1)))
		table.insert(cuts, { a = deg % 360, w = w })
	end
	table.sort(cuts, function(x, y)
		return x.a < y.a
	end)
	local arcs = {}
	if #cuts == 0 then
		table.insert(arcs, { 0, 360 })
	else
		for i, c in cuts do
			local nextCut = cuts[i % #cuts + 1]
			local from = c.a + c.w
			local to = nextCut.a - nextCut.w
			if i == #cuts then
				to += 360
			end
			if to - from > 0.5 then
				table.insert(arcs, { from, to })
			end
		end
	end
	local parts = {}
	for _, arc in arcs do
		local span = arc[2] - arc[1]
		local n = math.max(1, math.ceil(math.rad(span) * radius / maxSeg))
		local step = span / n
		for k = 0, n - 1 do
			local a0 = arc[1] + k * step
			local mid = a0 + step / 2
			local chord = 2 * radius * math.sin(math.rad(step) / 2)
			local pos = K.polar(center, mid, radius, height / 2)
			local cf = CFrame.lookAt(pos, V(center.X, pos.Y, center.Z))
			-- segments overlap a little on the outside so the ring reads as one wall
			local len = chord + (if n > 1 or #cuts == 0 then thickness * 0.55 else 0)
			local p
			if opts.invisible then
				p = K.blocker(parent, name, V(len, height, thickness), cf, opts.group)
			else
				p = K.part(parent, name, V(len, height, thickness), cf, color, material, { canCollide = opts.canCollide })
				if opts.trim then
					K.part(parent, name .. "Trim", V(len, 0.5, thickness + 0.3), cf * CFrame.new(0, height / 2 + 0.25, 0), opts.trim, K.NEON, { canCollide = false, shadow = false })
				end
			end
			table.insert(parts, p)
		end
	end
	return parts
end

return K
