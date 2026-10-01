-- Lobby HUD (player card + level bar, coins + gems, a grid of station buttons with badges,
-- the big PLAY button) and the Squad (map + difficulty picker), Daily Reward, Quests
-- (daily + weekly) and Codes panels. World prompts at every station open the matching panel.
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
local State = require(Lib.State)
local Sound = require(Lib.Sound)
local ShopUI = require(script.Parent.ShopUI)
local OutfitUI = require(script.Parent.OutfitUI)
local AbilitiesUI = require(script.Parent.AbilitiesUI)
local CratesUI = require(script.Parent.CratesUI)
local RebirthUI = require(script.Parent.RebirthUI)
local AchievementsUI = require(script.Parent.AchievementsUI)
local Animator = require(script.Parent.Animator)
local FX = require(script.Parent.FXController)

local LobbyUI = {}

local player = Players.LocalPlayer
local C = UIKit.C
local create = UIKit.create

local hud, coinsLabel, coinsPill, gemsLabel, gemsPill, levelBadge, rankLabel, xpBar, playBtn, rebirthChip
local badges: { [string]: any } = {}
local squadPanel, squadContent
local dailyPanel, questPanel, codesPanel
local daily: { [string]: any } = {}
local quests: { [string]: any } = { tab = "Daily" }
local codes: { [string]: any } = {}
local thumbCache = {}
local dailyAutoShown = false
local lastCoins = nil
local lastGems = nil
local lastLevel = nil
local musicIcon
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

local function clear(frame)
	for _, c in frame:GetChildren() do
		c:Destroy()
	end
end

local function card(parent, props)
	local f = create("Frame", {
		BackgroundColor3 = props.color or C.PanelLight,
		Size = props.size,
		Position = props.pos or UDim2.new(),
		LayoutOrder = props.order or 0,
		Parent = parent,
	})
	UIKit.corner(f, props.radius or 16)
	UIKit.stroke(f, 3, props.stroke or C.Ink, true)
	return f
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

local function mapPicker(parent, sq, isLeader, y)
	UIKit.title(parent, "MAP", { size = UDim2.fromOffset(120, 26), pos = UDim2.fromOffset(0, y), alignX = Enum.TextXAlignment.Left, color = C.Cyan, maxSize = 24 })
	if not isLeader then
		UIKit.text(parent, "The squad leader picks", { size = UDim2.fromOffset(300, 22), pos = UDim2.fromOffset(110, y + 2), alignX = Enum.TextXAlignment.Left, color = C.Gray, maxSize = 18 })
	end
	local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y + 32), Size = UDim2.new(1, 0, 0, 126), Parent = parent })
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = row })
	local level = unlockLevel()
	for i, mapId in Util.sortedKeys(Config.Maps) do
		local def = Config.Maps[mapId]
		local selected = sq.map == mapId
		local unlocked = level >= def.Level
		local f = create("TextButton", {
			Text = "",
			AutoButtonColor = false,
			Size = UDim2.fromOffset(156, 126),
			BackgroundColor3 = if unlocked then def.Color:Lerp(C.Panel, 0.55) else C.Ink,
			LayoutOrder = i,
			Parent = row,
		})
		UIKit.corner(f, 14)
		UIKit.stroke(f, if selected then 5 else 2.5, if selected then C.Yellow else C.Ink, true)
		create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(170, 160, 200)), Parent = f })
		UIKit.title(f, def.Name, { size = UDim2.new(1, -12, 0, 30), pos = UDim2.fromOffset(6, 8), color = if unlocked then C.White else C.Gray, maxSize = 22 })
		if unlocked then
			UIKit.text(f, `x{def.Reward} coins`, { size = UDim2.new(1, -12, 0, 20), pos = UDim2.fromOffset(6, 42), color = C.Yellow, maxSize = 17 })
			local stars = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 66), Size = UDim2.fromOffset(96, 28), Parent = f })
			create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 4), Parent = stars })
			local won = mapStars(mapId)
			for k = 1, 3 do
				UIKit.icon(stars, "star", 26, nil, { order = k, color = if k <= won then C.Yellow else Color3.fromRGB(70, 60, 95) })
			end
			if selected then
				UIKit.title(f, "SELECTED", { size = UDim2.new(1, -12, 0, 20), pos = UDim2.new(0, 6, 1, -26), color = C.Green, maxSize = 18 })
			end
		else
			UIKit.icon(f, "lock", 36, UDim2.new(0.5, 0, 0, 44), { anchor = Vector2.new(0.5, 0) })
			UIKit.title(f, `LEVEL {def.Level}`, { size = UDim2.new(1, -12, 0, 22), pos = UDim2.new(0, 6, 1, -30), color = C.Yellow, maxSize = 18 })
		end
		f.Activated:Connect(function()
			if not isLeader then
				UIKit.toast("Only the squad leader can pick the map.", "Yellow")
				return
			end
			if not unlocked then
				UIKit.shake(f, 6, 0.25)
				Sound.play("BonkAlt", 0.3, 1.5)
				UIKit.toast(`{def.Name} unlocks at level {def.Level}!`, "Red", "lock")
				return
			end
			UIKit.click()
			Net.get("SquadSettings"):FireServer(mapId, nil)
		end)
	end
