-- Combat: server-authoritative weapons (abilities live in Systems/Abilities).
-- Weapon kinds: Hitscan, Pierce, Explosive, Spread, Cone, Chain, Boomerang, Melee.
-- The client only says "I fired weapon X toward point P"; the server checks the tool is really
-- equipped, enforces the cooldown, computes the ray from the server-side head position and
-- decides damage from Config. Nothing the client sends can set damage, range or targets.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local Guard = require(Systems.Parent.Lib.Guard)
local Matches = require(Systems.Matches)
local PlayerData = require(Systems.PlayerData)

local Combat = {}

local lastFire = {} -- [player] = { [weaponId] = os.clock() }
local COOLDOWN_TOLERANCE = 0.8 -- accept shots slightly early (network jitter)

-- the weapon's stats for this player (level + evolution applied)
local function statsFor(player, weaponId)
	local data = PlayerData.get(player)
	local level = PlayerData.weaponLevel(player, weaponId)
	local evolved = data ~= nil and data.evolved[weaponId] == true
	return Util.weaponStats(weaponId, level, evolved)
end

-- tell the squad what happened so their clients can play the shooter's animation + FX.
-- The shooter predicts their own visuals, except for results only the server knows (chains).
local function broadcast(match, shooter, weaponId, payload, includeShooter)
	local remote = Net.get("FX")
	for _, p in match.playerList do
		if p.Parent and (includeShooter or p ~= shooter) then
			remote:FireClient(p, "Weapon", shooter, weaponId, payload)
		end
	end
end

local function flatDir(dir, root)
	local f = Util.flat(dir)
	if f.Magnitude < 0.05 then
		f = Util.flat(root.CFrame.LookVector)
	end
	return if f.Magnitude > 0.01 then f.Unit else Vector3.new(0, 0, -1)
end

local function enemiesOnSegment(match, a, b, radius)
	local ab = b - a
	local len2 = ab:Dot(ab)
	local out = {}
	for _, e in Matches.enemiesNear(match, (a + b) / 2, math.sqrt(len2) / 2 + radius + 2) do
		local p = Matches.enemyCenter(e)
		local t = if len2 > 0 then math.clamp((p - a):Dot(ab) / len2, 0, 1) else 0
		if (p - (a + ab * t)).Magnitude <= radius + e.hitRadius then
			table.insert(out, e)
		end
	end
	return out
end

----------------------------------------------------------------------
-- weapons
----------------------------------------------------------------------
local function fireHitscan(player, match, def, weaponId, origin, dir, damage)
	local hits = Matches.rayEnemies(match, origin, dir, def.Range, def.Pierce or 1)
	local endPos = origin + dir * def.Range
	for _, hit in hits do
		Matches.damageEnemy(match, hit.e, damage, player, {
			canCrit = true,
			slow = def.SlowTime,
		})
		endPos = origin + dir * hit.t
	end
	if def.Pierce and def.Pierce > 1 then
		endPos = origin + dir * def.Range
	end
	broadcast(match, player, weaponId, { from = origin, to = endPos })
end

local function fireExplosive(player, match, def, weaponId, origin, dir, aimPos, damage)
	local dist = math.min(def.Range, (aimPos - origin).Magnitude)
	local hits = Matches.rayEnemies(match, origin, dir, dist, 1)
	local impact = if hits[1] then origin + dir * hits[1].t else origin + dir * dist
	broadcast(match, player, weaponId, { from = origin, to = impact })
	Matches.fireMatch(match, "FX", "Boom", impact, def.Radius, def.Color)
	for _, e in Matches.enemiesNear(match, impact, def.Radius) do
		local d = (Matches.enemyCenter(e) - impact).Magnitude
		local falloff = math.clamp(1 - (d / (def.Radius + e.hitRadius)) * 0.5, 0.5, 1)
		Matches.damageEnemy(match, e, damage * falloff, player, { canCrit = true })
	end
end

