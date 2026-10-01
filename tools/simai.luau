-- tools/simai.luau: runs the REAL Matches module in every arena - startMatch, the wave director,
-- aiStep (lanes, rerouting, the stuck watchdog, high-ground targeting), spawnEnemy, kills - on a
-- simulated clock with a cooperative task scheduler, a 2D physics stand-in for Humanoid:MoveTo
-- and fake players (one holds a spawn, one roams, one stands on a perch) who shoot the nearest
-- enemy through Matches.damageEnemy. Any runtime error in that code fails the run.
--   lune run tools/simai [seconds per map]
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local process = require("@lune/process")
local Env = require("./lib/env")

local V, CF = roblox.Vector3.new, roblox.CFrame
local SECONDS = tonumber(process.args[1]) or 150
-- "--endure": she never falls (her damage is counted, then healed) so later waves get played
local ENDURE = table.find(process.args, "--endure") ~= nil
-- "--from N": start at wave N (set during the opening countdown)
local FROM = 0
for i, a in process.args do
	if a == "--from" then
		FROM = tonumber(process.args[i + 1]) or 0
	end
end
local DT = 1 / 20

----------------------------------------------------------------------
-- simulated time + cooperative scheduler
----------------------------------------------------------------------
local clock = 0
local queue = {}
local errors = {}

local function fail(where, err)
	local msg = tostring(where) .. ": " .. tostring(err)
	if not errors[msg] then
		errors[msg] = true
		table.insert(errors, msg)
		print("  RUNTIME ERROR " .. msg)
	end
end

local function resume(co, ...)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		fail("thread", err)
	end
end

local task = {}
function task.wait(dt)
	local co = coroutine.running()
	table.insert(queue, { t = clock + math.max(dt or 0, DT), co = co })
	coroutine.yield()
	return dt or 0
