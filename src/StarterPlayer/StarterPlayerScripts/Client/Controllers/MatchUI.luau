-- In-match HUD: wave banner, Baddie + boss bars, run stats with flying coins, combo meter,
-- killstreak popups, hitmarkers, squad list, abilities, new-enemy cards, boss intro cards,
-- revive popup and the game-over recap.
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
local State = require(Lib.State)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)

local MatchUI = {}

local player = Players.LocalPlayer
local C = UIKit.C
local create = UIKit.create

local hud
local waveLabel, subLabel, baddieBar, bossBar, topFrame
local coinsLabel, killsLabel, xpRunLabel, gemsRunLabel, runPill, modeTag
local squadList, vignette
local vignetteEdges = {}
local abilityButtons = {} -- [slot] = refs
local abilityHolder
local slotSig = nil
local mouse = player:GetMouse()
local announceLabel, announceScale
local banner, bannerTitle, bannerSub, bannerBand
local comboFrame, comboNum, comboBonus, comboDrain, comboScale
local multiLabel
local streakLabel
local introCard, introName, introTag, introStripe
local newEnemyCard
local hitmarker
local revivePopup, reviveText
local xpBar, xpLevel
local gameOver, go = nil, {}
local lastBaddieHp = nil
local combo = { count = 0, expire = 0, window = 4 }
local seenEnemies = {}
local flyingCount = 0
local thumbCache = {}
local squadKillLabels = {}

local TIERS = {
	{ at = 0, color = C.White },
	{ at = 10, color = C.Yellow },
	{ at = 25, color = C.Orange },
	{ at = 50, color = C.Pink },
	{ at = 100, color = C.Purple },
	{ at = 200, color = C.Cyan },
}

local function tierColor(n)
	local c = C.White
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

----------------------------------------------------------------------
-- building blocks
----------------------------------------------------------------------
-- fade a title together with its outline (otherwise a black ghost of the stroke lingers)
local function fadeText(label, time)
	UIKit.tween(label, time, { TextTransparency = 1 })
	local st = label:FindFirstChildOfClass("UIStroke")
	if st then
		UIKit.tween(st, time, { Transparency = 1 })
	end
end

local function showText(label)
	label.TextTransparency = 0
	local st = label:FindFirstChildOfClass("UIStroke")
	if st then
		st.Transparency = 0
	end
end

-- where abilities aim: the mouse on PC, the middle of the screen on touch
local function aimPoint()
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	if not touchOnly and mouse.Hit then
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
			UIKit.shake(refs.btn, 5, 0.2)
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
		UIKit.punch(refs.btn, 0.85, 0.25)
	end
	Net.get("UseAbility"):FireServer(slot, aim)
end

local function buildTop()
	topFrame = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 2),
		Size = UDim2.fromOffset(520, 176),
		BackgroundTransparency = 1,
		Parent = hud,
	})
	local topScale = create("UIScale", { Parent = topFrame })
	UIKit.onLayout(function()
		if UIKit.isCompact() then
			-- phones: tuck wave + bars up into the (empty) middle of the top-bar row, like the very top on PC
			topScale.Scale = 0.8
			topFrame.Position = UDim2.new(0.5, 0, 0, 4 - UIKit.topInset())
		else
			topScale.Scale = 1
			topFrame.Position = UDim2.new(0.5, 0, 0, 2)
		end
	end)
	waveLabel = UIKit.title(topFrame, "WAVE 1", { size = UDim2.new(1, 0, 0, 50), color = C.White, strokeSize = 3.5, maxSize = 48 })
	subLabel = UIKit.text(topFrame, "", { size = UDim2.new(1, 0, 0, 24), pos = UDim2.fromOffset(0, 48), color = C.Cyan, maxSize = 22 })
	baddieBar = UIKit.bar(topFrame, {
		pos = UDim2.new(0.5, 18, 0, 80),
		anchor = Vector2.new(0.5, 0),
		size = UDim2.fromOffset(440, 34),
		color = C.Pink,
		text = "THE BADDIE",
		radius = 12,
	})
	UIKit.icon(topFrame, "heart", 50, UDim2.new(0.5, -226, 0, 72), { anchor = Vector2.new(0.5, 0), z = 5 })
	bossBar = UIKit.bar(topFrame, {
		pos = UDim2.new(0.5, 18, 0, 126),
		anchor = Vector2.new(0.5, 0),
		size = UDim2.fromOffset(400, 30),
		color = C.Red,
		text = "BOSS",
		radius = 10,
	})
	UIKit.icon(bossBar.back, "skull", 40, UDim2.new(0, -26, 0.5, 0), { anchor = Vector2.new(0.5, 0.5), z = 6 })
	bossBar.back.Visible = false
end

