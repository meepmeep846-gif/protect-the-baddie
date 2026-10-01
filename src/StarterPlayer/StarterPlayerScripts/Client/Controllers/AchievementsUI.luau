-- AWARDS: achievement tracks (claim each tier for gems) and the TITLES earned along the way
-- (shown above your head). Rows are built once and updated in place; claimable ones float to
-- the top. Also announces a newly reached tier wherever you are. Claims are checked server-side.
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

local AchievementsUI = {}

local create = UIKit.create
local T = Theme

local panel, panelObj, tabs
local pages: { [string]: any } = {}
local currentTab = "Awards"
local rows = {} -- [trackId] = refs
local titleCards = {} -- [title] = refs
local known = nil -- [trackId] = tiers reached last time we looked (for the announcement)

local MAX_TIERS = 6

local function trackState(data, track)
	local value = Util.statValue(data, track.Stat)
	local reached = Util.tiersReached(track, value)
	local claimed = (data.achievements and data.achievements[track.Id]) or 0
	return value, reached, claimed
end

local function allTitles()
	local list = { { title = "", from = "" } }
	for _, track in Config.Achievements do
		for tier, title in track.Titles or {} do
			table.insert(list, { title = title, from = `{track.Name}, tier {tier}` })
		end
	end
	for _, gift in Config.Rebirth.Gifts do
		if gift.Title then
			table.insert(list, { title = gift.Title, from = "Rebirth reward" })
		end
	end
	return list
end

