-- REBIRTH ALTAR: what you keep / lose / get, the big (double-tap) REBIRTH button, and the
-- perk shop where rebirth tokens buy permanent upgrades.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local RebirthUI = {}

local C = UIKit.C
local create = UIKit.create

local panel, left, right
local armedUntil = 0

local function clear(f)
	for _, c in f:GetChildren() do
		c:Destroy()
	end
end

local function line(parent, y, icon, text, color)
	UIKit.icon(parent, icon, 24, UDim2.fromOffset(4, y + 2), { z = 22 })
	UIKit.text(parent, text, { size = UDim2.new(1, -40, 0, 26), pos = UDim2.fromOffset(34, y), alignX = Enum.TextXAlignment.Left, color = color or C.White, maxSize = 19, z = 22 })
end

local function renderLeft(data)
	clear(left)
	local n = (data.rebirths or 0)
	local need = data.rebirthNeed or Util.rebirthLevelNeeded(n)
	local ready = data.level >= need
	UIKit.title(left, `REBIRTH {n + 1}`, { size = UDim2.new(1, 0, 0, 52), color = C.Orange, strokeSize = 4, maxSize = 50 })
	local bar = UIKit.bar(left, { pos = UDim2.fromOffset(0, 58), size = UDim2.new(1, 0, 0, 30), color = if ready then C.Green else C.Orange, radius = 12 })
	bar.set(math.clamp(data.level / need, 0, 1), true)
	bar.label.Text = if ready then "READY TO REBIRTH!" else `Level {data.level} / {need}`
	local y = 100
	UIKit.title(left, "YOU GET (FOREVER)", { size = UDim2.new(1, 0, 0, 24), pos = UDim2.fromOffset(0, y), alignX = Enum.TextXAlignment.Left, color = C.Green, maxSize = 22 })
	y += 28
	local R = Config.Rebirth
	line(left, y, "coin", `+{math.floor(R.CoinBonus * 100)}% coins  •  +{math.floor(R.DamageBonus * 100)}% damage`, C.Yellow)
	y += 26
	line(left, y, "star", `+{math.floor(R.XPBonus * 100)}% XP  •  +{math.floor(R.GemBonus * 100)}% gems`, C.Yellow)
	y += 26
	line(left, y, "rebirth", `+{Util.rebirthTokensFor(n + 1)} perk token{if Util.rebirthTokensFor(n + 1) > 1 then "s" else ""}  •  map + mode unlocks stay`, C.Orange)
	y += 26
	local gift = R.Gifts[n + 1]
	if gift then
		line(left, y, "gift", "GIFT: " .. gift.Text, C.Pink)
		y += 26
	end
	y += 8
	UIKit.title(left, "YOU KEEP", { size = UDim2.new(0.5, -6, 0, 24), pos = UDim2.fromOffset(0, y), alignX = Enum.TextXAlignment.Left, color = C.Cyan, maxSize = 22 })
	UIKit.title(left, "YOU RESET", { size = UDim2.new(0.5, -6, 0, 24), pos = UDim2.new(0.5, 6, 0, y), alignX = Enum.TextXAlignment.Left, color = C.Red, maxSize = 22 })
	y += 28
	UIKit.text(left, "Weapons + levels\nEvolutions\nAbilities\nGems + cosmetics\nOutfits + perks", { size = UDim2.new(0.5, -6, 0, 110), pos = UDim2.fromOffset(0, y), alignX = Enum.TextXAlignment.Left, alignY = Enum.TextYAlignment.Top, maxSize = 18 })
	UIKit.text(left, "Level -> 1\nCoins\nPower / Zoomies /\nGlow-Up upgrades", { size = UDim2.new(0.5, -6, 0, 110), pos = UDim2.new(0.5, 6, 0, y), alignX = Enum.TextXAlignment.Left, alignY = Enum.TextYAlignment.Top, color = C.Gray, maxSize = 18 })
	UIKit.text(left, `Now: +{math.floor(n * R.CoinBonus * 100)}% coins, +{math.floor(n * R.DamageBonus * 100)}% damage`, { size = UDim2.new(1, 0, 0, 22), pos = UDim2.new(0, 0, 1, -100), color = C.Yellow, maxSize = 18 })
	local armed = os.clock() < armedUntil
	local btn = UIKit.button(left, if not ready then `LEVEL {need} NEEDED` elseif armed then "TAP AGAIN TO CONFIRM" else "REBIRTH!", if not ready then "Gray" elseif armed then "Red" else "Orange", UDim2.new(1, 0, 0, 70), UDim2.new(0, 0, 1, -72), function()
		if not ready then
			return
		end
		if os.clock() < armedUntil then
			armedUntil = 0
			Net.get("Rebirth"):FireServer()
			Sound.play("PowerUp", 0.6)
		else
			armedUntil = os.clock() + 3
			Sound.play("Charge", 0.5, 1.2)
			RebirthUI.render()
			task.delay(3.05, function()
				if panel.Visible then
					RebirthUI.render()
				end
			end)
		end
	end, { icon = "rebirth", shine = ready, maxText = 30 })
	btn:SetAttribute("Disabled", not ready)
