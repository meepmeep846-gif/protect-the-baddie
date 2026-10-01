-- Loading screen. Lives in ReplicatedFirst so it shows before anything else loads.
-- Self-contained on purpose (no shared modules needed to draw it).
-- Progress = game loaded -> sounds/music preloaded -> world built -> client ready + data in.
-- When it's done the player presses PLAY; we set the "PTB_Loaded" attribute and the intro
-- cutscene (Controllers/Cinematics) takes over from there.
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContentProvider = game:GetService("ContentProvider")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer
pcall(function()
	ReplicatedFirst:RemoveDefaultLoadingScreen()
end)
pcall(function()
	StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false)
end)

local TITLE = Enum.Font.LuckiestGuy
local BODY = Enum.Font.FredokaOne
local INK = Color3.fromRGB(28, 8, 48)
local PINK = Color3.fromRGB(255, 79, 184)
local YELLOW = Color3.fromRGB(255, 210, 63)
local CYAN = Color3.fromRGB(41, 224, 255)
local GREEN = Color3.fromRGB(59, 227, 127)
local PURPLE = Color3.fromRGB(123, 44, 255)
local WHITE = Color3.new(1, 1, 1)
local CONFETTI = { PINK, YELLOW, CYAN, GREEN, PURPLE, WHITE }

local STATUS = {
	"Doing her makeup...",
	"Waking up the zombies...",
	"Feeding the dinos...",
	"Brainrotting the brainrots...",
	"Polishing the Golden Bonk Hammer...",
	"Charging the Zap Wand...",
	"Filling the hairspray...",
	"Finding her good angle...",
}
local TIPS = {
	"TIP: Keep your combo alive for up to +50% coins.",
	"TIP: The Zap Wand jumps between 5 enemies.",
	"TIP: Squads of 4 earn way more coins.",
	"TIP: Heal her with Q before it's too late.",
	"TIP: Kill the Night Nurse first. She heals everyone.",
	"TIP: The Designer Boomerang hits twice. Throw it into a crowd.",
}

local function new(class, props)
	local inst = Instance.new(class)
	for k, v in props do
		if k ~= "Parent" then
			inst[k] = v
		end
	end
	inst.Parent = props.Parent
	return inst
end

local function corner(parent, r)
	return new("UICorner", { CornerRadius = if r == "full" then UDim.new(1, 0) else UDim.new(0, r), Parent = parent })
end

local function stroke(parent, thickness, color, border)
	return new("UIStroke", {
		Thickness = thickness,
		Color = color,
		ApplyStrokeMode = if border then Enum.ApplyStrokeMode.Border else Enum.ApplyStrokeMode.Contextual,
		LineJoinMode = Enum.LineJoinMode.Round,
		Parent = parent,
	})
end

local function tween(inst, time, props, style, dir)
	local t = TweenService:Create(inst, TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

----------------------------------------------------------------------
-- layout
----------------------------------------------------------------------
local gui = new("ScreenGui", {
	Name = "PTB_Loading",
	IgnoreGuiInset = true,
	ResetOnSpawn = false,
	DisplayOrder = 1000,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	Parent = player:WaitForChild("PlayerGui"),
})

-- CanvasGroup so the whole screen can fade out as one piece
-- (the gradient lives on its own frame: a UIGradient on the group would tint everything)
local group = new("CanvasGroup", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, Parent = gui })
local bg = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = WHITE, BorderSizePixel = 0, Parent = group })
new("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(26, 8, 52)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(96, 24, 132)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 70, 170)),
	}),
	Rotation = 120,
	Parent = bg,
})
local groupScale = new("UIScale", { Parent = group })

-- floating confetti (squares, circles and hearts)
local confetti = {}
local function heart(parent, size, color, transparency)
	local f = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size), Parent = parent })
	for _, x in { 0.3, 0.7 } do
		local c = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(x, 0.36),
			Size = UDim2.fromScale(0.56, 0.56),
			BackgroundColor3 = color,
			BackgroundTransparency = transparency or 0,
			BorderSizePixel = 0,
			Parent = f,
		})
		corner(c, "full")
	end
	new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.56),
		Size = UDim2.fromScale(0.56, 0.56),
		Rotation = 45,
		BackgroundColor3 = color,
		BackgroundTransparency = transparency or 0,
		BorderSizePixel = 0,
		Parent = f,
	})
	return f
