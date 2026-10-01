-- Sound: 2D UI/feedback sounds, positional 3D sounds and a crossfading music player.
-- Everything is throttled so 20 hits in one frame don't turn into noise.
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local Sound = {}

local function group(name, volume)
	local g = SoundService:FindFirstChild(name)
	if not g then
		g = Instance.new("SoundGroup")
		g.Name = name
		g.Volume = volume
		g.Parent = SoundService
	end
	return g
end

local sfxGroup = group("PTB_SFX", 1)
local uiGroup = group("PTB_UI", 1)
local musicGroup = group("PTB_Music", 1)

-- default volumes (tuned by ear)
local VOLUME = {
	Shoot = 0.32,
	ShootAlt = 0.28,
	Railgun = 0.5,
	Cannon = 0.55,
	Explosion = 0.6,
	ExplosionAlt = 0.55,
	Coin = 0.3,
	CoinAlt = 0.3,
	Cash = 0.5,
	Pop = 0.35,
	Swing = 0.45,
	Bonk = 0.5,
	BonkAlt = 0.45,
	Whoosh = 0.4,
	Click = 0.4,
	Panel = 0.4,
	Toast = 0.35,
	Reward = 0.55,
	Achievement = 0.55,
	LevelUp = 0.6,
	LevelSting = 0.45,
	GameOver = 0.5,
	WaveSting = 0.45,
	BossAlert = 0.6,
	Sparkle = 0.4,
	Applause = 0.4,
	Sass = 0.45,
	Quirky = 0.45,
	Camera = 0.45,
	Zombie1 = 0.45,
	Zombie2 = 0.45,
	Zombie3 = 0.45,
	DinoRoar = 0.5,
	BossRoar = 0.8,
	BossGrowl = 0.7,
	Bear = 0.5,
	Bite = 0.45,
	LipPop = 0.45,
	Shotgun = 0.5,
	Pump = 0.45,
	Flame = 0.4,
	Zap = 0.45,
	Slash = 0.5,
	MinigunShot = 0.26,
	MinigunSpin = 0.45,
	Slam = 0.6,
	Equip = 0.45,
	EquipHeavy = 0.4,
	Dash = 0.4,
	Impact = 0.6,
	BigImpact = 0.7,
	Charge = 0.5,
}

local MIN_GAP = 0.035
local lastPlayed = {}

local function throttled(key, gap)
	local t = os.clock()
	if lastPlayed[key] and t - lastPlayed[key] < (gap or MIN_GAP) then
		return true
	end
	lastPlayed[key] = t
	return false
end

function Sound.vary(pitch, amount)
	return (pitch or 1) * (1 + (math.random() - 0.5) * 2 * (amount or 0.06))
end

-- 2D sound (UI, feedback)
function Sound.play(name, volume, pitch, gap)
	local id = Config.Sounds[name]
	if not id or throttled(name, gap) then
		return nil
	end
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume or VOLUME[name] or 0.5
	s.PlaybackSpeed = pitch or 1
	s.SoundGroup = uiGroup
	s.Parent = SoundService
	s:Play()
	s.Ended:Once(function()
		s:Destroy()
	end)
	Debris:AddItem(s, 10)
	return s
end

-- 3D sound at a world position
function Sound.at(name, pos, volume, pitch, maxDistance, gap)
	local id = Config.Sounds[name]
	if not id or typeof(pos) ~= "Vector3" or throttled(name .. "@3d", gap) then
		return nil
	end
	local att = Instance.new("Attachment")
	att.WorldPosition = pos
	att.Parent = workspace.Terrain
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Volume = volume or VOLUME[name] or 0.5
	s.PlaybackSpeed = pitch or 1
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance = 14
	s.RollOffMaxDistance = maxDistance or 240
	s.SoundGroup = sfxGroup
	s.Parent = att
	s:Play()
	Debris:AddItem(att, 8)
	return s
end

----------------------------------------------------------------------
-- music
----------------------------------------------------------------------
local current, currentName = nil, nil

function Sound.music(name)
	if currentName == name then
		return
	end
	currentName = name
	local old = current
	current = nil
	if old then
		local t = TweenService:Create(old, TweenInfo.new(1.2), { Volume = 0 })
		t:Play()
		t.Completed:Once(function()
			old:Destroy()
		end)
	end
	local id = name and Config.Music[name]
	if not id then
		return
	end
	local s = Instance.new("Sound")
	s.Name = "Music_" .. name
	s.SoundId = id
	s.Looped = true
	s.Volume = 0
	s.SoundGroup = musicGroup
	s.Parent = SoundService
	s:Play()
	TweenService:Create(s, TweenInfo.new(1.6), { Volume = Config.Music.Volume }):Play()
	current = s
end

function Sound.musicName()
	return currentName
end

-- music volume = user volume (settings) x on/off x temporary duck (big stings, game over)
local musicOn = true
local userMusic = 1
local duckLevel = 1
local duckToken = 0
local duckValue = Instance.new("NumberValue")
duckValue.Value = 1

local function applyMusic()
	musicGroup.Volume = (if musicOn then userMusic else 0) * duckLevel
end

duckValue:GetPropertyChangedSignal("Value"):Connect(function()
	duckLevel = duckValue.Value
	applyMusic()
end)

function Sound.setMusicOn(on)
	musicOn = on
	applyMusic()
end

function Sound.isMusicOn()
	return musicOn and userMusic > 0.001
end

-- 0..1 (Settings)
function Sound.setMusicVolume(v)
	userMusic = math.clamp(v, 0, 1)
	applyMusic()
end

-- 0..1 (Settings): sound effects + UI sounds
function Sound.setSfxVolume(v)
	v = math.clamp(v, 0, 1)
	sfxGroup.Volume = v
	uiGroup.Volume = v
end

-- duck the music briefly (big stings, game over)
function Sound.duck(amount, duration)
	duckToken += 1
	local token = duckToken
	duckValue.Value = math.min(duckValue.Value, 1 - (amount or 0.6))
	task.delay(duration or 1.5, function()
		if token == duckToken then
			TweenService:Create(duckValue, TweenInfo.new(0.8), { Value = 1 }):Play()
		end
	end)
end

return Sound
