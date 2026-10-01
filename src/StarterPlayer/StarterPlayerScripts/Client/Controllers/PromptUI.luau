-- PromptUI: our own look for ProximityPrompts (the server builds them with Style = Custom).
-- A card above the station with the key to press (keyboard key, gamepad glyph, or TAP on
-- touch), what it is and what it does, and a fill for prompts that need holding. Tapping or
-- clicking the card works too, so touch players don't need Roblox's default button.
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")

local Lib = script.Parent.Parent.Lib
local UIKit = require(Lib.UIKit)
local Theme = require(Lib.Theme)

local PromptUI = {}

local player = Players.LocalPlayer
local create = UIKit.create
local T = Theme

local W, H = 250, 70
local shown = {} -- [prompt] = { gui, maid }

local function hide(prompt)
	local refs = shown[prompt]
	if not refs then
		return
	end
	shown[prompt] = nil
	refs.maid:clean()
	local gui = refs.gui
	UIKit.tween(refs.scale, 0.12, { Scale = 0.6 })
	for _, d in gui:GetDescendants() do
		if d:IsA("TextLabel") then
			UIKit.fadeText(d, 0.12)
		end
	end
	task.delay(0.13, function()
		gui:Destroy()
	end)
end

local function show(prompt)
	if shown[prompt] then
		return
	end
	local adornee = prompt.Parent
	if not adornee or not (adornee:IsA("BasePart") or adornee:IsA("Attachment") or adornee:IsA("Model")) then
		return
	end
	local maid = UIKit.Maid.new()
	-- billboards are drawn in screen pixels: follow the UI scale so it matches the HUD
	local k = math.clamp(UIKit.scale(), 0.75, 1.8)
	local gui = create("BillboardGui", {
		Name = "PTB_Prompt",
		Adornee = adornee,
		AlwaysOnTop = true,
		Active = true,
		LightInfluence = 0,
		ResetOnSpawn = false,
		Size = UDim2.fromOffset(W * k, H * k),
		StudsOffset = Vector3.new(0, 2.6, 0),
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		Parent = player:WaitForChild("PlayerGui"),
	})
	local holder = create("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(W, H), Parent = gui })
	local fit = create("UIScale", { Scale = k, Parent = holder })
	local _ = fit
	local pop = create("Frame", { Name = "Pop", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = holder })
	local scale = create("UIScale", { Scale = 0.6, Parent = pop })
	local card = create("TextButton", {
		Name = "Card",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundColor3 = T.Ink,
		BackgroundTransparency = 0.08,
		Size = UDim2.fromScale(1, 1),
		Parent = pop,
	})
	UIKit.corner(card, T.Radius.L)
	local stroke = UIKit.stroke(card, 3, T.Accent.Yellow, true)
	-- key to press
	local keyHolder = create("Frame", { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0), Size = UDim2.fromOffset(50, 50), ZIndex = 2, Parent = card })
	UIKit.keyCap(keyHolder, {
		key = prompt.KeyboardKeyCode,
		pad = prompt.GamepadKeyCode,
		touchText = "TAP",
		pos = UDim2.fromScale(0.5, 0.5),
		size = UDim2.fromScale(1, 1),
		z = 3,
		bg = T.Accent.Yellow,
		strokeColor = T.Ink,
		color = T.Ink,
		max = 22,
	})
	local object = UIKit.label(card, "", { style = "small", size = UDim2.new(1, -78, 0, 20), pos = UDim2.fromOffset(70, 9), alignX = "Left", max = 16, z = 2, color = T.TextMuted })
	local action = UIKit.label(card, "", { style = "display", size = UDim2.new(1, -78, 0, 30), pos = UDim2.fromOffset(70, 30), alignX = "Left", max = 26, z = 2, stroke = 2.5 })
	-- hold fill along the bottom edge (only for prompts with a hold time)
	local track = create("Frame", { BackgroundColor3 = T.Base, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -5), Size = UDim2.new(1, -28, 0, 5), ZIndex = 3, Visible = false, Parent = card })
	UIKit.corner(track, "full")
	local fill = create("Frame", { BackgroundColor3 = T.Accent.Yellow, Size = UDim2.fromScale(0, 1), ZIndex = 4, Parent = track })
	UIKit.corner(fill, "full")

	local function refresh()
		object.Text = prompt.ObjectText
		object.Visible = prompt.ObjectText ~= ""
		action.Text = string.upper(prompt.ActionText)
		action.Position = if prompt.ObjectText ~= "" then UDim2.fromOffset(70, 30) else UDim2.fromOffset(70, 20)
		track.Visible = prompt.HoldDuration > 0
	end
	refresh()
	maid:give(prompt:GetPropertyChangedSignal("ActionText"):Connect(refresh))
	maid:give(prompt:GetPropertyChangedSignal("ObjectText"):Connect(refresh))
	maid:give(prompt:GetPropertyChangedSignal("HoldDuration"):Connect(refresh))
	maid:give(prompt.PromptButtonHoldBegan:Connect(function()
		fill.Size = UDim2.fromScale(0, 1)
		UIKit.tween(fill, prompt.HoldDuration, { Size = UDim2.fromScale(1, 1) }, Enum.EasingStyle.Linear)
	end))
	maid:give(prompt.PromptButtonHoldEnded:Connect(function()
		UIKit.tween(fill, 0.12, { Size = UDim2.fromScale(0, 1) })
	end))
	maid:give(prompt.Triggered:Connect(function()
		stroke.Color = T.Success
		UIKit.punch(pop, 1.12, 0.2)
		task.delay(0.25, function()
			stroke.Color = T.Accent.Yellow
		end)
	end))
	-- touch / mouse: pressing the card is pressing the key
	maid:give(card.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			prompt:InputHoldBegin()
		end
	end))
	maid:give(card.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
			prompt:InputHoldEnd()
		end
	end))
	maid:give(prompt.Destroying:Connect(function()
		hide(prompt)
	end))
	UIKit.tween(scale, T.Motion.Pop, { Scale = 1 }, Enum.EasingStyle.Back)
	shown[prompt] = { gui = gui, maid = maid, scale = scale }
end

function PromptUI.init()
	ProximityPromptService.PromptShown:Connect(function(prompt)
		if prompt.Style == Enum.ProximityPromptStyle.Custom then
			show(prompt)
		end
	end)
	ProximityPromptService.PromptHidden:Connect(hide)
end

return PromptUI