end

for i = 1, 26 do
	local size = math.random(10, 34)
	local color = CONFETTI[(i % #CONFETTI) + 1]
	local f
	if i % 4 == 0 then
		f = heart(group, size * 1.3, color, 0.35)
	else
		f = new("Frame", {
			Size = UDim2.fromOffset(size, size * (if i % 3 == 0 then 0.5 else 1)),
			BackgroundColor3 = color,
			BackgroundTransparency = 0.35,
			BorderSizePixel = 0,
			Parent = group,
		})
		corner(f, if i % 2 == 0 then "full" else 4)
	end
	table.insert(confetti, {
		frame = f,
		x = math.random(),
		y = math.random(),
		speed = 0.03 + math.random() * 0.06,
		spin = (math.random() - 0.5) * 120,
		sway = math.random() * 6,
	})
end

-- design-space stage (1280x720) scaled to the screen like the rest of the UI
local stage = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(1280, 720),
	BackgroundTransparency = 1,
	Parent = group,
})
local stageScale = new("UIScale", { Parent = stage })
local function rescale()
	local vp = gui.AbsoluteSize
	if vp.X < 2 then
		vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	end
	stageScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.45, 1.6)
end
rescale()
gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(rescale)

local function label(props)
	local l = new("TextLabel", {
		BackgroundTransparency = 1,
		Font = props.font or TITLE,
		Text = props.text or "",
		TextColor3 = props.color or WHITE,
		TextSize = props.size or 32,
		AnchorPoint = props.anchor or Vector2.new(0.5, 0.5),
		Position = props.pos,
		Size = props.box or UDim2.fromOffset(900, (props.size or 32) + 10),
		Rotation = props.rotation or 0,
		TextTransparency = props.transparency or 0,
		Parent = props.parent or stage,
	})
	if props.strokeSize ~= 0 then
		stroke(l, props.strokeSize or 3, props.strokeColor or INK)
	end
	return l
end

-- title: "PROTECT THE" + bouncing "BADDIE" letters
local top = label({ text = "PROTECT THE", size = 70, pos = UDim2.fromOffset(640, 205), strokeSize = 5, rotation = -3 })
top.TextTransparency = 1
local topStroke = top:FindFirstChildOfClass("UIStroke")
topStroke.Transparency = 1

local row = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(640, 320),
	Size = UDim2.fromOffset(1000, 170),
	BackgroundTransparency = 1,
	Rotation = -3,
	Parent = stage,
})
new("UIListLayout", {
	FillDirection = Enum.FillDirection.Horizontal,
	HorizontalAlignment = Enum.HorizontalAlignment.Center,
	VerticalAlignment = Enum.VerticalAlignment.Center,
	Padding = UDim.new(0, 2),
	SortOrder = Enum.SortOrder.LayoutOrder,
	Parent = row,
})
local letters = {}
for i, ch in { "B", "A", "D", "D", "I", "E" } do
	local holder = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(if ch == "I" then 50 else 96, 170), LayoutOrder = i, Parent = row })
	local l = label({ text = ch, size = 160, pos = UDim2.fromScale(0.5, -1.5), box = UDim2.fromScale(1.4, 1), strokeSize = 7, parent = holder })
	new("UIGradient", {
		Color = ColorSequence.new(Color3.fromRGB(255, 120, 210), YELLOW),
		Rotation = 90,
		Parent = l,
	})
	table.insert(letters, l)
end

local subtitle = label({ text = "vs ZOMBIES  •  DINOS  •  BRAINROTS", size = 34, pos = UDim2.fromOffset(640, 425), color = YELLOW, strokeSize = 3, font = TITLE })
subtitle.TextTransparency = 1
subtitle:FindFirstChildOfClass("UIStroke").Transparency = 1

