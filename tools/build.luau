-- tools/build.luau: the place-file pipeline (run from the repo root with Lune 0.10.5+).
--   lune run tools/build extract           write every script's Source to src/
--   lune run tools/build sync              copy src/ back into the place + re-bake the World
--   lune run tools/build bake              only re-bake Workspace.World from the builder code
-- Baking runs the real MapBuilder.init() so the World you see in Studio's edit mode matches
-- what the server builds at runtime.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local luau = require("@lune/luau")
local Env = require("./lib/env")

local PLACE = "badie.rblx.rbxl"
local SRC = "src"

local function scriptPath(inst)
	local p = SRC .. "/" .. string.gsub(inst:GetFullName(), "%.", "/")
	if inst.ClassName == "Script" then
		return p .. ".server.luau"
	elseif inst.ClassName == "LocalScript" then
		return p .. ".client.luau"
	end
	return p .. ".luau"
end

local function scripts(game)
	local out = {}
	for _, d in game:GetDescendants() do
		if d:IsA("LuaSourceContainer") then
			table.insert(out, d)
		end
	end
	return out
end

local function extract(game)
	if fs.isDir(SRC) then
		fs.removeDir(SRC)
	end
	for _, s in scripts(game) do
		local p = scriptPath(s)
		fs.writeDir(string.match(p, "^(.*)/[^/]*$"))
		fs.writeFile(p, s.Source)
	end
	print("extracted " .. #scripts(game) .. " scripts to " .. SRC)
end

local function sync(game)
	local changed = 0
	local known = {}
	for _, s in scripts(game) do
		local p = scriptPath(s)
		known[p] = true
		if fs.isFile(p) then
			local src = fs.readFile(p)
			-- compile every script so syntax errors never reach the place file
			local ok, err = pcall(luau.compile, src)
			if not ok then
				error("syntax error in " .. p .. ": " .. tostring(err))
			end
			if src ~= s.Source then
				s.Source = src
				changed += 1
				print("  updated " .. s:GetFullName())
			end
		end
	end
	local function walk(dir)
		for _, name in fs.readDir(dir) do
			local p = dir .. "/" .. name
			if fs.isDir(p) then
				walk(p)
			elseif not known[p] then
				error("src file has no matching script in the place: " .. p)
			end
		end
	end
	walk(SRC)
	print("synced " .. changed .. " script(s)")
end

-- Runs MapBuilder.init() inside a throwaway copy of the place, then transplants only
-- World.Arenas into the real place (the saved Lobby keeps any hand edits made in Studio).
local function bake(game)
	local sandbox = roblox.deserializePlace(roblox.serializePlace(game))
	local requireModule = Env.new(sandbox)
	local MapBuilder = requireModule(sandbox:GetService("ServerScriptService").Server.Systems.MapBuilder)
	local sws = sandbox:GetService("Workspace")
	local old = sws:FindFirstChild("World")
	if old then
		old:Destroy()
	end
	math.randomseed(1)
	MapBuilder.init()
	local built = sws:FindFirstChild("World")
	assert(built and built:FindFirstChild("Arenas"), "MapBuilder.init() did not build World.Arenas")
	Env.normalize(built)

	local ws = game:GetService("Workspace")
	local world = ws:FindFirstChild("World")
	if not world then
		world = roblox.Instance.new("Folder")
		world.Name = "World"
		world.Parent = ws
	end
	local oldArenas = world:FindFirstChild("Arenas")
	if oldArenas then
		oldArenas:Destroy()
	end
	built.Arenas.Parent = world
	print("baked World.Arenas: " .. #world.Arenas:GetDescendants() .. " instances")
	return MapBuilder, sandbox
end

local cmd = process.args[1] or "bake"
local game = roblox.deserializePlace(fs.readFile(PLACE))
if cmd == "extract" then
	extract(game)
	return
elseif cmd == "sync" then
	sync(game)
	bake(game)
elseif cmd == "bake" then
	bake(game)
else
	error("unknown command " .. cmd)
end
fs.writeFile(PLACE, roblox.serializePlace(game))
print("wrote " .. PLACE)
