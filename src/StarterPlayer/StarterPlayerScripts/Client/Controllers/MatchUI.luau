-- MatchUI: the in-match HUD.
--   Top centre:   wave + objective line, THE BADDIE's health (the thing you protect), boss bar
--   Top left:     this run's coins / kills / gems / XP, map + difficulty, the squad (with HP)
--   Bottom left:  YOUR health (respawn countdown when you're down)
--   Bottom right: abilities (Q / E / R, X / Y / B on a controller; a thumb column on touch)
--   Bottom:       XP bar (the weapon hotbar is WeaponBar.luau)
--   Overlays:     wave banners, boss intro, new-enemy cards, combo meter, killstreaks,
--                 announcer, hitmarker, flying coins / gems, low-HP vignette, revive popup,
--                 and the game-over recap.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local MarketplaceService = game:GetService("MarketplaceService")
local GuiService = game:GetService("GuiService")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local State = require(Lib.State)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)

local MatchUI = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme

-- gamepad buttons for the three ability slots (keyboard keys come from Config.LoadoutKeys)
local PAD_KEYS = { Enum.KeyCode.ButtonX, Enum.KeyCode.ButtonY, Enum.KeyCode.ButtonB }

local hud
local top = {} -- wave, sub, baddie, boss
local lastVictory = false -- how the last run ended (the headline says VICTORY! or GAME OVER)
local run = {} -- coins, kills, gems, xp, pill, mode
local squad = {} -- frame, rows
local vitals = {} -- frame, bar, label, status
local abilityHolder
local abilityButtons = {} -- [slot] = refs
local slotSig = nil
local mouse = player:GetMouse()
local announce = {}
local banner = {}
local comboUI = {}
local multiLabel, streakLabel
local intro = {}
local newEnemyCard
local hitmarker
local revive = {}
local xp = {}
local vignette, vignetteEdges = nil, {}
local gameOver, go = nil, {}
local lastBaddieHp = nil
local combo = { count = 0, expire = 0, window = 4 }
local seenEnemies = {}
local flyingCount = 0
local thumbCache = {}
local waveStartEnemies = 0
local waveSeen = nil
local lastState = nil

local TIERS = {
	{ at = 0, color = T.Text },
	{ at = 10, color = T.Accent.Yellow },
	{ at = 25, color = T.Accent.Orange },
	{ at = 50, color = T.Accent.Pink },
	{ at = 100, color = T.Accent.Purple },
	{ at = 200, color = T.Accent.Cyan },
}

local function tierColor(n)
	local c = T.Text
	for _, t in TIERS do
		if n >= t.at then
			c = t.color
		end
	end
	return c
end

local function thumbnail(userId, image)
	if thumbCache[userId] then
		image.Image = thumbCache[userId]
		return
	end
	task.spawn(function()
		local ok, url = pcall(Players.GetUserThumbnailAsync, Players, userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
		if ok then
			thumbCache[userId] = url
			if image.Parent then
				image.Image = url
			end
		end
	end)
end

local function healthColor(frac)
	if frac > 0.6 then
		return T.Success
	elseif frac > 0.3 then
		return T.Accent.Yellow
	end
	return T.Danger
end

-- a translucent ink card for HUD clusters (readable over any scene)
local function hudCard(parent, props)
	local f = create("Frame", {
		Name = props.name,
		BackgroundColor3 = T.Ink,
		BackgroundTransparency = props.transparency or 0.2,
		Size = props.size,
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		ZIndex = props.z or 1,
		Visible = props.visible ~= false,
		Parent = parent,
	})
	UIKit.corner(f, props.radius or T.Radius.L)
	UIKit.stroke(f, props.strokeSize or T.Stroke.Base, props.stroke or T.Ink, true)
	return f
end

----------------------------------------------------------------------
-- aiming + abilities
----------------------------------------------------------------------
-- where abilities aim: the mouse on PC, the middle of the screen on touch / controller
local function aimPoint()
	if UIKit.inputMode() == "Mouse" and mouse.Hit then
		return mouse.Hit.Position
	end
	local cam = workspace.CurrentCamera
	local ray = cam:ViewportPointToRay(cam.ViewportSize.X / 2, cam.ViewportSize.Y / 2)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { player.Character }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 300, params)
	return if hit then hit.Position else ray.Origin + ray.Direction * 60
end

local function quickCharge()
	return Util.perk(State.data and State.data.perks, "QuickCharge") / 100
end

local function slotReady(slot)
	local a = State.abilities
	local id = a and a.slots and a.slots[slot]
	if not id then
		return false
	end
	if id == "Nuke" then
		return (a.nukeCharge or 0) >= (a.nukeNeed or 1)
	end
	return workspace:GetServerTimeNow() >= ((a.ready and a.ready[slot]) or 0)
end

-- SLAY DASH moves you right away (your client owns your character); the server does the damage
local function dashLocal(aim, distance)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local d = Vector3.new(aim.X - root.Position.X, 0, aim.Z - root.Position.Z)
	local dir = if d.Magnitude > 1 then d.Unit else Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
	root.CFrame = CFrame.lookAt(root.Position, root.Position + dir)
	local speed = distance / 0.28
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < 0.28 and root.Parent do
			local v = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = Vector3.new(dir.X * speed, math.max(v.Y, 0), dir.Z * speed)
			RunService.Heartbeat:Wait()
		end
		local v = root.AssemblyLinearVelocity
		root.AssemblyLinearVelocity = Vector3.new(v.X * 0.2, v.Y, v.Z * 0.2)
	end)
end

local function useSlot(slot)
	if not State.inMatch then
		return
	end
	local a = State.abilities
	local id = a and a.slots and a.slots[slot]
	if not id then
		return
	end
	local refs = abilityButtons[slot]
	if not slotReady(slot) then
		if refs then
			UIKit.shake(refs.holder, 5, 0.2)
		end
		Sound.play("BonkAlt", 0.2, 1.6, 0.15)
		return
	end
	local aim = aimPoint()
	if id == "Dash" then
		local level = a.levels and a.levels[slot] or 1
		dashLocal(aim, Util.abilityStats("Dash", level).Distance)
	end
	if refs then
		UIKit.punch(refs.holder, 0.86, 0.25)
	end
	Net.get("UseAbility"):FireServer(slot, aim)
end

----------------------------------------------------------------------
-- top centre: wave + baddie + boss
----------------------------------------------------------------------
local function buildTop()
	local frame = create("Frame", {
		Name = "Objective",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(520, 162),
		BackgroundTransparency = 1,
		Parent = hud,
	})
	top.frame = frame
	top.scale = create("UIScale", { Parent = frame })
	top.wave = UIKit.label(frame, "WAVE 1", { style = "hudTitle", size = UDim2.new(1, 0, 0, 46), max = 44, stroke = 3.5, name = "Wave" })
	local subRow = create("Frame", { Name = "Sub", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 46), Size = UDim2.new(1, 0, 0, 24), Parent = frame })
	UIKit.list(subRow, { horizontal = true, gap = 6, alignX = "Center", alignY = "Center" })
	top.subIcon = UIKit.icon(subRow, "skull", 20, nil, { order = 1 })
	top.sub = UIKit.label(subRow, "", { style = "hud", size = UDim2.fromOffset(320, 22), max = 20, order = 2, color = T.Accent.Cyan })
	top.sub.AutomaticSize = Enum.AutomaticSize.X
	top.sub.Size = UDim2.fromOffset(0, 22)
	top.sub.TextScaled = false
	top.sub.TextWrapped = false
	top.sub.TextSize = 20
	-- THE BADDIE
	local baddie = create("Frame", { Name = "Baddie", BackgroundTransparency = 1, Position = UDim2.new(0.5, 0, 0, 76), AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.fromOffset(480, 42), Parent = frame })
	top.baddie = UIKit.bar(baddie, { pos = UDim2.fromOffset(26, 0), size = UDim2.new(1, -26, 1, 0), color = T.Accent.Pink, text = "THE BADDIE", radius = 14, maxText = 22, strokeSize = 3 })
	local heart = create("Frame", { Name = "HeartBadge", BackgroundColor3 = T.Ink, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 26, 0.5, 0), Size = UDim2.fromOffset(56, 56), ZIndex = 8, Parent = baddie })
	UIKit.corner(heart, "full")
	UIKit.stroke(heart, T.Stroke.Base, T.Accent.Pink, true)
	top.heart = UIKit.icon(heart, "heart", UDim2.fromScale(0.72, 0.72), UDim2.fromScale(0.5, 0.54), { anchor = Vector2.new(0.5, 0.5), z = 9 })
	top.heartBadge = heart
	top.baddieHolder = baddie
	-- boss
	local boss = create("Frame", { Name = "Boss", BackgroundTransparency = 1, Position = UDim2.new(0.5, 0, 0, 128), AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.fromOffset(430, 32), Visible = false, Parent = frame })
	top.boss = UIKit.bar(boss, { pos = UDim2.fromOffset(20, 0), size = UDim2.new(1, -20, 1, 0), color = T.Danger, text = "BOSS", radius = 12, maxText = 18, strokeSize = 3 })
	local skull = create("Frame", { BackgroundColor3 = T.Ink, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 20, 0.5, 0), Size = UDim2.fromOffset(44, 44), ZIndex = 8, Parent = boss })
	UIKit.corner(skull, "full")
	UIKit.stroke(skull, T.Stroke.Base, T.Danger, true)
	UIKit.icon(skull, "skull", UDim2.fromScale(0.7, 0.7), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 9 })
	top.bossHolder = boss