-- progress bar
local barBack = new("Frame", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(640, 540),
	Size = UDim2.fromOffset(580, 36),
	BackgroundColor3 = INK,
	BackgroundTransparency = 0.25,
	Parent = stage,
})
corner(barBack, 18)
stroke(barBack, 3, WHITE, true)
local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = WHITE, BorderSizePixel = 0, ClipsDescendants = true, Parent = barBack })
corner(fill, 18)
local fillGradient = new("UIGradient", { Color = ColorSequence.new(PINK, Color3.fromRGB(255, 150, 220)), Parent = fill })
local shine = new("Frame", { Size = UDim2.new(0, 90, 1, 0), BackgroundColor3 = WHITE, BackgroundTransparency = 0.55, BorderSizePixel = 0, Parent = fill })
new("UIGradient", {
	Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.2), NumberSequenceKeypoint.new(1, 1) }),
	Parent = shine,
})
local rider = heart(stage, 40, PINK)
rider.AnchorPoint = Vector2.new(0.5, 0.5)

local status = label({ text = STATUS[1], size = 24, pos = UDim2.fromOffset(640, 585), font = BODY, strokeSize = 2 })
local percent = label({ text = "0%", size = 26, pos = UDim2.fromOffset(640, 540), font = TITLE, strokeSize = 2 })
local tip = label({ text = TIPS[math.random(#TIPS)], size = 22, pos = UDim2.fromOffset(640, 680), font = BODY, color = CYAN, strokeSize = 2 })

-- PLAY button (appears when everything is ready)
local playBtn = new("TextButton", {
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromOffset(640, 545),
	Size = UDim2.fromOffset(300, 92),
	BackgroundColor3 = GREEN,
	Text = "",
	AutoButtonColor = false,
	Visible = false,
	Parent = stage,
})
corner(playBtn, 30)
stroke(playBtn, 4, Color3.fromRGB(20, 90, 50), true)
new("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, WHITE),
		ColorSequenceKeypoint.new(0.75, Color3.fromRGB(225, 225, 230)),
		ColorSequenceKeypoint.new(0.78, Color3.fromRGB(165, 165, 175)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 150, 160)),
	}),
	Rotation = 90,
	Parent = playBtn,
})
local playScale = new("UIScale", { Parent = playBtn })
label({ text = "PLAY", size = 62, pos = UDim2.fromScale(0.5, 0.45), box = UDim2.fromScale(1, 0.8), strokeSize = 4, strokeColor = Color3.fromRGB(20, 90, 50), parent = playBtn })

----------------------------------------------------------------------
-- sounds (only the few the loading screen itself uses)
----------------------------------------------------------------------
local function sound(id, volume, pitch)
	local s = Instance.new("Sound")
	s.SoundId = "rbxassetid://" .. id
	s.Volume = volume or 0.5
	s.PlaybackSpeed = pitch or 1
	s.Parent = SoundService
	return s
end
local popSound = sound(9117183939, 0.35, 1.2)
local clickSound = sound(96949444184991, 0.5)
local whooshSound = sound(115571404569228, 0.45, 0.9)
local readySound = sound(17669541061, 0.5)

----------------------------------------------------------------------
-- animation loop
----------------------------------------------------------------------
local t0 = os.clock()
local progress, shown = 0, 0
local ready, leaving = false, false
local readyAt = math.huge

local function setProgress(p)
	progress = math.max(progress, p)
end

local renderConn = RunService.RenderStepped:Connect(function(dt)
	local t = os.clock() - t0
	for _, c in confetti do
		c.y -= c.speed * dt
		if c.y < -0.1 then
			c.y = 1.1
			c.x = math.random()
		end
		c.frame.Position = UDim2.new(c.x, math.sin(t * 1.3 + c.sway) * 18, c.y, 0)
		c.frame.Rotation = (t * c.spin) % 360
	end
	-- letters drop in one by one, then bob like they're dancing
	for i, l in letters do
		local appear = math.clamp((t - 0.25 - i * 0.08) / 0.35, 0, 1)
		local drop = 1 - (1 - appear) ^ 3
		local bob = math.sin(t * 6.4 + i * 0.7) * 7 * appear
		l.Position = UDim2.new(0.5, 0, 0.5 - (1 - drop) * 2, -math.abs(bob))
		l.Rotation = math.sin(t * 3.2 + i) * 5 * appear
	end
	if t > 0.15 and top.TextTransparency > 0 then
		local a = math.clamp((t - 0.15) / 0.3, 0, 1)
		top.TextTransparency = 1 - a
		topStroke.Transparency = 1 - a
	end
	if t > 0.9 and subtitle.TextTransparency > 0 then
		local a = math.clamp((t - 0.9) / 0.4, 0, 1)
		subtitle.TextTransparency = 1 - a
		subtitle:FindFirstChildOfClass("UIStroke").Transparency = 1 - a
	end
	-- bar
	shown += (progress - shown) * (1 - math.exp(-dt * 4))
	if progress >= 1 and shown > 0.995 then
		shown = 1
	end
	fill.Size = UDim2.fromScale(math.max(shown, 0.04), 1)
	shine.Position = UDim2.new(((t * 0.7) % 1.4) - 0.2, 0, 0, 0)
	percent.Text = `{math.floor(shown * 100)}%`
	rider.Position = UDim2.fromOffset(640 - 290 + 580 * shown, 540 - 26 + math.sin(t * 9) * 3)
	rider.Rotation = math.sin(t * 6) * 12
	if ready and not leaving and os.clock() - readyAt > 0.45 then
		playScale.Scale = 1 + math.sin(t * 5) * 0.04
	end
end)

