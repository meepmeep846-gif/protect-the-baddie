-- UIKit: the game's UI toolkit and component library. Every screen is built from these
-- pieces so they share one look (see Theme) and one feel (hover / press / select / disabled).
--
-- Canvas: everything lives under one ScreenGui ("BaddieUI") whose Root is laid out on a
-- 1280x720 design canvas (560 tall on phones, so touch targets stay big) and scaled to the
-- screen with a UIScale. Positions anchor to edges, so wider / taller screens get more room
-- instead of stretched UI. Panels shrink to fit when the canvas is smaller than they are.
--
-- Components: Button (3D press, states), iconButton, badge, bar, card, chip, tabs, panel
-- (modal with backdrop, fit-to-screen, gamepad B to close), confirm dialog, toasts, tooltip,
-- currency chips, keyed list sync and a Maid for connection cleanup.
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local TextService = game:GetService("TextService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Util = require(Shared:WaitForChild("Util"))
local Theme = require(script.Parent.Theme)
local Icons = require(script.Parent.Icons)
local Sound = require(script.Parent.Sound)

local UIKit = {}
UIKit.Theme = Theme

-- legacy palette names (Panel, PanelLight, Gray...) mapped onto the theme
local C = table.clone(Config.Colors)
C.Panel = Theme.Surface
C.PanelLight = Theme.Raised
C.Dark = Theme.Base
C.Ink = Theme.Ink
C.Gray = Theme.TextDim
C.Muted = Theme.TextMuted
UIKit.C = C
UIKit.Font = Theme.Font.Heading
UIKit.TitleFont = Theme.Font.Display
UIKit.BodyFont = Theme.Font.Body

local player = Players.LocalPlayer
local screen, root, uiScale
local layoutCallbacks = {}

----------------------------------------------------------------------
-- primitives
----------------------------------------------------------------------
function UIKit.color(name)
	return Theme.color(name)
end

UIKit.darker = Theme.darker
UIKit.lighter = Theme.lighter

function UIKit.create(class, props, children)
	local inst = Instance.new(class)
	local parent = nil
	for k, v in props or {} do
		if k == "Parent" then
			parent = v
		else
			inst[k] = v
		end
	end
	for _, child in children or {} do
		child.Parent = inst
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end
local create = UIKit.create

function UIKit.corner(parent, radius)
	return create("UICorner", { CornerRadius = if radius == "full" then UDim.new(1, 0) else UDim.new(0, radius or Theme.Radius.M), Parent = parent })
end

function UIKit.stroke(parent, thickness, color, border)
	return create("UIStroke", {
		Thickness = thickness or Theme.Stroke.Thin,
		Color = color or Theme.Ink,
		ApplyStrokeMode = if border then Enum.ApplyStrokeMode.Border else Enum.ApplyStrokeMode.Contextual,
		LineJoinMode = Enum.LineJoinMode.Round,
		Parent = parent,
	})
end

function UIKit.padding(parent, all, props)
	props = props or {}
	return create("UIPadding", {
		PaddingLeft = UDim.new(0, props.left or props.x or all or 0),
		PaddingRight = UDim.new(0, props.right or props.x or all or 0),
		PaddingTop = UDim.new(0, props.top or props.y or all or 0),
		PaddingBottom = UDim.new(0, props.bottom or props.y or all or 0),
		Parent = parent,
	})
end

-- props: horizontal, gap, alignX ("Left"/"Center"/"Right"), alignY ("Top"/"Center"/"Bottom")
function UIKit.list(parent, props)
	props = props or {}
	return create("UIListLayout", {
		FillDirection = if props.horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		Padding = UDim.new(0, props.gap or Theme.Space.S),
		HorizontalAlignment = Enum.HorizontalAlignment[props.alignX or "Left"],
		VerticalAlignment = Enum.VerticalAlignment[props.alignY or "Top"],
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = parent,
	})
end

function UIKit.grid(parent, cell, gap, props)
	props = props or {}
	return create("UIGridLayout", {
		CellSize = cell,
		CellPadding = UDim2.fromOffset(gap or Theme.Space.M, gap or Theme.Space.M),
		HorizontalAlignment = Enum.HorizontalAlignment[props.alignX or "Left"],
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = parent,
	})
end

-- vertical shading so flat faces read as slightly convex
function UIKit.shade(parent, amount)
	local a = amount or 0.18
	return create("UIGradient", {
		Name = "Shade",
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1 - a, 1 - a, 1 - a * 0.8)),
		Parent = parent,
	})
end

function UIKit.frame(parent, props)
	props = props or {}
	local f = create("Frame", {
		Name = props.name or "Frame",
		BackgroundColor3 = props.color or Theme.Raised,
		BackgroundTransparency = if props.transparent then 1 else (props.transparency or 0),
		BorderSizePixel = 0,
		Size = props.size or UDim2.fromScale(1, 1),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = props.z or 1,
		Visible = props.visible ~= false,
		ClipsDescendants = props.clip == true,
		AutomaticSize = props.autoSize or Enum.AutomaticSize.None,
		Parent = parent,
	})
	if props.radius then
		UIKit.corner(f, props.radius)
	end
	if props.stroke then
		UIKit.stroke(f, props.strokeSize or Theme.Stroke.Thin, if typeof(props.stroke) == "Color3" then props.stroke else Theme.Ink, true)
	end
	return f
end

----------------------------------------------------------------------
-- text
----------------------------------------------------------------------
local TEXT_STYLE = {
	display = { font = Theme.Font.Display, max = Theme.Type.H2, stroke = 2.5 },
	title = { font = Theme.Font.Display, max = Theme.Type.H1, stroke = 3 },
	heading = { font = Theme.Font.Heading, max = Theme.Type.H3, stroke = 0 },
	label = { font = Theme.Font.Heading, max = Theme.Type.Label, stroke = 0 },
	body = { font = Theme.Font.Body, max = Theme.Type.Body, stroke = 0, color = Theme.TextMuted },
	small = { font = Theme.Font.Body, max = Theme.Type.Small, stroke = 0, color = Theme.TextMuted },
	micro = { font = Theme.Font.BodyHeavy, max = Theme.Type.Micro, stroke = 0, color = Theme.TextMuted },
	number = { font = Theme.Font.Heading, max = Theme.Type.Label, stroke = 0 },
	hud = { font = Theme.Font.Heading, max = Theme.Type.Label, stroke = 2 },
	hudTitle = { font = Theme.Font.Display, max = Theme.Type.H2, stroke = 3 },
}

-- UIKit.label(parent, text, { style, size, pos, anchor, color, max, alignX, alignY, wrap, rich, z, name, order, stroke, strokeColor, rotation })
-- style: display | title | heading | label | body | small | micro | number | hud | hudTitle
function UIKit.label(parent, text, props)
	props = props or {}
	local style = TEXT_STYLE[props.style or "label"] or TEXT_STYLE.label
	local alignX = props.alignX
	if typeof(alignX) == "string" then
		alignX = Enum.TextXAlignment[alignX]
	end
	local alignY = props.alignY
	if typeof(alignY) == "string" then
		alignY = Enum.TextYAlignment[alignY]
	end
	local label = create("TextLabel", {
		Name = props.name or "Label",
		BackgroundTransparency = 1,
		Font = props.font or style.font,
		Text = text or "",
		TextColor3 = props.color or style.color or Theme.Text,
		TextScaled = true,
		TextWrapped = props.wrap ~= false,
		RichText = props.rich == true,
		Size = props.size or UDim2.fromScale(1, 1),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		TextXAlignment = alignX or Enum.TextXAlignment.Center,
		TextYAlignment = alignY or Enum.TextYAlignment.Center,
		Rotation = props.rotation or 0,
		ZIndex = props.z or 1,
		LayoutOrder = props.order or 0,
		Visible = props.visible ~= false,
		Parent = parent,
	})
	local strokeSize = if props.stroke ~= nil then props.stroke else style.stroke
	if strokeSize and strokeSize ~= false and strokeSize > 0 then
		UIKit.stroke(label, strokeSize, props.strokeColor or Theme.Ink)
	end
	create("UITextSizeConstraint", { MaxTextSize = props.max or style.max, MinTextSize = props.min or 1, Parent = label })
	return label
end

-- legacy: outlined text (HUD + world). props as UIKit.label plus maxSize/strokeSize/font.
function UIKit.text(parent, text, props)
	props = props or {}
	local label = create("TextLabel", {
		BackgroundTransparency = 1,
		Font = props.font or UIKit.Font,
		Text = text,
		TextColor3 = props.color or Theme.Text,
		TextScaled = true,
		Size = props.size or UDim2.fromScale(1, 1),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		TextXAlignment = props.alignX or Enum.TextXAlignment.Center,
		TextYAlignment = props.alignY or Enum.TextYAlignment.Center,
		RichText = props.rich == true,
		Rotation = props.rotation or 0,
		ZIndex = props.z or 1,
		Name = props.name or "Label",
		LayoutOrder = props.order or 0,
		Parent = parent,
	})
	if props.stroke ~= false and (props.strokeSize or 2) > 0 then
		UIKit.stroke(label, props.strokeSize or 2, props.strokeColor or Theme.Ink)
	end
	if props.maxSize then
		create("UITextSizeConstraint", { MaxTextSize = props.maxSize, Parent = label })
	end
	return label
end

function UIKit.title(parent, text, props)
	props = props or {}
	props.font = UIKit.TitleFont
	props.strokeSize = props.strokeSize or 3
	return UIKit.text(parent, text, props)
end

-- fade a label together with its outline (otherwise a dark ghost of the stroke lingers)
function UIKit.fadeText(label, time, to)
	to = to or 1
	UIKit.tween(label, time, { TextTransparency = to })
	local st = label:FindFirstChildOfClass("UIStroke")
	if st then
		UIKit.tween(st, time, { Transparency = to })
	end
end

function UIKit.showText(label)
	label.TextTransparency = 0
	local st = label:FindFirstChildOfClass("UIStroke")
	if st then
		st.Transparency = 0
	end
end

