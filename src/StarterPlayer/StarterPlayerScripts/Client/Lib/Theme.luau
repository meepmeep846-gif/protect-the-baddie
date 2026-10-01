-- Theme: the design tokens every screen is built from. One place for colour, type, spacing,
-- shape, depth, layering and motion so the whole game reads as ONE product.
--
-- Look: "candy pop". Deep plum surfaces, saturated candy accents, chunky ink outlines and
-- solid (blur-free) drop depth. Display type is loud (Luckiest Guy), UI labels are rounded
-- (Fredoka One) and running copy is clean (Builder Sans) so it stays readable at small sizes.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"))

local rgb = Color3.fromRGB
local Theme = {}

----------------------------------------------------------------------
-- colour
----------------------------------------------------------------------
-- brand accents (shared with the world + Config so 3D and 2D match)
Theme.Accent = {
	Pink = Config.Colors.Pink,
	HotPink = Config.Colors.HotPink,
	Purple = Config.Colors.Purple,
	Cyan = Config.Colors.Cyan,
	Yellow = Config.Colors.Yellow,
	Gold = Config.Colors.Gold,
	Green = Config.Colors.Green,
	Red = Config.Colors.Red,
	Orange = Config.Colors.Orange,
}

-- surfaces, darkest -> lightest
Theme.Ink = rgb(14, 8, 28) -- outlines, text strokes, deepest wells
Theme.Base = rgb(24, 14, 44) -- inset wells (inputs, bar tracks, empty slots)
Theme.Surface = rgb(40, 25, 72) -- panel body
Theme.Raised = rgb(58, 38, 100) -- cards on a panel
Theme.Lifted = rgb(76, 52, 128) -- hovered / highlighted cards
Theme.Line = rgb(98, 72, 150) -- quiet dividers + idle card outlines

-- text
Theme.Text = rgb(255, 255, 255)
Theme.TextMuted = rgb(196, 182, 226) -- secondary copy (AA contrast on Surface/Raised)
Theme.TextDim = rgb(146, 130, 182) -- tertiary hints, disabled labels

-- semantic
Theme.Success = Theme.Accent.Green
Theme.Danger = Theme.Accent.Red
Theme.Warning = Theme.Accent.Orange
Theme.Info = Theme.Accent.Cyan
Theme.Reward = Theme.Accent.Yellow
Theme.Premium = Theme.Accent.Purple
Theme.Selected = Theme.Accent.Yellow
Theme.Disabled = rgb(84, 72, 110)

Theme.Coin = Theme.Accent.Yellow
Theme.Gem = Theme.Accent.Cyan
Theme.XP = Theme.Accent.Cyan

----------------------------------------------------------------------
-- type
----------------------------------------------------------------------
Theme.Font = {
	Display = Enum.Font.LuckiestGuy, -- titles, buttons, big numbers, banners
	Heading = Enum.Font.FredokaOne, -- card titles, names, labels, numbers
	Body = Enum.Font.BuilderSansBold, -- descriptions, hints, stats
	BodyHeavy = Enum.Font.BuilderSansExtraBold,
}

-- max text sizes in design units (1280x720 canvas). Labels use TextScaled + a size cap,
-- so these are ceilings: long strings shrink, short ones never balloon.
Theme.Type = {
	Hero = 96, -- LEVEL UP!, VICTORY
	Banner = 72, -- wave banners
	H1 = 40, -- panel titles
	H2 = 30, -- section titles
	H3 = 24, -- card titles
	Label = 20, -- button + tab labels, names
	Body = 18, -- descriptions
	Small = 15, -- secondary info, stat lines
	Micro = 13, -- tiny tags, key hints
}

----------------------------------------------------------------------
-- space, shape, depth
----------------------------------------------------------------------
Theme.Space = { XS = 4, S = 8, M = 12, L = 16, XL = 24, XXL = 32 }
Theme.Radius = { S = 8, M = 12, L = 16, XL = 22, Pill = "full" }
Theme.Stroke = { Thin = 2, Base = 3, Thick = 4 }
Theme.Depth = { Button = 5, ButtonSmall = 4, Card = 4, Panel = 8 }

-- edge margins for HUD clusters (safe distance from the screen edge)
Theme.Margin = 16

----------------------------------------------------------------------
-- layers (ZIndex of root-level containers; children inherit their parent's layer)
----------------------------------------------------------------------
Theme.Layer = {
	Hud = 5,
	HudOverlay = 30, -- banners, combo, popups that sit on top of the HUD
	Backdrop = 100,
	Panel = 110,
	Dialog = 150, -- confirm dialogs on top of panels
	Takeover = 200, -- crate reveal, level up
	Toast = 300,
	Tooltip = 400,
	Flash = 500,
}

----------------------------------------------------------------------
-- motion
----------------------------------------------------------------------
Theme.Motion = {
	Fast = 0.12, -- hover, press release
	Base = 0.2, -- state changes, fades
	Pop = 0.3, -- panels, cards appearing (Back easing)
	Slow = 0.45, -- big reveals
}

----------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------
function Theme.color(name)
	if typeof(name) == "Color3" then
		return name
	end
	return Theme.Accent[name] or Config.Colors[name] or Theme[name] or Theme.Text
end

function Theme.darker(c, amount)
	return c:Lerp(Color3.new(0, 0, 0), amount or 0.35)
end

function Theme.lighter(c, amount)
	return c:Lerp(Color3.new(1, 1, 1), amount or 0.35)
end

-- relative luminance (0..1), for picking readable ink on a background
function Theme.luminance(c)
	local function ch(v)
		return if v <= 0.03928 then v / 12.92 else ((v + 0.055) / 1.055) ^ 2.4
	end
	return 0.2126 * ch(c.R) + 0.7152 * ch(c.G) + 0.0722 * ch(c.B)
end

-- the outline colour used for text sitting on a coloured face
function Theme.inkFor(c)
	return Theme.darker(c, 0.62)
end

function Theme.rarity(r)
	local def = Config.Rarities[r]
	return if def then def.Color else Theme.TextDim
end

return Theme
