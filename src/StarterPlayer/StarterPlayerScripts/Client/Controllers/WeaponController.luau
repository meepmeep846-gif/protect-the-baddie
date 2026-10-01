-- Weapons on the client: reads input, plays instant local FX + animations, asks the server to
-- fire, and plays everybody else's shots (sent by the server as "Weapon" FX events).
-- Works with mouse, touch (tap to shoot) and gamepad (R2 via Tool.Activated).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local State = require(script.Parent.Parent.Lib.State)
local FX = require(script.Parent.FXController)
local WeaponAnims = require(script.Parent.WeaponAnims)
local Sound = require(script.Parent.Parent.Lib.Sound)

local WeaponController = {}

local player = Players.LocalPlayer
local mouse = player:GetMouse()
local current = { tool = nil, id = nil, def = nil, holding = false, looping = false, conns = {} }
local lastShot = {}
local lastFlameSound = 0

local function muzzlePosition(tool)
	local a = tool:FindFirstChild("Muzzle", true)
	if a and a:IsA("Attachment") then
		return a.WorldPosition
	end
	local handle = tool:FindFirstChild("Handle")
	return handle and handle.Position
end

local function rootOf(char)
	return char and char:FindFirstChild("HumanoidRootPart")
end

local function flat(v)
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 0.01 then f.Unit else Vector3.new(0, 0, -1)
end

----------------------------------------------------------------------
-- visuals per weapon kind (shared by local prediction and other players' shots)
----------------------------------------------------------------------
local function heavyKind(def)
	return def.Kind == "Explosive" or def.Kind == "Pierce"
end

local function shotVisual(char, def, weaponId, payload, mine)
	local from = payload.from
	local tool = char and char:FindFirstChildOfClass("Tool")
	local muzzle = tool and muzzlePosition(tool) or from
	local vol = if mine then nil else 0.24
	local soundAt = function(name, pitch)
		if mine then
			Sound.play(name, nil, Sound.vary(pitch or 1, 0.05), 0.02)
		else
			Sound.at(name, muzzle, vol, Sound.vary(pitch or 1, 0.06), 160)
		end
	end
	if def.Kind == "Spread" then
		FX.pellets(muzzle, payload.ends or {}, def.Color)
		FX.muzzleFlash(muzzle, def.Color)
		soundAt(def.Sound, def.Pitch)
		if mine then
			FX.shake(0.3, 0.12)
		end
	elseif def.Kind == "Cone" then
		FX.flame(muzzle, payload.dir or flat(payload.to - muzzle), def.Range, def.Color)
		if os.clock() - lastFlameSound > 0.35 then
			lastFlameSound = os.clock()
			soundAt(def.Sound, def.Pitch)
		end
	elseif def.Kind == "Chain" then
		FX.lightning(muzzle, payload.points or {}, def.Color)
		FX.muzzleFlash(muzzle, def.Color)
		soundAt(def.Sound, def.Pitch)
		if mine then
			FX.shake(0.2, 0.1)
		end
	elseif def.Kind == "Boomerang" then
		FX.boomerang(muzzle, payload.to, payload.time or def.FlightTime, def.Color, char)
		soundAt(def.Sound, def.Pitch)
	elseif def.Kind ~= "Melee" then
		local thick = if def.Kind == "Pierce" then 0.45 elseif def.Kind == "Explosive" then 0.35 else 0.18
		local color = def.Color
		if def.Anim == "minigun" then
			color = Color3.fromHSV((os.clock() * 1.7) % 1, 0.55, 1)
			thick = 0.14
		end
		FX.tracer(muzzle, payload.to, color, thick)
		FX.muzzleFlash(muzzle, color)
		soundAt(def.Sound, def.Pitch)
		if mine and heavyKind(def) then
			FX.shake(0.35, 0.14)
		end
	end
end

----------------------------------------------------------------------
-- face the aim: snap toward the target on each shot, then hold that facing while firing
-- (so nobody fires out of their own back, and melee always lands where you clicked)
----------------------------------------------------------------------
local face = { dir = nil, untilT = 0, restore = false }

local function faceAim(aim, snap)
	local char = player.Character
	local root = rootOf(char)
	if not root or root.Anchored then
		return
	end
	local rel = Vector3.new(aim.X - root.Position.X, 0, aim.Z - root.Position.Z)
	if rel.Magnitude < 1 then
		return
	end
	face.dir = rel.Unit
	face.untilT = os.clock() + 0.45
	if snap then
		root.CFrame = CFrame.lookAt(root.Position, root.Position + face.dir)
	end
end

local function updateFacing(dt)
	local char = player.Character
	local root = rootOf(char)
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum then
		return
	end
	-- keep tracking the cursor while an automatic weapon is held down
	if current.holding and current.def and current.def.Auto and mouse.Hit then
		faceAim(mouse.Hit.Position, false)
	end
	if os.clock() < face.untilT and face.dir and hum.Health > 0 and not root.Anchored then
		if hum.AutoRotate then
			hum.AutoRotate = false
			face.restore = true
		end
		local look = root.CFrame.LookVector
		local yaw = math.atan2(-look.X, -look.Z)
		local want = math.atan2(-face.dir.X, -face.dir.Z)
		local diff = (want - yaw + math.pi) % (2 * math.pi) - math.pi
		if math.abs(diff) > 0.01 then
			root.CFrame = CFrame.new(root.Position) * CFrame.Angles(0, yaw + diff * math.min(1, dt * 22), 0)
		end
	elseif face.restore then
		face.restore = false
		hum.AutoRotate = true
	end
end

----------------------------------------------------------------------
-- local firing
----------------------------------------------------------------------
local function dash(def)
	local root = rootOf(player.Character)
	if not root then
		return
	end
	local look = flat(root.CFrame.LookVector)
	Sound.play("Dash", 0.35, 1.2)
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < 0.13 and root.Parent do
			local v = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = Vector3.new(look.X * def.Dash, v.Y, look.Z * def.Dash)
			RunService.Heartbeat:Wait()
		end
	end)