----------------------------------------------------------------------
-- motion
----------------------------------------------------------------------
function UIKit.tween(inst, time, props, style, dir)
	local t = TweenService:Create(inst, TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

function UIKit.click()
	Sound.play("Click", nil, Sound.vary(1, 0.05))
end

-- scale punch (uses / creates a UIScale named "Punch")
function UIKit.punch(gui, amount, time)
	local s = gui:FindFirstChild("Punch") or create("UIScale", { Name = "Punch", Parent = gui })
	s.Scale = amount or 1.2
	UIKit.tween(s, time or 0.3, { Scale = 1 }, Enum.EasingStyle.Back)
end

-- positional shake; the resting position is captured when a shake starts (never cached
-- across shakes, so layout changes in between are respected)
local shaking = setmetatable({}, { __mode = "k" })
function UIKit.shake(gui, strength, duration)
	local entry = shaking[gui]
	if not entry then
		entry = { base = gui.Position, token = 0 }
		shaking[gui] = entry
	end
	entry.token += 1
	local token = entry.token
	local base = entry.base
	task.spawn(function()
		local t0 = os.clock()
		local d = duration or 0.25
		while os.clock() - t0 < d and gui.Parent and entry.token == token do
			local k = (1 - (os.clock() - t0) / d) * (strength or 6)
			gui.Position = base + UDim2.fromOffset(math.random(-10, 10) / 10 * k, math.random(-10, 10) / 10 * k)
			task.wait()
		end
		if entry.token == token then
			gui.Position = base
			shaking[gui] = nil
		end
	end)
end

-- the "no" gesture: shake + bonk sound
function UIKit.deny(gui)
	Sound.play("BonkAlt", 0.28, 1.55, 0.08)
	if gui then
		UIKit.shake(gui, 5, 0.22)
	end
end

-- animated numbers, all driven by one RenderStepped connection
local counting = {}
local countConn = nil
function UIKit.countUp(label, from, to, duration, format, onDone)
	format = format or tostring
	counting[label] = { from = from, to = to, t0 = os.clock(), d = math.max(duration, 0.01), format = format, onDone = onDone }
	if not countConn then
		countConn = RunService.RenderStepped:Connect(function()
			local now = os.clock()
			for l, c in counting do
				if not l.Parent then
					counting[l] = nil
					continue
				end
				local a = math.clamp((now - c.t0) / c.d, 0, 1)
				local eased = 1 - (1 - a) ^ 3
				l.Text = c.format(math.floor(c.from + (c.to - c.from) * eased + 0.5))
				if a >= 1 then
					counting[l] = nil
					if c.onDone then
						task.spawn(c.onDone)
					end
				end
			end
			if next(counting) == nil and countConn then
				countConn:Disconnect()
				countConn = nil
			end
		end)
	end
end

function UIKit.stopCount(label)
	counting[label] = nil
end

----------------------------------------------------------------------
-- maid (connection / instance cleanup)
----------------------------------------------------------------------
local Maid = {}
Maid.__index = Maid
function Maid.new()
	return setmetatable({ items = {} }, Maid)
end
function Maid:give(item)
	table.insert(self.items, item)
	return item
end
function Maid:clean()
	local items = self.items
	self.items = {}
	for _, item in items do
		local t = typeof(item)
		if t == "RBXScriptConnection" then
			item:Disconnect()
		elseif t == "Instance" then
			item:Destroy()
		elseif t == "function" then
			item()
		elseif type(item) == "table" and item.Disconnect then
			item:Disconnect()
		end
	end
end
UIKit.Maid = Maid

----------------------------------------------------------------------
-- icons
----------------------------------------------------------------------
-- UIKit.icon(parent, kind, sizePx | UDim2, pos, { anchor, rotation, z, order, color })
function UIKit.icon(parent, kind, sizePx, pos, props)
	props = props or {}
	local f = create("Frame", {
		Name = "Icon_" .. kind,
		BackgroundTransparency = 1,
		Size = if typeof(sizePx) == "UDim2" then sizePx else UDim2.fromOffset(sizePx, sizePx),
		Position = pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		Rotation = props.rotation or 0,
		ZIndex = props.z or 1,
		LayoutOrder = props.order or 0,
		Parent = parent,
	})
	create("UIAspectRatioConstraint", { AspectRatio = 1, Parent = f })
	Icons.draw(f, kind, props.z or 1, props.color)
	return f
end

----------------------------------------------------------------------
-- screen, scaling, input mode
----------------------------------------------------------------------
local DESIGN_W, DESIGN_H = 1280, 720
local TOPBAR_BUTTONS_PX = 124 -- Roblox's menu + chat buttons at the top-left (screen px)
local COMPACT_W, COMPACT_H = 1100, 560

local inputMode = "Mouse"
UIKit.InputModeChanged = Util.Signal()

local function modeForInputType(t)
	if t == Enum.UserInputType.Touch then
		return "Touch"
	elseif string.find(t.Name, "Gamepad", 1, true) then
		return "Gamepad"
	elseif t == Enum.UserInputType.Keyboard or t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.MouseButton2 or t == Enum.UserInputType.MouseWheel then
		return "Mouse"
	end
	return nil
end

do
	if GuiService:IsTenFootInterface() then
		inputMode = "Gamepad"
	elseif UserInputService.TouchEnabled and not UserInputService.MouseEnabled then
		inputMode = "Touch"
	elseif UserInputService.GamepadEnabled and not UserInputService.MouseEnabled then
		inputMode = "Gamepad"
	end
	local initial = modeForInputType(UserInputService:GetLastInputType())
	if initial then
		inputMode = initial
	end
	UserInputService.LastInputTypeChanged:Connect(function(t)
		local m = modeForInputType(t)
		if m and m ~= inputMode then
			inputMode = m
			UIKit.InputModeChanged:Fire(m)
		end
	end)
end

-- "Mouse" | "Touch" | "Gamepad"
function UIKit.inputMode()
	return inputMode
end

-- phones and small tablets: short screens with touch get the compact canvas
local function wantsCompact(vp)
	return UserInputService.TouchEnabled and vp.Y < 480
end

local compact = false
local userScale = 1
local relayout = nil

-- accessibility: the player's UI size preference (Settings), 0.85..1.15
function UIKit.setUserScale(f)
	userScale = math.clamp(f or 1, 0.85, 1.15)
	if relayout then
		relayout()
	end
end

function UIKit.screen()
	if screen then
		return screen, root
	end
	screen = create("ScreenGui", {
		Name = "BaddieUI",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		Parent = player:WaitForChild("PlayerGui"),
	})
	root = create("Frame", {
		Name = "Root",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1),
		Parent = screen,
	})
	uiScale = create("UIScale", { Parent = root })
	local lastKey = nil
	local function update()
		local vp = screen.AbsoluteSize
		if vp.X < 2 then
			local cam = workspace.CurrentCamera
			vp = if cam then cam.ViewportSize else Vector2.new(DESIGN_W, DESIGN_H)
		end
		compact = wantsCompact(vp)
		local w, h = if compact then COMPACT_W else DESIGN_W, if compact then COMPACT_H else DESIGN_H
		-- phones already get the bigger compact canvas; only allow shrinking there
		local us = if compact then math.min(userScale, 1) else userScale
		local s = math.clamp(math.min(vp.X / w, vp.Y / h) * us, 0.4, 4)
		local key = string.format("%.4f:%d:%d", s, vp.X, vp.Y)
		if key == lastKey then
			return
		end
		lastKey = key
		uiScale.Scale = s
		root.Size = UDim2.fromScale(1 / s, 1 / s)
		for _, fn in table.clone(layoutCallbacks) do
			task.spawn(fn)
		end
	end
	relayout = update
	update()
	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(update)
	return screen, root
end

-- the design-unit size of the canvas (>= 1280x720, or >= 1100x560 compact)
function UIKit.canvas()
	UIKit.screen()
	local s = uiScale.Scale
	local vp = screen.AbsoluteSize
	if vp.X < 2 then
		return Vector2.new(DESIGN_W, DESIGN_H)
	end
	return Vector2.new(vp.X / s, vp.Y / s)
end

-- phones: short safe area -> compact HUD arrangement
function UIKit.isCompact()
	UIKit.screen()
	return compact
end

-- height of Roblox's top bar in design units (kept for older callers; the safe area already excludes it)
function UIKit.topInset()
	UIKit.screen()
	return GuiService:GetGuiInset().Y / uiScale.Scale
end

-- run fn now and whenever the canvas changes (rotation, window resize, input mode)
function UIKit.onLayout(fn)
	UIKit.screen()
	table.insert(layoutCallbacks, fn)
	fn()
	return function()
		local i = table.find(layoutCallbacks, fn)
		if i then
			table.remove(layoutCallbacks, i)
		end
	end
end

UIKit.InputModeChanged:Connect(function()
	for _, fn in table.clone(layoutCallbacks) do
		task.spawn(fn)
	end
end)

function UIKit.scale()
	UIKit.screen()
	return uiScale.Scale
end

-- world position -> offset inside `root` (design units), nil if behind the camera
function UIKit.worldToRoot(pos)
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	local v, onScreen = cam:WorldToScreenPoint(pos)
	if v.Z < 0 then
		return nil
	end
	UIKit.screen()
	local screenPos = Vector2.new(v.X, v.Y) - root.AbsolutePosition
	return screenPos / uiScale.Scale, onScreen
end

-- absolute (pixel) point -> design units inside root
function UIKit.screenToRoot(v)
	UIKit.screen()
	return (v - root.AbsolutePosition) / uiScale.Scale
end

function UIKit.guiToRoot(gui)
	UIKit.screen()
	local c = gui.AbsolutePosition + gui.AbsoluteSize / 2 - root.AbsolutePosition
	return c / uiScale.Scale
end

----------------------------------------------------------------------
-- buttons
----------------------------------------------------------------------
-- one selection ring for every button (gamepad focus)
local selectionRing = create("Frame", {
	Name = "PTB_Selection",
	BackgroundTransparency = 1,
	Size = UDim2.new(1, 10, 1, 10),
	Position = UDim2.fromOffset(-5, -5),
})
UIKit.corner(selectionRing, Theme.Radius.L)
create("UIStroke", { Thickness = 4, Color = Theme.Selected, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = selectionRing })
UIKit.SelectionRing = selectionRing

local buttons = setmetatable({}, { __mode = "k" }) -- root -> Button
local shines = {}

local Button = {}
Button.__index = Button
UIKit.ButtonClass = Button

local function faceColorFor(b)
	if not b.enabled then
		return Theme.Disabled
	end
	if b.hover and inputMode ~= "Touch" then
		return Theme.lighter(b.color, 0.14)
	end
	return b.color
end

