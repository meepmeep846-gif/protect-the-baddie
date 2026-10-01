--[[
	PROTECT THE BADDIE: Zombies vs Dinos vs Brainrots
	=================================================
	All gameplay numbers live here. Change a value, press Play, done.

	GAME LOOP
	  1. Spawn in BADDIE PLAZA. Claim your daily reward, finish daily + weekly quests,
	     redeem codes, upgrade + EVOLVE weapons, unlock abilities, open crates, rebirth.
	  2. Press PLAY (or walk into a map portal) -> create a squad (up to 4) or Quick Play.
	  3. The LEADER picks the MAP (unlocked by level) and the DIFFICULTY
	     (Normal / Hard / Nightmare = survive N waves, Endless = no finish line).
	     The Baddie wears the leader's equipped outfit.
	  4. Protect THE BADDIE from waves of zombies, dinos and brainrots. Every 5th wave is
	     a BOSS wave, ELITES drop gems. Chain kills for COMBOS, use your 3 abilities (Q/E/R).
	  5. Survive the last wave = VICTORY (big coin + gem bonus, first win of the day x2).
	     If she falls, the run ends. Rewards are saved either way.

	THE GRIND (why people come back)
	  coins -> weapon levels 1-10 -> EVOLVE (new look + bonus)    gems -> crates (skins,
	  trails, kill effects) + evolutions    level 25+ -> REBIRTH (permanent multipliers +
	  perk tokens)    achievements (100+ tiers, titles)    weekly quests    map stars.

	NOTE: This file is replicated to clients (they need prices/names for the UI).
	The server never trusts anything the client sends -- it re-reads these values.
]]

local Config = {}
local rgb = Color3.fromRGB

Config.GameName = "PROTECT THE BADDIE"
Config.Subtitle = "vs ZOMBIES • DINOS • BRAINROTS"

----------------------------------------------------------------------
-- MONETIZATION  (put your own IDs here; 0 = disabled / hidden)
----------------------------------------------------------------------
Config.GamePasses = {
	DoubleCoins = { Id = 0, Name = "2x Coins", Icon = "bolt", Desc = "Earn DOUBLE coins forever." },
	VIP = { Id = 0, Name = "VIP", Icon = "crown", Desc = "+25% coins, VIP Golden Blaster, Neon Raver outfit, gold name tag." },
}

Config.Products = {
	ReviveBaddie = { Id = 0, Name = "Revive the Baddie", Icon = "heart", Desc = "Bring her back with 50% HP!", FallbackCoins = 500 },
	CoinPack = { Id = 0, Name = "Coin Bag", Icon = "coin", Desc = "+2,500 coins", Coins = 2500 },
	GemPack = { Id = 0, Name = "Gem Pouch", Icon = "gem", Desc = "+250 gems", Gems = 250 },
}

----------------------------------------------------------------------
-- MATCH FLOW
----------------------------------------------------------------------
Config.MaxSquadSize = 4
Config.ArenaCount = 5 -- simultaneous matches per server (set server size to ~16-20)
Config.FirstWaveDelay = 6
Config.IntermissionTime = 8
Config.RespawnTime = 5
Config.MaxAliveEnemies = 28
Config.ReturnToLobbyDelay = 12
Config.ReviveWindow = 10 -- seconds the squad has to buy a revive (only if the product Id is set)
Config.PlayerDamageScale = 1.5 -- enemies hit players this many times harder than they hit the Baddie
Config.BaseWalkSpeed = 16

Config.Baddie = {
	BaseHealth = 1500,
	RegenBetweenWaves = 0.15, -- fraction of max HP healed after each wave ("skincare break")
	Scale = 1.25,
	ScaredRadius = 22, -- she panics when an enemy gets this close
	Quotes = {
		Start = {
			"Okay squad. Protect me. I'm literally the main character.",
			"If a zombie touches this outfit I'm leaving the server.",
			"Zombies, dinos AND brainrots? In THIS economy?",
			"Hydrate, stretch, protect me. In that order.",
			"I did my makeup for this. Don't let me down.",
		},
		Hit = {
			"EW. Not the new fit!",
			"Bestie, DO something!",
			"Not the hair! NOT THE HAIR!",
			"That dino has zero manners.",
			"Who invited the brainrots?",
			"My nails are drying, handle it!",
			"I'm too iconic for this.",
			"Personal space, sir!",
			"Somebody call my stylist!",
			"That's going on my story.",
			"Rude. Blocked. Reported.",
		},
		Low = {
			"I'm literally fading. HELP.",
			"Heal me, I'm serious!",
			"This is not a drill, besties!",
		},
		WaveClear = {
			"We ATE that.",
			"Slay, squad. SLAY.",
			"Okay, you're kinda my favorite now.",
			"Quick skincare break, brb.",
			"That was lowkey fire.",
			"Posting this on my story rn.",
			"Zero notes. Perfect wave.",
		},
		Boss = {
			"Umm. Why is he so BIG?",
			"Absolutely not. Handle it.",
			"This is so NOT giving.",
			"Is that a BOSS? In MY arena?",
			"Okay, this one is scary. Go go go!",
		},
		BossKill = {
			"Bye, big guy!",
			"Down he goes. Next.",
			"We're actually unstoppable.",
		},
		Revive = { "I'm BACK and I'm still iconic.", "Did you miss me? Obviously." },
		Lobby = {
			"Squad up, besties. I don't protect myself.",
			"New outfit? The boutique is right there.",
			"Your daily reward is waiting. Just saying.",
			"Wave 20 or you're not invited to my party.",
			"Quests reset every day. Go get that bag.",
			"Bring friends. More friends, more coins.",
		},
	},
}

----------------------------------------------------------------------
-- WAVES
----------------------------------------------------------------------
Config.Waves = {
	BaseCount = 6,
	CountPerWave = 2.2,
	MaxCount = 75,
	ExtraPerPlayer = 0.35, -- +35% enemies per extra squad member
	HealthScalePerWave = 0.13,
	DamageScalePerWave = 0.05,
	SpeedScalePerWave = 0.012,
	MaxSpeedScale = 1.35,
	PlayerHealthScale = 0.35, -- enemy HP +35% per extra squad member
	SpawnIntervalStart = 1.0,
	SpawnIntervalMin = 0.3,
	BossEvery = 5,
	BossMinionFraction = 0.6,
	DoubleBossFrom = 30, -- from this wave on, boss waves bring two bosses
	EarlyDamage = { 0.5, 0.7, 0.85 }, -- enemy damage multiplier for waves 1-3 (first-session win)
}

----------------------------------------------------------------------
-- ECONOMY
----------------------------------------------------------------------
Config.Economy = {
	StartingCoins = 150,
	WaveClearBase = 15,
	WaveClearPerWave = 6,
	BossKillBonus = 100, -- to every squad member
	VipMultiplier = 1.25,
	DoubleCoinsMultiplier = 2,
	CritChance = 0.1,
	CritMultiplier = 2,
}

Config.Daily = {
	Cooldown = 20 * 3600,
	StreakWindow = 48 * 3600,
	Rewards = { 100, 150, 200, 300, 400, 600, 1000 }, -- day 1..7 (day 7+ keeps the last value)
	Gems = { 0, 0, 5, 0, 10, 0, 25 }, -- bonus gems on day 3, 5 and 7
}

Config.Obby = { Coins = 500, Gems = 15 } -- Sky Runway chest, once per day

----------------------------------------------------------------------
-- GEMS  (the second currency: crates, evolutions, perks)
----------------------------------------------------------------------
Config.Gems = {
	KillChance = 0.01, -- any normal kill: 1% for a gem
	Elite = 2, -- elites always drop this many
	Boss = 5, -- bosses always drop this many (to the killer) + 2 to everyone else
	EveryWaves = 5, -- every 5th cleared wave: +MilestoneGems to the whole squad
	MilestoneGems = 3,
	StartingGems = 25,
}

