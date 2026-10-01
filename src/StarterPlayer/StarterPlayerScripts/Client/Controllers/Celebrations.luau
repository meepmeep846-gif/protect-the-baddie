-- Celebrations: the dopamine layer. Full-screen LEVEL UP takeover with spinning rays,
-- rank-up stamps, quest-complete / reward / outfit toasts and server-wide milestone shout-outs.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local WeaponModels = require(Shared.WeaponModels)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Sound = require(Lib.Sound)
local FX = require(script.Parent.FXController)

local Celebrations = {}

local C = UIKit.C
local create = UIKit.create
local overlay, rays, title, levelText, rewardText, rankText, viewport
local spinModel, spinCenter
local queue = {}
local busy = false

local function build()
	local _, root = UIKit.screen()
	overlay = create("Frame", {
		Name = "LevelUp",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 80,
		Parent = root,
	})
	rays = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(900, 900),
		BackgroundTransparency = 1,
		ZIndex = 80,
		Parent = overlay,
	})
	for i = 0, 11 do
		local ray = create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(0, 70, 1, 0),
			Rotation = i * 15,
			BackgroundColor3 = if i % 2 == 0 then C.Yellow else C.Pink,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			ZIndex = 80,
			Parent = rays,
		})
		create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Rotation = 90,
			Parent = ray,
		})
	end
	title = UIKit.title(overlay, "LEVEL UP!", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.fromScale(0.5, 0.3),
		size = UDim2.fromOffset(700, 100),
		color = C.Yellow,
		strokeSize = 5,
		maxSize = 96,
		z = 82,
		rotation = -4,
	})
	levelText = UIKit.title(overlay, "12", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.fromScale(0.5, 0.45),
		size = UDim2.fromOffset(300, 150),
		color = C.White,
		strokeSize = 6,
		maxSize = 150,
		z = 82,
	})
	rewardText = UIKit.title(overlay, "", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.fromScale(0.5, 0.58),
		size = UDim2.fromOffset(500, 40),
		color = C.Yellow,
		strokeSize = 3,
		maxSize = 36,
		z = 82,
	})
	viewport = create("ViewportFrame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.46),
		Size = UDim2.fromOffset(360, 220),
		BackgroundTransparency = 1,
		Ambient = Color3.fromRGB(200, 190, 220),
		LightColor = Color3.new(1, 1, 1),
		LightDirection = Vector3.new(-0.6, -1, -0.4),
		Visible = false,
		ZIndex = 81,
		Parent = overlay,
	})
	rankText = UIKit.title(overlay, "", {
		anchor = Vector2.new(0.5, 0.5),
		pos = UDim2.fromScale(0.5, 0.67),
		size = UDim2.fromOffset(640, 56),
		strokeSize = 4,
		maxSize = 52,
		z = 82,
		rotation = 3,
	})
end

local function setRays(colorA, colorB)
	for i, r in rays:GetChildren() do
		if r:IsA("Frame") then
			r.BackgroundColor3 = if i % 2 == 0 then colorA else colorB
		end
	end
end

local function showWeapon(weaponId)
	for _, c in viewport:GetChildren() do
		c:Destroy()
	end
	spinModel = nil
	local ok, model = pcall(WeaponModels.preview, weaponId, { evolved = true })
	if not ok then
		viewport.Visible = false
		return
	end
	local cf, size = model:GetBoundingBox()
	spinCenter = cf.Position
	model.PrimaryPart = nil
	model.WorldPivot = CFrame.new(spinCenter)
	model.Parent = viewport
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	local dist = math.max(size.X, size.Y, size.Z) / (2 * math.tan(math.rad(15))) * 1.05
	cam.CFrame = CFrame.lookAt(spinCenter + Vector3.new(dist, dist * 0.15, 0), spinCenter)
	cam.Parent = viewport
	viewport.CurrentCamera = cam
	viewport.Visible = true
	spinModel = model
end

local finish

