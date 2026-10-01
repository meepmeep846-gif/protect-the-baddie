-- tools/simnav.luau: walk simulated enemies through every baked arena with the real ArenaNav.
-- A 2D stand-in for Humanoid:MoveTo: enemies are discs that move toward their goal and slide
-- along walls; the stuck watchdog / reroute / last-resort hop mirror Matches.aiStep. Checks
--   * every lane, from its spawn tunnel, reaches the Baddie with no stuck events (normal + boss size)
--   * enemies dropped at random spots (after a chase, knockback, a split...) still get to her
-- Run from the repo root: lune run tools/simnav
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local Env = require("./lib/env")

local V = roblox.Vector3.new
local Enum = roblox.Enum
local game = roblox.deserializePlace(fs.readFile("badie.rblx.rbxl"))
local req = Env.new(game)
local MapBuilder = req(game.ServerScriptService.Server.Systems.MapBuilder)
local ArenaNav = req(game.ServerScriptService.Server.Lib.ArenaNav)
game.Workspace.World:Destroy()
math.randomseed(7)
MapBuilder.init()

local STAGE_RADIUS = 6.5
local DT = 0.2
local BAND_LO, BAND_HI = 0.9, 6 -- humanoids step over anything lower than ~1 stud

local function flat(v)
	return V(v.X, 0, v.Z)
end

-- 2D oriented boxes for everything an enemy body bumps into
local function obstacles(arena)
	local out = {}
	for _, p in arena.model:GetDescendants() do
		if p:IsA("BasePart") and p.CanCollide and p.CollisionGroup ~= "ArenaBarrier" and p.Name ~= "Stage" and p.Name ~= "StageRim" then
			local cf, s = p.CFrame, p.Size
			-- vertical extent of the part's corners
			local lo, hi = math.huge, -math.huge
			local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
			for _, sx in { -0.5, 0.5 } do
				for _, sy in { -0.5, 0.5 } do
					for _, sz in { -0.5, 0.5 } do
						local w = cf * V(s.X * sx, s.Y * sy, s.Z * sz)
						lo, hi = math.min(lo, w.Y), math.max(hi, w.Y)
						minX, maxX = math.min(minX, w.X), math.max(maxX, w.X)
						minZ, maxZ = math.min(minZ, w.Z), math.max(maxZ, w.Z)
					end
				end
			end
			lo -= arena.origin.Y
			hi -= arena.origin.Y
			if hi > BAND_LO and lo < BAND_HI then
				-- upright parts keep their true yaw footprint; tilted ones use the corner AABB
				local up = cf.YVector
				local entry
				if math.abs(up.Y) > 0.99 then
					local xv = flat(cf.XVector).Unit
					entry = { c = flat(cf.Position), x = xv, z = V(-xv.Z, 0, xv.X), hx = s.X / 2, hz = s.Z / 2, name = p.Name }
					if p.ClassName == "Part" and p.Shape == Enum.PartType.Cylinder then
						-- vertical cylinder: a box around it is close enough
						entry.hx, entry.hz = s.Y / 2, s.Z / 2
					end
				else
					entry = { c = V((minX + maxX) / 2, 0, (minZ + maxZ) / 2), x = V(1, 0, 0), z = V(0, 0, 1), hx = (maxX - minX) / 2, hz = (maxZ - minZ) / 2, name = p.Name }
				end
				entry.rad = math.sqrt(entry.hx ^ 2 + entry.hz ^ 2)
				table.insert(out, entry)
			end
		end
	end
	return out
end

-- distance from point to an oriented box (0 inside)
local function boxDist(o, p)
	local d = p - o.c
	local lx, lz = d:Dot(o.x), d:Dot(o.z)
	local qx = math.max(math.abs(lx) - o.hx, 0)
	local qz = math.max(math.abs(lz) - o.hz, 0)
	return math.sqrt(qx * qx + qz * qz)
end

local function blockedAt(obs, p, r)
	for _, o in obs do
		if (p - o.c).Magnitude < o.rad + r and boxDist(o, p) < r then
			return o
		end
	end
	return nil
end