end

local function difficultyPicker(parent, sq, isLeader, y)
	UIKit.title(parent, "DIFFICULTY", { size = UDim2.fromOffset(200, 26), pos = UDim2.fromOffset(0, y), alignX = Enum.TextXAlignment.Left, color = C.Orange, maxSize = 24 })
	local row = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y + 32), Size = UDim2.new(1, 0, 0, 74), Parent = parent })
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = row })
	local level = unlockLevel()
	for i, diffId in Util.sortedKeys(Config.Difficulties) do
		local def = Config.Difficulties[diffId]
		local selected = sq.difficulty == diffId
		local unlocked = level >= def.Level
		local btn = UIKit.button(row, "", if unlocked then def.Color else "Gray", UDim2.fromOffset(196, 74), nil, function()
			if not isLeader then
				UIKit.toast("Only the squad leader can pick the difficulty.", "Yellow")
				return
			end
			if not unlocked then
				UIKit.toast(`{def.Name} unlocks at level {def.Level}!`, "Red", "lock")
				return
			end
			Net.get("SquadSettings"):FireServer(nil, diffId)
		end, { order = i, radius = 16 })
		UIKit.title(btn, def.Name, { size = UDim2.new(1, -10, 0, 30), pos = UDim2.fromOffset(5, 6), z = 3, maxSize = 26 })
		local sub = if not unlocked
			then `LEVEL {def.Level}`
			elseif def.Waves then `{def.Waves} waves  •  x{def.Reward}`
			else `no limit  •  x{def.Reward}`
		UIKit.text(btn, sub, { size = UDim2.new(1, -10, 0, 20), pos = UDim2.fromOffset(5, 40), z = 3, maxSize = 16 })
		if selected then
			local st = btn:FindFirstChildOfClass("UIStroke")
			if st then
				st.Color = C.Yellow
				st.Thickness = 5
			end
		end
	end
end

