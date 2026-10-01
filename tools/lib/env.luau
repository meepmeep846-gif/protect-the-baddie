-- Runs the game's ModuleScripts inside Lune so the map builders can be executed outside Studio.
-- Provides a `require` that loads ModuleScript.Source, a `game` proxy with service shims, and
-- the few Instance methods Lune lacks (WaitForChild, model pivots, bounding boxes).
local roblox = require("@lune/roblox")
local luau = require("@lune/luau")

local Env = {}

local CFrame, Vector3 = roblox.CFrame, roblox.Vector3

local function baseParts(model)
	local out = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(out, d)
		end
	end
	return out
end

local function boundingBox(model)
	local parts = baseParts(model)
	if #parts == 0 then
		return CFrame.new(), Vector3.zero
	end
	local mn = Vector3.new(math.huge, math.huge, math.huge)
	local mx = -mn
	for _, p in parts do
		local cf, s = p.CFrame, p.Size / 2
		for _, sx in { -1, 1 } do
			for _, sy in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local w = cf * Vector3.new(s.X * sx, s.Y * sy, s.Z * sz)
					mn = Vector3.new(math.min(mn.X, w.X), math.min(mn.Y, w.Y), math.min(mn.Z, w.Z))
					mx = Vector3.new(math.max(mx.X, w.X), math.max(mx.Y, w.Y), math.max(mx.Z, w.Z))
				end
			end
		end
	end
	return CFrame.new((mn + mx) / 2), mx - mn
end

local pivots = setmetatable({}, { __mode = "k" })
local function getPivot(model)
	if model:IsA("BasePart") then
		return model.CFrame
	end
	local pp = model.PrimaryPart
	if pp then
		return pp.CFrame
	end
	if pivots[model] then
		return pivots[model]
	end
	local cf = boundingBox(model)
	return cf
end