local function statChip(parent, icon, order, color)
	local chip = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(112, 40), LayoutOrder = order, Parent = parent })
	UIKit.icon(chip, icon, 32, UDim2.new(0, 0, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
	local label = UIKit.title(chip, "0", {
		size = UDim2.new(1, -38, 0.8, 0),
		pos = UDim2.new(0, 38, 0.1, 0),
		alignX = Enum.TextXAlignment.Left,
		color = color,
		maxSize = 28,
		z = 3,
	})
	return chip, label
end

local function buildSide()
	runPill = create("Frame", {
		Name = "RunPill",
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.fromOffset(490, 52),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.15,
		Parent = hud,
	})
	UIKit.corner(runPill, 26)
	UIKit.stroke(runPill, 3, C.Yellow, true)
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = runPill,
	})
	create("UIPadding", { PaddingLeft = UDim.new(0, 12), Parent = runPill })
	local coinChip
	coinChip, coinsLabel = statChip(runPill, "coin", 1, C.Yellow)
	coinChip.Name = "CoinChip"
	local _, k = statChip(runPill, "skull", 2, C.White)
	killsLabel = k
	local gemChip, g = statChip(runPill, "gem", 3, C.Cyan)
	gemChip.Name = "GemChip"
	gemsRunLabel = g
	local _, x = statChip(runPill, "star", 4, C.Yellow)
	xpRunLabel = x

	modeTag = create("Frame", {
		Name = "ModeTag",
		Position = UDim2.fromOffset(16, 72),
		Size = UDim2.fromOffset(300, 34),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.15,
		Parent = hud,
	})
	UIKit.corner(modeTag, 17)
	UIKit.stroke(modeTag, 2.5, C.Pink, true)
	UIKit.icon(modeTag, "map", 26, UDim2.new(0, 8, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
	UIKit.title(modeTag, "", { name = "MapName", size = UDim2.new(0.55, -40, 0.8, 0), pos = UDim2.new(0, 40, 0.1, 0), alignX = Enum.TextXAlignment.Left, maxSize = 20, z = 3 })
	UIKit.title(modeTag, "", { name = "Diff", size = UDim2.new(0.45, -12, 0.8, 0), pos = UDim2.new(0.55, 0, 0.1, 0), alignX = Enum.TextXAlignment.Right, maxSize = 20, z = 3 })

	squadList = create("Frame", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 200),
		Size = UDim2.fromOffset(240, 240),
		Name = "SquadList",
		BackgroundTransparency = 1,
		Parent = hud,
	})
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = squadList })
end

local function buildCombo()
	comboFrame = create("Frame", {
		Name = "Combo",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -24, 0.5, 40),
		Size = UDim2.fromOffset(210, 130),
		BackgroundTransparency = 1,
		Rotation = -6,
		Visible = false,
		Parent = hud,
	})
	comboScale = create("UIScale", { Parent = comboFrame })
	comboNum = UIKit.title(comboFrame, "2x", { size = UDim2.new(1, 0, 0, 70), color = C.White, strokeSize = 4, maxSize = 72 })
	UIKit.title(comboFrame, "COMBO", { size = UDim2.new(1, 0, 0, 26), pos = UDim2.fromOffset(0, 66), color = C.White, maxSize = 26 })
	comboBonus = UIKit.text(comboFrame, "+2% coins", { size = UDim2.new(1, 0, 0, 20), pos = UDim2.fromOffset(0, 92), color = C.Yellow, maxSize = 20 })
	local drainBack = create("Frame", {
		Position = UDim2.new(0.1, 0, 0, 116),
		Size = UDim2.new(0.8, 0, 0, 8),
		BackgroundColor3 = C.Ink,
		Parent = comboFrame,
	})
	UIKit.corner(drainBack, 4)
	comboDrain = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = C.Yellow, BorderSizePixel = 0, Parent = drainBack })
	UIKit.corner(comboDrain, 4)

	multiLabel = UIKit.title(hud, "", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.new(0.5, 0, 0.62, 0),
		size = UDim2.fromOffset(420, 48),
		color = C.Yellow,
		strokeSize = 3,
		maxSize = 44,
		z = 30,
		name = "Multi",
	})
	multiLabel.Visible = false

	streakLabel = UIKit.title(hud, "", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.new(0.5, 0, 0.3, 0),
		size = UDim2.fromOffset(900, 90),
		strokeSize = 5,
		maxSize = 86,
		z = 35,
		rotation = -4,
		name = "Streak",
	})
	streakLabel.Visible = false

	hitmarker = UIKit.icon(hud, "x", 22, UDim2.fromOffset(0, 0), { anchor = Vector2.new(0.5, 0.5), z = 50 })
	hitmarker.Visible = false
end

local function buildAbilities()
	abilityHolder = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -104),
		Size = UDim2.fromOffset(380, 108),
		BackgroundTransparency = 1,
		Parent = hud,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 18),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = abilityHolder,
	})
end

-- (re)build the 3 loadout buttons when the slots change
local function buildSlots(slots, levels)
	for _, refs in abilityButtons do
		refs.btn:Destroy()
	end
	abilityButtons = {}
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	for slot = 1, 3 do
		local id = slots[slot]
		local def = id and Config.Abilities[id]
		if not def then
			continue
		end
		local btn = UIKit.button(abilityHolder, "", def.Color, UDim2.fromOffset(98, 98), nil, function()
			useSlot(slot)
		end, { order = slot, radius = 49 })
		UIKit.icon(btn, def.Icon, 46, UDim2.new(0.5, 0, 0, 8), { anchor = Vector2.new(0.5, 0), z = 3, color = if def.Icon == "ring" or def.Icon == "dash" then C.White else nil })
		UIKit.title(btn, def.Name, { size = UDim2.new(1, -10, 0, 17), pos = UDim2.new(0, 5, 0, 56), z = 4, maxSize = 15 })
		-- level pips
		local pips = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 76), Size = UDim2.fromOffset(60, 8), ZIndex = 4, Parent = btn })
		create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 3), Parent = pips })
		for i = 1, Config.AbilityMaxLevel do
			local pip = create("Frame", { Size = UDim2.fromOffset(8, 8), BackgroundColor3 = if i <= (levels[slot] or 1) then C.Yellow else C.Ink, ZIndex = 4, Parent = pips })
			UIKit.corner(pip, 4)
		end
		if not touchOnly then
			local key = create("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0.5, 0, 1, 2),
				Size = UDim2.fromOffset(30, 26),
				BackgroundColor3 = C.Ink,
				ZIndex = 6,
				Parent = btn,
			})
			UIKit.corner(key, 8)
			UIKit.stroke(key, 2, C.White, true)
			UIKit.title(key, Config.LoadoutKeys[slot].Name, { z = 7, maxSize = 18, strokeSize = 0 })
		end
		local cover = create("Frame", {
			Name = "Cover",
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.fromScale(1, 0),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.4,
			ZIndex = 5,
			Parent = btn,
		})
		UIKit.corner(cover, 49)
		local cdText = UIKit.title(btn, "", { z = 6, maxSize = 36, name = "Cooldown", size = UDim2.new(1, 0, 0.7, 0), pos = UDim2.fromScale(0, 0.1) })
		local ring = create("UIStroke", { Thickness = 0, Color = Color3.new(1, 1, 1), ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = btn })
		abilityButtons[slot] = { btn = btn, cover = cover, text = cdText, ring = ring, wasReady = true, id = id, level = levels[slot] or 1 }
	end