local function renderSquads()
	if not squadContent then
		return
	end
	clear(squadContent)
	local sq = State.mySquad()
	if not sq then
		UIKit.button(squadContent, "CREATE SQUAD", "Green", UDim2.new(0.5, -8, 0, 70), UDim2.new(0, 0, 0, 0), function()
			Net.get("SquadCreate"):FireServer(pendingMap)
		end, { icon = "users", shine = true })
		UIKit.button(squadContent, "QUICK PLAY", "Yellow", UDim2.new(0.5, -8, 0, 70), UDim2.new(0.5, 8, 0, 0), function()
			Net.get("SquadQuickPlay"):FireServer()
		end, { icon = "bolt" })
		UIKit.title(squadContent, "OPEN SQUADS", {
			size = UDim2.new(1, 0, 0, 28),
			pos = UDim2.fromOffset(4, 84),
			color = C.Cyan,
			alignX = Enum.TextXAlignment.Left,
			maxSize = 26,
		})
		local list = create("ScrollingFrame", {
			Position = UDim2.fromOffset(0, 118),
			Size = UDim2.new(1, 0, 1, -118),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			ScrollBarImageColor3 = C.Pink,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			Parent = squadContent,
		})
		create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
		create("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), Parent = list })
		local any = false
		for i, s in State.squads do
			if not s.starting then
				any = true
				local row = card(list, { size = UDim2.new(1, -14, 0, 68), order = i })
				local img = create("ImageLabel", {
					Position = UDim2.fromOffset(8, 10),
					Size = UDim2.fromOffset(48, 48),
					BackgroundColor3 = C.Ink,
					Parent = row,
				})
				UIKit.corner(img, 24)
				thumbnail(s.leaderId, img)
				UIKit.text(row, `{s.leaderName}'s squad`, {
					size = UDim2.new(0.4, -60, 0, 28),
					pos = UDim2.fromOffset(66, 6),
					alignX = Enum.TextXAlignment.Left,
					maxSize = 24,
				})
				local mapDef = Config.Maps[s.map or ""]
				local diffDef = Config.Difficulties[s.difficulty or ""]
				if mapDef and diffDef then
					UIKit.title(row, `{mapDef.Name}  •  {diffDef.Name}`, {
						size = UDim2.new(0.5, -60, 0, 22),
						pos = UDim2.fromOffset(66, 36),
						alignX = Enum.TextXAlignment.Left,
						color = diffDef.Color,
						maxSize = 18,
					})
				end
				UIKit.icon(row, "users", 30, UDim2.new(0.56, 0, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 2 })
				UIKit.title(row, `{#s.members}/{s.max}`, { size = UDim2.new(0.12, 0, 0.6, 0), pos = UDim2.new(0.56, 36, 0.2, 0), color = C.Cyan, maxSize = 24, alignX = Enum.TextXAlignment.Left })
				local full = #s.members >= s.max
				local squadId = s.id
				UIKit.button(row, if full then "FULL" else "JOIN", if full then "Gray" else "Green", UDim2.fromOffset(130, 52), UDim2.new(1, -140, 0, 8), function()
					if not full then
						Net.get("SquadJoin"):FireServer(squadId)
					end
				end)
			end
		end
		if not any then
			UIKit.text(list, "No open squads yet. Create one and invite your besties!", {
				size = UDim2.new(1, -10, 0, 44),
				color = C.Gray,
				maxSize = 22,
			})
		end
		return
	end

	local isLeader = sq.leaderId == player.UserId
	-- members strip
	local slots = create("Frame", {
		Size = UDim2.new(1, 0, 0, 92),
		BackgroundTransparency = 1,
		Parent = squadContent,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Left,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = slots,
	})
	for i = 1, sq.max do
		local m = sq.members[i]
		local slot = card(slots, { size = UDim2.fromOffset(196, 88), order = i, color = if m then C.PanelLight else C.Ink, stroke = if m then C.Cyan else C.Gray })
		if m then
			local img = create("ImageLabel", {
				Position = UDim2.fromOffset(10, 12),
				Size = UDim2.fromOffset(64, 64),
				BackgroundColor3 = C.Ink,
				Parent = slot,
			})
			UIKit.corner(img, 32)
			UIKit.stroke(img, 2.5, C.White, true)
			thumbnail(m.userId, img)
			UIKit.text(slot, m.name, { size = UDim2.new(1, -92, 0, 26), pos = UDim2.fromOffset(84, 16), maxSize = 20, alignX = Enum.TextXAlignment.Left })
			if m.userId == sq.leaderId then
				UIKit.icon(slot, "crown", 30, UDim2.fromOffset(52, -6), { z = 5, rotation = 12 })
				UIKit.title(slot, "LEADER", { size = UDim2.new(1, -92, 0, 20), pos = UDim2.fromOffset(84, 46), color = C.Yellow, maxSize = 16, alignX = Enum.TextXAlignment.Left })
			end
		else
			UIKit.title(slot, "+", { size = UDim2.fromOffset(60, 60), pos = UDim2.fromOffset(12, 14), color = C.Gray, maxSize = 54 })
			UIKit.text(slot, "Waiting...", { size = UDim2.new(1, -80, 0, 26), pos = UDim2.fromOffset(72, 32), color = C.Gray, maxSize = 18, alignX = Enum.TextXAlignment.Left })
		end
	end
	mapPicker(squadContent, sq, isLeader, 102)
	difficultyPicker(squadContent, sq, isLeader, 266)

	local row = create("Frame", {
		Position = UDim2.new(0, 0, 1, -66),
		Size = UDim2.new(1, 0, 0, 64),
		BackgroundTransparency = 1,
		Parent = squadContent,
	})
	if isLeader then
		UIKit.button(row, `START  {#sq.members}/{sq.max}`, "Green", UDim2.new(0.44, -8, 1, 0), UDim2.new(0, 0, 0, 0), function()
			Net.get("SquadStart"):FireServer()
		end, { icon = "play", shine = true })
	else
		UIKit.text(row, `Waiting for {sq.leaderName}...`, {
			size = UDim2.new(0.44, -8, 1, -12),
			pos = UDim2.fromOffset(0, 6),
			color = C.Yellow,
			maxSize = 24,
		})
	end
	UIKit.button(row, "INVITE", "Cyan", UDim2.new(0.28, -8, 1, 0), UDim2.new(0.44, 4, 0, 0), invite, { icon = "users" })
	UIKit.button(row, "LEAVE", "Red", UDim2.new(0.28, -8, 1, 0), UDim2.new(0.72, 8, 0, 0), function()
		Net.get("SquadLeave"):FireServer()
	end)
end

-- a map portal was used: preselect that map (create a squad, or switch if you lead one)
local function playMap(mapId)
	local def = Config.Maps[mapId]
	if def and unlockLevel() < def.Level then
		UIKit.toast(`{def.Name} unlocks at level {def.Level}!`, "Red", "lock")
		Sound.play("BonkAlt", 0.3, 1.5)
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
	daily.streak.Text = `STREAK: {info.streak} DAY{if info.streak == 1 then "" else "S"}`
	daily.reward.Text = `+{Util.formatNumber(info.reward)}` .. (if info.gems > 0 then `  +{info.gems} GEMS` else "")
	if info.claimable then
		UIKit.setButton(daily.button, "CLAIM!", "Green", false)
	else
		UIKit.setButton(daily.button, Util.formatTime(info.remaining), "Gray", true)
	end
	for i, cell in daily.cells do
		local active = i == math.min(info.nextStreak, #Config.Daily.Rewards)
		local done = i < info.nextStreak
		cell.BackgroundColor3 = if active then C.Pink elseif done then C.Purple else C.Ink
		cell:FindFirstChildOfClass("UIStroke").Color = if active then C.Yellow else C.Ink
		local check = cell:FindFirstChild("Icon_check")
		if check then
			check.Visible = done and not active
		end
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
			if not State.inMatch then
				UIKit.open(dailyPanel)
			end
		end)
	end
end

local function buildDaily()
	local content
	dailyPanel, content = UIKit.panel("DailyPanel", "DAILY REWARD", UDim2.fromOffset(620, 440), { icon = "gift", accent = "Orange" })
	daily.streak = UIKit.title(content, "STREAK: 0 DAYS", { size = UDim2.new(1, 0, 0, 30), color = C.Orange, maxSize = 28 })
	local rewardRow = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 36), Size = UDim2.new(1, 0, 0, 72), Parent = content })
	UIKit.icon(rewardRow, "coin", 60, UDim2.new(0.5, -170, 0.5, 0), { anchor = Vector2.new(0.5, 0.5), z = 22 })
	daily.reward = UIKit.title(rewardRow, "+100", { size = UDim2.new(0, 380, 1, 0), pos = UDim2.new(0.5, -130, 0, 0), color = C.Yellow, strokeSize = 4, maxSize = 56, alignX = Enum.TextXAlignment.Left, z = 22 })
	local row = create("Frame", {
		Position = UDim2.fromOffset(0, 120),
		Size = UDim2.new(1, 0, 0, 104),
		BackgroundTransparency = 1,
		Parent = content,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = row,
	})
	daily.cells = {}
	for i, amount in Config.Daily.Rewards do
		local cell = card(row, { size = UDim2.fromOffset(72, 100), order = i, color = C.Ink, radius = 12 })
		UIKit.title(cell, "DAY " .. i, { size = UDim2.new(1, -6, 0, 18), pos = UDim2.fromOffset(3, 4), maxSize = 16, z = 22 })
		UIKit.icon(cell, if i == 7 then "crown" else "gift", 34, UDim2.new(0.5, 0, 0, 24), { anchor = Vector2.new(0.5, 0), z = 22 })
		UIKit.text(cell, Util.formatNumber(amount), { size = UDim2.new(1, -6, 0, 18), pos = UDim2.new(0, 3, 1, -40), color = C.Yellow, maxSize = 17, z = 22 })
		local gems = Config.Daily.Gems[i] or 0
		if gems > 0 then
			UIKit.text(cell, `+{gems} gems`, { size = UDim2.new(1, -6, 0, 16), pos = UDim2.new(0, 3, 1, -21), color = C.Cyan, maxSize = 15, z = 22 })
		end
		local check = UIKit.icon(cell, "check", 40, UDim2.new(0.5, 4, 0, 40), { anchor = Vector2.new(0.5, 0.5), z = 24, rotation = -10 })
		check.Visible = false
		daily.cells[i] = cell
	end
	daily.button = UIKit.button(content, "CLAIM!", "Green", UDim2.fromOffset(320, 68), UDim2.new(0.5, 0, 1, -72), function()
		Net.get("ClaimDaily"):FireServer()
		Animator.openChest()
	end, { anchor = Vector2.new(0.5, 0), icon = "gift", shine = true })
	UIKit.text(content, "Come back every day. Days 3, 5 and 7 give GEMS!", {
		size = UDim2.new(1, 0, 0, 22),
		pos = UDim2.fromOffset(0, 234),
		color = C.Gray,
		maxSize = 20,
	})