end

local function predictSpread(from, aim, def)
	local dir = (aim - from).Unit
	local right = dir:Cross(Vector3.yAxis)
	right = if right.Magnitude > 0.01 then right.Unit else Vector3.xAxis
	local up = right:Cross(dir).Unit
	local dist = math.min((aim - from).Magnitude, def.Range)
	local ends = {}
	for i = 1, def.Pellets do
		local a = (i / def.Pellets) * math.pi * 2 + math.random() * 0.6
		local r = if i == 1 then 0 else def.Spread * (0.45 + math.random() * 0.55)
		local d = (dir + right * math.cos(a) * r + up * math.sin(a) * r).Unit
		table.insert(ends, from + d * dist)
	end
	return ends
end

-- MAIN CHARACTER (Hype) makes every weapon fire faster while it lasts
local function hypeFireRate()
	local untilT = player:GetAttribute("HypeUntil")
	if not untilT or workspace:GetServerTimeNow() > untilT then
		return 0
	end
	local a = State.abilities
	local level = 1
	if a and a.slots then
		for i, id in a.slots do
			if id == "Hype" then
				level = a.levels[i] or 1
			end
		end
	end
	return Util.abilityStats("Hype", level).FireRate / 100
end

local function cooldownOf(def)
	return def.Cooldown * (1 - hypeFireRate())
end

local function fireOnce()
	local tool, id, def = current.tool, current.id, current.def
	local char = player.Character
	if not tool or not def or tool.Parent ~= char then
		return
	end
	local t = os.clock()
	if lastShot[id] and t - lastShot[id] < cooldownOf(def) then
		return
	end
	local aim = mouse.Hit and mouse.Hit.Position
	if not aim then
		return
	end
	lastShot[id] = t
	faceAim(aim, true)
	Net.get("Fire"):FireServer(id, aim)
	WeaponAnims.fire(char, id)

	if def.Kind == "Melee" then
		if def.Anim ~= "slash" then
			Sound.play(def.Sound or "Swing", 0.45, Sound.vary(def.Pitch or 1, 0.08))
		end
		if def.Dash then
			dash(def)
		end
		return
	end
	local from = muzzlePosition(tool)
	if not from then
		return
	end
	local delta = aim - from
	if delta.Magnitude > def.Range then
		aim = from + delta.Unit * def.Range
	end
	if def.Kind == "Chain" then
		-- the bolt comes back from the server (it knows who got chained); flick + sparkle now
		FX.muzzleFlash(from, def.Color)
		return
	end
	local payload = { from = from, to = aim }
	if def.Kind == "Spread" then
		payload.ends = predictSpread(from, aim, def)
	elseif def.Kind == "Cone" then
		payload.dir = flat(aim - from)
	elseif def.Kind == "Boomerang" then
		local root = rootOf(char)
		local start = if root then Vector3.new(from.X, root.Position.Y + 0.5, from.Z) else from
		payload.to = start + flat(aim - from) * def.Range
		payload.time = def.FlightTime
	end
	shotVisual(char, def, id, payload, true)
