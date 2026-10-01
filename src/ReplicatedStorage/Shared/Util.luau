-- Small helpers shared by server and client.
local Util = {}

----------------------------------------------------------------------
-- Signal (tiny, no BindableEvents)
----------------------------------------------------------------------
local Signal = {}
Signal.__index = Signal

function Util.Signal()
	return setmetatable({ _handlers = {} }, Signal)
end

function Signal:Connect(fn)
	local key = {}
	self._handlers[key] = fn
	local handlers = self._handlers
	return {
		Disconnect = function()
			handlers[key] = nil
		end,
	}
end

function Signal:Fire(...)
	for _, fn in self._handlers do
		task.spawn(fn, ...)
	end
end

----------------------------------------------------------------------
-- Tables / numbers
----------------------------------------------------------------------
function Util.deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value do
		copy[k] = Util.deepCopy(v)
	end
	return copy
end

function Util.formatNumber(n)
	n = math.floor(tonumber(n) or 0)
	local s = tostring(math.abs(n))
	local formatted = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	if formatted:sub(1, 1) == "," then
		formatted = formatted:sub(2)
	end
	return (if n < 0 then "-" else "") .. formatted
end

function Util.formatTime(seconds)
	seconds = math.max(0, math.floor(seconds))
	local h = seconds // 3600
	local m = (seconds % 3600) // 60
	local s = seconds % 60
	return string.format("%02d:%02d:%02d", h, m, s)
end

function Util.isFiniteNumber(x)
	return typeof(x) == "number" and x == x and x ~= math.huge and x ~= -math.huge
end

function Util.isValidVector(v)
	if typeof(v) ~= "Vector3" then
		return false
	end
	if not (Util.isFiniteNumber(v.X) and Util.isFiniteNumber(v.Y) and Util.isFiniteNumber(v.Z)) then
		return false
	end
	return v.Magnitude < 1e6
end

function Util.upgradeCost(def, level)
	return math.floor(def.BaseCost * def.CostGrowth ^ level / 5 + 0.5) * 5
end

function Util.sortedKeys(dict)
	local keys = {}
	for k, v in dict do
		table.insert(keys, k)
	end
	table.sort(keys, function(a, b)
		local oa = type(dict[a]) == "table" and dict[a].Order or 0
		local ob = type(dict[b]) == "table" and dict[b].Order or 0
		if oa == ob then
			return tostring(a) < tostring(b)
		end
		return oa < ob
	end)
	return keys
end

function Util.flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

----------------------------------------------------------------------
-- progression (shared so the UI shows exactly what the server uses)
----------------------------------------------------------------------
-- XP needed to go from `level` to `level + 1`
function Util.xpForLevel(level)
	level = math.max(1, math.floor(level))
	return 60 + level * 40 + math.floor(level ^ 1.6 * 4)
end

function Util.rankFor(level, ranks)
	local best = ranks[1]
	for _, r in ranks do
		if level >= r.Level then
			best = r
		end
	end
	return best
end

-- calendar day number (UTC); quests roll over when this changes
function Util.questDay(unixTime)
	return math.floor(unixTime / 86400)
end

function Util.trim(s)
	return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

function Util.lerp(a, b, t)
	return a + (b - a) * t
end

function Util.roundTo(n, step)
	return math.floor(n / step + 0.5) * step
end

-- compact numbers for small UI spots: 12.5K, 3.2M
function Util.short(n)
	n = tonumber(n) or 0
	if n >= 1e6 then
		return (string.gsub(string.format("%.1fM", n / 1e6), "%.0M", "M"))
	elseif n >= 1e4 then
		return (string.gsub(string.format("%.1fK", n / 1e3), "%.0K", "K"))
	end
	return Util.formatNumber(n)
end

-- week number; weeks start Monday 00:00 UTC (the Unix epoch was a Thursday)
function Util.weekNumber(unixTime)
	return math.floor((unixTime + 3 * 86400) / (7 * 86400))
end

----------------------------------------------------------------------
-- weapons: levels + evolution (shared so the shop shows exactly what the server uses)
----------------------------------------------------------------------
local Config -- required lazily (Config requires nothing, but keep Util dependency-free at load)
local function cfg()
	if not Config then
		Config = require(script.Parent:WaitForChild("Config"))
	end
	return Config
end

local statCache = {}

-- a copy of the weapon def with level + evolution applied
function Util.weaponStats(weaponId, level, evolved)
	local C = cfg()
	local def = C.Weapons[weaponId]
	if not def then
		return nil
	end
	level = math.clamp(math.floor(tonumber(level) or 1), 1, C.WeaponLevels.MaxLevel)
	local key = weaponId .. ":" .. level .. ":" .. tostring(evolved == true)
	local cached = statCache[key]
	if cached then
		return cached
	end
	local s = table.clone(def)
	local L = C.WeaponLevels
	s.Damage = def.Damage * (1 + L.DamagePerLevel * (level - 1))
	s.Cooldown = def.Cooldown * (1 - L.CooldownPerLevel * (level - 1))
	s.Level = level
	s.Evolved = evolved == true
	local evo = C.WeaponEvo[weaponId]
	if evolved and evo then
		s.Name = evo.Name
		s.Damage *= L.EvolveDamage
		for k, v in evo do
			if k == "Cooldown" then
				s.Cooldown *= v
			elseif k == "Damage" then
				s.Damage *= v
			elseif typeof(v) == "number" and k ~= "Gems" and typeof(def[k]) == "number" then
				s[k] = def[k] + v
			elseif k == "Pierce" and typeof(v) == "number" then
				s.Pierce = (def.Pierce or 1) + v
			end
		end
		s.EvoColor = evo.Color
		s.Color = evo.Color
	end
	statCache[key] = s
	return s
