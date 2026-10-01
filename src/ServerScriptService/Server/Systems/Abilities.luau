-- Abilities: the 12 loadout powers (3 per player on Q / E / R), all resolved on the server.
-- The client sends "slot 2, aiming at P"; the server checks the slot, cooldown / charge and range,
-- applies the effect and tells the squad ("Ability" FX) so every client plays the caster's
-- animation, VFX and sounds.
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Models = require(Shared.Models)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local Matches = require(Systems.Matches)
local PlayerData = require(Systems.PlayerData)
local Progression = require(Systems.Progression)

local Abilities = {}

local V = Vector3.new

local function now()
	return os.clock()
end

local function toast(player, msg, color)
	Net.get("Toast"):FireClient(player, msg, color or "White")
end

local function flatUnit(v, fallback)
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 0.05 then
		return fallback
	end
	return f.Unit
end

local function enemiesOnSegment(match, a, b, radius)
	local ab = b - a
	local len2 = ab:Dot(ab)
	local out = {}
	for _, e in Matches.enemiesNear(match, (a + b) / 2, math.sqrt(len2) / 2 + radius + 2) do
		local p = Matches.enemyCenter(e)
		local t = if len2 > 0 then math.clamp((p - a):Dot(ab) / len2, 0, 1) else 0
		if (Util.flat(p - (a + ab * t))).Magnitude <= radius + e.hitRadius then
			table.insert(out, e)
		end
	end
	return out
end

local function ground(match, pos)
	return Vector3.new(pos.X, match.arena.origin.Y, pos.Z)
end

-- keep targeted abilities inside their range and inside the arena
local function clampAim(match, root, aimPos, range)
	local from = root.Position
	local delta = Util.flat(aimPos - from)
	if delta.Magnitude > range then
		delta = delta.Unit * range
	end
	local spot = ground(match, from + delta)
	local fromCenter = Util.flat(spot - match.arena.origin)
	local maxR = (match.arena.radius or 98) - 8
	if fromCenter.Magnitude > maxR then
		spot = match.arena.origin + fromCenter.Unit * maxR
	end
	return spot
end

local function anchoredPart(parent, name, size, cf, color, material, shape)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if shape then
		p.Shape = shape
	end
	p.Parent = parent
	return p
end

----------------------------------------------------------------------
-- the abilities. ctx = { player, match, st, def, root, aim, serverNow, mult }
-- return false to cancel (no cooldown spent)
----------------------------------------------------------------------
local HANDLERS = {}

HANDLERS.Heal = function(ctx)
	if not Matches.healBaddie(ctx.match, ctx.def.Amount) then
		toast(ctx.player, "She's already flawless.", "Pink")
		return false
	end
	Matches.announce(ctx.match, `{ctx.player.DisplayName} healed the Baddie!`, "Pink", false)
	Progression.progress(ctx.player, "Heal", 1)
	local data = PlayerData.get(ctx.player)
	if data then
		data.stats.heals = (data.stats.heals or 0) + 1
	end
	return { to = ctx.match.arena.origin + V(0, 5, 0) }
end

HANDLERS.Shockwave = function(ctx)
	local def, root = ctx.def, ctx.root
	local damage = def.Damage * ctx.mult
	for _, e in Matches.enemiesNear(ctx.match, root.Position, def.Radius) do
		Matches.damageEnemy(ctx.match, e, damage, ctx.player, {})
		if not e.boss and e.hum.Health > 0 then
			local away = flatUnit(e.root.Position - root.Position, V(0, 0, 1))
			e.root.AssemblyLinearVelocity = away * 70 + V(0, 35, 0)
		end
	end
	return { pos = root.Position, radius = def.Radius }
end

HANDLERS.Nuke = function(ctx)
	local def, match = ctx.def, ctx.match
	local damage = def.Damage * ctx.mult
	Matches.fireMatch(match, "FX", "Nuke", match.arena.origin)
	Matches.announce(match, `{ctx.player.DisplayName} DROPPED A BRAINROT NUKE!`, "Yellow", true)
	for _, e in Matches.allEnemies(match) do
		local amount = if e.boss then math.max(damage, e.hum.MaxHealth * def.BossFraction) else damage
		Matches.damageEnemy(match, e, amount, ctx.player, { noNumber = true })
	end
	return { pos = match.arena.origin }
