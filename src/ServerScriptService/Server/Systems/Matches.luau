-- Matches: arena allocation, wave director, enemy AI + traits, bosses, the Baddie,
-- combos / XP / quest hooks, rewards and game over.
local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)

local Systems = script.Parent
local PlayerData = require(Systems.PlayerData)
local Progression = require(Systems.Progression)
local MapBuilder = require(Systems.MapBuilder)
local Models = require(Shared.Models)
local Guard = require(Systems.Parent.Lib.Guard)
local ArenaNav = require(Systems.Parent.Lib.ArenaNav)

local Matches = {}
Matches.MatchEnded = Util.Signal()

local matches = {} -- [id] = match
local playerMatch = {} -- [player] = match
local reserved = {} -- [player] = true while a startMatch call places them (it can yield)
local nextId = 0

local STAGE_RADIUS = 6.5
local SAMPLE_HEIGHTS = { -0.6, 0, 0.6 }
local DEATH_TIME = 0.9 -- enemy corpses stay this long for the client death animation
local ELEVATED = 4.5 -- players standing this much higher than an enemy are out of its melee reach
local STUCK_CHECK = 1.6 -- seconds between "is this enemy actually getting anywhere?" checks

local function now()
	return os.clock()
end

----------------------------------------------------------------------
-- small helpers
----------------------------------------------------------------------
local function aliveCharacter(player)
	local char = player.Character
	if not char then
		return nil
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart")
	if hum and root and hum.Health > 0 then
		return char, hum, root
	end
	return nil
end
Matches.aliveCharacter = aliveCharacter

local function playerPositions(match)
	local out = {}
	for _, p in match.playerList do
		local _, _, root = aliveCharacter(p)
		if root then
			table.insert(out, root.Position)
		end
	end
	return out
end

function Matches.getMatch(player)
	return playerMatch[player]
end

function Matches.fireMatch(match, remoteName, ...)
	local remote = Net.get(remoteName)
	for _, p in match.playerList do
		if p.Parent and playerMatch[p] == match then
			remote:FireClient(p, ...)
		end
	end
end
local fireMatch = Matches.fireMatch

function Matches.announce(match, text, colorName, big)
	fireMatch(match, "Announce", text, colorName or "White", big == true)
end
local announce = Matches.announce