end

local function buildBottomXP()
	local holder = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.fromOffset(520, 30),
		BackgroundTransparency = 1,
		Parent = hud,
	})
	local badge = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(74, 30),
		BackgroundColor3 = C.Cyan,
		ZIndex = 3,
		Parent = holder,
	})
	UIKit.corner(badge, 10)
	UIKit.stroke(badge, 2.5, C.Ink, true)
	xpLevel = UIKit.title(badge, "Lv 1", { z = 4, size = UDim2.new(1, -8, 1, -6), pos = UDim2.fromOffset(4, 3), strokeSize = 2 })
	xpBar = UIKit.bar(holder, {
		pos = UDim2.new(0, 80, 0.5, 0),
		anchor = Vector2.new(0, 0.5),
		size = UDim2.new(1, -80, 0, 18),
		color = C.Cyan,
		radius = 9,
		strokeSize = 2,
		maxText = 14,
	})
end

local function buildAnnouncer()
	announceLabel = UIKit.title(hud, "", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.new(0.5, 0, 0.36, 0),
		size = UDim2.fromOffset(900, 56),
		strokeSize = 4,
		maxSize = 50,
		z = 30,
	})
	announceScale = create("UIScale", { Parent = announceLabel })
	announceLabel.Visible = false
end

local announceToken = 0
local function announce(text, colorName, big)
	announceToken += 1
	local token = announceToken
	announceLabel.Text = text
	announceLabel.TextColor3 = UIKit.color(colorName)
	showText(announceLabel)
	announceLabel.Position = if big then UDim2.new(0.5, 0, 0.42, 0) else UDim2.new(0.5, 0, 0.47, 0)
	announceLabel.Size = if big then UDim2.fromOffset(900, 56) else UDim2.fromOffset(700, 36)
	announceLabel.Visible = true
	announceScale.Scale = 0.4
	UIKit.tween(announceScale, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
	task.delay(if big then 2.4 else 1.8, function()
		if token ~= announceToken then
			return
		end
		fadeText(announceLabel, 0.4)
		task.wait(0.4)
		if token == announceToken then
			announceLabel.Visible = false
		end
	end)
end

local function buildBanner()
	banner = create("Frame", {
		Name = "WaveBanner",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.3),
		Size = UDim2.new(1, 200, 0, 120),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 32,
		Parent = hud,
	})
	bannerBand = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, 0, 0, 86),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.2,
		Rotation = -2,
		ZIndex = 32,
		Parent = banner,
	})
	create("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.25, 0),
			NumberSequenceKeypoint.new(0.75, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bannerBand,
	})
	bannerTitle = UIKit.title(banner, "WAVE 1", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.fromScale(0.5, 0.42),
		size = UDim2.fromOffset(700, 78),
		strokeSize = 4,
		maxSize = 80,
		z = 34,
		rotation = -2,
	})
	bannerSub = UIKit.text(banner, "", {
		anchor = Vector2.new(0.5, 0),
		pos = UDim2.fromScale(0.5, 0.78),
		size = UDim2.fromOffset(600, 26),
		color = C.White,
		maxSize = 24,
		z = 34,
		rotation = -2,
	})
end

local bannerToken = 0
local function showBanner(title, sub, color, hold)
	bannerToken += 1
	local token = bannerToken
	banner.Visible = true
	bannerTitle.Text = title
	bannerTitle.TextColor3 = color
	bannerSub.Text = sub or ""
	showText(bannerTitle)
	showText(bannerSub)
	bannerBand.BackgroundTransparency = 0.2
	bannerBand.Size = UDim2.new(0, 0, 0, 86)
	UIKit.tween(bannerBand, 0.25, { Size = UDim2.new(1, 0, 0, 86) }, Enum.EasingStyle.Quart)
	UIKit.punch(bannerTitle, 2.2, 0.4)
	UIKit.shake(banner, 8, 0.3)
	task.delay(hold or 2, function()
		if token ~= bannerToken then
			return
		end
		fadeText(bannerTitle, 0.3)
		fadeText(bannerSub, 0.3)
		UIKit.tween(bannerBand, 0.3, { BackgroundTransparency = 1 })
		task.wait(0.32)
		if token == bannerToken then
			banner.Visible = false
		end
	end)
end

