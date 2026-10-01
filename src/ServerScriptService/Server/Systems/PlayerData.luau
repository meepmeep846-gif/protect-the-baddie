-- Player profiles: DataStore load/save with retries, session locking, autosave,
-- BindToClose, schema versioning, leaderstats and the client state snapshot.
local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Guard = require(script.Parent.Parent.Lib.Guard)

local PlayerData = {}
PlayerData.Loaded = Util.Signal() -- (player, data)

local STORE_NAME = "PTB_PlayerData_v1"
local CURRENT_VERSION = 3
local LOCK_STALE = 200 -- seconds; a lock older than this belongs to a dead server
local AUTOSAVE_INTERVAL = 90
local IS_STUDIO = RunService:IsStudio()

local DEFAULT = {
	version = CURRENT_VERSION,
	coins = Config.Economy.StartingCoins,
	bestWave = 0,
	totalKills = 0,
	gamesPlayed = 0,
	weapons = { Blaster = true, BonkBat = true },
	upgrades = { Power = 0, Speed = 0, GlowUp = 0 },
	daily = { last = 0, streak = 0 },
	receipts = {},
	-- v2: progression
	xp = 0,
	level = 1,
	outfits = { Classic = true },
	outfit = Config.DefaultOutfit,
	quests = { day = 0, list = {}, bonus = false },
	codes = {},
	stats = {
		Zombie = 0,
		Dino = 0,
		Brainrot = 0,
		bosses = 0,
		bestCombo = 0,
		-- v3
		elites = 0,
		wavesCleared = 0,
		wins = 0,
		hardWins = 0,
		nightmareWins = 0,
		coinsEarned = 0,
		crates = 0,
		abilitiesUsed = 0,
		heals = 0,
		highestLevel = 1,
		weaponUpgrades = 0,
	},
	-- v3: the grind
	gems = Config.Gems.StartingGems,
	weaponLevels = { Blaster = 1, BonkBat = 1 },
	evolved = {},
	abilities = { Heal = 1, Shockwave = 1, Nuke = 1 },
	loadout = table.clone(Config.DefaultLoadout),
	cosmetics = {},
	equipped = { Skin = "", Trail = "", Effect = "" },
	rebirths = 0,
	tokens = 0,
	perks = {},
	achievements = {},
	titles = {},
	title = "",
	weekly = { week = 0, list = {}, bonus = false },
	mapWins = {},
	bestEndless = 0,
	pity = 0,
	firstWinDay = 0,
	obbyDay = 0,
	settings = {}, -- client preferences (audio, effects, UI size); see SETTINGS_SCHEMA
}

-- the only keys a client may store, with their type and allowed range. Purely cosmetic:
-- nothing here can affect gameplay, rewards or other players.
local SETTINGS_SCHEMA = {
	Music = { kind = "number", min = 0, max = 1 },
	Sfx = { kind = "number", min = 0, max = 1 },
	UIScale = { kind = "number", min = 0.85, max = 1.15 },
	Shake = { kind = "boolean" },
	Flashes = { kind = "boolean" },
	DamageNumbers = { kind = "boolean" },
}

local MIGRATIONS = {
	-- v1 -> v2: new fields are filled in by reconcile(); nothing to convert
	[1] = function(data)
		return data
	end,
	-- v2 -> v3: every weapon you already own starts at level 1
	[2] = function(data)
		data.weaponLevels = type(data.weaponLevels) == "table" and data.weaponLevels or {}
		for id, owned in (type(data.weapons) == "table" and data.weapons or {}) do
			if owned and not data.weaponLevels[id] then
				data.weaponLevels[id] = 1
			end
		end
		return data
	end,
}

local store = nil
local profiles = {} -- [player] = { data, noSave, nextSave, saving, leaving }
local dirty = {}
local shuttingDown = false

----------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------
local function reconcile(data, template)
	for k, v in template do
		if data[k] == nil then
			data[k] = Util.deepCopy(v)
		elseif type(v) == "table" and type(data[k]) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(data[k], v)
		end
	end
	return data
end

local function migrate(data)
	data.version = tonumber(data.version) or 1
	while data.version < CURRENT_VERSION do
		local step = MIGRATIONS[data.version]
		if not step then
			break
		end
		data = step(data)
		data.version += 1
	end
	return data
end

local function isStudioApiError(err)
	local msg = tostring(err)
	return msg:find("StudioAccessToApisNotAllowed") ~= nil
		or msg:find("403") ~= nil
		or msg:find("API") ~= nil
		or msg:find("publish") ~= nil
end

local function keyFor(userId)
	return "u_" .. tostring(userId)
end

