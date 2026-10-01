-- LobbyUI: the lobby HUD and the lobby's own panels.
--   HUD:    profile card (avatar, level, rank, XP), coins + gems, the station rail (with
--           badges that say where something is waiting), today's quest tracker, the big
--           PLAY button (shows your squad when you're in one), settings + invite.
--   Panels: SQUAD UP (members, map + difficulty pickers), DAILY REWARD, QUESTS (daily +
--           weekly) and CODES. World prompts at every station open the matching panel.
local Players = game:GetService("Players")
local SocialService = game:GetService("SocialService")
local ProximityPromptService = game:GetService("ProximityPromptService")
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
local ShopUI = require(script.Parent.ShopUI)
local OutfitUI = require(script.Parent.OutfitUI)
local AbilitiesUI = require(script.Parent.AbilitiesUI)
local CratesUI = require(script.Parent.CratesUI)
local RebirthUI = require(script.Parent.RebirthUI)
local AchievementsUI = require(script.Parent.AchievementsUI)
local SettingsUI = require(script.Parent.SettingsUI)
local Animator = require(script.Parent.Animator)
local FX = require(script.Parent.FXController)

local LobbyUI = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme

local hud
local profile = {} -- avatar, level, rank, xp, rebirth
local badges: { [string]: any } = {}
local tiles: { [string]: any } = {}
local playButton, playHint, squadChip
local tracker = {}
local cornerButtons
local squadPanel, squadContent
local dailyPanel, questPanel, codesPanel
local daily: { [string]: any } = {}
local quests: { [string]: any } = { tab = "Daily" }
local codes: { [string]: any } = {}
local thumbCache = {}
local dailyAutoShown = false
local lastLevel = nil
local pendingMap = nil -- map picked at a portal before a squad existed

----------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------
local function invite()
	local ok, canInvite = pcall(SocialService.CanSendGameInviteAsync, SocialService, player)
	if ok and canInvite then
		pcall(SocialService.PromptGameInvite, SocialService, player)
	else
		UIKit.toast("Invites work in the published game. Share the link with your besties!", "Cyan", "users")
	end
end

local function thumbnail(userId, image)
	if thumbCache[userId] then
		image.Image = thumbCache[userId]
		return
	end
	task.spawn(function()
		local ok, url = pcall(Players.GetUserThumbnailAsync, Players, userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
		if ok then
			thumbCache[userId] = url
			if image.Parent then
				image.Image = url
			end
		end
	end)
end

local function avatar(parent, userId, sizePx, pos, props)
	props = props or {}
	local img = create("ImageLabel", {
		Name = "Avatar",
		BackgroundColor3 = T.Base,
		Size = UDim2.fromOffset(sizePx, sizePx),
		Position = pos,
		AnchorPoint = props.anchor or Vector2.zero,
		ZIndex = props.z or 1,
		Parent = parent,
	})
	UIKit.corner(img, "full")
	UIKit.stroke(img, props.stroke or 2.5, props.strokeColor or T.Text, true)
	thumbnail(userId, img)
	return img
end

local function clear(frame)
	for _, c in frame:GetChildren() do
		c:Destroy()
	end
end

-- section heading with an optional right-aligned hint
local function section(parent, text, y, color, hint)
	UIKit.label(parent, text, { style = "display", size = UDim2.fromOffset(320, 26), pos = UDim2.fromOffset(2, y), alignX = "Left", color = color or T.Text, max = 22, stroke = 2 })
	if hint then
		UIKit.label(parent, hint, { style = "small", size = UDim2.new(1, -340, 0, 22), pos = UDim2.new(1, 0, 0, y + 2), anchor = Vector2.new(1, 0), alignX = "Right" })
	end
end

local function unlockLevel()
	local d = State.data
	if not d then
		return 1
	end
	return if (d.rebirths or 0) > 0 then 999 else d.level or 1
end

----------------------------------------------------------------------
-- squad panel: members + MAP + DIFFICULTY (leader picks)
----------------------------------------------------------------------
local function mapStars(mapId)
	local wins = State.data and State.data.mapWins and State.data.mapWins[mapId]
	local n = 0
	for _, diff in { "Normal", "Hard", "Nightmare" } do
		if wins and wins[diff] then
			n += 1
		end
	end
	return n
end

-- a selectable card (map / difficulty): coloured face, yellow ring when selected, lock when not unlocked
local function pickCard(parent, props)
	local unlocked, selected = props.unlocked, props.selected
	local color = props.color
	local card = create("TextButton", {
		Name = props.name,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = if unlocked then color:Lerp(T.Surface, 0.55) else T.Base,
		Size = props.size,
		LayoutOrder = props.order,
		SelectionImageObject = UIKit.SelectionRing,
		Parent = parent,
	})
	UIKit.corner(card, T.Radius.L)
	UIKit.stroke(card, if selected then 4 else T.Stroke.Base, if selected then T.Selected elseif unlocked then T.Ink else T.Line, true)
	UIKit.shade(card, 0.25)
	if selected then
		local tag = create("Frame", {
			Name = "SelectedTag",
			BackgroundColor3 = T.Selected,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(1, -10, 0, 10),
			Size = UDim2.fromOffset(30, 30),
			ZIndex = 6,
			Parent = card,
		})
		UIKit.corner(tag, "full")
		UIKit.stroke(tag, T.Stroke.Thin, T.Ink, true)
		UIKit.icon(tag, "check", UDim2.fromScale(0.72, 0.72), UDim2.fromScale(0.5, 0.52), { anchor = Vector2.new(0.5, 0.5), z = 7, color = T.Ink })
	end
	local scale = create("UIScale", { Parent = card })
	card.MouseEnter:Connect(function()
		if UIKit.inputMode() ~= "Touch" and props.interactive then
			UIKit.tween(scale, T.Motion.Fast, { Scale = 1.04 })
		end
	end)
	card.MouseLeave:Connect(function()
		UIKit.tween(scale, T.Motion.Fast, { Scale = 1 })
	end)
	card.Activated:Connect(function()
		props.onClick(card)
	end)
	if props.tooltip then
		UIKit.tooltip(card, props.tooltip)
	end
	return card
end

local function mapPicker(parent, sq, isLeader, y)
	section(parent, "MAP", y, T.Accent.Cyan, if isLeader then "Higher maps pay more coins" else "The squad leader picks")
	local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y + 32), Size = UDim2.new(1, 0, 0, 132), Parent = parent })
	UIKit.list(row, { horizontal = true, gap = 10 })
	local level = unlockLevel()
	local ids = Util.sortedKeys(Config.Maps)
	local w = 1 / #ids
	for i, mapId in ids do
		local def = Config.Maps[mapId]
		local selected = sq.map == mapId
		local unlocked = level >= def.Level
		local card = pickCard(row, {
			name = mapId,
			size = UDim2.new(w, -10 * (#ids - 1) / #ids, 1, 0),
			order = i,
			color = def.Color,
			unlocked = unlocked,
			selected = selected,
			interactive = isLeader and unlocked,
			tooltip = def.Desc,
			onClick = function(card)
				if not isLeader then
					UIKit.deny(card)
					UIKit.toast("Only the squad leader can pick the map.", "Yellow", "crown")
					return
				end
				if not unlocked then
					UIKit.deny(card)
					UIKit.toast(`{def.Name} unlocks at level {def.Level}.`, "Red", "lock")
					return
				end
				if not selected then
					UIKit.click()
					Net.get("SquadSettings"):FireServer(mapId, nil)
				end
			end,
		})
		UIKit.label(card, def.Name, { style = "display", size = UDim2.new(1, -44, 0, 26), pos = UDim2.new(0.5, 0, 0, 10), anchor = Vector2.new(0.5, 0), color = if unlocked then T.Text else T.TextDim, max = 20, z = 3 })
		if unlocked then
			UIKit.chip(card, "coin", `x{def.Reward}`, { size = UDim2.fromOffset(84, 26), pos = UDim2.new(0.5, 0, 0, 44), anchor = Vector2.new(0.5, 0), color = T.Coin, max = 16, z = 3 })
			local stars = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 80), Size = UDim2.fromOffset(96, 26), ZIndex = 3, Parent = card })
			UIKit.list(stars, { horizontal = true, gap = 4, alignX = "Center" })
			local won = mapStars(mapId)
			for k = 1, 3 do
				UIKit.icon(stars, "star", 24, nil, { order = k, z = 4, color = if k <= won then T.Accent.Yellow else T.Line })
			end
			UIKit.tooltip(stars, "Stars: beat this map on Normal, Hard and Nightmare")
		else
			UIKit.icon(card, "lock", 34, UDim2.new(0.5, 0, 0, 44), { anchor = Vector2.new(0.5, 0), z = 3 })
			UIKit.label(card, `LEVEL {def.Level}`, { style = "display", size = UDim2.new(1, -16, 0, 22), pos = UDim2.new(0, 8, 1, -32), color = T.Accent.Yellow, max = 18, z = 3 })
		end
	end