local function buildIntroCard()
	introCard = create("Frame", {
		Name = "BossIntro",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(-0.6, 0.5),
		Size = UDim2.new(0.9, 0, 0, 150),
		BackgroundColor3 = C.Ink,
		Rotation = -3,
		ZIndex = 40,
		Visible = false,
		Parent = hud,
	})
	UIKit.stroke(introCard, 4, C.Red, true)
	introStripe = create("Frame", { Size = UDim2.new(0, 18, 1, 0), BackgroundColor3 = C.Red, BorderSizePixel = 0, ZIndex = 41, Parent = introCard })
	UIKit.title(introCard, "BOSS INCOMING", { size = UDim2.new(1, -60, 0, 30), pos = UDim2.fromOffset(40, 10), color = C.Red, alignX = Enum.TextXAlignment.Left, z = 42, maxSize = 28 })
	introName = UIKit.title(introCard, "", { size = UDim2.new(1, -60, 0, 66), pos = UDim2.fromOffset(40, 40), alignX = Enum.TextXAlignment.Left, z = 42, maxSize = 64, strokeSize = 4 })
	introTag = UIKit.text(introCard, "", { size = UDim2.new(1, -60, 0, 28), pos = UDim2.fromOffset(40, 108), alignX = Enum.TextXAlignment.Left, color = C.Gray, z = 42, maxSize = 24 })
	UIKit.icon(introCard, "skull", 110, UDim2.new(1, -30, 0.5, 0), { anchor = Vector2.new(1, 0.5), z = 42, rotation = 10 })

	newEnemyCard = create("Frame", {
		Name = "NewEnemy",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, -420, 0.62, 0),
		Size = UDim2.fromOffset(380, 92),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.08,
		ZIndex = 38,
		Visible = false,
		Parent = hud,
	})
	UIKit.corner(newEnemyCard, 16)
	UIKit.stroke(newEnemyCard, 3, C.Green, true)
	UIKit.title(newEnemyCard, "NEW ENEMY", { name = "Kicker", size = UDim2.new(1, -24, 0, 22), pos = UDim2.fromOffset(14, 8), alignX = Enum.TextXAlignment.Left, color = C.Yellow, z = 39, maxSize = 20 })
	UIKit.title(newEnemyCard, "", { name = "EName", size = UDim2.new(1, -24, 0, 30), pos = UDim2.fromOffset(14, 30), alignX = Enum.TextXAlignment.Left, z = 39, maxSize = 30 })
	UIKit.text(newEnemyCard, "", { name = "EDesc", size = UDim2.new(1, -24, 0, 22), pos = UDim2.fromOffset(14, 62), alignX = Enum.TextXAlignment.Left, color = C.Gray, z = 39, maxSize = 20 })
end

local function showBossIntro(name, tagline, color)
	introCard.Visible = true
	introName.Text = name
	introName.TextColor3 = color
	introTag.Text = tagline
	introStripe.BackgroundColor3 = color
	introCard:FindFirstChildOfClass("UIStroke").Color = color
	introCard.Position = UDim2.fromScale(-0.6, 0.5)
	Sound.play("BossAlert", 0.7)
	Sound.duck(0.6, 2.5)
	UIKit.tween(introCard, 0.35, { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Back)
	FX.flash(color, 0.6, 0.5)
	task.delay(2.4, function()
		UIKit.tween(introCard, 0.3, { Position = UDim2.fromScale(1.6, 0.5) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		task.wait(0.32)
		introCard.Visible = false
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
	local color = Config.FamilyColors[def.Family] or C.Green
	newEnemyCard.EName.Text = string.upper(def.Name)
	newEnemyCard.EName.TextColor3 = color
	newEnemyCard.EDesc.Text = def.Desc or ""
	newEnemyCard:FindFirstChildOfClass("UIStroke").Color = color
	newEnemyCard.Visible = true
	newEnemyCard.Position = UDim2.new(0, -420, 0.62, 0)
	Sound.play("Pop", 0.4, 0.9)
	UIKit.tween(newEnemyCard, 0.35, { Position = UDim2.new(0, 16, 0.62, 0) }, Enum.EasingStyle.Back)
	task.delay(3.2, function()
		UIKit.tween(newEnemyCard, 0.25, { Position = UDim2.new(0, -420, 0.62, 0) })
		task.wait(0.3)
		newEnemyCard.Visible = false
		enemyCardBusy = false
		pumpEnemyCards()
	end)
end

local function buildRevive()
	revivePopup = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.58),
		Size = UDim2.fromOffset(480, 180),
		BackgroundColor3 = C.Panel,
		Visible = false,
		ZIndex = 40,
		Parent = hud,
	})
	UIKit.corner(revivePopup, 22)
	UIKit.stroke(revivePopup, 4, C.Red, true)
	reviveText = UIKit.title(revivePopup, "THE BADDIE IS DOWN!", { size = UDim2.new(1, -20, 0, 50), pos = UDim2.fromOffset(10, 12), color = C.Red, z = 41, maxSize = 34 })
	UIKit.button(revivePopup, "REVIVE HER NOW", "Pink", UDim2.fromOffset(360, 74), UDim2.new(0.5, 0, 1, -88), function()
		local id = Config.Products.ReviveBaddie.Id
		if id ~= 0 then
			MarketplaceService:PromptProductPurchase(player, id)
		end
	end, { anchor = Vector2.new(0.5, 0), z = 41, icon = "heart", shine = true })
end

local function statRow(parent, y, icon, caption, color)
	local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 40), Parent = parent })
	UIKit.icon(row, icon, 34, UDim2.new(0, 60, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 22 })
	UIKit.text(row, caption, { size = UDim2.new(0.5, -110, 0.8, 0), pos = UDim2.new(0, 104, 0.1, 0), alignX = Enum.TextXAlignment.Left, color = C.White, z = 22, maxSize = 26 })
	local value = UIKit.title(row, "0", { size = UDim2.new(0.4, 0, 0.9, 0), pos = UDim2.new(0.55, 0, 0.05, 0), alignX = Enum.TextXAlignment.Right, color = color, z = 22, maxSize = 32 })
	row.Visible = false
	return row, value
end