function Button:_refresh()
	local face = faceColorFor(self)
	self.Face.BackgroundColor3 = face
	self.Depth.BackgroundColor3 = Theme.darker(if self.enabled then self.color else Theme.Disabled, 0.42)
	self.faceStroke.Color = Theme.Ink
	if self.Label then
		self.Label.TextColor3 = if self.enabled then self.textColor else Theme.TextMuted
		self.labelStroke.Color = if self.enabled then Theme.inkFor(self.color) else Theme.Ink
	end
	if self.dim then
		self.dim.Visible = not self.enabled
	end
	self.ring.Enabled = self.selected
end

function Button:_press(down)
	if self.pressed == down then
		return
	end
	self.pressed = down
	local d = self.depth
	if down then
		UIKit.tween(self.Face, 0.06, { Position = UDim2.fromOffset(0, d - 1) })
		UIKit.tween(self.scale, 0.06, { Scale = 0.97 })
	else
		UIKit.tween(self.Face, Theme.Motion.Fast, { Position = UDim2.new() }, Enum.EasingStyle.Back)
		UIKit.tween(self.scale, Theme.Motion.Fast, { Scale = if self.hover and inputMode ~= "Touch" then 1.03 else 1 }, Enum.EasingStyle.Back)
	end
end

function Button:_hover(on)
	if inputMode == "Touch" then
		on = false
	end
	if self.hover == on then
		return
	end
	self.hover = on
	self:_refresh()
	if not self.pressed then
		UIKit.tween(self.scale, Theme.Motion.Fast, { Scale = if on and self.enabled then 1.03 else 1 })
	end
	if on and self.tooltipText then
		UIKit.showTooltip(self.Instance, self.tooltipText)
	elseif not on and self.tooltipText then
		UIKit.hideTooltip(self.Instance)
	end
end

function Button:SetText(text)
	if self.busy then
		-- shown again when the busy state ends
		self.idleText = text
	elseif self.Label then
		self.Label.Text = text
	end
	return self
end

-- swap the icon (nil hides it); text re-flows around it
function Button:SetIcon(kind, color)
	if self.iconKind == kind and self.iconColor == color then
		return self
	end
	self.iconKind = kind
	self.iconColor = color
	if self.Icon then
		self.Icon:Destroy()
		self.Icon = nil
	end
	if kind then
		local icon = UIKit.icon(self.Face, kind, UDim2.new(0.62, 0, 0.62, 0), UDim2.fromScale(0.5, 0.5), {
			anchor = Vector2.new(0.5, 0.5),
			z = self.contentZ,
			color = color,
		})
		icon.Name = "Icon"
		self.Icon = icon
	end
	self._layout()
	return self
end

function Button:SetColor(color)
	self.color = Theme.color(color)
	self:_refresh()
	return self
end

-- disabled buttons stay clickable so they can explain themselves (reason -> toast)
function Button:SetEnabled(enabled, reason)
	self.enabled = enabled ~= false
	self.reason = reason
	self.Instance:SetAttribute("Disabled", not self.enabled)
	self:_refresh()
	return self
end

function Button:SetSelected(selected)
	self.selected = selected == true
	self:_refresh()
	return self
end

function Button:SetBusy(busy)
	self.busy = busy == true
	if self.Label then
		if busy then
			self.idleText = self.Label.Text
			self.Label.Text = "..."
		elseif self.idleText then
			self.Label.Text = self.idleText
			self.idleText = nil
		end
	end
	return self
end

function Button:SetTooltip(text)
	self.tooltipText = text
	return self
end

function Button:OnClick(fn)
	self.onClick = fn
	return self
end

function Button:Destroy()
	self.Instance:Destroy()
end

-- UIKit.Button(parent, text, props) -> Button
-- props: color, size (UDim2), pos, anchor, order, z, name, icon, iconColor, iconOnly, font,
--        textColor, max (text size cap), radius, depth, shine, sound (false = silent),
--        onClick(button), reason (disabled reason), tooltip, enabled, selectable, cooldown
function UIKit.Button(parent, text, props)
	props = props or {}
	local color = Theme.color(props.color or "Green")
	local z = props.z or 1
	local radius = props.radius or Theme.Radius.L
	local size = props.size or UDim2.fromOffset(200, 56)
	local h = size.Y.Offset
	local depth = props.depth or (if h > 0 and h < 44 then Theme.Depth.ButtonSmall else Theme.Depth.Button)
	local rootBtn = create("TextButton", {
		Name = props.name or "Button",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = size,
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = z,
		Selectable = props.selectable ~= false,
		SelectionImageObject = selectionRing,
		Parent = parent,
	})
	local scale = create("UIScale", { Name = "HoverScale", Parent = rootBtn })
	-- selected ring
	local ringHolder = create("Frame", {
		Name = "Ring",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 8, 1, 8),
		Position = UDim2.fromOffset(-4, -4),
		ZIndex = z,
		Parent = rootBtn,
	})
	UIKit.corner(ringHolder, if radius == "full" then "full" else radius + 4)
	local ring = create("UIStroke", { Thickness = 3, Color = Theme.Selected, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Enabled = false, Parent = ringHolder })
	local depthFrame = create("Frame", {
		Name = "Depth",
		BackgroundColor3 = Theme.darker(color, 0.42),
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -depth),
		Position = UDim2.fromOffset(0, depth),
		ZIndex = z,
		Parent = rootBtn,
	})
	UIKit.corner(depthFrame, radius)
	UIKit.stroke(depthFrame, Theme.Stroke.Base, Theme.Ink, true)
	local face = create("Frame", {
		Name = "Face",
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 1, -depth),
		ZIndex = z + 1,
		ClipsDescendants = false,
		Parent = rootBtn,
	})
	UIKit.corner(face, radius)
	local faceStroke = UIKit.stroke(face, Theme.Stroke.Base, Theme.Ink, true)
	UIKit.shade(face, 0.16)
	-- gloss
	local gloss = create("Frame", {
		Name = "Gloss",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.8,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 3),
		Size = UDim2.new(1, -10, 0.36, 0),
		ZIndex = z + 2,
		Parent = face,
	})
	UIKit.corner(gloss, if radius == "full" then "full" else math.max(4, radius - 4))

	local b = setmetatable({
		Instance = rootBtn,
		Face = face,
		Depth = depthFrame,
		color = color,
		textColor = props.textColor or Theme.Text,
		enabled = true,
		selected = false,
		hover = false,
		pressed = false,
		depth = depth,
		scale = scale,
		ring = ring,
		faceStroke = faceStroke,
		onClick = props.onClick,
		reason = props.reason,
		tooltipText = props.tooltip,
		lastActivated = 0,
		cooldown = props.cooldown or 0.18,
		sound = props.sound,
	}, Button)

	local contentZ = z + 3
	b.contentZ = contentZ
	b.iconKind = props.icon
	b.iconColor = props.iconColor
	if props.icon then
		local icon = UIKit.icon(face, props.icon, UDim2.new(0.62, 0, 0.62, 0), UDim2.fromScale(0.5, 0.5), {
			anchor = Vector2.new(0.5, 0.5),
			z = contentZ,
			color = props.iconColor,
		})
		icon.Name = "Icon"
		b.Icon = icon
	end
	local label = UIKit.label(face, text or "", {
		name = "Label",
		font = props.font or Theme.Font.Display,
		size = UDim2.new(1, -16, 0.62, 0),
		pos = UDim2.new(0.5, 0, 0.5, 0),
		anchor = Vector2.new(0.5, 0.5),
		color = b.textColor,
		max = props.max or (if h > 0 then math.floor(h * 0.46) else Theme.Type.Label),
		z = contentZ + 2,
		stroke = 2.5,
		strokeColor = Theme.inkFor(color),
		rich = props.rich,
	})
	b.Label = label
	b.labelStroke = label:FindFirstChildOfClass("UIStroke")
	-- icon only: centred and a bit bigger; icon + text: icon left, text fills the rest
	function b._layout()
		local hasText = label.Text ~= ""
		label.Visible = hasText
		if not b.Icon then
			return
		end
		if hasText then
			local fh = face.AbsoluteSize.Y / UIKit.scale()
			local iconW = (if fh > 0 then fh else (if h > 0 then h - depth else 48)) * 0.62
			b.Icon.Size = UDim2.new(0.62, 0, 0.62, 0)
			b.Icon.AnchorPoint = Vector2.new(0, 0.5)
			b.Icon.Position = UDim2.new(0, 10, 0.5, 0)
			label.AnchorPoint = Vector2.new(0, 0.5)
			label.Position = UDim2.new(0, iconW + 16, 0.5, 0)
			label.Size = UDim2.new(1, -(iconW + 28), 0.62, 0)
		else
			b.Icon.Size = UDim2.new(0.66, 0, 0.66, 0)
			b.Icon.AnchorPoint = Vector2.new(0.5, 0.5)
			b.Icon.Position = UDim2.fromScale(0.5, 0.5)
		end
	end
	face:GetPropertyChangedSignal("AbsoluteSize"):Connect(b._layout)
	label:GetPropertyChangedSignal("Text"):Connect(b._layout)
	b._layout()
	-- dim overlay for the disabled state (between icon and label)
	b.dim = create("Frame", {
		Name = "Dim",
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = contentZ + 1,
		Parent = face,
	})
	UIKit.corner(b.dim, radius)

	if props.shine then
		local shine = create("Frame", {
			Name = "Shine",
			BackgroundColor3 = Color3.new(1, 1, 1),
			BackgroundTransparency = 0.45,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			ZIndex = contentZ,
			Parent = face,
		})
		UIKit.corner(shine, radius)
		local g = create("UIGradient", {
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.4, 1),
				NumberSequenceKeypoint.new(0.5, 0.25),
				NumberSequenceKeypoint.new(0.6, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Rotation = 20,
			Offset = Vector2.new(-1, 0),
			Parent = shine,
		})
		table.insert(shines, { gradient = g, button = b })
	end

	rootBtn.MouseEnter:Connect(function()
		b:_hover(true)
	end)
	rootBtn.MouseLeave:Connect(function()
		b:_hover(false)
		b:_press(false)
	end)
	rootBtn.SelectionGained:Connect(function()
		b.hover = true
		b:_refresh()
		UIKit.tween(scale, Theme.Motion.Fast, { Scale = 1.04 })
	end)
	rootBtn.SelectionLost:Connect(function()
		b.hover = false
		b:_refresh()
		UIKit.tween(scale, Theme.Motion.Fast, { Scale = 1 })
	end)
	rootBtn.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			b:_press(true)
		end
	end)
	rootBtn.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			b:_press(false)
			if input.UserInputType == Enum.UserInputType.Touch then
				b:_hover(false)
			end
		end
	end)
	rootBtn.Activated:Connect(function()
		local now = os.clock()
		if now - b.lastActivated < b.cooldown then
			return
		end
		b.lastActivated = now
		if not b.pressed then
			-- gamepad / keyboard activation: play the press so every input gets feedback
			b:_press(true)
			task.delay(0.07, function()
				b:_press(false)
			end)
		end
		if not b.enabled or b.busy then
			if not b.busy then
				UIKit.deny(rootBtn)
				if b.reason then
					UIKit.toast(b.reason, "Red", "lock")
				end
			end
			return
		end
		if b.sound ~= false then
			UIKit.click()
		end
		if b.onClick then
			b.onClick(b)
		end
	end)
	-- legacy callers toggle the "Disabled" attribute directly
	rootBtn:GetAttributeChangedSignal("Disabled"):Connect(function()
		local disabled = rootBtn:GetAttribute("Disabled") == true
		if b.enabled == disabled then
			b.enabled = not disabled
			b:_refresh()
		end
	end)
	buttons[rootBtn] = b
	if props.enabled == false then
		b:SetEnabled(false, props.reason)
	end
	b:_refresh()
	return b
