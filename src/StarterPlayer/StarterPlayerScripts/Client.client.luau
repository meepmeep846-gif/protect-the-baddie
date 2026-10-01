-- THE client entry point. Controllers live in ./Controllers, helpers in ./Lib.
local Lib = script:WaitForChild("Lib")
local Controllers = script:WaitForChild("Controllers")

local State = require(Lib:WaitForChild("State"))
local Settings = require(Lib:WaitForChild("Settings"))

local ORDER = {
	"FXController",
	"Animator",
	"WeaponAnims",
	"WorldLabels",
	"WorldFX",
	"AbilityFX",
	"WeaponController",
	"ShopUI",
	"OutfitUI",
	"AbilitiesUI",
	"CratesUI",
	"RebirthUI",
	"AchievementsUI",
	"SettingsUI",
	"LobbyUI",
	"PromptUI",
	"MatchUI",
	"WeaponBar",
	"Celebrations",
	"AudioController",
	"Cinematics",
}

State.init()
Settings.init()

local loaded = {}
for _, name in ORDER do
	loaded[name] = require(Controllers:WaitForChild(name))
end
for _, name in ORDER do
	local c = loaded[name]
	if typeof(c.init) == "function" then
		local ok, err = pcall(c.init)
		if not ok then
			warn(`[Client] {name}.init failed: {err}`)
		end
	end
end
for _, name in ORDER do
	local c = loaded[name]
	if typeof(c.start) == "function" then
		task.spawn(c.start)
	end
end

State.start()

-- tell the loading screen (ReplicatedFirst) we're good to go once our data has arrived
task.spawn(function()
	local t0 = os.clock()
	while not State.data and os.clock() - t0 < 12 do
		task.wait(0.1)
	end
	game:GetService("Players").LocalPlayer:SetAttribute("PTB_ClientReady", true)
end)