end

local function difficultyPicker(parent, sq, isLeader, y)
	section(parent, "DIFFICULTY", y, T.Accent.Orange, if isLeader then "Harder = more coins + gems" else nil)
	local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y + 32), Size = UDim2.new(1, 0, 0, 86), Parent = parent })
	UIKit.list(row, { horizontal = true, gap = 10 })
	local level = unlockLevel()
	local ids = Util.sortedKeys(Config.Difficulties)
	for i, diffId in ids do
		local def = Config.Difficulties[diffId]
		local selected = sq.difficulty == diffId
		local unlocked = level >= def.Level
		local card = pickCard(row, {
			name = diffId,
			size = UDim2.new(1 / #ids, -10 * (#ids - 1) / #ids, 1, 0),
			order = i,
			color = def.Color,
			unlocked = unlocked,
			selected = selected,
			interactive = isLeader and unlocked,
			tooltip = def.Desc,
			onClick = function(card)
				if not isLeader then
					UIKit.deny(card)
					UIKit.toast("Only the squad leader can pick the difficulty.", "Yellow", "crown")
					return
				end
				if not unlocked then
					UIKit.deny(card)
					UIKit.toast(`{def.Name} unlocks at level {def.Level}.`, "Red", "lock")
					return
				end
				if not selected then
					UIKit.click()
					Net.get("SquadSettings"):FireServer(nil, diffId)
				end
			end,
		})
		UIKit.label(card, def.Name, { style = "display", size = UDim2.new(1, -48, 0, 28), pos = UDim2.new(0.5, 0, 0, 12), anchor = Vector2.new(0.5, 0), color = if unlocked then def.Color else T.TextDim, max = 24, z = 3, strokeColor = T.Ink })
		local sub = if not unlocked then `LEVEL {def.Level}` elseif def.Waves then `{def.Waves} WAVES  •  x{def.Reward} COINS` else `NO LIMIT  •  x{def.Reward} COINS`
		UIKit.label(card, sub, { style = "small", size = UDim2.new(1, -16, 0, 20), pos = UDim2.fromOffset(8, 48), color = if unlocked then T.Text else T.Accent.Yellow, max = 15, z = 3 })
		if not unlocked then
			UIKit.icon(card, "lock", 22, UDim2.new(1, -10, 0, 10), { anchor = Vector2.new(1, 0), z = 3 })
		end
	end
end

local function optionCard(parent, title, desc, color, icon, pos, onClick)
	local b = UIKit.Button(parent, "", { color = color, size = UDim2.new(0.5, -8, 0, 120), pos = pos, onClick = onClick, shine = true, radius = T.Radius.XL })
	-- icon in a dark well, description in the card's ink colour: both readable on yellow too
	local well = create("Frame", { Name = "IconWell", BackgroundColor3 = T.Ink, BackgroundTransparency = 0.4, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 16, 0.5, 0), Size = UDim2.fromOffset(78, 78), ZIndex = 4, Parent = b.Face })
	UIKit.corner(well, "full")
	UIKit.icon(well, icon, UDim2.fromScale(0.78, 0.78), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 5, rotation = -6 })
	UIKit.label(b.Face, title, { style = "display", size = UDim2.new(1, -120, 0, 38), pos = UDim2.fromOffset(108, 18), alignX = "Left", max = 34, z = 6, strokeColor = T.inkFor(T.color(color)) })
	UIKit.label(b.Face, desc, { style = "body", size = UDim2.new(1, -124, 0, 40), pos = UDim2.fromOffset(110, 58), alignX = "Left", alignY = "Top", color = T.inkFor(T.color(color)), max = 17, z = 6 })
	return b
end

local function squadRow(list, s, order)
	local row = UIKit.card(list, { size = UDim2.new(1, -12, 0, 76), order = order, name = "Squad_" .. tostring(s.id) })
	avatar(row, s.leaderId, 54, UDim2.new(0, 12, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
	UIKit.label(row, `{s.leaderName}'s squad`, { style = "heading", size = UDim2.new(0.5, -80, 0, 28), pos = UDim2.fromOffset(78, 10), alignX = "Left", max = 22, z = 2 })
	local mapDef = Config.Maps[s.map or ""]
	local diffDef = Config.Difficulties[s.difficulty or ""]
	if mapDef and diffDef then
		local tags = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(78, 42), Size = UDim2.new(0.6, -80, 0, 24), ZIndex = 2, Parent = row })
		UIKit.list(tags, { horizontal = true, gap = 6 })
		UIKit.chip(tags, "map", mapDef.Name, { size = UDim2.fromOffset(150, 24), color = mapDef.Color, max = 14, order = 1, z = 3 })
		UIKit.chip(tags, nil, diffDef.Name, { size = UDim2.fromOffset(104, 24), color = diffDef.Color, max = 14, order = 2, z = 3 })
	end
	local full = #s.members >= s.max
	UIKit.chip(row, "users", `{#s.members}/{s.max}`, { size = UDim2.fromOffset(84, 32), pos = UDim2.new(1, -170, 0.5, 0), anchor = Vector2.new(1, 0.5), color = T.Info, max = 18, z = 2 })
	local squadId = s.id
	UIKit.Button(row, if full then "FULL" else "JOIN", {
		color = "Green",
		size = UDim2.fromOffset(140, 52),
		pos = UDim2.new(1, -12, 0.5, -2),
		anchor = Vector2.new(1, 0.5),
		z = 3,
		enabled = not full,
		reason = "That squad is full.",
		onClick = function(b)
			b:SetBusy(true)
			Net.get("SquadJoin"):FireServer(squadId)
		end,
	})
end