local installed = false
function Env.install()
	if installed then
		return
	end
	installed = true
	roblox.implementMethod("Instance", "WaitForChild", function(self, name)
		local c = self:FindFirstChild(name)
		if not c then
			error("WaitForChild: " .. self:GetFullName() .. " has no child " .. tostring(name))
		end
		return c
	end)
	roblox.implementMethod("Model", "GetPivot", getPivot)
	roblox.implementMethod("BasePart", "GetPivot", getPivot)
	roblox.implementMethod("Model", "PivotTo", function(self, target)
		local delta = target * getPivot(self):Inverse()
		for _, p in baseParts(self) do
			p.CFrame = delta * p.CFrame
		end
		if not self.PrimaryPart then
			pivots[self] = target
		end
	end)
	roblox.implementMethod("BasePart", "PivotTo", function(self, target)
		self.CFrame = target
	end)
	roblox.implementMethod("Model", "GetBoundingBox", boundingBox)
	roblox.implementMethod("Model", "GetExtentsSize", function(self)
		local _, s = boundingBox(self)
		return s
	end)
	roblox.implementMethod("Model", "ScaleTo", function() end)
	roblox.implementProperty("BasePart", "Position", function(self)
		return self.CFrame.Position
	end, function(self, v)
		self.CFrame = self.CFrame.Rotation + v
	end)
	roblox.implementProperty("BasePart", "Orientation", function(self)
		local x, y, z = self.CFrame:ToOrientation()
		return Vector3.new(math.deg(x), math.deg(y), math.deg(z))
	end, function(self, v)
		self.CFrame = CFrame.new(self.CFrame.Position) * CFrame.fromOrientation(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
	end)
	roblox.implementProperty("BasePart", "Rotation", function(self)
		local x, y, z = self.CFrame:ToEulerAnglesXYZ()
		return Vector3.new(math.deg(x), math.deg(y), math.deg(z))
	end, function(self, v)
		self.CFrame = CFrame.new(self.CFrame.Position) * CFrame.Angles(math.rad(v.X), math.rad(v.Y), math.rad(v.Z))
	end)
end

-- Studio converts `Font = Enum.Font.X` into a FontFace; Lune stores the raw EnumItem, which
-- can't be serialized. Normalize before writing the place.
function Env.normalize(root)
	local fixed = 0
	for _, d in root:GetDescendants() do
		if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
			local ok, v = pcall(function()
				return d.Font
			end)
			if ok and typeof(v) == "EnumItem" then
				d.FontFace = roblox.Font.fromEnum(v)
				fixed += 1
			end
		end
	end
	return fixed
end

-- Lune 0.10.5's CFrame.lookAt mirrors the Z axis (lookAt(0, (0,0,-5)) faces +Z), so sandboxed
-- code gets a CFrame table with a correct lookAt built on fromMatrix (which Lune gets right).
local function lookAt(at, target, up)
	up = up or Vector3.new(0, 1, 0)
	local look = target - at
	if look.Magnitude < 1e-9 then
		return CFrame.new(at)
	end
	look = look.Unit
	local right = look:Cross(up)
	if right.Magnitude < 1e-6 then
		right = Vector3.new(1, 0, 0)
	end
	right = right.Unit
	return CFrame.fromMatrix(at, right, right:Cross(look), -look)
end
Env.lookAt = lookAt
Env.CFrame = setmetatable({ lookAt = lookAt }, { __index = CFrame })

-- builds a sandbox for one DataModel. Returns `requireModule(moduleScript)`.
-- `extra` overrides sandbox globals (e.g. a simulated `task` / `os` for tools/simai.luau).
function Env.new(game, extra)
	Env.install()
	local services = {}
	local collection = {
		AddTag = function(_, inst, tag)
			inst:AddTag(tag)
		end,
		RemoveTag = function(_, inst, tag)
			inst:RemoveTag(tag)
		end,
		HasTag = function(_, inst, tag)
			return inst:HasTag(tag)
		end,
		GetTagged = function(_, tag)
			local out = {}
			for _, d in game:GetDescendants() do
				if d:HasTag(tag) then
					table.insert(out, d)
				end
			end
			return out
		end,
	}
	local signal = { Connect = function() return { Disconnect = function() end } end, Wait = function() end }
	services.CollectionService = collection
	services.PhysicsService = {
		RegisterCollisionGroup = function() end,
		CollisionGroupSetCollidable = function() end,
		IsCollisionGroupRegistered = function() return true end,
	}
	services.RunService = {
		IsServer = function() return true end,
		IsClient = function() return false end,
		IsStudio = function() return false end,
		Heartbeat = signal,
		RenderStepped = signal,
		Stepped = signal,
	}
	services.Players = { GetPlayers = function() return {} end, PlayerAdded = signal, PlayerRemoving = signal, LocalPlayer = nil }
	local store = setmetatable({}, { __index = function() return function() end end })
	services.DataStoreService = {
		GetDataStore = function() return store end,
		GetOrderedDataStore = function() return store end,
	}
	services.MarketplaceService = setmetatable({ PromptProductPurchaseFinished = signal, PromptGamePassPurchaseFinished = signal }, { __index = function() return function() end end })
	services.TeleportService = setmetatable({}, { __index = function() return function() end end })
	services.HttpService = { JSONEncode = function() return "{}" end, JSONDecode = function() return {} end, GenerateGUID = function() return "guid" end }

	local gameProxy = setmetatable({
		GetService = function(_, name)
			if services[name] then
				return services[name]
			end
			return game:GetService(name)
		end,
		FindService = function(_, name)
			return services[name] or game:FindService(name)
		end,
	}, {
		__index = function(_, k)
			local ok, v = pcall(function()
				return game[k]
			end)
			if ok and v ~= nil then
				return v
			end
			return game:FindFirstChild(k)
		end,
	})

	local cache = {}
	local requireModule
	local baseEnv = {
		game = gameProxy,
		workspace = game:GetService("Workspace"),
		Workspace = game:GetService("Workspace"),
		Instance = roblox.Instance,
		Vector3 = roblox.Vector3,
		Vector2 = roblox.Vector2,
		CFrame = Env.CFrame,
		Color3 = roblox.Color3,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		NumberSequence = roblox.NumberSequence,
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		UDim = roblox.UDim,
		UDim2 = roblox.UDim2,
		Enum = roblox.Enum,
		BrickColor = roblox.BrickColor,
		Rect = roblox.Rect,
		Ray = roblox.Ray,
		Region3 = roblox.Region3,
		Font = roblox.Font,
		PhysicalProperties = roblox.PhysicalProperties,
		Faces = roblox.Faces,
		Axes = roblox.Axes,
		-- physics queries can't run here; scripts may still build their params at load time
		RaycastParams = { new = function() return {} end },
		OverlapParams = { new = function() return {} end },
		TweenInfo = { new = function(...) return { ... } end },
		warn = function(...)
			print("[warn]", ...)
		end,
		tick = os.clock,
		time = os.clock,
		task = {
			wait = function() end,
			spawn = function(f, ...) f(...) end,
			defer = function(f, ...) f(...) end,
			delay = function() end,
		},
	}
	for k, v in extra or {} do
		baseEnv[k] = v
	end
	requireModule = function(module)
		if cache[module] ~= nil then
			return cache[module]
		end
		assert(module:IsA("ModuleScript"), "require target is not a ModuleScript: " .. tostring(module))
		local env = { script = module, require = requireModule }
		for k, v in baseEnv do
			env[k] = v
		end
		local source = module.Source
		-- Lune can't derive BasePart.Position from CFrame; rewrite the few reads builders do
		source = string.gsub(source, "root%.Position", "root.CFrame.Position")
		source = string.gsub(source, "or d%.Position", "or d.CFrame.Position")
		local fn = luau.load(source, { debugName = module:GetFullName(), environment = env, injectGlobals = true })
		local result = fn()
		cache[module] = result
		return result
	end
	return requireModule
end

return Env