end

----------------------------------------------------------------------
-- top left: run stats, mode, squad
----------------------------------------------------------------------
local function statChip(parent, icon, order, color, width)
	local chip = create("Frame", { Name = icon, BackgroundTransparency = 1, Size = UDim2.fromOffset(width, 40), LayoutOrder = order, Parent = parent })
	UIKit.icon(chip, icon, 30, UDim2.new(0, 0, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
	local label = UIKit.label(chip, "0", { style = "hud", font = T.Font.Display, size = UDim2.new(1, -34, 0.72, 0), pos = UDim2.new(0, 34, 0.5, 0), anchor = Vector2.new(0, 0.5), alignX = "Left", color = color, max = 24, z = 3, stroke = 2.5 })
	return chip, label
end

local function buildRun()
	local pill = hudCard(hud, { name = "RunStats", size = UDim2.fromOffset(330, 48), pos = UDim2.fromOffset(T.Margin, 10), radius = 24, stroke = T.Accent.Yellow })
	UIKit.list(pill, { horizontal = true, gap = 4, alignY = "Center" })
	UIKit.padding(pill, 0, { left = 10, right = 8 })
	local coinChip
	coinChip, run.coins = statChip(pill, "coin", 1, T.Coin, 96)
	run.coinChip = coinChip
	local _, k = statChip(pill, "skull", 2, T.Text, 70)
	run.kills = k
	local gemChip, g = statChip(pill, "gem", 3, T.Gem, 58)
	run.gemChip = gemChip
	run.gems = g
	local _, x = statChip(pill, "star", 4, T.Accent.Yellow, 80)
	run.xp = x
	run.pill = pill

	local tag = hudCard(hud, { name = "Mode", size = UDim2.fromOffset(330, 32), pos = UDim2.fromOffset(T.Margin, 64), radius = 16, stroke = T.Accent.Pink, strokeSize = 2.5 })
	UIKit.icon(tag, "map", 24, UDim2.new(0, 8, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
	run.mapName = UIKit.label(tag, "", { style = "hud", font = T.Font.Display, size = UDim2.new(0.6, -40, 0.66, 0), pos = UDim2.new(0, 38, 0.5, 0), anchor = Vector2.new(0, 0.5), alignX = "Left", max = 18, z = 3 })
	run.diff = UIKit.label(tag, "", { style = "hud", font = T.Font.Display, size = UDim2.new(0.4, -12, 0.66, 0), pos = UDim2.new(1, -12, 0.5, 0), anchor = Vector2.new(1, 0.5), alignX = "Right", max = 18, z = 3 })
	run.modeStroke = tag:FindFirstChildOfClass("UIStroke")
	run.mode = tag

	squad.frame = create("Frame", { Name = "Squad", BackgroundTransparency = 1, Position = UDim2.fromOffset(T.Margin, 106), Size = UDim2.fromOffset(250, 220), Parent = hud })
	UIKit.list(squad.frame, { gap = 6 })
	squad.rows = {}
end

local function squadRow(m, order)
	local isMe = m.userId == player.UserId
	local row = hudCard(squad.frame, { name = tostring(m.userId), size = UDim2.new(1, 0, 0, 46), radius = 23, stroke = if isMe then T.Accent.Yellow else T.Line, strokeSize = 2.5 })
	row.LayoutOrder = order
	local img = create("ImageLabel", { BackgroundColor3 = T.Base, Position = UDim2.fromOffset(4, 4), Size = UDim2.fromOffset(38, 38), ZIndex = 2, Parent = row })
	UIKit.corner(img, "full")
	thumbnail(m.userId, img)
	local name = UIKit.label(row, m.name, { style = "hud", size = UDim2.new(1, -110, 0, 18), pos = UDim2.fromOffset(50, 5), alignX = "Left", max = 16, z = 2, stroke = 1.5 })
	local hp = UIKit.bar(row, { pos = UDim2.fromOffset(50, 26), size = UDim2.new(1, -110, 0, 12), color = T.Success, radius = 6, strokeSize = 1.5, maxText = 1, z = 2 })
	hp.label.Visible = false
	UIKit.icon(row, "skull", 18, UDim2.new(1, -52, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
	local kills = UIKit.label(row, "0", { style = "hud", font = T.Font.Display, size = UDim2.fromOffset(30, 20), pos = UDim2.new(1, -10, 0.5, 0), anchor = Vector2.new(1, 0.5), alignX = "Right", color = T.Accent.Cyan, max = 18, z = 2 })
	local down = UIKit.label(row, "DOWN", { style = "hud", font = T.Font.Display, size = UDim2.new(1, -110, 0, 14), pos = UDim2.fromOffset(50, 26), alignX = "Left", color = T.Danger, max = 14, z = 3, visible = false })
	local bolt = UIKit.icon(row, "bolt", 22, UDim2.fromOffset(26, -6), { z = 4 })
	bolt.Visible = false
	return { frame = row, name = name, hp = hp, kills = kills, down = down, img = img, bolt = bolt }
end

local function updateSquad(members)
	local seen = {}
	for i, m in members or {} do
		seen[m.userId] = true
		local r = squad.rows[m.userId]
		if not r then
			r = squadRow(m, i)
			squad.rows[m.userId] = r
		end
		r.frame.LayoutOrder = i
		r.kills.Text = tostring(m.kills or 0)
		r.down.Visible = not m.alive
		r.hp.back.Visible = m.alive
		r.img.ImageTransparency = if m.alive then 0 else 0.6
		r.name.TextColor3 = if m.alive then T.Text else T.TextDim
		r.bolt.Visible = (m.combo or 0) >= 10
		-- teammates' health straight from their character (replicated)
		local p = Players:GetPlayerByUserId(m.userId)
		local hum = p and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
		if hum and m.alive then
			local frac = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
			r.hp.set(frac)
			r.hp.setColor(healthColor(frac))
		end
	end
	for id, r in squad.rows do
		if not seen[id] then
			r.frame:Destroy()
			squad.rows[id] = nil
		end
	end
	-- solo runs don't need a squad list
	squad.frame.Visible = #(members or {}) > 1
end

----------------------------------------------------------------------
-- bottom left: your health
----------------------------------------------------------------------
local function buildVitals()
	local card = hudCard(hud, { name = "Vitals", size = UDim2.fromOffset(300, 54), radius = 18, stroke = T.Success })
	vitals.frame = card
	vitals.stroke = card:FindFirstChildOfClass("UIStroke")
	local badge = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 7, 0.5, 0), Size = UDim2.fromOffset(40, 40), ZIndex = 2, Parent = card })
	UIKit.corner(badge, "full")
	vitals.icon = UIKit.icon(badge, "heart", UDim2.fromScale(0.7, 0.7), UDim2.fromScale(0.5, 0.54), { anchor = Vector2.new(0.5, 0.5), z = 3, color = T.Danger })
	UIKit.label(card, "YOU", { style = "hud", font = T.Font.Display, size = UDim2.fromOffset(60, 19), pos = UDim2.fromOffset(56, 4), alignX = "Left", max = 17, z = 2, stroke = 1.5, color = T.TextMuted })
	vitals.bar = UIKit.bar(card, { pos = UDim2.fromOffset(56, 24), size = UDim2.new(1, -66, 0, 22), color = T.Success, radius = 11, strokeSize = 2, maxText = 16, z = 2 })
	vitals.status = UIKit.label(card, "", { style = "hud", font = T.Font.Display, size = UDim2.new(1, -66, 0, 22), pos = UDim2.fromOffset(56, 24), alignX = "Left", color = T.Danger, max = 18, z = 4, visible = false })
end

local respawnToken = 0
local function hookCharacter(char)
	local hum = char:WaitForChild("Humanoid", 10)
	if not hum or not vitals.bar then
		return
	end
	respawnToken += 1
	vitals.status.Visible = false
	vitals.bar.back.Visible = true
	local last = hum.Health
	local function update()
		local frac = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
		vitals.bar.set(frac)
		vitals.bar.setColor(healthColor(frac))
		vitals.stroke.Color = healthColor(frac)
		vitals.bar.label.Text = `{math.ceil(hum.Health)} / {math.ceil(hum.MaxHealth)}`
		if hum.Health < last - 0.5 and hud.Visible then
			UIKit.shake(vitals.frame, 4, 0.18)
		end
		last = hum.Health
	end
	hum.HealthChanged:Connect(update)
	hum:GetPropertyChangedSignal("MaxHealth"):Connect(update)
	update()
	hum.Died:Connect(function()
		respawnToken += 1
		local token = respawnToken
		vitals.bar.back.Visible = false
		vitals.status.Visible = true
		task.spawn(function()
			for t = Config.RespawnTime, 1, -1 do
				if token ~= respawnToken then
					return
				end
				vitals.status.Text = `DOWN  •  BACK IN {t}`
				task.wait(1)
			end
		end)
	end)
end

----------------------------------------------------------------------
-- combo, multi-kills, streaks, hitmarker
----------------------------------------------------------------------
local function buildCombo()
	local f = create("Frame", { Name = "Combo", AnchorPoint = Vector2.new(1, 0.5), Size = UDim2.fromOffset(210, 132), BackgroundTransparency = 1, Rotation = -6, Visible = false, ZIndex = T.Layer.HudOverlay, Parent = hud })
	f:SetAttribute("AllowOverlap", true)
	comboUI.frame = f
	comboUI.scale = create("UIScale", { Parent = f })
	comboUI.num = UIKit.label(f, "2x", { style = "hudTitle", size = UDim2.new(1, 0, 0, 70), max = 72, stroke = 4 })
	UIKit.label(f, "COMBO", { style = "hudTitle", size = UDim2.new(1, 0, 0, 26), pos = UDim2.fromOffset(0, 66), max = 26 })
	comboUI.bonus = UIKit.label(f, "+2% coins", { style = "hud", size = UDim2.new(1, 0, 0, 20), pos = UDim2.fromOffset(0, 92), color = T.Coin, max = 20 })
	local back = create("Frame", { Position = UDim2.new(0.12, 0, 0, 118), Size = UDim2.new(0.76, 0, 0, 9), BackgroundColor3 = T.Ink, Parent = f })
	UIKit.corner(back, 5)
	comboUI.drain = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = T.Accent.Yellow, BorderSizePixel = 0, Parent = back })
	UIKit.corner(comboUI.drain, 5)

	multiLabel = UIKit.label(hud, "", { style = "hudTitle", anchor = Vector2.new(0.5, 0.5), pos = UDim2.new(0.5, 0, 0.6, 0), size = UDim2.fromOffset(420, 48), color = T.Accent.Yellow, stroke = 3, max = 44, z = T.Layer.HudOverlay, name = "Multi", visible = false })
	multiLabel:SetAttribute("AllowOverlap", true)
	streakLabel = UIKit.label(hud, "", { style = "hudTitle", anchor = Vector2.new(0.5, 0.5), pos = UDim2.new(0.5, 0, 0.32, 0), size = UDim2.fromOffset(820, 84), stroke = 5, max = 80, z = T.Layer.HudOverlay + 2, rotation = -4, name = "Streak", visible = false })
	streakLabel:SetAttribute("AllowOverlap", true)
	hitmarker = UIKit.icon(hud, "x", 22, UDim2.fromOffset(0, 0), { anchor = Vector2.new(0.5, 0.5), z = T.Layer.HudOverlay + 10 })
	hitmarker.Name = "Hitmarker"
	hitmarker.Visible = false
	hitmarker:SetAttribute("AllowOverlap", true)
end

----------------------------------------------------------------------
-- abilities
----------------------------------------------------------------------
local function buildAbilities()
	abilityHolder = create("Frame", { Name = "Abilities", BackgroundTransparency = 1, Size = UDim2.fromOffset(300, 100), Parent = hud })
	abilityHolder:SetAttribute("Layout", "row")
	UIKit.list(abilityHolder, { horizontal = true, gap = 14, alignX = "Right", alignY = "Bottom" })
end

local function keyHint(parent, slot, z)
	local mode = UIKit.inputMode()
	if mode == "Touch" then
		return nil
	end
	local hint = create("Frame", { Name = "Key", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 1, -2), Size = UDim2.fromOffset(30, 26), BackgroundColor3 = T.Ink, ZIndex = z, Parent = parent })
	UIKit.corner(hint, T.Radius.S)
	UIKit.stroke(hint, 2, T.Text, true)
	if mode == "Gamepad" then
		local img = UserInputService:GetImageForKeyCode(PAD_KEYS[slot])
		create("ImageLabel", { BackgroundTransparency = 1, Image = img or "", Size = UDim2.fromScale(0.86, 0.9), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = z + 1, Parent = hint })
	else
		UIKit.label(hint, Config.LoadoutKeys[slot].Name, { style = "hud", font = T.Font.Display, size = UDim2.fromScale(0.8, 0.8), pos = UDim2.fromScale(0.5, 0.5), anchor = Vector2.new(0.5, 0.5), max = 18, z = z + 1, stroke = 0 })
	end
	return hint