local function memberSlot(parent, sq, m, order)
	local slot = UIKit.card(parent, {
		size = UDim2.new(0.25, -9, 1, 0),
		order = order,
		color = if m then T.Raised else T.Base,
		accent = if m and m.userId == player.UserId then T.Selected elseif m then T.Ink else T.Line,
	})
	if m then
		avatar(slot, m.userId, 56, UDim2.new(0, 12, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
		UIKit.label(slot, m.name, { style = "heading", size = UDim2.new(1, -90, 0, 26), pos = UDim2.fromOffset(78, 16), alignX = "Left", max = 19, z = 2 })
		if m.userId == sq.leaderId then
			UIKit.icon(slot, "crown", 28, UDim2.fromOffset(52, 2), { z = 4, rotation = 12 })
			UIKit.label(slot, "LEADER", { style = "display", size = UDim2.new(1, -90, 0, 20), pos = UDim2.fromOffset(78, 44), alignX = "Left", color = T.Accent.Yellow, max = 15, z = 2 })
		else
			UIKit.label(slot, "READY", { style = "display", size = UDim2.new(1, -90, 0, 20), pos = UDim2.fromOffset(78, 44), alignX = "Left", color = T.Success, max = 15, z = 2 })
		end
	else
		local b = UIKit.Button(slot, "INVITE", { color = T.Lifted, size = UDim2.new(1, -20, 0, 48), pos = UDim2.fromScale(0.5, 0.5), anchor = Vector2.new(0.5, 0.5), icon = "plus", onClick = invite, z = 2, max = 18 })
		b:SetTooltip("Invite a friend to this server")
	end
end

local squadSig = nil
local function renderSquads(force)
	if not squadContent then
		return
	end
	local sq = State.mySquad()
	-- rebuild only when something visible changed (no flicker on unrelated updates)
	local sig = tostring(unlockLevel()) .. "|"
	if sq then
		sig ..= `{sq.id}:{sq.map}:{sq.difficulty}:{sq.leaderId}:{sq.starting}`
		for _, m in sq.members do
			sig ..= ":" .. m.userId
		end
	else
		for _, s in State.squads do
			sig ..= `{s.id}/{#s.members}/{s.map}/{s.difficulty}/{s.starting};`
		end
	end
	if sig == squadSig and not force then
		return
	end
	squadSig = sig
	clear(squadContent)
	local panel = UIKit.getPanel(squadPanel)
	if not sq then
		panel.setSubtitle("Team up with up to 4 players to protect THE BADDIE")
		optionCard(squadContent, "CREATE SQUAD", "Pick the map + difficulty, then invite your besties.", "Green", "users", UDim2.fromOffset(0, 0), function(b)
			b:SetBusy(true)
			Net.get("SquadCreate"):FireServer(pendingMap)
		end)
		optionCard(squadContent, "QUICK PLAY", "Jump straight into the next open squad.", "Yellow", "bolt", UDim2.new(0.5, 8, 0, 0), function(b)
			b:SetBusy(true)
			Net.get("SquadQuickPlay"):FireServer()
		end)
		section(squadContent, "OPEN SQUADS", 140, T.Accent.Cyan)
		local list = create("ScrollingFrame", {
			Position = UDim2.fromOffset(0, 172),
			Size = UDim2.new(1, 0, 1, -172),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			ScrollBarImageColor3 = T.Accent.Cyan,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			Parent = squadContent,
		})
		UIKit.list(list, { gap = 8 })
		UIKit.padding(list, 0, { top = 4, left = 4, right = 4, bottom = 8 })
		local any = false
		for i, s in State.squads do
			if not s.starting then
				any = true
				squadRow(list, s, i)
			end
		end
		if not any then
			local empty = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -12, 0, 150), Parent = list })
			UIKit.icon(empty, "users", 56, UDim2.new(0.5, 0, 0, 16), { anchor = Vector2.new(0.5, 0), color = T.TextDim })
			UIKit.label(empty, "No open squads right now.", { style = "heading", size = UDim2.new(1, 0, 0, 28), pos = UDim2.fromOffset(0, 82), color = T.TextMuted, max = 22 })
			UIKit.label(empty, "Create one and invite your besties, or hit QUICK PLAY.", { style = "body", size = UDim2.new(1, 0, 0, 22), pos = UDim2.fromOffset(0, 112), color = T.TextDim })
		end
		return
	end

	local isLeader = sq.leaderId == player.UserId
	panel.setSubtitle(if isLeader then "You lead: pick the map + difficulty, then START" else `{sq.leaderName} is picking the map + difficulty`)
	local slots = create("Frame", { Size = UDim2.new(1, 0, 0, 84), BackgroundTransparency = 1, Parent = squadContent })
	UIKit.list(slots, { horizontal = true, gap = 12 })
	for i = 1, sq.max do
		memberSlot(slots, sq, sq.members[i], i)
	end
	mapPicker(squadContent, sq, isLeader, 96)
	difficultyPicker(squadContent, sq, isLeader, 266)

	local footer = create("Frame", { Position = UDim2.new(0, 0, 1, -62), Size = UDim2.new(1, 0, 0, 62), BackgroundTransparency = 1, Parent = squadContent })
	if isLeader then
		UIKit.Button(footer, `START  {#sq.members}/{sq.max}`, {
			color = "Green",
			size = UDim2.new(0.5, -8, 1, 0),
			icon = "play",
			shine = true,
			onClick = function(b)
				b:SetBusy(true)
				Net.get("SquadStart"):FireServer()
			end,
		})
	else
		local waiting = UIKit.card(footer, { size = UDim2.new(0.5, -8, 1, -4), color = T.Base, accent = T.Line })
		UIKit.label(waiting, `Waiting for {sq.leaderName} to start...`, { style = "heading", size = UDim2.new(1, -24, 0.6, 0), pos = UDim2.fromScale(0.5, 0.5), anchor = Vector2.new(0.5, 0.5), color = T.Accent.Yellow, max = 20 })
	end
	UIKit.Button(footer, "INVITE", { color = "Cyan", size = UDim2.new(0.25, -8, 1, 0), pos = UDim2.new(0.5, 8, 0, 0), icon = "users", onClick = invite })
	UIKit.Button(footer, "LEAVE", {
		color = "Red",
		size = UDim2.new(0.25, -8, 1, 0),
		pos = UDim2.new(0.75, 8, 0, 0),
		onClick = function(b)
			b:SetBusy(true)
			Net.get("SquadLeave"):FireServer()
		end,
	})
end

-- a map portal was used: preselect that map (create a squad, or switch if you lead one)
local function playMap(mapId)
	local def = Config.Maps[mapId]
	if def and unlockLevel() < def.Level then
		UIKit.toast(`{def.Name} unlocks at level {def.Level}.`, "Red", "lock")
		UIKit.deny(nil)
		return
	end
	local sq = State.mySquad()
	if not sq then
		pendingMap = mapId
		Net.get("SquadCreate"):FireServer(mapId)
	elseif sq.leaderId == player.UserId then
		Net.get("SquadSettings"):FireServer(mapId, nil)
	end
	UIKit.open(squadPanel)
end