-- straight-line walkability (what canWalk's spherecast answers in game)
local function sweepClear(obs, a, b, r)
	local d = b - a
	local len = d.Magnitude
	local steps = math.max(1, math.ceil(len / 0.75))
	for i = 0, steps do
		if blockedAt(obs, a + d * (i / steps), r) then
			return false
		end
	end
	return true
end

local function simulate(arena, obs, startPos, lane, bodyR, speed)
	local origin = flat(arena.origin)
	local big = bodyR > 3
	local e = { route = lane, wp = 1, needRoute = lane == nil, boss = big }
	local pos = flat(startPos)
	local reach = bodyR + STAGE_RADIUS
	local canReach = function(a, b, toBaddie)
		local target = flat(b)
		if toBaddie then
			local dir = target - flat(a)
			if dir.Magnitude <= STAGE_RADIUS + 2 then
				return true
			end
			target = flat(a) + dir.Unit * (dir.Magnitude - STAGE_RADIUS - 2)
		end
		return sweepClear(obs, flat(a), target, if big then ArenaNav.WIDE - 1 else 1.4)
	end
	local stuckEvents, hops = 0, 0
	local watchT, watchPos, stuck = 0, pos, 0
	local t = 0
	while t < 150 do
		if (pos - origin).Magnitude <= reach then
			return true, t, stuckEvents, hops
		end
		if e.needRoute then
			e.route, e.wp = ArenaNav.entry(arena, pos, canReach, nil, big)
			e.needRoute = false
		end
		local goal = ArenaNav.goal(e, pos, arena) or origin
		local dir = flat(goal - pos)
		if dir.Magnitude > 0.05 then
			local step = dir.Unit * math.min(speed * DT, dir.Magnitude)
			local nextPos = pos + step
			if blockedAt(obs, nextPos, bodyR) then
				-- slide along whatever is in the way (what humanoid physics does)
				local moved = false
				for _, s in { V(step.X, 0, 0), V(0, 0, step.Z) } do
					if s.Magnitude > 0.01 and not blockedAt(obs, pos + s, bodyR) then
						pos += s
						moved = true
						break
					end
				end
				if not moved then
					-- nothing to slide along this tick
				end
			else
				pos = nextPos
			end
		end
		t += DT
		if t - watchT >= 1.6 then
			if (pos - watchPos).Magnitude < 1.2 then
				stuckEvents += 1
				stuck += 1
				if stuck < 3 then
					e.needRoute = true
				else
					stuck = 0
					hops += 1
					local g = ArenaNav.goal(e, pos, arena)
					if not g then
						local l, i = ArenaNav.entry(arena, pos, nil, nil, big)
						if l then
							e.route, e.wp = l, i
							g = l.points[i]
						end
					end
					pos = flat(g or (origin + (pos - origin).Unit * (STAGE_RADIUS + 6)))
				end
			elseif (pos - watchPos).Magnitude > 3 then
				stuck = 0
			end
			watchT, watchPos = t, pos
		end
	end
	return false, t, stuckEvents, hops
end

local failures = 0
for _, arena in MapBuilder.arenas do
	local obs = obstacles(arena)
	local laneStuck, laneFail = 0, 0
	local worst = 0
	for li, ln in arena.lanes do
		for _, size in { { 1.2, 9 }, { 4.4, 7 } } do
			if size[1] < 3 or ln.boss or not arena.hasBossLanes then
				local ok, t, st, hops = simulate(arena, obs, ln.spawn, ln, size[1], size[2])
				worst = math.max(worst, t)
				if not ok or hops > 0 or st > 0 then
					laneFail += 1
					print(`  {arena.mapId} lane {li} (gate {ln.gate}) body {size[1]}: reached={ok} t={math.floor(t)}s stuck={st} hops={hops}`)
				end
			end
		end
	end
	-- random drops anywhere walkable inside the ring
	local drops, dropFail, dropHops, dropStuck = 0, 0, 0, 0
	local bossHops = 0
	while drops < 480 do
		local a = math.random() * math.pi * 2
		local r = 10 + math.random() * (arena.radius - 16)
		local p = flat(arena.origin) + V(math.cos(a) * r, 0, math.sin(a) * r)
		-- the last 80 drops are boss-sized bodies
		local body = if drops >= 400 then 4.4 else 1.2
		-- the game snaps summons/splits out of sealed-off areas the same way
		p = flat(ArenaNav.snap(arena, p, body > 3))
		if not blockedAt(obs, p, body + 0.4) then
			drops += 1
			local ok, t, st, hops = simulate(arena, obs, p, nil, body, 9)
			if body > 3 then
				bossHops += hops
			end
			dropStuck += st
			dropHops += hops
			if hops > 0 and process.env.SIMNAV_DEBUG then
				local d = p - flat(arena.origin)
				print(string.format("    %s: body %.1f drop at %.0f deg, r %.0f -> stuck %d, hops %d", arena.mapId, body, math.deg(math.atan2(d.Z, d.X)) % 360, d.Magnitude, st, hops))
			end
			if not ok then
				dropFail += 1
				print(`  {arena.mapId} drop at ({math.floor(p.X - arena.origin.X)}, {math.floor(p.Z - arena.origin.Z)}) never reached her`)
			end
		end
	end
	print(`{arena.model.Name} {arena.mapId}: {#arena.lanes} lanes, slowest lane walk {math.floor(worst)}s, lane problems {laneFail}; {drops} random drops: {dropFail} failed, {dropStuck} stuck events, {dropHops} last-resort hops ({bossHops} by boss-size bodies)`)
	failures += laneFail + dropFail
end
if failures > 0 then
	print(`{failures} navigation failure(s)`)
	process.exit(1)
end
print("navigation OK")
