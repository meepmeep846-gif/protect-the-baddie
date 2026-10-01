-- Cinematics: the trailer-style intro after the loading screen, and a short arena fly-in the
-- first time you start a match each session. 100% client-side and always skippable.
--
-- Intro:  sky drop onto the lobby -> "MEET THE BADDIE" close-up -> ZOMBIES. DINOS. BRAINROTS.
--         (local-only monsters marching out of an arena gate) -> squad-up portal -> title slam
--         -> camera flies back behind you.
-- Match:  aerial swoop over the arena -> Baddie strikes a pose -> back to you.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Models = require(Shared.Models)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local Sound = require(Lib.Sound)
local State = require(Lib.State)
local Animator = require(script.Parent.Animator)

local Cinematics = {}

local player = Players.LocalPlayer
local C = Config.Colors
local V = Vector3.new

local gui, topBar, bottomBar, caption, stampLayer, skipBtn, flashFrame
local playing, cancelled = false, false
local shakeUntil, shakePower = 0, 0
local savedFov = 70
local controls = nil
local frozenRoot = nil
local localFolder = nil
local walkers = {}
local walkConn = nil
local matchIntroDone = false

local function easeOut(a)
	return 1 - (1 - a) ^ 3
end

local function easeInOut(a)
	return if a < 0.5 then 4 * a * a * a else 1 - (-2 * a + 2) ^ 3 / 2
end

local function flat(v)
	local f = V(v.X, 0, v.Z)
	return if f.Magnitude > 0.01 then f.Unit else V(0, 0, 1)
end

----------------------------------------------------------------------
-- ui
----------------------------------------------------------------------
local function buildGui()
	local create = UIKit.create
	gui = create("ScreenGui", {
		Name = "PTB_Cinema",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = 900,
		Enabled = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	stampLayer = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 5, Parent = gui })
	topBar = create("Frame", { BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0, Size = UDim2.fromScale(1, 0), ZIndex = 8, Parent = gui })
	bottomBar = create("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 0),
		ClipsDescendants = true,
		ZIndex = 8,
		Parent = gui,
	})
	caption = create("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.8, 0.42),
		BackgroundTransparency = 1,
		Font = Enum.Font.FredokaOne,
		TextScaled = true,
		TextColor3 = Color3.new(1, 1, 1),
		TextTransparency = 1,
		Text = "",
		ZIndex = 9,
		Parent = bottomBar,
	})
	-- SKIP: the shared button + a key hint (Space / gamepad B), scaled like the rest of the UI
	-- and kept clear of the Roblox top bar
	skipBtn = create("Frame", { Name = "Skip", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Size = UDim2.fromOffset(150, 48), ZIndex = 12, Visible = false, Parent = gui })
	local skipScale = create("UIScale", { Parent = skipBtn })
	local skip = UIKit.Button(skipBtn, "SKIP", {
		name = "SkipButton",
		color = Theme.Base,
		size = UDim2.fromScale(1, 1),
		z = 12,
		sound = false,
		onClick = function()
			cancelled = true
		end,
	})
	skip.Label.AnchorPoint = Vector2.new(1, 0.5)
	skip.Label.Position = UDim2.new(1, -16, 0.5, 0)
	skip.Label.Size = UDim2.new(1, -60, 0.56, 0)
	UIKit.keyCap(skip.Face, { key = Enum.KeyCode.Space, pad = Enum.KeyCode.ButtonB, pos = UDim2.new(0, 10, 0.5, 0), anchor = Vector2.new(0, 0.5), size = UDim2.fromOffset(44, 26), z = skip.contentZ + 3, max = 13 })
	UIKit.onLayout(function()
		skipScale.Scale = UIKit.scale()
		skipBtn.Position = UDim2.new(1, -18, 0, GuiService:GetGuiInset().Y + 10)
	end)
	flashFrame = create("Frame", {
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 20,
		Parent = gui,
	})
	UserInputService.InputBegan:Connect(function(input)
		if playing and (input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Space) then
			cancelled = true
		end
	end)
end

local function letterbox(on, time)
	local h = if on then 0.12 else 0
	UIKit.tween(topBar, time or 0.4, { Size = UDim2.fromScale(1, h) }, Enum.EasingStyle.Quad)
	UIKit.tween(bottomBar, time or 0.4, { Size = UDim2.fromScale(1, h) }, Enum.EasingStyle.Quad)