end

----------------------------------------------------------------------
-- quests panel (daily + weekly tabs)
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

local function questInfo()
	local d, w = questLists()
	return d, claimableIn(d, Config.Quests) + claimableIn(w, Config.WeeklyQuests)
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

local function renderQuests()
	if not quests.list then
		return
	end
	clear(quests.list)
	create("UIListLayout", { Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = quests.list })
	local weekly = quests.tab == "Weekly"
	local dList, wList = questLists()
	local list = if weekly then wList else dList
	local defs = if weekly then Config.WeeklyQuests else Config.Quests
	local done = 0
	for i, q in list do
		local def = defs[q.id]
		if not def then
			continue
		end
		local complete = q.progress >= def.Goal
		if q.claimed then
			done += 1
		end
		local f = card(quests.list, { size = UDim2.new(1, -8, 0, 84), order = i, stroke = if complete and not q.claimed then C.Green else C.Ink })
		UIKit.icon(f, if q.claimed then "check" else questIcon(def.Kind), 44, UDim2.new(0, 12, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 22 })
		UIKit.text(f, def.Text, { size = UDim2.new(0.56, -70, 0, 30), pos = UDim2.fromOffset(66, 8), alignX = Enum.TextXAlignment.Left, maxSize = 24, z = 22 })
		local bar = UIKit.bar(f, { pos = UDim2.fromOffset(66, 46), size = UDim2.new(0.56, -70, 0, 20), color = if complete then C.Green else C.Cyan, radius = 10, z = 22, maxText = 14, strokeSize = 2 })
		bar.set(math.clamp(q.progress / def.Goal, 0, 1), true)
		bar.label.Text = `{Util.formatNumber(math.min(q.progress, def.Goal))} / {Util.formatNumber(def.Goal)}`
		local reward = create("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.56, 0, 0, 12), Size = UDim2.new(0.18, 0, 0, 60), Parent = f })
		UIKit.icon(reward, "coin", 24, UDim2.fromOffset(0, 2), { z = 22 })
		UIKit.title(reward, Util.formatNumber(def.Coins), { size = UDim2.new(1, -30, 0, 24), pos = UDim2.fromOffset(30, 2), color = C.Yellow, alignX = Enum.TextXAlignment.Left, maxSize = 20, z = 22 })
		if weekly then
			UIKit.icon(reward, "gem", 24, UDim2.fromOffset(0, 32), { z = 22 })
			UIKit.title(reward, `{def.Gems}`, { size = UDim2.new(1, -30, 0, 24), pos = UDim2.fromOffset(30, 32), color = C.Cyan, alignX = Enum.TextXAlignment.Left, maxSize = 20, z = 22 })
		else
			UIKit.icon(reward, "star", 24, UDim2.fromOffset(0, 32), { z = 22 })
			UIKit.title(reward, `{def.XP} XP`, { size = UDim2.new(1, -30, 0, 24), pos = UDim2.fromOffset(30, 32), color = C.Yellow, alignX = Enum.TextXAlignment.Left, maxSize = 20, z = 22 })
		end
		local index = i
		if q.claimed then
			UIKit.button(f, "DONE", "Gray", UDim2.new(0.22, -12, 0, 54), UDim2.new(0.78, 0, 0.5, -27), nil, { z = 22 }):SetAttribute("Disabled", true)
		elseif complete then
			UIKit.button(f, "CLAIM", "Green", UDim2.new(0.22, -12, 0, 54), UDim2.new(0.78, 0, 0.5, -27), function()
				Net.get(if weekly then "ClaimWeekly" else "ClaimQuest"):FireServer(index)
			end, { z = 22, shine = true })
		else
			local pct = math.floor(q.progress / def.Goal * 100)
			UIKit.title(f, `{pct}%`, { size = UDim2.new(0.22, -12, 0, 40), pos = UDim2.new(0.78, 0, 0.5, -20), color = C.Gray, maxSize = 32, z = 22 })
		end
	end
	local d = State.data
	if weekly then
		local bonusDone = d and d.weekly and d.weekly.bonus
		quests.bonus.Text = if bonusDone
			then "All weekly quests done. New ones on Monday!"
			else `Finish all {#list}: +{Config.WeeklyAllBonus} bonus GEMS   ({done}/{#list})`
	else
		local bonusDone = d and d.quests and d.quests.bonus
		quests.bonus.Text = if bonusDone
			then "All quests done today. See you tomorrow!"
			else `Finish all {#list}: +{Util.formatNumber(Config.QuestAllBonus)} bonus coins   ({done}/{#list})`
	end
	for name, btn in quests.tabs do
		UIKit.setButton(btn, btn:GetAttribute("Caption"), if name == quests.tab then "Cyan" else "PanelLight", false)
	end
	UIKit.setBadge(quests.tabBadges.Daily, claimableIn(dList, Config.Quests))
	UIKit.setBadge(quests.tabBadges.Weekly, claimableIn(wList, Config.WeeklyQuests))
	local _, claimable = questInfo()
	UIKit.setBadge(badges.Quests, if claimable > 0 then claimable else nil)
end

local function buildQuests()
	local content
	questPanel, content = UIKit.panel("QuestPanel", "QUESTS", UDim2.fromOffset(740, 540), { icon = "scroll", accent = "Cyan" })
	quests.tabs = {}
	quests.tabBadges = {}
	for i, info in { { "Daily", "DAILY" }, { "Weekly", "WEEKLY  (GEMS!)" } } do
		local name = info[1]
		local btn = UIKit.button(content, info[2], "PanelLight", UDim2.new(0.5, -6, 0, 46), UDim2.new((i - 1) * 0.5, if i == 1 then 0 else 6, 0, 0), function()
			quests.tab = name
			renderQuests()
		end, { maxText = 24 })
		btn:SetAttribute("Caption", info[2])
		quests.tabs[name] = btn
		quests.tabBadges[name] = UIKit.badge(btn)
	end
	quests.timer = UIKit.text(content, "", { size = UDim2.new(1, 0, 0, 22), pos = UDim2.fromOffset(0, 52), color = C.Gray, maxSize = 20, alignX = Enum.TextXAlignment.Right })
	quests.list = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 78), Size = UDim2.new(1, 0, 0, 370), Parent = content })
	quests.bonus = UIKit.title(content, "", { size = UDim2.new(1, 0, 0, 28), pos = UDim2.new(0, 0, 1, -30), color = C.Yellow, maxSize = 24 })
