--!nocheck
-- Builds a simulated Roblox client around sim.luau: the DataModel from src/, services,
-- the local player + character, remotes, and a fake server with plausible responses.
local fs = require("@lune/fs")
local serde = require("@lune/serde")
local roblox = require("@lune/roblox")

local Sim = require("./sim")

local Client = {}

local Vector2, Vector3, CFrame = roblox.Vector2, roblox.Vector3, roblox.CFrame
local Enum = Sim.EnumProxy
local new = Sim.new
local data = Sim.data
local overrides = Sim.overrides
local Signal = Sim.Signal

local function set(p, key, value)
	data[p].extra[key] = value
end

----------------------------------------------------------------------
-- method overrides by class (only what the game uses)
----------------------------------------------------------------------
local tweensByProp = {} -- [proxy] = { [prop] = tween }

local function applyGoals(obj, goals)
	for k, v in goals do
		obj[k] = v
	end
end

overrides.TweenService = {
	Create = function(_, obj, info, goals)
		assert(Sim.isInstance(obj), "TweenService:Create: Unable to cast value to Object")
		assert(Sim.typeof(info) == "TweenInfo", "TweenService:Create: TweenInfo expected")
		for k in goals do
			-- validate the property exists and is tweenable now, not when it plays
			local _ = obj[k]
		end
		local tween = new("Tween")
		local rec = data[tween]
		rec.tween = { obj = obj, info = info, goals = goals }
		return tween
	end,
	GetValue = function(_, alpha)
		return alpha
	end,
}
overrides.Tween = {
	Play = function(self)
		local t = data[self].tween
		local obj = t.obj
		tweensByProp[obj] = tweensByProp[obj] or {}
		for k in t.goals do
			local prev = tweensByProp[obj][k]
			if prev and prev ~= self then
				data[prev].tween.cancelledProps = data[prev].tween.cancelledProps or {}
				data[prev].tween.cancelledProps[k] = true
			end
			tweensByProp[obj][k] = self
		end
		t.playing = true
		t.cancelledProps = nil
		local token = {}
		t.token = token
		Sim.task.delay((t.info.DelayTime or 0) + t.info.Time, function()
			if t.token ~= token or not t.playing then
				return
			end
			t.playing = false
			if not data[obj].destroyed then
				for k, v in t.goals do
					if not (t.cancelledProps and t.cancelledProps[k]) then
						obj[k] = v
					end
				end
			end
			Sim.fireEvent(self, "Completed", Enum.PlaybackState.Completed)
		end)
	end,
	Cancel = function(self)
		local t = data[self].tween
		if t.playing then
			t.playing = false
			Sim.fireEvent(self, "Completed", Enum.PlaybackState.Cancelled)
		end
	end,
	Pause = function(self)
		data[self].tween.playing = false
	end,
}

overrides.RunService = {
	IsClient = function()
		return true
	end,
	IsServer = function()
		return false
	end,
	IsStudio = function()
		return true
	end,
	IsRunning = function()
		return true
	end,
	IsRunMode = function()
		return false
	end,
	BindToRenderStep = function(_, name, _, fn)
		Client.renderBindings[name] = fn
	end,
	UnbindFromRenderStep = function(_, name)
		Client.renderBindings[name] = nil
	end,
}

overrides.DataModel = {
	GetService = function(self, name)
		local s = Client.services[name]
		if not s then
			error("UISIM: service not modeled: " .. tostring(name), 2)
		end
		return s
	end,
	FindService = function(self, name)
		return Client.services[name]
	end,
	IsLoaded = function()
		return true
	end,
	BindToClose = function() end,
}

overrides.Workspace = {
	GetServerTimeNow = function()
		return 1790000000 + Sim.now()
	end,
	Raycast = function()
		return nil
	end,
	Spherecast = function()
		return nil
	end,
	Blockcast = function()
		return nil
	end,
	GetPartBoundsInRadius = function()
		return {}
	end,
	GetPartBoundsInBox = function()
		return {}
	end,
	GetPartsInPart = function()
		return {}
	end,
}
overrides.WorldModel = overrides.Workspace

