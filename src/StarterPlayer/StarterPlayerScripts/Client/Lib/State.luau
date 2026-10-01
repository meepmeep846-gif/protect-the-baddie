-- Client-side mirror of what the server tells us. Controllers read from here and listen to signals.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local State = {
	data = nil,
	squads = {},
	match = nil,
	abilities = nil,
	inMatch = false,
}

State.DataChanged = Util.Signal()
State.SquadsChanged = Util.Signal()
State.MatchChanged = Util.Signal()
State.AbilitiesChanged = Util.Signal()
State.InMatchChanged = Util.Signal()
State.GameOver = Util.Signal()

local player = Players.LocalPlayer

function State.init()
	Net.get("StateUpdate").OnClientEvent:Connect(function(snap)
		State.data = snap
		State.DataChanged:Fire(snap)
	end)
	Net.get("SquadsUpdate").OnClientEvent:Connect(function(list)
		State.squads = list or {}
		State.SquadsChanged:Fire(State.squads)
	end)
	Net.get("MatchUpdate").OnClientEvent:Connect(function(snap)
		State.match = snap
		State.MatchChanged:Fire(snap)
	end)
	Net.get("AbilityState").OnClientEvent:Connect(function(abilities)
		State.abilities = abilities
		State.AbilitiesChanged:Fire(abilities)
	end)
	Net.get("GameOver").OnClientEvent:Connect(function(summary)
		State.GameOver:Fire(summary)
	end)
	State.inMatch = player:GetAttribute("InMatch") == true
	player:GetAttributeChangedSignal("InMatch"):Connect(function()
		State.inMatch = player:GetAttribute("InMatch") == true
		if not State.inMatch then
			State.match = nil
			State.abilities = nil
		end
		State.InMatchChanged:Fire(State.inMatch)
	end)
end

function State.start()
	Net.get("RequestState"):FireServer()
end

function State.mySquad()
	for _, sq in State.squads do
		for _, m in sq.members do
			if m.userId == player.UserId then
				return sq
			end
		end
	end
	return nil
end

function State.hasPass(key)
	return player:GetAttribute("Pass_" .. key) == true
end

return State