local function quote(match, category)
	local list = Config.Baddie.Quotes[category]
	if not list or not match.baddieModel then
		return
	end
	match.lastQuote = now()
	fireMatch(match, "FX", "Quote", match.baddieModel:FindFirstChild("Head"), list[math.random(#list)])
end

-- what she does when nothing special is happening: dance through every wave, chill in between
local function baseMood(match)
	return if match.state == "Wave" then "Dance" else "Idle"
end

local function setMood(match, mood, duration)
	local m = match.baddieModel
	if not m then
		return
	end
	match.moodToken = (match.moodToken or 0) + 1
	local token = match.moodToken
	m:SetAttribute("Mood", mood)
	if duration then
		task.delay(duration, function()
			if match.moodToken == token and match.alive and match.state ~= "Downed" and m.Parent then
				m:SetAttribute("Mood", baseMood(match))
			end
		end)
	end
end

function Matches.enemyCenter(e)
	return e.root.CFrame:PointToWorldSpace(e.centerOffset)
end

local function bump(model, attr)
	model:SetAttribute(attr, (model:GetAttribute(attr) or 0) + 1)
end

----------------------------------------------------------------------
-- tools / speed / abilities
----------------------------------------------------------------------
local function ownedWeaponIds(player)
	local ids = {}
	for _, id in Util.sortedKeys(Config.Weapons) do
		if PlayerData.ownsWeapon(player, id) then
			table.insert(ids, id)
		end
	end
	return ids
end

function Matches.clearTools(player)
	for _, container in { player:FindFirstChildOfClass("Backpack"), player.Character } do
		if container then
			for _, t in container:GetChildren() do
				if t:IsA("Tool") and t:GetAttribute("WeaponId") then
					t:Destroy()
				end
			end
		end
	end
end

function Matches.giveTools(player)
	local backpack = player:FindFirstChildOfClass("Backpack") or player:WaitForChild("Backpack", 5)
	if not backpack then
		return
	end
	Matches.clearTools(player)
	-- hand everything over, then put the best gun straight in their hands
	local data = PlayerData.get(player)
	local skin = player:GetAttribute("WeaponSkin")
	local best, bestScore = nil, -math.huge
	for _, id in ownedWeaponIds(player) do
		local def = Config.Weapons[id]
		local level = PlayerData.weaponLevel(player, id)
		local evolved = data ~= nil and data.evolved[id] == true
		local tool = Models.weaponTool(id, { level = level, evolved = evolved, skin = skin })
		tool.Parent = backpack
		local score = if def.Kind == "Melee" then -1 elseif def.PassKey then 5000 else def.Price
		score += level * 400 + (if evolved then 20000 else 0)
		if score > bestScore then
			best, bestScore = tool, score
		end
	end
	local _, hum = aliveCharacter(player)
	if best and hum then
		task.defer(function()
			if best.Parent == backpack and hum.Parent and hum.Health > 0 then
				hum:EquipTool(best)
			end
		end)
	end
end

-- walk speed (Zoomies upgrade) + max HP (Thick Skin perk)
function Matches.applySpeed(player)
	local _, hum = aliveCharacter(player)
	if not hum then
		return
	end
	local data = PlayerData.get(player)
	local level = if data then data.upgrades.Speed or 0 else 0
	hum.WalkSpeed = Config.BaseWalkSpeed + level * Config.Upgrades.Speed.PerLevel
	local maxHp = math.floor(100 * (1 + Util.perk(data and data.perks, "ThickSkin") / 100))
	if hum.MaxHealth ~= maxHp then
		local full = hum.Health >= hum.MaxHealth - 0.5
		hum.MaxHealth = maxHp
		if full then
			hum.Health = maxHp
		end
	end
end

-- everything that multiplies a player's damage (Power upgrade, rebirths, perk, hype)
function Matches.damageMultiplier(player)
	local data = PlayerData.get(player)
	if not data then
		return 1
	end
	local m = 1 + (data.upgrades.Power or 0) * Config.Upgrades.Power.PerLevel
	m *= 1 + (data.rebirths or 0) * Config.Rebirth.DamageBonus + Util.perk(data.perks, "Powerhouse") / 100
	local match = playerMatch[player]
	local st = match and match.stats[player]
	if st and st.hypeUntil > now() then
		m *= 1 + st.hypeDamage
	end
	return m
end

function Matches.critBonus(player)
	local data = PlayerData.get(player)
	return if data then Util.perk(data.perks, "CritQueen") / 100 else 0
end

local function newStats(player)
	local data = PlayerData.get(player)
	local loadout = PlayerData.loadout(player)
	local levels = {}
	for i, id in loadout do
		levels[i] = PlayerData.abilityLevel(player, id)
	end
	return {
		kills = 0,
		coins = 0,
		xp = 0,
		gems = 0,
		bossKills = 0,
		eliteKills = 0,
		nukeCharge = 0,
		loadout = loadout,
		abilityLevels = levels,
		abilityReady = { 0, 0, 0 },
		hypeUntil = 0,
		hypeDamage = 0,
		hypeFireRate = 0,
		newBest = false,
		combo = 0,
		comboExpire = 0,
		bestCombo = 0,
		multi = 0,
		lastKillT = 0,
		levelStart = if data then data.level else 1,
		xpStart = if data then data.xp else 0,
	}
end

function Matches.getStats(player)
	local match = playerMatch[player]
	return match and match.stats[player]
end

function Matches.nukeNeed(st)
	for i, id in st.loadout do
		if id == "Nuke" then
			return Util.abilityStats("Nuke", st.abilityLevels[i]).Charge
		end
	end
	return nil
end

function Matches.pushAbilityState(player)
	local match = playerMatch[player]
	local st = match and match.stats[player]
	if not st then
		return
	end
	Net.get("AbilityState"):FireClient(player, {
		slots = st.loadout,
		levels = st.abilityLevels,
		ready = st.abilityReady,
		nukeCharge = st.nukeCharge,
		nukeNeed = Matches.nukeNeed(st) or 0,
		hypeUntil = st.hypeServerUntil or 0,
	})
end

-- coins earned inside a match (map + difficulty + passes + rebirths; counts toward quests)
local function giveCoins(match, player, amount)
	local st = match.stats[player]
	if not st or not player.Parent then
		return 0
	end
	local granted = PlayerData.addCoins(player, amount * (match.rewardMult or 1), true)
	st.coins += granted
	local data = PlayerData.get(player)
	if data then
		data.stats.coinsEarned = (data.stats.coinsEarned or 0) + granted
	end
	Progression.progress(player, "Coins", granted)
	return granted
end
Matches.giveCoins = giveCoins

local function giveGems(match, player, amount)
	local st = match.stats[player]
	if not st or not player.Parent or amount <= 0 then
		return 0
	end
	local granted = PlayerData.addGems(player, amount, true)
	st.gems += granted
	if granted > 0 then
		Progression.progress(player, "Gems", granted)
	end
	return granted
end
Matches.giveGems = giveGems

local function giveXP(match, player, amount)
	local st = match.stats[player]
	if not st or not player.Parent then
		return
	end
	local data = PlayerData.get(player)
	if data then
		amount *= 1 + (data.rebirths or 0) * Config.Rebirth.XPBonus + Util.perk(data.perks, "Scholar") / 100
	end
	amount = math.floor(amount + 0.5)
	st.xp += amount
	Progression.addXP(player, amount)
end

----------------------------------------------------------------------
-- the Baddie
----------------------------------------------------------------------
local function baddieMaxHealth(playerList)
	local best, perk = 0, 0
	for _, p in playerList do
		local d = PlayerData.get(p)
		if d then
			best = math.max(best, d.upgrades.GlowUp or 0)
			perk = math.max(perk, Util.perk(d.perks, "GlowUpPlus"))
		end
	end
	return math.floor((Config.Baddie.BaseHealth + best * Config.Upgrades.GlowUp.PerLevel) * (1 + perk / 100))
end

local function setBaddieAttrs(match)
	if match.baddieModel then
		match.baddieModel:SetAttribute("Health", math.ceil(match.baddieHp))
		match.baddieModel:SetAttribute("MaxHealth", match.baddieMax)
	end
end

function Matches.healBaddie(match, fraction)
	if not match.alive or match.state == "Downed" or match.state == "Over" then
		return false
	end
	if match.baddieHp >= match.baddieMax then
		return false
	end
	match.baddieHp = math.min(match.baddieMax, match.baddieHp + match.baddieMax * fraction)
	if match.baddieHp > match.baddieMax * 0.5 then
		match.lowQuoted = false
	end
	setBaddieAttrs(match)
	fireMatch(match, "FX", "Heal", match.arena.origin + Vector3.new(0, 5, 0))
	return true
end

local onBaddieDown -- forward

local function damageBaddie(match, amount)
	if not match.alive or match.state == "Downed" or match.state == "Over" then
		return
	end
	if match.god then
		amount = 0
	end
	if match.shieldUntil and now() < match.shieldUntil then
		-- Bubble Shield soaks everything (throttled ripple so the client sees it working)
		local t = now()
		if t - (match.lastShieldFx or 0) > 0.3 then
			match.lastShieldFx = t
			fireMatch(match, "FX", "ShieldHit", match.arena.origin + Vector3.new(0, 4, 0))
		end
		return
	end
	match.baddieHp = math.max(0, match.baddieHp - amount)
	setBaddieAttrs(match)
	local t = now()
	if match.baddieModel and t - (match.lastHitAttr or 0) > 0.25 then
		match.lastHitAttr = t
		bump(match.baddieModel, "HitT")
	end
	if not match.lowQuoted and match.baddieHp > 0 and match.baddieHp < match.baddieMax * 0.3 then
		match.lowQuoted = true
		quote(match, "Low")
	elseif t - match.lastQuote > 7 and math.random() < 0.35 then
		quote(match, "Hit")
	end
	if match.baddieHp <= 0 then
		onBaddieDown(match)
	end
end

function Matches.revive(player)
	local match = playerMatch[player]
	if not match or not match.alive or match.state ~= "Downed" then
		return false
	end
	match.baddieHp = math.floor(match.baddieMax * 0.5)
	match.state = match.prevState or "Wave"
	setBaddieAttrs(match)
	setMood(match, "Hype", 3)
	for _, e in match.enemies do
		if not e.dead and Util.flat(e.root.Position - match.arena.origin).Magnitude < 22 then
			e.lastHitBy = nil
			e.hum.Health = 0
		end
	end
	fireMatch(match, "FX", "Heal", match.arena.origin + Vector3.new(0, 5, 0))
	announce(match, `{player.DisplayName} REVIVED THE BADDIE!`, "Pink", true)
	quote(match, "Revive")
	return true
end

----------------------------------------------------------------------
-- enemies
----------------------------------------------------------------------
local onEnemyDied -- forward
local finishMatch -- forward
local spawnEnemy -- forward

local function breakArmor(match, e)
	local pos = nil
	for _, d in e.model:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("Armor") then
			pos = pos or d.Position
			d:Destroy()
		end
	end
	fireMatch(match, "FX", "ArmorBreak", pos or Matches.enemyCenter(e), Config.Colors.Orange)
end

function Matches.damageEnemy(match, e, amount, player, opts)
	if e.dead or e.hum.Health <= 0 then
		return false
	end
	opts = opts or {}
	if player then
		e.lastHitBy = player
	end
	if opts.slow then
		e.slowUntil = now() + opts.slow
	end
	local crit = opts.canCrit == true and math.random() < Config.Economy.CritChance + (if player then Matches.critBonus(player) else 0)
	if crit then
		amount *= Config.Economy.CritMultiplier
	end
	local armored = false
	if e.armor and e.hum.Health > e.hum.MaxHealth * e.armor.BreakAt then
		amount *= 1 - e.armor.Reduction
		armored = true
	end
	amount = math.max(1, math.floor(amount + 0.5))
	e.hum:TakeDamage(amount)
	if e.armor and e.hum.Health > 0 and e.hum.Health <= e.hum.MaxHealth * e.armor.BreakAt then
		e.armor = nil
		breakArmor(match, e)
	end
	local t = now()
	if t - (e.lastHurtT or 0) > 0.1 then
		e.lastHurtT = t
		bump(e.model, "Hurt")
	end
	if player and player.Parent and not opts.noNumber then
		Net.get("FX"):FireClient(player, "Hit", Matches.enemyCenter(e) + Vector3.new(0, e.halfHeight, 0), amount, crit, armored)
	end
	return e.hum.Health <= 0
end

-- geometric "raycast" against enemies (treats each as a stack of spheres). Forgiving on purpose.
function Matches.rayEnemies(match, origin, dir, range, maxHits)
	local hits = {}
	for _, e in match.enemies do
		if not e.dead then
			local c = Matches.enemyCenter(e)
			local bestPerp, bestT = math.huge, nil
			for _, k in SAMPLE_HEIGHTS do
				local rel = (c + Vector3.new(0, k * e.halfHeight, 0)) - origin
				local t = rel:Dot(dir)
				if t > 0 and t <= range + e.hitRadius then
					local perp = (rel - dir * t).Magnitude
					if perp < bestPerp then
						bestPerp, bestT = perp, t
					end
				end
			end
			if bestT and bestPerp <= e.hitRadius then
				table.insert(hits, { e = e, t = bestT })
			end
		end
	end
	if #hits == 0 then
		-- light aim assist (great on mobile)
		local bestDot, bestE, bestDist = 0.985, nil, nil
		for _, e in match.enemies do
			if not e.dead then
				local rel = Matches.enemyCenter(e) - origin
				local dist = rel.Magnitude
				if dist > 0.1 and dist <= range then
					local d = rel.Unit:Dot(dir)
					if d > bestDot then
						bestDot, bestE, bestDist = d, e, dist
					end
				end
			end
		end
		if bestE then
			hits = { { e = bestE, t = bestDist } }
		end
	end
	table.sort(hits, function(a, b)
		return a.t < b.t
	end)
	local out = {}
	for i = 1, math.min(maxHits, #hits) do
		out[i] = hits[i]
	end
	return out
end

function Matches.enemiesNear(match, pos, radius)
	local list = {}
	for _, e in match.enemies do
		if not e.dead and (Matches.enemyCenter(e) - pos).Magnitude <= radius + e.hitRadius then
			table.insert(list, e)
		end
	end
	return list
end

function Matches.allEnemies(match)
	local list = {}
	for _, e in match.enemies do
		if not e.dead then
			table.insert(list, e)
		end
	end
	return list
end

local function explodeAt(match, pos, radius, damage, creditPlayer)
	fireMatch(match, "FX", "Boom", pos, radius, Config.Colors.Orange)
	for _, other in Matches.enemiesNear(match, pos, radius) do
		Matches.damageEnemy(match, other, damage, creditPlayer, { noNumber = creditPlayer == nil })
	end
end

local function hurtPlayer(tg, amount, knock)
	tg.hum:TakeDamage(amount)
	if knock then
		Net.get("FX"):FireClient(tg.player, "Knock", knock)
	else
		Net.get("FX"):FireClient(tg.player, "Hurt")
	end
end

-- combo, multi-kill and killstreak bookkeeping. Returns the coin bonus fraction.
local function registerKill(match, killer)
	local st = match.stats[killer]
	local C = Config.Combo
	local t = now()
	st.combo = if t <= st.comboExpire then st.combo + 1 else 1
	st.comboExpire = t + C.Window
	st.bestCombo = math.max(st.bestCombo, st.combo)
	st.multi = if t - st.lastKillT <= C.MultiKillWindow then st.multi + 1 else 1
	st.lastKillT = t
	local bonus = math.min(C.MaxCoinBonus, st.combo * C.CoinBonusPerKill)
	Net.get("FX"):FireClient(killer, "Combo", st.combo, bonus, C.MultiKill[st.multi], C.Window)
	for _, s in C.Streaks do
		if st.combo == s.At then
			announce(match, `{killer.DisplayName}: {s.At} COMBO - {s.Text}!`, s.Color, false)
			Net.get("FX"):FireClient(killer, "Streak", s.Text, s.Color, s.At)
		end
	end
	Progression.recordCombo(killer, st.combo)
	return bonus
end

onEnemyDied = function(match, e)
	if e.dead then
		return
	end
	e.dead = true
	match.enemies[e.model] = nil
	match.enemyCount = math.max(0, match.enemyCount - 1)
	local pos = e.root.Position
	-- freeze the corpse for the client death animation
	e.root.Anchored = true
	e.root.CanCollide = false
	e.model:SetAttribute("Dead", true)
	if match.alive then
		local killer = e.lastHitBy
		local effect = if killer and killer.Parent then killer:GetAttribute("KillEffect") else nil
		fireMatch(match, "FX", "Poof", pos, if e.elite then Config.Elites.Color else (Config.FamilyColors[e.def.Family] or Config.Colors.White), e.boss, effect)
		if killer and killer.Parent and playerMatch[killer] == match and match.stats[killer] then
			local st = match.stats[killer]
			st.kills += 1
			local need = Matches.nukeNeed(st)
			if need then
				st.nukeCharge = math.min(need, st.nukeCharge + 1)
			end
			local bonus = registerKill(match, killer)
			local reward = e.def.Reward * (if e.elite then Config.Elites.Reward else 1)
			local coins = giveCoins(match, killer, reward * (1 + bonus))
			PlayerData.addKill(killer)
			Progression.recordKill(killer, e.def.Family, e.boss)
			local L = Config.Levels
			local xp = if e.boss then L.XPBossKill elseif e.elite or e.def.Health >= 200 then L.XPEliteKill else L.XPKill
			giveXP(match, killer, xp)
			-- gems: bosses + elites always, everything else sometimes (Gem Finder perk raises the odds)
			local G = Config.Gems
			local gems = 0
			if e.boss then
				gems = G.Boss
			elseif e.elite then
				gems = G.Elite
				st.eliteKills += 1
				local data = PlayerData.get(killer)
				if data then
					data.stats.elites = (data.stats.elites or 0) + 1
				end
				Progression.progress(killer, "Elite", 1)
			else
				local data = PlayerData.get(killer)
				local chance = G.KillChance * (1 + Util.perk(data and data.perks, "GemFinder") / 100)
				if math.random() < chance then
					gems = 1
				end
			end
			local gemsGiven = if gems > 0 then giveGems(match, killer, gems * (match.gemMult or 1)) else 0
			Net.get("FX"):FireClient(killer, "Coin", pos + Vector3.new(0, 3, 0), coins, xp)
			if gemsGiven > 0 then
				Net.get("FX"):FireClient(killer, "GemDrop", pos + Vector3.new(0, 3, 0), gemsGiven)
			end
			Matches.pushAbilityState(killer)
		end
		if e.def.Explodes and not e.selfDestruct and killer then
			-- popping a pizza near a crowd = chain reaction
			explodeAt(match, pos, e.def.ExplodeRadius or 12, e.def.Damage, killer)
		end
		local split = e.def.Traits and e.def.Traits.Split
		if split and match.enemyCount < Config.MaxAliveEnemies + 6 then
			local ground = Vector3.new(pos.X, match.arena.origin.Y, pos.Z)
			for i = 1, split.Count do
				local a = (i / split.Count) * math.pi * 2
				local ok, err = pcall(spawnEnemy, match, split.Into, false, ground + Vector3.new(math.cos(a) * 2.5, 0, math.sin(a) * 2.5))
				if not ok then
					warn("[Matches] split failed: " .. tostring(err))
				end
			end
		end
		if e.boss then
			if match.boss == e then
				match.boss = nil
				for _, other in match.enemies do
					if other.boss and not other.dead then
						match.boss = other
						break
					end
				end
			end
			local bonus = Config.Economy.BossKillBonus
			announce(match, `{e.def.Name} DEFEATED! +{bonus} coins each`, "Yellow", true)
			fireMatch(match, "FX", "BossDown", pos, e.def.Name)
			setMood(match, "Hype", 3.5)
			quote(match, "BossKill")
			for _, p in match.playerList do
				if p.Parent and match.stats[p] then
					giveCoins(match, p, bonus)
					match.stats[p].bossKills += 1
					Progression.progress(p, "Boss", 1)
					if p ~= e.lastHitBy then
						local g = giveGems(match, p, 2 * (match.gemMult or 1))
						if g > 0 then
							Net.get("FX"):FireClient(p, "GemDrop", pos + Vector3.new(0, 4, 0), g)
						end
					end
				end
			end
		end
	end
	local model = e.model
	task.delay(DEATH_TIME, function()
		model:Destroy()
	end)
end

spawnEnemy = function(match, id, isBoss, atPosition, allowElite, lane)
	local def = if isBoss then Config.Bosses[id] else Config.Enemies[id]
	if not def or not match.alive then
		return nil
	end
	local arena = match.arena
	local diff = match.diffDef or Config.Difficulties.Normal
	local E = Config.Elites
	local wave = math.max(1, match.wave)
	local elite = allowElite == true
		and not isBoss
		and wave >= E.FromWave
		and math.random() < diff.EliteChance + E.ChancePerWave * wave
	local model, hum, root = Models.enemy(def.Model, if elite then E.Scale else 1)
	local pos = atPosition
	if not pos then
		-- out of a spawn tunnel (never next to a player), along one of the arena's lanes
		lane = lane or ArenaNav.pickLane(arena, wave, isBoss, playerPositions(match))
		pos = ArenaNav.spawnPoint(lane)
	elseif not lane then
		-- summons / splits: never inside a sealed-off area (Lava Rave's moat, behind a wall)
		pos = ArenaNav.snap(arena, pos, isBoss)
	end
	local rootH = model:GetAttribute("RootHeight") or 3
	local lookAt = Vector3.new(arena.origin.X + 0.01, pos.Y + rootH, arena.origin.Z)
	model:PivotTo(CFrame.lookAt(pos + Vector3.new(0, rootH, 0), lookAt))

	local W = Config.Waves
	local squad = #match.playerList
	local hpMult = (1 + W.HealthScalePerWave * (wave - 1)) * (1 + W.PlayerHealthScale * (squad - 1)) * diff.Health
	if diff.Ramp and wave > 20 then
		hpMult *= 1 + diff.Ramp * (wave - 20)
	end
	-- the first waves hit softer so brand-new players get a win before it gets spicy
	local dmgMult = (1 + W.DamageScalePerWave * (wave - 1)) * (W.EarlyDamage[wave] or 1) * diff.Damage
	local speedMult = math.min(W.MaxSpeedScale, 1 + W.SpeedScalePerWave * (wave - 1)) * diff.Speed
	if elite then
		hpMult *= E.Health
		dmgMult *= E.Damage
	end
	hum.MaxHealth = math.floor(def.Health * hpMult)
	hum.Health = hum.MaxHealth
	hum.WalkSpeed = def.Speed * speedMult

	local traits = def.Traits or {}
	model:SetAttribute("DisplayName", if elite then "ELITE " .. def.Name else def.Name)
	if elite then
		model:SetAttribute("Elite", true)
		-- gold sparkles + glow so elites read from across the arena
		local pe = Instance.new("ParticleEmitter")
		pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
		pe.Color = ColorSequence.new(E.Color, Color3.new(1, 1, 1))
		pe.LightEmission = 1
		pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0) })
		pe.Lifetime = NumberRange.new(0.5, 0.9)
		pe.Speed = NumberRange.new(1, 3)
		pe.SpreadAngle = Vector2.new(180, 180)
		pe.Rate = 14
		pe.Parent = root
		local light = Instance.new("PointLight")
		light.Color = E.Color
		light.Range = 10
		light.Brightness = 1.5
		light.Parent = root
	end
	model:SetAttribute("Family", def.Family)
	model:SetAttribute("IsBoss", isBoss == true)
	model:SetAttribute("EnemyId", id)
	model:SetAttribute("SpawnT", workspace:GetServerTimeNow())
	if traits.Flyer then
		model:SetAttribute("Flyer", true)
	end

	local bbCf, bbSize = model:GetBoundingBox()
	local t = now()
	local e = {
		model = model,
		hum = hum,
		root = root,
		def = def,
		id = id,
		boss = isBoss == true,
		traits = traits,
		armor = traits.Armor,
		damage = def.Damage * dmgMult,
		dmgMult = dmgMult,
		baseSpeed = hum.WalkSpeed,
		slowUntil = 0,
		frozenUntil = 0,
		elite = elite,
		lastAttack = 0,
		lastAbility = t,
		lastMove = 0,
		lastSpecial = t + math.random() * 2,
		centerOffset = root.CFrame:PointToObjectSpace(bbCf.Position),
		halfHeight = bbSize.Y / 2,
		hitRadius = math.max(math.max(bbSize.X, bbSize.Z) * 0.4 + 0.6, bbSize.Y * 0.3),
		reach = math.max(bbSize.X, bbSize.Z) * 0.5,
		lastHitBy = nil,
		dead = false,
		rootH = rootH, -- root height above the floor it stands on
		route = lane, -- lane being walked (ArenaNav); nil = straight at the Baddie
		wp = 1,
		needRoute = lane == nil, -- dropped somewhere (summon / split): find a lane point first
	}
	model.Parent = arena.enemiesFolder
	CollectionService:AddTag(model, "Enemy")
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	match.enemies[model] = e
	match.enemyCount += 1
	hum.Died:Connect(function()
		onEnemyDied(match, e)
	end)
	if e.boss then
		match.boss = e
		fireMatch(match, "FX", "BossIntro", def.Name, def.Tagline or "", Config.FamilyColors[def.Family] or Config.Colors.Red)
		fireMatch(match, "FX", "Shake", 1.2, 0.8)
		setMood(match, "Boss", 3)
		quote(match, "Boss")
	end
	return e
end

----------------------------------------------------------------------
-- boss abilities
----------------------------------------------------------------------
local function summon(match, e, minion, count)
	local base = Util.flat(e.root.Position) + Vector3.new(0, match.arena.origin.Y, 0)
	for _ = 1, count do
		if match.enemyCount >= Config.MaxAliveEnemies + 6 then
			break
		end
		local offset = Vector3.new(math.random(-9, 9), 0, math.random(-9, 9))
		local ok, err = pcall(spawnEnemy, match, minion, false, base + offset)
		if not ok then
			warn("[Matches] summon failed: " .. tostring(err))
		end
	end
	fireMatch(match, "FX", "Summon", e.root.Position, Config.FamilyColors[e.def.Family])
end

local function bossAbility(match, e, targets)
	local def = e.def
	local t = now()
	local pos = e.root.Position
	local origin = match.arena.origin
	bump(e.model, "Atk")
	if def.Ability == "Summon" then
		summon(match, e, def.Minion, def.MinionCount)
		fireMatch(match, "FX", "Roar", pos, def.Family)
	elseif def.Ability == "Stomp" then
		fireMatch(match, "FX", "Stomp", pos, def.StompRadius)
		for _, tg in targets do
			local delta = Util.flat(tg.root.Position - pos)
			if delta.Magnitude <= def.StompRadius then
				local dir = if delta.Magnitude > 0.1 then delta.Unit else Vector3.new(0, 0, 1)
				hurtPlayer(tg, def.StompDamage * e.dmgMult, dir * 70 + Vector3.new(0, 45, 0))
			end
		end
	elseif def.Ability == "Rally" then
		match.rallyUntil = t + def.RallyTime
		match.rallyMult = def.RallyMult
		summon(match, e, def.Minion, def.MinionCount)
		fireMatch(match, "FX", "Rally", pos, def.RallyTime)
		announce(match, "DJ DECAY DROPPED THE BEAT! Enemies are faster!", "Purple", false)
	elseif def.Ability == "Charge" then
		e.windupUntil = t + 1.1
		e.model:SetAttribute("Windup", true)
		-- aim the warning where it will actually run: its next lane point, else straight at her
		local aim = (e.route and e.route.points[e.wp]) or origin
		local dir = Util.flat(aim - pos)
		dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.new(0, 0, 1)
		fireMatch(match, "FX", "Telegraph", Vector3.new(pos.X, origin.Y, pos.Z), dir, math.min(90, Util.flat(aim - pos).Magnitude + 10), 9, 1.1)
		fireMatch(match, "FX", "Roar", pos, def.Family)
	elseif def.Ability == "Bombs" then
		local spots = { origin + Vector3.new(math.random(-6, 6), 0, math.random(-6, 6)) }
		for _, tg in targets do
			local p = tg.root.Position
			table.insert(spots, Vector3.new(p.X, origin.Y, p.Z))
		end
		while #spots < def.BombCount do
			local a = math.random() * math.pi * 2
			local r = 10 + math.random() * 22
			table.insert(spots, origin + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r))
		end
		for i = #spots, def.BombCount + 1, -1 do
			table.remove(spots, i)
		end
		for _, spot in spots do
			fireMatch(match, "FX", "Telegraph", spot, nil, def.BombRadius, nil, def.BombDelay)
		end
		fireMatch(match, "FX", "Roar", pos, def.Family)
		local dmg = def.BombDamage * e.dmgMult
		task.delay(def.BombDelay, function()
			if not match.alive or match.state == "Downed" then
				return
			end
			for _, spot in spots do
				fireMatch(match, "FX", "Boom", spot + Vector3.new(0, 1, 0), def.BombRadius, Config.Colors.Orange)
				if Util.flat(origin - spot).Magnitude <= def.BombRadius + STAGE_RADIUS * 0.5 then
					damageBaddie(match, dmg)
				end
				for _, p in match.playerList do
					local _, hum, root = aliveCharacter(p)
					if root and Util.flat(root.Position - spot).Magnitude <= def.BombRadius then
						hurtPlayer({ player = p, hum = hum, root = root }, dmg * Config.PlayerDamageScale * 0.6, nil)
					end
				end
			end
		end)
	end
end

----------------------------------------------------------------------
-- AI
----------------------------------------------------------------------
-- static arena geometry only: enemies, player-only barriers and non-collidable decor are skipped
-- (they don't collide with the Enemies group / RespectCanCollide)
local navParams = RaycastParams.new()
navParams.FilterType = Enum.RaycastFilterType.Include
navParams.RespectCanCollide = true
navParams.CollisionGroup = "Enemies"

-- can an enemy walk straight from `from` to `to`? (a body-wide sweep at knee-to-chest height)
local function canWalk(match, from, to, toBaddie, radius)
	local y = match.arena.origin.Y + 2.5
	local a = Vector3.new(from.X, y, from.Z)
	local delta = Vector3.new(to.X, y, to.Z) - a
	local len = delta.Magnitude - (if toBaddie then STAGE_RADIUS + 2 else 0)
	if len < 1 then
		return true
	end
	-- the arena's own footprints first: they include invisible enemy guards (Lava Rave's moat),
	-- which are CanQuery = false so player aim rays don't hit them, so spherecasts can't see them
	if not ArenaNav.clearLine(match.arena, a, a + delta.Unit * len, radius or 1.4) then
		return false
	end
	navParams.FilterDescendantsInstances = { match.arena.model }
	local ok, hit = pcall(workspace.Spherecast, workspace, a, radius or 1.4, delta.Unit * len, navParams)
	if not ok then
		hit = workspace:Raycast(a, delta.Unit * len, navParams)
	end
	return hit == nil
end

-- how high above the arena floor a player is standing (perches, ramps, the stage)
local function standingHeight(match, root)
	navParams.FilterDescendantsInstances = { match.arena.model }
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -40, 0), navParams)
	return if hit then hit.Position.Y - match.arena.origin.Y else 0
