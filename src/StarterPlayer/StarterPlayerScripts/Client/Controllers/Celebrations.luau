-- Celebrations: the dopamine layer. Full-screen LEVEL UP / EVOLVED / REBIRTH takeovers in the
-- lobby (in a match a level-up is a compact notice so it never blocks the fight), plus quest,
-- reward, unlock and server-wide milestone notices.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local Sound = require(Lib.Sound)
local Preview = require(Lib.Preview)
local FX = require(script.Parent.FXController)

local Celebrations = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme
local ui: { [string]: any } = {}
local queue = {}
local busy = false
local spinConn = nil

local function build()
	local _, root = UIKit.screen()
	local z = T.Layer.Takeover
	local overlay = create("Frame", {
		Name = "Celebration",
		BackgroundColor3 = T.Ink,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = z,
		Parent = root,
	})
	ui.overlay = overlay
	local rays = create("Frame", { Name = "Rays", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.42), Size = UDim2.fromOffset(900, 900), BackgroundTransparency = 1, ZIndex = z, Parent = overlay })
	for i = 0, 11 do
		local ray = create("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(0, 70, 1, 0),
			Rotation = i * 15,
			BackgroundColor3 = T.Accent.Yellow,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			ZIndex = z,
			Parent = rays,
		})
		create("UIGradient", {
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0), NumberSequenceKeypoint.new(1, 1) }),
			Rotation = 90,
			Parent = ray,
		})
	end
	ui.rays = rays
	ui.title = UIKit.label(overlay, "LEVEL UP!", { name = "Title", style = "display", size = UDim2.fromOffset(760, 100), pos = UDim2.fromScale(0.5, 0.28), anchor = Vector2.new(0.5, 0.5), max = 96, stroke = 5, z = z + 2, rotation = -4, color = T.Accent.Yellow })
	ui.big = UIKit.label(overlay, "", { name = "Big", style = "display", size = UDim2.fromOffset(320, 150), pos = UDim2.fromScale(0.5, 0.44), anchor = Vector2.new(0.5, 0.5), max = 150, stroke = 6, z = z + 2 })
	ui.line1 = UIKit.label(overlay, "", { name = "Line1", style = "display", size = UDim2.fromOffset(620, 42), pos = UDim2.fromScale(0.5, 0.58), anchor = Vector2.new(0.5, 0.5), max = 36, stroke = 3, z = z + 2, color = T.Accent.Yellow })
	ui.line2 = UIKit.label(overlay, "", { name = "Line2", style = "display", size = UDim2.fromOffset(720, 54), pos = UDim2.fromScale(0.5, 0.67), anchor = Vector2.new(0.5, 0.5), max = 48, stroke = 4, z = z + 2, rotation = 3 })
	ui.viewport = create("ViewportFrame", {
		Name = "Weapon",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(380, 220),
		BackgroundTransparency = 1,
		Ambient = Color3.fromRGB(200, 190, 220),
		LightColor = Color3.new(1, 1, 1),
		LightDirection = Vector3.new(-0.6, -1, -0.4),
		Visible = false,
		ZIndex = z + 1,
		Parent = overlay,
	})
	ui.texts = { ui.title, ui.big, ui.line1, ui.line2 }
end

local function setRays(a, b)
	for i, r in ui.rays:GetChildren() do
		if r:IsA("Frame") then
			r.BackgroundColor3 = if i % 2 == 0 then a else b
		end
	end
end

local function startSpin()
	if spinConn then
		return
	end
	spinConn = RunService.RenderStepped:Connect(function(dt)
		ui.rays.Rotation += dt * 25
	end)
end

local function stopSpin()
	if spinConn then
		spinConn:Disconnect()
		spinConn = nil
	end
	Preview.stop(ui.viewport)
end

local finish

-- show the takeover with fresh (opaque) text and rays, growing out from the middle
local function reveal()
	busy = true
	ui.overlay.Visible = true
	ui.overlay.BackgroundTransparency = 1
	UIKit.tween(ui.overlay, 0.25, { BackgroundTransparency = 0.55 })
	for _, l in ui.texts do
		UIKit.showText(l)
	end
	for _, r in ui.rays:GetChildren() do
		if r:IsA("Frame") then
			r.BackgroundTransparency = 0.55
		end
	end
	ui.rays.Size = UDim2.fromOffset(100, 100)
	UIKit.tween(ui.rays, 0.5, { Size = UDim2.fromOffset(900, 900) }, Enum.EasingStyle.Back)
	startSpin()
end