local function buildGameOver()
	local content
	gameOver, content = UIKit.panel("GameOverPanel", "THE BADDIE HAS FALLEN", UDim2.fromOffset(620, 620), { icon = "heart", accent = "Red" })
	go.rows = {}
	local defs = {
		{ "waves", "trophy", "Waves survived", C.Yellow },
		{ "kills", "skull", "Enemies defeated", C.White },
		{ "combo", "bolt", "Best combo", C.Orange },
		{ "bosses", "crown", "Bosses beaten", C.Pink },
		{ "coins", "coin", "Coins earned", C.Yellow },
		{ "gems", "gem", "Gems found", C.Cyan },
		{ "xp", "star", "XP earned", C.Yellow },
	}
	for i, d in defs do
		local row, value = statRow(content, (i - 1) * 44, d[2], d[3], d[4])
		go.rows[d[1]] = { row = row, value = value }
		table.insert(go.rows, go.rows[d[1]])
	end
	local lvHolder = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(60, 314), Size = UDim2.new(1, -120, 0, 40), Parent = content })
	go.lvLabel = UIKit.title(lvHolder, "Lv 1", { size = UDim2.new(0, 80, 1, 0), color = C.Cyan, z = 22, maxSize = 28 })
	go.lvBar = UIKit.bar(lvHolder, { pos = UDim2.new(0, 90, 0.5, 0), anchor = Vector2.new(0, 0.5), size = UDim2.new(1, -90, 0, 22), color = C.Cyan, radius = 11, z = 22, maxText = 16 })
	go.lvHolder = lvHolder
	go.best = UIKit.title(content, "NEW BEST!", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.new(1, -70, 0, 20),
		size = UDim2.fromOffset(170, 50),
		color = C.Yellow,
		rotation = 14,
		z = 30,
		maxSize = 40,
		strokeSize = 4,
	})
	go.tip = UIKit.text(content, "", { size = UDim2.new(1, 0, 0, 44), pos = UDim2.fromOffset(0, 362), color = C.Cyan, maxSize = 20, z = 22 })
	go.back = UIKit.text(content, "", { size = UDim2.new(1, 0, 0, 24), pos = UDim2.new(0, 0, 1, -28), color = C.Gray, maxSize = 20, z = 22 })
	-- PLAY AGAIN keeps the squad together and skips the lobby entirely
	go.againBtn, go.againLabel = UIKit.button(content, "PLAY AGAIN", "Green", UDim2.fromOffset(270, 62), UDim2.new(0.5, -6, 1, -102), function(btn)
		btn:SetAttribute("Disabled", true)
		go.againLabel.Text = "READY!"
		Sound.play("Reward", 0.4, 1.2)
		Net.get("PlayAgain"):FireServer()
	end, { anchor = Vector2.new(1, 0), z = 23, shine = true, icon = "play" })
	go.lobbyBtn = UIKit.button(content, "LOBBY", "Purple", UDim2.fromOffset(190, 62), UDim2.new(0.5, 6, 1, -102), function()
		Net.get("BackToLobby"):FireServer()
		UIKit.close(gameOver)
	end, { anchor = Vector2.new(0, 0), z = 23 })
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

----------------------------------------------------------------------
-- flying coins + hitmarker
----------------------------------------------------------------------
local function coinTarget()
	return UIKit.guiToRoot(coinsLabel.Parent)
end

local function flyCoins(worldPos, amount)
	local start = UIKit.worldToRoot(worldPos)
	if not start or flyingCount > 14 then
		return
	end
	local target = coinTarget()
	local n = math.clamp(math.floor(amount / 4) + 1, 1, 4)
	for i = 1, n do
		flyingCount += 1
		local icon = UIKit.icon(hud, "coin", 26, UDim2.fromOffset(start.X, start.Y), { anchor = Vector2.new(0.5, 0.5), z = 45 })
		local mid = Vector2.new(start.X + math.random(-80, 80), start.Y - 60 - math.random(0, 80))
		local delayT = (i - 1) * 0.05
		task.spawn(function()
			task.wait(delayT)
			local t0 = os.clock()
			local dur = 0.55 + math.random() * 0.1
			while true do
				local a = math.clamp((os.clock() - t0) / dur, 0, 1)
				local e = a * a
				local p = start:Lerp(mid, e):Lerp(mid:Lerp(target, e), e)
				icon.Position = UDim2.fromOffset(p.X, p.Y)
				icon.Rotation = a * 360
				if a >= 1 then
					break
				end
				RunService.RenderStepped:Wait()
			end
			icon:Destroy()
			flyingCount -= 1
			UIKit.punch(runPill, 1.08, 0.2)
			Sound.play("Coin", 0.22, 1 + math.min(combo.count, 40) * 0.012, 0.05)
		end)
	end
end

local function flyGems(worldPos, amount)
	local start = UIKit.worldToRoot(worldPos)
	Sound.play("Gem", 0.45, Sound.vary(1.1, 0.05), 0.1)
	FX.floatingText(worldPos + Vector3.new(0, 1, 0), `+{amount} GEM{if amount == 1 then "" else "S"}`, C.Cyan, { size = Vector2.new(130, 44) })
	if not start then
		return
	end
	local chip = gemsRunLabel.Parent
	local target = UIKit.guiToRoot(chip)
	for i = 1, math.clamp(amount, 1, 5) do
		local icon = UIKit.icon(hud, "gem", 30, UDim2.fromOffset(start.X, start.Y), { anchor = Vector2.new(0.5, 0.5), z = 45 })
		local mid = Vector2.new(start.X + math.random(-90, 90), start.Y - 80 - math.random(0, 60))
		task.spawn(function()
			task.wait((i - 1) * 0.07)
			local t0 = os.clock()
			local dur = 0.7
			while true do
				local a = math.clamp((os.clock() - t0) / dur, 0, 1)
				local e = a * a
				local p = start:Lerp(mid, e):Lerp(mid:Lerp(target, e), e)
				icon.Position = UDim2.fromOffset(p.X, p.Y)
				icon.Rotation = a * 540
				if a >= 1 then
					break
				end
				RunService.RenderStepped:Wait()
			end
			icon:Destroy()
			UIKit.punch(chip, 1.3, 0.3)
		end)
	end