end

-- (re)build the 3 loadout buttons when the slots change
local function buildSlots(slots, levels)
	for _, refs in abilityButtons do
		refs.holder:Destroy()
	end
	abilityButtons = {}
	local size = if UIKit.inputMode() == "Touch" then 84 else 92
	for slot = 1, 3 do
		local id = slots[slot]
		local def = id and Config.Abilities[id]
		if not def then
			continue
		end
		local color = T.color(def.Color)
		local holder = create("Frame", { Name = "Slot" .. slot, BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size + 6), LayoutOrder = slot, Parent = abilityHolder })
		-- dark face ringed with the ability's colour: same-coloured icons (a pink heart on pink)
		-- stay readable, and the cooldown number reads against it
		local btn = UIKit.Button(holder, "", {
			color = color:Lerp(T.Ink, 0.55),
			size = UDim2.fromOffset(size, size + 4),
			radius = "full",
			depth = 4,
			sound = false,
			selectable = false,
			tooltip = def.Name,
			onClick = function()
				useSlot(slot)
			end,
		})
		local face = btn.Face
		local z = 10
		local rim = create("Frame", { Name = "Rim", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = z - 1, Parent = face })
		UIKit.corner(rim, "full")
		create("UIStroke", { Thickness = 4, Color = color, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = rim })
		local icon = UIKit.icon(face, def.Icon, UDim2.fromScale(0.56, 0.56), UDim2.fromScale(0.5, 0.42), {
			anchor = Vector2.new(0.5, 0.5),
			z = z,
		})
		-- level pips
		local pips = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.72, 0), Size = UDim2.fromOffset(56, 8), ZIndex = z, Parent = face })
		UIKit.list(pips, { horizontal = true, gap = 3, alignX = "Center" })
		for i = 1, Config.AbilityMaxLevel do
			local pip = create("Frame", { Size = UDim2.fromOffset(8, 8), BackgroundColor3 = if i <= (levels[slot] or 1) then T.Accent.Yellow else T.Ink, ZIndex = z, LayoutOrder = i, Parent = pips })
			UIKit.corner(pip, "full")
		end
		-- cooldown: a dark cover that drains downward + big seconds
		local cover = create("Frame", {
			Name = "Cover",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.fromScale(1, 0),
			BackgroundColor3 = T.Ink,
			BackgroundTransparency = 0.32,
			ZIndex = z + 2,
			Parent = face,
		})
		UIKit.corner(cover, "full")
		local cd = UIKit.label(face, "", { style = "hudTitle", size = UDim2.fromScale(0.7, 0.42), pos = UDim2.fromScale(0.5, 0.46), anchor = Vector2.new(0.5, 0.5), max = 34, z = z + 3, stroke = 3 })
		-- nuke charge ring + ready glow
		local glow = create("Frame", { Name = "Glow", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, 10, 1, 10), ZIndex = z - 1, Parent = face })
		UIKit.corner(glow, "full")
		local ring = create("UIStroke", { Thickness = 0, Color = T.Text, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = glow })
		local name = UIKit.label(holder, def.Name, { style = "hud", font = T.Font.Display, size = UDim2.new(1, 20, 0, 16), pos = UDim2.new(0.5, 0, 0, -14), anchor = Vector2.new(0.5, 0), max = 14, z = 12, stroke = 2 })
		name.Visible = false
		local hint = keyHint(holder, slot, 14)
		abilityButtons[slot] = {
			holder = holder,
			button = btn,
			cover = cover,
			text = cd,
			ring = ring,
			icon = icon,
			hint = hint,
			wasReady = true,
			id = id,
			level = levels[slot] or 1,
		}
	end