end

local function shake(power, duration)
	shakePower = math.max(if os.clock() < shakeUntil then shakePower else 0, power)
	shakeUntil = math.max(shakeUntil, os.clock() + duration)
end

local function flash(from)
	flashFrame.BackgroundTransparency = from or 0.6
	UIKit.tween(flashFrame, 0.3, { BackgroundTransparency = 1 })
end

local function say(text)
	caption.Text = text
	caption.TextTransparency = 1
	UIKit.tween(caption, 0.3, { TextTransparency = 0 })
end

local function unsay()
	UIKit.tween(caption, 0.25, { TextTransparency = 1 })
end

-- big trailer word that slams onto the screen
local function stamp(text, color, opts)
	if cancelled or not playing then
		return
	end
	opts = opts or {}
	local l = UIKit.create("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(opts.x or 0.5, opts.y or 0.5),
		Size = UDim2.fromScale(opts.w or 0.8, opts.h or 0.15),
		BackgroundTransparency = 1,
		Font = Enum.Font.LuckiestGuy,
		TextScaled = true,
		Text = text,
		TextColor3 = color,
		Rotation = opts.rot or -4,
		ZIndex = 6,
		Parent = stampLayer,
	})
	local st = UIKit.create("UIStroke", { Thickness = opts.stroke or 5, Color = Color3.fromRGB(20, 8, 32), LineJoinMode = Enum.LineJoinMode.Round, Parent = l })
	local sc = UIKit.create("UIScale", { Scale = 2.6, Parent = l })
	UIKit.tween(sc, 0.2, { Scale = 1 }, Enum.EasingStyle.Back)
	if opts.sound ~= false then
		Sound.play(opts.sound or "Impact", opts.volume or 0.55, Sound.vary(1, 0.05), 0.05)
	end
	shake(opts.shake or 0.45, 0.2)
	flash(opts.flash or 0.75)
	task.delay(opts.hold or 0.8, function()
		UIKit.tween(l, 0.22, { TextTransparency = 1 })
		UIKit.tween(st, 0.22, { Transparency = 1 })
		UIKit.tween(sc, 0.22, { Scale = 1.3 })
		task.wait(0.25)
		l:Destroy()
	end)
end

local function later(delay, fn, ...)
	local args = table.pack(...)
	task.delay(delay, function()
		if playing and not cancelled then
			fn(table.unpack(args, 1, args.n))
		end
	end)
end

----------------------------------------------------------------------
-- camera
----------------------------------------------------------------------
-- runs fn(a) every frame for `dur` seconds; fn returns (CFrame, fov). false if skipped.
local function shot(dur, fn)
	local cam = workspace.CurrentCamera
	local t0 = os.clock()
	while not cancelled do
		local a = math.clamp((os.clock() - t0) / dur, 0, 1)
		local cf, fov = fn(a)
		local t = os.clock()
		if t < shakeUntil then
			local p = shakePower * math.clamp((shakeUntil - t) * 4, 0, 1)
			cf *= CFrame.new((math.random() - 0.5) * p, (math.random() - 0.5) * p, 0)
		end
		cam.CameraType = Enum.CameraType.Scriptable
		cam.CFrame = cf
		if fov then
			cam.FieldOfView = fov
		end
		if a >= 1 then
			return true
		end
		RunService.RenderStepped:Wait()
	end
	return false
end

local function behindPlayer()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return workspace.CurrentCamera.CFrame
	end
	local look = flat(root.CFrame.LookVector)
	return CFrame.lookAt(root.Position - look * 12 + V(0, 4.5, 0), root.Position + V(0, 1.5, 0))
end

local function returnToPlayer(dur)
	local cam = workspace.CurrentCamera
	local from, fov0 = cam.CFrame, cam.FieldOfView
	local target = behindPlayer()
	return shot(dur, function(a)
		local e = easeInOut(a)
		return from:Lerp(target, e), fov0 + (savedFov - fov0) * e
	end)
end