end

function UIKit.getButton(inst)
	return buttons[inst]
end

-- legacy signature: UIKit.button(parent, text, color, size, pos, onClick, props) -> root, label
function UIKit.button(parent, text, colorName, size, pos, onClick, props)
	props = table.clone(props or {})
	props.color = colorName
	props.size = size
	props.pos = pos
	props.max = props.max or props.maxText
	if onClick then
		props.onClick = function(b)
			onClick(b.Instance)
		end
	end
	local b = UIKit.Button(parent, text, props)
	return b.Instance, b.Label, b
end

function UIKit.setButton(btn, text, colorName, disabled)
	local b = buttons[btn]
	if not b then
		return
	end
	if text then
		b:SetText(text)
	end
	b.color = Theme.color(colorName)
	if b.labelStroke then
		b.labelStroke.Color = Theme.inkFor(b.color)
	end
	b:SetEnabled(disabled ~= true, b.reason)
end

-- round icon-only button (close, music, invite...)
function UIKit.iconButton(parent, icon, color, sizePx, pos, onClick, props)
	props = table.clone(props or {})
	props.color = color
	props.icon = icon
	props.size = UDim2.fromOffset(sizePx, sizePx)
	props.pos = pos
	props.radius = "full"
	props.depth = props.depth or (if sizePx < 48 then 3 else 4)
	props.iconColor = props.iconColor
	if onClick then
		props.onClick = function(b)
			onClick(b.Instance)
		end
	end
	return UIKit.Button(parent, "", props)
end

----------------------------------------------------------------------
-- badge (red count / "!" on a corner)
----------------------------------------------------------------------
function UIKit.badge(parent, props)
	props = props or {}
	local b = create("Frame", {
		Name = "Badge",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = props.pos or UDim2.new(1, -6, 0, 6),
		Size = UDim2.fromOffset(props.size or 26, props.size or 26),
		BackgroundColor3 = props.color or Theme.Danger,
		Visible = false,
		ZIndex = props.z or 30,
		Parent = parent,
	})
	UIKit.corner(b, "full")
	UIKit.stroke(b, 2.5, Theme.Text, true)
	UIKit.label(b, "!", { name = "Label", font = Theme.Font.Display, size = UDim2.new(1, -6, 1, -6), pos = UDim2.fromScale(0.5, 0.52), anchor = Vector2.new(0.5, 0.5), z = (props.z or 30) + 1, max = 18 })
	return b
end

function UIKit.setBadge(b, value)
	local show = value ~= nil and value ~= false and value ~= 0
	if show and not b.Visible then
		UIKit.punch(b, 1.6, 0.4)
	end
	b.Visible = show
	if show then
		b.Label.Text = if typeof(value) == "number" then (if value > 9 then "9+" else tostring(value)) else "!"
	end
end

----------------------------------------------------------------------
-- progress bar with a trailing "ghost" (damage) fill
----------------------------------------------------------------------
-- props: size, pos, anchor, color, text, radius, z, name, maxText, strokeSize, strokeColor, track
function UIKit.bar(parent, props)
	local z = props.z or 1
	local radius = props.radius or 10
	local back = create("Frame", {
		Name = props.name or "Bar",
		AnchorPoint = props.anchor or Vector2.zero,
		Position = props.pos or UDim2.new(),
		Size = props.size,
		BackgroundColor3 = props.track or Theme.Base,
		ZIndex = z,
		LayoutOrder = props.order or 0,
		Parent = parent,
	})
	UIKit.corner(back, radius)
	UIKit.stroke(back, props.strokeSize or Theme.Stroke.Base, props.strokeColor or Theme.Ink, true)
	local ghost = create("Frame", { Name = "Ghost", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = z + 1, Parent = back })
	UIKit.corner(ghost, radius)
	local fill = create("Frame", { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = props.color or Theme.Accent.Pink, BorderSizePixel = 0, ZIndex = z + 2, Parent = back })
	UIKit.corner(fill, radius)
	UIKit.shade(fill, 0.25)
	-- top highlight
	local hl = create("Frame", {
		Name = "Highlight",
		BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.72,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 4, 0, 2),
		Size = UDim2.new(1, -8, 0.3, 0),
		ZIndex = z + 3,
		Parent = fill,
	})
	UIKit.corner(hl, radius)
	local label = UIKit.text(back, props.text or "", {
		size = UDim2.new(1, -16, 0.78, 0),
		pos = UDim2.new(0, 8, 0.11, 0),
		z = z + 4,
		maxSize = props.maxText or 20,
		strokeSize = 2,
	})
	local bar = { back = back, fill = fill, ghost = ghost, label = label, value = 1 }
	function bar.set(frac, instant)
		frac = math.clamp(frac, 0, 1)
		local old = bar.value
		if frac == old and not instant then
			return
		end
		bar.value = frac
		if instant then
			fill.Size = UDim2.fromScale(frac, 1)
			ghost.Size = UDim2.fromScale(frac, 1)
			return
		end
		UIKit.tween(fill, 0.18, { Size = UDim2.fromScale(frac, 1) })
		if frac < old then
			task.delay(0.35, function()
				if bar.value == frac then
					UIKit.tween(ghost, 0.4, { Size = UDim2.fromScale(frac, 1) })
				end
			end)
		else
			ghost.Size = UDim2.fromScale(frac, 1)
		end
	end
	function bar.setColor(c)
		fill.BackgroundColor3 = c
	end
	return bar
end

----------------------------------------------------------------------
-- cards + chips
----------------------------------------------------------------------
-- props: size, pos, anchor, order, color, accent (stroke colour), radius, z, name, strokeSize
function UIKit.card(parent, props)
	props = props or {}
	local f = create("Frame", {
		Name = props.name or "Card",
		BackgroundColor3 = props.color or Theme.Raised,
		Size = props.size or UDim2.fromScale(1, 1),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = props.z or 1,
		Parent = parent,
	})
	UIKit.corner(f, props.radius or Theme.Radius.L)
	UIKit.stroke(f, props.strokeSize or Theme.Stroke.Base, props.accent or Theme.Ink, true)
	UIKit.shade(f, 0.12)
	return f
end