end

local function onActivated()
	local def = current.def
	if not def then
		return
	end
	current.holding = true
	if def.Auto then
		if current.looping then
			return
		end
		current.looping = true
		task.spawn(function()
			if def.SpinUp then
				-- minigun: barrels have to get going before the party starts
				WeaponAnims.setSpinning(player.Character, true)
				Sound.play("MinigunSpin", 0.45)
				local t0 = os.clock()
				while current.holding and os.clock() - t0 < def.SpinUp do
					task.wait()
				end
			end
			while current.holding and current.tool and current.tool.Parent == player.Character do
				fireOnce()
				task.wait(cooldownOf(def))
			end
			WeaponAnims.setSpinning(player.Character, false)
			current.looping = false
		end)
	else
		fireOnce()
	end
end

local function onDeactivated()
	current.holding = false
end

local function unequip()
	for _, c in current.conns do
		c:Disconnect()
	end
	current.conns = {}
	current.tool = nil
	current.id = nil
	current.def = nil
	current.holding = false
	mouse.Icon = ""
	WeaponAnims.setSpinning(player.Character, false)
end

local function equip(tool)
	unequip()
	local id = tool:GetAttribute("WeaponId")
	if not id or not Config.Weapons[id] then
		return
	end
	-- the weapon's real stats for this player (level + evolution), same math as the server
	local data = State.data
	local level = tool:GetAttribute("Level") or (data and data.weaponLevels and data.weaponLevels[id]) or 1
	local evolved = tool:GetAttribute("Evolved") == true
	local def = Util.weaponStats(id, level, evolved)
	local skin = Config.Cosmetics[tool:GetAttribute("Skin") or ""]
	if skin then
		-- skins tint the shots too
		def = table.clone(def)
		def.Color = skin.B
	end
	current.tool = tool
	current.id = id
	current.def = def
	table.insert(current.conns, tool.Activated:Connect(onActivated))
	table.insert(current.conns, tool.Deactivated:Connect(onDeactivated))
	if def.Kind ~= "Melee" then
		mouse.Icon = "rbxasset://textures/GunCursor.png"
	end
end

local function hookCharacter(character)
	unequip()
	character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") and child:GetAttribute("WeaponId") then
			equip(child)
		end
	end)
	character.ChildRemoved:Connect(function(child)
		if child == current.tool then
			unequip()
		end
	end)
	for _, child in character:GetChildren() do
		if child:IsA("Tool") and child:GetAttribute("WeaponId") then
			equip(child)
		end
	end
end

----------------------------------------------------------------------
-- other players' shots (and server-resolved chain lightning for our own)
----------------------------------------------------------------------
local function onWeaponEvent(shooter, weaponId, payload)
	local def = Config.Weapons[weaponId]
	if not def or typeof(payload) ~= "table" or typeof(shooter) ~= "Instance" or not shooter:IsA("Player") then
		return
	end
	local char = (shooter :: Player).Character
	local held = char and char:FindFirstChildOfClass("Tool")
	if held and held:GetAttribute("WeaponId") == weaponId then
		def = Util.weaponStats(weaponId, held:GetAttribute("Level") or 1, held:GetAttribute("Evolved") == true) or def
	end
	if shooter == player then
		if def.Kind == "Chain" then
			shotVisual(char, def, weaponId, payload, true)
		end
		return
	end
	if not char then
		return
	end
	local root = rootOf(char)
	local cam = workspace.CurrentCamera
	if root and cam and (root.Position - cam.CFrame.Position).Magnitude > 260 then
		return
	end
	WeaponAnims.fire(char, weaponId)
	if def.Kind == "Melee" then
		if root and def.Anim ~= "slash" then
			Sound.at(def.Sound or "Swing", root.Position, 0.3, Sound.vary(def.Pitch or 1, 0.08), 110)
		end
		return
	end
	if payload.from then
		shotVisual(char, def, weaponId, payload, false)
	end
end

function WeaponController.init()
	player.CharacterAdded:Connect(function(character)
		face.untilT = 0
		face.restore = false
		hookCharacter(character)
	end)
	if player.Character then
		hookCharacter(player.Character)
	end
	RunService.PreSimulation:Connect(updateFacing)
	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c)
		if kind == "Weapon" then
			onWeaponEvent(a, b, c)
		end
	end)
end

return WeaponController