-- big full-screen moments other than level-ups: EVOLVED! and REBIRTH!
local function playSpecial(item)
	busy = true
	overlay.Visible = true
	for _, l in { title, levelText, rewardText, rankText } do
		l.TextTransparency = 0
		local st = l:FindFirstChildOfClass("UIStroke")
		if st then
			st.Transparency = 0
		end
	end
	for _, r in rays:GetChildren() do
		if r:IsA("Frame") then
			r.BackgroundTransparency = 0.55
		end
	end
	rankText.Visible = true
	if item.kind == "Evolve" then
		local evo = Config.WeaponEvo[item.weaponId]
		setRays(C.Pink, C.Cyan)
		title.Text = "EVOLVED!"
		title.TextColor3 = C.Pink
		levelText.Text = ""
		showWeapon(item.weaponId)
		rewardText.Text = if evo then evo.Name else ""
		rewardText.TextColor3 = if evo then evo.Color else C.Pink
		rankText.Text = if evo then evo.Desc else ""
		rankText.TextColor3 = C.Yellow
		Sound.play("Shimmer", 0.7)
		Sound.play("PowerUp", 0.6)
		FX.flash(C.Pink, 0.5, 0.6)
	else
		setRays(C.Orange, C.Yellow)
		viewport.Visible = false
		title.Text = "REBIRTH!"
		title.TextColor3 = C.Orange
		levelText.Text = tostring(item.n)
		rewardText.Text = `+{item.tokens} perk token{if item.tokens == 1 then "" else "s"}  •  bonuses up!`
		rewardText.TextColor3 = C.Yellow
		rankText.Text = if item.gift then "GIFT: " .. item.gift else "Spend your token at the Rebirth Altar"
		rankText.TextColor3 = C.Pink
		Sound.play("PowerUp", 0.7)
		Sound.play("Applause", 0.4)
		FX.flash(C.Orange, 0.4, 0.8)
	end
	rays.Size = UDim2.fromOffset(100, 100)
	UIKit.tween(rays, 0.5, { Size = UDim2.fromOffset(900, 900) }, Enum.EasingStyle.Back)
	UIKit.punch(title, 2.6, 0.5)
	UIKit.punch(levelText, 3, 0.55)
	Sound.duck(0.6, 2.5)
	FX.confetti()
	task.delay(0.5, FX.confetti)
	task.delay(3.2, function()
		finish()
	end)
end

local function play(item)
	if item.kind then
		playSpecial(item)
		return
	end
	busy = true
	viewport.Visible = false
	setRays(C.Yellow, C.Pink)
	title.Text = "LEVEL UP!"
	title.TextColor3 = C.Yellow
	rewardText.TextColor3 = C.Yellow
	local level, rankName, reward, rankUp = item[1], item[2], item[3], item[4]
	overlay.Visible = true
	for _, l in { title, levelText, rewardText, rankText } do
		l.TextTransparency = 0
		local s = l:FindFirstChildOfClass("UIStroke")
		if s then
			s.Transparency = 0
		end
	end
	for _, r in rays:GetChildren() do
		if r:IsA("Frame") then
			r.BackgroundTransparency = 0.55
		end
	end
	levelText.Text = tostring(level)
	rewardText.Text = `+{Util.formatNumber(reward)} coins`
	local rank = nil
	for _, r in Config.Ranks do
		if r.Name == rankName then
			rank = r
		end
	end
	rankText.Visible = rankUp == true
	if rankUp and rank then
		rankText.Text = "NEW RANK: " .. rankName
		rankText.TextColor3 = rank.Color
	end
	rays.Size = UDim2.fromOffset(100, 100)
	UIKit.tween(rays, 0.5, { Size = UDim2.fromOffset(900, 900) }, Enum.EasingStyle.Back)
	UIKit.punch(title, 2.4, 0.45)
	UIKit.punch(levelText, 3, 0.55)
	Sound.play("LevelUp", 0.7)
	Sound.duck(0.6, 2)
	FX.confetti()
	if rankUp then
		task.delay(0.6, function()
			UIKit.punch(rankText, 2.5, 0.4)
			UIKit.shake(rankText, 8, 0.35)
			Sound.play("LevelSting", 0.6)
			FX.flash(if rank then rank.Color else C.Yellow, 0.7, 0.4)
		end)
	end
	task.delay(if rankUp then 3 else 2.3, function()
		finish()
	end)
end

finish = function()
	do
		for _, l in { title, levelText, rewardText, rankText } do
			UIKit.tween(l, 0.35, { TextTransparency = 1 })
			local s = l:FindFirstChildOfClass("UIStroke")
			if s then
				UIKit.tween(s, 0.35, { Transparency = 1 })
			end
		end
		for _, r in rays:GetChildren() do
			if r:IsA("Frame") then
				UIKit.tween(r, 0.35, { BackgroundTransparency = 1 })
			end
		end
		task.wait(0.4)
		overlay.Visible = false
		viewport.Visible = false
		busy = false
		if #queue > 0 then
			play(table.remove(queue, 1))
		end
	end
end