end

HANDLERS.Dash = function(ctx)
	local def, root = ctx.def, ctx.root
	local dir = flatUnit(ctx.aim - root.Position, flatUnit(root.CFrame.LookVector, V(0, 0, -1)))
	local from = root.Position
	local to = from + dir * def.Distance
	local damage = def.Damage * ctx.mult
	for _, e in enemiesOnSegment(ctx.match, from, to, def.Width) do
		Matches.damageEnemy(ctx.match, e, damage, ctx.player, { canCrit = true })
	end
	return { from = from, to = to }
end

HANDLERS.GlitterBomb = function(ctx)
	local def, match, root = ctx.def, ctx.match, ctx.root
	local target = clampAim(match, root, ctx.aim, def.Range)
	local from = root.Position + V(0, 2, 0)
	local flight = math.clamp((target - from).Magnitude / 45, 0.35, 0.9)
	local damage = def.Damage * ctx.mult
	local player = ctx.player
	task.delay(flight, function()
		if not match.alive or match.state == "Over" then
			return
		end
		for _, e in Matches.enemiesNear(match, target, def.Radius) do
			Matches.damageEnemy(match, e, damage, player, { canCrit = true, slow = def.Slow })
		end
	end)
	return { from = from, to = target, flight = flight, radius = def.Radius }
end

HANDLERS.Freeze = function(ctx)
	local def, root = ctx.def, ctx.root
	local damage = def.Damage * ctx.mult
	local t = now()
	for _, e in Matches.enemiesNear(ctx.match, root.Position, def.Radius) do
		Matches.damageEnemy(ctx.match, e, damage, ctx.player, {})
		e.frozenUntil = math.max(e.frozenUntil or 0, t + (if e.boss then def.Duration * 0.4 else def.Duration))
	end
	return { pos = root.Position, radius = def.Radius, duration = def.Duration }
end

HANDLERS.Shield = function(ctx)
	local def, match = ctx.def, ctx.match
	match.shieldUntil = now() + def.Duration
	if match.baddieModel then
		match.baddieModel:SetAttribute("ShieldUntil", ctx.serverNow + def.Duration)
	end
	Matches.announce(match, `{ctx.player.DisplayName}: BUBBLE SHIELD UP!`, "Cyan", false)
	return { pos = match.arena.origin, duration = def.Duration }
end

HANDLERS.Hype = function(ctx)
	local def, st = ctx.def, ctx.st
	st.hypeUntil = now() + def.Duration
	st.hypeServerUntil = ctx.serverNow + def.Duration
	st.hypeDamage = def.Damage / 100
	st.hypeFireRate = def.FireRate / 100
	ctx.player:SetAttribute("HypeUntil", ctx.serverNow + def.Duration)
	return { duration = def.Duration }
end