end

local function renderRight(data)
	clear(right)
	local tokens = data.tokens or 0
	UIKit.title(right, "PERKS", { size = UDim2.new(0.5, 0, 0, 34), alignX = Enum.TextXAlignment.Left, color = C.Yellow, maxSize = 32 })
	local chip = create("Frame", { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 0), Size = UDim2.fromOffset(170, 36), BackgroundColor3 = C.Ink, Parent = right })
	UIKit.corner(chip, 18)
	UIKit.stroke(chip, 2.5, C.Orange, true)
	UIKit.icon(chip, "rebirth", 26, UDim2.new(0, 6, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
	UIKit.title(chip, `{tokens} TOKEN{if tokens == 1 then "" else "S"}`, { size = UDim2.new(1, -40, 0.8, 0), pos = UDim2.new(0, 36, 0.1, 0), color = C.Orange, maxSize = 20, z = 3 })
	local listF = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 44), Size = UDim2.new(1, 0, 1, -44), Parent = right })
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = listF })
	for i, id in Util.sortedKeys(Config.Perks) do
		local def = Config.Perks[id]
		local level = data.perks and data.perks[id] or 0
		local row = create("Frame", { Size = UDim2.new(1, 0, 0, 50), BackgroundColor3 = C.PanelLight, LayoutOrder = i, Parent = listF })
		UIKit.corner(row, 12)
		UIKit.stroke(row, 2, C.Ink, true)
		UIKit.icon(row, def.Icon, 32, UDim2.new(0, 8, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3 })
		UIKit.title(row, def.Name, { size = UDim2.new(0.42, -50, 0, 22), pos = UDim2.fromOffset(48, 4), alignX = Enum.TextXAlignment.Left, maxSize = 18, z = 3 })
		local shown = (string.gsub(def.Desc, "{v}", tostring(def.Per * math.max(level, 1))))
		UIKit.text(row, if level == 0 then shown .. " (Lv 1)" else shown, { size = UDim2.new(0.42, -50, 0, 20), pos = UDim2.fromOffset(48, 26), alignX = Enum.TextXAlignment.Left, color = C.Cyan, maxSize = 15, z = 3 })
		local pips = create("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.42, 0, 0.5, -6), Size = UDim2.fromOffset(110, 12), Parent = row })
		create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 3), Parent = pips })
		for k = 1, Config.PerkMaxLevel do
			local pip = create("Frame", { Size = UDim2.fromOffset(18, 12), BackgroundColor3 = if k <= level then C.Orange else C.Ink, Parent = pips })
			UIKit.corner(pip, 4)
		end
		local maxed = level >= Config.PerkMaxLevel
		local b = UIKit.button(row, if maxed then "MAX" else "+1", if maxed then "Gray" elseif tokens > 0 then "Green" else "Gray", UDim2.fromOffset(84, 40), UDim2.new(1, -90, 0.5, -20), function()
			Net.get("BuyPerk"):FireServer(id)
		end, { maxText = 22 })
		b:SetAttribute("Disabled", maxed or tokens <= 0)
	end
end

function RebirthUI.render()
	local data = State.data
	if not panel or not data then
		return
	end
	renderLeft(data)
	renderRight(data)
end

function RebirthUI.open()
	armedUntil = 0
	UIKit.open(panel)
	RebirthUI.render()
end

function RebirthUI.init()
	local content
	panel, content = UIKit.panel("RebirthPanel", "REBIRTH ALTAR", UDim2.fromOffset(920, 580), { icon = "rebirth", accent = "Orange" })
	left = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(0.46, -10, 1, 0), Parent = content })
	right = create("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.46, 10, 0, 0), Size = UDim2.new(0.54, -10, 1, 0), Parent = content })
	State.DataChanged:Connect(function()
		if panel.Visible then
			RebirthUI.render()
		end
	end)
end

return RebirthUI
