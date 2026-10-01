-- ACHIEVEMENTS: 24 tracks / 100+ tiers (claim each tier for gems) and the TITLES you earned
-- along the way (shown above your head and in chat). Also pops a little card whenever a new
-- tier becomes claimable, wherever you are.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local AchievementsUI = {}

local C = UIKit.C
local create = UIKit.create

local panel, content, list
local tabButtons = {}
local tab = "Awards"
local known = nil -- [trackId] = tiers reached last time we looked (for the popup)
local popup, popupTitle, popupName, popupQueue, popupBusy = nil, nil, nil, {}, false

local function clearList()
	for _, c in list:GetChildren() do
		if not c:IsA("UIPadding") then
			c:Destroy()
		end
	end
end

local function trackState(data, track)
	local value = Util.statValue(data, track.Stat)
	local reached = Util.tiersReached(track, value)
	local claimed = (data.achievements and data.achievements[track.Id]) or 0
	return value, reached, claimed
end

local function renderAwards(data)
	create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	local rows = {}
	for i, track in Config.Achievements do
		local value, reached, claimed = trackState(data, track)
		local done = claimed >= #track.Tiers
		local sortKey = if reached > claimed then 0 elseif done then 3 else 1
		local nextGoal = track.Tiers[math.min(claimed + 1, #track.Tiers)]
		table.insert(rows, { track = track, value = value, reached = reached, claimed = claimed, done = done, key = sortKey, frac = value / nextGoal, i = i })
	end
	table.sort(rows, function(a, b)
		if a.key ~= b.key then
			return a.key < b.key
		end
		if a.key == 1 and math.abs(a.frac - b.frac) > 0.001 then
			return a.frac > b.frac
		end
		return a.i < b.i
	end)
	for order, r in rows do
		local track = r.track
		local claimable = r.reached > r.claimed
		local f = create("Frame", { Size = UDim2.new(1, -8, 0, 76), BackgroundColor3 = if r.done then C.Panel else C.PanelLight, LayoutOrder = order, Parent = list })
		UIKit.corner(f, 14)
		UIKit.stroke(f, 3, if claimable then C.Green elseif r.done then C.Yellow else C.Ink, true)
		UIKit.icon(f, track.Icon or "trophy", 44, UDim2.new(0, 12, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
		UIKit.title(f, track.Name, { size = UDim2.new(0.45, -70, 0, 28), pos = UDim2.fromOffset(66, 6), alignX = Enum.TextXAlignment.Left, maxSize = 22, z = 3 })
		-- tier stars
		local stars = create("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.45, 0, 0, 8), Size = UDim2.fromOffset(170, 24), Parent = f })
		create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 2), Parent = stars })
		for k = 1, #track.Tiers do
			UIKit.icon(stars, "star", 24, nil, { order = k, color = if k <= r.claimed then C.Yellow elseif k <= r.reached then C.Green else Color3.fromRGB(70, 60, 95) })
		end
		local goal = track.Tiers[math.min(r.claimed + 1, #track.Tiers)]
		local bar = UIKit.bar(f, { pos = UDim2.fromOffset(66, 42), size = UDim2.new(0.62, -70, 0, 20), color = if r.done then C.Yellow elseif claimable then C.Green else C.Cyan, radius = 10, maxText = 14, strokeSize = 2, z = 3 })
		bar.set(if r.done then 1 else math.clamp(r.value / goal, 0, 1), true)
		bar.label.Text = if r.done then "COMPLETE" else `{Util.short(math.min(r.value, goal))} / {Util.short(goal)}`
		local nextTier = r.claimed + 1
		local title = track.Titles and track.Titles[nextTier]
		if not r.done then
			local gems = Config.AchievementGems[math.min(nextTier, #Config.AchievementGems)]
			UIKit.icon(f, "gem", 22, UDim2.new(0.62, 4, 0, 42), { z = 3 })
			UIKit.title(f, `{gems}`, { size = UDim2.fromOffset(40, 20), pos = UDim2.new(0.62, 30, 0, 43), color = C.Cyan, alignX = Enum.TextXAlignment.Left, maxSize = 18, z = 3 })
			if title then
				UIKit.text(f, `+ title "{title}"`, { size = UDim2.new(0.2, 0, 0, 20), pos = UDim2.new(0.62, 66, 0, 43), color = C.Yellow, alignX = Enum.TextXAlignment.Left, maxSize = 14, z = 3 })
			end
		end
		if claimable then
			local trackId = track.Id
			UIKit.button(f, "CLAIM", "Green", UDim2.fromOffset(120, 54), UDim2.new(1, -130, 0.5, -27), function()
				Net.get("ClaimAchievement"):FireServer(trackId)
			end, { shine = true, z = 4 })
		elseif r.done then
			UIKit.icon(f, "check", 44, UDim2.new(1, -60, 0.5, 0), { anchor = Vector2.new(0.5, 0.5), z = 3 })
		end
	end
end

local function renderTitles(data)
	create("UIGridLayout", { CellSize = UDim2.fromOffset(250, 90), CellPadding = UDim2.fromOffset(10, 10), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
	local current = data.title or ""
	local all = {}
	for _, track in Config.Achievements do
		for tier, title in track.Titles or {} do
			table.insert(all, { title = title, from = `{track.Name} tier {tier}` })
		end
	end
	for _, gift in Config.Rebirth.Gifts do
		if gift.Title then
			table.insert(all, { title = gift.Title, from = "Rebirth reward" })
		end
	end
	table.insert(all, 1, { title = "", from = "" })
	for i, t in all do
		local have = t.title == "" or (data.titles and data.titles[t.title])
		local on = current == t.title
		local f = create("Frame", { BackgroundColor3 = if have then C.PanelLight else C.Ink, LayoutOrder = if have then i else 100 + i, Parent = list })
		UIKit.corner(f, 14)
		UIKit.stroke(f, 3, if on then C.Green elseif have then C.Yellow else C.Gray, true)
		UIKit.title(f, if t.title == "" then "NO TITLE" else string.upper(t.title), { size = UDim2.new(1, -16, 0, 30), pos = UDim2.fromOffset(8, 8), color = if have then C.Yellow else C.Gray, maxSize = 24 })
		if have then
			local b = UIKit.button(f, if on then "WEARING" else "WEAR", if on then "Green" else "Purple", UDim2.new(1, -24, 0, 38), UDim2.new(0, 12, 1, -46), function()
				Net.get("EquipTitle"):FireServer(t.title)
			end, { maxText = 20 })
			b:SetAttribute("Disabled", on)
		else
			UIKit.text(f, "From: " .. t.from, { size = UDim2.new(1, -16, 0, 34), pos = UDim2.fromOffset(8, 44), color = C.Gray, maxSize = 16 })
		end
	end
end

function AchievementsUI.render()
	local data = State.data
	if not panel or not data then
		return
	end
	clearList()
	if tab == "Awards" then
		renderAwards(data)
	else
		renderTitles(data)
	end
	for name, btn in tabButtons do
		UIKit.setButton(btn, btn:GetAttribute("Caption"), if name == tab then "Yellow" else "PanelLight", false)
	end
	local total, claimedAll = 0, 0
	for _, track in Config.Achievements do
		total += #track.Tiers
		claimedAll += (data.achievements and data.achievements[track.Id]) or 0
	end
	UIKit.getPanel(panel).setTitle(`ACHIEVEMENTS  •  {claimedAll}/{total}`)
end

function AchievementsUI.open()
	UIKit.open(panel)
	AchievementsUI.render()
end

----------------------------------------------------------------------
-- "achievement unlocked" popup (slides in from the right)
----------------------------------------------------------------------
local function buildPopup()
	local _, root = UIKit.screen()
	popup = create("Frame", {
		Name = "AchievementPopup",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 420, 0, 140),
		Size = UDim2.fromOffset(380, 92),
		BackgroundColor3 = C.Ink,
		BackgroundTransparency = 0.05,
		Visible = false,
		ZIndex = 70,
		Parent = root,
	})
	UIKit.corner(popup, 18)
	UIKit.stroke(popup, 4, C.Yellow, true)
	UIKit.icon(popup, "trophy", 58, UDim2.new(0, 14, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 71 })
	popupTitle = UIKit.title(popup, "ACHIEVEMENT UNLOCKED", { size = UDim2.new(1, -96, 0, 28), pos = UDim2.fromOffset(84, 12), alignX = Enum.TextXAlignment.Left, color = C.Yellow, maxSize = 22, z = 71 })
	popupName = UIKit.text(popup, "", { size = UDim2.new(1, -96, 0, 26), pos = UDim2.fromOffset(84, 46), alignX = Enum.TextXAlignment.Left, maxSize = 20, z = 71 })
end

local function pumpPopup()
	if popupBusy or #popupQueue == 0 then
		return
	end
	popupBusy = true
	local item = table.remove(popupQueue, 1)
	popupTitle.Text = item.title
	popupName.Text = item.text
	popup.Visible = true
	popup.Position = UDim2.new(1, 420, 0, 140)
	UIKit.tween(popup, 0.4, { Position = UDim2.new(1, -16, 0, 140) }, Enum.EasingStyle.Back)
	Sound.play("Achievement", 0.5)
	task.delay(3.2, function()
		UIKit.tween(popup, 0.3, { Position = UDim2.new(1, 420, 0, 140) })
		task.wait(0.35)
		popup.Visible = false
		popupBusy = false
		pumpPopup()
	end)
end

local function checkNewTiers(data)
	local now = {}
	for _, track in Config.Achievements do
		now[track.Id] = Util.tiersReached(track, Util.statValue(data, track.Stat))
	end
	if known then
		for _, track in Config.Achievements do
			if now[track.Id] > (known[track.Id] or 0) then
				table.insert(popupQueue, { title = "ACHIEVEMENT UNLOCKED", text = `{track.Name}  •  tier {now[track.Id]}  (claim in AWARDS)` })
			end
		end
		pumpPopup()
	end
	known = now
end

function AchievementsUI.init()
	panel, content = UIKit.panel("AchievementsPanel", "ACHIEVEMENTS", UDim2.fromOffset(880, 580), { icon = "trophy", accent = "Yellow" })
	local tabs = create("Frame", { Size = UDim2.new(1, 0, 0, 46), BackgroundTransparency = 1, Parent = content })
	for i, info in { { "Awards", "AWARDS" }, { "Titles", "TITLES" } } do
		local name = info[1]
		local btn = UIKit.button(tabs, info[2], "PanelLight", UDim2.new(0.5, -6, 1, 0), UDim2.new((i - 1) * 0.5, if i == 1 then 0 else 6, 0, 0), function()
			tab = name
			AchievementsUI.render()
		end, { maxText = 24 })
		btn:SetAttribute("Caption", info[2])
		tabButtons[name] = btn
	end
	list = create("ScrollingFrame", {
		Position = UDim2.fromOffset(0, 56),
		Size = UDim2.new(1, 0, 1, -56),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 8,
		ScrollBarImageColor3 = C.Yellow,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	create("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4), PaddingBottom = UDim.new(0, 8), Parent = list })
	buildPopup()
	State.DataChanged:Connect(function(data)
		checkNewTiers(data)
		if panel.Visible then
			local sig = ""
			for _, track in Config.Achievements do
				local _, reached, claimed = trackState(data, track)
				sig ..= `{reached}:{claimed};`
			end
			sig ..= tab .. (data.title or "")
			if panel:GetAttribute("Sig") ~= sig then
				panel:SetAttribute("Sig", sig)
				AchievementsUI.render()
			end
		end
	end)
end

return AchievementsUI