----------------------------------------------------------------------
-- daily reward panel
----------------------------------------------------------------------
local function dailyInfo()
	local d = State.data
	if not d then
		return nil
	end
	local now = workspace:GetServerTimeNow()
	local last = tonumber(d.daily.last) or 0
	local streak = tonumber(d.daily.streak) or 0
	local remaining = last + Config.Daily.Cooldown - now
	local nextStreak = if remaining > 0 or now - last <= Config.Daily.StreakWindow then streak + 1 else 1
	local rewards = Config.Daily.Rewards
	return {
		claimable = remaining <= 0,
		remaining = remaining,
		streak = streak,
		nextStreak = nextStreak,
		reward = rewards[math.min(nextStreak, #rewards)],
		gems = Config.Daily.Gems[((nextStreak - 1) % #Config.Daily.Gems) + 1] or 0,
	}
end

local function updateDaily()
	local info = dailyInfo()
	if not info or not daily.button then
		return
	end
	local today = math.min(info.nextStreak, #Config.Daily.Rewards)
	daily.streak.Text = if info.claimable
		then (if info.nextStreak == 1 and info.streak > 1 then "STREAK RESET  •  DAY 1 REWARD" else `DAY {info.nextStreak} REWARD`)
		else `{info.streak} DAY STREAK  •  TOMORROW: DAY {info.streak + 1}`
	daily.reward.Text = `+{Util.formatNumber(info.reward)}`
	daily.gems.Visible = info.gems > 0
	daily.gemsLabel.Text = `+{info.gems}`
	if info.claimable then
		if daily.state ~= "claim" then
			daily.state = "claim"
			daily.button:SetText("CLAIM!"):SetColor("Green"):SetEnabled(true)
		end
		daily.status.Text = "Your reward is ready!"
		daily.status.TextColor3 = T.Success
	else
		daily.state = "wait"
		daily.button:SetText(Util.formatTime(info.remaining)):SetColor("Green"):SetEnabled(false, "Come back when the timer runs out!")
		daily.status.Text = "Next reward unlocks in"
		daily.status.TextColor3 = T.TextMuted
	end
	for i, cell in daily.cells do
		local active = i == today and info.claimable
		local done = i < info.nextStreak or (i == today and not info.claimable)
		cell.frame.BackgroundColor3 = if active then T.Accent.Pink elseif done then T.Base else T.Raised
		cell.stroke.Color = if active then T.Selected else T.Ink
		cell.stroke.Thickness = if active then 4 else T.Stroke.Base
		cell.check.Visible = done
		cell.icon.Visible = not done
	end
	UIKit.setBadge(badges.Daily, info.claimable)
	if info.claimable and not dailyAutoShown and not State.inMatch then
		dailyAutoShown = true
		task.spawn(function()
			-- wait for the loading screen + intro cutscene to finish first
			local t0 = os.clock()
			while not player:GetAttribute("PTB_IntroDone") and os.clock() - t0 < 90 do
				task.wait(0.25)
			end
			task.wait(1.2)
			if not State.inMatch and not UIKit.anyOpen() then
				UIKit.open(dailyPanel)
			end
		end)
	end
end

local function buildDaily()
	local content, panel
	dailyPanel, content, panel = UIKit.panel("DailyPanel", "DAILY REWARD", UDim2.fromOffset(660, 450), {
		icon = "gift",
		accent = "Orange",
		subtitle = "Come back every day. Days 3, 5 and 7 give gems!",
		onOpen = updateDaily,
	})
	local _ = panel
	local row = create("Frame", { Size = UDim2.new(1, 0, 0, 124), BackgroundTransparency = 1, Parent = content })
	UIKit.list(row, { horizontal = true, gap = 8, alignX = "Center" })
	daily.cells = {}
	local n = #Config.Daily.Rewards
	for i, amount in Config.Daily.Rewards do
		local cell = UIKit.card(row, { size = UDim2.new(1 / n, -8 * (n - 1) / n, 1, 0), order = i, radius = T.Radius.M })
		local stroke = cell:FindFirstChildOfClass("UIStroke")
		UIKit.label(cell, "DAY " .. i, { style = "display", size = UDim2.new(1, -8, 0, 18), pos = UDim2.fromOffset(4, 8), max = 15, z = 2 })
		local icon = UIKit.icon(cell, if i == n then "crown" else "gift", 38, UDim2.new(0.5, 0, 0, 30), { anchor = Vector2.new(0.5, 0), z = 2 })
		local check = UIKit.icon(cell, "check", 40, UDim2.new(0.5, 0, 0, 30), { anchor = Vector2.new(0.5, 0), z = 3, color = T.Success })
		check.Visible = false
		UIKit.label(cell, Util.short(amount), { style = "display", size = UDim2.new(1, -8, 0, 20), pos = UDim2.new(0, 4, 1, -52), color = T.Coin, max = 17, z = 2 })
		local gems = Config.Daily.Gems[i] or 0
		if gems > 0 then
			UIKit.chip(cell, "gem", `+{gems}`, { size = UDim2.new(1, -10, 0, 25), pos = UDim2.new(0.5, 0, 1, -28), anchor = Vector2.new(0.5, 0), color = T.Gem, font = T.Font.Display, max = 17, z = 3, alignX = "Center" })
		end
		daily.cells[i] = { frame = cell, stroke = stroke, check = check, icon = icon }
	end
	-- today's reward
	local rewardRow = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 136), Size = UDim2.new(1, 0, 0, 96), Parent = content })
	daily.streak = UIKit.label(rewardRow, "0 DAY STREAK", { style = "display", size = UDim2.new(1, 0, 0, 24), color = T.Accent.Orange, max = 22 })
	local amountRow = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, 0, 0, 62), Parent = rewardRow })
	UIKit.list(amountRow, { horizontal = true, gap = 12, alignX = "Center", alignY = "Center" })
	UIKit.icon(amountRow, "coin", 54, nil, { order = 1, z = 2 })
	daily.reward = UIKit.label(amountRow, "+100", { style = "display", size = UDim2.fromOffset(200, 58), color = T.Coin, max = 54, stroke = 4, order = 2, alignX = "Left" })
	daily.gems = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(130, 58), LayoutOrder = 3, Parent = amountRow })
	UIKit.icon(daily.gems, "gem", 44, UDim2.new(0, 0, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
	daily.gemsLabel = UIKit.label(daily.gems, "+5", { style = "display", size = UDim2.new(1, -52, 0, 46), pos = UDim2.new(0, 52, 0.5, 0), anchor = Vector2.new(0, 0.5), color = T.Gem, max = 40, stroke = 3, alignX = "Left" })
	daily.status = UIKit.label(content, "", { style = "body", size = UDim2.new(1, 0, 0, 22), pos = UDim2.new(0, 0, 1, -98), color = T.TextMuted })
	daily.button = UIKit.Button(content, "CLAIM!", {
		color = "Green",
		size = UDim2.fromOffset(340, 70),
		pos = UDim2.new(0.5, 0, 1, -72),
		anchor = Vector2.new(0.5, 0),
		icon = "gift",
		shine = true,
		onClick = function(b)
			b:SetBusy(true)
			Net.get("ClaimDaily"):FireServer()
			Animator.openChest()
			task.delay(2, function()
				b:SetBusy(false)
				updateDaily()
			end)
		end,
	})
end

----------------------------------------------------------------------
-- quests panel (daily + weekly tabs) + the HUD tracker
----------------------------------------------------------------------
local function questLists()
	local d = State.data
	local daily_ = (d and d.quests and d.quests.list) or {}
	local weekly = (d and d.weekly and d.weekly.list) or {}
	return daily_, weekly
end

local function claimableIn(list, defs)
	local n = 0
	for _, q in list do
		local def = defs[q.id]
		if def and not q.claimed and q.progress >= def.Goal then
			n += 1
		end
	end
	return n
end

local QUEST_ICONS = {
	Kill = "skull",
	Wave = "trophy",
	WaveClear = "trophy",
	Boss = "crown",
	Combo = "bolt",
	Match = "play",
	Ability = "nuke",
	Heal = "heart",
	Coins = "coin",
	Gems = "gem",
	SquadMatch = "users",
	Win = "trophy",
	HardWin = "skull",
	Elite = "star",
	Crate = "crate",
	WeaponUpgrade = "hammer",
	EndlessWave = "ring",
}

local function questIcon(kind)
	if string.sub(kind, 1, 5) == "Kill_" then
		return "skull"
	end
	return QUEST_ICONS[kind] or "scroll"
end

local function questCard(parent, q, def, index, weekly)
	local complete = q.progress >= def.Goal
	local card = UIKit.card(parent, {
		size = UDim2.new(1, -12, 0, 92),
		order = index,
		color = if q.claimed then T.Base else T.Raised,
		accent = if complete and not q.claimed then T.Success else T.Ink,
	})
	local well = create("Frame", { BackgroundColor3 = T.Base, Position = UDim2.new(0, 12, 0.5, 0), AnchorPoint = Vector2.new(0, 0.5), Size = UDim2.fromOffset(62, 62), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.M)
	UIKit.stroke(well, T.Stroke.Thin, if complete then T.Success else T.Line, true)
	UIKit.icon(well, if q.claimed then "check" else questIcon(def.Kind), UDim2.fromScale(0.7, 0.7), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3, color = if q.claimed then T.Success else nil })
	UIKit.label(card, def.Text, { style = "heading", size = UDim2.new(0.56, -92, 0, 28), pos = UDim2.fromOffset(88, 12), alignX = "Left", max = 21, z = 2, color = if q.claimed then T.TextDim else T.Text })
	local bar = UIKit.bar(card, { pos = UDim2.fromOffset(88, 50), size = UDim2.new(0.56, -92, 0, 24), color = if complete then T.Success else T.Info, radius = 12, z = 2, maxText = 15, strokeSize = 2 })
	bar.set(math.clamp(q.progress / def.Goal, 0, 1), true)
	bar.label.Text = `{Util.formatNumber(math.min(q.progress, def.Goal))} / {Util.formatNumber(def.Goal)}`
	-- rewards
	local rewards = create("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.56, 6, 0.5, 0), AnchorPoint = Vector2.new(0, 0.5), Size = UDim2.new(0.22, -10, 0, 66), ZIndex = 2, Parent = card })
	UIKit.list(rewards, { gap = 6, alignY = "Center" })
	UIKit.chip(rewards, "coin", Util.formatNumber(def.Coins), { size = UDim2.new(1, 0, 0, 28), color = T.Coin, order = 1, z = 3, max = 16 })
	if weekly then
		UIKit.chip(rewards, "gem", `{def.Gems}`, { size = UDim2.new(1, 0, 0, 28), color = T.Gem, order = 2, z = 3, max = 16 })
	else
		UIKit.chip(rewards, "star", `{def.XP} XP`, { size = UDim2.new(1, 0, 0, 28), color = T.XP, order = 2, z = 3, max = 16 })
	end
	local slot = UDim2.new(0.22, -24, 0, 56)
	local pos = UDim2.new(1, -12, 0.5, -2)
	if q.claimed then
		local done = UIKit.chip(card, "check", "DONE", { size = UDim2.new(0.22, -24, 0, 40), pos = pos, anchor = Vector2.new(1, 0.5), color = T.Success, font = T.Font.Display, max = 18, z = 3 })
		local _ = done
	elseif complete then
		UIKit.Button(card, "CLAIM", {
			color = "Green",
			size = slot,
			pos = pos,
			anchor = Vector2.new(1, 0.5),
			shine = true,
			z = 3,
			onClick = function(b)
				b:SetBusy(true)
				Net.get(if weekly then "ClaimWeekly" else "ClaimQuest"):FireServer(index)
			end,
		})
	else
		local pct = math.floor(q.progress / def.Goal * 100)
		UIKit.label(card, `{pct}%`, { style = "display", size = UDim2.new(0.22, -24, 0, 40), pos = pos, anchor = Vector2.new(1, 0.5), color = T.TextDim, max = 32, z = 2 })
	end
	return card
end

local function renderQuests()
	if not quests.list then
		return
	end
	clear(quests.list)
	UIKit.list(quests.list, { gap = 10 })
	UIKit.padding(quests.list, 0, { top = 4, left = 4, right = 4, bottom = 8 })
	local weekly = quests.tab == "Weekly"
	local dList, wList = questLists()
	local list = if weekly then wList else dList
	local defs = if weekly then Config.WeeklyQuests else Config.Quests
	local done = 0
	for i, q in list do
		local def = defs[q.id]
		if def then
			if q.claimed then
				done += 1
			end
			questCard(quests.list, q, def, i, weekly)
		end
	end
	if #list == 0 then
		UIKit.label(quests.list, "New quests are on the way...", { style = "heading", size = UDim2.new(1, -12, 0, 60), color = T.TextMuted })
	end
	local d = State.data
	if weekly then
		local bonusDone = d and d.weekly and d.weekly.bonus
		quests.bonus.Text = if bonusDone then "All weekly quests done. New ones on Monday!" else `Finish all {#list} for +{Config.WeeklyAllBonus} bonus gems   ({done}/{#list})`
		quests.bonusIcon.Visible = not bonusDone
	else
		local bonusDone = d and d.quests and d.quests.bonus
		quests.bonus.Text = if bonusDone then "All of today's quests are done. See you tomorrow!" else `Finish all {#list} for +{Util.formatNumber(Config.QuestAllBonus)} bonus coins   ({done}/{#list})`
		quests.bonusIcon.Visible = not bonusDone
	end
	quests.tabs.setBadge("Daily", claimableIn(dList, Config.Quests))
	quests.tabs.setBadge("Weekly", claimableIn(wList, Config.WeeklyQuests))
end

local function buildQuests()
	local content, panel
	questPanel, content, panel = UIKit.panel("QuestPanel", "QUESTS", UDim2.fromOffset(800, 590), { icon = "scroll", accent = "Cyan", currency = { "coins", "gems" } })
	quests.tabs = UIKit.tabs(content, {
		{ id = "Daily", text = "DAILY", icon = "scroll" },
		{ id = "Weekly", text = "WEEKLY  •  GEMS", icon = "gem" },
	}, {
		accent = "Cyan",
		onChange = function(id)
			quests.tab = id
			quests.list.CanvasPosition = Vector2.zero
			renderQuests()
		end,
	})
	panel.setTabs(quests.tabs)
	quests.tabs.select("Daily", true)
	local timerRow = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), Position = UDim2.fromOffset(0, 55), Parent = content })
	UIKit.list(timerRow, { horizontal = true, gap = 6, alignX = "Right", alignY = "Center" })
	UIKit.icon(timerRow, "clock", 18, nil, { color = T.TextMuted, order = 1 })
	quests.timer = create("TextLabel", {
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		Font = T.Font.Body,
		TextSize = 17,
		TextColor3 = T.TextMuted,
		Text = "",
		LayoutOrder = 2,
		Parent = timerRow,
	})
	quests.list = create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 82),
		Size = UDim2.new(1, 0, 1, -124),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent.Cyan,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	local footer = UIKit.card(content, { size = UDim2.new(1, 0, 0, 36), pos = UDim2.new(0, 0, 1, -36), color = T.Base, accent = T.Line, radius = T.Radius.M })
	quests.bonusIcon = UIKit.icon(footer, "gift", 24, UDim2.new(0, 10, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
	quests.bonus = UIKit.label(footer, "", { style = "heading", size = UDim2.new(1, -60, 0.64, 0), pos = UDim2.new(0, 44, 0.5, 0), anchor = Vector2.new(0, 0.5), alignX = "Left", color = T.Accent.Yellow, max = 18, z = 2 })
end

-- right side of the HUD: today's quests at a glance (tap to open the board)
local function buildTracker(parent)
	local frame = create("TextButton", {
		Name = "QuestTracker",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = T.Ink,
		BackgroundTransparency = 0.18,
		AnchorPoint = Vector2.new(1, 0),
		Size = UDim2.fromOffset(290, 168),
		SelectionImageObject = UIKit.SelectionRing,
		Parent = parent,
	})
	UIKit.corner(frame, T.Radius.L)
	UIKit.stroke(frame, T.Stroke.Base, T.Accent.Cyan, true)
	UIKit.padding(frame, 0, { x = 12, top = 10, bottom = 10 })
	UIKit.icon(frame, "scroll", 24, UDim2.fromOffset(0, 0), { z = 2 })
	UIKit.label(frame, "TODAY'S QUESTS", { style = "display", size = UDim2.new(1, -70, 0, 22), pos = UDim2.fromOffset(32, 1), alignX = "Left", max = 18, color = T.Accent.Cyan, z = 2, stroke = 2 })
	tracker.count = UIKit.label(frame, "0/3", { style = "display", size = UDim2.fromOffset(44, 22), pos = UDim2.new(1, 0, 0, 1), anchor = Vector2.new(1, 0), alignX = "Right", max = 18, z = 2, stroke = 2 })
	local rows = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 32), Size = UDim2.new(1, 0, 1, -32), Parent = frame })
	UIKit.list(rows, { gap = 6 })
	tracker.rows = {}
	for i = 1, Config.QuestsPerDay do
		local row = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 36), LayoutOrder = i, Parent = rows })
		local icon = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(24, 24), Position = UDim2.fromOffset(0, 2), Parent = row })
		local text = UIKit.label(row, "", { style = "small", font = T.Font.Heading, size = UDim2.new(1, -32, 0, 18), pos = UDim2.fromOffset(32, 0), alignX = "Left", color = T.Text, max = 15, z = 2 })
		local bar = UIKit.bar(row, { pos = UDim2.fromOffset(32, 21), size = UDim2.new(1, -32, 0, 12), color = T.Info, radius = 6, strokeSize = 1.5, maxText = 1 })
		bar.label.Visible = false
		tracker.rows[i] = { frame = row, icon = icon, text = text, bar = bar, kind = nil }
	end
	frame.Activated:Connect(function()
		UIKit.click()
		quests.tab = "Daily"
		quests.tabs.select("Daily", true)
		renderQuests()
		UIKit.open(questPanel)
	end)
	tracker.frame = frame
