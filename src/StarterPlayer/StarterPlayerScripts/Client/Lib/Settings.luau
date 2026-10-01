-- Settings: the player's preferences (audio, effects, UI size). Applied on the client, saved
-- with the player's data through a validated remote so they follow you between servers.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local State = require(script.Parent.State)
local Sound = require(script.Parent.Sound)

local Settings = {}

-- keep in sync with the server's schema (PlayerData SETTINGS_SCHEMA)
Settings.Defaults = {
	Music = 1, -- 0..1
	Sfx = 1, -- 0..1
	Shake = true, -- camera shake
	Flashes = true, -- full-screen colour flashes
	DamageNumbers = true,
	UIScale = 1, -- 0.85..1.15
}

local values = table.clone(Settings.Defaults)
local loaded = false
local saveToken = 0

Settings.Changed = Util.Signal() -- (key, value)

local appliers = {}

function Settings.get(key)
	local v = values[key]
	if v == nil then
		return Settings.Defaults[key]
	end
	return v
end

local function apply(key)
	local fn = appliers[key]
	if fn then
		fn(Settings.get(key))
	end
end

-- let other modules react to a setting (called right away with the current value)
function Settings.bind(key, fn)
	appliers[key] = fn
	fn(Settings.get(key))
end

local function scheduleSave()
	saveToken += 1
	local token = saveToken
	task.delay(1.5, function()
		if token == saveToken then
			Net.get("SaveSettings"):FireServer(values)
		end
	end)
end

function Settings.set(key, value)
	if Settings.Defaults[key] == nil or typeof(value) ~= typeof(Settings.Defaults[key]) then
		return
	end
	if values[key] == value then
		return
	end
	values[key] = value
	apply(key)
	Settings.Changed:Fire(key, value)
	scheduleSave()
end

function Settings.reset()
	for key, v in Settings.Defaults do
		values[key] = v
		apply(key)
		Settings.Changed:Fire(key, v)
	end
	scheduleSave()
end

function Settings.init()
	Settings.bind("Music", Sound.setMusicVolume)
	Settings.bind("Sfx", Sound.setSfxVolume)
	State.DataChanged:Connect(function(data)
		if loaded or not data then
			return
		end
		loaded = true
		local saved = data.settings
		if type(saved) == "table" then
			for key, def in Settings.Defaults do
				local v = saved[key]
				if typeof(v) == typeof(def) then
					values[key] = v
				end
			end
		end
		for key in Settings.Defaults do
			apply(key)
			Settings.Changed:Fire(key, Settings.get(key))
		end
	end)
end

return Settings