overrides.Players = {
	GetPlayers = function()
		return Client.players
	end,
	GetPlayerByUserId = function(_, id)
		for _, p in Client.players do
			if p.UserId == id then
				return p
			end
		end
		return nil
	end,
	GetPlayerFromCharacter = function(_, char)
		for _, p in Client.players do
			if p.Character == char then
				return p
			end
		end
		return nil
	end,
	GetUserThumbnailAsync = function(_, userId)
		return `rbxthumb://type=AvatarHeadShot&id={userId}&w=150&h=150`, true
	end,
	GetNameFromUserIdAsync = function(_, userId)
		return "User" .. tostring(userId)
	end,
}

overrides.Player = {
	GetMouse = function(self)
		if not data[self].mouse then
			data[self].mouse = new("PlayerMouse")
		end
		return data[self].mouse
	end,
	Kick = function() end,
	IsInGroup = function()
		return false
	end,
	GetRankInGroup = function()
		return 0
	end,
	HasAppearanceLoaded = function()
		return true
	end,
	GetNetworkPing = function()
		return 0.05
	end,
	DistanceFromCharacter = function()
		return 0
	end,
}
Sim.computed.Mouse = {
	Hit = function()
		return CFrame.new(0, 0, -30)
	end,
	Target = function()
		return nil
	end,
	X = function()
		return Client.mouse.X
	end,
	Y = function()
		return Client.mouse.Y
	end,
	UnitRay = function()
		return roblox.Ray.new(Vector3.zero, Vector3.new(0, 0, -1))
	end,
}

overrides.UserInputService = {
	GetMouseLocation = function()
		return Client.mouse
	end,
	GetLastInputType = function()
		return Client.lastInput
	end,
	GetFocusedTextBox = function()
		return nil
	end,
	IsKeyDown = function()
		return false
	end,
	IsMouseButtonPressed = function()
		return false
	end,
	IsGamepadButtonDown = function()
		return false
	end,
	GetConnectedGamepads = function()
		return if Client.gamepad then { Enum.UserInputType.Gamepad1 } else {}
	end,
	GetNavigationGamepads = function()
		return if Client.gamepad then { Enum.UserInputType.Gamepad1 } else {}
	end,
	GetGamepadConnected = function()
		return Client.gamepad == true
	end,
	GetStringForKeyCode = function(_, key)
		return key.Name
	end,
	GetImageForKeyCode = function()
		return "rbxasset://textures/ui/Controls/xboxA.png"
	end,
	GetKeysPressed = function()
		return {}
	end,
	GetMouseDelta = function()
		return Vector2.zero
	end,
	GetGamepadState = function()
		return {}
	end,
}

overrides.GuiService = {
	GetGuiInset = function()
		return Vector2.new(0, Sim.topInset), Vector2.zero
	end,
	IsTenFootInterface = function()
		return Client.tenFoot == true
	end,
	Select = function(_, parent)
		local found = nil
		for _, d in parent:GetDescendants() do
			if d:IsA("GuiObject") and d.Selectable and Sim.isRendered(d) then
				found = d
				break
			end
		end
		Client.services.GuiService.SelectedObject = found
	end,
	AddSelectionParent = function() end,
	RemoveSelectionGroup = function() end,
	CloseInspectMenu = function() end,
	GetEmotesMenuOpen = function()
		return false
	end,
	SetEmotesMenuOpen = function() end,
	GetInspectMenuEnabled = function()
		return false
	end,
	SetInspectMenuEnabled = function() end,
}

overrides.StarterGui = {
	SetCoreGuiEnabled = function(_, kind, on)
		Client.coreGui[tostring(kind)] = on
	end,
	GetCoreGuiEnabled = function(_, kind)
		return Client.coreGui[tostring(kind)] ~= false
	end,
	SetCore = function() end,
	GetCore = function()
		return nil
	end,
}

overrides.ContentProvider = {
	PreloadAsync = function(_, list, cb)
		for _, item in list do
			if cb then
				cb(if type(item) == "string" then item else "rbxassetid://0", Enum.AssetFetchStatus.Success)
			end
		end
	end,
}

overrides.MarketplaceService = {
	PromptProductPurchase = function(_, _, id)
		Client.log("PromptProductPurchase", id)
	end,
	PromptGamePassPurchase = function(_, _, id)
		Client.log("PromptGamePassPurchase", id)
	end,
	PromptPurchase = function() end,
	GetProductInfo = function(_, id)
		return { PriceInRobux = 99, Name = "Product " .. tostring(id) }
	end,
	UserOwnsGamePassAsync = function()
		return false
	end,
}