end
function task.spawn(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	resume(co, ...)
	return co
end
function task.defer(f, ...)
	local co = coroutine.create(f)
	table.insert(queue, { t = clock, co = co, args = table.pack(...) })
	return co
end
function task.delay(dt, f, ...)
	local co = coroutine.create(f)
	table.insert(queue, { t = clock + (dt or 0), co = co, args = table.pack(...) })
	return co
end
function task.cancel(co)
	for i = #queue, 1, -1 do
		if queue[i].co == co then
			table.remove(queue, i)
		end
	end
end

local function runDue()
	local due = {}
	for i = #queue, 1, -1 do
		if queue[i].t <= clock then
			table.insert(due, 1, table.remove(queue, i))
		end
	end
	for _, q in due do
		if coroutine.status(q.co) == "suspended" then
			if q.args then
				resume(q.co, table.unpack(q.args, 1, q.args.n))
			else
				resume(q.co)
			end
		end
	end
end

local simOs = setmetatable({ clock = function()
	return clock
end }, { __index = os })

----------------------------------------------------------------------
-- engine shims
----------------------------------------------------------------------
local signals = setmetatable({}, { __mode = "k" })
local function signal(inst, name)
	signals[inst] = signals[inst] or {}
	local s = signals[inst][name]
	if not s then
		s = { fns = {} }
		function s:Connect(fn)
			table.insert(self.fns, fn)
			return { Disconnect = function() end }
		end
		s.Once = s.Connect
		function s:Fire(...)
			for _, fn in self.fns do
				task.spawn(fn, ...)
			end
		end
		function s:Wait()
			return task.wait(1e9)
		end
		signals[inst][name] = s
	end
	return s
end
for _, ev in { "Died", "HealthChanged", "Running", "MoveToFinished" } do
	roblox.implementProperty("Humanoid", ev, function(self)
		return signal(self, ev)
	end)
end
for _, ev in { "Destroying", "AncestryChanged", "ChildAdded", "ChildRemoved", "DescendantAdded", "Changed" } do
	roblox.implementProperty("Instance", ev, function(self)
		return signal(self, ev)
	end)
end
roblox.implementProperty("BasePart", "Touched", function(self)
	return signal(self, "Touched")
end)
roblox.implementProperty("RemoteEvent", "OnServerEvent", function(self)
	return signal(self, "OnServerEvent")
end)
roblox.implementProperty("RemoteFunction", "OnServerInvoke", function() return nil end, function() end)
roblox.implementProperty("BindableEvent", "Event", function(self)
	return signal(self, "Event")
end)
roblox.implementMethod("BindableEvent", "Fire", function(self, ...)
	signal(self, "Event"):Fire(...)
end)
roblox.implementMethod("Instance", "GetAttributeChangedSignal", function(self, name)
	return signal(self, "attr:" .. name)
end)
roblox.implementMethod("Instance", "GetPropertyChangedSignal", function(self, name)
	return signal(self, "prop:" .. name)
end)

local fxCounts = {}
local blinkEvents = {}
local lastBlink = {}
roblox.implementMethod("RemoteEvent", "FireClient", function(self, player, kind, a, b)
	if self.Name == "FX" and type(kind) == "string" then
		fxCounts[kind] = (fxCounts[kind] or 0) + 1
		-- (every player gets the same FX; keep one per position)
		if kind == "Blink" and typeof(b) == "Vector3" and lastBlink[1] ~= b then
			lastBlink[1] = b
			table.insert(blinkEvents, { from = a, to = b })
		end
	end
end)
roblox.implementMethod("RemoteEvent", "FireAllClients", function() end)

local moveGoals = setmetatable({}, { __mode = "k" })
roblox.implementMethod("Humanoid", "MoveTo", function(self, pos)
	moveGoals[self] = pos
end)
roblox.implementMethod("Humanoid", "SetStateEnabled", function() end)
roblox.implementMethod("Humanoid", "ChangeState", function() end)
roblox.implementMethod("Humanoid", "TakeDamage", function(self, amount)
	self.Health = math.max(0, self.Health - amount)
end)
roblox.implementMethod("BasePart", "SetNetworkOwner", function() end)
roblox.implementMethod("BasePart", "ApplyImpulse", function() end)

----------------------------------------------------------------------
-- the place + sandbox
----------------------------------------------------------------------
local game = roblox.deserializePlace(fs.readFile("badie.rblx.rbxl"))
local ws = game:GetService("Workspace")
local currentArena -- physics queries answer for the arena being simulated

roblox.implementMethod("Workspace", "GetServerTimeNow", function()
	return clock
end)

local req = Env.new(game, { task = task, os = simOs })
local MapBuilder = req(game.ServerScriptService.Server.Systems.MapBuilder)
local ArenaNav = req(game.ServerScriptService.Server.Lib.ArenaNav)
ws.World:Destroy()
-- (MapBuilder.init yields between build phases: run it as a thread and pump the scheduler)
local built = false
task.spawn(function()
	MapBuilder.init()
	built = true
end)
for _ = 1, 4000 do
	if built then
		break
	end
	clock += DT
	runDue()
end
assert(built, "MapBuilder.init never finished")
print("arenas built: " .. #MapBuilder.arenas)

-- physics queries from the arena's own footprints (what ArenaNav builds)
roblox.implementMethod("Workspace", "Spherecast", function(_, origin, radius, dir)
	if currentArena and not ArenaNav.clearLine(currentArena, origin, origin + dir, radius) then
		return { Position = origin + dir * 0.5, Instance = nil }
	end
	return nil
end)
roblox.implementMethod("Workspace", "Raycast", function(_, origin, dir)
	if dir.Y < -1 then
		-- floor under a point: the arena floor, or a perch top we placed someone on
		return { Position = V(origin.X, origin.Y - 3, origin.Z) }
	end
	if currentArena and not ArenaNav.clearLine(currentArena, origin, origin + dir, 0.1) then
		return { Position = origin + dir * 0.5 }
	end
	return nil
end)

local Net = req(game.ReplicatedStorage.Shared.Net)
Net.init()
local PlayerData = req(game.ServerScriptService.Server.Systems.PlayerData)
local Progression = req(game.ServerScriptService.Server.Systems.Progression)
local fakeData = {
	level = 60, xp = 0, rebirths = 0, coins = 0, gems = 0, perks = {}, stats = {}, upgrades = {},
	weapons = {}, abilities = {}, equipped = {}, quests = {}, achievements = {}, evolved = {},
	mapWins = {}, bestEndless = 0, firstWinDay = 0, bestWave = 0,
}
for k, v in PlayerData do
	if type(v) == "function" then
		PlayerData[k] = function()
			return nil
		end
	end
end
PlayerData.get = function()
	return fakeData
end
PlayerData.loadout = function()
	return { "Heal", "Shockwave", "Nuke" }
end
PlayerData.abilityLevel = function()
	return 1
end
PlayerData.addCoins = function(_, n)
	return n
end
PlayerData.addGems = function(_, n)
	return n
end
for k, v in Progression do
	if type(v) == "function" then
		Progression[k] = function()
			return nil
		end
	end
end
local Matches = req(game.ServerScriptService.Server.Systems.Matches)
for _, name in { "giveTools", "clearTools", "applySpeed", "pushAbilityState" } do
	Matches[name] = function() end
end

----------------------------------------------------------------------
-- fake players
----------------------------------------------------------------------
local function makePlayer(name)
	local char = roblox.Instance.new("Model")
	char.Name = name
	local root = roblox.Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = V(2, 2, 1)
	root.Parent = char
	char.PrimaryPart = root
	local hum = roblox.Instance.new("Humanoid")
	hum.MaxHealth = 100
	hum.Health = 100
	hum.Parent = char
	char.Parent = ws
	local attrs = {}
	local p = {
		Name = name,
		DisplayName = name,
		UserId = #name,
		Parent = game:GetService("Players"),
		Character = char,
		SetAttribute = function(_, k, v)
			attrs[k] = v
		end,
		GetAttribute = function(_, k)
			return attrs[k]
		end,
		Kick = function() end,
		LoadCharacter = function() end,
	}
	return p
end

----------------------------------------------------------------------
-- 2D physics: enemies walk to their MoveTo goal and slide along walls
----------------------------------------------------------------------
local function obstacleFootprints(arena)
	-- reuse ArenaNav's grid: test a body disc at a point
	return function(p, r)
		return not ArenaNav.clearLine(arena, p, p, r)
	end
end

local function stepEnemies(match, blocked)
	for _, e in Matches.allEnemies(match) do
		if not e.dead and e.root.Parent then
			local hum, root = e.hum, e.root
			local goal = moveGoals[hum]
			local pos = root.CFrame.Position
			if goal and hum.WalkSpeed > 0 then
				local d = V(goal.X - pos.X, 0, goal.Z - pos.Z)
				if d.Magnitude > 0.2 then
					local step = d.Unit * math.min(hum.WalkSpeed * DT, d.Magnitude)
					local r = math.min(root.Size.X, root.Size.Z) / 2
					local nextPos = pos + step
					if blocked(nextPos, r) then
						local moved = false
						for _, s in { V(step.X, 0, 0), V(0, 0, step.Z) } do
							if s.Magnitude > 0.01 and not blocked(pos + s, r) then
								nextPos = pos + s
								moved = true
								break
							end
						end
						if not moved then
							nextPos = pos
						end
					end
					root.CFrame = CF.lookAt(nextPos, nextPos + d) * CF.new()
					e.model:PivotTo(root.CFrame)
				end
			end
			if hum.Health <= 0 and not e.diedFired then
				e.diedFired = true
				signal(hum, "Died"):Fire()
			end
		end
	end
end

----------------------------------------------------------------------
-- run every arena
----------------------------------------------------------------------
local report = {}
for ai, arena in MapBuilder.arenas do
	currentArena = arena
	local blocked = obstacleFootprints(arena)
	fxCounts = {}
	local o = arena.origin
	local players = { makePlayer("Holder" .. ai), makePlayer("Roamer" .. ai), makePlayer("Percher" .. ai) }
	local ok, err = nil, "startMatch never returned"
	task.spawn(function()
		ok, err = Matches.startMatch(players, { map = arena.mapId, difficulty = "Normal" })
	end)
	for _ = 1, 200 do
		if ok ~= nil then
			break
		end
		clock += DT
		runDue()
	end
	if not ok then
		fail(arena.mapId .. " startMatch", err)
		continue
	end
	local match = Matches.getMatch(players[1])
	if FROM > 1 then
		match.wave = FROM - 1
	end
	-- the AI loop (Matches.start) runs as its own thread, like on the server
	local aiThread = coroutine.create(Matches.start)
	resume(aiThread)
	-- a perch top for the third player: the highest walkable spot in the arena's lanes' area
	local perch = nil
	for _, d in arena.model:GetDescendants() do
		if d:IsA("BasePart") and d.CanCollide and (d.Name == "Deck" or d.Name == "StationDeck" or d.Name == "PierDeck" or d.Name == "MezzanineFloor" or d.Name == "CryptRoof" or d.Name == "MesaCrust" or d.Name == "Mezzanine") then
			perch = d.CFrame.Position + V(0, d.Size.Y / 2 + 3, 0)
			break
		end
	end
	local maxWave, spawned, killed, worstHp = 0, 0, 0, 1
	local hitsOnHer = 0
	local traitBlinks, hops = 0, 0
	blinkEvents = {}
	local seen = {}
	local t0 = clock
	local nextShot = 0
	while clock - t0 < SECONDS and match.alive do
		clock += DT
		-- players: one by the stage, one running laps, one up on a perch
		local holder, roamer, percher = players[1].Character, players[2].Character, players[3].Character
		holder:PivotTo(CF.new(o + V(0, 3, 13)))
		local a = (clock - t0) * 0.35
		roamer:PivotTo(CF.new(o + V(math.cos(a) * 52, 3, math.sin(a) * 52)))
		if perch then
			percher:PivotTo(CF.new(perch))
		end
		stepEnemies(match, blocked)
		runDue()
		-- who blinked? a Ninjaccino using its trait, or anything else being hopped out of a jam
		for _, ev in blinkEvents do
			local best, bestD = nil, 4
			for _, e in Matches.allEnemies(match) do
				local d = (V(e.root.CFrame.X, 0, e.root.CFrame.Z) - V(ev.to.X, 0, ev.to.Z)).Magnitude
				if d < bestD then
					best, bestD = e, d
				end
			end
			if best and best.traits.Blink then
				traitBlinks += 1
			else
				hops += 1
				if process.env.SIMAI_DEBUG then
					print(string.format("    hop: %s from (%.0f, %.0f) to (%.0f, %.0f)", best and best.id or "?", ev.from.X - o.X, ev.from.Z - o.Z, ev.to.X - o.X, ev.to.Z - o.Z))
				end
			end
		end
		blinkEvents = {}
		-- shooting: each player hits the nearest enemy within 90 studs (weak on purpose: some
		-- enemies must get through and attack her so that path runs too)
		if clock >= nextShot then
			nextShot = clock + 0.9
			for _, p in players do
				local best, bestD = nil, 90
				for _, e in Matches.allEnemies(match) do
					if not e.dead then
						local d = (e.root.CFrame.Position - p.Character.PrimaryPart.CFrame.Position).Magnitude
						if d < bestD then
							best, bestD = e, d
						end
					end
				end
				if best then
					-- (players' weapons get upgraded as waves go on)
					local dmg = 22 * (1 + 0.16 * math.max(0, (match.wave or 1) - 1))
					local okD, errD = pcall(Matches.damageEnemy, match, best, dmg, p)
					if not okD then
						fail("damageEnemy", errD)
					end
				end
			end
		end
		for _, e in Matches.allEnemies(match) do
			if not seen[e] then
				seen[e] = true
				spawned += 1
			end
		end
		maxWave = math.max(maxWave, match.wave or 0)
		worstHp = math.min(worstHp, (match.baddieHp or 0) / (match.baddieMax or 1))
		if ENDURE and match.baddieMax and match.baddieHp < match.baddieMax then
			hitsOnHer += 1
			match.baddieHp = match.baddieMax
		end
	end
	for e in seen do
		if e.dead then
			killed += 1
		end
	end
	if process.env.SIMAI_DEBUG then
		for _, e in Matches.allEnemies(match) do
			if not e.dead then
				local p = e.root.CFrame.Position - o
				print(string.format("    alive: %-12s at (%.0f, %.0f) r %.0f hp %d/%d route %s wp %s", e.id, p.X, p.Z, V(p.X, 0, p.Z).Magnitude, e.hum.Health, e.hum.MaxHealth, tostring(e.route ~= nil), tostring(e.wp)))
			end
		end
	end
	local line = string.format(
		"%s %-12s waves reached %d, enemies %d (killed %d), Baddie low %d%%, ticks she took damage %d, ninja blinks %d, last-resort hops %d",
		arena.model.Name, arena.mapId, maxWave, spawned, killed, math.floor(worstHp * 100), hitsOnHer, traitBlinks, hops
	)
	table.insert(report, line)
	print(line)
	pcall(Matches.endMatch, match, "Test")
	for _ = 1, 40 do
		clock += DT
		runDue()
	end
end

----------------------------------------------------------------------
-- two squads, same map: the second gets a free slot re-dressed (yielding) while the first plays
----------------------------------------------------------------------
do
	local mapId = "HauntedProm"
	local squadA = { makePlayer("A1"), makePlayer("A2") }
	local squadB = { makePlayer("B1"), makePlayer("B2") }
	local okA, okB = nil, nil
	task.spawn(function()
		okA = Matches.startMatch(squadA, { map = mapId, difficulty = "Normal" })
	end)
	for _ = 1, 100 do
		clock += DT
		runDue()
	end
	local matchA = Matches.getMatch(squadA[1])
	task.spawn(function()
		okB = Matches.startMatch(squadB, { map = mapId, difficulty = "Normal" })
	end)
	local t0 = clock
	while okB == nil and clock - t0 < 30 do
		clock += DT
		if matchA then
			currentArena = matchA.arena
			stepEnemies(matchA, obstacleFootprints(matchA.arena))
		end
		runDue()
	end
	local matchB = Matches.getMatch(squadB[1])
	assert(okA and okB and matchA and matchB, "both squads should get a match")
	assert(matchA.arena ~= matchB.arena, "the two matches must use different arena slots")
	assert(matchB.arena.mapId == mapId and matchB.arena.model:GetAttribute("MapId") == mapId, "slot B must be re-dressed as " .. mapId)
	print(string.format("rebuild: squad B got %s re-dressed as %s in %.2f simulated s", matchB.arena.model.Name, mapId, clock - t0))
	-- both play side by side for a minute
	local t1 = clock
	local spawnedB = 0
	local seenB = {}
	while clock - t1 < 60 do
		clock += DT
		for _, m in { matchA, matchB } do
			if m.alive then
				currentArena = m.arena
				stepEnemies(m, obstacleFootprints(m.arena))
			end
		end
		runDue()
		for _, e in Matches.allEnemies(matchB) do
			if not seenB[e] then
				seenB[e] = true
				spawnedB += 1
			end
		end
	end
	print(string.format("rebuild: both matches ran side by side for 60 s (match B spawned %d enemies)", spawnedB))
	pcall(Matches.endMatch, matchA, "Test")
	pcall(Matches.endMatch, matchB, "Test")
end

print(#errors .. " runtime error(s)")
if #errors > 0 then
	process.exit(1)
end