----------------------------------------------------------------------
-- load (claims the session lock)
----------------------------------------------------------------------
local function tryClaim(userId)
	local lockedElsewhere = false
	local claimed = nil
	local ok, err = pcall(function()
		store:UpdateAsync(keyFor(userId), function(old)
			lockedElsewhere = false
			claimed = nil
			local data = if type(old) == "table" then old else Util.deepCopy(DEFAULT)
			data = reconcile(migrate(data), DEFAULT)
			local lock = data.lock
			if type(lock) == "table" and lock.jobId ~= game.JobId and (os.time() - (tonumber(lock.time) or 0)) < LOCK_STALE then
				lockedElsewhere = true
				return nil -- abort: another server owns this profile right now
			end
			data.lock = { jobId = game.JobId, time = os.time() }
			claimed = data
			return data
		end)
	end)
	return ok, err, claimed, lockedElsewhere
end

local function loadProfile(player)
	if not store then
		return nil, "no store"
	end
	local waitTime = 1
	for attempt = 1, 6 do
		local ok, err, data, locked = tryClaim(player.UserId)
		if ok and data then
			return data
		end
		if not player.Parent then
			return nil, "left"
		end
		if ok and locked then
			warn(`[PlayerData] {player.Name}'s data is locked by another server, retrying ({attempt}/6)`)
			task.wait(4)
		else
			warn(`[PlayerData] load attempt {attempt} failed for {player.Name}: {err}`)
			if IS_STUDIO and isStudioApiError(err) then
				return nil, "studio"
			end
			task.wait(waitTime)
			waitTime = math.min(waitTime * 2, 10)
		end
	end
	return nil, "failed"
end

----------------------------------------------------------------------
-- save
----------------------------------------------------------------------
local function saveProfile(player, release)
	local profile = profiles[player]
	if not profile or profile.noSave or not store then
		return true
	end
	if not release and (profile.leaving or shuttingDown) then
		return true -- the release save owns the profile now; never re-take the lock
	end
	-- one save at a time per profile (a release waits for any save in flight)
	local deadline = os.clock() + 20
	while profile.saving and os.clock() < deadline do
		task.wait(0.1)
	end
	if not release and (profile.leaving or shuttingDown) then
		return true
	end
	if profile.released then
		return true
	end
	profile.saving = true
	local snapshot = Util.deepCopy(profile.data)
	local waitTime = 1
	local success = false
	for attempt = 1, 4 do
		if not release and (profile.leaving or shuttingDown) then
			break
		end
		local ok, err = pcall(function()
			store:UpdateAsync(keyFor(player.UserId), function(old)
				if type(old) == "table" and type(old.lock) == "table" and old.lock.jobId ~= game.JobId then
					if os.time() - (tonumber(old.lock.time) or 0) < LOCK_STALE then
						return nil -- someone else owns it now; never overwrite their newer data
					end
				end
				local copy = Util.deepCopy(snapshot)
				copy.lock = if release then nil else { jobId = game.JobId, time = os.time() }
				return copy
			end)
		end)
		if ok then
			success = true
			break
		end
		warn(`[PlayerData] save attempt {attempt} failed for {player.Name}: {err}`)
		task.wait(waitTime)
		waitTime *= 2
	end
	if release and success then
		profile.released = true
	end
	profile.saving = false
	return success
end

-- immediate save (used right after a Robux purchase is delivered)
function PlayerData.saveNow(player)
	return saveProfile(player, false)
end

----------------------------------------------------------------------
-- public API
----------------------------------------------------------------------
function PlayerData.get(player)
	local profile = profiles[player]
	return profile and profile.data
end

function PlayerData.coinMultiplier(player)
	local m = 1
	if player:GetAttribute("Pass_DoubleCoins") then
		m *= Config.Economy.DoubleCoinsMultiplier
	end
	if player:GetAttribute("Pass_VIP") then
		m *= Config.Economy.VipMultiplier
	end
	local data = PlayerData.get(player)
	if data then
		m *= 1 + (data.rebirths or 0) * Config.Rebirth.CoinBonus + Util.perk(data.perks, "CoinMagnet") / 100
	end
	return m
end

function PlayerData.gemMultiplier(player)
	local data = PlayerData.get(player)
	return if data then 1 + (data.rebirths or 0) * Config.Rebirth.GemBonus else 1
end

-- returns the amount actually granted (fractions round up or down at random, fairly)
function PlayerData.addGems(player, amount, applyMultiplier)
	local data = PlayerData.get(player)
	if not data or not Util.isFiniteNumber(amount) or amount <= 0 then
		return 0
	end
	local raw = amount * (if applyMultiplier then PlayerData.gemMultiplier(player) else 1)
	local granted = math.floor(raw)
	if math.random() < raw - granted then
		granted += 1
	end
	data.gems = (data.gems or 0) + granted
	PlayerData.markDirty(player)
	return granted
end

