-- REBIRTH ALTAR: progress to the next rebirth, exactly what you get / keep / reset, the REBIRTH
-- button (with a confirm dialog), and the perk shop where rebirth tokens buy permanent upgrades.
-- The server checks the level requirement and does the reset.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Util = require(Shared.Util)
local Net = require(Shared.Net)
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local State = require(Lib.State)
local Sound = require(Lib.Sound)

local RebirthUI = {}

local create = UIKit.create
local T = Theme
local R = Config.Rebirth

local panel
local altar: { [string]: any } = {}
local perks: { [string]: any } = {}

local function pct(x)
	return `{math.floor(x * 100 + 0.5)}%`
end

local function perkText(def, level)
	return (string.gsub(def.Desc, "{v}", tostring(def.Per * level)))
end

----------------------------------------------------------------------
-- left: the altar
----------------------------------------------------------------------
local function bonusChip(parent, icon, order)
	local chip, label = UIKit.chip(parent, icon, "", { size = UDim2.new(0.5, -4, 0, 30), order = order, font = T.Font.Display, max = 16, alignX = "Left", bg = T.Base })
	return chip, label
end

local function listRow(parent, icon, iconColor, order, height)
	local row = create("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, height or 20), LayoutOrder = order, Parent = parent })
	UIKit.icon(row, icon, 16, UDim2.new(0, 0, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = 3, color = iconColor })
	return UIKit.label(row, "", { style = "small", size = UDim2.new(1, -22, 1, 0), pos = UDim2.fromOffset(22, 0), alignX = "Left", max = 15, z = 3 })
end

local function buildAltar(parent)
	local card = UIKit.card(parent, { name = "Altar", size = UDim2.new(0, 400, 1, 0), radius = T.Radius.XL, accent = T.Accent.Orange })
	UIKit.padding(card, 14)
	altar.title = UIKit.label(card, "", { style = "display", size = UDim2.new(1, 0, 0, 40), max = 38, color = T.Accent.Orange, stroke = 3 })
	altar.bar = UIKit.bar(card, { pos = UDim2.fromOffset(0, 46), size = UDim2.new(1, 0, 0, 28), color = T.Accent.Orange, radius = 10, maxText = 17 })
	altar.status = UIKit.label(card, "", { style = "small", size = UDim2.new(1, 0, 0, 18), pos = UDim2.fromOffset(0, 78), max = 15, color = T.TextMuted })
	-- what you get, forever
	UIKit.label(card, "YOU GET  •  FOREVER", { style = "micro", font = T.Font.Display, size = UDim2.new(1, 0, 0, 19), pos = UDim2.fromOffset(0, 101), alignX = "Left", max = 17, color = T.Success })
	local grid = create("Frame", { Name = "Bonuses", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 124), Size = UDim2.new(1, 0, 0, 68), Parent = card })
	UIKit.grid(grid, UDim2.new(0.5, -4, 0, 30), 8)
	altar.bonus = {}
	for i, info in { { "coin", "CoinBonus", "COINS" }, { "sword", "DamageBonus", "DAMAGE" }, { "star", "XPBonus", "XP" }, { "gem", "GemBonus", "GEMS" } } do
		local _, label = bonusChip(grid, info[1], i)
		label.Text = `+{pct(R[info[2]])} {info[3]}`
		label.TextColor3 = T.Accent.Yellow
		altar.bonus[i] = label
	end
	local extras = create("Frame", { Name = "Extras", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 198), Size = UDim2.new(1, 0, 0, 44), Parent = card })
	UIKit.list(extras, { gap = 4 })
	altar.tokens = listRow(extras, "rebirth", nil, 1)
	altar.gift = listRow(extras, "gift", nil, 2)
	-- keep / reset
	local cols = create("Frame", { Name = "KeepReset", BackgroundColor3 = T.Base, Position = UDim2.fromOffset(0, 250), Size = UDim2.new(1, 0, 0, 136), Parent = card })
	UIKit.corner(cols, T.Radius.M)
	UIKit.padding(cols, 10)
	UIKit.label(cols, "YOU KEEP", { style = "micro", font = T.Font.Display, size = UDim2.new(0.5, -6, 0, 19), pos = UDim2.fromOffset(0, -2), alignX = "Left", max = 17, color = T.Info })
	UIKit.label(cols, "RESETS", { style = "micro", font = T.Font.Display, size = UDim2.new(0.5, -6, 0, 19), pos = UDim2.new(0.5, 6, 0, -2), alignX = "Left", max = 17, color = T.Danger })
	local keep = create("Frame", { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 22), Size = UDim2.new(0.5, -6, 1, -22), Parent = cols })
	UIKit.list(keep, { gap = 1 })
	for i, text in { "Weapons + levels", "Evolutions", "Abilities", "Gems + cosmetics", "Outfits + perks" } do
		listRow(keep, "check", T.Success, i, 18).Text = text
	end
	local reset = create("Frame", { BackgroundTransparency = 1, Position = UDim2.new(0.5, 6, 0, 22), Size = UDim2.new(0.5, -6, 1, -22), Parent = cols })
	UIKit.list(reset, { gap = 1 })
	listRow(reset, "x", T.Danger, 1, 18).Text = "Level → 1"
	altar.coinsReset = listRow(reset, "x", T.Danger, 2, 18)
	listRow(reset, "x", T.Danger, 3, 18).Text = "Shop upgrades"
	altar.now = UIKit.label(card, "", { style = "small", size = UDim2.new(1, 0, 0, 18), pos = UDim2.new(0, 0, 1, -94), max = 15, color = T.Accent.Yellow })
	altar.button = UIKit.Button(card, "REBIRTH!", {
		name = "Rebirth",
		color = "Orange",
		icon = "rebirth",
		size = UDim2.new(1, 0, 0, 64),
		pos = UDim2.new(0, 0, 1, -64),
		shine = true,
		onClick = function()
			local data = State.data
			if not data then
				return
			end
			local n = (data.rebirths or 0) + 1
			Sound.play("Charge", 0.5, 1.2)
			UIKit.confirm({
				title = `REBIRTH {n}?`,
				body = `Your level goes back to 1, coins reset to {Util.formatNumber(Config.Economy.StartingCoins)} and shop upgrades reset. Weapons, abilities, gems and cosmetics stay.`,
				confirmText = "REBIRTH!",
				confirmColor = "Orange",
				cancelText = "NOT YET",
				onConfirm = function()
					Net.get("Rebirth"):FireServer()
					Sound.play("PowerUp", 0.6)
					UIKit.close(panel)
				end,
			})
		end,
	})