-- EVOLVED! and REBIRTH!
local function playSpecial(item)
	ui.line2.Visible = true
	if item.kind == "Evolve" then
		local evo = Config.WeaponEvo[item.weaponId]
		setRays(T.Accent.Pink, T.Accent.Cyan)
		ui.title.Text = "EVOLVED!"
		ui.title.TextColor3 = T.Accent.Pink
		ui.big.Text = ""
		local model = Preview.weapon(ui.viewport, item.weaponId, { evolved = true, angle = "side", padding = 1.05 })
		ui.viewport.Visible = model ~= nil
		if model then
			Preview.spin(ui.viewport, 1.8)
		end
		ui.line1.Text = if evo then evo.Name else ""
		ui.line1.TextColor3 = if evo then evo.Color else T.Accent.Pink
		ui.line2.Text = if evo then evo.Desc else ""
		ui.line2.TextColor3 = T.Accent.Yellow
		reveal()
		Sound.play("Shimmer", 0.7)
		Sound.play("PowerUp", 0.6)
		FX.flash(T.Accent.Pink, 0.5, 0.6)
	else
		setRays(T.Accent.Orange, T.Accent.Yellow)
		ui.viewport.Visible = false
		ui.title.Text = "REBIRTH!"
		ui.title.TextColor3 = T.Accent.Orange
		ui.big.Text = tostring(item.n)
		ui.big.TextColor3 = T.Text
		ui.line1.Text = `+{item.tokens} perk token{if item.tokens == 1 then "" else "s"}  •  bonuses up!`
		ui.line1.TextColor3 = T.Accent.Yellow
		ui.line2.Text = if item.gift then "GIFT: " .. item.gift else "Spend your token at the Rebirth Altar"
		ui.line2.TextColor3 = T.Accent.Pink
		reveal()
		Sound.play("PowerUp", 0.7)
		Sound.play("Applause", 0.4)
		FX.flash(T.Accent.Orange, 0.4, 0.8)
	end
	UIKit.punch(ui.title, 2.6, 0.5)
	UIKit.punch(ui.big, 3, 0.55)
	Sound.duck(0.6, 2.5)
	FX.confetti()
	task.delay(0.5, FX.confetti)
	task.delay(3.2, finish)
end

local function rankByName(name)
	for _, r in Config.Ranks do
		if r.Name == name then
			return r
		end
	end
	return nil
end

local function play(item)
	if item.kind then
		playSpecial(item)
		return
	end
	local level, rankName, reward, rankUp = item[1], item[2], item[3], item[4]
	local rank = rankByName(rankName)
	ui.viewport.Visible = false
	setRays(T.Accent.Yellow, T.Accent.Pink)
	ui.title.Text = "LEVEL UP!"
	ui.title.TextColor3 = T.Accent.Yellow
	ui.big.Text = tostring(level)
	ui.big.TextColor3 = T.Text
	ui.line1.Text = `+{Util.formatNumber(reward or 0)} coins`
	ui.line1.TextColor3 = T.Coin
	ui.line2.Visible = rankUp == true
	if rankUp and rank then
		ui.line2.Text = "NEW RANK: " .. rankName
		ui.line2.TextColor3 = rank.Color
	end
	reveal()
	UIKit.punch(ui.title, 2.4, 0.45)
	UIKit.punch(ui.big, 3, 0.55)
	Sound.play("LevelUp", 0.7)
	Sound.duck(0.6, 2)
	FX.confetti()
	if rankUp then
		task.delay(0.6, function()
			UIKit.punch(ui.line2, 2.5, 0.4)
			UIKit.shake(ui.line2, 8, 0.35)
			Sound.play("LevelSting", 0.6)
			FX.flash(if rank then rank.Color else T.Accent.Yellow, 0.7, 0.4)
		end)
	end
	task.delay(if rankUp then 3 else 2.3, finish)
end

finish = function()
	for _, l in ui.texts do
		UIKit.fadeText(l, 0.35)
	end
	for _, r in ui.rays:GetChildren() do
		if r:IsA("Frame") then
			UIKit.tween(r, 0.35, { BackgroundTransparency = 1 })
		end
	end
	UIKit.tween(ui.overlay, 0.35, { BackgroundTransparency = 1 })
	task.wait(0.4)
	ui.overlay.Visible = false
	ui.viewport.Visible = false
	stopSpin()
	busy = false
	if #queue > 0 then
		play(table.remove(queue, 1))
	end
end

-- in a match a level-up must not cover the fight: a notice instead of the takeover
local function levelUpInMatch(level, rankName, reward, rankUp)
	UIKit.toast(`LEVEL {level}!  +{Util.formatNumber(reward or 0)} coins`, "Yellow", "star")
	Sound.play("LevelUp", 0.45)
	if rankUp then
		UIKit.toast(`NEW RANK: {rankName}`, "Purple", "crown")
		Sound.play("LevelSting", 0.4)
	end
end

local function enqueue(item)
	if busy then
		-- collapse multi-level jumps into the latest one (keep EVOLVED / REBIRTH moments)
		if not item.kind then
			for i = #queue, 1, -1 do
				if not queue[i].kind then
					table.remove(queue, i)
				end
			end
		end
		table.insert(queue, item)
	else
		play(item)
	end
end

function Celebrations.init()
	build()
	Net.get("FX").OnClientEvent:Connect(function(kind, a, b, c, d)
		if kind == "LevelUp" then
			if player:GetAttribute("InMatch") == true then
				levelUpInMatch(a, b, c, d)
			else
				enqueue({ a, b, c, d })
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
			enqueue({ kind = "Evolve", weaponId = a })
		elseif kind == "Reborn" then
			enqueue({ kind = "Rebirth", n = a, tokens = b or 1, gift = c })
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
