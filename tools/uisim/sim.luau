--!nocheck
-- uisim: a headless Roblox *client* simulator for smoke-testing UI code on Lune.
--
-- It is not Roblox. It gives the game's client scripts a DataModel built from src/, a
-- virtual clock (task.*, os.clock, RenderStepped), signals, fake services and remotes, and
-- an approximate layout engine (AbsoluteSize/AbsolutePosition incl. UIScale, UIPadding,
-- UIListLayout, UIGridLayout, aspect/size constraints). Property names and value types are
-- validated by Lune's real Instance implementation; events and methods come from the API
-- dump. Anything the harness does not model raises a "UISIM:" error instead of passing silently.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local Sim = {}

local API = nil
local SRC = nil

----------------------------------------------------------------------
-- datatypes + canonical enums
----------------------------------------------------------------------
local UDim2, UDim, Vector2, Vector3, Color3, CFrame = roblox.UDim2, roblox.UDim, roblox.Vector2, roblox.Vector3, roblox.Color3, roblox.CFrame
local luneTypeof = typeof

local enumCache = {}
local EnumProxy
local function canonicalEnumItem(item)
	-- tostring: "Enum.KeyCode.Q"
	local s = tostring(item)
	local enumName, itemName = string.match(s, "^Enum%.([%w_]+)%.([%w_]+)$")
	if not enumName then
		return item
	end
	return EnumProxy[enumName][itemName]
end

local enumTypeProxies = {}
EnumProxy = setmetatable({}, {
	__index = function(_, enumName)
		if enumTypeProxies[enumName] then
			return enumTypeProxies[enumName]
		end
		local real = roblox.Enum[enumName]
		local items = {}
		local proxy = setmetatable({}, {
			__index = function(_, key)
				if key == "GetEnumItems" then
					return function()
						local out = {}
						for _, it in real:GetEnumItems() do
							table.insert(out, canonicalEnumItem(it))
						end
						return out
					end
				elseif key == "FromName" then
					return function(_, name)
						return items[name] or (pcall(function()
							return real[name]
						end) and canonicalEnumItem(real[name]) or nil)
					end
				elseif key == "FromValue" then
					return function(_, value)
						for _, it in real:GetEnumItems() do
							if it.Value == value then
								return canonicalEnumItem(it)
							end
						end
						return nil
					end
				end
				if items[key] == nil then
					local ok, it = pcall(function()
						return real[key]
					end)
					if not ok or it == nil then
						error(`{key} is not a valid member of "Enum.{enumName}"`, 2)
					end
					items[key] = it
				end
				return items[key]
			end,
			__tostring = function()
				return "Enum." .. enumName
			end,
		})
		enumTypeProxies[enumName] = proxy
		enumCache[enumName] = items
		return proxy
	end,
})

local TweenInfo = {}
TweenInfo.__index = TweenInfo
function TweenInfo.new(time, style, dir, repeatCount, reverses, delayTime)
	return setmetatable({
		Time = time or 1,
		EasingStyle = style or EnumProxy.EasingStyle.Quad,
		EasingDirection = dir or EnumProxy.EasingDirection.Out,
		RepeatCount = repeatCount or 0,
		Reverses = reverses or false,
		DelayTime = delayTime or 0,
	}, TweenInfo)
end

local RaycastParams = {}
function RaycastParams.new()
	return { FilterType = EnumProxy.RaycastFilterType.Exclude, FilterDescendantsInstances = {}, IgnoreWater = false, CollisionGroup = "Default", RespectCanCollide = false }
end
local OverlapParams = {}
function OverlapParams.new()
	return { FilterType = EnumProxy.RaycastFilterType.Exclude, FilterDescendantsInstances = {}, MaxParts = 0 }
end

local RandomT = {}
RandomT.__index = RandomT
function RandomT.new(seed)
	return setmetatable({ seed = seed or 1 }, RandomT)
end
function RandomT:NextNumber(a, b)
	a, b = a or 0, b or 1
	return a + math.random() * (b - a)
end
function RandomT:NextInteger(a, b)
	return math.random(a, b)
end
function RandomT:NextUnitVector()
	return Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5).Unit
end
function RandomT:Shuffle(t)
	for i = #t, 2, -1 do
		local j = math.random(i)
		t[i], t[j] = t[j], t[i]
	end
end
function RandomT:Clone()
	return RandomT.new(self.seed)
end

----------------------------------------------------------------------
-- scheduler (virtual time)
----------------------------------------------------------------------
local clock = 0
local queue = {}
local seq = 0
local cancelled = setmetatable({}, { __mode = "k" })
local errors = {}
local warnings = {}
local errorSeen = {}

local function recordError(msg)
	local key = string.sub(tostring(msg), 1, 300)
	if errorSeen[key] then
		errorSeen[key] += 1
		return
	end
	errorSeen[key] = 1
	table.insert(errors, msg)
end

local function resume(co, ...)
	if cancelled[co] then
		return
	end
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		recordError(debug.traceback(co, tostring(err)))
	end
end

local function schedule(t, co, args, isWait, start)
	seq += 1
	table.insert(queue, { t = t, co = co, args = args, seq = seq, wait = isWait, start = start })
end