overrides.SocialService = {
	CanSendGameInviteAsync = function()
		return false
	end,
	PromptGameInvite = function() end,
}

overrides.CollectionService = {
	GetTagged = function(_, tag)
		local out = {}
		for p in Client.tagged[tag] or {} do
			if not data[p].destroyed then
				table.insert(out, p)
			end
		end
		return out
	end,
	GetInstanceAddedSignal = function(_, tag)
		Client.tagAdded[tag] = Client.tagAdded[tag] or Signal.new("TagAdded:" .. tag)
		return Client.tagAdded[tag]
	end,
	GetInstanceRemovedSignal = function(_, tag)
		Client.tagRemoved[tag] = Client.tagRemoved[tag] or Signal.new("TagRemoved:" .. tag)
		return Client.tagRemoved[tag]
	end,
	HasTag = function(_, inst, tag)
		return inst:HasTag(tag)
	end,
	AddTag = function(_, inst, tag)
		inst:AddTag(tag)
	end,
	RemoveTag = function(_, inst, tag)
		inst:RemoveTag(tag)
	end,
	GetTags = function(_, inst)
		return inst:GetTags()
	end,
}
Sim.onTagAdded = function(inst, tag)
	Client.tagged[tag] = Client.tagged[tag] or setmetatable({}, { __mode = "k" })
	Client.tagged[tag][inst] = true
	local s = Client.tagAdded[tag]
	if s then
		s:Fire(inst)
	end
end

overrides.ReplicatedFirst = {
	RemoveDefaultLoadingScreen = function() end,
	IsFinishedReplicating = function()
		return true
	end,
	SetDefaultLoadingGuiRemoved = function() end,
}

overrides.Debris = {
	AddItem = function(_, item, t)
		Sim.task.delay(t or 10, function()
			if not data[item].destroyed then
				item:Destroy()
			end
		end)
	end,
}

overrides.HttpService = {
	JSONEncode = function(_, v)
		return serde.encode("json", v)
	end,
	JSONDecode = function(_, s)
		return serde.decode("json", s)
	end,
	GenerateGUID = function()
		return "00000000-0000-0000-0000-000000000000"
	end,
}

overrides.ContextActionService = {
	BindAction = function(_, name, fn, touch, ...)
		Client.actions[name] = { fn = fn, keys = { ... }, touch = touch }
	end,
	BindActionAtPriority = function(_, name, fn, touch, _, ...)
		Client.actions[name] = { fn = fn, keys = { ... }, touch = touch }
	end,
	UnbindAction = function(_, name)
		Client.actions[name] = nil
	end,
	UnbindAllActions = function()
		table.clear(Client.actions)
	end,
	SetTitle = function() end,
	SetImage = function() end,
	SetPosition = function() end,
	SetDescription = function() end,
	GetButton = function()
		return nil
	end,
	GetAllBoundActionInfo = function()
		return {}
	end,
}

overrides.HapticService = {
	IsVibrationSupported = function()
		return false
	end,
	IsMotorSupported = function()
		return false
	end,
	SetMotor = function() end,
}