----------------------------------------------------------------------
-- begin / end
----------------------------------------------------------------------
local function getControls()
	if controls then
		return controls
	end
	local ok, module = pcall(function()
		local scripts = player:FindFirstChild("PlayerScripts")
		local module = scripts and scripts:FindFirstChild("PlayerModule")
		return if module then (require :: any)(module) else nil
	end)
	if ok and module then
		controls = module:GetControls()
	end
	return controls
end

local function begin()
	playing = true
	cancelled = false
	local cam = workspace.CurrentCamera
	savedFov = cam.FieldOfView
	cam.CameraType = Enum.CameraType.Scriptable
	local screen = UIKit.screen()
	screen.Enabled = false
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false)
	end)
	-- keep the player still while the camera is busy (anchor as a fallback for custom control scripts)
	local c = getControls()
	if c then
		c:Disable()
	else
		local char = player.Character
		frozenRoot = char and char:FindFirstChild("HumanoidRootPart")
		if frozenRoot then
			frozenRoot.Anchored = true
		end
	end
	gui.Enabled = true
	letterbox(true, 0.35)
	skipBtn.Visible = true
end

local function finish()
	for _, w in walkers do
		w.model:Destroy()
	end
	walkers = {}
	if walkConn then
		walkConn:Disconnect()
		walkConn = nil
	end
	local cam = workspace.CurrentCamera
	cam.CameraType = Enum.CameraType.Custom
	cam.FieldOfView = savedFov
	unsay()
	letterbox(false, 0.3)
	skipBtn.Visible = false
	for _, child in stampLayer:GetChildren() do
		child:Destroy()
	end
	local screen = UIKit.screen()
	screen.Enabled = true
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, true)
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false) -- WeaponBar owns the hotbar
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false) -- the HUD shows your health
	end)
	local c = getControls()
	if c then
		c:Enable()
	end
	if frozenRoot then
		frozenRoot.Anchored = false
		frozenRoot = nil
	end
	playing = false
	task.delay(0.35, function()
		if not playing then
			gui.Enabled = false
		end
	end)
end

----------------------------------------------------------------------
-- intro (after the loading screen)
----------------------------------------------------------------------
local function stagingOrigin()
	local world = workspace:FindFirstChild("World")
	local arenas = world and world:FindFirstChild("Arenas")
	if not arenas then
		return nil
	end
	-- the last arena is the least likely to have a match running in it
	local best, bestIndex = nil, -1
	for _, a in arenas:GetChildren() do
		local index = tonumber(string.match(a.Name, "%d+")) or 0
		local stage = a:FindFirstChild("Stage")
		if stage and index > bestIndex then
			best, bestIndex = stage.Position - V(0, 0.5, 0), index
		end
	end
	return best
end

local MARCH = {
	{ id = "ConeZombie", x = -7, z = 92, speed = 6.5, word = "ZOMBIES.", family = "Zombie", sound = "Zombie1" },
	{ id = "Raptor", x = 0, z = 96, speed = 9, word = "DINOS.", family = "Dino", sound = "DinoRoar" },
	{ id = "Sharkini", x = 7, z = 92, speed = 7.5, word = "BRAINROTS.", family = "Brainrot", sound = "Quirky" },
}

local function spawnMarchers(origin)
	localFolder = localFolder or Instance.new("Folder")
	localFolder.Name = "CinematicActors"
	localFolder.Parent = workspace
	for _, spec in MARCH do
		local def = Config.Enemies[spec.id]
		if def then
			local ok, model, hum, root = pcall(Models.enemy, def.Model, 1)
			if ok and model and root then
				root.Anchored = true
				if hum then
					hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
				end
				local rootH = model:GetAttribute("RootHeight") or 3
				local pos = origin + V(spec.x, 0, spec.z)
				model:PivotTo(CFrame.lookAt(pos + V(0, rootH, 0), pos + V(0, rootH, -1)))
				model.Parent = localFolder
				Animator.track(model, spec.speed)
				table.insert(walkers, { model = model, pos = pos, speed = spec.speed, rootH = rootH, spec = spec })
			end
		end
	end
	walkConn = RunService.RenderStepped:Connect(function(dt)
		for _, w in walkers do
			w.pos -= V(0, 0, w.speed * dt)
			w.model:PivotTo(CFrame.lookAt(w.pos + V(0, w.rootH, 0), w.pos + V(0, w.rootH, -1)))
		end
	end)