end

----------------------------------------------------------------------
-- codes panel
----------------------------------------------------------------------
local function buildCodes()
	local content
	codesPanel, content = UIKit.panel("CodesPanel", "CODES", UDim2.fromOffset(560, 330), { icon = "ticket", accent = "Purple" })
	UIKit.text(content, "Got a code? Type it in!", { size = UDim2.new(1, 0, 0, 26), color = C.White, maxSize = 24 })
	local boxBack = card(content, { size = UDim2.new(1, 0, 0, 64), pos = UDim2.fromOffset(0, 40), color = C.Ink, radius = 16 })
	codes.box = create("TextBox", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(18, 6),
		Size = UDim2.new(1, -36, 1, -12),
		Font = UIKit.TitleFont,
		PlaceholderText = "ENTER CODE...",
		PlaceholderColor3 = C.Gray,
		Text = "",
		TextColor3 = C.White,
		TextScaled = true,
		ClearTextOnFocus = false,
		ZIndex = 23,
		Parent = boxBack,
	})
	create("UITextSizeConstraint", { MaxTextSize = 34, Parent = codes.box })
	codes.result = UIKit.text(content, "", { size = UDim2.new(1, 0, 0, 26), pos = UDim2.fromOffset(0, 112), color = C.Green, maxSize = 22 })
	local function redeem()
		local text = codes.box.Text
		if #Util.trim(text) == 0 then
			UIKit.shake(boxBack, 6, 0.25)
			return
		end
		Net.get("RedeemCode"):FireServer(text)
	end
	UIKit.button(content, "REDEEM", "Purple", UDim2.fromOffset(260, 64), UDim2.new(0.5, 0, 1, -70), redeem, { anchor = Vector2.new(0.5, 0), icon = "ticket", shine = true })
	codes.box.FocusLost:Connect(function(enter)
		if enter then
			redeem()
		end
	end)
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

