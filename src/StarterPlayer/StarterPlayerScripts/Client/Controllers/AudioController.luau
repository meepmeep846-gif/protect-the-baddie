-- AudioController: picks the music for what's happening (lobby / battle / boss) and crossfades.
local Lib = script.Parent.Parent.Lib
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local AudioController = {}

local over = false

local function pick()
	if State.inMatch then
		local m = State.match
		if over or (m and m.state == "Over") then
			return nil
		end
		if m and m.boss then
			return "Boss"
		end
		return "Battle"
	end
	return "Lobby"
end

local function refresh()
	local want = pick()
	if Sound.musicName() ~= want then
		Sound.music(want)
	end
end

function AudioController.init()
	State.InMatchChanged:Connect(function()
		over = false
		refresh()
	end)
	State.MatchChanged:Connect(refresh)
	State.GameOver:Connect(function()
		over = true
		refresh()
	end)
end

function AudioController.start()
	task.wait(1)
	refresh()
end

return AudioController