end

local hitToken = 0
local function showHitmarker(crit)
	local m = UserInputService:GetMouseLocation()
	local inset = GuiService:GetGuiInset()
	local p = UIKit.screenToRoot(m - Vector2.new(0, inset.Y))
	hitmarker.Position = UDim2.fromOffset(p.X, p.Y)
	hitmarker.Visible = true
	hitmarker.Size = if crit then UDim2.fromOffset(34, 34) else UDim2.fromOffset(22, 22)
	for _, piece in hitmarker:GetChildren() do
		if piece:IsA("Frame") then
			piece.BackgroundColor3 = if crit then C.Yellow else C.White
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
		comboFrame.Visible = true
		comboNum.Text = `{count}x`
		local color = tierColor(count)
		comboNum.TextColor3 = color
		comboDrain.BackgroundColor3 = color
		comboBonus.Text = `+{math.floor(bonus * 100 + 0.5)}% coins`
		comboScale.Scale = 1.35
		UIKit.tween(comboScale, 0.22, { Scale = 1 }, Enum.EasingStyle.Back)
		comboFrame.Rotation = -6 + math.random(-3, 3)
	end
	if multiName then
		multiLabel.Text = multiName
		multiLabel.Visible = true
		showText(multiLabel)
		UIKit.punch(multiLabel, 1.8, 0.3)
		Sound.play("Cash", 0.35, 1 + (#multiName % 3) * 0.08)
		local token = os.clock()
		multiLabel:SetAttribute("T", token)
		task.delay(0.9, function()
			if multiLabel:GetAttribute("T") == token then
				fadeText(multiLabel, 0.25)
			end
		end)
	end
end

local function onComboEnd(final)
	combo.count = 0
	if comboFrame.Visible then
		comboNum.Text = `{final}x`
		UIKit.tween(comboScale, 0.2, { Scale = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.In)
		task.delay(0.21, function()
			if combo.count < 2 then
				comboFrame.Visible = false
				comboScale.Scale = 1
			end
		end)
	end
end

local function onStreak(text, colorName, at)
	streakLabel.Text = text .. "!"
	streakLabel.TextColor3 = UIKit.color(colorName)
	streakLabel.Visible = true
	showText(streakLabel)
	UIKit.punch(streakLabel, 2.5, 0.45)
	UIKit.shake(streakLabel, 10, 0.4)
	Sound.play("LevelSting", 0.5, 1 + math.min(at, 200) / 400)
	FX.flash(UIKit.color(colorName), 0.75, 0.4)
	local token = os.clock()
	streakLabel:SetAttribute("T", token)
	task.delay(1.6, function()
		if streakLabel:GetAttribute("T") == token then
			fadeText(streakLabel, 0.3)
		end
	end)
end

----------------------------------------------------------------------
-- updates
----------------------------------------------------------------------
local lastState = nil
local function updateMatch(snap)
	if not snap or not hud then
		return
	end
	if snap.state == "Starting" then
		waveLabel.Text = "GET READY!"
		subLabel.Text = `First wave in {snap.timer}...`
	elseif snap.state == "Intermission" then
		waveLabel.Text = `WAVE {snap.wave} CLEARED`
		subLabel.Text = `Next wave in {snap.timer}...`
	elseif snap.state == "Downed" then
		waveLabel.Text = `WAVE {snap.wave}`
		subLabel.Text = "SHE'S DOWN!"
	elseif snap.state == "Over" then
		waveLabel.Text = "GAME OVER"
		subLabel.Text = ""
	else
		waveLabel.Text = if snap.maxWave then `WAVE {snap.wave}/{snap.maxWave}` else `WAVE {snap.wave}`
		subLabel.Text = if snap.maxWave and snap.wave == snap.maxWave
			then `FINAL WAVE  •  {snap.enemiesLeft} enemies left`
			else `{snap.enemiesLeft} enemies left`
	end
	local mapDef = snap.map and Config.Maps[snap.map]
	local diffDef = snap.difficulty and Config.Difficulties[snap.difficulty]
	if mapDef and diffDef and modeTag then
		modeTag.MapName.Text = mapDef.Name
		modeTag.MapName.TextColor3 = mapDef.Color
		modeTag.Diff.Text = diffDef.Name
		modeTag.Diff.TextColor3 = diffDef.Color
		modeTag:FindFirstChildOfClass("UIStroke").Color = diffDef.Color
	end
	if lastState ~= snap.state then
		lastState = snap.state
		UIKit.punch(waveLabel, 1.25, 0.3)
	end

	local frac = math.clamp(snap.baddieHp / math.max(1, snap.baddieMax), 0, 1)
	baddieBar.set(frac)
	baddieBar.label.Text = `THE BADDIE   {Util.formatNumber(snap.baddieHp)} / {Util.formatNumber(snap.baddieMax)}`
	if lastBaddieHp and snap.baddieHp < lastBaddieHp then
		UIKit.shake(baddieBar.back, 5, 0.2)
	end
	baddieBar.fill.BackgroundColor3 = if frac < 0.3 then C.Red else C.Pink
	lastBaddieHp = snap.baddieHp
	vignette.Visible = frac < 0.3 and snap.state ~= "Over"

	if snap.boss then
		if not bossBar.back.Visible then
			bossBar.back.Visible = true
			bossBar.set(1, true)
		end
		bossBar.set(math.clamp(snap.boss.hp / math.max(1, snap.boss.max), 0, 1))
		bossBar.label.Text = `{snap.boss.name}  {Util.formatNumber(snap.boss.hp)}`
	else
		bossBar.back.Visible = false
	end

	coinsLabel.Text = Util.formatNumber(snap.myCoins or 0)
	gemsRunLabel.Text = tostring(snap.myGems or 0)
	killsLabel.Text = tostring(snap.myKills or 0)
	xpRunLabel.Text = tostring(snap.myXP or 0)

	-- squad rows (rebuilt only when membership / alive / kills change)
	local sig = ""
	for _, m in snap.members or {} do
		sig ..= `{m.userId}:{m.alive}:{(m.combo or 0) >= 10};`
	end
	if squadList:GetAttribute("Sig") ~= sig then
		squadList:SetAttribute("Sig", sig)
		for _, c in squadList:GetChildren() do
			if c:IsA("Frame") then
				c:Destroy()
			end
		end
		squadKillLabels = {}
		for i, m in snap.members or {} do
			local row = create("Frame", {
				Size = UDim2.new(1, 0, 0, 44),
				BackgroundColor3 = if m.alive then C.Panel else C.Ink,
				BackgroundTransparency = 0.12,
				LayoutOrder = i,
				Parent = squadList,
			})
			UIKit.corner(row, 22)
			UIKit.stroke(row, 2.5, if m.userId == player.UserId then C.Yellow else C.Purple, true)
			local img = create("ImageLabel", {
				Position = UDim2.fromOffset(4, 4),
				Size = UDim2.fromOffset(36, 36),
				BackgroundColor3 = C.Ink,
				ImageTransparency = if m.alive then 0 else 0.6,
				Parent = row,
			})
			UIKit.corner(img, 18)
			thumbnail(m.userId, img)
			UIKit.text(row, m.name, {
				size = UDim2.new(1, -120, 0.7, 0),
				pos = UDim2.new(0, 48, 0.15, 0),
				alignX = Enum.TextXAlignment.Left,
				color = if m.alive then C.White else C.Gray,
				maxSize = 20,
			})
			UIKit.icon(row, "skull", 20, UDim2.new(1, -66, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
			squadKillLabels[m.userId] = UIKit.title(row, tostring(m.kills), { size = UDim2.new(0, 40, 0.7, 0), pos = UDim2.new(1, -44, 0.15, 0), color = C.Cyan, maxSize = 20, alignX = Enum.TextXAlignment.Left })
			if (m.combo or 0) >= 10 then
				UIKit.icon(row, "bolt", 22, UDim2.new(0, 30, 0, -4), { z = 3 })
			end
		end
	end

	for _, m in snap.members or {} do
		local label = squadKillLabels[m.userId]
		if label then
			label.Text = tostring(m.kills)
		end
	end

	local downed = snap.state == "Downed" and Config.Products.ReviveBaddie.Id ~= 0
	revivePopup.Visible = downed
	if downed then
		reviveText.Text = `THE BADDIE IS DOWN!  {snap.reviveLeft or 0}s`
	end
end

local function updateAbilities()
	local a = State.abilities
	if not a or not a.slots then
		return
	end
	local sig = table.concat(a.slots, ",") .. "|" .. table.concat(a.levels or {}, ",")
	if sig ~= slotSig then
		slotSig = sig
		buildSlots(a.slots, a.levels or {})
	end
	local now = workspace:GetServerTimeNow()
	local quick = quickCharge()
	for slot, refs in abilityButtons do
		local ready
		if refs.id == "Nuke" then
			local charge = a.nukeCharge or 0
			local need = math.max(1, a.nukeNeed or 1)
			ready = charge >= need
			refs.cover.Size = UDim2.fromScale(1, if ready then 0 else 1 - charge / need)
			refs.text.Text = if ready then "" else `{charge}/{need}`
			refs.btn.Rotation = if ready then math.sin(os.clock() * 12) * 5 else 0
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
		refs.ring.Thickness = if ready then 3 + math.sin(os.clock() * 6) * 1.5 else 0
		if ready and not refs.wasReady then
			UIKit.punch(refs.btn, 1.25, 0.35)
			Sound.play("Sparkle", 0.3, 1.3)
		end
		refs.wasReady = ready
	end
end

local function updateXP(data)
	if not data or not xpBar then
		return
	end
	xpLevel.Text = "Lv " .. tostring(data.level)
	xpBar.set(math.clamp(data.xp / math.max(1, data.xpNeed), 0, 1))
	xpBar.label.Text = `{Util.formatNumber(data.xp)} / {Util.formatNumber(data.xpNeed)} XP`
end

----------------------------------------------------------------------
-- game over recap
----------------------------------------------------------------------
local function animateLevel(summary)
	local level = summary.levelStart or 1
	local xp = summary.xpStart or 0
	local finalLevel = summary.level or level
	local finalXP = summary.xpNow or xp
	go.lvLabel.Text = "Lv " .. level
	go.lvBar.set(xp / Util.xpForLevel(level), true)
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

local function setPanelAccent(panel, color)
	local header = panel:FindFirstChild("Header")
	if header then
		header.BackgroundColor3 = color
		for _, c in header:GetChildren() do
			if c:IsA("Frame") then
				c.BackgroundColor3 = color
			end
		end
	end
end

local function showGameOver(summary)
	local title = gameOver:FindFirstChild("Title")
	local victory = summary.victory == true
	if title then
		title.Text = if victory then "SHE SURVIVED!  VICTORY" elseif summary.reason == "Abandoned" then "SQUAD LEFT THE ARENA" else "THE BADDIE HAS FALLEN"
	end
	setPanelAccent(gameOver, if victory then C.Green else C.Red)
	for _, r in go.rows do
		r.row.Visible = false
	end
	go.lvHolder.Visible = false
	go.best.Visible = false
	go.tip.Text = TIPS[math.random(#TIPS)]
	go.tip.TextColor3 = C.Cyan
	if victory then
		local diffDef = Config.Difficulties[summary.difficulty or ""] 
		go.tip.Text = `{if diffDef then diffDef.Name else ""} CLEARED! Victory bonus: +{Util.formatNumber(summary.victoryCoins or 0)} coins  +{summary.victoryGems or 0} gems`
			.. (if summary.firstWin then "\nFIRST WIN OF THE DAY: DOUBLE COINS!" else "")
		go.tip.TextColor3 = C.Yellow
	end
	go.againBtn:SetAttribute("Disabled", nil)
	go.againLabel.Text = "PLAY AGAIN"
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
		{ "xp", summary.xp or 0 },
	}
	task.spawn(function()
		task.wait(0.5)
		for _, v in values do
			if not gameOver.Visible then
				return
			end
			local r = go.rows[v[1]]
			r.row.Visible = true
			UIKit.punch(r.row, 1.15, 0.25)
			Sound.play("Click", 0.4, 1.2)
			UIKit.countUp(r.value, 0, v[2], 0.45, Util.formatNumber)
			task.wait(0.28)
		end
		go.lvHolder.Visible = true
		animateLevel(summary)
		if summary.newBest then
			task.wait(0.4)
			go.best.Visible = true
			UIKit.punch(go.best, 2.6, 0.45)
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

function MatchUI.init()
	local _, root = UIKit.screen()
	hud = create("Frame", { Name = "MatchHUD", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, Parent = root })
	-- low-HP vignette: four soft red edges on their own full-screen gui (covers the top bar too)
	local vGui = create("ScreenGui", {
		Name = "PTB_Vignette",
		IgnoreGuiInset = true,
		ResetOnSpawn = false,
		DisplayOrder = -1,
		Parent = player:WaitForChild("PlayerGui"),
	})
	vignette = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false, Parent = vGui })
	for _, e in {
		{ UDim2.fromScale(1, 0.24), UDim2.fromScale(0, 0), 90 },
		{ UDim2.fromScale(1, 0.24), UDim2.fromScale(0, 0.76), -90 },
		{ UDim2.fromScale(0.18, 1), UDim2.fromScale(0, 0), 0 },
		{ UDim2.fromScale(0.18, 1), UDim2.fromScale(0.82, 0), 180 },
	} do
		local edge = create("Frame", { Size = e[1], Position = e[2], BackgroundColor3 = C.Red, BorderSizePixel = 0, Parent = vignette })
		create("UIGradient", { Rotation = e[3], Transparency = NumberSequence.new(0.3, 1), Parent = edge })
		table.insert(vignetteEdges, edge)
	end

	buildTop()
	buildSide()
	buildCombo()
	buildAbilities()
	buildBottomXP()
	buildAnnouncer()
	buildBanner()
	buildIntroCard()
	buildRevive()
	buildGameOver()

	State.MatchChanged:Connect(updateMatch)
	State.AbilitiesChanged:Connect(updateAbilities)
	State.GameOver:Connect(showGameOver)
	State.DataChanged:Connect(updateXP)
	State.InMatchChanged:Connect(function(inMatch)
		hud.Visible = inMatch
		slotSig = nil
		UIKit.setToastOffset(if inMatch then 220 else 140)
		lastBaddieHp = nil
		lastState = nil
		seenEnemies = {}
		enemyQueue = {}
		combo.count = 0
		comboFrame.Visible = false
		squadList:SetAttribute("Sig", nil)
		if not inMatch then
			UIKit.close(gameOver)
			revivePopup.Visible = false
			vignette.Visible = false
			bossBar.back.Visible = false
		end
	end)
	hud.Visible = State.inMatch
	UIKit.setToastOffset(if State.inMatch then 220 else 140)
	updateXP(State.data)

	Net.get("Announce").OnClientEvent:Connect(function(text, colorName, big)
		if hud.Visible then
			announce(text, colorName, big)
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
			showBanner("VICTORY!", "She survived. You're iconic.", C.Green, 3)
		elseif kind == "Combo" then
			onCombo(a, b, c, d)
		elseif kind == "ComboEnd" then
			onComboEnd(a)
		elseif kind == "Streak" then
			onStreak(a, b, c)
		elseif kind == "AgainCount" then
			if (b or 1) > 1 then
				go.againLabel.Text = `READY {a}/{b}`
				UIKit.punch(go.againBtn, 1.12, 0.2)
			end
		elseif kind == "Wave" then
			if b then
				showBanner(`WAVE {a}`, `BOSS WAVE  -  {c} enemies incoming`, C.Red, 2.2)
				Sound.play("BossAlert", 0.5, 0.9)
			else
				showBanner(`WAVE {a}`, `{c} enemies incoming`, C.White, 1.8)
				Sound.play("WaveSting", 0.5)
			end
		elseif kind == "WaveClear" then
			showBanner("WAVE CLEARED", `+{b} coins   +{c} XP`, C.Green, 2)
			Sound.play("Reward", 0.5)
		elseif kind == "BossIntro" then
			showBossIntro(a, b, c)
		elseif kind == "BossDown" then
			showBanner("BOSS DEFEATED", tostring(b), C.Yellow, 2.4)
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
			if input.KeyCode == key then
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
		if comboFrame.Visible and combo.count >= 2 then
			local left = math.clamp((combo.expire - os.clock()) / combo.window, 0, 1)
			comboDrain.Size = UDim2.fromScale(left, 1)
		end
		if vignette.Visible then
			local a = 0.25 + math.sin(os.clock() * 5) * 0.2
			for _, edge in vignetteEdges do
				edge.BackgroundTransparency = a
			end
		end
	end)
	while true do
		task.wait(0.1)
		if hud.Visible then
			updateAbilities()
		end
	end
end

return MatchUI