end

local function renderAltar(data)
	local n = data.rebirths or 0
	local need = data.rebirthNeed or Util.rebirthLevelNeeded(n)
	local ready = data.level >= need
	altar.title.Text = `REBIRTH {n + 1}`
	altar.bar.set(math.clamp(data.level / need, 0, 1))
	altar.bar.setColor(if ready then T.Success else T.Accent.Orange)
	altar.bar.label.Text = if ready then "READY TO REBIRTH!" else `LEVEL {data.level} / {need}`
	altar.status.Text = if ready then "Everything below is waiting for you." else `{need - data.level} more level{if need - data.level == 1 then "" else "s"} to go. Win matches for XP!`
	local tokens = Util.rebirthTokensFor(n + 1)
	altar.tokens.Text = `+{tokens} perk token{if tokens == 1 then "" else "s"} to spend on the right`
	local gift = R.Gifts[n + 1]
	altar.gift.Parent.Visible = gift ~= nil
	if gift then
		altar.gift.Text = `GIFT: {gift.Text}`
		altar.gift.TextColor3 = T.Accent.Pink
	end
	altar.coinsReset.Text = `Coins → {Util.formatNumber(Config.Economy.StartingCoins)}`
	altar.now.Text = if n > 0 then `Now: +{pct(n * R.CoinBonus)} coins  •  +{pct(n * R.DamageBonus)} damage  •  +{pct(n * R.XPBonus)} XP` else ""
	if ready then
		altar.button:SetText("REBIRTH!"):SetIcon("rebirth"):SetColor("Orange"):SetEnabled(true)
	else
		altar.button:SetText(`LEVEL {need} NEEDED`):SetIcon("lock"):SetColor("Gray"):SetEnabled(false, `Reach level {need} to rebirth. You're level {data.level}.`)
	end
end