function Celebrations.init()
	build()
	RunService.RenderStepped:Connect(function(dt)
		if overlay.Visible then
			rays.Rotation += dt * 25
			if spinModel and viewport.Visible then
				spinModel:PivotTo(CFrame.new(spinCenter) * CFrame.Angles(0, os.clock() * 1.8, 0) * CFrame.Angles(0, 0, math.sin(os.clock() * 2) * 0.1))
			end
		end
	end)
	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c, d)
		if kind == "LevelUp" then
			local item = { a, b, c, d }
			if busy then
				-- collapse multi-level jumps into the latest one (keep EVOLVED / REBIRTH moments)
				for i = #queue, 1, -1 do
					if not queue[i].kind then
						table.remove(queue, i)
					end
				end
				table.insert(queue, item)
			else
				play(item)
			end
		elseif kind == "QuestDone" then
			UIKit.toast(`{b or "Daily"} quest complete: {a}`, "Green", "check")
			Sound.play("Achievement", 0.5)
		elseif kind == "Reward" then
			local parts = { `+{Util.formatNumber(a or 0)} coins` }
			if (b or 0) > 0 then
				table.insert(parts, `+{b} XP`)
			end
			if (c or 0) > 0 then
				table.insert(parts, `+{c} gems`)
			end
			UIKit.toast(table.concat(parts, "   "), "Yellow", "coin")
			Sound.play("Cash", 0.5)
			FX.confetti()
		elseif kind == "WeaponBought" then
			local def = Config.Weapons[a]
			UIKit.toast(`Unlocked {if def then def.Name else "a weapon"}! Upgrade it at the Forge.`, "Green", "sword")
			Sound.play("EquipHeavy", 0.5)
			FX.confetti()
		elseif kind == "WeaponUpgraded" then
			local def = Config.Weapons[a]
			local name = if def then def.Name else "Weapon"
			Sound.play("Anvil", 0.55, Sound.vary(1.1, 0.05))
			Sound.play("Sparkle", 0.4, 1.2)
			if b >= Config.WeaponLevels.MaxLevel then
				UIKit.toast(`{name} is MAX LEVEL! Time to EVOLVE it!`, "Pink", "star")
				FX.confetti()
			else
				UIKit.toast(`{name} upgraded to Lv {b}!`, "Green", "hammer")
			end
		elseif kind == "WeaponEvolved" then
			local item = { kind = "Evolve", weaponId = a }
			if busy then
				table.insert(queue, item)
			else
				play(item)
			end
		elseif kind == "Reborn" then
			local item = { kind = "Rebirth", n = a, tokens = b or 1, gift = c }
			if busy then
				table.insert(queue, item)
			else
				play(item)
			end
		elseif kind == "AbilityUnlocked" then
			local def = Config.Abilities[a]
			UIKit.toast(`New power: {if def then def.Name else a}!` .. (if b then " Added to your loadout." else " Equip it in the Power Studio."), "Cyan", "bolt")
			Sound.play("Shimmer", 0.5)
			FX.confetti()
		elseif kind == "AbilityUpgraded" then
			local def = Config.Abilities[a]
			UIKit.toast(`{if def then def.Name else a} is now Lv {b}!`, "Cyan", "bolt")
			Sound.play("Anvil", 0.45, 1.3)
		elseif kind == "PerkBought" then
			local def = Config.Perks[a]
			UIKit.toast(`{if def then def.Name else a} Lv {b}!`, "Orange", "rebirth")
			Sound.play("Shimmer", 0.45, 1.2)
		elseif kind == "AchievementClaimed" then
			UIKit.toast(`Achievement reward: +{c} gems`, "Cyan", "gem")
			Sound.play("Gem", 0.5)
			if d then
				task.delay(0.4, function()
					UIKit.toast(`New title unlocked: "{d}"! Wear it in AWARDS > TITLES.`, "Yellow", "crown")
				end)
			end
			FX.confetti()
		elseif kind == "ServerShout" then
			UIKit.toast(tostring(a), b or "Yellow", "sparkle")
		elseif kind == "ObbyReward" then
			UIKit.toast(`SKY CHEST: +{Util.formatNumber(a or 0)} coins  +{b or 0} gems!`, "Cyan", "gem")
			Sound.play("Victory", 0.5)
			Sound.play("Gem", 0.6)
			FX.confetti()
			task.delay(0.4, FX.confetti)
		elseif kind == "PlayerLevel" then
			UIKit.toast(`{a} reached Level {b} ({c})`, "Cyan", "sparkle")
		elseif kind == "OutfitBought" then
			UIKit.toast(`New outfit unlocked: {a}! Equipped.`, "Pink", "shirt")
			Sound.play("Achievement", 0.5)
			FX.confetti()
		end
	end)
end

return Celebrations