end

local function layoutAbilities()
	if not abilityHolder then
		return
	end
	local list = abilityHolder:FindFirstChildOfClass("UIListLayout")
	if UIKit.inputMode() == "Touch" then
		-- a thumb column above the jump button
		list.FillDirection = Enum.FillDirection.Vertical
		list.HorizontalAlignment = Enum.HorizontalAlignment.Right
		list.VerticalAlignment = Enum.VerticalAlignment.Bottom
		list.Padding = UDim.new(0, 12)
		abilityHolder.AnchorPoint = Vector2.new(1, 1)
		abilityHolder.Position = UDim2.new(1, -24, 1, -168)
		abilityHolder.Size = UDim2.fromOffset(96, 300)
	else
		list.FillDirection = Enum.FillDirection.Horizontal
		list.HorizontalAlignment = Enum.HorizontalAlignment.Right
		list.VerticalAlignment = Enum.VerticalAlignment.Bottom
		list.Padding = UDim.new(0, 14)
		abilityHolder.AnchorPoint = Vector2.new(1, 1)
		abilityHolder.Position = UDim2.new(1, -24, 1, -28)
		abilityHolder.Size = UDim2.fromOffset(310, 104)
	end
end

local function updateAbilities()
	local a = State.abilities
	if not a or not a.slots then
		return
	end
	local sig = table.concat(a.slots, ",") .. "|" .. table.concat(a.levels or {}, ",") .. "|" .. UIKit.inputMode()
	if sig ~= slotSig then
		slotSig = sig
		buildSlots(a.slots, a.levels or {})
		layoutAbilities()
	end
	local now = workspace:GetServerTimeNow()
	local quick = quickCharge()
	local t = os.clock()
	for slot, refs in abilityButtons do
		local ready
		if refs.id == "Nuke" then
			local charge = a.nukeCharge or 0
			local need = math.max(1, a.nukeNeed or 1)
			ready = charge >= need
			refs.cover.Size = UDim2.fromScale(1, if ready then 0 else 1 - charge / need)
			refs.text.Text = if ready then "" else `{charge}/{need}`
			refs.holder.Rotation = if ready then math.sin(t * 12) * 5 else 0
		else
			local readyAt = (a.ready and a.ready[slot]) or 0
			local left = readyAt - now
			local cd = Util.abilityStats(refs.id, refs.level).Cooldown * (1 - quick)
			ready = left <= 0
			if not ready then
				refs.cover.Size = UDim2.fromScale(1, math.clamp(left / cd, 0, 1))
				refs.text.Text = tostring(math.ceil(left))
			else
				refs.cover.Size = UDim2.fromScale(1, 0)
				refs.text.Text = ""
			end
		end
		refs.ring.Thickness = if ready then 3 + math.sin(t * 6) * 1.5 else 0
		-- the countdown replaces the icon while charging, so the number stays readable
		refs.icon.Visible = ready
		if ready and not refs.wasReady then
			UIKit.punch(refs.holder, 1.22, 0.35)
			Sound.play("Sparkle", 0.3, 1.3)
		end
		refs.wasReady = ready
	end
end

----------------------------------------------------------------------
-- XP bar
----------------------------------------------------------------------
local function buildXP()
	local holder = create("Frame", { Name = "XP", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -6), Size = UDim2.fromOffset(440, 22), BackgroundTransparency = 1, Parent = hud })
	local badge = create("Frame", { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5), Size = UDim2.fromOffset(62, 22), BackgroundColor3 = T.XP, ZIndex = 3, Parent = holder })
	UIKit.corner(badge, T.Radius.S)
	UIKit.stroke(badge, 2, T.Ink, true)
	xp.level = UIKit.label(badge, "Lv 1", { style = "hud", font = T.Font.Display, size = UDim2.new(1, -8, 1, -4), pos = UDim2.fromScale(0.5, 0.5), anchor = Vector2.new(0.5, 0.5), max = 15, z = 4, stroke = 2 })
	xp.bar = UIKit.bar(holder, { pos = UDim2.new(0, 68, 0.5, 0), anchor = Vector2.new(0, 0.5), size = UDim2.new(1, -68, 0, 14), color = T.XP, radius = 7, strokeSize = 2, maxText = 12 })
	xp.holder = holder
end

local function updateXP(data)
	if not data or not xp.bar then
		return
	end
	xp.level.Text = "Lv " .. tostring(data.level)
	xp.bar.set(math.clamp(data.xp / math.max(1, data.xpNeed), 0, 1))
	xp.bar.label.Text = `{Util.formatNumber(data.xp)} / {Util.formatNumber(data.xpNeed)} XP`
end

----------------------------------------------------------------------
-- announcer, banners, boss intro, new-enemy cards
----------------------------------------------------------------------
local function buildAnnouncer()
	announce.label = UIKit.label(hud, "", { style = "hudTitle", anchor = Vector2.new(0.5, 0.5), pos = UDim2.new(0.5, 0, 0.36, 0), size = UDim2.fromOffset(860, 52), stroke = 4, max = 48, z = T.Layer.HudOverlay, visible = false, name = "Announcer" })
	announce.label:SetAttribute("AllowOverlap", true)
	announce.scale = create("UIScale", { Parent = announce.label })
end

local announceToken = 0
local function doAnnounce(text, colorName, big)
	announceToken += 1
	local token = announceToken
	local label = announce.label
	label.Text = text
	label.TextColor3 = T.color(colorName)
	UIKit.showText(label)
	label.Position = if big then UDim2.new(0.5, 0, 0.42, 0) else UDim2.new(0.5, 0, 0.47, 0)
	label.Size = if big then UDim2.fromOffset(860, 52) else UDim2.fromOffset(680, 34)
	label.Visible = true
	announce.scale.Scale = 0.4
	UIKit.tween(announce.scale, 0.32, { Scale = 1 }, Enum.EasingStyle.Back)
	task.delay(if big then 2.2 else 1.7, function()
		if token ~= announceToken then
			return
		end
		UIKit.fadeText(label, 0.35)
		task.wait(0.36)
		if token == announceToken then
			label.Visible = false
		end
	end)
end

local function buildBanner()
	local f = create("Frame", { Name = "WaveBanner", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.3), Size = UDim2.new(1, 200, 0, 116), BackgroundTransparency = 1, Visible = false, ZIndex = T.Layer.HudOverlay + 1, Parent = hud })
	f:SetAttribute("AllowOverlap", true)
	banner.frame = f
	banner.band = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, 0, 0, 84), BackgroundColor3 = T.Ink, BackgroundTransparency = 0.18, Rotation = -2, ZIndex = T.Layer.HudOverlay + 1, Parent = f })
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0),
			NumberSequenceKeypoint.new(0.75, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = banner.band,
	})
	banner.title = UIKit.label(f, "WAVE 1", { style = "hudTitle", anchor = Vector2.new(0.5, 0.5), pos = UDim2.fromScale(0.5, 0.42), size = UDim2.fromOffset(700, 76), stroke = 4, max = 76, z = T.Layer.HudOverlay + 3, rotation = -2 })
	banner.sub = UIKit.label(f, "", { style = "hud", anchor = Vector2.new(0.5, 0), pos = UDim2.fromScale(0.5, 0.78), size = UDim2.fromOffset(600, 24), max = 22, z = T.Layer.HudOverlay + 3, rotation = -2 })
end

local bannerToken = 0
local function showBanner(title, sub, color, hold)
	bannerToken += 1
	local token = bannerToken
	banner.frame.Visible = true
	banner.title.Text = title
	banner.title.TextColor3 = color
	banner.sub.Text = sub or ""
	UIKit.showText(banner.title)
	UIKit.showText(banner.sub)
	banner.band.BackgroundTransparency = 0.18
	banner.band.Size = UDim2.new(0, 0, 0, 84)
	UIKit.tween(banner.band, 0.24, { Size = UDim2.new(1, 0, 0, 84) }, Enum.EasingStyle.Quart)
	UIKit.punch(banner.title, 2, 0.4)
	task.delay(hold or 1.8, function()
		if token ~= bannerToken then
			return
		end
		UIKit.fadeText(banner.title, 0.28)
		UIKit.fadeText(banner.sub, 0.28)
		UIKit.tween(banner.band, 0.28, { BackgroundTransparency = 1 })
		task.wait(0.3)
		if token == bannerToken then
			banner.frame.Visible = false
		end
	end)
