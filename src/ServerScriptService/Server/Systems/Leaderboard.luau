-- Global leaderboards (Best Wave, Endless record, Total Kills, Rebirths) on the four lobby boards.
-- Uses OrderedDataStores; falls back to "players in this server" if DataStores are unavailable (Studio).
local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)

local Systems = script.Parent
local PlayerData = require(Systems.PlayerData)
local MapBuilder = require(Systems.MapBuilder)

local Leaderboard = {}

local REFRESH = 60
local BOARDS = {
	BestWave = { store = "PTB_BestWave_v1", field = "bestWave" },
	Kills = { store = "PTB_TotalKills_v1", field = "totalKills" },
	Endless = { store = "PTB_BestEndless_v1", field = "bestEndless" },
	Rebirths = { store = "PTB_Rebirths_v1", field = "rebirths" },
}

local stores = {}
local posted = {} -- [key] = { [userId] = value }
local nameCache = {}

local function nameFor(userId)
	if nameCache[userId] then
		return nameCache[userId]
	end
	local p = Players:GetPlayerByUserId(userId)
	if p then
		nameCache[userId] = p.DisplayName
		return p.DisplayName
	end
	local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
	nameCache[userId] = if ok then name else "Player"
	return nameCache[userId]
end

local function postPlayer(player)
	local data = PlayerData.get(player)
	if not data then
		return
	end
	for key, info in BOARDS do
		local store = stores[key]
		local value = math.floor(tonumber(data[info.field]) or 0)
		posted[key] = posted[key] or {}
		if store and value > 0 and posted[key][player.UserId] ~= value then
			local ok = pcall(function()
				store:SetAsync(tostring(player.UserId), value)
			end)
			if ok then
				posted[key][player.UserId] = value
			end
		end
	end
end

local function render(key, rows)
	local list = MapBuilder.lobby.boards and MapBuilder.lobby.boards[key]
	if not list then
		return
	end
	for _, child in list:GetChildren() do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end
	local medal = { "#1", "#2", "#3" }
	for i, row in rows do
		local frame = Instance.new("Frame")
		frame.LayoutOrder = i
		frame.Size = UDim2.new(1, 0, 0, 52)
		frame.BackgroundColor3 = if i % 2 == 0 then Config.Colors.Panel else Config.Colors.PanelLight
		frame.BackgroundTransparency = 0.1
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = frame
		local rank = Instance.new("TextLabel")
		rank.BackgroundTransparency = 1
		rank.Size = UDim2.new(0, 70, 1, 0)
		rank.Font = Enum.Font.FredokaOne
		rank.TextScaled = true
		rank.TextColor3 = Config.Colors.Yellow
		rank.Text = medal[i] or ("#" .. i)
		rank.TextColor3 = ({ Color3.fromRGB(255, 210, 63), Color3.fromRGB(220, 225, 240), Color3.fromRGB(230, 150, 90) })[i] or Config.Colors.Gray
		rank.Parent = frame
		local name = rank:Clone()
		name.Position = UDim2.fromOffset(76, 0)
		name.Size = UDim2.new(1, -220, 1, 0)
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextColor3 = Config.Colors.White
		name.Text = row.name
		name.Parent = frame
		local value = rank:Clone()
		value.Position = UDim2.new(1, -140, 0, 0)
		value.Size = UDim2.new(0, 130, 1, 0)
		value.TextXAlignment = Enum.TextXAlignment.Right
		value.TextColor3 = Config.Colors.Cyan
		value.Text = Util.formatNumber(row.value)
		value.Parent = frame
		frame.Parent = list
	end
	if #rows == 0 then
		local frame = Instance.new("Frame")
		frame.BackgroundTransparency = 1
		frame.Size = UDim2.new(1, 0, 0, 60)
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency = 1
		l.Size = UDim2.fromScale(1, 1)
		l.Font = Enum.Font.FredokaOne
		l.TextScaled = true
		l.TextColor3 = Config.Colors.Gray
		l.Text = "Be the first on the board!"
		l.Parent = frame
		frame.Parent = list
	end
end

local function localRows(field)
	local rows = {}
	for _, p in Players:GetPlayers() do
		local d = PlayerData.get(p)
		if d and (tonumber(d[field]) or 0) > 0 then
			table.insert(rows, { name = p.DisplayName, value = d[field] })
		end
	end
	table.sort(rows, function(a, b)
		return a.value > b.value
	end)
	while #rows > 10 do
		table.remove(rows)
	end
	return rows
end

local function refresh()
	for key, info in BOARDS do
		local rows = nil
		local store = stores[key]
		if store then
			local ok, pages = pcall(function()
				return store:GetSortedAsync(false, 10)
			end)
			if ok and pages then
				rows = {}
				for _, entry in pages:GetCurrentPage() do
					local userId = tonumber(entry.key)
					if userId then
						table.insert(rows, { name = nameFor(userId), value = entry.value })
					end
				end
			end
		end
		render(key, rows or localRows(info.field))
	end
end

function Leaderboard.init()
	for key, info in BOARDS do
		local ok, store = pcall(function()
			return DataStoreService:GetOrderedDataStore(info.store)
		end)
		if ok then
			stores[key] = store
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		-- runs before PlayerData drops the profile (it's kept until the final save finishes)
		postPlayer(player)
	end)
end

function Leaderboard.start()
	task.wait(5)
	while true do
		for _, p in Players:GetPlayers() do
			postPlayer(p)
		end
		refresh()
		task.wait(REFRESH)
	end
end

return Leaderboard
