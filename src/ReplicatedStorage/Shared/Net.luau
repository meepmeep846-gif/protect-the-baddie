-- All RemoteEvents in one list. The SERVER creates them (Net.init); clients only wait for them.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Net = {}

Net.Names = {
	-- client -> server
	"RequestState",
	"SquadCreate",
	"SquadJoin",
	"SquadLeave",
	"SquadStart",
	"SquadQuickPlay",
	"Fire",
	"UseAbility",
	"BuyWeapon",
	"BuyUpgrade",
	"ClaimDaily",
	"ClaimQuest",
	"RedeemCode",
	"BuyOutfit",
	"EquipOutfit",
	"PlayAgain",
	"BackToLobby",
	"SquadSettings",
	"UpgradeWeapon",
	"EvolveWeapon",
	"BuyAbility",
	"UpgradeAbility",
	"SetLoadout",
	"OpenCrate",
	"EquipCosmetic",
	"Rebirth",
	"BuyPerk",
	"ClaimAchievement",
	"EquipTitle",
	"ClaimWeekly",
	"SaveSettings",
	-- server -> client
	"StateUpdate",
	"SquadsUpdate",
	"MatchUpdate",
	"AbilityState",
	"Announce",
	"GameOver",
	"Toast",
	"FX",
}

local folder = nil

function Net.init()
	assert(RunService:IsServer(), "Net.init is server-only")
	if folder then
		return
	end
	local existing = ReplicatedStorage:FindFirstChild("Remotes")
	if existing then
		existing:Destroy()
	end
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
	for _, name in Net.Names do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
	end
	folder.Parent = ReplicatedStorage
end

function Net.get(name)
	if not folder then
		if RunService:IsServer() then
			error("Net.init() must run before Net.get on the server")
		end
		folder = ReplicatedStorage:WaitForChild("Remotes")
	end
	local remote = folder:FindFirstChild(name) or folder:WaitForChild(name, 10)
	assert(remote, "Unknown remote: " .. tostring(name))
	return remote
end

return Net
