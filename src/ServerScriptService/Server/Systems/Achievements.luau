-- Achievements: 24 tracks, 100+ tiers. Progress is read straight from the player's stats, so
-- nothing extra needs tracking; claiming a reached tier pays gems and may grant a TITLE.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local PlayerData = require(Systems.PlayerData)

local Achievements = {}

local trackById = {}

local function onClaim(player, trackId)
	if not Guard.allow(player, "ClaimAchievement", 4, 8) then
		return
	end
	if typeof(trackId) ~= "string" then
		return
	end
	local track = trackById[trackId]
	local data = PlayerData.get(player)
	if not track or not data then
		return
	end
	local claimed = data.achievements[trackId] or 0
	local reached = Util.tiersReached(track, Util.statValue(data, track.Stat))
	if claimed >= reached then
		return
	end
	local tier = claimed + 1
	data.achievements[trackId] = tier
	local gems = Config.AchievementGems[math.min(tier, #Config.AchievementGems)]
	PlayerData.addGems(player, gems, false)
	local title = track.Titles and track.Titles[tier]
	if title then
		data.titles[title] = true
	end
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
	Net.get("FX"):FireClient(player, "AchievementClaimed", trackId, tier, gems, title)
end

local function onEquipTitle(player, title)
	if not Guard.allow(player, "EquipTitle", 3, 5) then
		return
	end
	if typeof(title) ~= "string" or #title > 40 then
		return
	end
	local data = PlayerData.get(player)
	if not data then
		return
	end
	if title ~= "" and not data.titles[title] then
		return
	end
	data.title = title
	PlayerData.markDirty(player)
	PlayerData.requestSave(player)
end

function Achievements.init()
	for _, track in Config.Achievements do
		trackById[track.Id] = track
	end
	Net.get("ClaimAchievement").OnServerEvent:Connect(onClaim)
	Net.get("EquipTitle").OnServerEvent:Connect(onEquipTitle)
end

return Achievements