----------------------------------------------------------------------
-- right: perks
----------------------------------------------------------------------
local function buildPerks(parent)
	local card = UIKit.card(parent, { name = "Perks", size = UDim2.new(1, -416, 1, 0), pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0), radius = T.Radius.XL })
	UIKit.padding(card, 14)
	UIKit.label(card, "PERKS", { style = "display", size = UDim2.new(0.5, 0, 0, 34), alignX = "Left", max = 32, color = T.Accent.Yellow, stroke = 3 })
	UIKit.label(card, "1 token = 1 level. Perks are forever.", { style = "small", size = UDim2.new(0.6, 0, 0, 19), pos = UDim2.fromOffset(0, 35), alignX = "Left", max = 16, color = T.TextMuted })
	local chip, label = UIKit.chip(card, "rebirth", "", { name = "Tokens", size = UDim2.fromOffset(160, 36), pos = UDim2.new(1, 0, 0, 0), anchor = Vector2.new(1, 0), font = T.Font.Display, max = 18, bg = T.Ink, strokeColor = T.Accent.Orange, color = T.Accent.Orange })
	perks.tokenChip = chip
	perks.tokenLabel = label
	local list = create("Frame", { Name = "List", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 60), Size = UDim2.new(1, 0, 1, -60), Parent = card })
	UIKit.list(list, { gap = 6 })
	perks.rows = {}
	for i, id in Util.sortedKeys(Config.Perks) do
		local def = Config.Perks[id]
		local row = create("Frame", { Name = id, BackgroundColor3 = T.Raised, Size = UDim2.new(1, 0, 0, 48), LayoutOrder = i, Parent = list })
		UIKit.corner(row, T.Radius.M)
		UIKit.stroke(row, 2, T.Ink, true)
		local well = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 6, 0.5, 0), Size = UDim2.fromOffset(38, 38), ZIndex = 2, Parent = row })
		UIKit.corner(well, T.Radius.S)
		UIKit.icon(well, def.Icon, UDim2.fromScale(0.72, 0.72), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3 })
		UIKit.label(row, def.Name, { style = "heading", size = UDim2.new(1, -272, 0, 20), pos = UDim2.fromOffset(52, 4), alignX = "Left", max = 17, z = 2 })
		local value = UIKit.label(row, "", { style = "small", size = UDim2.new(1, -272, 0, 19), pos = UDim2.fromOffset(52, 25), alignX = "Left", max = 16, z = 2, rich = true })
		local pips = create("Frame", { Name = "Pips", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -104, 0.5, 0), Size = UDim2.fromOffset(110, 12), Parent = row })
		UIKit.list(pips, { horizontal = true, gap = 3 })
		local pipFrames = {}
		for k = 1, Config.PerkMaxLevel do
			local pip = create("Frame", { Size = UDim2.new(1 / Config.PerkMaxLevel, -3, 1, 0), BackgroundColor3 = T.Base, LayoutOrder = k, Parent = pips })
			UIKit.corner(pip, 4)
			pipFrames[k] = pip
		end
		local button = UIKit.Button(row, "+1", {
			name = "Buy",
			color = "Green",
			icon = "rebirth",
			size = UDim2.fromOffset(88, 40),
			pos = UDim2.new(1, -6, 0.5, 0),
			anchor = Vector2.new(1, 0.5),
			max = 18,
			onClick = function(b)
				b:SetBusy(true)
				Net.get("BuyPerk"):FireServer(id)
				task.delay(1.2, function()
					b:SetBusy(false)
				end)
			end,
		})
		perks.rows[id] = { value = value, pips = pipFrames, button = button }
	end
end

local function renderPerks(data)
	local tokens = data.tokens or 0
	perks.tokenLabel.Text = `{tokens} TOKEN{if tokens == 1 then "" else "S"}`
	for id, r in perks.rows do
		local def = Config.Perks[id]
		local level = if data.perks then data.perks[id] or 0 else 0
		local maxed = level >= Config.PerkMaxLevel
		if level == 0 then
			r.value.Text = `<font color="#{T.TextDim:ToHex()}">Lv 1:</font> {perkText(def, 1)}`
		elseif maxed then
			r.value.Text = `<font color="#{T.Accent.Yellow:ToHex()}">{perkText(def, level)}  MAX</font>`
		else
			r.value.Text = `{perkText(def, level)}  <font color="#{T.Success:ToHex()}">→ {perkText(def, level + 1)}</font>`
		end
		for k, pip in r.pips do
			pip.BackgroundColor3 = if k <= level then T.Accent.Orange else T.Base
		end
		if maxed then
			r.button:SetText("MAX"):SetIcon(nil):SetColor("Gray"):SetEnabled(false, `{def.Name} is maxed out.`)
		else
			r.button:SetText("+1"):SetIcon("rebirth"):SetColor("Green"):SetEnabled(tokens > 0, "No perk tokens. Rebirth to earn more!")
		end
	end
end

----------------------------------------------------------------------
function RebirthUI.render()
	local data = State.data
	if not panel or not data or not UIKit.isOpen(panel) then
		return
	end
	renderAltar(data)
	renderPerks(data)
end

function RebirthUI.open()
	UIKit.open(panel)
	RebirthUI.render()
end

function RebirthUI.init()
	local content
	panel, content = UIKit.panel("RebirthPanel", "REBIRTH ALTAR", UDim2.fromOffset(960, 620), {
		icon = "rebirth",
		accent = "Orange",
		subtitle = "Start over stronger. Bonuses stack with every rebirth.",
		currency = { "coins", "gems" },
	})
	buildAltar(content)
	buildPerks(content)
	State.DataChanged:Connect(RebirthUI.render)
end

return RebirthUI