end

-- (re)join the arena's lanes from wherever the enemy is now
local function reroute(match, e, pos)
	local radius = if e.boss then ArenaNav.WIDE - 1 else 1.4
	e.route, e.wp = ArenaNav.entry(match.arena, pos, function(a, b, toBaddie)
		return canWalk(match, a, b, toBaddie, radius)
	end, nil, e.boss)
	e.needRoute = false
	e.chasing = false
end

-- an enemy that made no progress for STUCK_CHECK seconds
local function onStuck(match, e, targetKey, pos, t)
	if targetKey ~= nil then
		-- that player / decoy is behind a wall: forget them for a bit (the decoy for good) and
		-- go back to her
		e.ignore = e.ignore or {}
		e.ignore[targetKey] = if targetKey == "decoy" and match.decoy then match.decoy.untilT else t + 4
		e.needRoute = true
		return
	end
	e.stuck = (e.stuck or 0) + 1
	if e.stuck < 3 then
		e.needRoute = true -- maybe a lane point it can actually see
		return
	end
	-- last resort, so one wedged enemy can never stall a wave: hop to its next lane point
	e.stuck = 0
	local origin = match.arena.origin
	local goal = ArenaNav.goal(e, pos, match.arena)
	if not goal then
		local lane, i = ArenaNav.entry(match.arena, pos, nil, nil, e.boss)
		if lane then
			e.route, e.wp = lane, i
			goal = lane.points[i]
		end
	end
	if not goal then
		local away = Util.flat(pos - origin)
		away = if away.Magnitude > 0.1 then away.Unit else Vector3.new(0, 0, 1)
		goal = origin + away * (STAGE_RADIUS + 6)
	end
	local rootH = e.model:GetAttribute("RootHeight") or 3
	local to = Vector3.new(goal.X, origin.Y + rootH, goal.Z)
	fireMatch(match, "FX", "Blink", pos, to)
	e.root.CFrame = CFrame.lookAt(to, Vector3.new(origin.X + 0.01, to.Y, origin.Z))
	e.stopped = true