local function openCodes()
	codes.result.Text = ""
	UIKit.open(codesPanel)
end

local NAV = {
	{ key = "Shop", text = "SHOP", color = "Yellow", icon = "bag", open = function()
		ShopUI.open()
	end },
	{ key = "Powers", text = "POWERS", color = "Cyan", icon = "bolt", open = function()
		AbilitiesUI.open()
	end },
	{ key = "Crates", text = "CRATES", color = "Purple", icon = "crate", open = function()
		CratesUI.open()
	end },
	{ key = "Rebirth", text = "REBIRTH", color = "Orange", icon = "rebirth", open = function()
		RebirthUI.open()
	end },
	{ key = "Quests", text = "QUESTS", color = "Green", icon = "scroll", open = openQuests },
	{ key = "Awards", text = "AWARDS", color = "Yellow", icon = "trophy", open = function()
		AchievementsUI.open()
	end },
	{ key = "Outfits", text = "OUTFITS", color = "Pink", icon = "shirt", open = function()
		OutfitUI.open()
	end },
	{ key = "Daily", text = "DAILY", color = "Orange", icon = "gift", open = openDaily },
	{ key = "Codes", text = "CODES", color = "Purple", icon = "ticket", open = openCodes },
}

local function navTile(parent, info, order)
	local btn = UIKit.button(parent, "", info.color, UDim2.fromOffset(98, 82), nil, info.open, { order = order, radius = 18 })
	btn:SetAttribute("TiltDir", if order % 2 == 0 then 1 else -1)
	UIKit.icon(btn, info.icon, 42, UDim2.new(0.5, 0, 0, 8), { anchor = Vector2.new(0.5, 0), z = 3, iconColor = nil })
	UIKit.title(btn, info.text, { size = UDim2.new(1, -8, 0, 22), pos = UDim2.new(0, 4, 1, -28), z = 3, maxSize = 20, strokeColor = UIKit.darker(UIKit.color(info.color), 0.62) })
	badges[info.key] = UIKit.badge(btn)
	return btn
end

