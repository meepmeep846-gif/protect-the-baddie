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

local function row(parent, order, icon, title, desc, accent)
	local card = UIKit.card(parent, { size = UDim2.new(1, -8, 0, 68), order = order, radius = T.Radius.L })
	local well = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(46, 46), ZIndex = 2, Parent = card })
	UIKit.corner(well, T.Radius.M)
	UIKit.stroke(well, T.Stroke.Thin, accent, true)
	UIKit.icon(well, icon, UDim2.fromScale(0.66, 0.66), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = 3, color = if icon == "volume" or icon == "gear" then T.Text else nil })
	UIKit.label(card, title, { style = "heading", size = UDim2.new(0.5, -70, 0, 24), pos = UDim2.fromOffset(68, 10), alignX = "Left", max = 20, z = 2 })
	UIKit.label(card, desc, { style = "small", size = UDim2.new(0.5, -70, 0, 18), pos = UDim2.fromOffset(68, 38), alignX = "Left", max = 15, z = 2 })
	return card
end

local function sectionTitle(parent, order, text, color)
	UIKit.label(parent, text, { style = "display", size = UDim2.new(1, -8, 0, 26), order = order, alignX = "Left", color = color, max = 21, stroke = 2 })
end

function SettingsUI.open()
	for key, ctl in controls do
		ctl.set(Settings.get(key), false)
	end
	UIKit.open(panel)
end

function SettingsUI.init()
	local content
	panel, content = UIKit.panel("SettingsPanel", "SETTINGS", UDim2.fromOffset(620, 600), { icon = "gear", accent = "Purple", subtitle = "Saved to your account" })
	local list = create("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, -72),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = T.Accent.Purple,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = content,
	})
	UIKit.list(list, { gap = 8 })
	UIKit.padding(list, 0, { top = 2, left = 4, right = 4, bottom = 8 })

	local function slider(card, key, props)
		props = props or {}
		controls[key] = UIKit.slider(card, {
			size = UDim2.new(0.5, -10, 0, 36),
			pos = UDim2.new(1, -14, 0.5, 0),
			anchor = Vector2.new(1, 0.5),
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
	local function toggle(card, key)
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

	sectionTitle(list, 1, "AUDIO", T.Accent.Cyan)
	slider(row(list, 2, "music", "MUSIC", "Lobby + battle soundtrack", T.Accent.Cyan), "Music", { color = "Cyan" })
	slider(row(list, 3, "volume", "SOUND EFFECTS", "Weapons, hits, rewards, menus", T.Accent.Cyan), "Sfx", { color = "Cyan" })
	sectionTitle(list, 4, "EFFECTS", T.Accent.Pink)
	toggle(row(list, 5, "bolt", "SCREEN SHAKE", "Camera shake on big hits + explosions", T.Accent.Pink), "Shake")
	toggle(row(list, 6, "sparkle", "SCREEN FLASHES", "Coloured flashes on bosses + streaks", T.Accent.Pink), "Flashes")
	toggle(row(list, 7, "skull", "DAMAGE NUMBERS", "Numbers that pop off enemies", T.Accent.Pink), "DamageNumbers")
	sectionTitle(list, 8, "INTERFACE", T.Accent.Yellow)
	slider(row(list, 9, "gear", "UI SIZE", "Make menus + HUD bigger or smaller", T.Accent.Yellow), "UIScale", { min = 0.85, max = 1.15, step = 0.05, color = "Yellow" })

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
		icon = "check",
		onClick = function()
			UIKit.close(panel)
		end,
	})

	-- the UI size preference lives in UIKit (it owns the canvas scale)
	Settings.bind("UIScale", UIKit.setUserScale)
end

return SettingsUI