HANDLERS.Turret = function(ctx)
	local def, match, root, player = ctx.def, ctx.match, ctx.root, ctx.player
	local spot = clampAim(match, root, ctx.aim, 30)
	local model = Instance.new("Model")
	model.Name = "DiscoTurret"
	local purple = Config.Colors.Purple
	anchoredPart(model, "Base", V(0.6, 5, 5), CFrame.new(spot + V(0, 0.3, 0)) * CFrame.Angles(0, 0, math.rad(90)), Color3.fromRGB(40, 30, 60), Enum.Material.Metal, Enum.PartType.Cylinder)
	anchoredPart(model, "Ring", V(0.3, 5.4, 5.4), CFrame.new(spot + V(0, 0.65, 0)) * CFrame.Angles(0, 0, math.rad(90)), purple, Enum.Material.Neon, Enum.PartType.Cylinder)
	for i = 0, 2 do
		local a = i / 3 * math.pi * 2
		local foot = spot + V(math.cos(a) * 1.8, 0.3, math.sin(a) * 1.8)
		local top = spot + V(0, 4.2, 0)
		local len = (top - foot).Magnitude
		anchoredPart(model, "Leg", V(0.35, 0.35, len), CFrame.lookAt(foot, top) * CFrame.new(0, 0, -len / 2), Color3.fromRGB(60, 50, 80), Enum.Material.Metal)
	end
	local ball = anchoredPart(model, "Ball", V(2.6, 2.6, 2.6), CFrame.new(spot + V(0, 5.4, 0)), Color3.fromRGB(230, 230, 255), Enum.Material.Glass, Enum.PartType.Ball)
	ball.Reflectance = 0.5
	local light = Instance.new("PointLight")
	light.Color = Config.Colors.Pink
	light.Range = 16
	light.Brightness = 2
	light.Parent = ball
	model.PrimaryPart = ball
	ball:SetAttribute("SpinSpeed", 3)
	CollectionService:AddTag(ball, "Spin") -- the client spins the disco ball
	model:SetAttribute("Owner", player.UserId)
	model:SetAttribute("Until", ctx.serverNow + def.Duration)
	model.Parent = match.propsFolder
	local damage = def.Damage * ctx.mult
	local untilT = now() + def.Duration
	task.spawn(function()
		while match.alive and model.Parent and now() < untilT do
			local from = ball.Position
			local best, bestD = nil, def.Range
			for _, e in Matches.allEnemies(match) do
				local d = (Matches.enemyCenter(e) - from).Magnitude
				if d < bestD then
					best, bestD = e, d
				end
			end
			if best then
				Matches.fireMatch(match, "FX", "TurretShot", from, Matches.enemyCenter(best))
				Matches.damageEnemy(match, best, damage, if player.Parent then player else nil, { canCrit = true })
			end
			task.wait(def.Rate)
		end
		if model.Parent then
			Matches.fireMatch(match, "FX", "PropPoof", ball.Position, purple)
			model:Destroy()
		end
	end)
	return { pos = spot, duration = def.Duration }
end

HANDLERS.Meteor = function(ctx)
	local def, match, root, player = ctx.def, ctx.match, ctx.root, ctx.player
	local target = clampAim(match, root, ctx.aim, def.Range)
	local damage = def.Damage * ctx.mult
	local count = math.floor(def.Count)
	local fall = 0.55
	for i = 1, count do
		task.delay((i - 1) * (2.2 / count), function()
			if not match.alive or match.state == "Over" then
				return
			end
			local a = math.random() * math.pi * 2
			local r = math.sqrt(math.random()) * def.Area
			local spot = target + V(math.cos(a) * r, 0, math.sin(a) * r)
			Matches.fireMatch(match, "FX", "Meteor", spot, fall, def.Radius)
			task.delay(fall, function()
				if not match.alive or match.state == "Over" then
					return
				end
				for _, e in Matches.enemiesNear(match, spot, def.Radius) do
					Matches.damageEnemy(match, e, damage, if player.Parent then player else nil, { canCrit = true })
				end
			end)
		end)
	end
	return { pos = target, area = def.Area }
end