-- small rounded pill: [icon] text
-- props: color (text tint), iconColor, bg, bgTransparency, size, pos, anchor, order, z, max, name,
--        font, stroke (false = none), strokeColor, padRight (space kept free on the right), alignX
function UIKit.chip(parent, icon, text, props)
	props = props or {}
	local z = props.z or 1
	local padRight = props.padRight or 0
	local chip = create("Frame", {
		Name = props.name or "Chip",
		BackgroundColor3 = props.bg or Theme.Base,
		BackgroundTransparency = props.bgTransparency or 0,
		Size = props.size or UDim2.fromOffset(110, 30),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = z,
		Parent = parent,
	})
	UIKit.corner(chip, "full")
	if props.stroke ~= false then
		UIKit.stroke(chip, Theme.Stroke.Thin, props.strokeColor or Theme.Ink, true)
	end
	if icon then
		UIKit.icon(chip, icon, UDim2.new(0.72, 0, 0.72, 0), UDim2.new(0, 6, 0.5, 0), { anchor = Vector2.new(0, 0.5), z = z + 1, color = props.iconColor })
	end
	local label = UIKit.label(chip, text or "", {
		name = "Label",
		font = props.font or Theme.Font.Heading,
		color = props.color or Theme.Text,
		size = UDim2.new(1, -(18 + padRight), 0.66, 0),
		pos = UDim2.new(1, -(8 + padRight), 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		alignX = props.alignX or (if icon then "Right" else "Center"),
		max = props.max or 18,
		z = z + 1,
	})
	if icon then
		-- leave room for the icon (its width tracks the chip height)
		local function fit()
			local hgt = chip.AbsoluteSize.Y / UIKit.scale()
			label.Size = UDim2.new(1, -(hgt * 0.72 + 14 + 8 + padRight), 0.66, 0)
		end
		chip:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		fit()
	end
	return chip, label
end

-- small key badge: the keyboard key ("Q"), the gamepad glyph, or `touchText` on touch (hidden if
-- none); follows the current input mode by itself. Returns cap, setKeys({ key, pad, touchText }).
-- props: key (KeyCode), pad (KeyCode), touchText, size, pos, anchor, z, name, bg, strokeColor, color, max
function UIKit.keyCap(parent, props)
	props = table.clone(props)
	local z = props.z or 5
	local cap = create("Frame", {
		Name = props.name or "Key",
		AnchorPoint = props.anchor or Vector2.new(0.5, 0.5),
		Position = props.pos or UDim2.new(),
		Size = props.size or UDim2.fromOffset(30, 26),
		BackgroundColor3 = props.bg or Theme.Ink,
		ZIndex = z,
		Parent = parent,
	})
	UIKit.corner(cap, Theme.Radius.S)
	UIKit.stroke(cap, 2, props.strokeColor or Theme.Text, true)
	local label = UIKit.label(cap, "", {
		name = "Label",
		font = Theme.Font.Display,
		size = UDim2.fromScale(0.8, 0.8),
		pos = UDim2.fromScale(0.5, 0.5),
		anchor = Vector2.new(0.5, 0.5),
		max = props.max or 18,
		z = z + 1,
		stroke = 0,
		color = props.color,
	})
	local glyph = create("ImageLabel", {
		Name = "Glyph",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(0.86, 0.9),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		ZIndex = z + 1,
		Visible = false,
		Parent = cap,
	})
	local function refresh()
		local image = ""
		if inputMode == "Gamepad" and props.pad then
			local ok, img = pcall(UserInputService.GetImageForKeyCode, UserInputService, props.pad)
			image = if ok and typeof(img) == "string" then img else ""
		end
		glyph.Image = image
		glyph.Visible = image ~= ""
		if image ~= "" then
			label.Text = ""
			cap.Visible = true
		elseif inputMode == "Touch" then
			label.Text = props.touchText or ""
			cap.Visible = props.touchText ~= nil
		elseif inputMode == "Gamepad" and props.pad then
			-- no glyph image available: fall back to the button's name ("X")
			label.Text = string.gsub(props.pad.Name, "^Button", "")
			cap.Visible = true
		else
			label.Text = if props.key then props.key.Name else (props.touchText or "")
			cap.Visible = label.Text ~= ""
		end
	end
	local conn = UIKit.InputModeChanged:Connect(function()
		if cap.Parent then
			refresh()
		end
	end)
	cap.Destroying:Connect(function()
		conn:Disconnect()
	end)
	refresh()
	return cap, function(keys)
		props.key, props.pad, props.touchText = keys.key, keys.pad, keys.touchText
		refresh()
	end
end

----------------------------------------------------------------------
-- tabs (segmented control)
----------------------------------------------------------------------
-- UIKit.tabs(parent, items, { size, pos, accent, onChange(id), z }) -> { Instance, select, selected, setBadge }
-- items: { { id = "Weapons", text = "WEAPONS", icon = "sword" }, ... }
function UIKit.tabs(parent, items, props)
	props = props or {}
	local z = props.z or 1
	local accent = Theme.color(props.accent or "Pink")
	local bar = create("Frame", {
		Name = "Tabs",
		BackgroundColor3 = Theme.Base,
		Size = props.size or UDim2.new(1, 0, 0, 48),
		Position = props.pos or UDim2.new(),
		ZIndex = z,
		Parent = parent,
	})
	UIKit.corner(bar, Theme.Radius.L)
	UIKit.stroke(bar, Theme.Stroke.Thin, Theme.Ink, true)
	UIKit.padding(bar, 4)
	UIKit.list(bar, { horizontal = true, gap = 4 })
	local obj = { Instance = bar, selected = nil, buttons = {}, badges = {}, order = {} } :: any
	local n = #items
	for i, item in items do
		local tab = create("TextButton", {
			Name = "Tab_" .. item.id,
			Text = "",
			AutoButtonColor = false,
			BackgroundColor3 = accent,
			BackgroundTransparency = 1,
			Size = UDim2.new(1 / n, -4 * (n - 1) / n, 1, 0),
			LayoutOrder = i,
			ZIndex = z + 1,
			SelectionImageObject = selectionRing,
			Parent = bar,
		})
		UIKit.corner(tab, Theme.Radius.M)
		local st = UIKit.stroke(tab, Theme.Stroke.Thin, Theme.Ink, true)
		st.Enabled = false
		local content = create("Frame", { Name = "Content", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = z + 2, Parent = tab })
		UIKit.list(content, { horizontal = true, gap = 6, alignX = "Center", alignY = "Center" })
		if item.icon then
			-- the icon sits in a small dark well so it reads on any accent (a yellow crown on a
			-- yellow selected tab would vanish)
			local well = create("Frame", { Name = "IconWell", BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.2, Size = UDim2.fromOffset(28, 28), LayoutOrder = 1, ZIndex = z + 3, Parent = content })
			UIKit.corner(well, "full")
			UIKit.icon(well, item.icon, UDim2.fromScale(0.74, 0.74), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = z + 4 })
		end
		local label = UIKit.label(content, item.text, {
			name = "Label",
			font = Theme.Font.Display,
			size = UDim2.new(if item.icon then 0.7 else 0.92, 0, 0.56, 0),
			order = 2,
			color = Theme.TextMuted,
			max = props.max or 20,
			z = z + 3,
		})
		local badge = UIKit.badge(tab, { pos = UDim2.new(1, -8, 0, 8), size = 22, z = z + 6 })
		obj.badges[item.id] = badge
		obj.buttons[item.id] = { tab = tab, label = label, stroke = st }
		obj.order[i] = item.id
		tab.MouseEnter:Connect(function()
			if obj.selected ~= item.id and inputMode ~= "Touch" then
				tab.BackgroundColor3 = Theme.Lifted
				tab.BackgroundTransparency = 0
			end
		end)
		tab.MouseLeave:Connect(function()
			if obj.selected ~= item.id then
				tab.BackgroundTransparency = 1
			end
		end)
		tab.Activated:Connect(function()
			if obj.selected ~= item.id then
				UIKit.click()
				obj.select(item.id)
			end
		end)
	end
	function obj.select(id, silent)
		obj.selected = id
		for tid, refs in obj.buttons do
			local on = tid == id
			refs.tab.BackgroundColor3 = if on then accent else Theme.Lifted
			refs.tab.BackgroundTransparency = if on then 0 else 1
			refs.label.TextColor3 = if on then Theme.Text else Theme.TextMuted
			refs.stroke.Enabled = on
			local ls = refs.label:FindFirstChildOfClass("UIStroke")
			if on and not ls then
				UIKit.stroke(refs.label, 2, Theme.inkFor(accent))
			elseif ls then
				ls.Enabled = on
				ls.Color = Theme.inkFor(accent)
			end
		end
		if not silent and props.onChange then
			props.onChange(id)
		end
	end
	function obj.step(dir)
		local i = table.find(obj.order, obj.selected) or 1
		local nextId = obj.order[((i - 1 + dir) % #obj.order) + 1]
		if nextId ~= obj.selected then
			UIKit.click()
			obj.select(nextId)
		end
	end
	function obj.setBadge(id, value)
		local b = obj.badges[id]
		if b then
			UIKit.setBadge(b, value)
		end
	end
	return obj
end

----------------------------------------------------------------------
-- slider + toggle (settings)
----------------------------------------------------------------------
-- UIKit.slider(parent, { size, pos, anchor, order, z, value, min, max, step, color, format, onChange })
function UIKit.slider(parent, props)
	local z = props.z or 1
	local minV, maxV = props.min or 0, props.max or 1
	local step = props.step or 0.05
	local color = Theme.color(props.color or "Pink")
	local holder = create("Frame", {
		Name = props.name or "Slider",
		BackgroundTransparency = 1,
		Size = props.size or UDim2.fromOffset(260, 36),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = z,
		Parent = parent,
	})
	local track = create("TextButton", {
		Name = "Track",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundColor3 = Theme.Base,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(1, -64, 0, 14),
		ZIndex = z,
		Parent = holder,
	})
	UIKit.corner(track, "full")
	UIKit.stroke(track, Theme.Stroke.Thin, Theme.Ink, true)
	local fill = create("Frame", { Name = "Fill", BackgroundColor3 = color, BorderSizePixel = 0, Size = UDim2.fromScale(0.5, 1), ZIndex = z + 1, Parent = track })
	UIKit.corner(fill, "full")
	local knob = create("TextButton", {
		Name = "Knob",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Theme.Text,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(28, 28),
		ZIndex = z + 3,
		SelectionImageObject = selectionRing,
		Parent = track,
	})
	UIKit.corner(knob, "full")
	UIKit.stroke(knob, Theme.Stroke.Base, Theme.Ink, true)
	knob.NextSelectionLeft = knob
	knob.NextSelectionRight = knob
	local valueLabel = UIKit.label(holder, "", {
		font = Theme.Font.Display,
		size = UDim2.fromOffset(56, 28),
		pos = UDim2.new(1, 0, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		alignX = "Right",
		max = 20,
		z = z,
	})
	local obj = { Instance = holder, value = props.value or minV }
	local format = props.format or function(v)
		return `{math.floor(v * 100 + 0.5)}%`
	end
	local function render()
		local a = (obj.value - minV) / math.max(maxV - minV, 1e-6)
		fill.Size = UDim2.fromScale(a, 1)
		knob.Position = UDim2.fromScale(a, 0.5)
		valueLabel.Text = format(obj.value)
	end
	function obj.set(v, fire)
		v = math.clamp(math.floor((v - minV) / step + 0.5) * step + minV, minV, maxV)
		if math.abs(v - obj.value) < 1e-6 then
			render()
			return
		end
		obj.value = v
		render()
		if fire and props.onChange then
			props.onChange(v)
		end
	end
	local dragging = false
	local function fromX(x)
		local a = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		obj.set(minV + a * (maxV - minV), true)
	end
	local function begin(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			fromX(input.Position.X)
			UIKit.tween(knob, Theme.Motion.Fast, { Size = UDim2.fromOffset(32, 32) })
		end
	end
	track.InputBegan:Connect(begin)
	knob.InputBegan:Connect(begin)
	local conns = {}
	table.insert(conns, UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			fromX(input.Position.X)
		end
	end))
	table.insert(conns, UserInputService.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			UIKit.tween(knob, Theme.Motion.Fast, { Size = UDim2.fromOffset(28, 28) })
			UIKit.click()
		end
	end))
	-- gamepad: d-pad left / right while the knob is selected
	table.insert(conns, UserInputService.InputBegan:Connect(function(input)
		if GuiService.SelectedObject ~= knob then
			return
		end
		if input.KeyCode == Enum.KeyCode.DPadLeft then
			obj.set(obj.value - step, true)
			UIKit.click()
		elseif input.KeyCode == Enum.KeyCode.DPadRight then
			obj.set(obj.value + step, true)
			UIKit.click()
		end
	end))
	holder.Destroying:Connect(function()
		for _, c in conns do
			c:Disconnect()
		end
	end)
	render()
	return obj
end

-- UIKit.switch(parent, { size, pos, anchor, order, z, value, color, onChange })
function UIKit.switch(parent, props)
	local z = props.z or 1
	local color = Theme.color(props.color or "Green")
	local btn = create("TextButton", {
		Name = props.name or "Toggle",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Theme.Base,
		Size = props.size or UDim2.fromOffset(72, 38),
		Position = props.pos or UDim2.new(),
		AnchorPoint = props.anchor or Vector2.zero,
		LayoutOrder = props.order or 0,
		ZIndex = z,
		SelectionImageObject = selectionRing,
		Parent = parent,
	})
	UIKit.corner(btn, "full")
	UIKit.stroke(btn, Theme.Stroke.Base, Theme.Ink, true)
	local knob = create("Frame", {
		Name = "Knob",
		BackgroundColor3 = Theme.Text,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 4, 0.5, 0),
		Size = UDim2.new(0, 30, 1, -8),
		ZIndex = z + 1,
		Parent = btn,
	})
	UIKit.corner(knob, "full")
	UIKit.stroke(knob, Theme.Stroke.Thin, Theme.Ink, true)
	local obj = { Instance = btn, value = props.value == true }
	local function render(animate)
		local goalPos = if obj.value then UDim2.new(1, -34, 0.5, 0) else UDim2.new(0, 4, 0.5, 0)
		local goalColor = if obj.value then color else Theme.Base
		if animate then
			UIKit.tween(knob, Theme.Motion.Fast, { Position = goalPos }, Enum.EasingStyle.Back)
			UIKit.tween(btn, Theme.Motion.Fast, { BackgroundColor3 = goalColor })
		else
			knob.Position = goalPos
			btn.BackgroundColor3 = goalColor
		end
	end
	function obj.set(on, fire)
		on = on == true
		if obj.value == on then
			return
		end
		obj.value = on
		render(true)
		if fire and props.onChange then
			props.onChange(on)
		end
	end
	btn.Activated:Connect(function()
		UIKit.click()
		obj.set(not obj.value, true)
	end)
	render(false)
	return obj
end

----------------------------------------------------------------------
-- tooltip (mouse only)
----------------------------------------------------------------------
local tooltip, tooltipLabel, tooltipOwner
local function ensureTooltip()
	if tooltip then
		return
	end
	local _, r = UIKit.screen()
	tooltip = create("Frame", {
		Name = "Tooltip",
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.04,
		AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.fromOffset(0, 0),
		Visible = false,
		ZIndex = Theme.Layer.Tooltip,
		Parent = r,
	})
	UIKit.corner(tooltip, Theme.Radius.M)
	UIKit.stroke(tooltip, Theme.Stroke.Thin, Theme.Line, true)
	UIKit.padding(tooltip, 0, { x = 12, y = 8 })
	create("UISizeConstraint", { MaxSize = Vector2.new(320, 400), Parent = tooltip })
	tooltipLabel = create("TextLabel", {
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.fromOffset(0, 0),
		Font = Theme.Font.Body,
		TextSize = 17,
		TextColor3 = Theme.Text,
		TextWrapped = true,
		RichText = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = Theme.Layer.Tooltip + 1,
		Parent = tooltip,
	})
	create("UISizeConstraint", { MaxSize = Vector2.new(296, 400), Parent = tooltipLabel })
end

local function placeTooltip()
	if not tooltip or not tooltip.Visible then
		return
	end
	local p = UIKit.screenToRoot(UserInputService:GetMouseLocation() - Vector2.new(0, GuiService:GetGuiInset().Y))
	local canvas = UIKit.canvas()
	local size = tooltip.AbsoluteSize / UIKit.scale()
	local x = math.clamp(p.X + 18, 8, canvas.X - size.X - 8)
	local y = math.clamp(p.Y + 20, 8, canvas.Y - size.Y - 8)
	tooltip.Position = UDim2.fromOffset(x, y)
end

function UIKit.showTooltip(owner, text)
	if inputMode ~= "Mouse" then
		return
	end
	ensureTooltip()
	tooltipOwner = owner
	local t = if type(text) == "function" then text() else text
	if not t or t == "" then
		return
	end
	tooltipLabel.Text = t
	tooltip.Visible = true
	placeTooltip()
end

function UIKit.hideTooltip(owner)
	if tooltip and (owner == nil or owner == tooltipOwner) then
		tooltip.Visible = false
		tooltipOwner = nil
	end
end

-- attach a tooltip to any GuiObject
function UIKit.tooltip(gui, text)
	gui.MouseEnter:Connect(function()
		UIKit.showTooltip(gui, text)
	end)
	gui.MouseLeave:Connect(function()
		UIKit.hideTooltip(gui)
	end)
	gui.AncestryChanged:Connect(function()
		if not gui:IsDescendantOf(game) then
			UIKit.hideTooltip(gui)
		end
	end)
end

UserInputService.InputChanged:Connect(function(input)
	if tooltip and tooltip.Visible and input.UserInputType == Enum.UserInputType.MouseMovement then
		if tooltipOwner and not (tooltipOwner.Parent and tooltipOwner.Visible) then
			UIKit.hideTooltip()
			return
		end
		placeTooltip()
	end
end)

----------------------------------------------------------------------
-- currency (bound to the player's live balance)
----------------------------------------------------------------------
local currencyLabels = {} -- { label, kind, last }
UIKit.balance = { coins = 0, gems = 0 }

function UIKit.setBalance(coins, gems)
	UIKit.balance.coins = coins or 0
	UIKit.balance.gems = gems or 0
	for i = #currencyLabels, 1, -1 do
		local e = currencyLabels[i]
		if not e.label.Parent then
			table.remove(currencyLabels, i)
		else
			local v = UIKit.balance[e.kind]
			if e.last ~= v then
				if e.last and e.label.Visible then
					UIKit.countUp(e.label, e.last, v, 0.45, Util.formatNumber)
				else
					e.label.Text = Util.formatNumber(v)
				end
				e.last = v
			end
		end
	end
end

-- a coin / gem chip that tracks the balance by itself
function UIKit.currency(parent, kind, props)
	props = props or {}
	local icon = if kind == "gems" then "gem" else "coin"
	local color = if kind == "gems" then Theme.Gem else Theme.Coin
	props.color = props.color or color
	props.font = Theme.Font.Display
	props.size = props.size or UDim2.fromOffset(136, 36)
	props.alignX = props.alignX or "Left"
	local chip, label = UIKit.chip(parent, icon, Util.formatNumber(UIKit.balance[kind] or 0), props)
	table.insert(currencyLabels, { label = label, kind = kind, last = UIKit.balance[kind] })
	return chip, label
end

-- "Need 1,250 more coins" style reasons for price buttons
function UIKit.shortfall(kind, price)
	local have = UIKit.balance[kind] or 0
	if have >= price then
		return nil
	end
	return `Need {Util.formatNumber(price - have)} more {kind}`
end

----------------------------------------------------------------------
-- keyed list sync: reuse children by key instead of rebuilding everything
----------------------------------------------------------------------
-- UIKit.sync(container, items, key(item, i), build(item, i) -> GuiObject, update(inst, item, i))
function UIKit.sync(container, items, keyOf, build, update)
	local existing = {}
	for _, c in container:GetChildren() do
		local k = c:GetAttribute("SyncKey")
		if k ~= nil then
			existing[k] = c
		end
	end
	local seen = {}
	for i, item in items do
		local key = tostring(keyOf(item, i))
		local inst = existing[key]
		if not inst then
			inst = build(item, i)
			inst:SetAttribute("SyncKey", key)
			inst.Parent = container
		end
		inst.LayoutOrder = i
		if update then
			update(inst, item, i)
		end
		seen[key] = true
	end
	for k, c in existing do
		if not seen[k] then
			c:Destroy()
		end
	end
end

----------------------------------------------------------------------
-- modal panels
----------------------------------------------------------------------
local panels = {} -- holder -> panel object
local openStack = {} -- holders, most recent last
local backdrop, blur
UIKit.PanelChanged = Util.Signal() -- (holder, isOpen)

local function topPanel()
	return openStack[#openStack]
end

local function refreshBackdrop()
	local open = #openStack > 0
	if open then
		local top = panels[topPanel()]
		backdrop.Visible = true
		backdrop.ZIndex = (if top and top.layer then top.layer else Theme.Layer.Panel) - 1
		UIKit.tween(backdrop, Theme.Motion.Base, { BackgroundTransparency = 0.42 })
		UIKit.tween(blur, Theme.Motion.Pop, { Size = 12 })
	else
		UIKit.tween(backdrop, 0.15, { BackgroundTransparency = 1 })
		UIKit.tween(blur, 0.2, { Size = 0 })
		task.delay(0.16, function()
			if #openStack == 0 then
				backdrop.Visible = false
			end
		end)
	end
end

local function removeFromStack(holder)
	local i = table.find(openStack, holder)
	if i then
		table.remove(openStack, i)
	end
end

local function bindBack()
	ContextActionService:BindActionAtPriority("PTB_PanelBack", function(_, state)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		local top = topPanel()
		local p = top and panels[top]
		if p and p.dismissable then
			UIKit.close(top)
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, 3000, Enum.KeyCode.ButtonB)
	ContextActionService:BindActionAtPriority("PTB_PanelTabs", function(_, state, input)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		local top = topPanel()
		local p = top and panels[top]
		if p and p.tabs then
			p.tabs.step(if input.KeyCode == Enum.KeyCode.ButtonL1 then -1 else 1)
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, 3000, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1)
end

local function unbindBack()
	ContextActionService:UnbindAction("PTB_PanelBack")
	ContextActionService:UnbindAction("PTB_PanelTabs")
end

local function ensureBackdrop()
	if backdrop then
		return
	end
	local _, r = UIKit.screen()
	backdrop = create("TextButton", {
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = Theme.Layer.Backdrop,
		Parent = r,
	})
	-- on phones panels reach up under the top bar, so the dim does too
	UIKit.onLayout(function()
		local extra = if compact then UIKit.topInset() else 0
		backdrop.Position = UDim2.fromOffset(0, -extra)
		backdrop.Size = UDim2.new(1, 0, 1, extra)
	end)
	backdrop.Activated:Connect(function()
		local top = topPanel()
		local p = top and panels[top]
		if p and p.dismissable then
			UIKit.close(top)
		end
	end)
	blur = Lighting:FindFirstChild("PanelBlur") or Instance.new("BlurEffect")
	blur.Name = "PanelBlur"
	blur.Size = 0
	blur.Parent = Lighting
end

local function focusFirst(holder)
	if inputMode ~= "Gamepad" then
		return
	end
	task.defer(function()
		if holder.Visible then
			GuiService:Select(holder)
		end
	end)
end

-- move gamepad focus to `gui` (no-op for mouse / touch)
function UIKit.focus(gui)
	if inputMode == "Gamepad" and gui then
		task.defer(function()
			if gui.Parent and gui.Visible then
				GuiService.SelectedObject = gui
			end
		end)
	end
end

-- UIKit.panel(name, title, size, props) -> holder, content, panel
-- props: icon, accent, subtitle, dismissable (default true), currency ({"coins","gems"}),
--        layer, onOpen, onClose, noClose
-- `holder` is what open/close/toggle take; `panel.frame` is the visible card.
function UIKit.panel(name, title, size, props)
	props = props or {}
	local _, r = UIKit.screen()
	ensureBackdrop()
	local accent = Theme.color(props.accent or "Pink")
	local layer = props.layer or Theme.Layer.Panel
	local holder = create("Frame", {
		Name = name,
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = size,
		Visible = false,
		ZIndex = layer,
		Parent = r,
	})
	local fit = create("UIScale", { Name = "Fit", Parent = holder })
	local pop = create("Frame", { Name = "Pop", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = layer, Parent = holder })
	local popScale = create("UIScale", { Name = "PopScale", Parent = pop })
	local shadow = create("Frame", {
		Name = "Shadow",
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.3,
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromOffset(0, Theme.Depth.Panel),
		ZIndex = layer,
		Parent = pop,
	})
	UIKit.corner(shadow, 26)
	local frame = create("Frame", {
		Name = "Panel",
		BackgroundColor3 = Theme.Surface,
		Size = UDim2.fromScale(1, 1),
		ZIndex = layer + 1,
		Parent = pop,
	})
	UIKit.corner(frame, 26)
	UIKit.stroke(frame, Theme.Stroke.Thick, Theme.Ink, true)
	create("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(196, 186, 224)),
		Parent = frame,
	})
	-- header band
	local header = create("Frame", {
		Name = "Header",
		BackgroundColor3 = accent,
		Size = UDim2.new(1, 0, 0, 72),
		ZIndex = layer + 2,
		Parent = frame,
	})
	UIKit.corner(header, 26)
	UIKit.shade(header, 0.22)
	local square = create("Frame", { -- square off the header's bottom corners
		Name = "Square",
		BackgroundColor3 = accent,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 1, -26),
		Size = UDim2.new(1, 0, 0, 26),
		ZIndex = layer + 2,
		Parent = header,
	})
	create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.fromRGB(214, 214, 214), Color3.fromRGB(199, 199, 204)), Parent = square })
	create("Frame", { -- ink rule under the header
		Name = "Rule",
		BackgroundColor3 = Theme.Ink,
		BorderSizePixel = 0,
		Position = UDim2.new(0, 0, 1, -2),
		Size = UDim2.new(1, 0, 0, 3),
		ZIndex = layer + 3,
		Parent = header,
	})
	local titleLeft = 26
	if props.icon then
		local sticker = create("Frame", {
			Name = "Sticker",
			BackgroundColor3 = Theme.Ink,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(40, 34),
			Size = UDim2.fromOffset(58, 58),
			Rotation = -8,
			ZIndex = layer + 4,
			Parent = frame,
		})
		UIKit.corner(sticker, "full")
		UIKit.stroke(sticker, Theme.Stroke.Base, Theme.lighter(accent, 0.3), true)
		UIKit.icon(sticker, props.icon, UDim2.fromScale(0.7, 0.7), UDim2.fromScale(0.5, 0.5), { anchor = Vector2.new(0.5, 0.5), z = layer + 5 })
		titleLeft = 82
	end
	local rightReserve = if props.noClose then 24 else 78
	local chips = nil
	if props.currency then
		chips = create("Frame", {
			Name = "Chips",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -rightReserve, 0, 34),
			Size = UDim2.fromOffset(#props.currency * 146, 36),
			ZIndex = layer + 4,
			Parent = frame,
		})
		UIKit.list(chips, { horizontal = true, gap = 10, alignX = "Right", alignY = "Center" })
		for i, kind in props.currency do
			UIKit.currency(chips, kind, { order = i, z = layer + 5, size = UDim2.fromOffset(136, 36) })
		end
		rightReserve += #props.currency * 146
	end
	local titleLabel = UIKit.label(frame, title, {
		name = "Title",
		style = "title",
		size = UDim2.new(1, -titleLeft - rightReserve, 0, if props.subtitle then 34 else 44),
		pos = UDim2.fromOffset(titleLeft, if props.subtitle then 8 else 14),
		alignX = "Left",
		color = Theme.Text,
		strokeColor = Theme.inkFor(accent),
		max = 38,
		z = layer + 4,
	})
	local subtitleLabel = nil
	if props.subtitle then
		subtitleLabel = UIKit.label(frame, props.subtitle, {
			name = "Subtitle",
			style = "small",
			size = UDim2.new(1, -titleLeft - rightReserve, 0, 20),
			pos = UDim2.fromOffset(titleLeft + 2, 44),
			alignX = "Left",
			color = Theme.Text,
			max = 16,
			z = layer + 4,
		})
		subtitleLabel.TextTransparency = 0.15
	end
	local closeBtn = nil
	if not props.noClose then
		closeBtn = UIKit.iconButton(frame, "x", "Red", 50, UDim2.new(1, -14, 0, 11), nil, { anchor = Vector2.new(1, 0), z = layer + 5, name = "Close", sound = false })
		closeBtn:OnClick(function()
			UIKit.close(holder)
		end)
	end
	local content = create("Frame", {
		Name = "Content",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(22, 88),
		Size = UDim2.new(1, -44, 1, -106),
		ZIndex = layer + 2,
		Parent = frame,
	})

	local panel = {
		holder = holder,
		frame = frame,
		content = content,
		header = header,
		title = titleLabel,
		subtitle = subtitleLabel,
		chips = chips,
		closeButton = closeBtn,
		accent = accent,
		layer = layer,
		size = size,
		dismissable = props.dismissable ~= false,
		onOpen = props.onOpen,
		onClose = props.onClose,
		fit = fit,
		popScale = popScale,
		token = 0,
	}
	function panel.setTitle(text)
		titleLabel.Text = text
	end
	function panel.setSubtitle(text)
		if subtitleLabel then
			subtitleLabel.Text = text
		end
	end
	function panel.setAccent(c)
		c = Theme.color(c)
		panel.accent = c
		header.BackgroundColor3 = c
		square.BackgroundColor3 = c
		local st = titleLabel:FindFirstChildOfClass("UIStroke")
		if st then
			st.Color = Theme.inkFor(c)
		end
	end
	function panel.setTabs(tabsObj)
		panel.tabs = tabsObj
	end
	-- shrink to fit small canvases (phones, tiny windows)
	UIKit.onLayout(function()
		local canvas = UIKit.canvas()
		if compact then
			-- phones: height is what limits text size, so use the strip under Roblox's top bar
			-- as well and drop most of the margin (the backdrop still frames the panel)
			local extra = UIKit.topInset()
			local w = size.X.Offset + 8
			local h = size.Y.Offset + Theme.Depth.Panel + 6
			-- smaller panels (daily, codes, dialogs) may grow a little: bigger text on small screens
			local f = math.min(1.3, (canvas.X - 8) / w, (canvas.Y + extra) / h)
			-- ...but never slide the header under Roblox's own top-left buttons
			local leftPx = (canvas.X - w * f) / 2 * uiScale.Scale
			if leftPx < TOPBAR_BUTTONS_PX then
				extra = 0
				f = math.min(1.3, (canvas.X - 8) / w, (canvas.Y - 4) / h)
			end
			fit.Scale = f
			holder.Position = UDim2.new(0.5, 0, 0.5, -extra / 2)
		else
			local w = size.X.Offset + 24
			local h = size.Y.Offset + Theme.Depth.Panel + 24
			fit.Scale = math.min(1, (canvas.X - 16) / w, (canvas.Y - 12) / h)
			holder.Position = UDim2.fromScale(0.5, 0.5)
		end
	end)
	panels[holder] = panel
	return holder, content, panel