function PlayerData.spendGems(player, amount)
	local data = PlayerData.get(player)
	if not data or not Util.isFiniteNumber(amount) or amount < 0 then
		return false
	end
	if (data.gems or 0) < amount then
		return false
	end
	data.gems -= amount
	PlayerData.markDirty(player)
	return true
end

-- is this weapon usable by the player (bought, or from a pass)?
function PlayerData.ownsWeapon(player, weaponId)
	local def = Config.Weapons[weaponId]
	if not def then
		return false
	end
	if def.PassKey then
		return player:GetAttribute("Pass_" .. def.PassKey) == true
	end
	local data = PlayerData.get(player)
	return data ~= nil and data.weapons[weaponId] == true
end

-- the 3 abilities a player brings into a match (always valid; falls back to the defaults)
function PlayerData.loadout(player)
	local data = PlayerData.get(player)
	local out = {}
	local used = {}
	for i = 1, 3 do
		local id = data and data.loadout[i]
		if not (id and Config.Abilities[id] and (data.abilities[id] or 0) > 0 and not used[id]) then
			id = nil
			for _, fallback in Config.DefaultLoadout do
				if not used[fallback] then
					id = fallback
					break
				end
			end
		end
		if id then
			used[id] = true
			out[i] = id
		end
	end
	return out
end

function PlayerData.abilityLevel(player, abilityId)
	local data = PlayerData.get(player)
	return if data then math.max(1, tonumber(data.abilities[abilityId]) or 1) else 1
end

function PlayerData.weaponLevel(player, weaponId)
	local data = PlayerData.get(player)
	return if data then math.max(1, tonumber(data.weaponLevels[weaponId]) or 1) else 1
end

function PlayerData.markDirty(player)
	dirty[player] = true
end

-- returns the amount actually granted
function PlayerData.addCoins(player, amount, applyMultiplier)
	local data = PlayerData.get(player)
	if not data or not Util.isFiniteNumber(amount) or amount <= 0 then
		return 0
	end
	local granted = math.floor(amount * (if applyMultiplier then PlayerData.coinMultiplier(player) else 1) + 0.5)
	data.coins += granted
	PlayerData.markDirty(player)
	return granted
end

function PlayerData.spendCoins(player, amount)
	local data = PlayerData.get(player)
	if not data or not Util.isFiniteNumber(amount) or amount < 0 then
		return false
	end
	if data.coins < amount then
		return false
	end
	data.coins -= amount
	PlayerData.markDirty(player)
	return true
end

function PlayerData.addKill(player)
	local data = PlayerData.get(player)
	if data then
		data.totalKills += 1
		PlayerData.markDirty(player)
	end
end

-- called every time a wave is cleared, so progress counts even if the player leaves mid-run
function PlayerData.updateBestWave(player, wave)
	local data = PlayerData.get(player)
	if data and wave > data.bestWave then
		data.bestWave = wave
		PlayerData.markDirty(player)
		return true
	end
	return false
end

function PlayerData.recordGame(player)
	local data = PlayerData.get(player)
	if data then
		data.gamesPlayed += 1
		PlayerData.markDirty(player)
	end
end

function PlayerData.requestSave(player)
	local profile = profiles[player]
	if profile then
		profile.nextSave = math.min(profile.nextSave, os.clock() + 7)
	end
end

function PlayerData.snapshot(player)
	local data = PlayerData.get(player)
	if not data then
		return nil
	end
	return {
		coins = data.coins,
		bestWave = data.bestWave,
		totalKills = data.totalKills,
		gamesPlayed = data.gamesPlayed,
		weapons = Util.deepCopy(data.weapons),
		upgrades = Util.deepCopy(data.upgrades),
		daily = Util.deepCopy(data.daily),
		xp = data.xp,
		level = data.level,
		xpNeed = Util.xpForLevel(data.level),
		outfits = Util.deepCopy(data.outfits),
		outfit = data.outfit,
		quests = Util.deepCopy(data.quests),
		stats = Util.deepCopy(data.stats),
		serverTime = os.time(),
		multiplier = PlayerData.coinMultiplier(player),
		saving = not profiles[player].noSave,
		-- v3
		gems = data.gems,
		weaponLevels = Util.deepCopy(data.weaponLevels),
		evolved = Util.deepCopy(data.evolved),
		abilities = Util.deepCopy(data.abilities),
		loadout = Util.deepCopy(data.loadout),
		cosmetics = Util.deepCopy(data.cosmetics),
		equipped = Util.deepCopy(data.equipped),
		rebirths = data.rebirths,
		tokens = data.tokens,
		perks = Util.deepCopy(data.perks),
		achievements = Util.deepCopy(data.achievements),
		titles = Util.deepCopy(data.titles),
		title = data.title,
		weekly = Util.deepCopy(data.weekly),
		mapWins = Util.deepCopy(data.mapWins),
		bestEndless = data.bestEndless,
		pity = data.pity,
		firstWinDay = data.firstWinDay,
		obbyDay = data.obbyDay,
		rebirthNeed = Util.rebirthLevelNeeded(data.rebirths),
		settings = Util.deepCopy(data.settings),
	}
