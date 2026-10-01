-- SettingsUI: audio, effects and interface preferences (saved with the player's data).
local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)
local Settings = require(Lib.Settings)

local SettingsUI = {}

local T = Theme
local create = UIKit.create

local panel
local controls = {} -- [key] = slider / toggle object

local function rowCard(parent, order, icon, accent)
	local card = UIKit.card(parent, { size = UDim2.new(1, 0, 0, 76), order = order, radius = T.Radius.L })
	local well = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(48, 48), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.M)
	UIKit.stroke(well, T.Stroke.Thin, accent, true)
	UIKit.icon(well, icon, UDim2.fromScale(0.66, 0.66), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3, color = if icon == "volume" or icon == "gear" then T.Text else nil })
	return card
end

local function sectionTitle(parent, order, text, color)
	UIKit.label(parent, text, { style = "display", size = UDim2.new(1, 0, 0, 26), order = order, alignX = "Left", color = color, max = 22, stroke = 2 })
end

function SettingsUI.open()
	for key, ctl in controls do
		ctl.set(Settings.get(key), false)
	end
	UIKit.open(panel)
end

function SettingsUI.init()
	local content
	panel, content = UIKit.panel("SettingsPanel", "SETTINGS", UDim2.fromOffset(920, 500), { icon = "gear", accent = "Purple", subtitle = "Saved to your account" })
	local function column(name, x)
		local col = create("Frame", { Name = name, BackgroundTransparency = 1, Position = UDim2.new(x, if x == 0 then 0 else 8, 0, 0), Size = UDim2.new(0.5, -8, 1, -74), Parent = content })
		UIKit.list(col, { gap = 8 })
		return col
	end
	local left = column("Audio", 0)
	local right = column("Effects", 0.5)

	-- slider rows: title on top, the slider (with its value) across the row underneath
	local function sliderRow(parent, order, icon, title, key, props)
		local card = rowCard(parent, order, icon, props.accent)
		UIKit.label(card, title, { style = "heading", size = UDim2.new(1, -84, 0, 22), pos = UDim2.fromOffset(70, 8), alignX = "Left", max = 20, z = 2 })
		controls[key] = UIKit.slider(card, {
			size = UDim2.new(1, -84, 0, 30),
			pos = UDim2.new(0, 70, 0, 36),
			min = props.min or 0,
			max = props.max or 1,
			step = props.step or 0.05,
			value = Settings.get(key),
			color = props.color or "Pink",
			format = props.format,
			z = 3,
			onChange = function(v)
				Settings.set(key, v)
			end,
		})
	end
	-- switch rows: title + what it does, the switch on the right
	local function switchRow(parent, order, icon, title, desc, key, accent)
		local card = rowCard(parent, order, icon, accent)
		UIKit.label(card, title, { style = "heading", size = UDim2.new(1, -170, 0, 22), pos = UDim2.fromOffset(70, 12), alignX = "Left", max = 20, z = 2 })
		UIKit.label(card, desc, { style = "small", size = UDim2.new(1, -170, 0, 32), pos = UDim2.fromOffset(70, 36), alignX = "Left", alignY = "Top", max = 16, wrap = true, z = 2 })
		controls[key] = UIKit.switch(card, {
			pos = UDim2.new(1, -14, 0.5, 0),
			anchor = Vector2.new(1, 0.5),
			value = Settings.get(key),
			z = 3,
			onChange = function(on)
				Settings.set(key, on)
			end,
		})
	end

	sectionTitle(left, 1, "AUDIO", T.Accent.Cyan)
	sliderRow(left, 2, "music", "MUSIC", "Music", { accent = T.Accent.Cyan, color = "Cyan" })
	sliderRow(left, 3, "volume", "SOUND EFFECTS", "Sfx", { accent = T.Accent.Cyan, color = "Cyan" })
	sectionTitle(left, 4, "INTERFACE", T.Accent.Yellow)
	sliderRow(left, 5, "gear", "UI SIZE", "UIScale", { accent = T.Accent.Yellow, min = 0.85, max = 1.15, step = 0.05, color = "Yellow" })
	sectionTitle(right, 1, "EFFECTS", T.Accent.Pink)
	switchRow(right, 2, "bolt", "SCREEN SHAKE", "Camera shake on big hits + explosions", "Shake", T.Accent.Pink)
	switchRow(right, 3, "sparkle", "SCREEN FLASHES", "Coloured flashes on bosses + streaks", "Flashes", T.Accent.Pink)
	switchRow(right, 4, "skull", "DAMAGE NUMBERS", "Numbers that pop off enemies", "DamageNumbers", T.Accent.Pink)

	UIKit.Button(content, "RESET", {
		color = T.Lifted,
		size = UDim2.new(0.4, -8, 0, 58),
		pos = UDim2.new(0, 0, 1, -58),
		onClick = function()
			UIKit.confirm({
				title = "RESET SETTINGS?",
				body = "Everything goes back to default.",
				confirmText = "RESET",
				confirmColor = "Orange",
				onConfirm = function()
					Settings.reset()
					for key, ctl in controls do
						ctl.set(Settings.get(key), false)
					end
				end,
			})
		end,
	})
	UIKit.Button(content, "DONE", {
		color = "Green",
		size = UDim2.new(0.6, -8, 0, 58),
		pos = UDim2.new(0.4, 8, 1, -58),
		onClick = function()
			UIKit.close(panel)
		end,
	})

	-- the UI size preference lives in UIKit (it owns the canvas scale)
	Settings.bind("UIScale", UIKit.setUserScale)
end

return SettingsUI