end

function UIKit.getPanel(holder)
	return panels[holder]
end

function UIKit.isOpen(holder)
	return table.find(openStack, holder) ~= nil
end

function UIKit.open(holder)
	local p = panels[holder]
	if not p then
		holder.Visible = true
		return
	end
	-- one main panel at a time (dialogs stack on top of panels)
	for _, other in table.clone(openStack) do
		local op = panels[other]
		if other ~= holder and op and op.layer <= p.layer and not op.sticky then
			removeFromStack(other)
			other.Visible = false
			op.token += 1
			if op.onClose then
				task.spawn(op.onClose)
			end
			UIKit.PanelChanged:Fire(other, false)
		end
	end
	local wasOpen = holder.Visible and table.find(openStack, holder) ~= nil
	p.token += 1
	removeFromStack(holder)
	table.insert(openStack, holder)
	holder.Visible = true
	if not wasOpen then
		p.popScale.Scale = 0.86
		UIKit.tween(p.popScale, Theme.Motion.Pop, { Scale = 1 }, Enum.EasingStyle.Back)
		Sound.play("Panel", nil, Sound.vary(1.05, 0.03))
		if p.onOpen then
			task.spawn(p.onOpen)
		end
		UIKit.PanelChanged:Fire(holder, true)
	end
	bindBack()
	refreshBackdrop()
	focusFirst(holder)