----------------------------------------------------------------------
-- DIFFICULTY  (the leader picks one per run; unlocked by the leader's level)
----------------------------------------------------------------------
Config.Difficulties = {
	Normal = {
		Order = 1, Name = "NORMAL", Color = rgb(59, 227, 127), Level = 1, Waves = 15,
		Health = 1, Damage = 1, Speed = 1, Reward = 1, Gems = 1, EliteChance = 0.04,
		VictoryCoins = 600, VictoryGems = 10, Desc = "Survive 15 waves.",
	},
	Hard = {
		Order = 2, Name = "HARD", Color = rgb(255, 140, 40), Level = 8, Waves = 20,
		Health = 1.7, Damage = 1.4, Speed = 1.06, Reward = 1.6, Gems = 1.5, EliteChance = 0.08,
		VictoryCoins = 1500, VictoryGems = 25, Desc = "Survive 20 waves. Tougher everything.",
	},
	Nightmare = {
		Order = 3, Name = "NIGHTMARE", Color = rgb(255, 59, 92), Level = 20, Waves = 25,
		Health = 2.8, Damage = 1.9, Speed = 1.12, Reward = 2.5, Gems = 2.5, EliteChance = 0.14,
		VictoryCoins = 4000, VictoryGems = 60, Desc = "Survive 25 waves. Good luck, bestie.",
	},
	Endless = {
		Order = 4, Name = "ENDLESS", Color = rgb(41, 224, 255), Level = 12, Waves = nil,
		Health = 1.25, Damage = 1.15, Speed = 1.04, Reward = 1.35, Gems = 1.5, EliteChance = 0.08,
		Ramp = 0.06, -- extra enemy HP per wave after wave 20
		Desc = "No finish line. Climb the Endless leaderboard.",
	},
}
Config.DefaultDifficulty = "Normal"
Config.FirstWinMultiplier = 2 -- first VICTORY of the day pays double coins

----------------------------------------------------------------------
-- ELITES  (random tougher versions of normal enemies; gold, bigger, always drop gems)
----------------------------------------------------------------------
Config.Elites = {
	FromWave = 4,
	ChancePerWave = 0.002, -- added to the difficulty's EliteChance every wave
	Scale = 1.3,
	Health = 3.2,
	Damage = 1.5,
	Reward = 4,
	Color = rgb(255, 210, 63),
}

----------------------------------------------------------------------
-- MAPS  (the leader picks one; Level = leader level needed)
--   Families: spawn-weight multipliers per enemy family on that map
----------------------------------------------------------------------
Config.Maps = {
	NeonPark = {
		Order = 1, Name = "NEON PARK", Level = 1, Reward = 1, Color = rgb(255, 79, 184),
		Desc = "Where it all started. A hedge ring, gazebos and neon at golden hour.",
		Families = { Zombie = 1, Dino = 1, Brainrot = 1 },
		Lighting = {
			ClockTime = 17.3, Brightness = 2.2, Ambient = rgb(115, 88, 128), OutdoorAmbient = rgb(168, 135, 165),
			AtmoColor = rgb(255, 196, 210), AtmoDecay = rgb(150, 92, 172), AtmoDensity = 0.3, AtmoHaze = 1.6, AtmoGlare = 0.5,
			Tint = rgb(255, 244, 238), Saturation = 0.22, Contrast = 0.1, Bloom = 0.9, SunRays = 0.12,
		},
	},
	BeachParty = {
		Order = 2, Name = "BEACH PARTY", Level = 5, Reward = 1.15, Color = rgb(41, 224, 255),
		Desc = "Sun, sand and sharks in sneakers. Bosses rise from the sea. More brainrots.",
		Families = { Zombie = 0.8, Dino = 0.8, Brainrot = 1.7 },
		Lighting = {
			ClockTime = 12.8, Brightness = 3, Ambient = rgb(125, 116, 106), OutdoorAmbient = rgb(176, 166, 152),
			AtmoColor = rgb(200, 235, 255), AtmoDecay = rgb(120, 180, 230), AtmoDensity = 0.2, AtmoHaze = 0.8, AtmoGlare = 0.2,
			Tint = rgb(255, 250, 235), Saturation = 0.28, Contrast = 0.06, Bloom = 0.5, SunRays = 0.08, Diffuse = 0.8, Specular = 0.8,
		},
	},
	GlamMall = {
		Order = 3, Name = "GLAM MALL", Level = 12, Reward = 1.3, Color = rgb(255, 210, 63),
		Desc = "Black Friday... but zombies. Hold the mezzanine. More zombies.",
		Families = { Zombie = 1.8, Dino = 0.7, Brainrot = 1 },
		Lighting = {
			ClockTime = 13.5, Brightness = 2.3, Ambient = rgb(165, 140, 165), OutdoorAmbient = rgb(186, 165, 186),
			AtmoColor = rgb(255, 236, 226), AtmoDecay = rgb(210, 170, 182), AtmoDensity = 0.16, AtmoHaze = 0.5, AtmoGlare = 0,
			Tint = rgb(255, 246, 240), Saturation = 0.12, Contrast = 0.12, Bloom = 0.9, SunRays = 0.04, Specular = 1,
		},
	},
	HauntedProm = {
		Order = 4, Name = "HAUNTED PROM", Level = 20, Reward = 1.5, Color = rgb(160, 90, 255),
		Desc = "The dance floor is DEAD. A spiral graveyard at midnight, lots of zombies.",
		Families = { Zombie = 2, Dino = 0.6, Brainrot = 0.9 },
		Lighting = {
			ClockTime = 0.2, Brightness = 1.6, Ambient = rgb(98, 72, 142), OutdoorAmbient = rgb(92, 72, 138),
			AtmoColor = rgb(120, 80, 170), AtmoDecay = rgb(40, 20, 70), AtmoDensity = 0.4, AtmoHaze = 2.2, AtmoGlare = 0,
			Tint = rgb(225, 210, 255), Saturation = 0.1, Contrast = 0.16, Bloom = 1.1, SunRays = 0, Stars = 5000, MoonSize = 24,
		},
	},
	LavaRave = {
		Order = 5, Name = "LAVA RAVE", Level = 30, Reward = 1.75, Color = rgb(255, 120, 40),
		Desc = "Hot. Loud. Prehistoric. Four bridges over the lava. Dino heaven.",
		Families = { Zombie = 0.7, Dino = 2.2, Brainrot = 0.9 },
		Lighting = {
			ClockTime = 18.1, Brightness = 2, Ambient = rgb(136, 76, 62), OutdoorAmbient = rgb(156, 92, 72),
			AtmoColor = rgb(255, 140, 80), AtmoDecay = rgb(150, 45, 35), AtmoDensity = 0.38, AtmoHaze = 2.2, AtmoGlare = 0.6,
			Tint = rgb(255, 225, 205), Saturation = 0.22, Contrast = 0.15, Bloom = 1, SunRays = 0.15, SunSize = 30,
		},
	},
}
Config.DefaultMap = "NeonPark"

----------------------------------------------------------------------
-- COMBO + KILLSTREAKS  (kills within Window seconds keep the combo alive)
----------------------------------------------------------------------
Config.Combo = {
	Window = 4,
	CoinBonusPerKill = 0.01, -- +1% kill coins per combo step...
	MaxCoinBonus = 0.5, -- ...up to +50%
	MultiKillWindow = 0.45,
	MultiKill = { [2] = "DOUBLE KILL", [3] = "TRIPLE KILL", [4] = "QUAD KILL", [5] = "MEGA KILL", [7] = "ULTRA KILL" },
	Streaks = {
		{ At = 10, Text = "ON FIRE", Color = "Orange" },
		{ At = 25, Text = "UNSTOPPABLE", Color = "Pink" },
		{ At = 50, Text = "SLAYYY", Color = "Purple" },
		{ At = 100, Text = "ICONIC", Color = "Cyan" },
		{ At = 200, Text = "MAIN CHARACTER", Color = "Yellow" },
	},
}

----------------------------------------------------------------------
-- LEVELS + RANKS
----------------------------------------------------------------------
Config.Levels = {
	MaxLevel = 100,
	XPKill = 2,
	XPEliteKill = 5, -- enemies with 200+ base HP
	XPBossKill = 60,
	XPWaveBase = 10,
	XPWavePer = 2,
	CoinsPerLevel = 25, -- level-up reward = CoinsBase + level * CoinsPerLevel
	CoinsBase = 50,
}

Config.Ranks = {
	{ Level = 1, Name = "ROOKIE", Color = Color3.fromRGB(200, 200, 215) },
	{ Level = 5, Name = "BESTIE", Color = Color3.fromRGB(41, 224, 255) },
	{ Level = 10, Name = "BODYGUARD", Color = Color3.fromRGB(59, 227, 127) },
	{ Level = 20, Name = "SLAYER", Color = Color3.fromRGB(255, 140, 40) },
	{ Level = 30, Name = "ICON", Color = Color3.fromRGB(255, 79, 184) },
	{ Level = 45, Name = "LEGEND", Color = Color3.fromRGB(160, 90, 255) },
	{ Level = 60, Name = "MAIN CHARACTER", Color = Color3.fromRGB(255, 210, 63) },
}

----------------------------------------------------------------------
-- DAILY QUESTS  (3 random ones per day; Mode "Max" = best single-run value)
----------------------------------------------------------------------
Config.QuestsPerDay = 3
Config.QuestAllBonus = 500 -- extra coins for finishing all of today's quests
Config.Quests = {
	KillZ = { Kind = "Kill_Zombie", Goal = 60, Text = "Defeat 60 zombies", Coins = 250, XP = 80 },
	KillD = { Kind = "Kill_Dino", Goal = 40, Text = "Defeat 40 dinos", Coins = 250, XP = 80 },
	KillB = { Kind = "Kill_Brainrot", Goal = 50, Text = "Defeat 50 brainrots", Coins = 250, XP = 80 },
	Kill200 = { Kind = "Kill", Goal = 200, Text = "Defeat 200 enemies", Coins = 400, XP = 120 },
	Wave8 = { Kind = "Wave", Goal = 8, Mode = "Max", Text = "Clear wave 8 in one run", Coins = 350, XP = 120 },
	Wave12 = { Kind = "Wave", Goal = 12, Mode = "Max", Text = "Clear wave 12 in one run", Coins = 600, XP = 200 },
	Boss1 = { Kind = "Boss", Goal = 1, Text = "Defeat a boss", Coins = 300, XP = 100 },
	Boss3 = { Kind = "Boss", Goal = 3, Text = "Defeat 3 bosses", Coins = 700, XP = 220 },
	Combo25 = { Kind = "Combo", Goal = 25, Mode = "Max", Text = "Reach a 25x combo", Coins = 300, XP = 100 },
	Combo60 = { Kind = "Combo", Goal = 60, Mode = "Max", Text = "Reach a 60x combo", Coins = 650, XP = 200 },
	Play3 = { Kind = "Match", Goal = 3, Text = "Play 3 matches", Coins = 200, XP = 60 },
	Ability10 = { Kind = "Ability", Goal = 10, Text = "Use 10 abilities", Coins = 200, XP = 70 },
	Heal5 = { Kind = "Heal", Goal = 5, Text = "Heal the Baddie 5 times", Coins = 250, XP = 80 },
	Coins1k = { Kind = "Coins", Goal = 1000, Text = "Earn 1,000 coins in matches", Coins = 300, XP = 90 },
	Squad = { Kind = "SquadMatch", Goal = 1, Text = "Play a match with a friend", Coins = 400, XP = 120 },
	Win1 = { Kind = "Win", Goal = 1, Text = "Win a run (any difficulty)", Coins = 500, XP = 150 },
	Elite5 = { Kind = "Elite", Goal = 5, Text = "Defeat 5 elite enemies", Coins = 350, XP = 110 },
	Gems20 = { Kind = "Gems", Goal = 20, Text = "Collect 20 gems in matches", Coins = 300, XP = 100 },
}

----------------------------------------------------------------------
-- WEEKLY QUESTS  (4 per week, reset Monday 00:00 UTC; bigger goals, gem rewards)
----------------------------------------------------------------------
Config.WeeklyPerWeek = 4
Config.WeeklyAllBonus = 100 -- gems for finishing all of this week's quests
Config.WeeklyQuests = {
	Kill1500 = { Kind = "Kill", Goal = 1500, Text = "Defeat 1,500 enemies", Gems = 40, Coins = 2500 },
	Boss15 = { Kind = "Boss", Goal = 15, Text = "Defeat 15 bosses", Gems = 45, Coins = 2500 },
	Win3 = { Kind = "Win", Goal = 3, Text = "Win 3 runs", Gems = 50, Coins = 3000 },
	HardWin = { Kind = "HardWin", Goal = 1, Text = "Win a run on HARD or NIGHTMARE", Gems = 60, Coins = 4000 },
	Waves100 = { Kind = "WaveClear", Goal = 100, Text = "Clear 100 waves", Gems = 40, Coins = 2500 },
	Ability150 = { Kind = "Ability", Goal = 150, Text = "Use 150 abilities", Gems = 35, Coins = 2000 },
	Crates3 = { Kind = "Crate", Goal = 3, Text = "Open 3 crates", Gems = 30, Coins = 2000 },
	Upgrade5 = { Kind = "WeaponUpgrade", Goal = 5, Text = "Upgrade weapons 5 times", Gems = 35, Coins = 1500 },
	Elite40 = { Kind = "Elite", Goal = 40, Text = "Defeat 40 elite enemies", Gems = 45, Coins = 2500 },
	Squad5 = { Kind = "SquadMatch", Goal = 5, Text = "Play 5 matches with friends", Gems = 50, Coins = 3000 },
	Endless25 = { Kind = "EndlessWave", Goal = 25, Mode = "Max", Text = "Reach wave 25 in ENDLESS", Gems = 60, Coins = 4000 },
	Combo150 = { Kind = "Combo", Goal = 150, Mode = "Max", Text = "Reach a 150x combo", Gems = 40, Coins = 2500 },
}

----------------------------------------------------------------------
-- BADDIE OUTFITS   (Unlock: Price in coins, or Level, Code, PassKey)
----------------------------------------------------------------------
Config.Outfits = {
	Classic = {
		Order = 1, Name = "Pink Diva", Price = 0, Acc = "Crown",
		Top = rgb(255, 60, 160), TopAccent = rgb(255, 255, 255), Bottom = rgb(80, 110, 190),
		Shoes = rgb(250, 250, 255), Sole = rgb(255, 80, 180), Hair = rgb(175, 85, 255), Lips = rgb(255, 60, 120),
	},
	Bubblegum = {
		Order = 2, Name = "Bubblegum", Price = 800, Acc = "Bow",
		Top = rgb(255, 170, 220), TopAccent = rgb(130, 220, 255), Bottom = rgb(130, 220, 255),
		Shoes = rgb(255, 255, 255), Sole = rgb(130, 220, 255), Hair = rgb(255, 120, 200), Lips = rgb(255, 90, 160),
	},
	Beach = {
		Order = 3, Name = "Beach Babe", Price = 1500, Acc = "Shades",
		Top = rgb(255, 214, 70), TopAccent = rgb(255, 120, 60), Bottom = rgb(40, 200, 190),
		Shoes = rgb(255, 150, 60), Sole = rgb(255, 255, 255), Hair = rgb(255, 225, 140), Lips = rgb(255, 110, 90),
	},
	Goth = {
		Order = 4, Name = "Goth Glam", Price = 2500, Acc = "Horns",
		Top = rgb(30, 25, 35), TopAccent = rgb(160, 20, 60), Bottom = rgb(90, 10, 40),
		Shoes = rgb(20, 20, 25), Sole = rgb(160, 20, 60), Hair = rgb(25, 20, 30), Lips = rgb(110, 0, 40),
	},
	Gym = {
		Order = 5, Name = "Gym Rat", Price = 4000, Acc = "Cap",
		Top = rgb(150, 255, 70), TopAccent = rgb(20, 20, 25), Bottom = rgb(25, 25, 30),
		Shoes = rgb(255, 255, 255), Sole = rgb(150, 255, 70), Hair = rgb(120, 70, 40), Lips = rgb(230, 90, 110),
	},
	Royal = {
		Order = 6, Name = "Royal Slay", Price = 8000, Acc = "Crown",
		Top = rgb(110, 40, 200), TopAccent = rgb(255, 210, 63), Bottom = rgb(60, 20, 120),
		Shoes = rgb(255, 210, 63), Sole = rgb(110, 40, 200), Hair = rgb(250, 240, 250), Lips = rgb(200, 30, 90),
	},
	Y2K = {
		Order = 7, Name = "Y2K Princess", Code = true, Acc = "Shades",
		Top = rgb(200, 150, 255), TopAccent = rgb(255, 255, 255), Bottom = rgb(160, 200, 255),
		Shoes = rgb(255, 120, 220), Sole = rgb(255, 255, 255), Hair = rgb(255, 200, 90), Lips = rgb(255, 120, 190),
	},
	PopStar = {
		Order = 8, Name = "Pop Star", Level = 10, Acc = "Headphones",
		Top = rgb(220, 225, 240), TopAccent = rgb(255, 60, 160), Bottom = rgb(30, 30, 40),
		Shoes = rgb(255, 60, 160), Sole = rgb(30, 30, 40), Hair = rgb(255, 90, 90), Lips = rgb(220, 20, 80),
		Shiny = true,
	},
	Angel = {
		Order = 9, Name = "Angel Mode", Level = 20, Acc = "Halo",
		Top = rgb(255, 255, 255), TopAccent = rgb(255, 225, 140), Bottom = rgb(245, 240, 255),
		Shoes = rgb(255, 255, 255), Sole = rgb(255, 210, 63), Hair = rgb(255, 235, 170), Lips = rgb(255, 130, 160),
	},
	Neon = {
		Order = 10, Name = "Neon Raver", PassKey = "VIP", Acc = "Headphones",
		Top = rgb(41, 224, 255), TopAccent = rgb(255, 60, 200), Bottom = rgb(20, 20, 30),
		Shoes = rgb(255, 60, 200), Sole = rgb(41, 224, 255), Hair = rgb(255, 60, 200), Lips = rgb(41, 224, 255),
		Neon = true,
	},
	Phoenix = {
		Order = 11, Name = "Phoenix Queen", Rebirth = 1, Acc = "Crown",
		Top = rgb(255, 120, 30), TopAccent = rgb(255, 230, 90), Bottom = rgb(180, 30, 40),
		Shoes = rgb(255, 210, 63), Sole = rgb(255, 80, 30), Hair = rgb(255, 90, 40), Lips = rgb(200, 20, 50),
		Neon = true,
	},
}
Config.DefaultOutfit = "Classic"

----------------------------------------------------------------------
-- ENEMIES   (Model = builder in ServerScriptService.Server.Lib.Models)
-- Traits: Armor, Ranged, Healer, Charge, Blink, Split, Aura, Thorns, Knock, Flyer
----------------------------------------------------------------------
Config.FamilyColors = {
	Zombie = rgb(120, 220, 90),
	Dino = rgb(255, 150, 40),
	Brainrot = rgb(255, 80, 200),
}

Config.Enemies = {
	-- ZOMBIES
	Zombie = { Name = "Zombie", Family = "Zombie", Model = "Zombie", Health = 60, Speed = 9, Damage = 4, AttackRate = 1.0, Reward = 3, MinWave = 1, Weight = 10, Desc = "Slow. Hungry. Mostly harmless alone." },
	Crawler = { Name = "Crawler", Family = "Zombie", Model = "Crawler", Health = 30, Speed = 13, Damage = 3, AttackRate = 0.8, Reward = 3, MinWave = 2, Weight = 5, Desc = "Low and fast. Look down!" },
	ZombieRunner = { Name = "Sprinter Zombie", Family = "Zombie", Model = "ZombieRunner", Health = 35, Speed = 17, Damage = 3, AttackRate = 0.8, Reward = 4, MinWave = 3, Weight = 6, Desc = "Skipped leg day? Never." },
	ConeZombie = { Name = "Cone Head", Family = "Zombie", Model = "ConeZombie", Health = 90, Speed = 9, Damage = 5, AttackRate = 1.0, Reward = 5, MinWave = 4, Weight = 6, Desc = "Takes half damage until the cone breaks.", Traits = { Armor = { Reduction = 0.5, BreakAt = 0.5 } } },
	Spitter = { Name = "Spitter", Family = "Zombie", Model = "Spitter", Health = 55, Speed = 8, Damage = 6, AttackRate = 2.6, Reward = 6, MinWave = 6, Weight = 4, Desc = "Spits acid from range.", Traits = { Ranged = { Range = 34, Radius = 5, Speed = 42, Color = rgb(150, 255, 60) } } },
	ZombieBrute = { Name = "Brute Zombie", Family = "Zombie", Model = "ZombieBrute", Health = 260, Speed = 7, Damage = 14, AttackRate = 1.5, Reward = 12, MinWave = 6, Weight = 3, Desc = "Big, angry, slow." },
	Nurse = { Name = "Night Nurse", Family = "Zombie", Model = "Nurse", Health = 120, Speed = 8, Damage = 4, AttackRate = 1.2, Reward = 10, MinWave = 9, Weight = 2, Desc = "Heals nearby enemies. Kill her first!", Traits = { Healer = { Radius = 18, Amount = 0.12, Every = 4 } } },

	-- DINOS
	Compy = { Name = "Compy Pack", Family = "Dino", Model = "Compy", Health = 22, Speed = 18, Damage = 2, AttackRate = 0.6, Reward = 2, MinWave = 3, Weight = 4, Swarm = 3, Desc = "Tiny dinos. Always in packs of three." },
	Raptor = { Name = "Raptor", Family = "Dino", Model = "Raptor", Health = 70, Speed = 19, Damage = 4, AttackRate = 0.7, Reward = 6, MinWave = 4, Weight = 6, Desc = "Clever girl." },
	Ptero = { Name = "Ptero Pete", Family = "Dino", Model = "Ptero", Health = 65, Speed = 14, Damage = 5, AttackRate = 1.0, Reward = 7, MinWave = 7, Weight = 4, Desc = "Flies above the crowd. Shoot it down!", Traits = { Flyer = true } },
	Trike = { Name = "Tricera-Tank", Family = "Dino", Model = "Trike", Health = 380, Speed = 8, Damage = 16, AttackRate = 1.6, Reward = 18, MinWave = 8, Weight = 2, Desc = "Three horns, zero chill." },
	Ankylo = { Name = "Ankylo-Bonk", Family = "Dino", Model = "Ankylo", Health = 450, Speed = 7, Damage = 18, AttackRate = 1.7, Reward = 20, MinWave = 10, Weight = 2, Desc = "Charges when it gets close.", Traits = { Charge = { Range = 34, Mult = 3.0, Time = 1.1, Every = 6 } } },
	Dilo = { Name = "Dilo Spitz", Family = "Dino", Model = "Dilo", Health = 80, Speed = 11, Damage = 7, AttackRate = 2.2, Reward = 8, MinWave = 11, Weight = 3, Desc = "Frilly neck, venom spit.", Traits = { Ranged = { Range = 38, Radius = 5, Speed = 48, Color = rgb(255, 230, 40) } } },

	-- BRAINROTS (original characters)
	Toastino = { Name = "Toastino Tornadino", Family = "Brainrot", Model = "Toastino", Health = 50, Speed = 15, Damage = 3, AttackRate = 0.8, Reward = 5, MinWave = 2, Weight = 6, Desc = "A toast. In a tornado. Don't ask." },
	Sharkini = { Name = "Sharkini Sneakerini", Family = "Brainrot", Model = "Sharkini", Health = 70, Speed = 15, Damage = 5, AttackRate = 0.9, Reward = 7, MinWave = 5, Weight = 5, Desc = "Fresh kicks. Sprints at you.", Traits = { Charge = { Range = 30, Mult = 2.2, Time = 0.8, Every = 4 } } },
	Pizza = { Name = "Pizzarello Bombarello", Family = "Brainrot", Model = "Pizza", Health = 45, Speed = 14, Damage = 60, AttackRate = 1, Reward = 7, MinWave = 5, Weight = 4, Explodes = true, ExplodeRadius = 12, Desc = "Explodes! Pop it near a crowd for a chain reaction." },
	Fridge = { Name = "Frigorifero Grandioso", Family = "Brainrot", Model = "Fridge", Health = 320, Speed = 6, Damage = 14, AttackRate = 1.5, Reward = 15, MinWave = 7, Weight = 3, Desc = "A fridge with feelings. Very tanky." },
	Bonkolini = { Name = "Legnolini Bonkolini", Family = "Brainrot", Model = "Bonkolini", Health = 300, Speed = 7, Damage = 16, AttackRate = 1.6, Reward = 16, MinWave = 8, Weight = 3, Desc = "Bonks players into next week.", Traits = { Knock = 80 } },
	Bananino = { Name = "Bananino Splittino", Family = "Brainrot", Model = "Bananino", Health = 140, Speed = 10, Damage = 6, AttackRate = 1.1, Reward = 9, MinWave = 9, Weight = 3, Desc = "Splits into two mini bananas.", Traits = { Split = { Into = "MiniBanana", Count = 2 } } },
	Cactuso = { Name = "Cactuso Abbraccio", Family = "Brainrot", Model = "Cactuso", Health = 220, Speed = 6, Damage = 10, AttackRate = 1.4, Reward = 12, MinWave = 10, Weight = 2, Desc = "Hug it with a bat and you'll regret it.", Traits = { Thorns = 8 } },
	Ninjaccino = { Name = "Ninjaccino Espresso", Family = "Brainrot", Model = "Ninjaccino", Health = 90, Speed = 12, Damage = 6, AttackRate = 1.0, Reward = 10, MinWave = 12, Weight = 3, Desc = "Teleports forward. Too much caffeine.", Traits = { Blink = { Every = 4.5, Distance = 16 } } },
	Duckini = { Name = "Disco Duckini", Family = "Brainrot", Model = "Duckini", Health = 150, Speed = 9, Damage = 5, AttackRate = 1.2, Reward = 12, MinWave = 13, Weight = 2, Desc = "Its disco aura speeds up everyone nearby.", Traits = { Aura = { Radius = 16, SpeedMult = 1.35 } } },
	MiniBanana = { Name = "Mini Bananino", Family = "Brainrot", Model = "MiniBanana", Health = 30, Speed = 15, Damage = 3, AttackRate = 0.8, Reward = 2, MinWave = 999, Weight = 0, Desc = "Small but annoying." },
}

Config.Bosses = {
	ZombieKing = { Name = "THE ZOMBIE KING", Family = "Zombie", Model = "ZombieKing", Health = 1600, Speed = 7, Damage = 30, AttackRate = 1.8, Reward = 80, Ability = "Summon", Minion = "Zombie", MinionCount = 2, AbilityEvery = 11, Tagline = "He wants your crown." },
	MegaRex = { Name = "MEGA REX", Family = "Dino", Model = "MegaRex", Health = 3200, Speed = 9, Damage = 45, AttackRate = 2.0, Reward = 120, Ability = "Stomp", StompRadius = 24, StompDamage = 25, AbilityEvery = 7, Tagline = "Tiny arms. Huge attitude." },
	Meatballo = { Name = "MAMMA MIA MEATBALLO", Family = "Brainrot", Model = "Meatballo", Health = 4500, Speed = 6, Damage = 50, AttackRate = 2.0, Reward = 150, Ability = "Summon", Minion = "Toastino", MinionCount = 2, AbilityEvery = 8, Tagline = "Extra sauce. Extra rage." },
	DJDecay = { Name = "DJ DECAY", Family = "Zombie", Model = "DJDecay", Health = 3800, Speed = 7, Damage = 40, AttackRate = 1.8, Reward = 170, Ability = "Rally", Minion = "ZombieRunner", MinionCount = 3, RallyMult = 1.4, RallyTime = 6, AbilityEvery = 10, Tagline = "Drops the beat. And the bodies." },
	Spino = { Name = "SPINO MAXIMUS", Family = "Dino", Model = "Spino", Health = 4400, Speed = 9, Damage = 55, AttackRate = 2.0, Reward = 190, Ability = "Charge", ChargeMult = 3.6, ChargeTime = 1.4, ChargeDamage = 30, AbilityEvery = 9, Tagline = "Sail on its back. Rage in its heart." },
	Aeroplano = { Name = "AEROPLANO ALLIGATORE", Family = "Brainrot", Model = "Aeroplano", Health = 5000, Speed = 10, Damage = 45, AttackRate = 2.0, Reward = 220, Ability = "Bombs", BombCount = 5, BombRadius = 9, BombDamage = 32, BombDelay = 1.5, AbilityEvery = 6, Traits = { Flyer = true }, Tagline = "Half plane. Half gator. All bombs." },
}
Config.BossOrder = { "ZombieKing", "MegaRex", "Meatballo", "DJDecay", "Spino", "Aeroplano" }

----------------------------------------------------------------------
-- WEAPONS
--   Kind: Hitscan | Pierce | Explosive | Spread (pellets) | Cone (short-range AoE) |
--         Chain (lightning jumps) | Boomerang (out and back) | Melee
--   Anim: which body animation the client plays (see Controllers/WeaponAnims)
----------------------------------------------------------------------
Config.Weapons = {
	Blaster = { Order = 1, Name = "Starter Blaster", Price = 0, Kind = "Hitscan", Anim = "pistol", Damage = 22, Cooldown = 0.35, Range = 160, Auto = false, Color = rgb(41, 224, 255), Desc = "Reliable pew pew.", Sound = "Shoot", Pitch = 1.1 },
	BonkBat = { Order = 2, Name = "Bonk Bat", Price = 0, Kind = "Melee", Anim = "swing", Damage = 45, Cooldown = 0.55, Range = 9, Arc = 0.2, MaxTargets = 3, Color = rgb(200, 140, 80), Desc = "BONK! Hits up to 3.", Sound = "Swing", Pitch = 1 },
	RapidBlaster = { Order = 3, Name = "Rapid Blaster", Price = 750, Kind = "Hitscan", Anim = "smg", Damage = 12, Cooldown = 0.1, Range = 140, Auto = true, Spread = 0.03, Color = rgb(123, 255, 90), Desc = "Hold to spray. Brrrrt.", Sound = "ShootAlt", Pitch = 1.35 },
	FreezeRay = { Order = 4, Name = "Freeze Ray", Price = 1500, Kind = "Hitscan", Anim = "smg", Damage = 16, Cooldown = 0.2, Range = 150, Auto = true, Slow = 0.5, SlowTime = 2, Color = rgb(150, 230, 255), Desc = "Slows enemies by 50%.", Sound = "ShootAlt", Pitch = 1.7 },
	GlitterShotgun = { Order = 5, Name = "Glitter Shotgun", Price = 2200, Kind = "Spread", Anim = "shotgun", Damage = 12, Pellets = 7, Spread = 0.09, Cooldown = 0.85, Range = 55, Color = rgb(255, 120, 210), Desc = "7 sparkly pellets. Up close = deleted.", Sound = "Shotgun", Pitch = 1.05 },
	BoomCannon = { Order = 6, Name = "Boom Cannon", Price = 3000, Kind = "Explosive", Anim = "heavy", Damage = 95, Radius = 14, Cooldown = 1.3, Range = 200, Color = rgb(255, 120, 40), Desc = "Big splash damage.", Sound = "Cannon", Pitch = 1 },
	PurseBoomerang = { Order = 7, Name = "Designer Boomerang", Price = 3800, Kind = "Boomerang", Anim = "throw", Damage = 48, Range = 48, HitRadius = 3.2, FlightTime = 0.9, ReturnMult = 0.75, Cooldown = 1.0, Color = rgb(255, 90, 170), Desc = "Hits everything on the way out AND back.", Sound = "Whoosh", Pitch = 1.2 },
	HairsprayFlamer = { Order = 8, Name = "Hairspray Flamer", Price = 4500, Kind = "Cone", Anim = "flamer", Damage = 8, Cooldown = 0.12, Range = 22, ConeDot = 0.8, MaxTargets = 10, Auto = true, Color = rgb(255, 140, 60), Desc = "Hairspray + lighter. Melts crowds.", Sound = "Flame", Pitch = 1 },
	ZapWand = { Order = 9, Name = "Zap Wand", Price = 5200, Kind = "Chain", Anim = "wand", Damage = 42, Chains = 5, ChainRange = 18, Falloff = 0.8, Cooldown = 0.55, Range = 120, Color = rgb(120, 230, 255), Desc = "Lightning jumps between 5 enemies.", Sound = "Zap", Pitch = 1.1 },
	Railgun = { Order = 10, Name = "Laser Railgun", Price = 6000, Kind = "Pierce", Anim = "rail", Damage = 170, Pierce = 5, Cooldown = 1.1, Range = 260, Color = rgb(255, 60, 200), Desc = "Pierces 5 enemies.", Sound = "Railgun", Pitch = 1 },
	NeonKatana = { Order = 11, Name = "Neon Katana", Price = 7000, Kind = "Melee", Anim = "slash", Damage = 80, Cooldown = 0.6, Range = 13, Arc = -0.1, MaxTargets = 6, Dash = 46, Color = rgb(60, 240, 255), Desc = "Dash slash. Very anime.", Sound = "Slash", Pitch = 1 },
	DiscoMinigun = { Order = 12, Name = "Disco Minigun", Price = 8500, Kind = "Hitscan", Anim = "minigun", Damage = 9, Cooldown = 0.07, Range = 150, Auto = true, Spread = 0.035, SpinUp = 0.45, Color = rgb(190, 120, 255), Desc = "Spin up, then party.", Sound = "MinigunShot", Pitch = 1 },
	GoldenHammer = { Order = 13, Name = "Golden Bonk Hammer", Price = 10000, Kind = "Melee", Anim = "smash", Damage = 150, Cooldown = 0.9, Range = 13, Arc = -0.3, MaxTargets = 12, Color = rgb(255, 210, 63), Desc = "Huge arc smash.", Sound = "Swing", Pitch = 0.75 },
	VipBlaster = { Order = 14, Name = "VIP Golden Blaster", Price = -1, PassKey = "VIP", Kind = "Hitscan", Anim = "pistol", Damage = 38, Cooldown = 0.2, Range = 180, Auto = true, Color = rgb(255, 215, 0), Desc = "VIP exclusive.", Sound = "Shoot", Pitch = 0.9 },
	NebulaScythe = { Order = 15, Name = "Nebula Scythe", Price = 12000, Kind = "Melee", Anim = "reap", Damage = 120, Cooldown = 0.7, Range = 16, Arc = -0.5, MaxTargets = 16, Dash = 60, Color = rgb(140, 90, 255), Desc = "FULL SPIN reaper. Hits everything around you.", Sound = "Slash", Pitch = 0.85 },
	MeteorBazooka = { Order = 16, Name = "Meteor Bazooka", Price = 15000, Kind = "Explosive", Anim = "bazooka", Damage = 140, Radius = 18, Cooldown = 1.4, Range = 220, Color = rgb(255, 70, 90), Desc = "Shoulder-fired meteor. Craters included.", Sound = "Cannon", Pitch = 0.8 },
	VoidVacuum = { Order = 17, Name = "Void Vacuum", Price = 13500, Kind = "Cone", Anim = "vacuum", Damage = 14, Cooldown = 0.1, Range = 24, ConeDot = 0.72, MaxTargets = 12, Auto = true, Color = rgb(90, 40, 160), Desc = "Sucks the life out of the whole crowd.", Sound = "Flame", Pitch = 0.65 },
	PrismSniper = { Order = 18, Name = "Prism Sniper", Price = 18000, Kind = "Pierce", Anim = "sniper", Damage = 340, Pierce = 12, Cooldown = 1.5, Range = 320, Color = rgb(80, 255, 220), Desc = "One beam. Twelve bodies. No survivors.", Sound = "Railgun", Pitch = 1.3 },
}

----------------------------------------------------------------------
-- WEAPON LEVELS + EVOLUTION
--   Levels 1-10 bought with coins: +12% damage and 2% faster per level.
--   At level 10 a weapon can EVOLVE (coins + gems): new name, glowing look and a bonus.
--   Evo fields: Damage / Cooldown are multipliers, everything else is ADDED to the base stat.
----------------------------------------------------------------------
Config.WeaponLevels = {
	MaxLevel = 10,
	DamagePerLevel = 0.12,
	CooldownPerLevel = 0.02,
	CostGrowth = 1.38,
	MinBaseCost = 200,
	BaseCostFraction = 0.2, -- level 1 -> 2 costs 20% of the weapon's price (at least MinBaseCost)
	EvolveCoinFraction = 1.5, -- evolving costs 150% of the weapon's price in coins (at least 3000)
	EvolveDamage = 1.3, -- every evolution: +30% damage on top of its bonus
}

Config.WeaponEvo = {
	Blaster = { Name = "Hyper Blaster", Gems = 40, Color = rgb(255, 80, 220), Pierce = 2, Desc = "Shots pierce 2 enemies" },
	BonkBat = { Name = "Bonk Bat X", Gems = 40, Color = rgb(255, 120, 40), MaxTargets = 3, Desc = "+3 targets per swing" },
	RapidBlaster = { Name = "Rapid Blaster EX", Gems = 60, Color = rgb(60, 255, 200), Cooldown = 0.85, Desc = "15% faster fire rate" },
	FreezeRay = { Name = "Absolute Zero", Gems = 70, Color = rgb(170, 240, 255), SlowTime = 1.5, Pierce = 2, Desc = "Longer freeze, pierces 2" },
	GlitterShotgun = { Name = "Diamond Shotgun", Gems = 80, Color = rgb(190, 240, 255), Pellets = 3, Desc = "+3 pellets" },
	BoomCannon = { Name = "MEGA Boom Cannon", Gems = 90, Color = rgb(255, 60, 60), Radius = 6, Desc = "+6 blast radius" },
	PurseBoomerang = { Name = "Couture Boomerang", Gems = 100, Color = rgb(255, 210, 63), HitRadius = 1.5, Range = 12, Desc = "Bigger, longer throws" },
	HairsprayFlamer = { Name = "Inferno Spray", Gems = 110, Color = rgb(255, 60, 120), Range = 6, MaxTargets = 6, Desc = "+6 range, +6 targets" },
	ZapWand = { Name = "Storm Scepter", Gems = 120, Color = rgb(255, 240, 90), Chains = 4, Desc = "+4 lightning jumps" },
	Railgun = { Name = "Photon Railgun", Gems = 130, Color = rgb(120, 255, 255), Pierce = 5, Desc = "Pierces 10 enemies" },
	NeonKatana = { Name = "Ultra Katana", Gems = 140, Color = rgb(255, 60, 200), Range = 4, MaxTargets = 4, Desc = "+4 reach, +4 targets" },
	DiscoMinigun = { Name = "Rave Minigun", Gems = 150, Color = rgb(255, 255, 255), Cooldown = 0.9, Desc = "10% faster spin" },
	GoldenHammer = { Name = "Diamond Hammer", Gems = 160, Color = rgb(150, 230, 255), MaxTargets = 8, Range = 3, Desc = "+8 targets, +3 reach" },
	VipBlaster = { Name = "VIP Platinum Blaster", Gems = 100, Color = rgb(235, 235, 255), Pierce = 2, Desc = "Shots pierce 2 enemies" },
	NebulaScythe = { Name = "Reaper Scythe", Gems = 170, Color = rgb(255, 70, 200), MaxTargets = 6, Range = 2, Desc = "+6 targets, +2 reach" },
	MeteorBazooka = { Name = "COMET BAZOOKA", Gems = 180, Color = rgb(90, 220, 255), Radius = 5, Damage = 1.15, Desc = "+5 blast radius, +15% damage" },
	VoidVacuum = { Name = "Singularity Vac", Gems = 160, Color = rgb(30, 255, 190), Range = 6, MaxTargets = 6, Desc = "+6 range, +6 targets" },
	PrismSniper = { Name = "PRISMCANNON", Gems = 200, Color = rgb(255, 255, 120), Pierce = 8, Desc = "Pierces 20 enemies" },
}

----------------------------------------------------------------------
-- UPGRADES  (permanent, bought with coins)
----------------------------------------------------------------------
Config.Upgrades = {
	Power = { Order = 1, Name = "Power", Icon = "sword", Desc = "+10% weapon damage per level", MaxLevel = 10, BaseCost = 200, CostGrowth = 1.6, PerLevel = 0.10 },
	Speed = { Order = 2, Name = "Zoomies", Icon = "bolt", Desc = "+1 walk speed per level", MaxLevel = 8, BaseCost = 150, CostGrowth = 1.5, PerLevel = 1 },
	GlowUp = { Order = 3, Name = "Baddie Glow-Up", Icon = "heart", Desc = "+150 Baddie HP per level (squad uses the best)", MaxLevel = 10, BaseCost = 300, CostGrowth = 1.55, PerLevel = 150 },
}

----------------------------------------------------------------------
-- ABILITIES  (players pick 3 for Q / E / R; unlocked with coins + level, upgraded to Lv 5)
--   PerLevel: added to the stat for every level above 1 (Cooldown goes down)
--   Kind decides how the server runs it (see Systems/Abilities)
----------------------------------------------------------------------
Config.AbilityMaxLevel = 5
Config.AbilityCostGrowth = 1.7
Config.DefaultLoadout = { "Heal", "Shockwave", "Nuke" }
Config.LoadoutKeys = { Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.R }
Config.Abilities = {
	Heal = {
		Order = 1, Name = "HEAL HER", Icon = "heart", Color = "Pink", Price = 0, Level = 1,
		Cooldown = 35, Amount = 0.2, PerLevel = { Amount = 0.04, Cooldown = -2 },
		Desc = "Heal the Baddie for {Amount}% of her HP.",
	},
	Shockwave = {
		Order = 2, Name = "SHOCKWAVE", Icon = "ring", Color = "Cyan", Price = 0, Level = 1,
		Cooldown = 14, Damage = 60, Radius = 18, PerLevel = { Damage = 22, Radius = 1.5 },
		Desc = "Slam the ground: {Damage} damage + knockback in {Radius} studs.",
	},
	Nuke = {
		Order = 3, Name = "NUKE", Icon = "nuke", Color = "Yellow", Price = 0, Level = 1,
		Charge = 25, Damage = 400, BossFraction = 0.08, PerLevel = { Damage = 140, Charge = -2 },
		Desc = "Charged by {Charge} kills. Hits EVERY enemy for {Damage}.",
	},
	Dash = {
		Order = 4, Name = "SLAY DASH", Icon = "dash", Color = "Cyan", Price = 1200, Level = 3,
		Cooldown = 8, Damage = 70, Distance = 26, Width = 5, PerLevel = { Damage = 28, Cooldown = -0.6 },
		Desc = "Dash {Distance} studs, slicing everything in your path for {Damage}.",
	},
	GlitterBomb = {
		Order = 5, Name = "GLITTER BOMB", Icon = "bomb", Color = "Purple", Price = 2000, Level = 5,
		Cooldown = 12, Damage = 110, Radius = 14, Slow = 3, Range = 60, PerLevel = { Damage = 38, Radius = 1 },
		Desc = "Throw a bomb: {Damage} damage + slows for {Slow}s.",
	},
	Freeze = {
		Order = 6, Name = "ICE QUEEN", Icon = "snowflake", Color = "Cyan", Price = 3200, Level = 8,
		Cooldown = 22, Damage = 30, Radius = 24, Duration = 3, PerLevel = { Duration = 0.5, Radius = 2, Damage = 15 },
		Desc = "Freeze everything within {Radius} studs for {Duration}s.",
	},
	Shield = {
		Order = 7, Name = "BUBBLE SHIELD", Icon = "shield", Color = "Cyan", Price = 4200, Level = 11,
		Cooldown = 40, Duration = 5, PerLevel = { Duration = 1, Cooldown = -2 },
		Desc = "The Baddie takes ZERO damage for {Duration}s.",
	},
	Hype = {
		Order = 8, Name = "MAIN CHARACTER", Icon = "star", Color = "Pink", Price = 5500, Level = 14,
		Cooldown = 30, Duration = 7, Damage = 50, FireRate = 30, PerLevel = { Duration = 1, Damage = 10 },
		Desc = "+{Damage}% damage and +{FireRate}% fire rate for {Duration}s.",
	},
	Turret = {
		Order = 9, Name = "DISCO TURRET", Icon = "disco", Color = "Purple", Price = 7000, Level = 18,
		Cooldown = 35, Duration = 14, Damage = 20, Rate = 0.25, Range = 60, PerLevel = { Damage = 8, Duration = 2 },
		Desc = "Drop a disco turret: {Damage} damage x4/s for {Duration}s.",
	},
	Meteor = {
		Order = 10, Name = "STAR RAIN", Icon = "meteor", Color = "Orange", Price = 8500, Level = 22,
		Cooldown = 28, Damage = 95, Radius = 7, Area = 16, Count = 10, Range = 70, PerLevel = { Damage = 28, Count = 2 },
		Desc = "{Count} shooting stars rain on your target for {Damage} each.",
	},
	Storm = {
		Order = 11, Name = "THUNDER DIVA", Icon = "bolt", Color = "Yellow", Price = 10000, Level = 26,
		Cooldown = 24, Damage = 160, Strikes = 6, Range = 90, PerLevel = { Damage = 45, Strikes = 1 },
		Desc = "Lightning smites {Strikes} enemies for {Damage}.",
	},
	Decoy = {
		Order = 12, Name = "CARDBOARD BADDIE", Icon = "decoy", Color = "Pink", Price = 12000, Level = 30,
		Cooldown = 40, Duration = 7, Range = 50, PerLevel = { Duration = 1.5, Cooldown = -2 },
		Desc = "A fake Baddie distracts enemies for {Duration}s.",
	},
}

----------------------------------------------------------------------
-- CRATES + COSMETICS
--   Skin   = recolors every weapon you hold        Trail  = follows you around
--   Effect = plays where enemies YOU kill pop       Duplicates turn into coins.
----------------------------------------------------------------------
Config.RarityOrder = { "Common", "Rare", "Epic", "Legendary", "Mythic" }
Config.Rarities = {
	Common = { Order = 1, Name = "COMMON", Color = rgb(200, 200, 215), Refund = 300 },
	Rare = { Order = 2, Name = "RARE", Color = rgb(41, 170, 255), Refund = 800 },
	Epic = { Order = 3, Name = "EPIC", Color = rgb(170, 80, 255), Refund = 2000 },
	Legendary = { Order = 4, Name = "LEGENDARY", Color = rgb(255, 200, 40), Refund = 5000 },
	Mythic = { Order = 5, Name = "MYTHIC", Color = rgb(255, 60, 170), Refund = 12000 },
}

Config.Crates = {
	Basic = {
		Order = 1, Name = "BASIC CRATE", Coins = 2500, Color = rgb(150, 110, 70),
		Odds = { Common = 70, Rare = 25, Epic = 5 },
	},
	Glam = {
		Order = 2, Name = "GLAM CRATE", Gems = 60, Color = rgb(255, 79, 184),
		Odds = { Common = 40, Rare = 34, Epic = 18, Legendary = 7, Mythic = 1 },
	},
	Mythic = {
		Order = 3, Name = "MYTHIC CRATE", Gems = 180, Color = rgb(170, 80, 255),
		Odds = { Rare = 30, Epic = 40, Legendary = 24, Mythic = 6 },
	},
}
Config.CratePity = 35 -- guaranteed LEGENDARY+ if you haven't hit one in this many paid crates

-- Kind: Skin | Trail | Effect.  Colors: A = main, B = glow.  Special = client-side flair.
Config.Cosmetics = {
	-- weapon skins
	SkinBubblegum = { Kind = "Skin", Name = "Bubblegum", Rarity = "Common", A = rgb(255, 170, 220), B = rgb(130, 220, 255) },
	SkinMint = { Kind = "Skin", Name = "Mint Chip", Rarity = "Common", A = rgb(160, 255, 210), B = rgb(80, 60, 50) },
	SkinToxic = { Kind = "Skin", Name = "Toxic", Rarity = "Rare", A = rgb(40, 40, 45), B = rgb(140, 255, 60) },
	SkinIce = { Kind = "Skin", Name = "Frostbite", Rarity = "Rare", A = rgb(200, 240, 255), B = rgb(80, 200, 255), Material = "Ice" },
	SkinLava = { Kind = "Skin", Name = "Lava Lamp", Rarity = "Epic", A = rgb(60, 25, 20), B = rgb(255, 110, 30) },
	SkinGalaxy = { Kind = "Skin", Name = "Galaxy", Rarity = "Epic", A = rgb(40, 20, 90), B = rgb(200, 120, 255), Special = "Sparkle" },
	SkinGold = { Kind = "Skin", Name = "24K Gold", Rarity = "Legendary", A = rgb(255, 200, 60), B = rgb(255, 255, 255), Material = "Metal", Special = "Sparkle" },
	SkinDiamond = { Kind = "Skin", Name = "Diamond", Rarity = "Legendary", A = rgb(210, 245, 255), B = rgb(150, 230, 255), Material = "Glass", Special = "Sparkle" },
	SkinRainbow = { Kind = "Skin", Name = "Rainbow Drip", Rarity = "Mythic", A = rgb(255, 255, 255), B = rgb(255, 60, 170), Special = "Rainbow" },
	-- trails
	TrailSparkle = { Kind = "Trail", Name = "Sparkle Trail", Rarity = "Common", A = rgb(255, 255, 255), B = rgb(255, 230, 120) },
	TrailBubble = { Kind = "Trail", Name = "Bubble Trail", Rarity = "Common", A = rgb(180, 230, 255), B = rgb(255, 180, 230) },
	TrailHeart = { Kind = "Trail", Name = "Heart Trail", Rarity = "Rare", A = rgb(255, 79, 184), B = rgb(255, 160, 210), Special = "Hearts" },
	TrailNeon = { Kind = "Trail", Name = "Neon Streak", Rarity = "Rare", A = rgb(41, 224, 255), B = rgb(123, 44, 255) },
	TrailFire = { Kind = "Trail", Name = "Fire Walk", Rarity = "Epic", A = rgb(255, 200, 60), B = rgb(255, 60, 30), Special = "Fire" },
	TrailMoney = { Kind = "Trail", Name = "Money Trail", Rarity = "Epic", A = rgb(80, 220, 100), B = rgb(255, 210, 63), Special = "Coins" },
	TrailRainbow = { Kind = "Trail", Name = "Rainbow Road", Rarity = "Legendary", A = rgb(255, 60, 60), B = rgb(60, 120, 255), Special = "Rainbow" },
	TrailGalaxy = { Kind = "Trail", Name = "Galaxy Trail", Rarity = "Mythic", A = rgb(120, 60, 255), B = rgb(255, 120, 230), Special = "Stars" },
	-- kill effects
	EffectConfetti = { Kind = "Effect", Name = "Confetti Pop", Rarity = "Common", A = rgb(255, 79, 184), B = rgb(41, 224, 255) },
	EffectBubbles = { Kind = "Effect", Name = "Bubble Pop", Rarity = "Common", A = rgb(180, 230, 255), B = rgb(255, 255, 255) },
	EffectHearts = { Kind = "Effect", Name = "Heart Burst", Rarity = "Rare", A = rgb(255, 79, 184), B = rgb(255, 160, 210) },
	EffectCoins = { Kind = "Effect", Name = "Coin Shower", Rarity = "Epic", A = rgb(255, 210, 63), B = rgb(255, 255, 255) },
	EffectGhost = { Kind = "Effect", Name = "Spooky Ghost", Rarity = "Epic", A = rgb(230, 230, 255), B = rgb(160, 90, 255) },
	EffectLightning = { Kind = "Effect", Name = "Lightning Smite", Rarity = "Legendary", A = rgb(255, 240, 90), B = rgb(120, 230, 255) },
	EffectBlackHole = { Kind = "Effect", Name = "Black Hole", Rarity = "Mythic", A = rgb(20, 10, 40), B = rgb(170, 80, 255) },
}

----------------------------------------------------------------------
-- REBIRTH  (reset level, coins and permanent upgrades for forever-bonuses + perk tokens)
--   Weapons, weapon levels, evolutions, abilities, gems and cosmetics are KEPT.
----------------------------------------------------------------------
Config.Rebirth = {
	BaseLevel = 25, -- level needed for the first rebirth
	LevelPerRebirth = 5, -- +5 levels needed for every rebirth after that
	MaxLevelNeeded = 80,
	CoinBonus = 0.25, -- +25% coins per rebirth (adds up)
	DamageBonus = 0.1, -- +10% damage per rebirth
	XPBonus = 0.1,
	GemBonus = 0.05,
	Tokens = 1, -- perk tokens per rebirth (+1 extra every 5th)
	Gifts = { -- one-time gifts at certain rebirth counts
		[1] = { Outfit = "Phoenix", Gems = 50, Text = "Phoenix Queen outfit + 50 gems" },
		[2] = { Gems = 100, Text = "100 gems" },
		[3] = { Cosmetic = "TrailFire", Text = "Fire Walk trail" },
		[5] = { Cosmetic = "SkinGold", Gems = 200, Text = "24K Gold skin + 200 gems" },
		[10] = { Cosmetic = "TrailGalaxy", Title = "REBORN LEGEND", Text = "Galaxy Trail + REBORN LEGEND title" },
	},
}

-- bought with rebirth tokens, 1 token per level
Config.PerkMaxLevel = 5
Config.Perks = {
	CoinMagnet = { Order = 1, Name = "Coin Magnet", Icon = "coin", Per = 10, Desc = "+{v}% coins" },
	GemFinder = { Order = 2, Name = "Gem Finder", Icon = "gem", Per = 15, Desc = "+{v}% gem drop chance" },
	Powerhouse = { Order = 3, Name = "Powerhouse", Icon = "sword", Per = 6, Desc = "+{v}% damage" },
	QuickCharge = { Order = 4, Name = "Quick Charge", Icon = "bolt", Per = 5, Desc = "-{v}% ability cooldowns" },
	CritQueen = { Order = 5, Name = "Crit Queen", Icon = "star", Per = 2, Desc = "+{v}% crit chance" },
	ThickSkin = { Order = 6, Name = "Thick Skin", Icon = "shield", Per = 15, Desc = "+{v}% player HP" },
	GlowUpPlus = { Order = 7, Name = "Glow-Up+", Icon = "heart", Per = 5, Desc = "+{v}% Baddie HP" },
	Scholar = { Order = 8, Name = "Scholar", Icon = "scroll", Per = 10, Desc = "+{v}% XP" },
}

----------------------------------------------------------------------
-- ACHIEVEMENTS  (claim each tier for gems; some tiers give TITLES shown above your head)
--   Stat: a key in the player's data, "stats.x" for nested stats.
----------------------------------------------------------------------
Config.AchievementGems = { 5, 10, 20, 40, 80, 150 } -- by tier number
Config.Achievements = {
	{ Id = "Kills", Name = "Bodyguard Duty", Icon = "skull", Stat = "totalKills", Tiers = { 100, 500, 2500, 10000, 50000, 250000 }, Titles = { [4] = "Bodyguard", [6] = "Extinction Event" } },
	{ Id = "Zombies", Name = "Zombie Hunter", Icon = "skull", Stat = "stats.Zombie", Tiers = { 50, 500, 5000, 25000 }, Titles = { [3] = "Zombie Slayer" } },
	{ Id = "Dinos", Name = "Dino Wrangler", Icon = "skull", Stat = "stats.Dino", Tiers = { 50, 500, 5000, 25000 }, Titles = { [3] = "Dino Tamer" } },
	{ Id = "Brainrots", Name = "Brainrot Buster", Icon = "skull", Stat = "stats.Brainrot", Tiers = { 50, 500, 5000, 25000 }, Titles = { [3] = "Brain Cleanser" } },
	{ Id = "Bosses", Name = "Boss Breaker", Icon = "crown", Stat = "stats.bosses", Tiers = { 1, 10, 50, 200, 1000 }, Titles = { [5] = "Boss of Bosses" } },
	{ Id = "Elites", Name = "Elite Hunter", Icon = "star", Stat = "stats.elites", Tiers = { 5, 50, 250, 1000 }, Titles = { [4] = "Gold Digger" } },
	{ Id = "Waves", Name = "Wave Rider", Icon = "trophy", Stat = "stats.wavesCleared", Tiers = { 25, 250, 1000, 5000 } },
	{ Id = "BestWave", Name = "Survivor", Icon = "trophy", Stat = "bestWave", Tiers = { 10, 15, 20, 25, 40 }, Titles = { [5] = "Unkillable" } },
	{ Id = "Endless", Name = "Endless Energy", Icon = "ring", Stat = "bestEndless", Tiers = { 15, 25, 40, 60, 100 }, Titles = { [4] = "Endless Icon" } },
	{ Id = "Combo", Name = "Combo Queen", Icon = "bolt", Stat = "stats.bestCombo", Tiers = { 25, 75, 150, 300, 600 }, Titles = { [4] = "Combo Queen" } },
	{ Id = "Matches", Name = "Regular", Icon = "play", Stat = "gamesPlayed", Tiers = { 5, 25, 100, 500 } },
	{ Id = "Wins", Name = "Winner Winner", Icon = "trophy", Stat = "stats.wins", Tiers = { 1, 10, 50, 200 }, Titles = { [3] = "Champion" } },
	{ Id = "HardWins", Name = "Hard Carry", Icon = "trophy", Stat = "stats.hardWins", Tiers = { 1, 10, 50 }, Titles = { [2] = "Hard Carry" } },
	{ Id = "NightmareWins", Name = "Nightmare Fuel", Icon = "skull", Stat = "stats.nightmareWins", Tiers = { 1, 5, 25 }, Titles = { [1] = "Nightmare Survivor" } },
	{ Id = "Maps", Name = "World Tour", Icon = "map", Stat = "mapsWon", Tiers = { 1, 3, 5 }, Titles = { [3] = "Globetrotter" } },
	{ Id = "Coins", Name = "Bag Secured", Icon = "coin", Stat = "stats.coinsEarned", Tiers = { 10000, 100000, 1000000, 10000000 }, Titles = { [3] = "Millionaire" } },
	{ Id = "Crates", Name = "Unboxer", Icon = "crate", Stat = "stats.crates", Tiers = { 1, 10, 50, 250 } },
	{ Id = "Collection", Name = "Collector", Icon = "gift", Stat = "cosmeticsOwned", Tiers = { 3, 10, 18, 25 }, Titles = { [4] = "Fashion Icon" } },
	{ Id = "Evolutions", Name = "Evolutionist", Icon = "sparkle", Stat = "evolvedCount", Tiers = { 1, 3, 7, 14 }, Titles = { [4] = "Arms Dealer" } },
	{ Id = "Upgrades", Name = "Tinkerer", Icon = "hammer", Stat = "stats.weaponUpgrades", Tiers = { 5, 25, 75, 130 } },
	{ Id = "Rebirths", Name = "Reborn", Icon = "rebirth", Stat = "rebirths", Tiers = { 1, 3, 10, 25 }, Titles = { [2] = "Reborn" } },
	{ Id = "Abilities", Name = "Power Player", Icon = "nuke", Stat = "stats.abilitiesUsed", Tiers = { 50, 500, 2500, 10000 } },
	{ Id = "Heals", Name = "Nurse Mode", Icon = "heart", Stat = "stats.heals", Tiers = { 10, 100, 500 }, Titles = { [3] = "Healer" } },
	{ Id = "Level", Name = "Level Up", Icon = "star", Stat = "stats.highestLevel", Tiers = { 10, 25, 50, 100 } },
}

----------------------------------------------------------------------
-- SOUNDS + MUSIC  (Creator Store assets, all free to use)
----------------------------------------------------------------------
local function id(n)
	return "rbxassetid://" .. tostring(n)
end
Config.Sounds = {
	Shoot = id(134876319507428),
	ShootAlt = id(78552349550613),
	Railgun = id(127823870392881),
	Cannon = id(9116225257),
	Explosion = id(103880271001789),
	ExplosionAlt = id(70829859940190),
	Coin = id(93529351909119),
	CoinAlt = id(607665037),
	Cash = id(131886985),
	Pop = id(9117183939),
	Swing = id(104212131439216),
	Bonk = id(110871697172865),
	BonkAlt = id(9119603830),
	Whoosh = id(115571404569228),
	Click = id(96949444184991),
	Panel = id(17669543002),
	Toast = id(17669542615),
	Reward = id(17669541061),
	Achievement = id(103516326607012),
	LevelUp = id(116574637578954),
	LevelSting = id(1841215597),
	GameOver = id(88674181164917),
	WaveSting = id(9038578394),
	BossAlert = id(17669540630),
	Sparkle = id(17669542369),
	Applause = id(130792789346253),
	Sass = id(9042807094),
	Quirky = id(1841185411),
	Camera = id(120368356221552),
	Zombie1 = id(9114628818),
	Zombie2 = id(9114628620),
	Zombie3 = id(9114630281),
	DinoRoar = id(9120047949),
	BossRoar = id(9116296343),
	BossGrowl = id(9125470288),
	Bear = id(9117733732),
	Bite = id(9119056442),
	LipPop = id(9116312915),
	-- weapons
	Shotgun = id(132711300701696),
	Pump = id(113837896417526),
	Flame = id(139231214423971),
	Zap = id(9114277757),
	Slash = id(7118966167),
	MinigunShot = id(130050001949841),
	MinigunSpin = id(122927157026798),
	Slam = id(97522871949213),
	Equip = id(92338339688494),
	EquipHeavy = id(9116357621),
	Dash = id(119573908217733),
	-- cinematics
	Impact = id(119977062667102),
	BigImpact = id(1839696994),
	Charge = id(91185928326622),
	-- v4: abilities, crates, rebirth, forge
	Thunder = id(118195482769396),
	Freeze = id(9125611419),
	Shimmer = id(9116418035),
	MagicWhoosh = id(9125647212),
	Anvil = id(9125672731),
	Firework = id(89575627157358),
	FireworkLaunch = id(84790178390954),
	Gem = id(4612374036),
	PowerUp = id(3406813517),
	Victory = id(9045751375),
}

Config.Music = {
	Lobby = id(128586592071511),
	Battle = id(9043929099),
	Boss = id(9045953477),
	Volume = 0.32,
}

----------------------------------------------------------------------
-- UI THEME
----------------------------------------------------------------------
Config.Colors = {
	Pink = rgb(255, 79, 184),
	HotPink = rgb(255, 30, 140),
	Purple = rgb(123, 44, 255),
	Cyan = rgb(41, 224, 255),
	Yellow = rgb(255, 210, 63),
	Gold = rgb(255, 184, 28),
	Green = rgb(59, 227, 127),
	Red = rgb(255, 59, 92),
	Orange = rgb(255, 140, 40),
	Dark = rgb(27, 16, 48),
	Ink = rgb(14, 8, 28),
	Panel = rgb(42, 26, 74),
	PanelLight = rgb(62, 40, 104),
	White = rgb(255, 255, 255),
	Gray = rgb(120, 110, 140),
}

return Config