HANDLERS.Storm = function(ctx)
	local def, match, root, player = ctx.def, ctx.match, ctx.root, ctx.player
	local pool = {}
	for _, e in Matches.allEnemies(match) do
		if (e.root.Position - root.Position).Magnitude <= def.Range then
			table.insert(pool, e)
		end
	end
	if #pool == 0 then
		toast(player, "No enemies in range!", "Yellow")
		return false
	end
	-- big ones first (bosses / elites), then random
	table.sort(pool, function(a, b)
		return a.hum.Health > b.hum.Health
	end)
	local picks = {}
	local strikes = math.floor(def.Strikes)
	for i = 1, math.min(strikes, #pool) do
		picks[i] = pool[i]
	end
	local damage = def.Damage * ctx.mult
	for i, e in picks do
		task.delay((i - 1) * 0.09, function()
			if not match.alive or e.dead then
				return
			end
			Matches.fireMatch(match, "FX", "Strike", Matches.enemyCenter(e) - V(0, e.halfHeight, 0))
			Matches.damageEnemy(match, e, damage, if player.Parent then player else nil, { canCrit = true })
		end)
	end
	return { count = #picks }
end

HANDLERS.Decoy = function(ctx)
	local def, match, root = ctx.def, ctx.match, ctx.root
	local spot = clampAim(match, root, ctx.aim, def.Range)
	if match.decoy and match.decoy.model then
		match.decoy.model:Destroy()
	end
	local model = Models.baddie(1.15)
	model.Name = "CardboardBaddie"
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
		end
	end
	model:PivotTo(CFrame.lookAt(spot + V(0, 0.1, 0), match.arena.origin + V(0, 0.1, 0)) * CFrame.Angles(0, math.pi, 0))
	-- the cardboard board + stand
	local cf = model:GetPivot()
	anchoredPart(model, "Board", V(5, 9, 0.3), cf * CFrame.new(0, 4.4, 1.1), Color3.fromRGB(190, 150, 100), Enum.Material.Cardboard)
	anchoredPart(model, "Stand", V(0.4, 4, 2.5), cf * CFrame.new(0, 2, 2.4) * CFrame.Angles(math.rad(-25), 0, 0), Color3.fromRGB(170, 130, 85), Enum.Material.Cardboard)
	model:SetAttribute("Decoy", true)
	model.Parent = match.propsFolder
	local untilT = now() + def.Duration
	match.decoy = { pos = spot, untilT = untilT, radius = 65, model = model }
	local decoy = match.decoy
	task.delay(def.Duration, function()
		if match.decoy == decoy then
			match.decoy = nil
		end
		if model.Parent then
			Matches.fireMatch(match, "FX", "PropPoof", spot + V(0, 3, 0), Config.Colors.Pink)
			model:Destroy()
		end
	end)
	return { pos = spot, duration = def.Duration }
end

----------------------------------------------------------------------
-- request handling
----------------------------------------------------------------------
local function onUse(player, slot, aimPos)
	if not Guard.allow(player, "Ability", 5, 8) then
		return
	end
	if typeof(slot) ~= "number" or slot ~= slot or slot % 1 ~= 0 or slot < 1 or slot > 3 then
		return
	end
	local match = Matches.getMatch(player)
	if not match or not match.alive or match.state == "Over" or match.state == "Downed" then
		return
	end
	local st = Matches.getStats(player)
	local char, _, root = Matches.aliveCharacter(player)
	if not st or not char then
		return
	end
	local id = st.loadout[slot]
	local handler = id and HANDLERS[id]
	if not handler then
		return
	end
	local def = Util.abilityStats(id, st.abilityLevels[slot])
	local serverNow = workspace:GetServerTimeNow()
	if id == "Nuke" then
		if st.nukeCharge < def.Charge then
			return
		end
	elseif serverNow < (st.abilityReady[slot] or 0) then
		return
	end
	local aim = if Util.isValidVector(aimPos) then aimPos else root.Position + root.CFrame.LookVector * 20
	local ctx = {
		player = player,
		match = match,
		st = st,
		def = def,
		root = root,
		aim = aim,
		serverNow = serverNow,
		mult = Matches.damageMultiplier(player),
	}
	local ok, payload = pcall(handler, ctx)
	if not ok then
		warn(`[Abilities] {id} failed: {payload}`)
		return
	end
	if payload == false then
		return
	end
	if id == "Nuke" then
		st.nukeCharge = 0
	else
		local data = PlayerData.get(player)
		local quick = Util.perk(data and data.perks, "QuickCharge") / 100
		st.abilityReady[slot] = serverNow + def.Cooldown * (1 - quick)
	end
	Matches.fireMatch(match, "FX", "Ability", player, id, payload or {})
	local data = PlayerData.get(player)
	if data then
		data.stats.abilitiesUsed = (data.stats.abilitiesUsed or 0) + 1
	end
	Progression.progress(player, "Ability", 1)
	Matches.pushAbilityState(player)
end

function Abilities.init()
	Net.get("UseAbility").OnServerEvent:Connect(onUse)
	Players.PlayerRemoving:Connect(function(player)
		player:SetAttribute("HypeUntil", nil)
	end)
end

return Abilities