end

function UIKit.close(holder)
	local p = panels[holder]
	if not p then
		holder.Visible = false
		return
	end
	if not table.find(openStack, holder) then
		holder.Visible = false
		return
	end
	removeFromStack(holder)
	p.token += 1
	local token = p.token
	UIKit.tween(p.popScale, 0.1, { Scale = 0.94 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	task.delay(0.1, function()
		if p.token == token then
			holder.Visible = false
			p.popScale.Scale = 1
		end
	end)
	UIKit.hideTooltip()
	if #openStack == 0 then
		unbindBack()
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(holder) then
			GuiService.SelectedObject = nil
		end
	else
		focusFirst(topPanel())
	end
	refreshBackdrop()
	if p.onClose then
		task.spawn(p.onClose)
	end
	UIKit.PanelChanged:Fire(holder, false)
end

-- close everything (entering a match, cutscenes); no animations
function UIKit.closeAll()
	for _, holder in table.clone(openStack) do
		local p = panels[holder]
		removeFromStack(holder)
		holder.Visible = false
		if p then
			p.token += 1
			if p.onClose then
				task.spawn(p.onClose)
			end
		end
		UIKit.PanelChanged:Fire(holder, false)
	end
	unbindBack()
	UIKit.hideTooltip()
	if backdrop then
		refreshBackdrop()
	end
end

function UIKit.toggle(holder)
	if UIKit.isOpen(holder) then
		UIKit.close(holder)
	else
		UIKit.open(holder)
	end
end

function UIKit.anyOpen()
	return #openStack > 0
end

----------------------------------------------------------------------
-- confirm dialog
----------------------------------------------------------------------
local dialog
-- UIKit.confirm({ title, body, confirmText, confirmColor, cancelText, icon, onConfirm, onCancel })
function UIKit.confirm(opts)
	if not dialog then
		local holder, content, p = UIKit.panel("ConfirmDialog", "ARE YOU SURE?", UDim2.fromOffset(500, 290), { icon = "info", accent = "Orange", layer = Theme.Layer.Dialog })
		p.sticky = false
		dialog = { holder = holder, panel = p }
		dialog.body = UIKit.label(content, "", { style = "body", size = UDim2.new(1, 0, 0, 84), pos = UDim2.fromOffset(0, 4), color = Theme.Text, max = 21, wrap = true, rich = true })
		dialog.cancel = UIKit.Button(content, "CANCEL", {
			color = Theme.Lifted,
			size = UDim2.new(0.5, -8, 0, 58),
			pos = UDim2.new(0, 0, 1, -58),
			onClick = function()
				UIKit.close(holder)
				if dialog.onCancel then
					dialog.onCancel()
				end
			end,
		})
		dialog.ok = UIKit.Button(content, "CONFIRM", {
			color = "Green",
			size = UDim2.new(0.5, -8, 0, 58),
			pos = UDim2.new(0.5, 8, 1, -58),
			shine = true,
			onClick = function()
				UIKit.close(holder)
				local fn = dialog.onConfirm
				dialog.onConfirm = nil
				if fn then
					fn()
				end
			end,
		})
	end
	dialog.panel.setTitle(opts.title or "ARE YOU SURE?")
	dialog.panel.setAccent(opts.confirmColor or "Orange")
	dialog.body.Text = opts.body or ""
	dialog.ok:SetText(opts.confirmText or "CONFIRM")
	dialog.ok:SetColor(opts.confirmColor or "Green")
	dialog.cancel:SetText(opts.cancelText or "CANCEL")
	dialog.onConfirm = opts.onConfirm
	dialog.onCancel = opts.onCancel
	-- keep whatever panel is under the dialog open
	for _, h in openStack do
		local p = panels[h]
		if p then
			p.sticky = true
		end
	end
	UIKit.open(dialog.holder)
	for _, h in openStack do
		local p = panels[h]
		if p then
			p.sticky = nil
		end
	end
end

----------------------------------------------------------------------
-- toasts
----------------------------------------------------------------------
local toastHolder
local toastList
local toastBottom = 140
local toastTop = false
local ICON_FOR_COLOR = { Yellow = "coin", Green = "check", Red = "x", Pink = "heart", Cyan = "sparkle", Purple = "sparkle", Orange = "bolt", Gold = "coin" }
local recentToasts = {} -- [text] = { holder, count, label, at }

-- Toasts sit above the main bottom control (PLAY in the lobby, abilities in a match), but move to
-- the top edge while a panel is open so they never cover the panel's own action buttons.
-- Newest toast is always nearest the screen edge it is anchored to.
local function placeToasts()
	if not toastHolder then
		return
	end
	toastTop = UIKit.anyOpen()
	if toastTop then
		toastHolder.AnchorPoint = Vector2.new(0.5, 0)
		toastHolder.Position = UDim2.new(0.5, 0, 0, 8)
		toastList.VerticalAlignment = Enum.VerticalAlignment.Top
	else
		toastHolder.AnchorPoint = Vector2.new(0.5, 1)
		toastHolder.Position = UDim2.new(0.5, 0, 1, -toastBottom)
		toastList.VerticalAlignment = Enum.VerticalAlignment.Bottom
	end
	for _, c in toastHolder:GetChildren() do
		local at = c:GetAttribute("At")
		if at then
			c.LayoutOrder = if toastTop then -at else at
		end
	end
end

function UIKit.setToastOffset(px)
	toastBottom = px
	placeToasts()
end

function UIKit.toast(msg, colorName, icon)
	msg = tostring(msg)
	local _, r = UIKit.screen()
	if not toastHolder then
		toastHolder = create("Frame", {
			Name = "Toasts",
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -toastBottom),
			Size = UDim2.fromOffset(620, 240),
			ZIndex = Theme.Layer.Toast,
			Parent = r,
		})
		toastList = UIKit.list(toastHolder, { gap = 6, alignX = "Center", alignY = "Bottom" })
		UIKit.PanelChanged:Connect(function()
			task.defer(placeToasts)
		end)
		placeToasts()
	end
	local now = os.clock()
	-- the same message again within a moment: bump a counter instead of stacking duplicates
	local recent = recentToasts[msg]
	if recent and recent.holder.Parent and now - recent.at < 2.5 then
		recent.count += 1
		recent.at = now
		recent.counter.Text = "x" .. recent.count
		recent.counter.Visible = true
		UIKit.punch(recent.pill, 1.06, 0.2)
		recent.expire = now + 3.2
		return
	end
	local color = Theme.color(colorName or "Cyan")
	local stamp = math.floor(now * 100)
	-- the pill fits its text: icon well + text + room for the "x2" counter
	local ok, ext = pcall(TextService.GetTextSize, TextService, msg, 21, Theme.Font.Heading, Vector2.new(4000, 40))
	local textW = if ok and typeof(ext) == "Vector2" then ext.X else #msg * 11
	local holder = create("Frame", {
		Name = "Toast",
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(math.clamp(textW + 120, 280, 620), 48),
		LayoutOrder = if toastTop then -stamp else stamp,
		ZIndex = Theme.Layer.Toast,
		Parent = toastHolder,
	})
	holder:SetAttribute("At", stamp)
	local pill = create("Frame", {
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.06,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, if toastTop then -0.6 else 1.6, 0),
		Size = UDim2.fromScale(1, 1),
		ZIndex = Theme.Layer.Toast,
		Parent = holder,
	})
	UIKit.corner(pill, 24)
	UIKit.stroke(pill, Theme.Stroke.Base, color, true)
	local kind = icon or ICON_FOR_COLOR[colorName or ""] or "sparkle"
	local iconBack = create("Frame", {
		BackgroundColor3 = Theme.Base,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 6, 0.5, 0),
		Size = UDim2.fromOffset(36, 36),
		ZIndex = Theme.Layer.Toast + 1,
		Parent = pill,
	})
	UIKit.corner(iconBack, "full")
	UIKit.stroke(iconBack, Theme.Stroke.Thin, color, true)
	UIKit.icon(iconBack, kind, UDim2.fromScale(0.68, 0.68), UDim2.fromScale(0.5, 0.5), {
		anchor = Vector2.new(0.5, 0.5),
		z = Theme.Layer.Toast + 2,
		color = if kind == "x" then Theme.Danger elseif kind == "check" then Theme.Success else nil,
	})
	local label = UIKit.label(pill, msg, {
		font = Theme.Font.Heading,
		size = UDim2.new(1, -110, 1, -14),
		pos = UDim2.fromOffset(52, 7),
		color = Theme.Text,
		alignX = "Left",
		max = 21,
		z = Theme.Layer.Toast + 1,
	})
	local counter = UIKit.label(pill, "x2", {
		font = Theme.Font.Display,
		size = UDim2.fromOffset(44, 26),
		pos = UDim2.new(1, -12, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		color = color,
		max = 22,
		z = Theme.Layer.Toast + 1,
		visible = false,
	})
	UIKit.tween(pill, 0.28, { Position = UDim2.fromScale(0.5, 0.5) }, Enum.EasingStyle.Back)
	Sound.play("Toast", nil, Sound.vary(1, 0.04), 0.1)
	local entry = { holder = holder, pill = pill, count = 1, counter = counter, at = now, expire = now + 3.2 }
	recentToasts[msg] = entry
	task.spawn(function()
		while os.clock() < entry.expire do
			task.wait(math.max(0.05, entry.expire - os.clock()))
		end
		if recentToasts[msg] == entry then
			recentToasts[msg] = nil
		end
		if not holder.Parent then
			return
		end
		UIKit.tween(pill, 0.22, { BackgroundTransparency = 1, Position = UDim2.fromScale(0.5, -0.2) })
		UIKit.fadeText(label, 0.22)
		UIKit.fadeText(counter, 0.22)
		for _, d in pill:GetDescendants() do
			if d:IsA("UIStroke") then
				UIKit.tween(d, 0.22, { Transparency = 1 })
			elseif d:IsA("Frame") then
				UIKit.tween(d, 0.22, { BackgroundTransparency = 1 })
			end
		end
		task.wait(0.24)
		holder:Destroy()
	end)
	local live = {}
	for _, c in toastHolder:GetChildren() do
		if c:IsA("Frame") then
			table.insert(live, c)
		end
	end
	table.sort(live, function(a, b)
		return (a:GetAttribute("At") or 0) < (b:GetAttribute("At") or 0)
	end)
	-- at most 4, dropping the oldest; over an open panel only the newest (a stack would cover the
	-- panel's title and currency)
	while #live > (if toastTop then 1 else 4) do
		local oldest = table.remove(live, 1)
		if oldest then
			oldest:Destroy()
		end
	end
end

----------------------------------------------------------------------
-- shared animation loop (button shines)
----------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(2.8)
		for i = #shines, 1, -1 do
			local s = shines[i]
			local g = s.gradient
			if not g.Parent then
				table.remove(shines, i)
			elseif s.button.enabled and s.button.Instance.Visible and s.button.Instance.Parent then
				g.Offset = Vector2.new(-1, 0)
				UIKit.tween(g, 0.7, { Offset = Vector2.new(1, 0) }, Enum.EasingStyle.Sine)
			end
		end
	end
end)

return UIKit