----------------------------------------------------------------------
-- awards page
----------------------------------------------------------------------
local function buildRow(parent, track)
	local row = create("Frame", { Name = track.Id, BackgroundColor3 = T.Raised, Size = UDim2.new(1, -8, 0, 72), Parent = parent })
	UIKit.corner(row, T.Radius.L)
	local stroke = UIKit.stroke(row, 3, T.Ink, true)
	local well = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(52, 52), ZIndex = 2, Parent = row })
	UIKit.corner(well, T.Radius.M)
	UIKit.icon(well, track.Icon or "trophy", UDim2.fromScale(0.74, 0.74), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
	UIKit.label(row, track.Name, { style = "heading", size = UDim2.new(0.5, -84, 0, 24), pos = UDim2.fromOffset(74, 6), alignX = "Left", max = 20, z = 2 })
	-- one star per tier: yellow = claimed, green = reached, dark = not yet
	local stars = create("Frame", { Name = "Stars", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(0.62, 0, 0, 8), Size = UDim2.fromOffset(MAX_TIERS * 22, 20), Parent = row })
	UIKit.list(stars, { horizontal = true, gap = 2, alignX = "Right" })
	local starFrames = {}
	for k = 1, #track.Tiers do
		local holder = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(20, 20), LayoutOrder = k, Parent = stars })
		starFrames[k] = holder
	end
	local bar = UIKit.bar(row, { pos = UDim2.fromOffset(74, 38), size = UDim2.new(0.62, -74, 0, 22), color = T.Info, radius = 9, maxText = 14, strokeSize = 2, z = 2 })
	local reward = UIKit.chip(row, "gem", "", { name = "Reward", size = UDim2.fromOffset(76, 28), pos = UDim2.new(0.62, 10, 0, 8), font = T.Font.Display, max = 16, color = T.Gem, bg = T.Base, alignX = "Left" })
	local titleTag = UIKit.label(row, "", { style = "micro", size = UDim2.new(0.38, -150, 0, 30), pos = UDim2.new(0.62, 10, 0, 38), alignX = "Left", max = 13, color = T.Accent.Yellow, wrap = true, z = 2 })
	local claim = UIKit.Button(row, "CLAIM", {
		name = "Claim",
		color = "Green",
		size = UDim2.fromOffset(118, 52),
		pos = UDim2.new(1, -10, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		shine = true,
		z = 3,
		onClick = function(b)
			b:SetBusy(true)
			Net.get("ClaimAchievement"):FireServer(track.Id)
			task.delay(1.2, function()
				b:SetBusy(false)
			end)
		end,
	})
	local done = UIKit.chip(row, "check", "DONE", { name = "Done", size = UDim2.fromOffset(104, 36), pos = UDim2.new(1, -16, 0.5, 0), anchor = Vector2.new(1, 0.5), font = T.Font.Display, max = 18, color = T.Accent.Yellow, bg = T.Base, iconColor = T.Accent.Yellow })
	rows[track.Id] = { row = row, stroke = stroke, stars = starFrames, starState = {}, bar = bar, reward = reward, titleTag = titleTag, claim = claim, done = done }
end

local function renderAwards(data)
	local list = {}
	for i, track in Config.Achievements do
		local value, reached, claimed = trackState(data, track)
		local complete = claimed >= #track.Tiers
		local goal = track.Tiers[math.min(claimed + 1, #track.Tiers)]
		local key = if reached > claimed then 0 elseif complete then 2 else 1
		table.insert(list, { track = track, value = value, reached = reached, claimed = claimed, complete = complete, goal = goal, key = key, frac = value / goal, i = i })
	end
	table.sort(list, function(a, b)
		if a.key ~= b.key then
			return a.key < b.key
		end
		if a.key == 1 and math.abs(a.frac - b.frac) > 0.001 then
			return a.frac > b.frac
		end
		return a.i < b.i
	end)
	for order, r in list do
		local refs = rows[r.track.Id]
		local claimable = r.reached > r.claimed
		refs.row.LayoutOrder = order
		refs.row.BackgroundColor3 = if r.complete then T.Surface else T.Raised
		refs.stroke.Color = if claimable then T.Success elseif r.complete then T.Accent.Yellow:Lerp(T.Ink, 0.4) else T.Ink
		for k, holder in refs.stars do
			local state = if k <= r.claimed then "claimed" elseif k <= r.reached then "reached" else "locked"
			if refs.starState[k] ~= state then
				refs.starState[k] = state
				holder:ClearAllChildren()
				UIKit.icon(holder, "star", UDim2.fromScale(1, 1), UDim2.new(), { z = 3, color = if state == "claimed" then T.Accent.Yellow elseif state == "reached" then T.Success else T.Lifted })
			end
		end
		refs.bar.set(if r.complete or claimable then 1 else math.clamp(r.value / r.goal, 0, 1))
		refs.bar.setColor(if r.complete then T.Accent.Yellow elseif claimable then T.Success else T.Info)
		local ready = r.reached - r.claimed
		refs.bar.label.Text = if r.complete
			then "COMPLETE"
			elseif ready > 1 then `{ready} TIERS READY!`
			elseif ready == 1 then `TIER {r.claimed + 1} READY!`
			else `{Util.short(r.value)} / {Util.short(r.goal)}`
		local nextTier = r.claimed + 1
		local gems = Config.AchievementGems[math.min(nextTier, #Config.AchievementGems)]
		refs.reward.Visible = not r.complete
		refs.reward.Label.Text = `+{gems}`
		local title = r.track.Titles and r.track.Titles[nextTier]
		refs.titleTag.Text = if title and not r.complete then `+ TITLE "{string.upper(title)}"` else ""
		refs.claim.Instance.Visible = claimable
		refs.done.Visible = r.complete
	end
end

----------------------------------------------------------------------
-- titles page
----------------------------------------------------------------------
local function buildTitleCard(parent, info, order)
	local card = UIKit.card(parent, { name = if info.title == "" then "NoTitle" else info.title, order = order, radius = T.Radius.L })
	local name = UIKit.label(card, if info.title == "" then "NO TITLE" else string.upper(info.title), { style = "display", size = UDim2.new(1, -20, 0, 26), pos = UDim2.fromOffset(10, 12), max = 21, stroke = 2.5 })
	local from = UIKit.label(card, if info.from == "" then "Just your name" else "From: " .. info.from, { style = "small", size = UDim2.new(1, -20, 0, 32), pos = UDim2.fromOffset(10, 40), max = 14, wrap = true, color = T.TextMuted })
	local wear = UIKit.Button(card, "WEAR", {
		name = "Wear",
		color = "Purple",
		size = UDim2.new(1, -20, 0, 40),
		pos = UDim2.new(0, 10, 1, -48),
		max = 18,
		onClick = function(b)
			b:SetBusy(true)
			Net.get("EquipTitle"):FireServer(info.title)
			task.delay(1.2, function()
				b:SetBusy(false)
			end)
		end,
	})
	local lock = UIKit.icon(card, "lock", 30, UDim2.new(0.5, 0, 1, -14), { anchor = Vector2.new(0.5, 1), z = 3 })
	titleCards[info.title] = { card = card, name = name, from = from, wear = wear, lock = lock, order = order }
end

local function renderTitles(data)
	local current = data.title or ""
	for title, refs in titleCards do
		local have = title == "" or (data.titles ~= nil and data.titles[title] == true)
		local on = current == title
		refs.card.LayoutOrder = if have then refs.order else 1000 + refs.order
		refs.card.BackgroundColor3 = if have then T.Raised else T.Base
		refs.name.TextColor3 = if have then T.Accent.Yellow else T.TextDim
		refs.lock.Visible = not have
		refs.from.Visible = not have or title == ""
		refs.wear.Instance.Visible = have
		if on then
			refs.wear:SetText("WEARING"):SetColor("Green"):SetEnabled(false, "You're wearing this title.")
		else
			refs.wear:SetText("WEAR"):SetColor("Purple"):SetEnabled(true)
		end
	end
end

----------------------------------------------------------------------
function AchievementsUI.render()
	local data = State.data
	if not panel or not data or not UIKit.isOpen(panel) then
		return
	end
	for name, page in pages do
		page.Visible = name == currentTab
	end
	if currentTab == "Awards" then
		renderAwards(data)
	else
		renderTitles(data)
	end
	local total, claimedAll, ready = 0, 0, 0
	for _, track in Config.Achievements do
		local _, reached, claimed = trackState(data, track)
		total += #track.Tiers
		claimedAll += claimed
		if reached > claimed then
			ready += 1
		end
	end
	local owned = 0
	for _ in data.titles or {} do
		owned += 1
	end
	panelObj.setSubtitle(`{claimedAll} / {total} tiers claimed  •  {owned} title{if owned == 1 then "" else "s"} unlocked`)
	tabs.setBadge("Awards", if ready > 0 then ready else nil)
end

function AchievementsUI.setTab(name)
	currentTab = name
	if tabs.selected ~= name then
		tabs.select(name, true)
	end
	AchievementsUI.render()
end

function AchievementsUI.open(which)
	if which then
		currentTab = which
		tabs.select(which, true)
	end
	UIKit.open(panel)
	AchievementsUI.render()
end

-- a tier became claimable since we last looked: say so (claiming happens in AWARDS)
local function checkNewTiers(data)
	local now = {}
	for _, track in Config.Achievements do
		now[track.Id] = Util.tiersReached(track, Util.statValue(data, track.Stat))
	end
	if known then
		for _, track in Config.Achievements do
			if now[track.Id] > (known[track.Id] or 0) then
				UIKit.toast(`ACHIEVEMENT: {track.Name} tier {now[track.Id]}! Claim it in AWARDS.`, "Yellow", "trophy")
				Sound.play("Achievement", 0.5)
			end
		end
	end
	known = now
end

function AchievementsUI.init()
	local content
	panel, content, panelObj = UIKit.panel("AchievementsPanel", "AWARDS", UDim2.fromOffset(960, 620), {
		icon = "trophy",
		accent = "Yellow",
		subtitle = "Claim tiers for gems. Some give titles!",
		currency = { "gems" },
	})
	tabs = UIKit.tabs(content, {
		{ id = "Awards", text = "ACHIEVEMENTS", icon = "trophy" },
		{ id = "Titles", text = "TITLES", icon = "crown" },
	}, {
		accent = "Yellow",
		onChange = function(id)
			AchievementsUI.setTab(id)
		end,
	})
	panelObj.setTabs(tabs)
	tabs.select(currentTab, true)
	for _, name in { "Awards", "Titles" } do
		local page = create("ScrollingFrame", {
			Name = name,
			Position = UDim2.fromOffset(0, 60),
			Size = UDim2.new(1, 0, 1, -60),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 6,
			ScrollBarImageColor3 = T.Accent.Yellow,
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			Visible = false,
			Parent = content,
		})
		UIKit.padding(page, 0, { top = 4, left = 4, right = 8, bottom = 8 })
		pages[name] = page
	end
	UIKit.list(pages.Awards, { gap = 8 })
	for _, track in Config.Achievements do
		buildRow(pages.Awards, track)
	end
	UIKit.grid(pages.Titles, UDim2.fromOffset(216, 128), 10)
	for i, info in allTitles() do
		buildTitleCard(pages.Titles, info, i)
	end
	State.DataChanged:Connect(function(data)
		checkNewTiers(data)
		AchievementsUI.render()
	end)
end

return AchievementsUI