end

local function headOf(model)
	local head = model:FindFirstChild("Head", true)
	return if head and head:IsA("BasePart") then head.Position else model:GetPivot().Position + V(0, 3, 0)
end

local function introSequence()
	local world = workspace:WaitForChild("World", 10)
	local lobby = world and world:FindFirstChild("Lobby")
	local sign = lobby and lobby:FindFirstChild("Sign")
	local signPos = if sign then sign.Position else V(0, 40, -80)
	local baddie = CollectionService:GetTagged("LobbyBaddie")[1]
	local portalDisk = CollectionService:GetTagged("PortalDisk")[1]

	-- 1. sky drop onto the lobby
	Sound.play("Whoosh", 0.5, 0.8)
	later(0.5, say, "In a world full of brainrot...")
	local skyFrom = CFrame.lookAt(V(70, 95, 120), V(0, 25, -40))
	local skyTo = CFrame.lookAt(signPos + V(0, 2, 95), signPos + V(0, -4, 0))
	if not shot(2.6, function(a)
		local e = easeInOut(a)
		return skyFrom:Lerp(skyTo, e), 70 - 15 * e
	end) then
		return
	end

	-- 2. meet the Baddie
	unsay()
	local H = if baddie then headOf(baddie) else V(0, 20, -55)
	if baddie then
		Animator.cue(baddie, "HairFlip")
	end
	later(0.4, stamp, "MEET THE BADDIE", C.Pink, { y = 0.76, h = 0.13, hold = 1.7 })
	later(1.3, say, "\"Finally. A bodyguard. Don't mess this up.\"")
	later(1.3, function()
		if baddie then
			Animator.say(baddie, "Finally. A bodyguard.")
		end
	end)
	local bFrom = CFrame.lookAt(H + V(9, -3, 20), H + V(0, -1.5, 0))
	local bTo = CFrame.lookAt(H + V(-2.5, -2, 11), H + V(0, -0.8, 0))
	if not shot(3.0, function(a)
		local e = easeOut(a)
		return bFrom:Lerp(bTo, e), 45 - 7 * e
	end) then
		return
	end
	unsay()

	-- 3. the threat: local-only monsters marching out of an arena gate
	local origin = stagingOrigin()
	if origin then
		spawnMarchers(origin)
		for _, w in walkers do
			local color = Config.FamilyColors[w.spec.family] or C.White
			later(0.05, stamp, w.spec.word, color, { y = 0.78, h = 0.17, hold = 0.75, shake = 0.7 })
			Sound.play(w.spec.sound, 0.45, Sound.vary(1, 0.05))
			Animator.attack(w.model)
			if not shot(1.0, function(a)
				local head = headOf(w.model)
				return CFrame.lookAt(head + V(2.2 - a * 0.6, 0.4, -7.5 + a * 1.4), head), 50
			end) then
				return
			end
		end
		later(0.1, stamp, "...AND THEY ALL WANT HER.", C.Red, { y = 0.8, h = 0.11, hold = 1.0, sound = "BossAlert", volume = 0.45 })
		if not shot(1.4, function(a)
			return CFrame.lookAt(origin + V(0, 2.2, 40 - a * 2), origin + V(0, 6, 80)), 62
		end) then
			return
		end
	end

	-- 4. squad up at the portal
	if portalDisk then
		local P = portalDisk.Position
		local front = flat(V(0, 0, 22) - P)
		local base = math.atan2(front.X, front.Z)
		later(0.15, stamp, "SQUAD UP.", C.Cyan, { y = 0.78, h = 0.14, hold = 0.85 })
		later(1.15, stamp, "PROTECT HER.", C.Pink, { y = 0.78, h = 0.14, hold = 0.9 })
		Sound.play("Whoosh", 0.4, 1.1)
		if not shot(2.3, function(a)
			local ang = base - 0.5 + a * 1.0
			return CFrame.lookAt(P + V(math.sin(ang) * 26, 4 - a * 2, math.cos(ang) * 26), P), 62
		end) then
			return
		end
	end

	-- 5. title slam
	later(0.25, stamp, "PROTECT THE BADDIE", C.Yellow, { y = 0.42, h = 0.2, w = 0.9, hold = 1.5, sound = "BigImpact", volume = 0.6, shake = 1.1, rot = -3, flash = 0.4 })
	local tFrom = CFrame.lookAt(V(0, 22, 34), V(0, 26, -80))
	local tTo = CFrame.lookAt(V(0, 21, 22), V(0, 25, -80))
	if not shot(2.0, function(a)
		local e = easeOut(a)
		return tFrom:Lerp(tTo, e), 60
	end) then
		return
	end

	-- 6. back to you
	returnToPlayer(1.0)