local task = {}
function task.spawn(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	resume(co, ...)
	return co
end
function task.defer(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	schedule(clock, co, table.pack(...))
	return co
end
function task.delay(t, f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	schedule(clock + (t or 0), co, table.pack(...))
	return co
end
function task.wait(t)
	t = math.max(tonumber(t) or 0, 1 / 60)
	local co = coroutine.running()
	local start = clock
	schedule(clock + t, co, nil, true, start)
	return coroutine.yield()
end
function task.cancel(co)
	cancelled[co] = true
end
function task.synchronize() end
function task.desynchronize() end

local function runDue()
	while true do
		local best = nil
		for i, e in queue do
			if e.t <= clock + 1e-9 then
				if not best or e.t < queue[best].t or (e.t == queue[best].t and e.seq < queue[best].seq) then
					best = i
				end
			end
		end
		if not best then
			return
		end
		local e = table.remove(queue, best)
		if coroutine.status(e.co) == "suspended" and not cancelled[e.co] then
			if e.wait then
				resume(e.co, clock - e.start)
			elseif e.args then
				resume(e.co, table.unpack(e.args, 1, e.args.n))
			else
				resume(e.co)
			end
		end
	end
end

----------------------------------------------------------------------
-- signals
----------------------------------------------------------------------
local Connection = {}
Connection.__index = Connection
function Connection:Disconnect()
	self.Connected = false
end
Connection.disconnect = Connection.Disconnect

local Signal = {}
Signal.__index = Signal
local allSignals = setmetatable({}, { __mode = "k" })
function Signal.new(name)
	local s = setmetatable({ name = name, conns = {}, waiting = {} }, Signal)
	allSignals[s] = true
	return s
end
function Signal:Connect(fn)
	assert(type(fn) == "function", "Attempt to connect failed: Passed value is not a function")
	local c = setmetatable({ Connected = true, fn = fn, signal = self }, Connection)
	table.insert(self.conns, c)
	return c
end
Signal.connect = Signal.Connect
Signal.ConnectParallel = Signal.Connect
function Signal:Once(fn)
	local c
	c = self:Connect(function(...)
		c:Disconnect()
		fn(...)
	end)
	return c
end
local blocked = setmetatable({}, { __mode = "k" })
function Signal:Wait()
	local co = coroutine.running()
	table.insert(self.waiting, co)
	if self.name ~= "RenderStepped" and self.name ~= "Heartbeat" and self.name ~= "Stepped" and self.name ~= "PreRender" then
		blocked[co] = debug.traceback("Signal:Wait on " .. tostring(self.name), 2)
	end
	return coroutine.yield()
end
function Signal:Fire(...)
	local live = {}
	for _, c in self.conns do
		if c.Connected then
			table.insert(live, c)
		end
	end
	self.conns = live
	for _, c in table.clone(live) do
		if c.Connected then
			task.spawn(c.fn, ...)
		end
	end
	local waiting = self.waiting
	self.waiting = {}
	for _, co in waiting do
		resume(co, ...)
	end
end
function Signal:DisconnectAll()
	for _, c in self.conns do
		c.Connected = false
	end
	self.conns = {}
end
function Signal:count()
	local n = 0
	for _, c in self.conns do
		if c.Connected then
			n += 1
		end
	end
	return n
end
Sim.Signal = Signal

----------------------------------------------------------------------
-- instances
----------------------------------------------------------------------
local data = setmetatable({}, { __mode = "k" }) -- proxy -> record
local InstMeta = {}
local nextId = 0
local layoutVersion = 0
local destroyedCount = 0

local classCache = {}
local function classInfo(class)
	local info = classCache[class]
	if info then
		return info
	end
	info = { props = {}, events = {}, methods = {}, callbacks = {}, chain = {} }
	local c = class
	while c and c ~= "" and API[c] do
		table.insert(info.chain, c)
		for _, p in API[c].p do
			info.props[p] = true
		end
		for _, e in API[c].e do
			info.events[e] = true
		end
		for _, m in API[c].m do
			info.methods[m] = true
		end
		for _, cb in API[c].c do
			info.callbacks[cb] = true
		end
		for _, r in API[c].r or {} do
			info.readonly = info.readonly or {}
			info.readonly[r] = true
		end
		for _, r in API[c].f or {} do
			info.refs = info.refs or {}
			info.refs[r] = true
		end
		c = API[c].s
	end
	classCache[class] = info
	return info
end

local function isInstance(v)
	return type(v) == "table" and data[v] ~= nil
end
Sim.isInstance = isInstance

local function isA(p, class)
	for _, c in classInfo(data[p].class).chain do
		if c == class then
			return true
		end
	end
	return false
end

local function fullName(p)
	local parts = {}
	local cur = p
	while cur and data[cur] do
		local r = data[cur]
		if r.class == "DataModel" then
			break
		end
		table.insert(parts, 1, r.name)
		cur = r.parent
	end
	return table.concat(parts, ".")
end

local function getSignal(p, key)
	local rec = data[p]
	rec.signals[key] = rec.signals[key] or Signal.new(key)
	return rec.signals[key]
end

local function fireEvent(p, key, ...)
	local rec = data[p]
	local s = rec and rec.signals[key]
	if s then
		s:Fire(...)
	end
end

local readProp

local function propChanged(p, key)
	layoutVersion += 1
	local rec = data[p]
	local s = rec.propSignals[key]
	if s then
		s:Fire()
	end
	if key == "Health" and rec.class == "Humanoid" then
		fireEvent(p, "HealthChanged", readProp(p, "Health"))
	end
	if key == "Value" and isA(p, "ValueBase") then
		-- Value objects pass the new value to Changed, not the property name
		fireEvent(p, "Changed", p.Value)
	else
		fireEvent(p, "Changed", key)
	end
end

local newInstance

local function makeRecord(class, real)
	nextId += 1
	return {
		id = nextId,
		class = class,
		real = real,
		name = class,
		parent = nil,
		children = {},
		extra = {},
		signals = {},
		propSignals = {},
		attrSignals = {},
		destroyed = false,
		waiters = {},
	}
end

newInstance = function(class, parent)
	if not API[class] then
		error(`Unable to create an Instance of type "{class}"`, 2)
	end
	local ok, real = pcall(roblox.Instance.new, class)
	if not ok then
		-- class newer than Lune's reflection database: model it with a base class store
		real = nil
	end
	local p = setmetatable({}, InstMeta)
	data[p] = makeRecord(class, real)
	if real then
		data[p].name = real.Name
	end
	if parent then
		p.Parent = parent
	end
	return p
end

local function setParent(p, newParent)
	local rec = data[p]
	if rec.destroyed then
		error(`The Parent property of {rec.name} is locked, current parent: NULL, new parent {if newParent then data[newParent].name else "NULL"}`, 3)
	end
	if newParent ~= nil and not isInstance(newParent) then
		error("Parent must be an Instance", 3)
	end
	if newParent == rec.parent then
		return
	end
	local cur = newParent
	while cur do
		if cur == p then
			error("Attempt to set parent of " .. rec.name .. " to " .. data[newParent].name .. " would result in circular reference", 3)
		end
		cur = data[cur].parent
	end
	local old = rec.parent
	if old then
		local siblings = data[old].children
		local i = table.find(siblings, p)
		if i then
			table.remove(siblings, i)
		end
	end
	rec.parent = newParent
	layoutVersion += 1
	if old then
		fireEvent(old, "ChildRemoved", p)
		local a = old
		while a do
			fireEvent(a, "DescendantRemoving", p)
			a = data[a].parent
		end
	end
	if newParent then
		table.insert(data[newParent].children, p)
		fireEvent(newParent, "ChildAdded", p)
		local a = newParent
		while a do
			fireEvent(a, "DescendantAdded", p)
			a = data[a].parent
		end
		local w = data[newParent].waiters[rec.name]
		if w then
			data[newParent].waiters[rec.name] = nil
			for _, co in w do
				resume(co, p)
			end
		end
	end
	local function ancestry(x)
		fireEvent(x, "AncestryChanged", p, newParent)
		for _, c in data[x].children do
			ancestry(c)
		end
	end
	ancestry(p)
	local ps = rec.propSignals.Parent
	if ps then
		ps:Fire()
	end
end

local function destroy(p)
	local rec = data[p]
	if rec.destroyed then
		return
	end
	fireEvent(p, "Destroying")
	for _, c in table.clone(rec.children) do
		destroy(c)
	end
	if rec.parent then
		setParent(p, nil)
	end
	rec.destroyed = true
	destroyedCount += 1
	for _, s in rec.signals do
		s:DisconnectAll()
	end
	for _, s in rec.propSignals do
		s:DisconnectAll()
	end
	for _, s in rec.attrSignals do
		s:DisconnectAll()
	end
end

-- property access on the backing Lune instance
local computed = {}
local overrides = {} -- [class][method] = fn(self, ...)
local sourceOf = setmetatable({}, { __mode = "k" }) -- script proxy -> source path

readProp = function(p, key)
	local rec = data[p]
	if rec.extra[key] ~= nil then
		return rec.extra[key]
	end
	if not rec.real then
		return nil
	end
	local ok, v = pcall(function()
		return rec.real[key]
	end)
	if ok then
		if luneTypeof(v) == "EnumItem" then
			return canonicalEnumItem(v)
		end
		return v
	end
	return nil
end
Sim.readProp = readProp

local function writeProp(p, key, value)
	local rec = data[p]
	local info = classInfo(rec.class)
	if not info.props[key] then
		error(`{key} is not a valid member of {rec.class} "{fullName(p)}"`, 3)
	end
	if info.readonly and info.readonly[key] then
		error(`Unable to assign property {key}. Property is read only`, 3)
	end
	if isInstance(value) or (info.refs and info.refs[key]) then
		if value ~= nil and not isInstance(value) then
			error(`Unable to assign property {key}. Instance expected, got {luneTypeof(value)}`, 3)
		end
		rec.extra[key] = value
		propChanged(p, key)
		return
	end
	if type(value) == "table" then
		error(`Unable to assign property {key}. Got a table`, 3)
	end
	if rec.real then
		local ok, err = pcall(function()
			rec.real[key] = value
		end)
		if not ok then
			local msg = tostring(err)
			if string.find(msg, "not a valid member", 1, true) then
				rec.extra[key] = value -- newer API than Lune knows: keep it
			else
				error(`Unable to assign property {key} on {rec.class}: {string.match(msg, "[^\n]+")}`, 3)
			end
		else
			rec.extra[key] = nil
		end
	else
		rec.extra[key] = value
	end
	propChanged(p, key)
end

InstMeta.__index = function(p, key)
	local rec = data[p]
	if key == "Parent" then
		return rec.parent
	elseif key == "Name" then
		return rec.name
	elseif key == "ClassName" then
		return rec.class
	end
	local info = classInfo(rec.class)
	for _, c in info.chain do
		local o = overrides[c]
		if o and o[key] then
			return o[key]
		end
	end
	local base = overrides.Instance[key]
	if base then
		return base
	end
	if info.events[key] then
		return getSignal(p, key)
	end
	for _, c in info.chain do
		local f = computed[c] and computed[c][key]
		if f then
			return f(p)
		end
	end
	if info.props[key] then
		return readProp(p, key)
	end
	if info.methods[key] then
		return function()
			error(`UISIM: unimplemented method {rec.class}:{key}`, 2)
		end
	end
	for _, c in rec.children do
		if data[c].name == key then
			return c
		end
	end
	error(`{key} is not a valid member of {rec.class} "{fullName(p)}"`, 2)
end

InstMeta.__newindex = function(p, key, value)
	local rec = data[p]
	if key == "Parent" then
		setParent(p, value)
		return
	elseif key == "Name" then
		if type(value) ~= "string" and type(value) ~= "number" then
			error("Name must be a string", 2)
		end
		rec.name = tostring(value)
		if rec.real then
			rec.real.Name = rec.name
		end
		propChanged(p, "Name")
		return
	end
	local info = classInfo(rec.class)
	if info.callbacks[key] then
		rec.extra[key] = value
		return
	end
	if rec.destroyed and key ~= "Parent" then
		-- Roblox allows writing properties on destroyed instances; keep it quiet
	end
	writeProp(p, key, value)
end

InstMeta.__tostring = function(p)
	return data[p].name
end
InstMeta.__type = "Instance"

-- generic Instance methods
local I = {}
overrides.Instance = I

local function checkSelf(self, method)
	if not isInstance(self) then
		error(`Expected ':' not '.' calling member function {method}`, 3)
	end
end

function I.FindFirstChild(self, name, recursive)
	checkSelf(self, "FindFirstChild")
	for _, c in data[self].children do
		if data[c].name == name then
			return c
		end
	end
	if recursive then
		for _, c in data[self].children do
			local f = I.FindFirstChild(c, name, true)
			if f then
				return f
			end
		end
	end
	return nil
end
function I.FindFirstChildOfClass(self, class)
	checkSelf(self, "FindFirstChildOfClass")
	for _, c in data[self].children do
		if data[c].class == class then
			return c
		end
	end
	return nil
end
function I.FindFirstChildWhichIsA(self, class, recursive)
	checkSelf(self, "FindFirstChildWhichIsA")
	for _, c in data[self].children do
		if isA(c, class) then
			return c
		end
	end
	if recursive then
		for _, c in data[self].children do
			local f = I.FindFirstChildWhichIsA(c, class, true)
			if f then
				return f
			end
		end
	end
	return nil
end
function I.FindFirstAncestor(self, name)
	local cur = data[self].parent
	while cur do
		if data[cur].name == name then
			return cur
		end
		cur = data[cur].parent
	end
	return nil
end
function I.FindFirstAncestorOfClass(self, class)
	local cur = data[self].parent
	while cur do
		if data[cur].class == class then
			return cur
		end
		cur = data[cur].parent
	end
	return nil
end
function I.FindFirstAncestorWhichIsA(self, class)
	local cur = data[self].parent
	while cur do
		if isA(cur, class) then
			return cur
		end
		cur = data[cur].parent
	end
	return nil
end
function I.GetChildren(self)
	checkSelf(self, "GetChildren")
	return table.clone(data[self].children)
end
function I.GetDescendants(self)
	local out = {}
	local function walk(x)
		for _, c in data[x].children do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(self)
	return out
end
function I.IsA(self, class)
	checkSelf(self, "IsA")
	return isA(self, class)
end
function I.IsDescendantOf(self, other)
	local cur = data[self].parent
	while cur do
		if cur == other then
			return true
		end
		cur = data[cur].parent
	end
	return false
end
function I.IsAncestorOf(self, other)
	return I.IsDescendantOf(other, self)
end
function I.Destroy(self)
	checkSelf(self, "Destroy")
	destroy(self)
end
function I.ClearAllChildren(self)
	for _, c in table.clone(data[self].children) do
		destroy(c)
	end
end
function I.Clone(self)
	local rec = data[self]
	local p = setmetatable({}, InstMeta)
	local real = rec.real and rec.real:Clone() or nil
	local r = makeRecord(rec.class, real)
	r.name = rec.name
	for k, v in rec.extra do
		r.extra[k] = v
	end
	data[p] = r
	sourceOf[p] = sourceOf[self]
	for _, c in rec.children do
		local cc = I.Clone(c)
		cc.Parent = p
	end
	return p
end
function I.WaitForChild(self, name, timeout)
	checkSelf(self, "WaitForChild")
	local found = I.FindFirstChild(self, name)
	if found then
		return found
	end
	local co = coroutine.running()
	local rec = data[self]
	rec.waiters[name] = rec.waiters[name] or {}
	table.insert(rec.waiters[name], co)
	if timeout then
		task.delay(timeout, function()
			local list = rec.waiters[name]
			local i = list and table.find(list, co)
			if i then
				table.remove(list, i)
				resume(co, nil)
			end
		end)
	end
	return coroutine.yield()
end
function I.GetAttribute(self, name)
	local rec = data[self]
	if rec.real then
		local v = rec.real:GetAttribute(name)
		if luneTypeof(v) == "EnumItem" then
			return canonicalEnumItem(v)
		end
		return v
	end
	rec.attrs = rec.attrs or {}
	return rec.attrs[name]
end
function I.SetAttribute(self, name, value)
	local rec = data[self]
	if isInstance(value) or type(value) == "table" or type(value) == "function" then
		error(`Attribute {name}: {type(value)} is not a supported attribute type`, 2)
	end
	local old = I.GetAttribute(self, name)
	if rec.real then
		rec.real:SetAttribute(name, value)
	else
		rec.attrs = rec.attrs or {}
		rec.attrs[name] = value
	end
	if old ~= value then
		local s = rec.attrSignals[name]
		if s then
			s:Fire()
		end
		fireEvent(self, "AttributeChanged", name)
	end
end
function I.GetAttributes(self)
	local rec = data[self]
	return if rec.real then rec.real:GetAttributes() else table.clone(rec.attrs or {})
end
function I.GetAttributeChangedSignal(self, name)
	local rec = data[self]
	rec.attrSignals[name] = rec.attrSignals[name] or Signal.new("Attr:" .. name)
	return rec.attrSignals[name]
end
function I.GetPropertyChangedSignal(self, name)
	local rec = data[self]
	local info = classInfo(rec.class)
	if not info.props[name] and name ~= "Parent" and name ~= "Name" then
		error(`{name} is not a valid property name.`, 2)
	end
	rec.propSignals[name] = rec.propSignals[name] or Signal.new("Prop:" .. name)
	return rec.propSignals[name]
end
function I.GetFullName(self)
	return fullName(self)
end
function I.AddTag(self, tag)
	local rec = data[self]
	rec.tags = rec.tags or {}
	rec.tags[tag] = true
	if Sim.onTagAdded then
		Sim.onTagAdded(self, tag)
	end
end
function I.RemoveTag(self, tag)
	local rec = data[self]
	if rec.tags then
		rec.tags[tag] = nil
	end
end
function I.HasTag(self, tag)
	local rec = data[self]
	return rec.tags ~= nil and rec.tags[tag] == true
end
function I.GetTags(self)
	local out = {}
	for t in data[self].tags or {} do
		table.insert(out, t)
	end
	return out
end
function I.GetActor()
	return nil
end
function I.GetDebugId(self)
	return tostring(data[self].id)
end

Sim.new = newInstance
Sim.data = data
Sim.overrides = overrides
Sim.computed = computed

----------------------------------------------------------------------
-- typeof / Instance global
----------------------------------------------------------------------
local function simTypeof(v)
	if isInstance(v) then
		return "Instance"
	end
	local mt = type(v) == "table" and getmetatable(v)
	if mt == Signal then
		return "RBXScriptSignal"
	elseif mt == Connection then
		return "RBXScriptConnection"
	elseif mt == TweenInfo then
		return "TweenInfo"
	elseif mt == RandomT then
		return "Random"
	end
	if v == EnumProxy then
		return "Enums"
	end
	for _, proxy in enumTypeProxies do
		if v == proxy then
			return "Enum"
		end
	end
	return luneTypeof(v)
end

local InstanceGlobal = {
	new = function(class, parent)
		return newInstance(class, parent)
	end,
	fromExisting = function(p)
		return I.Clone(p)
	end,
}

Sim.EnumProxy = EnumProxy
Sim.TweenInfo = TweenInfo
Sim.typeof = simTypeof

----------------------------------------------------------------------
-- layout engine
----------------------------------------------------------------------
Sim.viewport = Vector2.new(1920, 1080)
Sim.topInset = 58
local layoutCache = {}
local layoutCacheVersion = -1

local function v2(x, y)
	return Vector2.new(x, y)
end

local function childOfClass(p, class)
	for _, c in data[p].children do
		if data[c].class == class then
			return c
		end
	end
	return nil
end

local function guiChildren(p)
	local out = {}
	for _, c in data[p].children do
		if isA(c, "GuiObject") then
			table.insert(out, c)
		end
	end
	return out
end

local rect

local function ownScale(p)
	local s = 1
	for _, c in data[p].children do
		if data[c].class == "UIScale" then
			s *= readProp(c, "Scale") or 1
		end
	end
	return s
end

local function contentRect(parent)
	local ppos, psize, pk = rect(parent)
	local pad = childOfClass(parent, "UIPadding")
	if pad then
		local l, r, t, b = readProp(pad, "PaddingLeft"), readProp(pad, "PaddingRight"), readProp(pad, "PaddingTop"), readProp(pad, "PaddingBottom")
		local left = l.Scale * psize.X + l.Offset * pk
		local right = r.Scale * psize.X + r.Offset * pk
		local top = t.Scale * psize.Y + t.Offset * pk
		local bottom = b.Scale * psize.Y + b.Offset * pk
		ppos = ppos + v2(left, top)
		psize = v2(math.max(0, psize.X - left - right), math.max(0, psize.Y - top - bottom))
	end
	if data[parent].class == "ScrollingFrame" then
		local cp = readProp(parent, "CanvasPosition") or Vector2.zero
		ppos = ppos - cp
	end
	return ppos, psize, pk
end

-- average advance per character as a fraction of the text size (measured from the fonts)
local function fontEm(p)
	local font = readProp(p, "Font")
	local name = if font then font.Name else ""
	if name == "LuckiestGuy" then
		return 0.53
	elseif string.find(name, "Builder") then
		return 0.53
	end
	return 0.58
end

-- TextSize is in the gui's own (pre-UIScale) units, so scale it by `pk` like any offset
local function textHeightEstimate(p, width, pk)
	pk = pk or 1
	local text = readProp(p, "Text") or ""
	local size = (readProp(p, "TextSize") or 14) * pk
	local lines = 1
	if readProp(p, "TextWrapped") and width > 0 then
		lines = math.max(1, math.ceil((#text * size * fontEm(p)) / width))
	end
	for _ in string.gmatch(text, "\n") do
		lines += 1
	end
	return lines * size
end

-- natural (pre-layout) absolute size of a GuiObject given its parent's content size
local function naturalSize(p, csize, pk)
	local size = readProp(p, "Size")
	local w = csize.X * size.X.Scale + size.X.Offset * pk
	local h = csize.Y * size.Y.Scale + size.Y.Offset * pk
	local sc = readProp(p, "SizeConstraint")
	if sc == EnumProxy.SizeConstraint.RelativeXX then
		h = csize.X * size.Y.Scale + size.Y.Offset * pk
	elseif sc == EnumProxy.SizeConstraint.RelativeYY then
		w = csize.Y * size.X.Scale + size.X.Offset * pk
	end
	for _, c in data[p].children do
		local cls = data[c].class
		if cls == "UISizeConstraint" then
			local mn, mx = readProp(c, "MinSize"), readProp(c, "MaxSize")
			w = math.clamp(w, mn.X, math.max(mn.X, mx.X))
			h = math.clamp(h, mn.Y, math.max(mn.Y, mx.Y))
		elseif cls == "UIAspectRatioConstraint" then
			local ratio = readProp(c, "AspectRatio") or 1
			local aspectType = readProp(c, "AspectType")
			local dominant = readProp(c, "DominantAxis")
			if aspectType == EnumProxy.AspectType.ScaleWithParentSize then
				if dominant == EnumProxy.DominantAxis.Height then
					w = h * ratio
				else
					h = w / ratio
				end
			else
				-- FitWithinMaxSize
				if w / math.max(h, 1e-6) > ratio then
					w = h * ratio
				else
					h = w / ratio
				end
			end
		end
	end
	local auto = readProp(p, "AutomaticSize")
	if auto and auto ~= EnumProxy.AutomaticSize.None then
		local ext = Vector2.zero
		local list = childOfClass(p, "UIListLayout")
		if list then
			local horiz = readProp(list, "FillDirection") == EnumProxy.FillDirection.Horizontal
			local pad = readProp(list, "Padding")
			local total, cross, n = 0, 0, 0
			for _, c in guiChildren(p) do
				if readProp(c, "Visible") then
					local cs = naturalSize(c, v2(w, h), pk) * ownScale(c)
					total += if horiz then cs.X else cs.Y
					cross = math.max(cross, if horiz then cs.Y else cs.X)
					n += 1
				end
			end
			total += math.max(0, n - 1) * (pad.Offset * pk)
			ext = if horiz then v2(total, cross) else v2(cross, total)
		elseif isA(p, "TextLabel") or isA(p, "TextButton") or isA(p, "TextBox") then
			ext = v2(#(readProp(p, "Text") or "") * (readProp(p, "TextSize") or 14) * pk * fontEm(p), textHeightEstimate(p, w, pk))
		else
			for _, c in guiChildren(p) do
				local cs = naturalSize(c, v2(w, h), pk)
				local pos = readProp(c, "Position")
				ext = v2(math.max(ext.X, pos.X.Offset * pk + cs.X), math.max(ext.Y, pos.Y.Offset * pk + cs.Y))
			end
		end
		local pad = childOfClass(p, "UIPadding")
		if pad then
			ext = ext + v2((readProp(pad, "PaddingLeft").Offset + readProp(pad, "PaddingRight").Offset) * pk, (readProp(pad, "PaddingTop").Offset + readProp(pad, "PaddingBottom").Offset) * pk)
		end
		if auto == EnumProxy.AutomaticSize.X or auto == EnumProxy.AutomaticSize.XY then
			w = math.max(w, ext.X)
		end
		if auto == EnumProxy.AutomaticSize.Y or auto == EnumProxy.AutomaticSize.XY then
			h = math.max(h, ext.Y)
		end
	end
	return v2(w, h)
end

local function sortChildren(list, layout)
	local order = readProp(layout, "SortOrder")
	local byName = order == EnumProxy.SortOrder.Name
	local indexed = {}
	for i, c in list do
		indexed[i] = { c = c, i = i }
	end
	table.sort(indexed, function(a, b)
		if byName then
			local an, bn = data[a.c].name, data[b.c].name
			if an ~= bn then
				return an < bn
			end
		else
			local ao, bo = readProp(a.c, "LayoutOrder") or 0, readProp(b.c, "LayoutOrder") or 0
			if ao ~= bo then
				return ao < bo
			end
		end
		return a.i < b.i
	end)
	local out = {}
	for i, e in indexed do
		out[i] = e.c
	end
	return out
end

-- positions + sizes for every child of a parent driven by a list/grid layout
local function layoutChildren(parent, layout, cpos, csize, pk)
	local result = {}
	local kids = {}
	for _, c in guiChildren(parent) do
		if readProp(c, "Visible") then
			table.insert(kids, c)
		end
	end
	kids = sortChildren(kids, layout)
	local cls = data[layout].class
	local hAlign = readProp(layout, "HorizontalAlignment")
	local vAlign = readProp(layout, "VerticalAlignment")
	if cls == "UIListLayout" then
		local horiz = readProp(layout, "FillDirection") == EnumProxy.FillDirection.Horizontal
		local pad = readProp(layout, "Padding")
		local gap = pad.Scale * (if horiz then csize.X else csize.Y) + pad.Offset * pk
		local sizes, total = {}, 0
		for i, c in kids do
			local s = naturalSize(c, csize, pk) * ownScale(c)
			sizes[i] = s
			total += if horiz then s.X else s.Y
		end
		total += math.max(0, #kids - 1) * gap
		local cursor
		if horiz then
			cursor = cpos.X
			if hAlign == EnumProxy.HorizontalAlignment.Center then
				cursor = cpos.X + (csize.X - total) / 2
			elseif hAlign == EnumProxy.HorizontalAlignment.Right then
				cursor = cpos.X + csize.X - total
			end
		else
			cursor = cpos.Y
			if vAlign == EnumProxy.VerticalAlignment.Center then
				cursor = cpos.Y + (csize.Y - total) / 2
			elseif vAlign == EnumProxy.VerticalAlignment.Bottom then
				cursor = cpos.Y + csize.Y - total
			end
		end
		for i, c in kids do
			local s = sizes[i]
			local x, y
			if horiz then
				x = cursor
				y = cpos.Y
				if vAlign == EnumProxy.VerticalAlignment.Center then
					y = cpos.Y + (csize.Y - s.Y) / 2
				elseif vAlign == EnumProxy.VerticalAlignment.Bottom then
					y = cpos.Y + csize.Y - s.Y
				end
				cursor += s.X + gap
			else
				y = cursor
				x = cpos.X
				if hAlign == EnumProxy.HorizontalAlignment.Center then
					x = cpos.X + (csize.X - s.X) / 2
				elseif hAlign == EnumProxy.HorizontalAlignment.Right then
					x = cpos.X + csize.X - s.X
				end
				cursor += s.Y + gap
			end
			result[c] = { v2(x, y), s }
		end
	elseif cls == "UIGridLayout" then
		local cell = readProp(layout, "CellSize")
		local cpad = readProp(layout, "CellPadding")
		local cw = csize.X * cell.X.Scale + cell.X.Offset * pk
		local ch = csize.Y * cell.Y.Scale + cell.Y.Offset * pk
		local gx = csize.X * cpad.X.Scale + cpad.X.Offset * pk
		local gy = csize.Y * cpad.Y.Scale + cpad.Y.Offset * pk
		local perRow = math.max(1, math.floor((csize.X + gx) / math.max(1, cw + gx)))
		local maxCells = readProp(layout, "FillDirectionMaxCells") or 0
		if maxCells > 0 then
			perRow = math.min(perRow, maxCells)
		end
		local rowW = math.min(#kids, perRow) * (cw + gx) - gx
		local startX = cpos.X
		if hAlign == EnumProxy.HorizontalAlignment.Center then
			startX = cpos.X + (csize.X - rowW) / 2
		elseif hAlign == EnumProxy.HorizontalAlignment.Right then
			startX = cpos.X + csize.X - rowW
		end
		for i, c in kids do
			local col = (i - 1) % perRow
			local row = (i - 1) // perRow
			result[c] = { v2(startX + col * (cw + gx), cpos.Y + row * (ch + gy)), v2(cw, ch) * ownScale(c) }
		end
	elseif cls == "UIPageLayout" then
		for _, c in kids do
			result[c] = { cpos, naturalSize(c, csize, pk) }
		end
	end
	return result
end

rect = function(p)
	if layoutCacheVersion ~= layoutVersion then
		layoutCache = {}
		layoutCacheVersion = layoutVersion
	end
	local cached = layoutCache[p]
	if cached then
		return cached[1], cached[2], cached[3]
	end
	local rec = data[p]
	local pos, size, k
	if isA(p, "ScreenGui") then
		local top = if readProp(p, "IgnoreGuiInset") then 0 else Sim.topInset
		pos, size, k = v2(0, top), v2(Sim.viewport.X, Sim.viewport.Y - top), 1
	elseif isA(p, "BillboardGui") then
		local s = readProp(p, "Size")
		pos, size, k = Vector2.zero, v2(s.X.Offset + s.X.Scale * 40, s.Y.Offset + s.Y.Scale * 40), 1
	elseif isA(p, "SurfaceGui") then
		pos, size, k = Vector2.zero, v2(800, 600), 1
	elseif not isA(p, "GuiObject") or not rec.parent or not (isA(rec.parent, "GuiBase2d")) then
		pos, size, k = Vector2.zero, Vector2.zero, 1
	else
		local parent = rec.parent
		local cpos, csize, pk = contentRect(parent)
		local s = ownScale(p)
		local layout = childOfClass(parent, "UIListLayout") or childOfClass(parent, "UIGridLayout") or childOfClass(parent, "UIPageLayout")
		if layout and readProp(p, "Visible") then
			local key = "layout:" .. data[parent].id
			local lay = layoutCache[key]
			if not lay then
				lay = layoutChildren(parent, layout, cpos, csize, pk)
				layoutCache[key] = lay
			end
			local entry = lay[p]
			if entry then
				pos, size = entry[1], entry[2]
			end
		end
		if not pos then
			local nat = naturalSize(p, csize, pk)
			size = nat * s
			local position = readProp(p, "Position")
			local anchor = readProp(p, "AnchorPoint")
			local anchorPt = cpos + v2(csize.X * position.X.Scale + position.X.Offset * pk, csize.Y * position.Y.Scale + position.Y.Offset * pk)
			pos = anchorPt - v2(anchor.X * size.X, anchor.Y * size.Y)
		end
		k = pk * s
	end
	layoutCache[p] = { pos, size, k }
	return pos, size, k
end
Sim.rect = rect

computed.GuiBase2d = {
	AbsoluteSize = function(p)
		local _, s = rect(p)
		return s
	end,
	AbsolutePosition = function(p)
		local pos = rect(p)
		return pos
	end,
	AbsoluteRotation = function(p)
		return readProp(p, "Rotation") or 0
	end,
}
computed.ScrollingFrame = {
	AbsoluteWindowSize = function(p)
		local _, s = rect(p)
		return s
	end,
	AbsoluteCanvasSize = function(p)
		local _, s = rect(p)
		return s
	end,
}
local function textBounds(p)
	local text = readProp(p, "ContentText") or readProp(p, "Text") or ""
	local size = readProp(p, "TextSize") or 14
	return v2(#text * size * 0.5, size)
end
computed.TextLabel = { TextBounds = textBounds, TextFits = function()
	return true
end }
computed.TextButton = { TextBounds = textBounds, TextFits = function()
	return true
end }
computed.TextBox = { TextBounds = textBounds }
computed.Camera = {
	ViewportSize = function()
		return Sim.viewport
	end,
}
computed.BasePart = {
	Position = function(p)
		local cf = readProp(p, "CFrame")
		return if cf then cf.Position else Vector3.zero
	end,
}

-- is this gui actually on screen (visible chain + enabled LayerCollector under PlayerGui)
function Sim.isRendered(p)
	local cur = p
	while cur do
		local rec = data[cur]
		if rec.destroyed then
			return false
		end
		if isA(cur, "GuiObject") and not readProp(cur, "Visible") then
			return false
		end
		if isA(cur, "LayerCollector") then
			if not readProp(cur, "Enabled") then
				return false
			end
		end
		if rec.class == "PlayerGui" then
			return true
		end
		cur = rec.parent
	end
	return false
end

----------------------------------------------------------------------
-- public API used by scenario scripts
----------------------------------------------------------------------
function Sim.now()
	return clock
end

-- change the simulated window size and notify anything listening for size changes
function Sim.setViewport(w, h)
	Sim.viewport = Vector2.new(w, h)
	layoutVersion += 1
	for p, rec in data do
		if not rec.destroyed and rec.propSignals.AbsoluteSize and isA(p, "GuiBase2d") then
			rec.propSignals.AbsoluteSize:Fire()
		end
	end
end

-- advance virtual time, ticking RenderStepped / Heartbeat at 60 fps
function Sim.advance(seconds, fps)
	local step = 1 / (fps or 30)
	local target = clock + seconds
	runDue()
	while clock < target - 1e-9 do
		local dt = math.min(step, target - clock)
		clock += dt
		if Sim.onFrame then
			Sim.onFrame(dt)
		end
		runDue()
	end
end

function Sim.errors()
	return errors
end
function Sim.warnings()
	return warnings
end
function Sim.clearErrors()
	table.clear(errors)
	table.clear(errorSeen)
	table.clear(warnings)
end
function Sim.recordError(msg)
	recordError(msg)
end
function Sim.warn(msg)
	table.insert(warnings, msg)
end

function Sim.pendingWaiters()
	local out = {}
	for co, tb in blocked do
		if coroutine.status(co) == "suspended" then
			local stillWaiting = false
			for s in allSignals do
				if table.find(s.waiting, co) then
					stillWaiting = true
				end
			end
			if stillWaiting then
				table.insert(out, tb)
			end
		end
	end
	for p, rec in data do
		for name, list in rec.waiters do
			if #list > 0 then
				table.insert(out, `{fullName(p)}:WaitForChild("{name}")`)
			end
		end
	end
	return out
end

function Sim.dumpThreads()
	for _, e in queue do
		print(string.format("queued t=%.2f %s", e.t, debug.traceback(e.co)))
	end
end

function Sim.connectionsByName()
	local out = {}
	for s in allSignals do
		local n = s:count()
		if n > 0 then
			out[s.name] = (out[s.name] or 0) + n
		end
	end
	return out
end

function Sim.connectionCount()
	local n = 0
	for s in allSignals do
		n += s:count()
	end
	return n
end

function Sim.instanceCount()
	local n = 0
	for _, rec in data do
		if not rec.destroyed then
			n += 1
		end
	end
	return n
end

----------------------------------------------------------------------
-- environment + module loading
----------------------------------------------------------------------
local moduleCache = {}

local env -- shared global environment

local function loadScript(scriptProxy)
	local path = sourceOf[scriptProxy]
	assert(path, "UISIM: no source for " .. fullName(scriptProxy))
	-- sources are read up front: Lune's fs yields to its own scheduler, which would
	-- silently swallow a simulated thread
	local source = Sim.sources[path]
	assert(source, "UISIM: source not preloaded: " .. path)
	local scriptEnv = setmetatable({ script = scriptProxy }, { __index = env })
	local fn = luau.load(source, { debugName = path, environment = scriptEnv, injectGlobals = false })
	return fn
end

local function simRequire(target)
	if type(target) == "number" then
		error("UISIM: require by asset id is not supported", 2)
	end
	if not isInstance(target) or data[target].class ~= "ModuleScript" then
		error("Attempted to call require with invalid argument(s).", 2)
	end
	local cached = moduleCache[target]
	if cached then
		if cached.loading then
			error("Recursive require detected: " .. fullName(target), 2)
		end
		return cached.value
	end
	if Sim.moduleOverride then
		local v = Sim.moduleOverride(fullName(target))
		if v ~= nil then
			moduleCache[target] = { value = v }
			return v
		end
	end
	local entry = { loading = true }
	moduleCache[target] = entry
	local fn = loadScript(target)
	local results = table.pack(fn())
	if results.n ~= 1 then
		error("Module code did not return exactly one value: " .. fullName(target), 2)
	end
	entry.value = results[1]
	entry.loading = false
	return entry.value
end

Sim.envRequire = function(m)
	return simRequire(m)
end

function Sim.runScript(scriptProxy)
	if Sim.trace then
		print("  run", fullName(scriptProxy))
	end
	local fn = loadScript(scriptProxy)
	task.spawn(fn)
end

Sim.sources = {}
function Sim.bindSource(scriptProxy, path)
	sourceOf[scriptProxy] = path
	if not Sim.sources[path] then
		Sim.sources[path] = fs.readFile(path)
	end
end

function Sim.makeEnv(globals)
	env = {
		assert = assert,
		error = error,
		getmetatable = getmetatable,
		setmetatable = setmetatable,
		ipairs = ipairs,
		pairs = pairs,
		next = next,
		pcall = pcall,
		xpcall = xpcall,
		select = select,
		tonumber = tonumber,
		tostring = tostring,
		type = type,
		typeof = simTypeof,
		unpack = table.unpack,
		rawequal = rawequal,
		rawget = rawget,
		rawset = rawset,
		rawlen = rawlen,
		newproxy = newproxy,
		gcinfo = function()
			return 0
		end,
		math = math,
		string = string,
		table = table,
		coroutine = coroutine,
		utf8 = utf8,
		bit32 = bit32,
		buffer = buffer,
		vector = vector,
		debug = debug,
		os = {
			clock = function()
				return clock
			end,
			time = function(t)
				if t then
					return os.time(t)
				end
				return 1790000000 + math.floor(clock)
			end,
			date = os.date,
			difftime = os.difftime,
		},
		tick = function()
			return 1790000000 + clock
		end,
		time = function()
			return clock
		end,
		elapsedTime = function()
			return clock
		end,
		wait = task.wait,
		delay = task.delay,
		spawn = task.defer,
		task = task,
		print = function(...)
			if Sim.verbose then
				print(...)
			end
		end,
		warn = function(...)
			local parts = {}
			for i = 1, select("#", ...) do
				parts[i] = tostring((select(i, ...)))
			end
			table.insert(warnings, table.concat(parts, " "))
		end,
		require = simRequire,
		Instance = InstanceGlobal,
		Enum = EnumProxy,
		TweenInfo = TweenInfo,
		RaycastParams = RaycastParams,
		OverlapParams = OverlapParams,
		Random = RandomT,
		UDim2 = UDim2,
		UDim = UDim,
		Vector2 = Vector2,
		Vector3 = Vector3,
		Vector2int16 = roblox.Vector2int16,
		Vector3int16 = roblox.Vector3int16,
		Color3 = Color3,
		CFrame = CFrame,
		ColorSequence = roblox.ColorSequence,
		ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
		-- Lune's NumberSequence.new(n0, n1) gives two keypoints of n0; Roblox gives n0 -> n1
		NumberSequence = setmetatable({
			new = function(a, b, ...)
				if typeof(a) == "number" and typeof(b) == "number" then
					return roblox.NumberSequence.new({ roblox.NumberSequenceKeypoint.new(0, a), roblox.NumberSequenceKeypoint.new(1, b) })
				end
				return roblox.NumberSequence.new(a, b, ...)
			end,
		}, { __index = roblox.NumberSequence }),
		NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
		NumberRange = roblox.NumberRange,
		Rect = roblox.Rect,
		Ray = roblox.Ray,
		Region3 = roblox.Region3,
		Font = roblox.Font,
		BrickColor = roblox.BrickColor,
		PhysicalProperties = roblox.PhysicalProperties,
		Faces = roblox.Faces,
		Axes = roblox.Axes,
		DateTime = {
			now = function()
				return { UnixTimestamp = 1790000000 + math.floor(clock), UnixTimestampMillis = (1790000000 + clock) * 1000 }
			end,
		},
		shared = {},
		_G = {},
	}
	for k, v in globals do
		env[k] = v
	end
	return env
end

function Sim.init(apiPath, srcPath)
	API = luau.load(fs.readFile(apiPath))()
	SRC = srcPath
end

Sim.task = task
Sim.resume = resume
Sim.fireEvent = fireEvent
Sim.isA = isA
Sim.fullName = fullName
Sim.classInfo = classInfo
Sim.destroyedCount = function()
	return destroyedCount
end

return Sim
