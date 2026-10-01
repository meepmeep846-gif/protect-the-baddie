-- MapBuilder: builds the world at server start (BADDIE PLAZA lobby + N arena slots + lighting)
-- and re-dresses an arena slot as the leader's chosen map right before a match starts.
-- The actual building lives in Lib/LobbyBuilder and Lib/ArenaBuilder.
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)

local Lib = script.Parent.Parent.Lib
local LobbyBuilder = require(Lib.LobbyBuilder)
local ArenaBuilder = require(Lib.ArenaBuilder)

local MapBuilder = {}
MapBuilder.lobby = {}
MapBuilder.arenas = {}

local V = Vector3.new
local rgb = Color3.fromRGB
local arenasFolder = nil

function MapBuilder.placeBaddie(model, groundCFrame, scale)
	model:PivotTo(groundCFrame * CFrame.new(0, 0.1 * scale, 0))
end

-- rebuild an arena slot as another map (keeps the same table so matches can hold on to it)
function MapBuilder.prepareArena(arena, mapId)
	-- Keep the existing arena layout; do not rebuild when a match starts.
	return
end

----------------------------------------------------------------------
-- LIGHTING
----------------------------------------------------------------------
local function setupLighting()
	for _, child in Lighting:GetChildren() do
		if child:IsA("PostEffect") or child:IsA("Atmosphere") or child:IsA("Sky") then
			child:Destroy()
		end
	end
	Lighting.ClockTime = 15.3
	Lighting.Brightness = 2.3
	Lighting.Ambient = rgb(95, 75, 120)
	Lighting.OutdoorAmbient = rgb(155, 135, 175)
	Lighting.EnvironmentDiffuseScale = 0.6
	Lighting.EnvironmentSpecularScale = 0.6
	Lighting.GlobalShadows = true

	local sky = Instance.new("Sky")
	sky.Parent = Lighting
	local atmo = Instance.new("Atmosphere")
	atmo.Density = 0.28
	atmo.Offset = 0.1
	atmo.Color = rgb(255, 210, 235)
	atmo.Decay = rgb(140, 90, 190)
	atmo.Glare = 0.3
	atmo.Haze = 1.4
	atmo.Parent = Lighting
	local bloom = Instance.new("BloomEffect")
	bloom.Intensity = 0.7
	bloom.Size = 28
	bloom.Threshold = 1.4
	bloom.Parent = Lighting
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Saturation = 0.18
	cc.Contrast = 0.08
	cc.Brightness = 0.02
	cc.Parent = Lighting
	local rays = Instance.new("SunRaysEffect")
	rays.Intensity = 0.06
	rays.Spread = 0.8
	rays.Parent = Lighting
end

function MapBuilder.init()
	setupLighting()
	local old = workspace:FindFirstChild("World")
	if old then
		old:Destroy()
	end
	-- remove the default baseplate/spawn if someone pasted this into a fresh place
	for _, name in { "Baseplate", "SpawnLocation" } do
		local p = workspace:FindFirstChild(name)
		if p then
			p:Destroy()
		end
	end
	local world = Instance.new("Folder")
	world.Name = "World"
	world.Parent = workspace
	MapBuilder.lobby = LobbyBuilder.build(world)
	arenasFolder = Instance.new("Folder")
	arenasFolder.Name = "Arenas"
	arenasFolder.Parent = world
	for i = 1, Config.ArenaCount do
		local origin = V((i - (Config.ArenaCount + 1) / 2) * 520, 0, 900)
		local arena = ArenaBuilder.build(arenasFolder, i, origin, Config.DefaultMap)
		arena.busy = false
		table.insert(MapBuilder.arenas, arena)
	end
end

return MapBuilder
