-- World labels built on the client (zero server cost):
--  * enemy health bars that pop in once an enemy is damaged (keeps the screen clean)
--  * boss nameplates, the Baddie's bar
--  * level / rank / VIP tags over every player, and the gold [VIP] chat tag
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local UIKit = require(script.Parent.Parent.Lib.UIKit)

local WorldLabels = {}
local C = Config.Colors

local function healthColor(frac)
	if frac > 0.6 then
		return C.Green
	elseif frac > 0.3 then
		return C.Yellow
	end
	return C.Red
end

local function makeBar(parent, height, color)
	local back = Instance.new("Frame")
	back.Name = "Bar"
	back.BackgroundColor3 = C.Ink
	back.Size = UDim2.new(1, 0, 0, height)
	back.Position = UDim2.new(0, 0, 1, -height)
	back.Parent = parent
	UIKit.corner(back, height // 2)
	UIKit.stroke(back, 2, C.Ink, true)
	local ghost = Instance.new("Frame")
	ghost.Name = "Ghost"
	ghost.BorderSizePixel = 0
	ghost.Size = UDim2.fromScale(1, 1)
	ghost.BackgroundColor3 = Color3.new(1, 1, 1)
	ghost.Parent = back
	UIKit.corner(ghost, height // 2)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color or C.Green
	fill.ZIndex = 2
	fill.Parent = back
	UIKit.corner(fill, height // 2)
	return back, fill, ghost
end

-- the white "ghost" trails the fill after a short beat; a newer tween on the same property
-- replaces the older one, so rapid hits cost one tween each and no extra threads
local GHOST_INFO = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.3)
local function setBar(fill, ghost, frac)
	fill.Size = UDim2.fromScale(frac, 1)
	TweenService:Create(ghost, GHOST_INFO, { Size = UDim2.fromScale(frac, 1) }):Play()
end

local function attachEnemy(model)
	if not model:IsA("Model") then
		return
	end
	local hum = model:WaitForChild("Humanoid", 5)
	local head = model:FindFirstChild("Head") or model:WaitForChild("HumanoidRootPart", 5)
	if not hum or not head or model:FindFirstChild("HealthBar") then
		return
	end
	local isBoss = model:GetAttribute("IsBoss") == true
	local isElite = model:GetAttribute("Elite") == true
	local family = model:GetAttribute("Family")
	local _, size = model:GetBoundingBox()
	local bb = Instance.new("BillboardGui")
	bb.Name = "HealthBar"
	bb.Adornee = model.PrimaryPart
	bb.Size = if isBoss then UDim2.fromOffset(280, 56) else UDim2.fromOffset(120, 34)
	bb.MaxDistance = if isBoss then 400 else 110
	bb.LightInfluence = 0
	bb.AlwaysOnTop = isBoss
	bb.Enabled = isBoss
	bb.Parent = model
	-- center the label on the model, not the root (flyers, crawlers)
	local cf = model:GetBoundingBox()
	bb.StudsOffsetWorldSpace = Vector3.new(0, cf.Position.Y - model.PrimaryPart.Position.Y + size.Y / 2 + (if isBoss then 3 else 1.2), 0)
	UIKit.text(bb, model:GetAttribute("DisplayName") or model.Name, {
		size = UDim2.new(1, 0, 0.55, 0),
		color = if isBoss then C.Red elseif isElite then Config.Elites.Color else (Config.FamilyColors[family] or C.White),
		strokeSize = 2,
		font = if isBoss or isElite then UIKit.TitleFont else UIKit.Font,
	})
	if isElite then
		-- elites always show their bar (and read from further away): they drop gems
		bb.Enabled = true
		bb.MaxDistance = 180
	end
	local _, fill, ghost = makeBar(bb, if isBoss then 18 else 9, if isBoss then C.Red else C.Green)
	local shown = isBoss or isElite
	local function update()
		local frac = math.clamp(hum.Health / math.max(1, hum.MaxHealth), 0, 1)
		setBar(fill, ghost, frac)
		if not isBoss then
			fill.BackgroundColor3 = healthColor(frac)
		end
		if hum.Health <= 0 then
			bb.Enabled = false
		elseif not shown and frac < 0.999 then
			shown = true
			bb.Enabled = true
			bb.Size = UDim2.fromOffset(160, 46)
			UIKit.tween(bb, 0.2, { Size = UDim2.fromOffset(120, 34) }, Enum.EasingStyle.Back)
		end
	end
	hum.HealthChanged:Connect(update)
	update()
end

local function attachBaddie(model)
	local head = model:WaitForChild("Head", 5)
	if not head or model:FindFirstChild("HealthBar") then
		return
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "HealthBar"
	bb.Adornee = head
	bb.Size = UDim2.fromOffset(240, 62)
	bb.StudsOffsetWorldSpace = Vector3.new(0, 4.4, 0)
	bb.MaxDistance = 300
	bb.LightInfluence = 0
	bb.AlwaysOnTop = true
	bb.Parent = model
	UIKit.title(bb, "THE BADDIE", { size = UDim2.new(1, 0, 0.55, 0), color = C.Pink, strokeSize = 3 })
	local _, fill, ghost = makeBar(bb, 16, C.Pink)
	local lastHp = model:GetAttribute("Health") or 1
	local function update()
		local hp = model:GetAttribute("Health") or 0
		local max = model:GetAttribute("MaxHealth") or 1
		local frac = math.clamp(hp / math.max(1, max), 0, 1)
		setBar(fill, ghost, frac)
		fill.BackgroundColor3 = if frac < 0.3 then C.Red else C.Pink
		if hp < lastHp then
			bb.Size = UDim2.fromOffset(264, 68)
			UIKit.tween(bb, 0.2, { Size = UDim2.fromOffset(240, 62) })
		end
		lastHp = hp
	end
	model:GetAttributeChangedSignal("Health"):Connect(update)
	model:GetAttributeChangedSignal("MaxHealth"):Connect(update)
	update()
end

----------------------------------------------------------------------
-- player tags: [Lv 12] SLAYER  (+ crown for VIP)
----------------------------------------------------------------------
local function tagCharacter(p, character)
	local head = character:WaitForChild("Head", 10)
	if not head then
		return
	end
	local old = head:FindFirstChild("RankTag")
	if old then
		old:Destroy()
	end
	local bb = Instance.new("BillboardGui")
	bb.Name = "RankTag"
	bb.Adornee = head
	bb.Size = UDim2.fromOffset(220, 58)
	bb.StudsOffset = Vector3.new(0, 3.2, 0)
	bb.MaxDistance = 70
	bb.LightInfluence = 0
	bb.Parent = head
	local titleLabel = UIKit.title(bb, "", { size = UDim2.new(1, 0, 0, 22), color = C.Yellow, strokeSize = 2, maxSize = 20 })
	local row = Instance.new("Frame")
	row.BackgroundTransparency = 1
	row.Position = UDim2.fromOffset(0, 22)
	row.Size = UDim2.new(1, 0, 0, 34)
	row.Parent = bb
	Instance.new("UIListLayout", row).FillDirection = Enum.FillDirection.Horizontal
	local layout = row:FindFirstChildOfClass("UIListLayout")
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	local crown = UIKit.icon(row, "crown", 24, nil, { order = 0 })
	local pill = Instance.new("Frame")
	pill.Size = UDim2.fromOffset(52, 24)
	pill.BackgroundColor3 = C.Ink
	pill.LayoutOrder = 1
	pill.Parent = row
	UIKit.corner(pill, 12)
	local pillStroke = UIKit.stroke(pill, 2, C.Gray, true)
	local lv = UIKit.title(pill, "Lv 1", { size = UDim2.new(1, -8, 1, -4), pos = UDim2.fromOffset(4, 2), strokeSize = 1.5 })
	local rank = UIKit.title(row, "ROOKIE", { size = UDim2.fromOffset(120, 26), order = 2, alignX = Enum.TextXAlignment.Left, strokeSize = 2 })
	local reb = Instance.new("Frame")
	reb.Size = UDim2.fromOffset(40, 24)
	reb.BackgroundColor3 = C.Orange
	reb.LayoutOrder = -1
	reb.Parent = row
	UIKit.corner(reb, 12)
	UIKit.stroke(reb, 2, C.Ink, true)
	local rebLabel = UIKit.title(reb, "R1", { size = UDim2.new(1, -6, 1, -4), pos = UDim2.fromOffset(3, 2), strokeSize = 1.5 })
	local function update()
		local level = p:GetAttribute("Level") or 1
		local r = Util.rankFor(level, Config.Ranks)
		lv.Text = "Lv " .. tostring(level)
		rank.Text = r.Name
		rank.TextColor3 = r.Color
		pillStroke.Color = r.Color
		crown.Visible = p:GetAttribute("Pass_VIP") == true
		local rebirths = p:GetAttribute("Rebirths") or 0
		reb.Visible = rebirths > 0
		rebLabel.Text = "R" .. tostring(rebirths)
		local title = p:GetAttribute("Title")
		titleLabel.Text = if title then string.upper(title) else ""
		-- your own tag would sit right on your crosshair; everyone else sees it
		bb.Enabled = p:GetAttribute("Level") ~= nil and p ~= Players.LocalPlayer
	end
	-- these live on the Player, which outlives the character: disconnect them with the tag,
	-- or every respawn would leave four more listeners behind
	local conns = {}
	for _, attr in { "Level", "Pass_VIP", "Rebirths", "Title" } do
		table.insert(conns, p:GetAttributeChangedSignal(attr):Connect(update))
	end
	local function cleanup()
		for _, c in conns do
			c:Disconnect()
		end
		table.clear(conns)
	end
	bb.Destroying:Connect(cleanup)
	table.insert(
		conns,
		character.AncestryChanged:Connect(function()
			if not character:IsDescendantOf(game) then
				cleanup()
			end
		end)
	)
	update()
end

local function hookPlayer(p)
	p.CharacterAdded:Connect(function(ch)
		task.spawn(tagCharacter, p, ch)
	end)
	if p.Character then
		task.spawn(tagCharacter, p, p.Character)
	end
end

function WorldLabels.init()
	for _, m in CollectionService:GetTagged("Enemy") do
		task.spawn(attachEnemy, m)
	end
	CollectionService:GetInstanceAddedSignal("Enemy"):Connect(function(m)
		task.spawn(attachEnemy, m)
	end)
	for _, m in CollectionService:GetTagged("Baddie") do
		task.spawn(attachBaddie, m)
	end
	CollectionService:GetInstanceAddedSignal("Baddie"):Connect(function(m)
		task.spawn(attachBaddie, m)
	end)
	for _, p in Players:GetPlayers() do
		hookPlayer(p)
	end
	Players.PlayerAdded:Connect(hookPlayer)

	-- [VIP] chat tag
	TextChatService.OnIncomingMessage = function(message)
		local source = message.TextSource
		if not source then
			return nil
		end
		local p = Players:GetPlayerByUserId(source.UserId)
		if not p then
			return nil
		end
		local level = p:GetAttribute("Level")
		local prefix = ""
		if p:GetAttribute("Pass_VIP") then
			prefix = "<font color='#FFD23F'>[VIP]</font> "
		end
		local rebirths = p:GetAttribute("Rebirths") or 0
		if rebirths > 0 then
			prefix ..= string.format("<font color='#FF8C28'>[R%d]</font> ", rebirths)
		end
		if level then
			local r = Util.rankFor(level, Config.Ranks)
			prefix ..= string.format("<font color='#%s'>[%d]</font> ", r.Color:ToHex(), level)
		end
		if prefix == "" then
			return nil
		end
		local props = Instance.new("TextChatMessageProperties")
		props.PrefixText = prefix .. message.PrefixText
		return props
	end
end

return WorldLabels