task.spawn(function()
	local i = 1
	while not ready do
		task.wait(0.9)
		i = i % #STATUS + 1
		if not ready then
			status.Text = STATUS[i]
		end
	end
end)
task.spawn(function()
	while gui.Parent do
		task.wait(3.2)
		tip.Text = TIPS[math.random(#TIPS)]
	end
end)

----------------------------------------------------------------------
-- actual loading
----------------------------------------------------------------------
task.spawn(function()
	if not game:IsLoaded() then
		game.Loaded:Wait()
	end
	setProgress(0.15)
	local shared = ReplicatedStorage:WaitForChild("Shared", 30)
	local configModule = shared and shared:WaitForChild("Config", 10)
	local ok, Config = pcall(require, configModule)
	local assets = {}
	if ok and Config then
		for _, id in Config.Sounds do
			table.insert(assets, sound(string.match(id, "%d+") or "0", 0))
		end
		for _, id in Config.Music do
			if typeof(id) == "string" then
				table.insert(assets, sound(string.match(id, "%d+") or "0", 0))
			end
		end
	end
	local total, done = math.max(#assets, 1), 0
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(assets, function()
				done += 1
				setProgress(0.15 + 0.55 * math.min(done / total, 1))
			end)
		end)
		done = total
	end)
	local tStart = os.clock()
	while done < total and os.clock() - tStart < 10 do
		task.wait(0.1)
	end
	for _, s in assets do
		s:Destroy()
	end
	setProgress(0.72)
	workspace:WaitForChild("World", 20)
	setProgress(0.85)
	local tReady = os.clock()
	while not player:GetAttribute("PTB_ClientReady") and os.clock() - tReady < 15 do
		task.wait(0.1)
	end
	setProgress(1)
end)

-- wait for the bar to fill (and show it for at least a moment so it doesn't flash)
while not (shown >= 1 and os.clock() - t0 > 2.8) do
	task.wait(0.05)
end

ready = true
readyAt = os.clock()
status.Text = "She's ready. Are you?"
status.Position = UDim2.fromOffset(640, 618)
percent.Visible = false
fillGradient.Color = ColorSequence.new(GREEN, Color3.fromRGB(150, 255, 190))
readySound:Play()
tween(barBack, 0.25, { BackgroundTransparency = 1 })
barBack:FindFirstChildOfClass("UIStroke").Transparency = 1
fill.Visible = false
rider.Visible = false
playBtn.Visible = true
playScale.Scale = 0
tween(playScale, 0.4, { Scale = 1 }, Enum.EasingStyle.Back)
popSound:Play()

local function leave()
	if leaving then
		return
	end
	leaving = true
	clickSound:Play()
	whooshSound:Play()
	tween(playScale, 0.12, { Scale = 0.9 })
	task.wait(0.12)
	tween(groupScale, 0.45, { Scale = 1.15 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	tween(group, 0.45, { GroupTransparency = 1 })
	task.wait(0.46)
	renderConn:Disconnect()
	player:SetAttribute("PTB_Loaded", true)
	gui:Destroy()
	for _, s in { popSound, clickSound, readySound } do
		s:Destroy()
	end
	task.delay(2, function()
		whooshSound:Destroy()
	end)
end

playBtn.Activated:Connect(leave)
UserInputService.InputBegan:Connect(function(input)
	if ready and (input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.ButtonA) then
		leave()
	end
end)
