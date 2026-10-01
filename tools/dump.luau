-- tools/dump.luau: export the parts + lights of a model in the place to JSON (for tools/render.py
-- and tools/validate.py).   lune run tools/dump <place> <Full.Path.To.Model> <out.json>
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local serde = require("@lune/serde")
local Env = require("./lib/env")

local game = roblox.deserializePlace(fs.readFile(process.args[1]))
local target = game
for name in string.gmatch(process.args[2], "[^%.]+") do
	target = target:FindFirstChild(name) or error("no " .. name .. " under " .. target:GetFullName())
end

local function get(inst, prop, default)
	local ok, v = pcall(function()
		return inst[prop]
	end)
	if ok and v ~= nil then
		return v
	end
	return default
end

local parts, lights, emitters = {}, {}, {}
for _, d in target:GetDescendants() do
	if d:IsA("BasePart") then
		local cf, s, c = d.CFrame, d.Size, d.Color
		local rx, ry, rz = cf.XVector, cf.YVector, cf.ZVector
		local shape = "Block"
		if d.ClassName == "Part" then
			shape = get(d, "Shape", roblox.Enum.PartType.Block).Name
		elseif d:IsA("WedgePart") then
			shape = "Wedge"
		elseif d:IsA("CornerWedgePart") then
			shape = "CornerWedge"
		end
		table.insert(parts, {
			n = d.Name,
			path = d:GetFullName(),
			shape = shape,
			p = { cf.X, cf.Y, cf.Z },
			r = { rx.X, rx.Y, rx.Z, ry.X, ry.Y, ry.Z, rz.X, rz.Y, rz.Z },
			s = { s.X, s.Y, s.Z },
			c = { c.R, c.G, c.B },
			m = get(d, "Material", roblox.Enum.Material.Plastic).Name,
			t = get(d, "Transparency", 0),
			cc = get(d, "CanCollide", true),
			cq = get(d, "CanQuery", true),
			cg = get(d, "CollisionGroup", "Default"),
			sh = get(d, "CastShadow", true),
			tags = d:GetTags(),
		})
	elseif d:IsA("Light") then
		local parent = d.Parent
		local pos = if parent:IsA("BasePart") then parent.CFrame.Position elseif parent:IsA("Attachment") then parent.WorldPosition else nil
		if pos then
			local c = d.Color
			table.insert(lights, { class = d.ClassName, p = { pos.X, pos.Y, pos.Z }, c = { c.R, c.G, c.B }, range = get(d, "Range", 8), b = get(d, "Brightness", 1), shadows = get(d, "Shadows", false) })
		end
	elseif d:IsA("ParticleEmitter") or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Sparkles") then
		table.insert(emitters, { class = d.ClassName, path = d:GetFullName(), rate = get(d, "Rate", 0) })
	end
end

local attrs = {}
for k, v in target:GetAttributes() do
	if typeof(v) == "Vector3" then
		attrs[k] = { v.X, v.Y, v.Z }
	elseif typeof(v) == "string" or typeof(v) == "number" or typeof(v) == "boolean" then
		attrs[k] = v
	end
end
local lighting = nil
local mapId = target:GetAttribute("MapId")
if mapId then
	local Config = Env.new(game)(game:GetService("ReplicatedStorage").Shared.Config)
	local L = Config.Maps[mapId] and Config.Maps[mapId].Lighting
	if L then
		lighting = {}
		for k, v in L do
			if typeof(v) == "Color3" then
				lighting[k] = { v.R, v.G, v.B }
			elseif typeof(v) == "number" or typeof(v) == "string" or typeof(v) == "boolean" then
				lighting[k] = v
			end
		end
	end
end
fs.writeFile(process.args[3], serde.encode("json", { parts = parts, lights = lights, emitters = emitters, attrs = attrs, lighting = lighting, instances = #target:GetDescendants() }))
print(`dumped {#parts} parts, {#lights} lights, {#emitters} emitters from {target:GetFullName()}`)