local function currencyPill(parent, pos, width, icon, color, onPlus)
	local pill = create("Frame", {
		Position = pos,
		Size = UDim2.fromOffset(width, 52),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.12,
		Parent = parent,
	})
	UIKit.corner(pill, 26)
	UIKit.stroke(pill, 3, color, true)
	UIKit.icon(pill, icon, 40, UDim2.new(0, 8, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
	local label = UIKit.title(pill, "0", { size = UDim2.new(1, -100, 0.75, 0), pos = UDim2.new(0, 54, 0.125, 0), color = color, alignX = Enum.TextXAlignment.Left, maxSize = 30, z = 3 })
	local plus = UIKit.button(pill, "+", "Green", UDim2.fromOffset(38, 38), UDim2.new(1, -45, 0.5, -19), onPlus, { radius = 19, z = 4, maxText = 28 })
	plus.Name = "Plus"
	return pill, label
end

local function buildHud()
	local _, root = UIKit.screen()
	hud = create("Frame", { Name = "LobbyHUD", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = root })

	-- player card (top-left)
	local pc = create("Frame", {
		Name = "PlayerCard",
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.fromOffset(330, 78),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.12,
		Parent = hud,
	})
	UIKit.corner(pc, 20)
	UIKit.stroke(pc, 3, C.Pink, true)
	local avatar = create("ImageLabel", {
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.fromOffset(62, 62),
		BackgroundColor3 = C.Panel,
		Parent = pc,
	})
	UIKit.corner(avatar, 31)
	UIKit.stroke(avatar, 2.5, C.White, true)
	thumbnail(player.UserId, avatar)
	levelBadge = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(62, 64),
		Size = UDim2.fromOffset(40, 26),
		BackgroundColor3 = C.Cyan,
		ZIndex = 3,
		Parent = pc,
	})
	UIKit.corner(levelBadge, 10)
	UIKit.stroke(levelBadge, 2.5, C.Ink, true)
	UIKit.title(levelBadge, "1", { z = 4, size = UDim2.new(1, -6, 1, -4), pos = UDim2.fromOffset(3, 2), strokeSize = 2 })
	rebirthChip = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(16, 64),
		Size = UDim2.fromOffset(34, 24),
		BackgroundColor3 = C.Orange,
		ZIndex = 3,
		Visible = false,
		Parent = pc,
	})
	UIKit.corner(rebirthChip, 10)
	UIKit.stroke(rebirthChip, 2.5, C.Ink, true)
	UIKit.title(rebirthChip, "R1", { z = 4, size = UDim2.new(1, -6, 1, -4), pos = UDim2.fromOffset(3, 2), strokeSize = 2 })
	UIKit.text(pc, player.DisplayName, { size = UDim2.new(1, -96, 0, 24), pos = UDim2.fromOffset(84, 6), alignX = Enum.TextXAlignment.Left, maxSize = 22 })
	rankLabel = UIKit.title(pc, "ROOKIE", { size = UDim2.new(1, -96, 0, 20), pos = UDim2.fromOffset(84, 30), alignX = Enum.TextXAlignment.Left, maxSize = 18, strokeSize = 2 })
	xpBar = UIKit.bar(pc, { pos = UDim2.fromOffset(84, 54), size = UDim2.new(1, -98, 0, 16), color = C.Cyan, radius = 8, strokeSize = 2, maxText = 12 })

	-- coins + gems
	coinsPill, coinsLabel = currencyPill(hud, UDim2.fromOffset(14, 96), 200, "coin", C.Yellow, function()
		ShopUI.open("Boosts")
	end)
	gemsPill, gemsLabel = currencyPill(hud, UDim2.fromOffset(222, 96), 160, "gem", C.Cyan, function()
		CratesUI.open()
	end)

	-- station grid (left)
	local grid = create("Frame", {
		Position = UDim2.fromOffset(16, 162),
		Size = UDim2.fromOffset(206, 460),
		BackgroundTransparency = 1,
		Parent = hud,
	})
	create("UIGridLayout", {
		CellSize = UDim2.fromOffset(98, 82),
		CellPadding = UDim2.fromOffset(8, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})
	for i, info in NAV do
		navTile(grid, info, i)
	end

	-- the big PLAY button (bottom center)
	local playLabel
	playBtn, playLabel = UIKit.button(hud, "PLAY", "Green", UDim2.fromOffset(330, 86), UDim2.new(0.5, 0, 1, -22), function()
		UIKit.open(squadPanel)
	end, { anchor = Vector2.new(0.5, 1), icon = "play", shine = true, maxText = 52 })
	playBtn.Name = "PlayButton"
	local pulse = create("UIStroke", { Thickness = 0, Color = C.White, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = playBtn })
	task.spawn(function()
		while playBtn.Parent do
			UIKit.tween(pulse, 0.6, { Thickness = 5, Transparency = 1 })
			task.wait(0.9)
			pulse.Thickness = 0
			pulse.Transparency = 0
			task.wait(0.4)
		end
	end)
	local _ = playLabel
	UIKit.text(hud, "or walk into a MAP PORTAL", {
		anchor = Vector2.new(0.5, 1),
		pos = UDim2.new(0.5, 0, 1, -112),
		size = UDim2.fromOffset(420, 24),
		color = C.White,
		maxSize = 20,
		name = "Hint",
	})

	-- small round buttons (bottom-right)
	local corner = create("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -16),
		Size = UDim2.fromOffset(140, 60),
		BackgroundTransparency = 1,
		Parent = hud,
	})
	create("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 12),
		Parent = corner,
	})
	local inv = UIKit.button(corner, "", "Cyan", UDim2.fromOffset(60, 60), nil, invite, { radius = 30 })
	UIKit.icon(inv, "users", 36, UDim2.fromScale(0.5, 0.45), { anchor = Vector2.new(0.5, 0.5), z = 3 })
	local music = UIKit.button(corner, "", "Purple", UDim2.fromOffset(60, 60), nil, function(btn)
		Sound.setMusicOn(not Sound.isMusicOn())
		musicIcon.Visible = true
		local slash = btn:FindFirstChild("Slash")
		if slash then
			slash.Visible = not Sound.isMusicOn()
		end
		UIKit.toast(if Sound.isMusicOn() then "Music on" else "Music off", "Purple", "music")
	end, { radius = 30 })
	musicIcon = UIKit.icon(music, "music", 34, UDim2.fromScale(0.5, 0.45), { anchor = Vector2.new(0.5, 0.5), z = 3 })
	local slash = create("Frame", {
		Name = "Slash",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(6, 44),
		Rotation = 45,
		BackgroundColor3 = C.Red,
		Visible = false,
		ZIndex = 5,
		Parent = music,
	})
	UIKit.corner(slash, 3)
