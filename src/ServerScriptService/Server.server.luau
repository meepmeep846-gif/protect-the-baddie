-- THE server entry point. Every system is a ModuleScript in ./Systems.
-- Two-phase boot: every system's init() runs (in order) before any start() loop begins.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Net"))
Net.init() -- create all RemoteEvents before anything else touches them

local Systems = script:WaitForChild("Systems")

local ORDER = {
	"PlayerData",
	"Progression",
	"MapBuilder",
	"Matches",
	"Monetization",
	"Squads",
	"Combat",
	"Abilities",
	"Arsenal",
	"Crates",
	"Rebirth",
	"Achievements",
	"Shop",
	"Daily",
	"Leaderboard",
	"DevHook",
}

local loaded = {}
for _, name in ORDER do
	local module = Systems:FindFirstChild(name)
	if module then
		loaded[name] = require(module)
	else
		warn("[Server] missing system " .. name)
	end
end

for _, name in ORDER do
	local system = loaded[name]
	if system and typeof(system.init) == "function" then
		local ok, err = pcall(system.init)
		if not ok then
			warn(`[Server] {name}.init failed: {err}`)
		end
	end
end

for _, name in ORDER do
	local system = loaded[name]
	if system and typeof(system.start) == "function" then
		task.spawn(system.start)
	end
end

print("[PTB] Protect the Baddie server ready")