end

local function buildIntroCards()
	local card = create("Frame", { Name = "BossIntro", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(-0.6, 0.5), Size = UDim2.new(0.9, 0, 0, 150), BackgroundColor3 = T.Ink, Rotation = -3, ZIndex = T.Layer.HudOverlay + 5, Visible = false, Parent = hud })
	card:SetAttribute("AllowOverlap", true)
	intro.stroke = UIKit.stroke(card, 4, T.Danger, true)
	intro.stripe = create("Frame", { Size = UDim2.new(0, 18, 1, 0), BackgroundColor3 = T.Danger, BorderSizePixel = 0, ZIndex = T.Layer.HudOverlay + 6, Parent = card })
	UIKit.label(card, "BOSS INCOMING", { style = "hudTitle", size = UDim2.new(1, -60, 0, 30), pos = UDim2.fromOffset(40, 10), color = T.Danger, alignX = "Left", z = T.Layer.HudOverlay + 7, max = 28 })
	intro.name = UIKit.label(card, "", { style = "hudTitle", size = UDim2.new(1, -200, 0, 66), pos = UDim2.fromOffset(40, 40), alignX = "Left", z = T.Layer.HudOverlay + 7, max = 64, stroke = 4 })
	intro.tag = UIKit.label(card, "", { style = "body", size = UDim2.new(1, -200, 0, 28), pos = UDim2.fromOffset(40, 108), alignX = "Left", color = T.TextMuted, z = T.Layer.HudOverlay + 7, max = 24 })
	UIKit.icon(card, "skull", 110, UDim2.new(1, -30, 0.5, 0), { anchor = Vector2.new(1, 0.5), z = T.Layer.HudOverlay + 7, rotation = 10 })
	intro.card = card

	newEnemyCard = hudCard(hud, { name = "NewEnemy", size = UDim2.fromOffset(380, 92), anchor = Vector2.new(0, 0.5), pos = UDim2.new(0, -420, 0.6, 0), radius = 16, stroke = T.Success, transparency = 0.06, z = T.Layer.HudOverlay + 4, visible = false })
	newEnemyCard:SetAttribute("AllowOverlap", true)
	UIKit.label(newEnemyCard, "NEW ENEMY", { name = "Kicker", style = "hudTitle", size = UDim2.new(1, -24, 0, 22), pos = UDim2.fromOffset(14, 8), alignX = "Left", color = T.Accent.Yellow, z = T.Layer.HudOverlay + 5, max = 20, stroke = 2 })
	UIKit.label(newEnemyCard, "", { name = "EName", style = "hudTitle", size = UDim2.new(1, -24, 0, 30), pos = UDim2.fromOffset(14, 30), alignX = "Left", z = T.Layer.HudOverlay + 5, max = 30 })
	UIKit.label(newEnemyCard, "", { name = "EDesc", style = "body", size = UDim2.new(1, -24, 0, 22), pos = UDim2.fromOffset(14, 62), alignX = "Left", color = T.TextMuted, z = T.Layer.HudOverlay + 5, max = 20 })
end