end

local function playIntro()
	if playing then
		return
	end
	begin()
	local ok, err = pcall(introSequence)
	if not ok then
		warn("[Cinematics] intro failed: " .. tostring(err))
	end
	finish()
	player:SetAttribute("PTB_IntroDone", true)
	UIKit.toast("Walk into the portal or press PLAY to start!", "Pink", "play")
end

----------------------------------------------------------------------
-- first match of the session: quick arena fly-in
----------------------------------------------------------------------
local function myArenaBaddie()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return nil
	end
	for _, m in CollectionService:GetTagged("Baddie") do
		if m:IsA("Model") and (m:GetPivot().Position - root.Position).Magnitude < 120 then
			return m
		end
	end
	return nil
end

local function matchSequence(baddie)
	local O = baddie:GetPivot().Position
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local toPlayer = if root then flat(root.Position - O) else V(0, 0, 1)
	later(0.35, stamp, "WAVE 1 INCOMING", C.Red, { y = 0.78, h = 0.13, hold = 1.0, sound = "BossAlert", volume = 0.45 })
	local aFrom = CFrame.lookAt(O + V(60, 70, 60), O + V(0, 3, 0))
	local aTo = CFrame.lookAt(O + toPlayer * 26 + V(0, 16, 0), O + V(0, 5, 0))
	if not shot(1.7, function(a)
		local e = easeInOut(a)
		return aFrom:Lerp(aTo, e), 65 - 10 * e
	end) then
		return
	end
	Animator.cue(baddie, "Pose")
	later(0.15, stamp, "PROTECT HER!", C.Pink, { y = 0.78, h = 0.13, hold = 0.9 })
	local H = headOf(baddie)
	local bFrom = CFrame.lookAt(H + toPlayer * 12 + V(2, -1, 0), H)
	local bTo = CFrame.lookAt(H + toPlayer * 7 + V(0.5, -0.6, 0), H + V(0, -0.5, 0))
	if not shot(1.3, function(a)
		local e = easeOut(a)
		return bFrom:Lerp(bTo, e), 50 - 6 * e
	end) then
		return
	end
	returnToPlayer(0.7)
end

local function playMatchIntro()
	if matchIntroDone or playing then
		return
	end
	-- give the server a moment to place us and spawn her
	local t0 = os.clock()
	local baddie = nil
	while os.clock() - t0 < 4 do
		baddie = myArenaBaddie()
		if baddie then
			break
		end
		task.wait(0.1)
	end
	if not baddie or not State.inMatch or (State.match and State.match.state ~= "Starting") then
		return
	end
	matchIntroDone = true
	begin()
	local ok, err = pcall(matchSequence, baddie)
	if not ok then
		warn("[Cinematics] match intro failed: " .. tostring(err))
	end
	finish()
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function Cinematics.init()
	buildGui()
	State.InMatchChanged:Connect(function(inMatch)
		if inMatch and not matchIntroDone then
			task.spawn(playMatchIntro)
		end
	end)
end

function Cinematics.start()
	-- wait for the loading screen to hand over (or for there to be no loading screen at all)
	local t0 = os.clock()
	while not player:GetAttribute("PTB_Loaded") do
		if os.clock() - t0 > 3 and not player.PlayerGui:FindFirstChild("PTB_Loading") then
			break
		end
		task.wait(0.1)
	end
	local char = player.Character or player.CharacterAdded:Wait()
	char:WaitForChild("HumanoidRootPart", 10)
	if State.inMatch then
		pcall(function()
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, true)
			StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false) -- WeaponBar owns the hotbar
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false) -- the HUD shows your health
		end)
		player:SetAttribute("PTB_IntroDone", true)
		return
	end
	task.wait(0.2)
	playIntro()
end

return Cinematics