end

-- coins to go from `level` to `level + 1`
function Util.weaponUpgradeCost(weaponId, level)
	local C = cfg()
	local def = C.Weapons[weaponId]
	local L = C.WeaponLevels
	local price = if def and def.Price > 0 then def.Price else 0
	local base = math.max(L.MinBaseCost, price * L.BaseCostFraction)
	return Util.roundTo(base * L.CostGrowth ^ (level - 1), 5)
end

function Util.evolveCost(weaponId)
	local C = cfg()
	local def = C.Weapons[weaponId]
	local evo = C.WeaponEvo[weaponId]
	local price = if def and def.Price > 0 then def.Price else 4000
	return Util.roundTo(math.max(3000, price * C.WeaponLevels.EvolveCoinFraction), 50), (evo and evo.Gems or 100)
end

----------------------------------------------------------------------
-- abilities
----------------------------------------------------------------------
local abilityCache = {}

-- the ability's numbers at a given level (PerLevel added for every level above 1)
function Util.abilityStats(abilityId, level)
	local C = cfg()
	local def = C.Abilities[abilityId]
	if not def then
		return nil
	end
	level = math.clamp(math.floor(tonumber(level) or 1), 1, C.AbilityMaxLevel)
	local key = abilityId .. ":" .. level
	if abilityCache[key] then
		return abilityCache[key]
	end
	local s = table.clone(def)
	for k, per in def.PerLevel or {} do
		if typeof(s[k]) == "number" then
			s[k] += per * (level - 1)
		end
	end
	s.Level = level
	abilityCache[key] = s
	return s
end

function Util.abilityUpgradeCost(abilityId, level)
	local C = cfg()
	local def = C.Abilities[abilityId]
	local base = math.max(400, (def and def.Price or 0) * 0.5)
	return Util.roundTo(base * C.AbilityCostGrowth ^ (level - 1), 5)
end

local function fmt(v)
	if typeof(v) ~= "number" then
		return tostring(v)
	end
	if math.abs(v - math.floor(v)) < 0.01 then
		return tostring(math.floor(v))
	end
	return string.format("%.1f", v)
end

-- "Heal the Baddie for {Amount}%" -> "Heal the Baddie for 24%"
function Util.abilityDesc(abilityId, level)
	local s = Util.abilityStats(abilityId, level)
	if not s then
		return ""
	end
	return (string.gsub(s.Desc, "{(%w+)}", function(k)
		local v = s[k]
		if k == "Amount" and typeof(v) == "number" then
			return fmt(v * 100)
		end
		return fmt(v)
	end))
end

----------------------------------------------------------------------
-- rebirth + perks
----------------------------------------------------------------------
function Util.rebirthLevelNeeded(rebirths)
	local R = cfg().Rebirth
	return math.min(R.MaxLevelNeeded, R.BaseLevel + R.LevelPerRebirth * (rebirths or 0))
end

function Util.rebirthTokensFor(rebirthNumber)
	return cfg().Rebirth.Tokens + (if rebirthNumber % 5 == 0 then 1 else 0)
end

-- perk bonus as a percentage number (e.g. 30 for Coin Magnet Lv 3)
function Util.perk(perks, perkId)
	local def = cfg().Perks[perkId]
	local level = perks and perks[perkId] or 0
	return if def then def.Per * level else 0
end

----------------------------------------------------------------------
-- maps / difficulty unlocks
----------------------------------------------------------------------
function Util.mapUnlocked(mapId, level)
	local def = cfg().Maps[mapId]
	return def ~= nil and (level or 1) >= def.Level
end

function Util.difficultyUnlocked(diffId, level)
	local def = cfg().Difficulties[diffId]
	return def ~= nil and (level or 1) >= def.Level
end

----------------------------------------------------------------------
-- achievements
----------------------------------------------------------------------
-- reads "totalKills", "stats.bosses" or one of the derived stats from a data/snapshot table
function Util.statValue(data, stat)
	if not data then
		return 0
	end
	if stat == "mapsWon" then
		local n = 0
		for _, wins in data.mapWins or {} do
			if next(wins) ~= nil then
				n += 1
			end
		end
		return n
	elseif stat == "cosmeticsOwned" then
		local n = 0
		for _ in data.cosmetics or {} do
			n += 1
		end
		return n
	elseif stat == "evolvedCount" then
		local n = 0
		for _, v in data.evolved or {} do
			if v then
				n += 1
			end
		end
		return n
	end
	local node = data
	for part in string.gmatch(stat, "[^%.]+") do
		if type(node) ~= "table" then
			return 0
		end
		node = node[part]
	end
	return tonumber(node) or 0
end

-- how many tiers the value has reached
function Util.tiersReached(track, value)
	local n = 0
	for i, goal in track.Tiers do
		if value >= goal then
			n = i
		end
	end
	return n
end

return Util