local function showBossIntro(name, tagline, color)
	local card = intro.card
	card.Visible = true
	intro.name.Text = name
	intro.name.TextColor3 = color
	intro.tag.Text = tagline
	intro.stripe.BackgroundColor3 = color
	intro.stroke.Color = color
	card.Position = UDim2.fromScale(-0.6, 0.5)
	Sound.play("BossAlert", 0.7)
	Sound.duck(0.6, 2.5)
	UIKit.tween(card, 0.35, { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Back)
	FX.flash(color, 0.6, 0.5)
	task.delay(2.4, function()
		UIKit.tween(card, 0.3, { Position = UDim2.fromScale(1.6, 0.5) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.wait(0.32)
		card.Visible = false
	end)
end

local enemyQueue = {}
local enemyCardBusy = false
local function pumpEnemyCards()
	if enemyCardBusy or #enemyQueue == 0 then
		return
	end
	enemyCardBusy = true
	local id = table.remove(enemyQueue, 1)
	local def = Config.Enemies[id]
	local color = Config.FamilyColors[def.Family] or T.Success
	newEnemyCard.EName.Text = string.upper(def.Name)
	newEnemyCard.EName.TextColor3 = color
	newEnemyCard.EDesc.Text = def.Desc or ""
	newEnemyCard:FindFirstChildOfClass("UIStroke").Color = color
	newEnemyCard.Visible = true
	newEnemyCard.Position = UDim2.new(0, -420, 0.6, 0)
	Sound.play("Pop", 0.4, 0.9)
	UIKit.tween(newEnemyCard, 0.35, { Position = UDim2.new(0, T.Margin, 0.6, 0) }, Enum.EasingStyle.Back)
	task.delay(3.2, function()
		UIKit.tween(newEnemyCard, 0.25, { Position = UDim2.new(0, -420, 0.6, 0) })
		task.wait(0.3)
		newEnemyCard.Visible = false
		enemyCardBusy = false
		pumpEnemyCards()
	end)
end

----------------------------------------------------------------------
-- revive popup
----------------------------------------------------------------------
local function buildRevive()
	local card = create("Frame", { Name = "Revive", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -150), Size = UDim2.fromOffset(460, 150), BackgroundColor3 = T.Surface, Visible = false, ZIndex = T.Layer.HudOverlay + 6, Parent = hud })
	card:SetAttribute("AllowOverlap", true)
	UIKit.corner(card, T.Radius.XL)
	UIKit.stroke(card, 4, T.Danger, true)
	revive.title = UIKit.label(card, "THE BADDIE IS DOWN!", { style = "hudTitle", size = UDim2.new(1, -24, 0, 40), pos = UDim2.fromOffset(12, 10), color = T.Danger, z = T.Layer.HudOverlay + 7, max = 32 })
	revive.timer = UIKit.label(card, "", { style = "body", size = UDim2.new(1, -24, 0, 20), pos = UDim2.fromOffset(12, 48), color = T.Text, z = T.Layer.HudOverlay + 7, max = 18 })
	revive.button = UIKit.Button(card, "REVIVE HER", {
		color = "Pink",
		size = UDim2.fromOffset(320, 62),
		pos = UDim2.new(0.5, 0, 1, -74),
		anchor = Vector2.new(0.5, 0),
		z = T.Layer.HudOverlay + 7,
		icon = "heart",
		shine = true,
		onClick = function()
			local id = Config.Products.ReviveBaddie.Id
			if id ~= 0 then
				MarketplaceService:PromptProductPurchase(player, id)
			end
		end,
	})
	revive.card = card
end

----------------------------------------------------------------------
-- game over recap
----------------------------------------------------------------------
local STATS = {
	{ "waves", "trophy", "Waves survived", T.Accent.Yellow },
	{ "kills", "skull", "Enemies defeated", T.Text },
	{ "combo", "bolt", "Best combo", T.Accent.Orange },
	{ "bosses", "crown", "Bosses beaten", T.Accent.Pink },
	{ "coins", "coin", "Coins earned", T.Coin },
	{ "gems", "gem", "Gems found", T.Gem },
}

local function buildGameOver()
	local content, panel
	gameOver, content, panel = UIKit.panel("GameOverPanel", "THE BADDIE HAS FALLEN", UDim2.fromOffset(660, 600), {
		icon = "heart",
		accent = "Red",
		subtitle = "",
		dismissable = false,
		noClose = true,
	})
	go.panel = panel
	-- 2 x 3 stat tiles
	local grid = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 228), Parent = content })
	UIKit.grid(grid, UDim2.new(0.5, -6, 0, 70), 12)
	go.rows = {}
	for i, d in STATS do
		local tile = UIKit.card(grid, { order = i, radius = T.Radius.L })
		local well = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(48, 48), ZIndex = 2, Parent = tile })
		UIKit.corner(well, T.Radius.M)
		UIKit.icon(well, d[2], UDim2.fromScale(0.7, 0.7), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
		UIKit.label(tile, d[3], { style = "small", size = UDim2.new(1, -78, 0, 18), pos = UDim2.fromOffset(68, 10), alignX = "Left", z = 2 })
		local value = UIKit.label(tile, "0", { style = "display", size = UDim2.new(1, -78, 0, 32), pos = UDim2.fromOffset(68, 28), alignX = "Left", color = d[4], max = 30, z = 2, stroke = 2.5 })
		tile.Visible = false
		go.rows[d[1]] = { row = tile, value = value }
		table.insert(go.rows, go.rows[d[1]])
	end
	-- level progress
	local lv = UIKit.card(content, { size = UDim2.new(1, 0, 0, 58), pos = UDim2.fromOffset(0, 240), color = T.Base, accent = T.Line })
	go.lvLabel = UIKit.label(lv, "Lv 1", { style = "display", size = UDim2.fromOffset(84, 34), pos = UDim2.new(0, 12, 0.5, 0), anchor = Vector2.new(0, 0.5), color = T.XP, max = 28, z = 2, stroke = 2.5 })
	go.lvBar = UIKit.bar(lv, { pos = UDim2.new(0, 104, 0.5, 0), anchor = Vector2.new(0, 0.5), size = UDim2.new(1, -118, 0, 24), color = T.XP, radius = 12, z = 2, maxText = 16 })
	go.lvHolder = lv
	go.best = UIKit.label(content, "NEW BEST!", { style = "title", anchor = Vector2.new(0.5, 0.5), pos = UDim2.new(1, -110, 0, -54), size = UDim2.fromOffset(190, 48), color = T.Accent.Yellow, rotation = 10, z = 160, max = 40, stroke = 4 })
	go.tip = UIKit.label(content, "", { style = "body", size = UDim2.new(1, 0, 0, 46), pos = UDim2.fromOffset(0, 306), color = T.Info, max = 19, wrap = true })
	go.back = UIKit.label(content, "", { style = "small", size = UDim2.new(1, 0, 0, 20), pos = UDim2.new(0, 0, 1, -20), color = T.TextDim })
	-- PLAY AGAIN keeps the squad together and skips the lobby entirely
	go.again = UIKit.Button(content, "PLAY AGAIN", {
		color = "Green",
		size = UDim2.new(0.6, -8, 0, 64),
		pos = UDim2.new(0, 0, 1, -94),
		icon = "play",
		shine = true,
		onClick = function(b)
			b:SetEnabled(false)
			b:SetText("READY!")
			Sound.play("Reward", 0.4, 1.2)
			Net.get("PlayAgain"):FireServer()
		end,
	})
	go.lobby = UIKit.Button(content, "LOBBY", {
		color = "Purple",
		size = UDim2.new(0.4, -8, 0, 64),
		pos = UDim2.new(0.6, 8, 1, -94),
		icon = "back",
		onClick = function()
			Net.get("BackToLobby"):FireServer()
			UIKit.close(gameOver)
		end,
	})
end

local TIPS = {
	"Tip: Baddie Glow-Up gives her more HP. She deserves it.",
	"Tip: Pop a Pizzarello near a crowd for a chain explosion!",
	"Tip: Save the NUKE for boss waves.",
	"Tip: Squads of 4 earn way more coins.",
	"Tip: The Freeze Ray slows everything by 50%.",
	"Tip: Kill the Night Nurse first. She heals everyone.",
	"Tip: Keep your combo alive for up to +50% coins.",
	"Tip: Cone Heads take half damage until the cone breaks.",
	"Tip: Don't hug the Cactuso with a bat. Trust us.",
	"Tip: GOLD elites always drop gems. Hunt them!",
	"Tip: Max a weapon to Lv 10, then EVOLVE it at the Forge.",
	"Tip: Swap your Q / E / R powers in the Power Studio.",
	"Tip: Rebirth at level 25 for +25% coins FOREVER.",
	"Tip: Your first win of the day pays DOUBLE coins.",
	"Tip: Weekly quests pay gems. Check the quest board!",
	"Tip: The Sky Runway chest gives free gems every day.",
	"Tip: Harder maps + difficulties = way more coins.",
}

local function animateLevel(summary)
	local level = summary.levelStart or 1
	local xpNow = summary.xpStart or 0
	local finalLevel = summary.level or level
	local finalXP = summary.xpNow or xpNow
	go.lvLabel.Text = "Lv " .. level
	go.lvBar.set(xpNow / Util.xpForLevel(level), true)
	go.lvBar.label.Text = ""
	task.spawn(function()
		while level < finalLevel and gameOver.Visible do
			go.lvBar.set(1)
			task.wait(0.45)
			level += 1
			go.lvLabel.Text = "Lv " .. level
			UIKit.punch(go.lvLabel, 1.6, 0.4)
			Sound.play("LevelUp", 0.5)
			go.lvBar.set(0, true)
			task.wait(0.15)
		end
		go.lvBar.set(finalXP / Util.xpForLevel(finalLevel))
		go.lvBar.label.Text = `{Util.formatNumber(finalXP)} / {Util.formatNumber(Util.xpForLevel(finalLevel))} XP`
	end)
end

local function showGameOver(summary)
	local victory = summary.victory == true
	lastVictory = victory
	top.wave.Text = if victory then "VICTORY!" else "GAME OVER"
	local panel = go.panel
	panel.setTitle(if victory then "SHE SURVIVED!" elseif summary.reason == "Abandoned" then "SQUAD LEFT THE ARENA" else "THE BADDIE HAS FALLEN")
	panel.setAccent(if victory then "Green" else "Red")
	local mapDef = Config.Maps[summary.map or ""]
	local diffDef = Config.Difficulties[summary.difficulty or ""]
	panel.setSubtitle(`{if mapDef then mapDef.Name else ""}  •  {if diffDef then diffDef.Name else ""}  •  {if victory then "VICTORY" else "RUN OVER"}`)
	for _, r in go.rows do
		r.row.Visible = false
	end
	go.lvHolder.Visible = false
	go.best.Visible = false
	go.tip.Text = TIPS[math.random(#TIPS)]
	go.tip.TextColor3 = T.Info
	if victory then
		go.tip.Text = `Victory bonus: +{Util.formatNumber(summary.victoryCoins or 0)} coins  +{summary.victoryGems or 0} gems` .. (if summary.firstWin then "\nFIRST WIN OF THE DAY: DOUBLE COINS!" else "")
		go.tip.TextColor3 = T.Accent.Yellow
	end
	go.again:SetEnabled(true)
	go.again:SetText("PLAY AGAIN")
	UIKit.open(gameOver)
	if victory then
		Sound.play("Victory", 0.6)
		Sound.play("Applause", 0.4)
		FX.confetti()
		task.delay(0.6, FX.confetti)
	else
		Sound.play("GameOver", 0.55)
	end
	Sound.duck(0.6, 3)
	local values = {
		{ "waves", summary.waves or 0 },
		{ "kills", summary.kills or 0 },
		{ "combo", summary.bestCombo or 0 },
		{ "bosses", summary.bossKills or 0 },
		{ "coins", summary.coins or 0 },
		{ "gems", summary.gems or 0 },
	}
	task.spawn(function()
		task.wait(0.45)
		for _, v in values do
			if not gameOver.Visible then
				return
			end
			local r = go.rows[v[1]]
			r.row.Visible = true
			UIKit.punch(r.row, 1.1, 0.25)
			Sound.play("Click", 0.4, 1.2)
			UIKit.countUp(r.value, 0, v[2], 0.45, Util.formatNumber)
			task.wait(0.22)
		end
		go.lvHolder.Visible = true
		animateLevel(summary)
		if summary.newBest then
			task.wait(0.4)
			go.best.Visible = true
			UIKit.punch(go.best, 2.4, 0.45)
			Sound.play("Achievement", 0.6)
			FX.confetti()
		end
	end)
	task.spawn(function()
		for t = summary.returnIn or 10, 1, -1 do
			if not State.inMatch then
				return
			end
			go.back.Text = `Back to the lobby in {t}...`
			task.wait(1)
		end
	end)
end

----------------------------------------------------------------------
-- flying coins + hitmarker
----------------------------------------------------------------------
local function flyTo(icon, start, mid, target, dur, spin, onDone)
	task.spawn(function()
		local t0 = os.clock()
		while true do
			local a = math.clamp((os.clock() - t0) / dur, 0, 1)
			local e = a * a
			local p = start:Lerp(mid, e):Lerp(mid:Lerp(target, e), e)
			icon.Position = UDim2.fromOffset(p.X, p.Y)
			icon.Rotation = a * spin
			if a >= 1 then
				break
			end
			RunService.RenderStepped:Wait()
		end
		icon:Destroy()
		onDone()
	end)
end

local function flyCoins(worldPos, amount)
	local start = UIKit.worldToRoot(worldPos)
	if not start or flyingCount > 14 then
		return
	end
	local target = UIKit.guiToRoot(run.coinChip)
	local n = math.clamp(math.floor(amount / 4) + 1, 1, 4)
	for i = 1, n do
		flyingCount += 1
		local icon = UIKit.icon(hud, "coin", 26, UDim2.fromOffset(start.X, start.Y), { anchor = Vector2.new(0.5, 0.5), z = T.Layer.HudOverlay + 8 })
		local mid = Vector2.new(start.X + math.random(-80, 80), start.Y - 60 - math.random(0, 80))
		task.delay((i - 1) * 0.05, function()
			flyTo(icon, start, mid, target, 0.55 + math.random() * 0.1, 360, function()
				flyingCount -= 1
				UIKit.punch(run.pill, 1.06, 0.2)
				Sound.play("Coin", 0.22, 1 + math.min(combo.count, 40) * 0.012, 0.05)
			end)
		end)
	end
end

local function flyGems(worldPos, amount)
	local start = UIKit.worldToRoot(worldPos)
	Sound.play("Gem", 0.45, Sound.vary(1.1, 0.05), 0.1)
	FX.floatingText(worldPos + Vector3.new(0, 1, 0), `+{amount} GEM{if amount == 1 then "" else "S"}`, T.Gem, { size = Vector2.new(130, 44) })
	if not start then
		return
	end
	local target = UIKit.guiToRoot(run.gemChip)
	for i = 1, math.clamp(amount, 1, 5) do
		local icon = UIKit.icon(hud, "gem", 30, UDim2.fromOffset(start.X, start.Y), { anchor = Vector2.new(0.5, 0.5), z = T.Layer.HudOverlay + 8 })
		local mid = Vector2.new(start.X + math.random(-90, 90), start.Y - 80 - math.random(0, 60))
		task.delay((i - 1) * 0.07, function()
			flyTo(icon, start, mid, target, 0.7, 540, function()
				UIKit.punch(run.gemChip, 1.3, 0.3)
			end)
		end)
	end
end

local hitToken = 0
local function showHitmarker(crit)
	local p
	if UIKit.inputMode() == "Mouse" then
		local m = UserInputService:GetMouseLocation()
		p = UIKit.screenToRoot(m - Vector2.new(0, GuiService:GetGuiInset().Y))
	else
		p = UIKit.canvas() / 2
	end
	hitmarker.Position = UDim2.fromOffset(p.X, p.Y)
	hitmarker.Visible = true
	hitmarker.Size = if crit then UDim2.fromOffset(34, 34) else UDim2.fromOffset(22, 22)
	for _, piece in hitmarker:GetChildren() do
		if piece:IsA("Frame") then
			piece.BackgroundColor3 = if crit then T.Accent.Yellow else T.Text
		end
	end
	hitToken += 1
	local token = hitToken
	task.delay(0.09, function()
		if token == hitToken then
			hitmarker.Visible = false
		end
	end)
end

----------------------------------------------------------------------
-- combo
----------------------------------------------------------------------
local function onCombo(count, bonus, multiName, window)
	combo.count = count
	combo.window = window or 4
	combo.expire = os.clock() + combo.window
	if count >= 2 then
		comboUI.frame.Visible = true
		comboUI.num.Text = `{count}x`
		local color = tierColor(count)
		comboUI.num.TextColor3 = color
		comboUI.drain.BackgroundColor3 = color
		comboUI.bonus.Text = `+{math.floor(bonus * 100 + 0.5)}% coins`
		comboUI.scale.Scale = 1.3
		UIKit.tween(comboUI.scale, 0.22, { Scale = 1 }, Enum.EasingStyle.Back)
		comboUI.frame.Rotation = -6 + math.random(-3, 3)
	end
	if multiName then
		multiLabel.Text = multiName
		multiLabel.Visible = true
		UIKit.showText(multiLabel)
		UIKit.punch(multiLabel, 1.8, 0.3)
		Sound.play("Cash", 0.35, 1 + (#multiName % 3) * 0.08)
		local token = os.clock()
		multiLabel:SetAttribute("T", token)
		task.delay(0.9, function()
			if multiLabel:GetAttribute("T") == token then
				UIKit.fadeText(multiLabel, 0.25)
			end
		end)
	end
end

local function onComboEnd(final)
	combo.count = 0
	if comboUI.frame.Visible then
		comboUI.num.Text = `{final}x`
		UIKit.tween(comboUI.scale, 0.2, { Scale = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.In)
		task.delay(0.21, function()
			if combo.count < 2 then
				comboUI.frame.Visible = false
				comboUI.scale.Scale = 1
			end
		end)
	end
end

local function onStreak(text, colorName, at)
	streakLabel.Text = text .. "!"
	streakLabel.TextColor3 = T.color(colorName)
	streakLabel.Visible = true
	UIKit.showText(streakLabel)
	UIKit.punch(streakLabel, 2.4, 0.45)
	UIKit.shake(streakLabel, 10, 0.4)
	Sound.play("LevelSting", 0.5, 1 + math.min(at, 200) / 400)
	FX.flash(T.color(colorName), 0.75, 0.4)
	local token = os.clock()
	streakLabel:SetAttribute("T", token)
	task.delay(1.5, function()
		if streakLabel:GetAttribute("T") == token then
			UIKit.fadeText(streakLabel, 0.3)
		end
	end)
end

----------------------------------------------------------------------
-- match snapshot -> HUD
----------------------------------------------------------------------
local function setSub(text, icon, color)
	top.sub.Text = text
	top.sub.TextColor3 = color or T.Accent.Cyan
	if top.subIcon.Name ~= "Icon_" .. icon then
		top.subIcon:Destroy()
		top.subIcon = UIKit.icon(top.sub.Parent, icon, 20, nil, { order = 1 })
	end
end

local function updateMatch(snap)
	if not snap or not hud then
		return
	end
	if snap.wave ~= waveSeen then
		waveSeen = snap.wave
		waveStartEnemies = snap.enemiesLeft or 0
	end
	waveStartEnemies = math.max(waveStartEnemies, snap.enemiesLeft or 0)
	if snap.state == "Starting" then
		top.wave.Text = "GET READY!"
		setSub(`First wave in {snap.timer}`, "clock", T.Accent.Yellow)
	elseif snap.state == "Intermission" then
		top.wave.Text = `WAVE {snap.wave} CLEARED`
		setSub(`Next wave in {snap.timer}`, "clock", T.Success)
	elseif snap.state == "Downed" then
		top.wave.Text = `WAVE {snap.wave}`
		setSub("SHE'S DOWN!", "heart", T.Danger)
	elseif snap.state == "Over" then
		top.wave.Text = if lastVictory then "VICTORY!" else "GAME OVER"
		setSub("", "skull")
		comboUI.frame.Visible = false
		combo.count = 0
	else
		top.wave.Text = if snap.maxWave then `WAVE {snap.wave}/{snap.maxWave}` else `WAVE {snap.wave}`
		local final = snap.maxWave and snap.wave == snap.maxWave
		local left = snap.enemiesLeft or 0
		setSub(if final then `FINAL WAVE  •  {left} LEFT` else `{left} ENEMIES LEFT`, "skull", if final then T.Accent.Yellow else T.Accent.Cyan)
	end
	local mapDef = snap.map and Config.Maps[snap.map]
	local diffDef = snap.difficulty and Config.Difficulties[snap.difficulty]
	if mapDef and diffDef then
		run.mapName.Text = mapDef.Name
		run.mapName.TextColor3 = mapDef.Color
		run.diff.Text = diffDef.Name
		run.diff.TextColor3 = diffDef.Color
		run.modeStroke.Color = diffDef.Color
	end
	if lastState ~= snap.state then
		lastState = snap.state
		UIKit.punch(top.wave, 1.2, 0.3)
	end

	local frac = math.clamp(snap.baddieHp / math.max(1, snap.baddieMax), 0, 1)
	top.baddie.set(frac)
	top.baddie.label.Text = `THE BADDIE   {Util.formatNumber(snap.baddieHp)} / {Util.formatNumber(snap.baddieMax)}`
	if lastBaddieHp and snap.baddieHp < lastBaddieHp then
		UIKit.shake(top.baddieHolder, 5, 0.2)
		UIKit.punch(top.heartBadge, 1.15, 0.2)
	end
	top.baddie.setColor(if frac < 0.3 then T.Danger else T.Accent.Pink)
	lastBaddieHp = snap.baddieHp
	vignette.Visible = frac < 0.3 and snap.state ~= "Over"

	if snap.boss then
		if not top.bossHolder.Visible then
			top.bossHolder.Visible = true
			top.boss.set(1, true)
		end
		top.boss.set(math.clamp(snap.boss.hp / math.max(1, snap.boss.max), 0, 1))
		top.boss.label.Text = `{string.upper(snap.boss.name)}   {Util.formatNumber(snap.boss.hp)}`
	else
		top.bossHolder.Visible = false
	end

	run.coins.Text = Util.short(snap.myCoins or 0)
	run.gems.Text = tostring(snap.myGems or 0)
	run.kills.Text = tostring(snap.myKills or 0)
	run.xp.Text = Util.short(snap.myXP or 0)

	updateSquad(snap.members)

	local downed = snap.state == "Downed"
	local canBuy = Config.Products.ReviveBaddie.Id ~= 0
	revive.card.Visible = downed and canBuy
	if downed and canBuy then
		revive.timer.Text = `Revive her within {snap.reviveLeft or 0}s or the run ends`
	end
end

----------------------------------------------------------------------
-- layout (desktop / gamepad / touch)
----------------------------------------------------------------------
local function applyLayout()
	local touch = UIKit.inputMode() == "Touch"
	local compact = UIKit.isCompact()
	top.scale.Scale = if compact then 0.86 else 1
	if touch then
		vitals.frame.AnchorPoint = Vector2.new(0, 0)
		vitals.frame.Position = UDim2.fromOffset(T.Margin, 104)
		squad.frame.Position = UDim2.fromOffset(T.Margin, 166)
		comboUI.frame.Position = UDim2.new(1, -140, 0.4, 0)
	else
		vitals.frame.AnchorPoint = Vector2.new(0, 1)
		vitals.frame.Position = UDim2.new(0, T.Margin, 1, -T.Margin)
		squad.frame.Position = UDim2.fromOffset(T.Margin, 106)
		comboUI.frame.Position = UDim2.new(1, -24, 0.46, 0)
	end
	xp.holder.Visible = not compact
	-- toasts sit above the hotbar
	UIKit.setToastOffset(if touch then 120 else 150)
	slotSig = nil
	updateAbilities()
	layoutAbilities()
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
local function onEnemyAppeared(model)
	if not State.inMatch or not model:IsA("Model") then
		return
	end
	local id = model:GetAttribute("EnemyId")
	if not id or model:GetAttribute("IsBoss") or seenEnemies[id] or not Config.Enemies[id] then
		return
	end
	-- only enemies in MY arena
	local root = model.PrimaryPart
	local char = player.Character
	local me = char and char:FindFirstChild("HumanoidRootPart")
	if not root or not me or (root.Position - me.Position).Magnitude > 250 then
		return
	end
	seenEnemies[id] = true
	local bestWave = if State.data then State.data.bestWave else 0
	-- veterans only see cards for enemies they haven't reached before
	if Config.Enemies[id].MinWave > 1 and (State.match and State.match.wave or 0) >= bestWave - 2 then
		table.insert(enemyQueue, id)
		pumpEnemyCards()
	end
end

local function resetForMatch(inMatch)
	hud.Visible = inMatch
	slotSig = nil
	lastBaddieHp = nil
	lastState = nil
	waveSeen = nil
	lastVictory = false
	seenEnemies = {}
	enemyQueue = {}
	combo.count = 0
	comboUI.frame.Visible = false
	for id, r in squad.rows do
		r.frame:Destroy()
		squad.rows[id] = nil
	end
	UIKit.setToastOffset(if inMatch then (if UIKit.inputMode() == "Touch" then 120 else 150) else 140)
	if not inMatch then
		UIKit.close(gameOver)
		revive.card.Visible = false
		vignette.Visible = false
		top.bossHolder.Visible = false
	end
end

function MatchUI.init()
	local _, root = UIKit.screen()
	hud = create("Frame", { Name = "MatchHUD", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, ZIndex = T.Layer.Hud, Parent = root })
	-- low-HP vignette: four soft red edges on their own full-screen gui (covers the top bar too)
	local vGui = create("ScreenGui", { Name = "PTB_Vignette", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = -1, Parent = player:WaitForChild("PlayerGui") })
	vignette = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, Parent = vGui })
	for _, e in {
		{ UDim2.fromScale(1, 0.24), UDim2.fromScale(0, 0), 90 },
		{ UDim2.fromScale(1, 0.24), UDim2.fromScale(0, 0.76), -90 },
		{ UDim2.fromScale(0.18, 1), UDim2.fromScale(0, 0), 0 },
		{ UDim2.fromScale(0.18, 1), UDim2.fromScale(0.82, 0), 180 },
	} do
		local edge = create("Frame", { Size = e[1], Position = e[2], BackgroundColor3 = T.Danger, BorderSizePixel = 0, Parent = vignette })
		create("UIGradient", { Rotation = e[3], Transparency = NumberSequence.new(0.3, 1), Parent = edge })
		table.insert(vignetteEdges, edge)
	end

	buildTop()
	buildRun()
	buildVitals()
	buildCombo()
	buildAbilities()
	buildXP()
	buildAnnouncer()
	buildBanner()
	buildIntroCards()
	buildRevive()
	buildGameOver()
	UIKit.onLayout(applyLayout)

	State.MatchChanged:Connect(updateMatch)
	State.AbilitiesChanged:Connect(updateAbilities)
	State.GameOver:Connect(showGameOver)
	State.DataChanged:Connect(updateXP)
	State.InMatchChanged:Connect(resetForMatch)
	resetForMatch(State.inMatch)
	updateXP(State.data)

	player.CharacterAdded:Connect(function(char)
		task.spawn(hookCharacter, char)
	end)
	if player.Character then
		task.spawn(hookCharacter, player.Character)
	end

	Net.get("Announce").OnClientEvent:Connect(function(text, colorName, big)
		if hud.Visible then
			doAnnounce(text, colorName, big)
		end
	end)

	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c, d)
		if not hud.Visible then
			return
		end
		if kind == "Hit" then
			showHitmarker(c)
		elseif kind == "Coin" then
			flyCoins(a, b or 1)
		elseif kind == "GemDrop" then
			flyGems(a, b or 1)
		elseif kind == "GemToast" then
			UIKit.toast(`+{a} gems  •  {b}`, "Cyan", "gem")
			Sound.play("Gem", 0.5)
		elseif kind == "Victory" then
			showBanner("VICTORY!", "She survived. You're iconic.", T.Success, 3)
		elseif kind == "Combo" then
			onCombo(a, b, c, d)
		elseif kind == "ComboEnd" then
			onComboEnd(a)
		elseif kind == "Streak" then
			onStreak(a, b, c)
		elseif kind == "AgainCount" then
			if (b or 1) > 1 then
				go.again:SetText(`READY {a}/{b}`)
				UIKit.punch(go.again.Instance, 1.1, 0.2)
			end
		elseif kind == "Wave" then
			if b then
				showBanner(`WAVE {a}`, `BOSS WAVE  •  {c} enemies incoming`, T.Danger, 2)
				Sound.play("BossAlert", 0.5, 0.9)
			else
				showBanner(`WAVE {a}`, `{c} enemies incoming`, T.Text, 1.6)
				Sound.play("WaveSting", 0.5)
			end
		elseif kind == "WaveClear" then
			showBanner("WAVE CLEARED", `+{b} coins   +{c} XP`, T.Success, 1.8)
			Sound.play("Reward", 0.5)
		elseif kind == "BossIntro" then
			showBossIntro(a, b, c)
		elseif kind == "BossDown" then
			showBanner("BOSS DEFEATED", tostring(b), T.Accent.Yellow, 2.2)
			FX.confetti()
		end
	end)

	CollectionService:GetInstanceAddedSignal("Enemy"):Connect(function(m)
		task.defer(onEnemyAppeared, m)
	end)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed or not State.inMatch then
			return
		end
		for slot, key in Config.LoadoutKeys do
			if input.KeyCode == key or input.KeyCode == PAD_KEYS[slot] then
				useSlot(slot)
			end
		end
	end)
end

function MatchUI.start()
	RunService.RenderStepped:Connect(function()
		if not hud.Visible then
			return
		end
		if comboUI.frame.Visible and combo.count >= 2 then
			local left = math.clamp((combo.expire - os.clock()) / combo.window, 0, 1)
			comboUI.drain.Size = UDim2.fromScale(left, 1)
		end
		if vignette.Visible then
			local a = 0.25 + math.sin(os.clock() * 5) * 0.2
			for _, edge in vignetteEdges do
				edge.BackgroundTransparency = a
			end
		end
	end)
	local tick = 0
	while true do
		task.wait(0.1)
		if hud.Visible then
			updateAbilities()
			tick += 1
			if tick % 3 == 0 and State.match then
				updateSquad(State.match.members)
			end
		end
	end
end

return MatchUI
