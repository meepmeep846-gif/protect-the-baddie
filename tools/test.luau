-- tools/test.luau: map-loading regression tests (run from the repo root: lune run tools/test)
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Env = require("./lib/env")
local game = roblox.deserializePlace(fs.readFile("badie.rblx.rbxl"))
local req = Env.new(game)
local MB = req(game.ServerScriptService.Server.Systems.MapBuilder)
game.Workspace.World:Destroy()
MB.init()
MB.init() -- second call must be a no-op
assert(#MB.arenas == 5, "expected 5 arenas, got " .. #MB.arenas)
local seen = {}
for i, a in MB.arenas do
	seen[a.mapId] = true
	assert(a.model.Parent ~= nil)
end
local count = 0
for _ in seen do count += 1 end
assert(count == 5, "each slot should start as a different map")
local a = MB.arenas[1]
local model, enemies = a.model, a.enemiesFolder
local before = #model:GetChildren()
for _, id in { "LavaRave", "HauntedProm", "GlamMall", "BeachParty", "NeonPark" } do
	MB.prepareArena(a, id)
	assert(a.mapId == id and model:GetAttribute("MapId") == id)
	assert(a.model == model and a.enemiesFolder == enemies and enemies.Parent == model)
	print(id, #model:GetChildren(), #a.gates, #a.spawns)
end
assert(#model:GetChildren() == before, "rebuild back to the first map should give the same part count")
local busy = MB.arenas[2]; busy.busy = true
local f = MB.findArena(busy.mapId)
assert(f ~= busy, "findArena must skip busy arenas")
print("findArena for busy map ->", f.mapId)
-- the systems that use the arenas must load (requires + module-level code)
for _, name in { "Matches", "Squads", "Abilities" } do
	local ok, err = pcall(req, game.ServerScriptService.Server.Systems[name])
	assert(ok, name .. " failed to load: " .. tostring(err))
end
print("OK")