end

local function countUpPill(label, pill, last, value, sound)
	if last and value ~= last then
		UIKit.countUp(label, last, value, 0.5, Util.formatNumber)
		if value > last then
			UIKit.punch(pill, 1.15, 0.3)
			if sound then
				Sound.play(sound, 0.3, 1.1, 0.2)
			end
		end
	else
		label.Text = Util.formatNumber(value)
	end
end

-- the little red badges on the station grid
local function updateBadges(data)
	local _, claimable = questInfo()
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
	if not coinsLabel then
		return
	end
	countUpPill(coinsLabel, coinsPill, lastCoins, data.coins, "CoinAlt")
	lastCoins = data.coins
	countUpPill(gemsLabel, gemsPill, lastGems, data.gems or 0, "Gem")
	lastGems = data.gems or 0
	levelBadge.Label.Text = tostring(data.level or 1)
	if lastLevel and data.level ~= lastLevel then
		UIKit.punch(levelBadge, 1.6, 0.4)
	end
	lastLevel = data.level
	local rank = Util.rankFor(data.level or 1, Config.Ranks)
	rankLabel.Text = rank.Name
	rankLabel.TextColor3 = rank.Color
	rebirthChip.Visible = (data.rebirths or 0) > 0
	rebirthChip.Label.Text = "R" .. tostring(data.rebirths or 0)
	xpBar.set(math.clamp((data.xp or 0) / math.max(1, data.xpNeed or 1), 0, 1))
	xpBar.label.Text = `{Util.formatNumber(data.xp or 0)} / {Util.formatNumber(data.xpNeed or 1)}`
	updateBadges(data)
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function LobbyUI.init()
	buildHud()
	squadPanel, squadContent = UIKit.panel("SquadPanel", "SQUAD UP", UDim2.fromOffset(880, 560), { icon = "users", accent = "Green" })
	buildDaily()
	buildQuests()
	buildCodes()
	renderSquads()

	State.SquadsChanged:Connect(function()
		renderSquads()
		if State.mySquad() then
			pendingMap = nil
		end
	end)
	State.DataChanged:Connect(function(data)
		updateProfile(data)
		updateDaily()
		if squadPanel.Visible then
			local sig = tostring(data.level) .. tostring(data.rebirths)
			if squadPanel:GetAttribute("Sig") ~= sig then
				squadPanel:SetAttribute("Sig", sig)
				renderSquads()
			end
		end
		if questPanel.Visible then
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
		end
	end)
	hud.Visible = not State.inMatch

	Net.get("Toast").OnClientEvent:Connect(function(msg, color)
		UIKit.toast(msg, color)
	end)
	Net.get("FX").OnClientEvent:Connect(function(kind, ok, msg)
		if kind == "CodeResult" then
			codes.result.Text = msg
			codes.result.TextColor3 = if ok then C.Green else C.Red
			UIKit.punch(codes.result, 1.3, 0.3)
			if ok then
				codes.box.Text = ""
				Sound.play("Reward", 0.6)
				FX.confetti()
			else
				Sound.play("BonkAlt", 0.4, 1.4)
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
				UIKit.open(squadPanel)
			end
		elseif panel == "Shop" then
			ShopUI.open("Weapons")
		elseif panel == "Forge" then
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
		if dailyPanel and (dailyPanel.Visible or not badges.Daily.Visible) then
			updateDaily()
		end
		if questPanel and questPanel.Visible then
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