end

local function pizzaExplode(match, e)
	e.selfDestruct = true
	local pos = e.root.Position
	local radius = e.def.ExplodeRadius or 12
	fireMatch(match, "FX", "Boom", pos, radius, Config.Colors.Orange)
	if Util.flat(match.arena.origin - pos).Magnitude <= radius + STAGE_RADIUS then
		damageBaddie(match, e.damage)
	end
	for _, p in match.playerList do
		local _, hum, root = aliveCharacter(p)
		if root and (root.Position - pos).Magnitude <= radius then
			hurtPlayer({ player = p, hum = hum, root = root }, e.damage * Config.PlayerDamageScale * 0.5, nil)
		end
	end
	e.lastHitBy = nil
	e.hum.Health = 0
end

local function rangedAttack(match, e, target, ranged)
	local origin = match.arena.origin
	local from = Matches.enemyCenter(e) + Vector3.new(0, e.halfHeight * 0.4, 0)
	local to
	if target then
		local p = target.root.Position
		to = Vector3.new(p.X, origin.Y + 0.5, p.Z)
	else
		local a = math.random() * math.pi * 2
		to = origin + Vector3.new(math.cos(a) * 2, 0.5, math.sin(a) * 2)
	end
	local flight = math.clamp((to - from).Magnitude / ranged.Speed, 0.35, 1.4)
	fireMatch(match, "FX", "Lob", from, to, flight, ranged.Color)
	local damage = e.damage
	task.delay(flight, function()
		if not match.alive or match.state == "Downed" then
			return
		end
		fireMatch(match, "FX", "Splat", to, ranged.Radius, ranged.Color)
		if Util.flat(origin - to).Magnitude <= ranged.Radius + STAGE_RADIUS * 0.6 then
			damageBaddie(match, damage)
		end
		for _, p in match.playerList do
			local _, hum, root = aliveCharacter(p)
			if root and Util.flat(root.Position - to).Magnitude <= ranged.Radius + 1.5 then
				hurtPlayer({ player = p, hum = hum, root = root }, damage * Config.PlayerDamageScale, nil)
			end
		end
	end)
