-- Daily login reward with a 7-day streak. Timing is decided with the server clock only.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local PlayerData = require(Systems.PlayerData)
local MapBuilder = require(Systems.MapBuilder)

local Daily = {}

local function onClaim(player)
	if not Guard.allow(player, "ClaimDaily", 1, 2) then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	local now = os.time()
	local last = tonumber(data.daily.last) or 0
	if now - last < Config.Daily.Cooldown then
		return
	end
	local streak = if now - last <= Config.Daily.StreakWindow then (tonumber(data.daily.streak) or 0) + 1 else 1
	local rewards = Config.Daily.Rewards
	local reward = rewards[math.min(streak, #rewards)]
	data.daily = { last = now, streak = streak }
	PlayerData.addCoins(player, reward, false)
	local gems = Config.Daily.Gems[((streak - 1) % #Config.Daily.Gems) + 1] or 0
	if gems > 0 then
		PlayerData.addGems(player, gems, false)
	end
	PlayerData.requestSave(player)
	local extra = if gems > 0 then ` + {gems} gems` else ""
	Net.get("Toast"):FireClient(player, `Day {streak} reward: +{Util.formatNumber(reward)} coins{extra}. Come back tomorrow!`, "Yellow")
	Net.get("FX"):FireClient(player, "Confetti")
end

-- the Sky Runway obby: the chest at the top pays once per day
local function onObbyChest(hit)
	local char = hit and hit.Parent
	local player = char and Players:GetPlayerFromCharacter(char)
	if not player then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	local today = Util.questDay(os.time())
	if (data.obbyDay or 0) == today then
		if Guard.allow(player, "ObbyToast", 0.2, 1) then
			Net.get("Toast"):FireClient(player, "You already looted the sky chest today. Come back tomorrow!", "Cyan")
		end
		return
	end
	data.obbyDay = today
	PlayerData.addCoins(player, Config.Obby.Coins, false)
	PlayerData.addGems(player, Config.Obby.Gems, false)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "ObbyReward", Config.Obby.Coins, Config.Obby.Gems)
	Net.get("FX"):FireAllClients("ServerShout", `{player.DisplayName} conquered the SKY RUNWAY!`, "Cyan")
end

function Daily.init()
	Net.get("ClaimDaily").OnServerEvent:Connect(onClaim)
	local chest = MapBuilder.lobby.obbyChest
	if chest then
		chest.Touched:Connect(onObbyChest)
	end
end

return Daily