-- shotgun: a ring of pellets; damage per enemy is summed so one target = one big number
local function fireSpread(player, match, def, weaponId, origin, dir, damage)
	local right = dir:Cross(Vector3.yAxis)
	right = if right.Magnitude > 0.01 then right.Unit else Vector3.xAxis
	local up = right:Cross(dir).Unit
	local totals, order, ends = {}, {}, {}
	for i = 1, def.Pellets do
		local a = (i / def.Pellets) * math.pi * 2 + math.random() * 0.6
		local r = if i == 1 then 0 else def.Spread * (0.45 + math.random() * 0.55)
		local d = (dir + right * math.cos(a) * r + up * math.sin(a) * r).Unit
		local hit = Matches.rayEnemies(match, origin, d, def.Range, 1)[1]
		if hit then
			if not totals[hit.e] then
				totals[hit.e] = 0
				table.insert(order, hit.e)
			end
			totals[hit.e] += damage
			table.insert(ends, origin + d * hit.t)
		else
			table.insert(ends, origin + d * def.Range)
		end
	end
	for _, e in order do
		Matches.damageEnemy(match, e, totals[e], player, { canCrit = true })
	end
	broadcast(match, player, weaponId, { from = origin, ends = ends })
end

-- flamethrower: everything in a short horizontal cone in front of you
local function fireCone(player, match, def, weaponId, origin, dir, root, damage)
	local f = flatDir(dir, root)
	local list = {}
	for _, e in Matches.enemiesNear(match, origin, def.Range + 2) do
		local rel = Util.flat(Matches.enemyCenter(e) - origin)
		local dist = rel.Magnitude
		if dist <= def.Range + e.hitRadius and (dist < 2.5 or rel.Unit:Dot(f) >= def.ConeDot) then
			table.insert(list, { e = e, d = dist })
		end
	end
	table.sort(list, function(a, b)
		return a.d < b.d
	end)
	for i = 1, math.min(def.MaxTargets or 8, #list) do
		Matches.damageEnemy(match, list[i].e, damage, player, { canCrit = false })
	end
	broadcast(match, player, weaponId, { from = origin, dir = f })
end

-- lightning: first enemy on the ray, then jump to the nearest un-zapped enemy each time
local function fireChain(player, match, def, weaponId, origin, dir, damage)
	local first = Matches.rayEnemies(match, origin, dir, def.Range, 1)[1]
	if not first then
		broadcast(match, player, weaponId, { from = origin, points = { origin + dir * math.min(def.Range, 50) } }, true)
		return
	end
	local zapped = { [first.e] = true }
	local current = first.e
	local points = { Matches.enemyCenter(current) }
	local victims = { { e = current, dmg = damage } }
	local dmg = damage
	for _ = 2, def.Chains do
		dmg *= def.Falloff
		local here = Matches.enemyCenter(current)
		local best, bestD = nil, math.huge
		for _, e in Matches.enemiesNear(match, here, def.ChainRange) do
			if not zapped[e] then
				local d = (Matches.enemyCenter(e) - here).Magnitude
				if d < bestD then
					best, bestD = e, d
				end
			end
		end
		if not best then
			break
		end
		zapped[best] = true
		current = best
		table.insert(points, Matches.enemyCenter(best))
		table.insert(victims, { e = best, dmg = dmg })
	end
	broadcast(match, player, weaponId, { from = origin, points = points }, true)
	for i, v in victims do
		Matches.damageEnemy(match, v.e, v.dmg, player, { canCrit = i == 1 })
	end
end

-- boomerang purse: hits everything along the line on the way out, and again on the way back
local function fireBoomerang(player, match, def, weaponId, origin, dir, root, damage)
	local f = flatDir(dir, root)
	local from = Vector3.new(origin.X, root.Position.Y + 0.5, origin.Z)
	local to = from + f * def.Range
	broadcast(match, player, weaponId, { from = from, to = to, time = def.FlightTime })
	for _, e in enemiesOnSegment(match, from, to, def.HitRadius) do
		Matches.damageEnemy(match, e, damage, player, { canCrit = true })
	end
	task.delay(def.FlightTime * 0.55, function()
		if not match.alive or match.state == "Over" then
			return
		end
		local _, _, r = Matches.aliveCharacter(player)
		local back = if r then r.Position + Vector3.new(0, 0.5, 0) else from
		for _, e in enemiesOnSegment(match, to, back, def.HitRadius) do
			Matches.damageEnemy(match, e, damage * def.ReturnMult, player, { canCrit = true })
		end
	end)
end

local function fireMelee(player, match, def, weaponId, root, hum, damage, aimPos)
	broadcast(match, player, weaponId, {})
	-- swing toward where the player clicked (the client snaps to face it; its new facing may
	-- not have replicated yet), falling back to the way the character is facing
	local look = Util.flat(aimPos - root.Position)
	if look.Magnitude < 1 then
		look = Util.flat(root.CFrame.LookVector)
	end
	look = if look.Magnitude > 0.01 then look.Unit else Vector3.new(0, 0, -1)
	-- dash weapons reach further: the player is lunging forward while this resolves
	local center = if def.Dash then root.Position + look * 3 else root.Position
	local candidates = {}
	for _, e in Matches.enemiesNear(match, center, def.Range) do
		local rel = Util.flat(Matches.enemyCenter(e) - root.Position)
		local facing = if rel.Magnitude > 0.1 then rel.Unit:Dot(look) else 1
		if facing >= def.Arc then
			table.insert(candidates, { e = e, d = rel.Magnitude })
		end
	end
	table.sort(candidates, function(a, b)
		return a.d < b.d
	end)
	local thorns = 0
	for i = 1, math.min(def.MaxTargets or 1, #candidates) do
		local e = candidates[i].e
		Matches.damageEnemy(match, e, damage, player, { canCrit = true })
		if e.traits and e.traits.Thorns then
			thorns = math.max(thorns, e.traits.Thorns)
		end
	end
	if thorns > 0 and hum.Health > 0 then
		hum:TakeDamage(thorns)
		Net.get("FX"):FireClient(player, "Thorns", root.Position)
	end
end

local function onFire(player, weaponId, aimPos)
	if not Guard.allow(player, "Fire", 20, 25) then
		return
	end
	if typeof(weaponId) ~= "string" then
		return
	end
	if not Config.Weapons[weaponId] or not Util.isValidVector(aimPos) then
		return
	end
	if not PlayerData.ownsWeapon(player, weaponId) then
		return
	end
	local def = statsFor(player, weaponId)
	local match = Matches.getMatch(player)
	if not match or not match.alive or match.state == "Over" or match.state == "Downed" then
		return
	end
	local char, hum, root = Matches.aliveCharacter(player)
	if not char then
		return
	end
	-- must actually be holding this weapon (tools are only ever created by the server)
	local tool = char:FindFirstChildOfClass("Tool")
	if not tool or tool:GetAttribute("WeaponId") ~= weaponId then
		return
	end
	local fired = lastFire[player]
	if not fired then
		fired = {}
		lastFire[player] = fired
	end
	local t = os.clock()
	local st = Matches.getStats(player)
	local cooldown = def.Cooldown
	if st and st.hypeUntil > t then
		cooldown *= 1 - st.hypeFireRate
	end
	if fired[weaponId] and t - fired[weaponId] < cooldown * COOLDOWN_TOLERANCE then
		return
	end
	fired[weaponId] = t

	local head = char:FindFirstChild("Head")
	local origin = if head then head.Position else root.Position + Vector3.new(0, 1.5, 0)
	local damage = def.Damage * Matches.damageMultiplier(player)

	if def.Kind == "Melee" then
		fireMelee(player, match, def, weaponId, root, hum, damage, aimPos)
		return
	end

	local delta = aimPos - origin
	if delta.Magnitude < 0.5 then
		delta = root.CFrame.LookVector
	end
	local dir = delta.Unit
	if def.Spread and def.Kind ~= "Spread" then
		dir = (dir + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * def.Spread * 2).Unit
	end
	-- start the ray slightly in front of the head so the muzzle tracer lines up
	origin += dir * 1.5

	if def.Kind == "Explosive" then
		fireExplosive(player, match, def, weaponId, origin, dir, aimPos, damage)
	elseif def.Kind == "Spread" then
		fireSpread(player, match, def, weaponId, origin, dir, damage)
	elseif def.Kind == "Cone" then
		fireCone(player, match, def, weaponId, origin, dir, root, damage)
	elseif def.Kind == "Chain" then
		fireChain(player, match, def, weaponId, origin, dir, damage)
	elseif def.Kind == "Boomerang" then
		fireBoomerang(player, match, def, weaponId, origin, dir, root, damage)
	else
		fireHitscan(player, match, def, weaponId, origin, dir, damage)
	end
end

function Combat.init()
	Net.get("Fire").OnServerEvent:Connect(onFire)
	Players.PlayerRemoving:Connect(function(player)
		lastFire[player] = nil
	end)
end

return Combat