end

function PlayerData.sync(player)
	dirty[player] = nil
	local snap = PlayerData.snapshot(player)
	if not snap then
		return
	end
	local stats = player:FindFirstChild("leaderstats")
	if stats then
		stats.Coins.Value = snap.coins
		stats["Best Wave"].Value = snap.bestWave
		stats.Rebirths.Value = snap.rebirths or 0
	end
	player:SetAttribute("Rebirths", snap.rebirths or 0)
	player:SetAttribute("Title", if snap.title ~= "" then snap.title else nil)
	Net.get("StateUpdate"):FireClient(player, snap)
end

----------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------
local function makeLeaderstats(player)
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local rebirths = Instance.new("IntValue")
	rebirths.Name = "Rebirths"
	rebirths.Parent = folder
	local coins = Instance.new("IntValue")
	coins.Name = "Coins"
	coins.Parent = folder
	local best = Instance.new("IntValue")
	best.Name = "Best Wave"
	best.Parent = folder
	folder.Parent = player
end

local function onPlayerAdded(player)
	makeLeaderstats(player)
	local data = loadProfile(player)
	if not player.Parent then
		-- left while loading: release the lock we may have claimed
		if data then
			profiles[player] = { data = data, noSave = false, nextSave = math.huge }
			saveProfile(player, true)
			profiles[player] = nil
		end
		return
	end
	local noSave = false
	if not data then
		if IS_STUDIO then
			warn(
				"[PlayerData] Using a temporary profile (progress will NOT save). "
					.. "To test saving: publish the place, then Game Settings > Security > Enable Studio Access to API Services."
			)
			data = Util.deepCopy(DEFAULT)
			noSave = true
		else
			player:Kick("We couldn't load your data (Roblox servers are busy). Please rejoin in a moment!")
			return
		end
	end
	profiles[player] = {
		data = data,
		noSave = noSave,
		nextSave = os.clock() + math.random(30, AUTOSAVE_INTERVAL),
	}
	PlayerData.sync(player)
	PlayerData.Loaded:Fire(player, data)
end

local function onPlayerRemoving(player)
	local profile = profiles[player]
	if profile then
		profile.leaving = true
		saveProfile(player, true)
	end
	profiles[player] = nil
	dirty[player] = nil
end

function PlayerData.isLoaded(player)
	return profiles[player] ~= nil
end

function PlayerData.waitForProfile(player, timeout)
	local deadline = os.clock() + (timeout or 20)
	while player.Parent and not profiles[player] and os.clock() < deadline do
		task.wait(0.2)
	end
	return PlayerData.get(player)
end

function PlayerData.init()
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[PlayerData] DataStores unavailable: " .. tostring(result))
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end

	Net.get("RequestState").OnServerEvent:Connect(function(player)
		if Guard.allow(player, "RequestState", 1, 3) and profiles[player] then
			PlayerData.sync(player)
		end
	end)

	Net.get("SaveSettings").OnServerEvent:Connect(function(player, incoming)
		if not Guard.allow(player, "SaveSettings", 0.5, 4) or type(incoming) ~= "table" then
			return
		end
		local data = PlayerData.get(player)
		if not data then
			return
		end
		local clean = {}
		for key, rule in SETTINGS_SCHEMA do
			local v = rawget(incoming, key)
			if rule.kind == "number" and Util.isFiniteNumber(v) then
				clean[key] = math.clamp(v, rule.min, rule.max)
			elseif rule.kind == "boolean" and type(v) == "boolean" then
				clean[key] = v
			end
		end
		data.settings = clean -- saved with the next autosave / on leave; no resync needed
	end)

	game:BindToClose(function()
		shuttingDown = true
		local pending = 0
		for player, profile in profiles do
			profile.leaving = true
			pending += 1
			task.spawn(function()
				saveProfile(player, true)
				pending -= 1
			end)
		end
		local deadline = os.clock() + (if IS_STUDIO then 4 else 25)
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

function PlayerData.start()
	-- flush dirty snapshots to clients (batches many coin changes into one message)
	task.spawn(function()
		while true do
			task.wait(0.25)
			for player in dirty do
				if player.Parent then
					PlayerData.sync(player)
				else
					dirty[player] = nil
				end
			end
		end
	end)
	-- staggered autosave
	while true do
		task.wait(3)
		local now = os.clock()
		for player, profile in profiles do
			if now >= profile.nextSave and not profile.leaving and not shuttingDown then
				profile.nextSave = now + AUTOSAVE_INTERVAL
				task.spawn(saveProfile, player, false)
			end
		end
	end
end

return PlayerData