overrides.TextService = {
	GetTextSize = function(_, text, size, font)
		local name = if font then font.Name else ""
		local em = if name == "LuckiestGuy" or string.find(name, "Builder") then 0.53 else 0.58
		return Vector2.new(#text * size * em, size)
	end,
}

overrides.GamepadService = {
	EnableGamepadCursor = function() end,
	DisableGamepadCursor = function() end,
}

overrides.Camera = {
	WorldToScreenPoint = function(_, pos)
		return Vector3.new(Sim.viewport.X / 2, Sim.viewport.Y / 2, 20), true
	end,
	WorldToViewportPoint = function(_, pos)
		return Vector3.new(Sim.viewport.X / 2, Sim.viewport.Y / 2, 20), true
	end,
	ViewportPointToRay = function()
		return roblox.Ray.new(Vector3.zero, Vector3.new(0, 0, -1))
	end,
	ScreenPointToRay = function()
		return roblox.Ray.new(Vector3.zero, Vector3.new(0, 0, -1))
	end,
	GetPartsObscuringTarget = function()
		return {}
	end,
}

local function boundsOf(model)
	local minV, maxV = nil, nil
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local cf, size = d.CFrame, d.Size
			local lo, hi = cf.Position - size / 2, cf.Position + size / 2
			minV = if minV then minV:Min(lo) else lo
			maxV = if maxV then maxV:Max(hi) else hi
		end
	end
	if not minV then
		return CFrame.new(), Vector3.one
	end
	return CFrame.new((minV + maxV) / 2), maxV - minV
end

overrides.PVInstance = {
	GetPivot = function(self)
		if self:IsA("BasePart") then
			return self.CFrame
		end
		return data[self].pivot or (boundsOf(self))
	end,
	PivotTo = function(self, cf)
		if self:IsA("BasePart") then
			self.CFrame = cf
		else
			data[self].pivot = cf
		end
	end,
}
overrides.Model = {
	GetBoundingBox = function(self)
		return boundsOf(self)
	end,
	GetExtentsSize = function(self)
		local _, s = boundsOf(self)
		return s
	end,
	SetPrimaryPartCFrame = function(self, cf)
		data[self].pivot = cf
	end,
	GetPrimaryPartCFrame = function(self)
		return data[self].pivot or CFrame.new()
	end,
	MoveTo = function() end,
	ScaleTo = function() end,
	GetScale = function()
		return 1
	end,
}
overrides.BasePart = {
	GetMass = function()
		return 1
	end,
	ApplyImpulse = function() end,
	GetTouchingParts = function()
		return {}
	end,
	GetConnectedParts = function()
		return {}
	end,
	CanSetNetworkOwnership = function()
		return false
	end,
}

local function animTrack()
	local t = new("AnimationTrack")
	return t
end
overrides.AnimationTrack = {
	Play = function() end,
	Stop = function() end,
	AdjustSpeed = function() end,
	AdjustWeight = function() end,
	GetMarkerReachedSignal = function()
		return Signal.new("Marker")
	end,
	GetTimeOfKeyframe = function()
		return 0
	end,
}
overrides.Humanoid = {
	EquipTool = function(self, tool)
		local char = self.Parent
		local player = Client.services.Players:GetPlayerFromCharacter(char)
		for _, c in char:GetChildren() do
			if c:IsA("Tool") and c ~= tool and player then
				c.Parent = player:FindFirstChildOfClass("Backpack")
			end
		end
		tool.Parent = char
	end,
	UnequipTools = function(self)
		local char = self.Parent
		local player = Client.services.Players:GetPlayerFromCharacter(char)
		for _, c in char:GetChildren() do
			if c:IsA("Tool") and player then
				c.Parent = player:FindFirstChildOfClass("Backpack")
			end
		end
	end,
	TakeDamage = function(self, n)
		self.Health = math.max(0, self.Health - n)
	end,
	LoadAnimation = function()
		return animTrack()
	end,
	GetPlayingAnimationTracks = function()
		return {}
	end,
	ChangeState = function() end,
	GetState = function()
		return Enum.HumanoidStateType.Running
	end,
	SetStateEnabled = function() end,
	GetStateEnabled = function()
		return true
	end,
	MoveTo = function() end,
	Move = function() end,
	ApplyDescription = function() end,
	GetAppliedDescription = function()
		return new("HumanoidDescription")
	end,
}
-- prompts: hold begin/end fire the same events Roblox does; a zero-hold prompt triggers on release
overrides.ProximityPrompt = {
	InputHoldBegin = function(self)
		Client.promptHeld = Client.promptHeld or {}
		Client.promptHeld[self] = Sim.now()
		Sim.fireEvent(self, "PromptButtonHoldBegan", Client.player)
		Sim.fireEvent(Client.services.ProximityPromptService, "PromptButtonHoldBegan", self, Client.player)
	end,
	InputHoldEnd = function(self)
		local t0 = Client.promptHeld and Client.promptHeld[self]
		if not t0 then
			return
		end
		Client.promptHeld[self] = nil
		Sim.fireEvent(self, "PromptButtonHoldEnded", Client.player)
		Sim.fireEvent(Client.services.ProximityPromptService, "PromptButtonHoldEnded", self, Client.player)
		if Sim.now() - t0 >= (self.HoldDuration or 0) then
			Sim.fireEvent(self, "Triggered", Client.player)
			Sim.fireEvent(Client.services.ProximityPromptService, "PromptTriggered", self, Client.player)
		end
	end,
}
overrides.Animator = {
	LoadAnimation = function()
		return animTrack()
	end,
	GetPlayingAnimationTracks = function()
		return {}
	end,
}
overrides.Sound = {
	Play = function(self)
		set(self, "IsPlaying", true)
		Sim.task.delay(1, function()
			if not data[self].destroyed and not self.Looped then
				set(self, "IsPlaying", false)
				Sim.fireEvent(self, "Ended", self.SoundId)
			end
		end)
	end,
	Stop = function(self)
		set(self, "IsPlaying", false)
	end,
	Pause = function(self)
		set(self, "IsPlaying", false)
	end,
	Resume = function(self)
		set(self, "IsPlaying", true)
	end,
}
Sim.computed.Sound = {
	IsLoaded = function()
		return true
	end,
	TimeLength = function()
		return 1
	end,
}
overrides.ParticleEmitter = { Emit = function() end, Clear = function() end }
overrides.Tool = { Activate = function() end, Deactivate = function() end }
overrides.TextBox = {
	CaptureFocus = function() end,
	ReleaseFocus = function(self, enter)
		Sim.fireEvent(self, "FocusLost", enter == true)
	end,
	IsFocused = function()
		return false
	end,
}
overrides.GuiObject = {
	TweenSize = function(self, size)
		self.Size = size
		return true
	end,
	TweenPosition = function(self, pos)
		self.Position = pos
		return true
	end,
	TweenSizeAndPosition = function(self, size, pos)
		self.Size = size
		self.Position = pos
		return true
	end,
}
overrides.BindableEvent = {
	Fire = function(self, ...)
		Sim.fireEvent(self, "Event", ...)
	end,
}
overrides.RemoteEvent = {
	FireServer = function(self, ...)
		Client.onServer(self.Name, ...)
	end,
	FireClient = function()
		error("FireClient can only be called from the server", 2)
	end,
	FireAllClients = function()
		error("FireAllClients can only be called from the server", 2)
	end,
}
overrides.LogService = {
	GetLogHistory = function()
		return {}
	end,
}
overrides.SoundService = { SetListener = function() end, PlayLocalSound = function() end }
overrides.TeleportService = {}
overrides.PolicyService = {
	GetPolicyInfoForPlayerAsync = function()
		return { ArePaidRandomItemsRestricted = false, AllowedExternalLinkReferences = {}, IsSubjectToChinaPolicies = false, IsPaidItemTradingAllowed = true }
	end,
}

----------------------------------------------------------------------
-- DataModel construction
----------------------------------------------------------------------
local SUFFIX = { { ".server.luau", "Script" }, { ".client.luau", "LocalScript" }, { ".luau", "ModuleScript" } }

local function splitName(name)
	for _, s in SUFFIX do
		if string.sub(name, -#s[1]) == s[1] then
			return string.sub(name, 1, -#s[1] - 1), s[2]
		end
	end
	return nil
end

-- mirror a src/ directory into the DataModel (scripts + folders)
local function mount(dir, parent, scripts)
	local entries = fs.readDir(dir)
	table.sort(entries)
	local byName = {}
	for _, e in entries do
		local base, class = splitName(e)
		if base then
			local inst = new(class)
			inst.Name = string.match(base, "^[^~]+")
			Sim.bindSource(inst, dir .. "/" .. e)
			inst.Parent = parent
			byName[base] = inst
			table.insert(scripts, inst)
		end
	end
	for _, e in entries do
		local full = dir .. "/" .. e
		if fs.isDir(full) then
			local target = byName[e]
			if not target then
				target = parent:FindFirstChild(e)
				if not target then
					target = new("Folder")
					target.Name = e
					target.Parent = parent
				end
			end
			mount(full, target, scripts)
		end
	end
end

local function makeCharacter(player)
	local char = new("Model")
	char.Name = player.Name
	local hrp = new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2, 2, 1)
	hrp.Parent = char
	local head = new("Part")
	head.Name = "Head"
	head.CFrame = CFrame.new(0, 1.5, 0)
	head.Parent = char
	local torso = new("Part")
	torso.Name = "UpperTorso"
	torso.Parent = char
	local hum = new("Humanoid")
	hum.MaxHealth = 100
	hum.Health = 100
	hum.Parent = char
	local animator = new("Animator")
	animator.Parent = hum
	char.PrimaryPart = hrp
	return char
end

function Client.build(opts)
	opts = opts or {}
	Client.services = {}
	Client.players = {}
	Client.renderBindings = {}
	Client.coreGui = {}
	Client.actions = {}
	Client.tagged = {}
	Client.tagAdded = {}
	Client.tagRemoved = {}
	Client.remoteLog = {}
	Client.events = {}
	Client.mouse = Vector2.new(960, 540)
	Client.lastInput = opts.input or Enum.UserInputType.MouseButton1
	Client.gamepad = opts.gamepad
	Client.touch = opts.touch

	local game = new("DataModel")
	game.Name = "Game"
	local function service(class, name)
		local s = new(class)
		s.Name = name or class
		s.Parent = game
		Client.services[name or class] = s
		return s
	end
	local workspace = service("Workspace")
	for _, class in {
		"Players",
		"ReplicatedStorage",
		"ReplicatedFirst",
		"StarterGui",
		"StarterPlayer",
		"StarterPack",
		"Lighting",
		"SoundService",
		"TweenService",
		"RunService",
		"UserInputService",
		"GuiService",
		"ContentProvider",
		"MarketplaceService",
		"SocialService",
		"ProximityPromptService",
		"CollectionService",
		"TextChatService",
		"Debris",
		"HttpService",
		"ContextActionService",
		"HapticService",
		"TextService",
		"GamepadService",
		"Teams",
		"TeleportService",
		"PolicyService",
		"VRService",
		"LocalizationService",
		"ServerScriptService",
		"ServerStorage",
		"ScriptContext",
		"LogService",
		"AssetService",
		"AvatarEditorService",
		"BadgeService",
		"GroupService",
		"PathfindingService",
		"PhysicsService",
		"ProximityPromptService",
	} do
		service(class)
	end
	Client.services.Workspace = workspace
	local uis = Client.services.UserInputService
	set(uis, "TouchEnabled", opts.touch == true)
	set(uis, "KeyboardEnabled", opts.touch ~= true)
	set(uis, "MouseEnabled", opts.touch ~= true)
	set(uis, "GamepadEnabled", opts.gamepad == true)
	set(uis, "VREnabled", false)
	set(uis, "MouseIconEnabled", true)
	set(Client.services.GuiService, "MenuIsOpen", false)
	local cam = new("Camera")
	cam.Parent = workspace
	workspace.CurrentCamera = cam
	local terrain = new("Terrain")
	terrain.Parent = workspace
	set(workspace, "Terrain", terrain)
	local world = new("Folder")
	world.Name = "World"
	world.Parent = workspace
	Client.game = game
	Client.workspace = workspace

	-- player
	local player = new("Player")
	player.Name = "Tester"
	set(player, "UserId", 1001)
	set(player, "DisplayName", "Tester")
	player.Parent = Client.services.Players
	set(Client.services.Players, "LocalPlayer", player)
	table.insert(Client.players, player)
	local pg = new("PlayerGui")
	pg.Parent = player
	local bp = new("Backpack")
	bp.Parent = player
	local ps = new("PlayerScripts")
	ps.Parent = player
	Client.player = player

	-- scripts from src/
	local scripts = {}
	local src = opts.src
	for _, svc in fs.readDir(src) do
		if fs.isDir(src .. "/" .. svc) then
			local target = Client.services[svc] or game:FindFirstChild(svc)
			if target then
				mount(src .. "/" .. svc, target, scripts)
			end
		end
	end
	-- StarterPlayerScripts are copied into PlayerScripts on join
	local sps = Client.services.StarterPlayer:FindFirstChild("StarterPlayerScripts")
	if sps then
		for _, c in sps:GetChildren() do
			local clone = c:Clone()
			clone.Parent = ps
		end
	end

	-- remotes (the server creates them in Net.init)
	local remotes = new("Folder")
	remotes.Name = "Remotes"
	local netSrc = fs.readFile(src .. "/ReplicatedStorage/Shared/Net.luau")
	local namesBlock = string.match(netSrc, "Net%.Names = (%b{})")
	for name in string.gmatch(namesBlock, '"([%w_]+)"') do
		local r = new("RemoteEvent")
		r.Name = name
		r.Parent = remotes
	end
	remotes.Parent = Client.services.ReplicatedStorage

	Sim.makeEnv({ game = game, workspace = workspace, Workspace = workspace, settings = function()
		return { Rendering = { QualityLevel = Enum.QualityLevel.Automatic } }
	end, UserSettings = function()
		return {
			GetService = function()
				return { SavedQualityLevel = Enum.SavedQualitySetting.Automatic, GetUserInputService = function() end }
			end,
		}
	end })

	Sim.onFrame = function(dt)
		local rs = Client.services.RunService
		Sim.fireEvent(rs, "PreRender", dt)
		Sim.fireEvent(rs, "RenderStepped", dt)
		for _, fn in Client.renderBindings do
			Sim.task.spawn(fn, dt)
		end
		Sim.fireEvent(rs, "Stepped", Sim.now(), dt)
		Sim.fireEvent(rs, "PreSimulation", dt)
		Sim.fireEvent(rs, "PostSimulation", dt)
		Sim.fireEvent(rs, "Heartbeat", dt)
	end
	return Client
end

-- switch the simulated device's input: "Mouse" | "Touch" | "Gamepad"
function Client.setInput(mode)
	local uis = Client.services.UserInputService
	set(uis, "TouchEnabled", mode == "Touch")
	set(uis, "KeyboardEnabled", mode ~= "Touch")
	set(uis, "MouseEnabled", mode == "Mouse")
	set(uis, "GamepadEnabled", mode == "Gamepad")
	Client.lastInput = if mode == "Touch" then Enum.UserInputType.Touch elseif mode == "Gamepad" then Enum.UserInputType.Gamepad1 else Enum.UserInputType.MouseMovement
	Sim.fireEvent(uis, "LastInputTypeChanged", Client.lastInput)
end

function Client.spawnCharacter()
	-- like Roblox: the old character is removed (and destroyed) before the new one arrives
	local old = Client.player.Character
	if old then
		Sim.fireEvent(Client.player, "CharacterRemoving", old)
		old:Destroy()
	end
	local char = makeCharacter(Client.player)
	char.Parent = Client.workspace
	Client.player.Character = char
	Sim.fireEvent(Client.player, "CharacterAdded", char)
	return char
end

function Client.remote(name)
	return Client.services.ReplicatedStorage.Remotes:FindFirstChild(name)
end

-- server -> client
function Client.fire(name, ...)
	local r = Client.remote(name)
	assert(r, "no remote " .. name)
	Sim.fireEvent(r, "OnClientEvent", ...)
end

function Client.log(kind, ...)
	table.insert(Client.remoteLog, { kind, ... })
end

-- client -> server: overridden by scenarios (Client.server[name] = fn)
Client.server = {}
function Client.onServer(name, ...)
	Client.log(name, ...)
	local h = Client.server[name]
	if h then
		Sim.task.defer(h, ...)
	end
end

----------------------------------------------------------------------
-- input helpers
----------------------------------------------------------------------
local function inputObject(props)
	local o = new("InputObject")
	for k, v in props do
		Sim.data[o].extra[k] = v
	end
	return o
end

function Client.key(keyCode, processed)
	local uis = Client.services.UserInputService
	local input = inputObject({ KeyCode = keyCode, UserInputType = Enum.UserInputType.Keyboard, UserInputState = Enum.UserInputState.Begin, Position = Vector3.zero })
	Sim.fireEvent(uis, "InputBegan", input, processed == true)
	for name, a in Client.actions do
		for _, k in a.keys do
			if k == keyCode then
				Sim.task.spawn(a.fn, name, Enum.UserInputState.Begin, input)
			end
		end
	end
	local ended = inputObject({ KeyCode = keyCode, UserInputType = Enum.UserInputType.Keyboard, UserInputState = Enum.UserInputState.End, Position = Vector3.zero })
	Sim.fireEvent(uis, "InputEnded", ended, processed == true)
	for name, a in Client.actions do
		for _, k in a.keys do
			if k == keyCode then
				Sim.task.spawn(a.fn, name, Enum.UserInputState.End, ended)
			end
		end
	end
end

function Client.gamepadButton(keyCode)
	local uis = Client.services.UserInputService
	local input = inputObject({ KeyCode = keyCode, UserInputType = Enum.UserInputType.Gamepad1, UserInputState = Enum.UserInputState.Begin, Position = Vector3.zero })
	Sim.fireEvent(uis, "InputBegan", input, false)
	for name, a in Client.actions do
		for _, k in a.keys do
			if k == keyCode then
				Sim.task.spawn(a.fn, name, Enum.UserInputState.Begin, input)
			end
		end
	end
	Sim.fireEvent(uis, "InputEnded", inputObject({ KeyCode = keyCode, UserInputType = Enum.UserInputType.Gamepad1, UserInputState = Enum.UserInputState.End, Position = Vector3.zero }), false)
end

-- gamepad A on whatever GuiService has selected (activates it like Roblox does)
function Client.gamepadAccept()
	local sel = Client.services.GuiService.SelectedObject
	Client.gamepadButton(Enum.KeyCode.ButtonA)
	if sel and sel.Parent and sel:IsA("GuiButton") then
		Sim.fireEvent(sel, "Activated", inputObject({ KeyCode = Enum.KeyCode.ButtonA, UserInputType = Enum.UserInputType.Gamepad1, UserInputState = Enum.UserInputState.End, Position = Vector3.zero }), 1)
	end
	return sel
end

-- simulate a full mouse click on a GuiButton (hover, press, release, activate)
function Client.click(button)
	assert(button and Sim.isInstance(button), "click: not an instance")
	assert(button:IsA("GuiButton"), "click: not a GuiButton: " .. button:GetFullName())
	local x, y = 0, 0
	Sim.fireEvent(button, "MouseEnter", x, y)
	Sim.fireEvent(button, "InputBegan", inputObject({ UserInputType = Enum.UserInputType.MouseButton1, UserInputState = Enum.UserInputState.Begin, Position = Vector3.zero, KeyCode = Enum.KeyCode.Unknown }))
	Sim.fireEvent(button, "MouseButton1Down", x, y)
	Sim.fireEvent(button, "MouseButton1Up", x, y)
	Sim.fireEvent(button, "InputEnded", inputObject({ UserInputType = Enum.UserInputType.MouseButton1, UserInputState = Enum.UserInputState.End, Position = Vector3.zero, KeyCode = Enum.KeyCode.Unknown }))
	Sim.fireEvent(button, "MouseButton1Click")
	Sim.fireEvent(button, "Activated", inputObject({ UserInputType = Enum.UserInputType.MouseButton1, UserInputState = Enum.UserInputState.End, Position = Vector3.zero, KeyCode = Enum.KeyCode.Unknown }), 1)
	Sim.fireEvent(button, "MouseLeave", x, y)
end

-- simulate a tap (touch: no hover before, MouseEnter without MouseLeave like real devices)
function Client.tap(button)
	Sim.fireEvent(button, "MouseEnter", 0, 0)
	Sim.fireEvent(button, "InputBegan", inputObject({ UserInputType = Enum.UserInputType.Touch, UserInputState = Enum.UserInputState.Begin, Position = Vector3.zero, KeyCode = Enum.KeyCode.Unknown }))
	Sim.fireEvent(button, "MouseButton1Down", 0, 0)
	Sim.fireEvent(button, "MouseButton1Up", 0, 0)
	Sim.fireEvent(button, "InputEnded", inputObject({ UserInputType = Enum.UserInputType.Touch, UserInputState = Enum.UserInputState.End, Position = Vector3.zero, KeyCode = Enum.KeyCode.Unknown }))
	Sim.fireEvent(button, "Activated", inputObject({ UserInputType = Enum.UserInputType.Touch, UserInputState = Enum.UserInputState.End, Position = Vector3.zero, KeyCode = Enum.KeyCode.Unknown }), 1)
end

-- find a descendant by predicate
function Client.find(root, pred)
	for _, d in root:GetDescendants() do
		if pred(d) then
			return d
		end
	end
	return nil
end

function Client.findAll(root, pred)
	local out = {}
	for _, d in root:GetDescendants() do
		if pred(d) then
			table.insert(out, d)
		end
	end
	return out
end

-- the button whose (descendant) label text matches
function Client.buttonWithText(root, text)
	for _, d in root:GetDescendants() do
		if d:IsA("GuiButton") and Sim.isRendered(d) then
			if d:IsA("TextButton") and d.Text == text then
				return d
			end
			for _, l in d:GetDescendants() do
				if (l:IsA("TextLabel") or l:IsA("TextButton")) and l.Text == text then
					return d
				end
			end
		end
	end
	return nil
end

return Client