end

local function aiStep(match)
	if not match.alive then
		return
	end
	local t = now()
	local downed = match.state == "Downed"
	local baddiePos = match.arena.origin
	local groundY = match.arena.origin.Y
	local rally = if match.rallyUntil and t < match.rallyUntil then match.rallyMult or 1 else 1

	local targets = {}
	for _, p in match.playerList do
		local _, hum, root = aliveCharacter(p)
		if root and playerMatch[p] == match then
			table.insert(targets, { player = p, hum = hum, root = root, floor = standingHeight(match, root) })
		end
	end

	-- iterate a copy: bosses can summon (add enemies) mid-loop
	local list = Matches.allEnemies(match)

	-- disco auras
	local auras = {}
	for _, e in list do
		if e.traits.Aura then
			table.insert(auras, e)
		end
	end

	for _, e in list do
		if e.dead or not e.root.Parent or e.hum.Health <= 0 then
			continue
		end
		local pos = e.root.Position
		if pos.Y < groundY - 40 then
			e.lastHitBy = nil
			e.hum.Health = 0
			continue
		end
		if downed then
			e.hum.WalkSpeed = 0
			e.watchT = nil
			continue
		end
		-- Ice Queen: frozen solid (no moving, no attacking)
		if e.frozenUntil > t then
			if not e.frozen then
				e.frozen = true
				e.model:SetAttribute("Frozen", true)
				e.hum:MoveTo(pos)
			end
			e.hum.WalkSpeed = 0
			e.watchT = nil
			continue
		elseif e.frozen then
			e.frozen = false
			e.model:SetAttribute("Frozen", false)
			e.stopped = true
		end
		local traits = e.traits

		-- speed: slow / rally / aura / charge
		local speed = if t < e.slowUntil then e.baseSpeed * 0.5 else e.baseSpeed
		if not e.boss then
			speed *= rally
		end
		for _, a in auras do
			if a ~= e and (a.root.Position - pos).Magnitude <= a.traits.Aura.Radius then
				speed *= a.traits.Aura.SpeedMult
				break
			end
		end
		if e.chargeUntil then
			if t < e.chargeUntil then
				speed *= e.chargeMult or 2
			else
				e.chargeUntil = nil
				e.model:SetAttribute("Charging", false)
			end
		end

		-- boss wind-up (Spino): stand still, then charge
		if e.windupUntil then
			if t < e.windupUntil then
				e.hum.WalkSpeed = 0
				e.hum:MoveTo(pos)
				e.watchT = nil
				continue
			end
			e.windupUntil = nil
			e.model:SetAttribute("Windup", false)
			e.model:SetAttribute("Charging", true)
			e.chargeUntil = t + (e.def.ChargeTime or 1.2)
			e.chargeMult = e.def.ChargeMult or 3
			e.chargeHit = {}
			e.stopped = true -- force a fresh MoveTo below
			speed *= e.chargeMult
		end
		e.hum.WalkSpeed = speed

		if e.def.Ability and t - e.lastAbility >= (e.def.AbilityEvery or 8) then
			e.lastAbility = t
			bossAbility(match, e, targets)
		end

		-- a charging boss tramples players in its path
		if e.boss and e.chargeUntil and e.chargeHit then
			for _, tg in targets do
				if not e.chargeHit[tg.player] and Util.flat(tg.root.Position - pos).Magnitude <= e.reach * 0.8 + 3 then
					e.chargeHit[tg.player] = true
					local away = Util.flat(tg.root.Position - pos)
					away = if away.Magnitude > 0.1 then away.Unit else Vector3.new(1, 0, 0)
					hurtPlayer(tg, (e.def.ChargeDamage or 25) * e.dmgMult, away * 80 + Vector3.new(0, 40, 0))
				end
			end
		end

		-- healer pulse
		if traits.Healer and t - e.lastSpecial >= traits.Healer.Every then
			e.lastSpecial = t
			local healed = false
			for _, o in Matches.enemiesNear(match, pos, traits.Healer.Radius) do
				if o ~= e and o.hum.Health < o.hum.MaxHealth then
					local amount = o.hum.MaxHealth * traits.Healer.Amount * (if o.boss then 0.2 else 1)
					o.hum.Health = math.min(o.hum.MaxHealth, o.hum.Health + amount)
					healed = true
				end
			end
			if healed then
				bump(e.model, "Atk")
				fireMatch(match, "FX", "HealPulse", pos, traits.Healer.Radius)
			end
		end

		-- pick a target: nearby player (they get distracted) or the Baddie
		local aggro = (if e.boss then 14 else 9) + e.reach
		local target = nil
		local ignore = e.ignore
		-- the floor this enemy stands on (it may have followed someone up a ramp)
		local myFloor = pos.Y - e.rootH - groundY
		for _, tg in targets do
			-- players up on a perch are out of melee reach (spitters + flyers still go for them)
			if tg.floor - myFloor > ELEVATED and not traits.Ranged and not traits.Flyer then
				continue
			end
			if ignore and (ignore[tg.player] or 0) > t then
				continue
			end
			local d = Util.flat(tg.root.Position - pos).Magnitude
			if d < aggro then
				aggro = d
				target = tg
			end
		end
		local ranged = traits.Ranged
		local targetPos, reach
		-- Cardboard Baddie: regular enemies near the decoy go after it instead of her
		local decoy = match.decoy
		local onDecoy = not target
			and not e.boss
			and decoy ~= nil
			and t < decoy.untilT
			and not (ignore and (ignore.decoy or 0) > t)
			and Util.flat(decoy.pos - pos).Magnitude < decoy.radius
		if target then
			targetPos = target.root.Position
			reach = if ranged then ranged.Range * 0.6 else e.reach + 3
		elseif onDecoy then
			targetPos = decoy.pos
			reach = if ranged then ranged.Range * 0.6 else e.reach + 2.5
		else
			targetPos = baddiePos
			reach = if ranged then ranged.Range else e.reach + STAGE_RADIUS
		end
		local flatDelta = Util.flat(targetPos - pos)
		local dist = flatDelta.Magnitude

		-- heading for her: walk the arena's lanes around walls instead of beelining
		local targetKey = if target then target.player elseif onDecoy then "decoy" else nil
		local moveGoal = nil
		if targetKey == nil then
			if e.needRoute or e.chasing then
				reroute(match, e, pos)
			end
			moveGoal = ArenaNav.goal(e, pos, match.arena)
		else
			e.chasing = true
		end

		-- charge trait (regular enemies)
		local charge = traits.Charge
		if charge and not e.chargeUntil and dist <= charge.Range and dist > reach + 3 and t - e.lastSpecial >= charge.Every then
			e.lastSpecial = t
			e.chargeUntil = t + charge.Time
			e.chargeMult = charge.Mult
			e.model:SetAttribute("Charging", true)
			e.stopped = true
			fireMatch(match, "FX", "Dash", pos, Config.FamilyColors[e.def.Family])
		end

		-- blink trait
		local blink = traits.Blink
		if blink and dist > reach + 6 and t - e.lastSpecial >= blink.Every then
			e.lastSpecial = t
			-- blink along the lane (never through a wall)
			local aimDelta = Util.flat((moveGoal or targetPos) - pos)
			local step = math.min(blink.Distance, if moveGoal then aimDelta.Magnitude else dist - reach - 3)
			if step > 3 and aimDelta.Magnitude > 0.1 and canWalk(match, pos, pos + aimDelta.Unit * step) then
				local dir = aimDelta.Unit
				local newPos = pos + dir * step
				fireMatch(match, "FX", "Blink", pos, newPos)
				e.root.CFrame = CFrame.lookAt(newPos, newPos + dir)
				e.stopped = true
				pos = newPos
				flatDelta = Util.flat(targetPos - pos)
				dist = flatDelta.Magnitude
				if moveGoal then
					moveGoal = ArenaNav.goal(e, pos, match.arena)
				end
			end
		end

		if dist <= reach then
			e.watchT = nil
			if not e.stopped then
				e.stopped = true
				e.hum:MoveTo(pos)
			end
			if t - e.lastAttack >= e.def.AttackRate then
				e.lastAttack = t
				bump(e.model, "Atk")
				if onDecoy then
					-- smacking cardboard does nothing (that's the point)
					if t - (decoy.lastFx or 0) > 0.4 then
						decoy.lastFx = t
						fireMatch(match, "FX", "DecoyHit", decoy.pos + Vector3.new(0, 3, 0))
					end
				elseif e.def.Explodes then
					pizzaExplode(match, e)
				elseif ranged then
					rangedAttack(match, e, target, ranged)
				elseif target then
					local knock = nil
					if traits.Knock then
						local away = Util.flat(target.root.Position - pos)
						away = if away.Magnitude > 0.1 then away.Unit else Vector3.new(1, 0, 0)
						knock = away * traits.Knock + Vector3.new(0, 40, 0)
					end
					hurtPlayer(target, e.damage * Config.PlayerDamageScale, knock)
				else
					damageBaddie(match, e.damage)
				end
			end
		else
			local goal = moveGoal or (targetPos - flatDelta.Unit * (reach * 0.6))
			if e.stopped or e.lastTarget ~= targetKey or e.lastGoal ~= moveGoal or t - e.lastMove > 0.6 then
				e.stopped = false
				e.lastTarget = targetKey
				e.lastGoal = moveGoal
				e.lastMove = t
				e.hum:MoveTo(Vector3.new(goal.X, groundY, goal.Z))
			end
			-- stuck watchdog: walls, corners, other geometry the lane didn't plan for
			if not e.watchT then
				e.watchT, e.watchPos = t, pos
			elseif t - e.watchT >= STUCK_CHECK then
				local moved = Util.flat(pos - e.watchPos).Magnitude
				if moved < 1.2 and speed > 2 then
					onStuck(match, e, targetKey, pos, t)
				elseif moved > 3 then
					e.stuck = 0
				end
				e.watchT, e.watchPos = t, e.root.Position
			end
		end
	end
end

----------------------------------------------------------------------
-- waves
----------------------------------------------------------------------
local function buildWavePlan(wave, squadSize, families)
	local W = Config.Waves
	local count = math.floor((W.BaseCount + W.CountPerWave * (wave - 1)) * (1 + W.ExtraPerPlayer * (squadSize - 1)))
	count = math.min(count, W.MaxCount)
	local plan = {}
	local bosses = {}
	if wave % W.BossEvery == 0 then
		local idx = ((wave // W.BossEvery) - 1) % #Config.BossOrder + 1
		table.insert(bosses, Config.BossOrder[idx])
		if wave >= W.DoubleBossFrom then
			table.insert(bosses, Config.BossOrder[idx % #Config.BossOrder + 1])
		end
		count = math.max(3, math.floor(count * W.BossMinionFraction))
	end
	local pool, total = {}, 0
	for _, id in Util.sortedKeys(Config.Enemies) do
		local def = Config.Enemies[id]
		if wave >= def.MinWave and def.Weight > 0 then
			local w = def.Weight * (if families then families[def.Family] or 1 else 1)
			table.insert(pool, { id = id, w = w })
			total += w
		end
	end
	local planned = 0
	while planned < count do
		local r = math.random() * total
		local pick = pool[#pool].id
		for _, entry in pool do
			r -= entry.w
			if r <= 0 then
				pick = entry.id
				break
			end
		end
		table.insert(plan, { id = pick })
		planned += Config.Enemies[pick].Swarm or 1
	end
	for i, bossId in bosses do
		table.insert(plan, math.min(#plan + 1, 3 + i), { id = bossId, boss = true })
	end
	return plan, planned + #bosses
end
Matches.buildWavePlan = buildWavePlan

local function runWave(match)
	local plan, total = buildWavePlan(match.wave, #match.playerList, match.mapDef and match.mapDef.Families)
	match.state = "Wave"
	match.toSpawn = total
	setMood(match, "Dance")
	local isBoss = match.wave % Config.Waves.BossEvery == 0
	fireMatch(match, "FX", "Wave", match.wave, isBoss, total)
	local interval = math.max(Config.Waves.SpawnIntervalMin, Config.Waves.SpawnIntervalStart - (match.wave - 1) * 0.04)
	local i = 1
	while match.alive do
		if match.state == "Downed" then
			task.wait(0.25)
		elseif i <= #plan and match.enemyCount < Config.MaxAliveEnemies then
			local entry = plan[i]
			i += 1
			local def = if entry.boss then nil else Config.Enemies[entry.id]
			local n = if def and def.Swarm then def.Swarm else 1
			local lane = ArenaNav.pickLane(match.arena, match.wave, entry.boss, playerPositions(match))
			for k = 1, n do
				local pos = if n > 1 then lane.spawn + Vector3.new(math.cos(k * 2.1) * 3, 0, math.sin(k * 2.1) * 3) else nil
				local ok, err = pcall(spawnEnemy, match, entry.id, entry.boss, pos, true, lane)
				if not ok then
					warn("[Matches] spawn failed: " .. tostring(err))
				end
				match.toSpawn = math.max(0, match.toSpawn - 1)
			end
			task.wait(interval)
		elseif i > #plan and match.enemyCount <= 0 then
			break
		else
			task.wait(0.25)
		end
	end
	match.toSpawn = 0
end

-- while the Baddie is down (waiting for a revive) the director pauses
local function waitWhileDowned(match)
	while match.alive and match.state == "Downed" do
		task.wait(0.25)
	end
end

local function runMatch(match)
	match.state = "Starting"
	for t = Config.FirstWaveDelay, 1, -1 do
		if not match.alive then
			return
		end
		match.timer = t
		task.wait(1)
	end
	while match.alive do
		waitWhileDowned(match)
		if not match.alive then
			break
		end
		match.wave += 1
		match.timer = 0
		runWave(match)
		if not match.alive then
			break
		end
		match.cleared = match.wave
		local E = Config.Economy
		local bonus = E.WaveClearBase + E.WaveClearPerWave * match.wave
		local xp = Config.Levels.XPWaveBase + Config.Levels.XPWavePer * match.wave
		local milestone = match.cleared % Config.Gems.EveryWaves == 0
		local endless = match.difficulty == "Endless"
		for _, p in match.playerList do
			local st = match.stats[p]
			if p.Parent and st then
				local coins = giveCoins(match, p, bonus)
				giveXP(match, p, xp)
				Progression.progress(p, "Wave", match.cleared)
				Progression.progress(p, "WaveClear", 1)
				local data = PlayerData.get(p)
				if data then
					data.stats.wavesCleared = (data.stats.wavesCleared or 0) + 1
					if endless and match.cleared > (data.bestEndless or 0) then
						data.bestEndless = match.cleared
						st.newBest = true
					end
				end
				if endless then
					Progression.progress(p, "EndlessWave", match.cleared)
				end
				if PlayerData.updateBestWave(p, match.cleared) then
					st.newBest = true
				end
				if milestone then
					local g = giveGems(match, p, Config.Gems.MilestoneGems * (match.gemMult or 1))
					if g > 0 then
						Net.get("FX"):FireClient(p, "GemToast", g, `Wave {match.cleared} milestone`)
					end
				end
				st.lastWaveCoins = coins
			end
		end
		fireMatch(match, "FX", "WaveClear", match.wave, bonus, xp)
		-- last wave of a finite difficulty: she survived!
		if match.maxWave and match.cleared >= match.maxWave then
			Matches.endMatch(match, "Victory")
			return
		end
		quote(match, "WaveClear")
		setMood(match, "Dance", 4.5)
		match.baddieHp = math.min(match.baddieMax, match.baddieHp + match.baddieMax * Config.Baddie.RegenBetweenWaves)
		if match.baddieHp > match.baddieMax * 0.5 then
			match.lowQuoted = false
		end
		setBaddieAttrs(match)
		match.state = "Intermission"
		for t = Config.IntermissionTime, 1, -1 do
			waitWhileDowned(match)
			if not match.alive then
				return
			end
			match.timer = t
			task.wait(1)
		end
	end
end

----------------------------------------------------------------------
-- snapshots
----------------------------------------------------------------------
local function sendSnapshot(match)
	local members = {}
	for _, p in match.playerList do
		local st = match.stats[p]
		if p.Parent and st then
			local _, hum = aliveCharacter(p)
			table.insert(members, { name = p.DisplayName, userId = p.UserId, kills = st.kills, alive = hum ~= nil, combo = st.combo })
		end
	end
	local boss = match.boss
	local snap = {
		id = match.id,
		state = match.state,
		wave = match.wave,
		maxWave = match.maxWave,
		map = match.map,
		difficulty = match.difficulty,
		shieldLeft = if match.shieldUntil and match.shieldUntil > now() then match.shieldUntil - now() else nil,
		timer = match.timer,
		reviveLeft = if match.state == "Downed" then math.max(0, math.ceil((match.reviveDeadline or 0) - now())) else nil,
		enemiesLeft = match.enemyCount + (match.toSpawn or 0),
		baddieHp = math.ceil(match.baddieHp),
		baddieMax = match.baddieMax,
		boss = if boss and not boss.dead then { name = boss.def.Name, hp = math.ceil(boss.hum.Health), max = boss.hum.MaxHealth, family = boss.def.Family } else nil,
		members = members,
	}
	local remote = Net.get("MatchUpdate")
	for _, p in match.playerList do
		local st = match.stats[p]
		if p.Parent and st and playerMatch[p] == match then
			snap.myCoins = st.coins
			snap.myKills = st.kills
			snap.myXP = st.xp
			snap.myGems = st.gems
			remote:FireClient(p, snap)
		end
	end
end

----------------------------------------------------------------------
-- start / end
----------------------------------------------------------------------
local function placeInArena(match, player)
	local char = player.Character
	if not char then
		return
	end
	local root = char:FindFirstChild("HumanoidRootPart") or char:WaitForChild("HumanoidRootPart", 5)
	if not root or playerMatch[player] ~= match then
		return
	end
	local idx = table.find(match.playerList, player) or 1
	local spawns = match.arena.spawns
	char:PivotTo(spawns[(idx - 1) % #spawns + 1])
end

function Matches.hasFreeArena()
	for _, a in MapBuilder.arenas do
		if not a.busy then
			return true
		end
	end
	return false
end

-- players[1] is the squad leader: the Baddie wears their outfit
-- opts: { map = mapId, difficulty = difficultyId } (validated against the leader's level)
function Matches.startMatch(players, opts)
	opts = opts or {}
	if not Matches.hasFreeArena() then
		return false, "All arenas are busy! Try again in a few seconds."
	end
	local list = {}
	for _, p in players do
		if p.Parent and not playerMatch[p] and not reserved[p] and PlayerData.get(p) then
			table.insert(list, p)
		end
	end
	if #list == 0 then
		return false, "Nobody is ready to play yet."
	end

	local leaderData = PlayerData.get(list[1])
	local leaderLevel = if leaderData then leaderData.level else 1
	-- rebirthed players keep their unlocks
	if leaderData and (leaderData.rebirths or 0) > 0 then
		leaderLevel = math.max(leaderLevel, 999)
	end
	local mapId = if typeof(opts.map) == "string" and Util.mapUnlocked(opts.map, leaderLevel) then opts.map else Config.DefaultMap
	local diffId = if typeof(opts.difficulty) == "string" and Util.difficultyUnlocked(opts.difficulty, leaderLevel)
		then opts.difficulty
		else Config.DefaultDifficulty
	local mapDef = Config.Maps[mapId]
	local diffDef = Config.Difficulties[diffId]

	-- prefer a free slot that is already dressed as this map (no rebuild needed)
	local arena = MapBuilder.findArena(mapId)
	if not arena then
		return false, "All arenas are busy! Try again in a few seconds."
	end
	arena.busy = true
	-- re-dressing a slot can take a few frames: hold on to these players meanwhile
	for _, p in list do
		reserved[p] = true
	end
	local okBuild, buildErr = pcall(MapBuilder.prepareArena, arena, mapId)
	if not okBuild then
		warn("[Matches] arena build failed: " .. tostring(buildErr))
	end
	for _, p in list do
		reserved[p] = nil
	end
	for i = #list, 1, -1 do
		if not list[i].Parent then
			table.remove(list, i)
		end
	end
	if #list == 0 then
		arena.busy = false
		return false, "Nobody is ready to play yet."
	end
	nextId += 1
	local props = Instance.new("Folder")
	props.Name = "Props"
	props.Parent = arena.model
	local match = {
		id = nextId,
		arena = arena,
		map = mapId,
		mapDef = mapDef,
		difficulty = diffId,
		diffDef = diffDef,
		maxWave = diffDef.Waves,
		rewardMult = mapDef.Reward * diffDef.Reward,
		gemMult = diffDef.Gems,
		propsFolder = props,
		turrets = {},
		decoy = nil,
		shieldUntil = 0,
		playerList = list,
		startSize = #list,
		stats = {},
		enemies = {},
		enemyCount = 0,
		toSpawn = 0,
		wave = 0,
		cleared = 0,
		state = "Starting",
		timer = Config.FirstWaveDelay,
		alive = true,
		lastQuote = 0,
		boss = nil,
	}
	matches[match.id] = match
	match.baddieMax = baddieMaxHealth(list)
	match.baddieHp = match.baddieMax

	local outfit = Progression.outfitFor(list[1])
	local baddie = Models.baddie(Config.Baddie.Scale, outfit)
	baddie.Name = "TheBaddie"
	MapBuilder.placeBaddie(baddie, arena.baddieCFrame, Config.Baddie.Scale)
	baddie:SetAttribute("Mood", "Idle")
	baddie:SetAttribute("Leader", list[1].DisplayName)
	baddie.Parent = arena.model
	match.baddieModel = baddie
	setBaddieAttrs(match)
	CollectionService:AddTag(baddie, "Baddie")

	for _, p in list do
		playerMatch[p] = match
		match.stats[p] = newStats(p)
		p:SetAttribute("InMatch", true)
		task.spawn(function()
			placeInArena(match, p)
			Matches.giveTools(p)
			Matches.applySpeed(p)
			Matches.pushAbilityState(p)
		end)
	end
	announce(match, `{mapDef.Name}  •  {diffDef.Name}`, "Pink", true)
	task.delay(2, function()
		if match.alive then
			quote(match, "Start")
		end
	end)
	task.spawn(runMatch, match)
	return true
end

function Matches.endMatch(match, reason)
	if not match.alive then
		return
	end
	match.alive = false
	match.state = "Over"
	for model, e in match.enemies do
		e.dead = true
		model:Destroy()
	end
	match.enemies = {}
	match.enemyCount = 0
	match.toSpawn = 0
	match.boss = nil
	for _, child in match.arena.enemiesFolder:GetChildren() do
		child:Destroy()
	end
	if match.propsFolder then
		match.propsFolder:Destroy()
	end
	match.turrets = {}
	match.decoy = nil
	local victory = reason == "Victory"
	local diffDef = match.diffDef
	if victory then
		setMood(match, "Hype")
		quote(match, "WaveClear")
		fireMatch(match, "FX", "Victory", match.arena.origin + Vector3.new(0, 4, 0))
		if match.difficulty == "Nightmare" then
			Net.get("FX"):FireAllClients("ServerShout", `A squad just beat NIGHTMARE on {match.mapDef.Name}!`, "Red")
		end
	end
	local today = Util.questDay(os.time())
	for _, p in match.playerList do
		local st = match.stats[p]
		if p.Parent and st and playerMatch[p] == match then
			PlayerData.recordGame(p)
			Progression.progress(p, "Match", 1)
			if match.startSize >= 2 then
				Progression.progress(p, "SquadMatch", 1)
			end
			local data = PlayerData.get(p)
			local victoryCoins, victoryGems, firstWin = 0, 0, false
			if victory and data then
				local coins = (diffDef.VictoryCoins or 0) * match.mapDef.Reward
				if (data.firstWinDay or 0) ~= today then
					data.firstWinDay = today
					coins *= Config.FirstWinMultiplier
					firstWin = true
				end
				victoryCoins = PlayerData.addCoins(p, coins, true)
				st.coins += victoryCoins
				victoryGems = PlayerData.addGems(p, diffDef.VictoryGems or 0, true)
				st.gems += victoryGems
				data.stats.wins = (data.stats.wins or 0) + 1
				if match.difficulty == "Hard" then
					data.stats.hardWins = (data.stats.hardWins or 0) + 1
				elseif match.difficulty == "Nightmare" then
					data.stats.nightmareWins = (data.stats.nightmareWins or 0) + 1
				end
				data.mapWins[match.map] = data.mapWins[match.map] or {}
				data.mapWins[match.map][match.difficulty] = true
				Progression.progress(p, "Win", 1)
				if match.difficulty == "Hard" or match.difficulty == "Nightmare" then
					Progression.progress(p, "HardWin", 1)
				end
				PlayerData.markDirty(p)
				PlayerData.requestSave(p)
			end
			Net.get("GameOver"):FireClient(p, {
				victory = victory,
				victoryCoins = victoryCoins,
				victoryGems = victoryGems,
				firstWin = firstWin,
				gems = st.gems,
				map = match.map,
				difficulty = match.difficulty,
				maxWave = match.maxWave,
				eliteKills = st.eliteKills,
				waves = match.cleared,
				kills = st.kills,
				coins = st.coins,
				xp = st.xp,
				bestCombo = st.bestCombo,
				bossKills = st.bossKills,
				newBest = st.newBest,
				reason = reason,
				returnIn = Config.ReturnToLobbyDelay,
				levelStart = st.levelStart,
				xpStart = st.xpStart,
				level = if data then data.level else st.levelStart,
				xpNow = if data then data.xp else 0,
			})
		end
	end
	sendSnapshot(match)
	match.again = {}
	task.delay(Config.ReturnToLobbyDelay, finishMatch, match)
end

-- send one player from a finished match back to the lobby
local function releasePlayer(match, p)
	if p.Parent and playerMatch[p] == match then
		playerMatch[p] = nil
		p:SetAttribute("InMatch", nil)
		Matches.clearTools(p)
		p:LoadCharacter()
	end
end

-- everyone still here goes back to the lobby; whoever pressed PLAY AGAIN is dropped
-- straight into a fresh match together (same squad, no lobby detour)
finishMatch = function(match)
	if match.finished then
		return
	end
	match.finished = true
	local again = {}
	for _, p in table.clone(match.playerList) do
		if p.Parent and playerMatch[p] == match and match.again and match.again[p] then
			table.insert(again, p)
		end
		releasePlayer(match, p)
	end
	if match.baddieModel then
		match.baddieModel:Destroy()
	end
	match.arena.busy = false
	matches[match.id] = nil
	Matches.MatchEnded:Fire(match)
	if #again > 0 then
		task.defer(function()
			local ok, err = Matches.startMatch(again)
			if not ok then
				for _, p in again do
					Net.get("Toast"):FireClient(p, err or "Couldn't restart. Hit PLAY!", "Red")
				end
			end
		end)
	end
end

local function overMatch(player)
	local match = playerMatch[player]
	if match and not match.alive and not match.finished and match.again then
		return match
	end
	return nil
end

local function broadcastAgain(match)
	local n, total = 0, 0
	for _, p in match.playerList do
		if p.Parent and playerMatch[p] == match then
			total += 1
			if match.again[p] then
				n += 1
			end
		end
	end
	for _, p in match.playerList do
		if p.Parent and playerMatch[p] == match then
			Net.get("FX"):FireClient(p, "AgainCount", n, total)
		end
	end
	if total == 0 or n >= total then
		finishMatch(match)
	end
end

local function onPlayAgain(player)
	if not Guard.allow(player, "PlayAgain", 1, 3) then
		return
	end
	local match = overMatch(player)
	if match then
		match.again[player] = true
		broadcastAgain(match)
	end
end

local function onBackToLobby(player)
	if not Guard.allow(player, "BackToLobby", 1, 3) then
		return
	end
	local match = overMatch(player)
	if match then
		match.again[player] = nil
		releasePlayer(match, player)
		broadcastAgain(match)
	end
end

onBaddieDown = function(match)
	match.prevState = match.state
	setMood(match, "Downed")
	if Config.Products.ReviveBaddie.Id ~= 0 then
		match.state = "Downed"
		match.reviveDeadline = now() + Config.ReviveWindow
		announce(match, "THE BADDIE IS DOWN! REVIVE HER?!", "Red", true)
		task.spawn(function()
			while match.alive and match.state == "Downed" and now() < match.reviveDeadline do
				task.wait(0.2)
			end
			if match.alive and match.state == "Downed" then
				Matches.endMatch(match, "BaddieDied")
			end
		end)
	else
		Matches.endMatch(match, "BaddieDied")
	end
end

----------------------------------------------------------------------
-- combo timeouts
----------------------------------------------------------------------
local function tickCombos(match)
	local t = now()
	for p, st in match.stats do
		if st.combo > 0 and t > st.comboExpire then
			local final = st.combo
			st.combo = 0
			if p.Parent then
				Net.get("FX"):FireClient(p, "ComboEnd", final)
			end
		end
	end
end

----------------------------------------------------------------------
-- player hooks
----------------------------------------------------------------------
local function onCharacterAdded(player, character)
	local hum = character:WaitForChild("Humanoid", 10)
	local root = character:WaitForChild("HumanoidRootPart", 10)
	if not hum or not root then
		return
	end
	if not character.Parent then
		character.AncestryChanged:Wait()
	end
	task.wait(0.1)
	Matches.applySpeed(player)
	local match = playerMatch[player]
	if match and match.alive then
		placeInArena(match, player)
		Matches.giveTools(player)
		Matches.pushAbilityState(player)
	end
end

local function onPlayerAdded(player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
end

local function onPlayerRemoving(player)
	local match = playerMatch[player]
	playerMatch[player] = nil
	if match then
		local idx = table.find(match.playerList, player)
		if idx then
			table.remove(match.playerList, idx)
		end
		match.stats[player] = nil
		if #match.playerList == 0 then
			Matches.endMatch(match, "Abandoned")
		elseif match.again and not match.finished then
			match.again[player] = nil
			broadcastAgain(match)
		end
	end
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
function Matches.init()
	pcall(function()
		PhysicsService:RegisterCollisionGroup("Enemies")
	end)
	PhysicsService:CollisionGroupSetCollidable("Enemies", "Enemies", false)
	Players.RespawnTime = Config.RespawnTime
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		onPlayerAdded(p)
	end
	PlayerData.Loaded:Connect(function(player)
		Matches.applySpeed(player)
	end)
	Net.get("PlayAgain").OnServerEvent:Connect(onPlayAgain)
	Net.get("BackToLobby").OnServerEvent:Connect(onBackToLobby)
end

function Matches.start()
	while true do
		task.wait(0.2)
		for _, match in matches do
			if match.alive then
				local ok, err = pcall(aiStep, match)
				if not ok then
					warn("[Matches] AI error: " .. tostring(err))
				end
				tickCombos(match)
				sendSnapshot(match)
			end
		end
	end
end

-- used by the Studio-only DevHook
function Matches.debugList()
	return matches
end
Matches.spawnEnemy = function(match, id, isBoss, pos, allowElite)
	if allowElite and not isBoss then
		-- DevHook: force an elite
		local saved = match.diffDef
		match.diffDef = setmetatable({ EliteChance = 1 }, { __index = saved })
		local wave = match.wave
		match.wave = math.max(wave, Config.Elites.FromWave)
		local e = spawnEnemy(match, id, isBoss, pos, true)
		match.diffDef = saved
		match.wave = wave
		return e
	end
	return spawnEnemy(match, id, isBoss, pos)
end
Matches.damageBaddie = damageBaddie

return Matches