end

local function updateTracker()
	if not tracker.frame then
		return
	end
	local list = questLists()
	local done = 0
	for i, row in tracker.rows do
		local q = list[i]
		local def = q and Config.Quests[q.id]
		row.frame.Visible = def ~= nil
		if def then
			local complete = q.progress >= def.Goal
			if q.claimed then
				done += 1
			end
			local kind = if q.claimed then "check" else questIcon(def.Kind)
			if row.kind ~= kind then
				row.kind = kind
				clear(row.icon)
				UIKit.icon(row.icon, kind, UDim2.fromScale(1, 1), nil, { z = 2, color = if q.claimed then T.Success else nil })
			end
			row.text.Text = if q.claimed then def.Text elseif complete then "READY TO CLAIM!" else def.Text
			row.text.TextColor3 = if q.claimed then T.TextDim elseif complete then T.Success else T.Text
			row.bar.set(math.clamp(q.progress / def.Goal, 0, 1))
			row.bar.setColor(if complete then T.Success else T.Info)
		end
	end
	tracker.count.Text = `{done}/{#list}`
end

----------------------------------------------------------------------
-- codes panel
----------------------------------------------------------------------
local function buildCodes()
	local content
	codesPanel, content = UIKit.panel("CodesPanel", "CODES", UDim2.fromOffset(580, 350), {
		icon = "ticket",
		accent = "Purple",
		subtitle = "Find codes on our socials + in updates",
		onOpen = function()
			codes.result.Text = ""
		end,
	})
	local well = UIKit.card(content, { size = UDim2.new(1, 0, 0, 66), pos = UDim2.fromOffset(0, 6), color = T.Base, radius = T.Radius.L })
	codes.wellStroke = well:FindFirstChildOfClass("UIStroke")
	UIKit.icon(well, "ticket", 34, UDim2.new(0, 16, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
	codes.box = create("TextBox", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(62, 8),
		Size = UDim2.new(1, -78, 1, -16),
		Font = T.Font.Display,
		PlaceholderText = "ENTER CODE",
		PlaceholderColor3 = T.TextDim,
		Text = "",
		TextColor3 = T.Text,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		ClearTextOnFocus = false,
		ZIndex = 3,
		Parent = well,
	})
	create("UITextSizeConstraint", { MaxTextSize = 32, Parent = codes.box })
	codes.box.Focused:Connect(function()
		codes.wellStroke.Color = T.Accent.Purple
	end)
	codes.box.FocusLost:Connect(function(enter)
		codes.wellStroke.Color = T.Ink
		if enter then
			codes.redeem()
		end
	end)
	codes.result = UIKit.label(content, "", { style = "heading", size = UDim2.new(1, 0, 0, 26), pos = UDim2.fromOffset(0, 86), color = T.Success, max = 20 })
	function codes.redeem()
		local text = codes.box.Text
		if #Util.trim(text) == 0 then
			UIKit.deny(well)
			codes.result.Text = "Type a code first!"
			codes.result.TextColor3 = T.Danger
			return
		end
		codes.button:SetBusy(true)
		Net.get("RedeemCode"):FireServer(text)
		task.delay(4, function()
			codes.button:SetBusy(false)
		end)
	end
	codes.button = UIKit.Button(content, "REDEEM", {
		color = "Purple",
		size = UDim2.fromOffset(280, 64),
		pos = UDim2.new(0.5, 0, 1, -66),
		anchor = Vector2.new(0.5, 0),
		icon = "ticket",
		shine = true,
		onClick = function()
			codes.redeem()
		end,
	})
end

----------------------------------------------------------------------
-- HUD
----------------------------------------------------------------------
local function openQuests()
	renderQuests()
	UIKit.open(questPanel)
end

local function openDaily()
	updateDaily()
	UIKit.open(dailyPanel)
end

local NAV = {
	{ key = "Shop", text = "SHOP", color = "Yellow", icon = "bag", tip = "Weapons, the Forge, upgrades + boosts", open = function()
		ShopUI.open()
	end },
	{ key = "Powers", text = "POWERS", color = "Cyan", icon = "bolt", tip = "Unlock + upgrade abilities, set your Q / E / R", open = function()
		AbilitiesUI.open()
	end },
	{ key = "Outfits", text = "OUTFITS", color = "Pink", icon = "shirt", tip = "Dress up the Baddie", open = function()
		OutfitUI.open()
	end },
	{ key = "Crates", text = "CRATES", color = "Purple", icon = "crate", tip = "Glam Gacha: skins, trails + kill effects", open = function()
		CratesUI.open()
	end },
	{ key = "Rebirth", text = "REBIRTH", color = "Orange", icon = "rebirth", tip = "Reset for permanent bonuses + perks", open = function()
		RebirthUI.open()
	end },
	{ key = "Awards", text = "AWARDS", color = "Gold", icon = "trophy", tip = "Achievements + titles", open = function()
		AchievementsUI.open()
	end },
	{ key = "Quests", text = "QUESTS", color = "Green", icon = "scroll", tip = "Daily + weekly quests", open = openQuests },
	{ key = "Daily", text = "DAILY", color = "Red", icon = "gift", tip = "Your daily reward", open = openDaily },
	{ key = "Codes", text = "CODES", color = "Purple", icon = "ticket", tip = "Redeem codes", open = function()
		UIKit.open(codesPanel)
	end },
}

local function navTile(parent, info, order)
	local b = UIKit.Button(parent, "", { color = info.color, size = UDim2.fromOffset(100, 88), order = order, radius = T.Radius.L, onClick = info.open, tooltip = info.tip, name = info.key })
	-- the icon sits in a dark well so it reads on any tile colour (a yellow trophy on a yellow tile)
	local well = create("Frame", { Name = "IconWell", BackgroundColor3 = T.Ink, BackgroundTransparency = 0.45, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 5), Size = UDim2.fromOffset(52, 52), ZIndex = 4, Parent = b.Face })
	UIKit.corner(well, "full")
	UIKit.icon(well, info.icon, UDim2.fromScale(0.82, 0.82), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 5 })
	UIKit.label(b.Face, info.text, { style = "display", size = UDim2.new(1, -10, 0, 20), pos = UDim2.new(0.5, 0, 1, -8), anchor = Vector2.new(0.5, 1), max = 17, z = 6, strokeColor = T.inkFor(T.color(info.color)) })
	badges[info.key] = UIKit.badge(b.Instance, { pos = UDim2.new(1, -6, 0, 6) })
	tiles[info.key] = b
	return b
