-- ArenaNav: how enemies get from a spawn tunnel to the Baddie.
-- Every arena (Lib/ArenaBuilder) has `lanes`:
--   { spawn = Vector3, points = { Vector3, ... }, gate = n, minWave = n?, boss = true? }
-- An enemy walks its lane's points in order (Humanoid:MoveTo between them), then straight at
-- the Baddie: the last point of every lane has a clear line to her.
-- Enemies that are off a lane (summons, splits, ones that stopped chasing a player, knockback)
-- use the arena's nav graph instead: ArenaNav.build() turns the arena's own parts into 2D
-- footprints, scatters nodes over the free floor (plus every lane point), links nodes that have
-- a clear body-wide line between them and runs Dijkstra from the Baddie. A lost enemy joins the
-- cheapest node it can see and follows the chain in. Everything here is plain math on the parts
-- (no physics queries), so it runs while the arena is being built and in tools/simnav.luau.
local ArenaNav = {}

local REACHED = 5 -- a waypoint counts as reached inside this flat distance
local SAFE_SPAWN = 24 -- never pick a lane whose spawn is this close to a player (if avoidable)
local CORRIDOR = 6 -- half width of a lane segment's corridor (for skipping overshot points)
local STAGE_STOP = 8.5 -- enemies attack her from about this far out (reach + stage radius)
local BODY = 1.8 -- clearance the graph keeps around its edges (a normal enemy's half width)
local WIDE = 4.6 -- clearance of the "wide" graph bosses use (Meatballo's root is 8.8 across)
local BAND_LO, BAND_HI = 0.9, 6 -- only parts in this height band (above the floor) block bodies
local LINK = 24 -- longest graph edge
local CELL = 16 -- spatial hash cell size
local BARRIER_GROUP = "ArenaBarrier"
local DESTINATION = { Stage = true, StageRim = true }

ArenaNav.STAGE_STOP = STAGE_STOP
ArenaNav.WIDE = WIDE

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

----------------------------------------------------------------------
-- geometry: 2D oriented-box footprints of everything that blocks an enemy body
----------------------------------------------------------------------
local function footprint(p, groundY)
	if not p.CanCollide or p.CollisionGroup == BARRIER_GROUP or DESTINATION[p.Name] then
		return nil
	end
	local cf, s = p.CFrame, p.Size
	local X, Y, Z = cf.XVector, cf.YVector, cf.ZVector
	-- half extents of the world AABB
	local ex = math.abs(X.X) * s.X / 2 + math.abs(Y.X) * s.Y / 2 + math.abs(Z.X) * s.Z / 2
	local ey = math.abs(X.Y) * s.X / 2 + math.abs(Y.Y) * s.Y / 2 + math.abs(Z.Y) * s.Z / 2
	local ez = math.abs(X.Z) * s.X / 2 + math.abs(Y.Z) * s.Y / 2 + math.abs(Z.Z) * s.Z / 2
	local c = cf.Position
	if c.Y + ey - groundY <= BAND_LO or c.Y - ey - groundY >= BAND_HI then
		return nil
	end
	if math.abs(Y.Y) > 0.999 then
		-- upright: the exact yawed rectangle
		local ax = Vector3.new(X.X, 0, X.Z).Unit
		return { cx = c.X, cz = c.Z, ux = ax.X, uz = ax.Z, hx = s.X / 2, hz = s.Z / 2 }
	end
	-- tilted / rolled parts (vertical cylinders, ramps, beams): their world AABB
	return { cx = c.X, cz = c.Z, ux = 1, uz = 0, hx = ex, hz = ez }
end

-- distance from a 2D segment to an oriented rectangle (0 when they touch)
local function segBoxDist(o, ax, az, bx, bz)
	-- into the box frame
	local dax, daz = ax - o.cx, az - o.cz
	local dbx, dbz = bx - o.cx, bz - o.cz
	local px, pz = dax * o.ux + daz * o.uz, -dax * o.uz + daz * o.ux
	local qx, qz = dbx * o.ux + dbz * o.uz, -dbx * o.uz + dbz * o.ux
	local hx, hz = o.hx, o.hz
	-- Liang-Barsky clip: does the segment cross the rectangle? (unrolled: this is the hot loop
	-- of the graph build)
	local dx, dz = qx - px, qz - pz
	local t0, t1 = 0, 1
	local hit = true
	local function clip(pp, qq)
		if pp == 0 then
			return qq >= 0
		end
		local r = qq / pp
		if pp < 0 then
			if r > t1 then
				return false
			end
			if r > t0 then
				t0 = r
			end
		else
			if r < t0 then
				return false
			end
			if r < t1 then
				t1 = r
			end
		end
		return true
	end
	hit = clip(-dx, px + hx) and clip(dx, hx - px) and clip(-dz, pz + hz) and clip(dz, hz - pz)
	if hit then
		return 0
	end
	local function ptBox(x, z)
		local mx = math.max(math.abs(x) - hx, 0)
		local mz = math.max(math.abs(z) - hz, 0)
		return math.sqrt(mx * mx + mz * mz)
	end
	local function ptSeg(x, z)
		local L = dx * dx + dz * dz
		local t = if L > 0 then math.clamp(((x - px) * dx + (z - pz) * dz) / L, 0, 1) else 0
		local ex, ez = px + dx * t - x, pz + dz * t - z
		return math.sqrt(ex * ex + ez * ez)
	end
	return math.min(ptBox(px, pz), ptBox(qx, qz), ptSeg(-hx, -hz), ptSeg(hx, -hz), ptSeg(-hx, hz), ptSeg(hx, hz))
end

local function cellKey(gx, gz)
	return (gx + 4096) * 8192 + (gz + 4096)
end

-- footprints bucketed by every cell their bounding circle touches
local function buildGrid(model, groundY)
	local grid = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local o = footprint(d, groundY)
			if o then
				local r = math.sqrt(o.hx * o.hx + o.hz * o.hz)
				o.r = r
				for gx = math.floor((o.cx - r) / CELL), math.floor((o.cx + r) / CELL) do
					for gz = math.floor((o.cz - r) / CELL), math.floor((o.cz + r) / CELL) do
						local k = cellKey(gx, gz)
						grid[k] = grid[k] or {}
						table.insert(grid[k], o)
					end
				end
			end
		end
	end
	return grid
end

-- is the straight segment a->b at least `clear` studs from every footprint?
local sweepStamp = 0
local function sweepClear(grid, a, b, clear)
	local ax, az, bx, bz = a.X, a.Z, b.X, b.Z
	local minX, maxX = math.min(ax, bx) - clear, math.max(ax, bx) + clear
	local minZ, maxZ = math.min(az, bz) - clear, math.max(az, bz) + clear
	sweepStamp += 1
	local stamp = sweepStamp
	for gx = math.floor(minX / CELL), math.floor(maxX / CELL) do
		for gz = math.floor(minZ / CELL), math.floor(maxZ / CELL) do
			local bucket = grid[cellKey(gx, gz)]
			if bucket then
				for _, o in bucket do
					-- footprints sit in several cells: test each one once per sweep
					if o.stamp ~= stamp then
						o.stamp = stamp
						-- cheap bounding-box reject first
						local r = o.r
						if o.cx + r >= minX and o.cx - r <= maxX and o.cz + r >= minZ and o.cz - r <= maxZ then
							if segBoxDist(o, ax, az, bx, bz) < clear then
								return false
							end
						end
					end
				end
			end
		end
	end
	return true
end
ArenaNav.sweepClear = sweepClear

----------------------------------------------------------------------
-- build: lanes + nav graph (call once per (re)built arena, after its parts exist)
----------------------------------------------------------------------
function ArenaNav.build(arena)
	local origin = arena.origin
	-- never hold the server for long (an arena can be rebuilt while other matches are running)
	local lastYield = os.clock()
	local function breathe()
		if os.clock() - lastYield > 0.03 then
			task.wait()
			lastYield = os.clock()
		end
	end
	-- lane lengths (route cost from each point)
	arena.hasBossLanes = false
	for _, lane in arena.lanes do
		local pts = lane.points
		local rem = {}
		local total = flat(pts[#pts] - origin).Magnitude
		for i = #pts, 1, -1 do
			rem[i] = total
			if i > 1 then
				total += flat(pts[i] - pts[i - 1]).Magnitude
			end
		end
		lane.remaining = rem
		lane.length = total + flat(pts[1] - lane.spawn).Magnitude
		if lane.boss then
			arena.hasBossLanes = true
		end
	end

	local grid = buildGrid(arena.model, origin.Y)
	local function free(p)
		return sweepClear(grid, p, p, BODY + 0.4)
	end
	-- nodes: every lane point, then a polar scatter over the open floor
	local nodes, byKey = {}, {}
	local function addNode(p)
		p = Vector3.new(p.X, origin.Y, p.Z)
		local k = math.floor(p.X + 0.5) .. "," .. math.floor(p.Z + 0.5)
		if byKey[k] then
			return
		end
		local n = { pos = p, cost = math.huge, nextNode = nil, links = {}, costWide = math.huge, nextWide = nil, wide = sweepClear(grid, p, p, WIDE + 0.4) }
		byKey[k] = n
		table.insert(nodes, n)
	end
	for _, lane in arena.lanes do
		for _, p in lane.points do
			addNode(p)
		end
	end
	local radius = (arena.radius or 98) - 6
	local r = 14
	while r <= radius do
		local count = math.max(8, math.floor(2 * math.pi * r / 11))
		for i = 0, count - 1 do
			local a = (i + (r % 2) * 0.5) / count * math.pi * 2
			local p = origin + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
			if free(p) then
				addNode(p)
			end
		end
		r += 9
	end
	-- links: nearby nodes with a clear, body-wide line between them
	for i = 1, #nodes do
		breathe()
		local a = nodes[i]
		for j = i + 1, #nodes do
			local b = nodes[j]
			local d = flat(b.pos - a.pos).Magnitude
			if d <= LINK and sweepClear(grid, a.pos, b.pos, BODY) then
				local wide = a.wide and b.wide and sweepClear(grid, a.pos, b.pos, WIDE)
				table.insert(a.links, { node = b, d = d, wide = wide })
				table.insert(b.links, { node = a, d = d, wide = wide })
			end
		end
	end
	-- Dijkstra from the Baddie: nodes with a clear line to her stage are the sources. Run twice:
	-- once for normal bodies, once on the wide links only (bosses)
	local function dijkstra(clear, costKey, nextKey, wideOnly)
		local open = {}
		for _, n in nodes do
			if not wideOnly or n.wide then
				local toHer = flat(origin - n.pos)
				local dist = toHer.Magnitude
				if dist <= STAGE_STOP then
					n[costKey] = 0
				elseif dist <= 40 then
					local stop = n.pos + toHer.Unit * (dist - STAGE_STOP)
					if sweepClear(grid, n.pos, stop, clear) then
						n[costKey] = dist - STAGE_STOP
					end
				end
				if n[costKey] < math.huge then
					table.insert(open, n)
				end
			end
		end
		local done = {}
		while #open > 0 do
			local bi, best = 1, open[1]
			for i = 2, #open do
				if open[i][costKey] < best[costKey] then
					bi, best = i, open[i]
				end
			end
			table.remove(open, bi)
			breathe()
			if not done[best] then
				done[best] = true
				for _, l in best.links do
					if not wideOnly or l.wide then
						local c = best[costKey] + l.d
						if c < l.node[costKey] then
							l.node[costKey] = c
							l.node[nextKey] = best
							table.insert(open, l.node)
						end
					end
				end
			end
		end
	end
	dijkstra(BODY, "cost", "nextNode", false)
	dijkstra(WIDE, "costWide", "nextWide", true)
	arena.nav = { grid = grid, nodes = nodes }
end

-- the graph's opinion of whether a straight walk is clear (no physics: tools + tests)
function ArenaNav.clearLine(arena, a, b, clear)
	return sweepClear(arena.nav.grid, flat(a) + Vector3.new(0, arena.origin.Y, 0), flat(b) + Vector3.new(0, arena.origin.Y, 0), clear or 1.4)
end

----------------------------------------------------------------------
-- runtime
----------------------------------------------------------------------
-- a lane for a fresh spawn: early waves only use lanes whose minWave allows it, bosses take
-- boss lanes (the grand gates) when the map has them, and spawns close to a player are avoided
function ArenaNav.pickLane(arena, wave, isBoss, avoid)
	local good, near = {}, {}
	for _, lane in arena.lanes do
		if (lane.minWave or 1) <= wave and (not isBoss or not arena.hasBossLanes or lane.boss) then
			local tooClose = false
			for _, p in avoid or {} do
				if flat(p - lane.spawn).Magnitude < SAFE_SPAWN then
					tooClose = true
					break
				end
			end
			table.insert(if tooClose then near else good, lane)
		end
	end
	local pool = if #good > 0 then good elseif #near > 0 then near else arena.lanes
	return pool[math.random(#pool)]
end

-- where on a lane's spawn pad a new enemy appears (spread so packs don't stack)
function ArenaNav.spawnPoint(lane, spread)
	local s = spread or 3.5
	return lane.spawn + Vector3.new((math.random() * 2 - 1) * s, 0, (math.random() * 2 - 1) * s)
end

-- the node chain from `node` to the Baddie as a lane-like route table
local function routeFrom(node, start, wide)
	local costKey = if wide then "costWide" else "cost"
	local nextKey = if wide then "nextWide" else "nextNode"
	local points, rem = {}, {}
	local n = node
	while n and #points < 64 do
		table.insert(points, n.pos)
		table.insert(rem, n[costKey])
		n = n[nextKey]
	end
	return { points = points, remaining = rem, spawn = start, graph = true }
end

-- how an enemy at `pos` gets to her: nil when it can walk straight at her, else a route table
-- (lane-shaped: points/remaining/spawn) + the index to start from. `canReach(from, to, toBaddie)`
-- says whether a straight walk is clear (the game uses a spherecast; nil = trust the graph).
-- `wide` = a boss-sized body: only routes with room for it.
function ArenaNav.entry(arena, pos, canReach, maxChecks, wide)
	local nav = arena.nav
	if not nav then
		return nil, nil
	end
	local check = canReach or function(a, b, toBaddie)
		local target = b
		if toBaddie then
			local d = flat(b - a)
			if d.Magnitude <= STAGE_STOP then
				return true
			end
			target = a + d.Unit * (d.Magnitude - STAGE_STOP)
		end
		return ArenaNav.clearLine(arena, a, target, if wide then WIDE - 1 else 1.4)
	end
	if check(pos, arena.origin, true) then
		return nil, nil
	end
	local costKey = if wide then "costWide" else "cost"
	local options = {}
	for _, n in nav.nodes do
		if n[costKey] < math.huge then
			table.insert(options, { node = n, score = flat(n.pos - pos).Magnitude + n[costKey] })
		end
	end
	if #options == 0 and wide then
		-- no wide route at all: fall back to the normal graph
		return ArenaNav.entry(arena, pos, canReach, maxChecks, false)
	end
	if #options == 0 then
		return nil, nil
	end
	table.sort(options, function(a, b)
		return a.score < b.score
	end)
	-- the graph's own (cheap, analytic) line test filters; physics only confirms the survivors
	local confirms = 0
	for _, o in options do
		local n = o.node
		if ArenaNav.clearLine(arena, pos, n.pos, if wide then WIDE - 1 else 1.4) then
			if not canReach or check(pos, n.pos, false) then
				return routeFrom(n, pos, wide), 1
			end
			confirms += 1
			if confirms >= (maxChecks or 6) then
				break
			end
		end
	end
	-- nothing in sight: head for the cheapest node anyway (the stuck watchdog takes it from there)
	return routeFrom(options[1].node, pos, wide), 1
end

-- a spot where an enemy dropped at `pos` (boss summon, split) can actually walk to her from:
-- `pos` itself when a reachable graph node is in plain sight, else the nearest reachable node
-- (so nothing ever spawns inside a sealed-off area, like Lava Rave's moat)
function ArenaNav.snap(arena, pos, wide)
	local nav = arena.nav
	if not nav then
		return pos
	end
	local costKey = if wide then "costWide" else "cost"
	local nearest, nearestD = nil, math.huge
	local options = {}
	for _, n in nav.nodes do
		if n[costKey] < math.huge then
			local d = flat(n.pos - pos).Magnitude
			table.insert(options, { node = n, d = d })
			if d < nearestD then
				nearest, nearestD = n, d
			end
		end
	end
	if not nearest then
		return pos
	end
	table.sort(options, function(a, b)
		return a.d < b.d
	end)
	for k = 1, math.min(#options, 8) do
		if ArenaNav.clearLine(arena, pos, options[k].node.pos, 1.4) then
			return pos
		end
	end
	return Vector3.new(nearest.pos.X, pos.Y, nearest.pos.Z)
end

-- the point an enemy on a route should walk to now (advancing past reached / overshot points);
-- nil once the route is done (walk straight at the Baddie)
function ArenaNav.goal(e, pos, arena)
	local clear = if e.boss then WIDE - 1 else 1.4
	local lane = e.route
	if not lane then
		return nil
	end
	local pts = lane.points
	while e.wp <= #pts do
		local p = pts[e.wp]
		local toP = flat(p - pos)
		if toP.Magnitude <= REACHED then
			-- close enough to turn early, unless cutting this corner would clip a wall
			if arena and arena.nav and toP.Magnitude > 1.5 then
				local nextP = pts[e.wp + 1]
				if not nextP then
					local toHer = flat(arena.origin - pos)
					nextP = if toHer.Magnitude > STAGE_STOP then pos + toHer.Unit * (toHer.Magnitude - STAGE_STOP) else nil
				end
				if nextP and not ArenaNav.clearLine(arena, pos, nextP, clear) then
					return p
				end
			end
			e.wp += 1
			continue
		end
		-- overshot it along its own segment (pushed, blinked, charged)? skip ahead. Only inside
		-- the segment's corridor: an enemy joining from the side must still walk to the point.
		local prev = if e.wp > 1 then pts[e.wp - 1] else lane.spawn
		local seg = flat(p - prev)
		local segLen = seg.Magnitude
		if e.wp < #pts and segLen > 0.1 then
			local dir = seg / segLen
			local past = (-toP):Dot(dir)
			if past > 0 and ((-toP) - dir * past).Magnitude < CORRIDOR then
				e.wp += 1
				continue
			end
		end
		return p
	end
	e.route = nil
	return nil
end

return ArenaNav