end

local function buildProfile(parent)
	local card = create("Frame", {
		Name = "Profile",
		BackgroundColor3 = T.Ink,
		BackgroundTransparency = 0.12,
		Position = UDim2.fromOffset(T.Margin, 12),
		Size = UDim2.fromOffset(330, 84),
		Parent = parent,
	})
	UIKit.corner(card, T.Radius.XL)
	UIKit.stroke(card, T.Stroke.Base, T.Accent.Pink, true)
	avatar(card, player.UserId, 64, UDim2.fromOffset(10, 10), { z = 2 })
	local lv = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(64, 70), Size = UDim2.fromOffset(42, 26), BackgroundColor3 = T.Accent.Cyan, ZIndex = 4, Parent = card })
	UIKit.corner(lv, T.Radius.S)
	UIKit.stroke(lv, 2.5, T.Ink, true)
	profile.level = UIKit.label(lv, "1", { style = "display", size = UDim2.new(1, -6, 1, -4), pos = UDim2.fromScale(0.5, 0.5), anchor = Vector2.new(0.5, 0.5), max = 18, z = 5, stroke = 2 })
	profile.levelChip = lv
	UIKit.tooltip(lv, "Your level")
	local reb = create("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(18, 70), Size = UDim2.fromOffset(36, 24), BackgroundColor3 = T.Accent.Orange, ZIndex = 4, Visible = false, Parent = card })
	UIKit.corner(reb, T.Radius.S)
	UIKit.stroke(reb, 2.5, T.Ink, true)
	profile.rebirth = UIKit.label(reb, "R1", { style = "display", size = UDim2.new(1, -6, 1, -4), pos = UDim2.fromScale(0.5, 0.5), anchor = Vector2.new(0.5, 0.5), max = 16, z = 5, stroke = 2 })
	profile.rebirthChip = reb
	UIKit.tooltip(reb, "Rebirths")
	UIKit.label(card, player.DisplayName, { style = "heading", size = UDim2.new(1, -100, 0, 24), pos = UDim2.fromOffset(88, 8), alignX = "Left", max = 21, z = 2 })
	profile.rank = UIKit.label(card, "ROOKIE", { style = "display", size = UDim2.new(1, -100, 0, 18), pos = UDim2.fromOffset(88, 33), alignX = "Left", max = 16, z = 2, stroke = 2 })
	profile.xp = UIKit.bar(card, { pos = UDim2.fromOffset(88, 55), size = UDim2.new(1, -100, 0, 20), color = T.XP, radius = 10, strokeSize = 2, maxText = 16, z = 2 })
	return card
end

local function currencyPill(parent, kind, pos, width, onPlus)
	local chip = UIKit.currency(parent, kind, { size = UDim2.fromOffset(width, 44), pos = pos, max = 26, z = 2, padRight = 38, alignX = "Left" })
	chip.Name = if kind == "gems" then "Gems" else "Coins"
	local plus = UIKit.iconButton(chip, "plus", "Green", 34, UDim2.new(1, -5, 0.5, -1), function()
		onPlus()
	end, { anchor = Vector2.new(1, 0.5), z = 4, tooltip = if kind == "gems" then "Get gems" else "Get coins" })
	plus.Instance.Name = "Plus"
	return chip
end

local function buildHud()
	local _, root = UIKit.screen()
	hud = create("Frame", { Name = "LobbyHUD", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = T.Layer.Hud, Parent = root })
	local profileCard = buildProfile(hud)
	local coins = currencyPill(hud, "coins", UDim2.fromOffset(T.Margin, 106), 178, function()
		ShopUI.open("Boosts")
	end)
	local gems = currencyPill(hud, "gems", UDim2.fromOffset(T.Margin + 188, 106), 142, function()
		CratesUI.open()
	end)
	profile.coins, profile.gems = coins, gems

	-- station rail (left)
	local rail = create("Frame", { Name = "Stations", BackgroundTransparency = 1, Position = UDim2.fromOffset(T.Margin, 164), Size = UDim2.fromOffset(320, 284), Parent = hud })
	UIKit.grid(rail, UDim2.fromOffset(100, 88), 10)
	for i, info in NAV do
		navTile(rail, info, i)
	end

	-- today's quests (right)
	buildTracker(hud)

	-- PLAY (bottom centre) + squad status
	playButton = UIKit.Button(hud, "PLAY", {
		color = "Green",
		size = UDim2.fromOffset(340, 92),
		pos = UDim2.new(0.5, 0, 1, -20),
		anchor = Vector2.new(0.5, 1),
		icon = "play",
		shine = true,
		max = 54,
		radius = T.Radius.XL,
		name = "PlayButton",
		onClick = function()
			renderSquads(true)
			UIKit.open(squadPanel)
		end,
	})
	local pulse = create("UIStroke", { Thickness = 0, Color = T.Text, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = playButton.Face })
	task.spawn(function()
		while playButton.Instance.Parent do
			if hud.Visible and not UIKit.anyOpen() then
				pulse.Thickness = 0
				pulse.Transparency = 0
				UIKit.tween(pulse, 0.7, { Thickness = 7, Transparency = 1 })
			end
			task.wait(1.4)
		end
	end)
	playHint = UIKit.label(hud, "or walk into a MAP PORTAL", { style = "hud", size = UDim2.fromOffset(440, 24), pos = UDim2.new(0.5, 0, 1, -122), anchor = Vector2.new(0.5, 1), max = 19, name = "Hint" })
	squadChip = UIKit.chip(hud, "users", "", { size = UDim2.fromOffset(340, 32), pos = UDim2.new(0.5, 0, 1, -122), anchor = Vector2.new(0.5, 1), color = T.Accent.Cyan, max = 17, bg = T.Ink, strokeColor = T.Accent.Cyan, alignX = "Center" })
	squadChip.Visible = false

	-- settings + invite (bottom right on PC, top right on touch so the jump button stays clear)
	cornerButtons = create("Frame", { Name = "Corner", BackgroundTransparency = 1, Size = UDim2.fromOffset(136, 60), Parent = hud })
	UIKit.list(cornerButtons, { horizontal = true, gap = 12, alignX = "Right" })
	UIKit.iconButton(cornerButtons, "users", "Pink", 60, nil, invite, { order = 1, tooltip = "Invite friends" })
	UIKit.iconButton(cornerButtons, "gear", "Purple", 60, nil, function()
		SettingsUI.open()
	end, { order = 2, tooltip = "Settings", iconColor = T.Text })

	UIKit.onLayout(function()
		local canvas = UIKit.canvas()
		local touch = UIKit.inputMode() == "Touch"
		local compact = UIKit.isCompact()
		if touch then
			cornerButtons.AnchorPoint = Vector2.new(1, 0)
			cornerButtons.Position = UDim2.new(1, -T.Margin, 0, 12)
		else
			cornerButtons.AnchorPoint = Vector2.new(1, 1)
			cornerButtons.Position = UDim2.new(1, -T.Margin, 1, -T.Margin)
		end
		tracker.frame.AnchorPoint = Vector2.new(1, 0)
		tracker.frame.Position = UDim2.new(1, -T.Margin, 0, if touch then 84 else 12)
		-- the tracker needs the right column to itself
		tracker.frame.Visible = not compact and canvas.X >= 1180
		local _ = profileCard
	end)
end

local function updateSquadStatus()
	if not playButton then
		return
	end
	local sq = State.mySquad()
	if sq then
		local mapDef = Config.Maps[sq.map or ""]
		local diffDef = Config.Difficulties[sq.difficulty or ""]
		playButton:SetText(`SQUAD {#sq.members}/{sq.max}`):SetColor("Cyan")
		squadChip.Visible = true
		playHint.Visible = false
		squadChip.Label.Text = `{if mapDef then mapDef.Name else "?"}  •  {if diffDef then diffDef.Name else "?"}` .. (if sq.leaderId == player.UserId then "  •  YOU LEAD" else "")
	else
		playButton:SetText("PLAY"):SetColor("Green")
		squadChip.Visible = false
		playHint.Visible = true
	end
end

-- the little red badges on the station rail
local function updateBadges(data)
	local dList, wList = questLists()
	local claimable = claimableIn(dList, Config.Quests) + claimableIn(wList, Config.WeeklyQuests)
	UIKit.setBadge(badges.Quests, if claimable > 0 then claimable else nil)
	-- achievements ready to claim
	local ready = 0
	for _, track in Config.Achievements do
		local reached = Util.tiersReached(track, Util.statValue(data, track.Stat))
		if reached > ((data.achievements and data.achievements[track.Id]) or 0) then
			ready += 1
		end
	end
	UIKit.setBadge(badges.Awards, if ready > 0 then ready else nil)
	-- rebirth ready / perk tokens to spend
	local canRebirth = (data.level or 1) >= (data.rebirthNeed or math.huge)
	UIKit.setBadge(badges.Rebirth, canRebirth or (data.tokens or 0) > 0)
	-- an ability you can unlock right now
	local newPower = false
	for id, def in Config.Abilities do
		if (data.abilities[id] or 0) == 0 and (data.level >= def.Level or (data.rebirths or 0) > 0) and data.coins >= def.Price then
			newPower = true
		end
	end
	UIKit.setBadge(badges.Powers, newPower)
	-- enough gems for a Glam crate
	UIKit.setBadge(badges.Crates, (data.gems or 0) >= (Config.Crates.Glam.Gems or math.huge))
end

local function updateProfile(data)
	if not profile.level then
		return
	end
	local visible = hud.Visible
	UIKit.setBalance(data.coins, data.gems or 0)
	profile.level.Text = tostring(data.level or 1)
	if lastLevel and data.level ~= lastLevel and visible then
		UIKit.punch(profile.levelChip, 1.5, 0.4)
	end
	lastLevel = data.level
	local rank = Util.rankFor(data.level or 1, Config.Ranks)
	profile.rank.Text = rank.Name
	profile.rank.TextColor3 = rank.Color
	profile.rebirthChip.Visible = (data.rebirths or 0) > 0
	profile.rebirth.Text = "R" .. tostring(data.rebirths or 0)
	profile.xp.set(math.clamp((data.xp or 0) / math.max(1, data.xpNeed or 1), 0, 1), not visible)
	profile.xp.label.Text = `{Util.formatNumber(data.xp or 0)} / {Util.formatNumber(data.xpNeed or 1)} XP`
	updateBadges(data)
	updateTracker()
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function LobbyUI.init()
	buildHud()
	local _
	squadPanel, squadContent, _ = UIKit.panel("SquadPanel", "SQUAD UP", UDim2.fromOffset(920, 600), {
		icon = "users",
		accent = "Green",
		subtitle = "",
		onOpen = function()
			renderSquads(true)
		end,
	})
	buildDaily()
	buildQuests()
	buildCodes()
	renderSquads(true)

	State.SquadsChanged:Connect(function()
		if State.mySquad() then
			pendingMap = nil
		end
		updateSquadStatus()
		if UIKit.isOpen(squadPanel) then
			renderSquads()
		else
			squadSig = nil
		end
	end)
	local lastCoins = nil
	State.DataChanged:Connect(function(data)
		local gained = lastCoins ~= nil and data.coins > lastCoins
		lastCoins = data.coins
		updateProfile(data)
		updateDaily()
		if gained and hud.Visible then
			UIKit.punch(profile.coins, 1.12, 0.3)
			Sound.play("CoinAlt", 0.3, 1.1, 0.2)
		end
		if UIKit.isOpen(squadPanel) then
			renderSquads()
		end
		if UIKit.isOpen(questPanel) then
			local sig = quests.tab
			for _, q in (data.quests and data.quests.list) or {} do
				sig ..= `{q.id}:{q.progress}:{q.claimed};`
			end
			for _, q in (data.weekly and data.weekly.list) or {} do
				sig ..= `{q.id}:{q.progress}:{q.claimed};`
			end
			if questPanel:GetAttribute("Sig") ~= sig then
				questPanel:SetAttribute("Sig", sig)
				renderQuests()
			end
		end
	end)
	State.InMatchChanged:Connect(function(inMatch)
		hud.Visible = not inMatch
		if inMatch then
			UIKit.closeAll()
		elseif State.data then
			updateProfile(State.data)
		end
	end)
	hud.Visible = not State.inMatch
	if State.data then
		updateProfile(State.data)
	end
	updateSquadStatus()

	Net.get("Toast").OnClientEvent:Connect(function(msg, color)
		UIKit.toast(msg, color)
	end)
	Net.get("FX").OnClientEvent:Connect(function(kind, ok, msg)
		if kind == "CodeResult" then
			codes.button:SetBusy(false)
			codes.result.Text = msg
			codes.result.TextColor3 = if ok then T.Success else T.Danger
			UIKit.punch(codes.result, 1.25, 0.3)
			if ok then
				codes.box.Text = ""
				Sound.play("Reward", 0.6)
				FX.confetti()
			else
				UIKit.deny(codes.box.Parent)
			end
		elseif kind == "Confetti" then
			Animator.openChest()
		end
	end)

	ProximityPromptService.PromptTriggered:Connect(function(prompt)
		if State.inMatch then
			return
		end
		local panel = prompt:GetAttribute("Panel")
		if panel == "Squad" then
			local mapId = prompt:GetAttribute("Map")
			if mapId then
				playMap(mapId)
			else
				renderSquads(true)
				UIKit.open(squadPanel)
			end
		elseif panel == "Shop" or panel == "Forge" then
			ShopUI.open("Weapons")
		elseif panel == "Daily" then
			openDaily()
		elseif panel == "Outfits" then
			OutfitUI.open()
		elseif panel == "Quests" then
			openQuests()
		elseif panel == "Abilities" then
			AbilitiesUI.open()
		elseif panel == "Crates" then
			CratesUI.open()
		elseif panel == "Rebirth" then
			RebirthUI.open()
		elseif panel == "Achievements" then
			AchievementsUI.open()
		end
	end)
end

function LobbyUI.start()
	while true do
		task.wait(1)
		if UIKit.isOpen(dailyPanel) or not badges.Daily.Visible then
			updateDaily()
		end
		if UIKit.isOpen(questPanel) then
			local now = workspace:GetServerTimeNow()
			if quests.tab == "Weekly" then
				local nextWeek = (Util.weekNumber(now) + 1) * 7 * 86400 - 3 * 86400
				local left = nextWeek - now
				quests.timer.Text = `New weekly quests in {math.floor(left / 86400)}d {Util.formatTime(left % 86400)}`
			else
				local nextDay = (Util.questDay(now) + 1) * 86400
				quests.timer.Text = "New quests in " .. Util.formatTime(nextDay - now)
			end
		end
	end
end

return LobbyUI
