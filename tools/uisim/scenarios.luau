--!nocheck
-- uisim scenarios: each drives the client through a realistic flow and asserts on the UI.
local Scenarios = {}
local roblox = require("@lune/roblox")
local UDim2, Vector2 = roblox.UDim2, roblox.Vector2

local function boot(ctx, opts)
	local Sim, Client = ctx.Sim, ctx.Client
	opts = opts or {}
	opts.src = ctx.src
	Client.build(opts)
	local server = ctx.FakeServer.install(Client, opts)
	-- LocalScripts start in this order on a real client: ReplicatedFirst, then PlayerScripts
	local rf = Client.services.ReplicatedFirst
	for _, s in rf:GetChildren() do
		if s:IsA("LocalScript") then
			Sim.runScript(s)
		end
	end
	Client.spawnCharacter()
	for _, s in Client.player.PlayerScripts:GetChildren() do
		if s:IsA("LocalScript") then
			Sim.runScript(s)
		end
	end
	Sim.advance(4)
	return server
end
Scenarios.boot = boot

local function gui(Client)
	return Client.player.PlayerGui
end

local function step(ctx, label, fn)
	local before = #ctx.Sim.errors()
	local ok, err = pcall(fn)
	if not ok then
		ctx.Sim.recordError(`[{label}] scenario step failed: {err}`)
	end
	local after = #ctx.Sim.errors()
	print(string.format("  %-44s %s", label, if ok and after == before then "ok" else `ERRORS (+{after - before})`))
end
Scenarios.step = step

local list = {}

list.boot = function(ctx)
	boot(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	step(ctx, "loading screen -> press play", function()
		Sim.advance(3)
		Scenarios.shot(ctx, "loading")
		Client.key(Sim.EnumProxy.KeyCode.Return)
		Sim.advance(2)
		Scenarios.shot(ctx, "intro")
		-- skip the intro cinematic
		Client.key(Sim.EnumProxy.KeyCode.Return)
		Sim.advance(6)
	end)
	print("  instances alive:", Sim.instanceCount(), "connections:", Sim.connectionCount())
	if ctx.debugThreads then
		Sim.dumpThreads()
	end
	for _, g in gui(Client):GetChildren() do
		print("  PlayerGui:", g.Name, g.ClassName, #g:GetDescendants())
	end
end

-- every rendered GuiButton under root
local function renderedButtons(Sim, root)
	local out = {}
	for _, d in root:GetDescendants() do
		if d:IsA("GuiButton") and Sim.isRendered(d) then
			table.insert(out, d)
		end
	end
	return out
end
Scenarios.renderedButtons = renderedButtons

local function triggerPrompt(ctx, panel, attrs)
	local Sim, Client = ctx.Sim, ctx.Client
	local prompt = Sim.new("ProximityPrompt")
	prompt:SetAttribute("Panel", panel)
	for k, v in attrs or {} do
		prompt:SetAttribute(k, v)
	end
	Sim.fireEvent(Client.services.ProximityPromptService, "PromptTriggered", prompt, Client.player)
end
Scenarios.triggerPrompt = triggerPrompt

local function enterLobby(ctx, opts)
	local server = boot(ctx, opts)
	local Sim, Client = ctx.Sim, ctx.Client
	Sim.advance(3)
	Client.key(Sim.EnumProxy.KeyCode.Return)
	Sim.advance(2)
	Client.key(Sim.EnumProxy.KeyCode.Return)
	Sim.advance(6)
	return server
end
Scenarios.enterLobby = enterLobby

-- open a panel, then click every new button once (re-opening the panel between clicks)
local function monkeyPanel(ctx, label, open)
	local Sim, Client = ctx.Sim, ctx.Client
	local ui = gui(Client)
	local before = {}
	for _, b in renderedButtons(Sim, ui) do
		before[b] = true
	end
	step(ctx, "open " .. label, function()
		open()
		Sim.advance(1)
	end)
	local fresh = {}
	for _, b in renderedButtons(Sim, ui) do
		if not before[b] then
			table.insert(fresh, b)
		end
	end
	step(ctx, string.format("click %d buttons in %s", #fresh, label), function()
		for _, b in fresh do
			if not Sim.data[b].destroyed then
				if not Sim.isRendered(b) then
					open()
					Sim.advance(0.5)
				end
				if Sim.isRendered(b) and not Sim.data[b].destroyed then
					Client.click(b)
					Sim.advance(0.4)
				end
			end
		end
		Sim.advance(6)
	end)
end
Scenarios.monkeyPanel = monkeyPanel

local PANELS = { "Squad", "Shop", "Daily", "Outfits", "Quests", "Abilities", "Crates", "Rebirth", "Achievements" }

list.tour = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local conns0 = Sim.connectionCount()
	local byName0 = Sim.connectionsByName()
	for _, panel in PANELS do
		monkeyPanel(ctx, panel, function()
			triggerPrompt(ctx, panel)
		end)
		Client.key(Sim.EnumProxy.KeyCode.Escape)
		Sim.advance(1)
	end
	step(ctx, "map portal prompt", function()
		triggerPrompt(ctx, "Squad", { Map = "NeonPark" })
		Sim.advance(2)
	end)
	step(ctx, "start match", function()
		server.startMatch()
		Sim.advance(2)
	end)
	step(ctx, "waves + combat feedback", function()
		local m = server.match
		for wave = 1, 6 do
			m.state = "Wave"
			m.wave = wave
			m.enemiesLeft = 12
			server.pushMatch()
			Client.fire("FX", "Wave", wave, wave % 5 == 0, 12)
			Sim.advance(1)
			for k = 1, 12 do
				m.enemiesLeft -= 1
				m.myKills += 1
				m.myCoins += 7
				m.baddieHp = math.max(1, m.baddieHp - 15)
				server.pushMatch()
				Client.fire("FX", "Hit", require("@lune/roblox").Vector3.new(0, 3, -10), 25, k % 4 == 0)
				Client.fire("FX", "Coin", require("@lune/roblox").Vector3.new(0, 3, -10), 6)
				Client.fire("FX", "Combo", k, k / 100, if k == 5 then "TRIPLE KILL" else nil, 4)
				Sim.advance(0.2)
			end
			Client.fire("FX", "ComboEnd", 12)
			Client.fire("FX", "Streak", "RAMPAGE", "Orange", 25)
			if wave == 5 then
				Client.fire("FX", "BossIntro", "ZOMBIE KING", "He wants your crown", require("@lune/roblox").Color3.new(1, 0.2, 0.2))
				m.boss = { name = "Zombie King", hp = 5000, max = 5000, family = "Zombie" }
				server.pushMatch()
				Sim.advance(3)
				m.boss.hp = 1200
				server.pushMatch()
				Sim.advance(1)
				m.boss = nil
				server.pushMatch()
				Client.fire("FX", "BossDown", "ZOMBIE KING", "+500 coins")
			end
			m.state = "Intermission"
			m.timer = 8
			server.pushMatch()
			Client.fire("FX", "WaveClear", wave, 120, 40)
			Sim.advance(2)
		end
	end)
	step(ctx, "abilities via keys", function()
		for _, k in { "Q", "E", "R" } do
			Client.key(Sim.EnumProxy.KeyCode[k])
			Sim.advance(0.5)
		end
	end)
	step(ctx, "baddie low hp + downed", function()
		server.match.baddieHp = 120
		server.pushMatch()
		Sim.advance(1)
		server.match.state = "Downed"
		server.match.reviveLeft = 8
		server.pushMatch()
		Sim.advance(2)
	end)
	step(ctx, "game over (defeat)", function()
		server.match.state = "Over"
		server.pushMatch()
	end)
	monkeyPanel(ctx, "game over panel", function()
		local root = Scenarios.ui(Client).Root
		if not root.GameOverPanel.Visible then
			Client.player:SetAttribute("InMatch", true)
			server.gameOver(false)
			Sim.advance(8)
		end
	end)
	step(ctx, "back to lobby", function()
		Client.player:SetAttribute("InMatch", false)
		Sim.advance(3)
	end)
	step(ctx, "second match -> victory", function()
		server.startMatch()
		Sim.advance(2)
		server.match.state = "Over"
		server.pushMatch()
		Client.fire("FX", "Victory")
		server.gameOver(true)
		Sim.advance(8)
		Client.player:SetAttribute("InMatch", false)
		Sim.advance(3)
	end)
	print(string.format("  connections: lobby start %d -> end %d", conns0, Sim.connectionCount()))
	local grown = {}
	for name, n in Sim.connectionsByName() do
		local d = n - (byName0[name] or 0)
		if d > 0 then
			table.insert(grown, { name, d })
		end
	end
	table.sort(grown, function(a, b)
		return a[2] > b[2]
	end)
	for i = 1, math.min(12, #grown) do
		print(string.format("    +%d %s", grown[i][2], grown[i][1]))
	end
	print("  instances alive:", Sim.instanceCount())
end

local Layout = require("./layout")
local Render = require("./render")
local fs = require("@lune/fs")

-- write an HTML render of the current screen (turned into PNGs by run.luau)
Scenarios.shots = {}
local function shot(ctx, name, opts)
	local dir = ctx.shotDir
	if not dir then
		return
	end
	opts = opts or {}
	opts.fontDir = ctx.fontDir
	opts.blur = opts.blur or (ctx.Client.services.Lighting:FindFirstChild("PanelBlur") and ctx.Client.services.Lighting.PanelBlur.Size > 1)
	local html = Render.html(ctx.Client.player.PlayerGui, opts)
	local path = dir .. "/" .. name .. ".html"
	fs.writeFile(path, html)
	table.insert(Scenarios.shots, path)
end
Scenarios.shot = shot

local function ui(Client)
	return Client.player.PlayerGui:FindFirstChild("BaddieUI")
end
Scenarios.ui = ui

local function openPanels(Client)
	local out = {}
	local root = ui(Client).Root
	for _, c in root:GetChildren() do
		if c:IsA("Frame") and c.Visible and c:FindFirstChild("Fit") then
			table.insert(out, c)
		end
	end
	return out
end
Scenarios.openPanels = openPanels

-- check HUD blocks + open panels at every resolution
local function layoutSweep(ctx, label, containersFn)
	local Sim, Client = ctx.Sim, ctx.Client
	local total = 0
	for _, res in Layout.RESOLUTIONS do
		Client.setInput(if res.touch then "Touch" else "Mouse")
		Sim.setViewport(res.w, res.h)
		Sim.advance(0.3)
		local screenGui = ui(Client)
		local blocks = Layout.blocksOf(containersFn())
		local problems = Layout.check(blocks, screenGui)
		for _, panel in openPanels(Client) do
			-- on phones panels may use the strip under Roblox's top bar (but not its button corner)
			local bounds = if res.touch then { 0, 0, res.w, res.h } else nil
			for _, p in Layout.check({ panel }, screenGui, { bounds = bounds }) do
				table.insert(problems, p)
			end
		end
		total += #problems
		print(string.format("  layout %-14s %-12s %4dx%-4d  scale %.2f  canvas %dx%d  %s", label, res.name, res.w, res.h, ui(Client).Root.UIScale.Scale, ui(Client).Root.AbsoluteSize.X / ui(Client).Root.UIScale.Scale, ui(Client).Root.AbsoluteSize.Y / ui(Client).Root.UIScale.Scale, if #problems == 0 then "ok" else #problems .. " problem(s)"))
		for _, p in problems do
			print("      " .. p)
		end
	end
	Client.setInput("Mouse")
	Sim.setViewport(1920, 1080)
	Sim.advance(0.3)
	return total
end
Scenarios.layoutSweep = layoutSweep

local function expect(ctx, cond, msg)
	if not cond then
		ctx.Sim.recordError("EXPECTATION FAILED: " .. msg)
	end
end
Scenarios.expect = expect

local function clickText(ctx, text, root)
	local b = ctx.Client.buttonWithText(root or ui(ctx.Client), text)
	expect(ctx, b ~= nil, "no rendered button with text '" .. text .. "'")
	if b then
		ctx.Client.click(b)
		ctx.Sim.advance(0.6)
	end
	return b
end
Scenarios.clickText = clickText

list.lobby = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local root = ui(Client).Root
	local hud = root:FindFirstChild("LobbyHUD")
	step(ctx, "lobby HUD present", function()
		expect(ctx, hud and hud.Visible, "LobbyHUD visible")
		for _, name in { "Profile", "Coins", "Gems", "Stations", "QuestTracker", "PlayButton", "Corner" } do
			expect(ctx, hud:FindFirstChild(name) ~= nil, "HUD has " .. name)
		end
	end)
	layoutSweep(ctx, "lobby", function()
		return { hud }
	end)
	step(ctx, "PLAY -> create squad", function()
		clickText(ctx, "PLAY")
		expect(ctx, root.SquadPanel.Visible, "squad panel opens from PLAY")
		clickText(ctx, "CREATE SQUAD")
		Sim.advance(0.5)
		expect(ctx, Client.buttonWithText(root.SquadPanel, "START  1/4") ~= nil, "leader sees START")
	end)
	layoutSweep(ctx, "squad panel", function()
		return {}
	end)
	step(ctx, "pick map + difficulty", function()
		local content = root.SquadPanel.Pop.Panel.Content
		local beach = Client.find(content, function(d)
			return d.Name == "BeachParty" and d:IsA("TextButton")
		end)
		expect(ctx, beach ~= nil, "BeachParty card")
		Client.click(beach)
		Sim.advance(0.5)
		expect(ctx, server.squads[1].map == "BeachParty", "map picked on server")
		local hard = Client.find(root.SquadPanel.Pop.Panel.Content, function(d)
			return d.Name == "Hard" and d:IsA("TextButton")
		end)
		Client.click(hard)
		Sim.advance(0.5)
		expect(ctx, server.squads[1].difficulty == "Hard", "difficulty picked on server")
		local nightmare = Client.find(root.SquadPanel.Pop.Panel.Content, function(d)
			return d.Name == "Nightmare" and d:IsA("TextButton")
		end)
		Client.click(nightmare)
		Sim.advance(0.5)
		expect(ctx, server.squads[1].difficulty == "Hard", "locked difficulty is refused")
		local hudPlay = Client.buttonWithText(hud, "SQUAD 1/4")
		expect(ctx, hudPlay ~= nil, "PLAY button shows the squad")
	end)
	step(ctx, "leave squad", function()
		clickText(ctx, "LEAVE")
		expect(ctx, server.squads[1] == nil, "left squad")
		expect(ctx, Client.buttonWithText(root.SquadPanel, "CREATE SQUAD") ~= nil, "back to options")
		Client.gamepadButton(Sim.EnumProxy.KeyCode.ButtonB)
		Sim.advance(0.5)
		expect(ctx, not root.SquadPanel.Visible, "ButtonB closes the panel")
	end)
	step(ctx, "settings: slider + switch + save", function()
		local gear = Client.find(hud.Corner, function(d)
			return d:IsA("TextButton") and d:FindFirstChild("Face") and d.Face:FindFirstChild("Icon") ~= nil and d.LayoutOrder == 2
		end)
		Client.click(gear)
		Sim.advance(0.5)
		expect(ctx, root.SettingsPanel.Visible, "settings opens")
		local switch = Client.find(root.SettingsPanel, function(d)
			return d.Name == "Toggle"
		end)
		Client.click(switch)
		Sim.advance(2)
		local saved = nil
		for _, e in Client.remoteLog do
			if e[1] == "SaveSettings" then
				saved = e[2]
			end
		end
		expect(ctx, saved ~= nil and saved.Shake == false, "SaveSettings sent with Shake=false")
		clickText(ctx, "RESET")
		expect(ctx, root.ConfirmDialog.Visible and root.SettingsPanel.Visible, "confirm stacks over settings")
		clickText(ctx, "RESET", root.ConfirmDialog)
		Sim.advance(2)
		expect(ctx, not root.ConfirmDialog.Visible and root.SettingsPanel.Visible, "dialog closes, settings stays")
		clickText(ctx, "DONE")
		expect(ctx, not root.SettingsPanel.Visible, "DONE closes settings")
	end)
	step(ctx, "daily claim", function()
		local tile = hud.Stations:FindFirstChild("Daily")
		Client.click(tile)
		Sim.advance(0.5)
		expect(ctx, root.DailyPanel.Visible, "daily opens")
		clickText(ctx, "CLAIM!")
		Sim.advance(2.5)
		local btn = Client.find(root.DailyPanel, function(d)
			return d:IsA("TextButton") and d:GetAttribute("Disabled") == true
		end)
		expect(ctx, btn ~= nil, "claim button disabled with countdown after claiming")
		Client.click(root.DailyPanel.Pop.Panel.Close)
		Sim.advance(0.5)
	end)
	step(ctx, "quests claim", function()
		Client.click(hud.Stations.Quests)
		Sim.advance(0.5)
		expect(ctx, root.QuestPanel.Visible, "quests open")
		local coins0 = server.data.coins
		clickText(ctx, "CLAIM")
		Sim.advance(0.5)
		expect(ctx, server.data.coins > coins0, "quest claimed")
		local weekly = Client.find(root.QuestPanel, function(d)
			return d.Name == "Tab_Weekly"
		end)
		Client.click(weekly)
		Sim.advance(0.5)
		Client.gamepadButton(Sim.EnumProxy.KeyCode.ButtonL1)
		Sim.advance(0.5)
		Client.click(root.QuestPanel.Pop.Panel.Close)
		Sim.advance(0.5)
	end)
	step(ctx, "codes good + bad", function()
		Client.click(hud.Stations.Codes)
		Sim.advance(0.5)
		local box = Client.find(root.CodesPanel, function(d)
			return d:IsA("TextBox")
		end)
		clickText(ctx, "REDEEM")
		box.Text = "BADDIE"
		clickText(ctx, "REDEEM")
		Sim.advance(0.5)
		local result = Client.find(root.CodesPanel, function(d)
			return d:IsA("TextLabel") and d.Text == "+500 coins!"
		end)
		expect(ctx, result ~= nil, "success message shown")
		box.Text = "NOPE"
		clickText(ctx, "REDEEM")
		Sim.advance(0.5)
		Client.click(root.CodesPanel.Pop.Panel.Close)
		Sim.advance(0.5)
	end)
	step(ctx, "rapid open/close spam", function()
		for i = 1, 20 do
			Client.click(hud.Stations.Quests)
			Client.click(hud.Stations.Daily)
			Sim.advance(0.05)
		end
		Sim.advance(1)
		local open = openPanels(Client)
		expect(ctx, #open == 1, "exactly one panel open after spam (got " .. #open .. ")")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
		expect(ctx, #openPanels(Client) == 0, "backdrop click closes it")
	end)
end

-- screenshots of every lobby screen
list.gallery = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	enterLobby(ctx)
	local root = ui(Client).Root
	local hud = root.LobbyHUD
	Sim.advance(4)
	shot(ctx, "lobby_1080p")
	Client.click(root.Backdrop)
	Sim.advance(0.6)
	shot(ctx, "lobby_clean")
	Client.setInput("Touch")
	Sim.setViewport(844, 390)
	Sim.advance(1)
	shot(ctx, "lobby_phone")
	Client.setInput("Mouse")
	Sim.setViewport(1920, 1080)
	Sim.advance(1)
	clickText(ctx, "PLAY")
	Sim.advance(1)
	shot(ctx, "squad_none")
	clickText(ctx, "CREATE SQUAD")
	Sim.advance(1)
	shot(ctx, "squad_leader")
	Client.gamepadButton(Sim.EnumProxy.KeyCode.ButtonB)
	Sim.advance(1)
	Client.click(hud.Stations.Daily)
	Sim.advance(1)
	shot(ctx, "daily")
	Client.click(hud.Stations.Quests)
	Sim.advance(1)
	shot(ctx, "quests")
	Client.click(hud.Stations.Codes)
	Sim.advance(1)
	shot(ctx, "codes")
	Client.click(hud.Corner:GetChildren()[3] or hud.Corner:GetChildren()[2])
	Sim.advance(1)
	if not root.SettingsPanel.Visible then
		for _, c in hud.Corner:GetChildren() do
			if c:IsA("TextButton") and c.LayoutOrder == 2 then
				Client.click(c)
			end
		end
		Sim.advance(1)
	end
	shot(ctx, "settings")
	clickText(ctx, "RESET")
	Sim.advance(1)
	shot(ctx, "confirm")
	UIKit_closeAll = nil
	Client.click(root.Backdrop)
	Sim.advance(1)
	Client.click(root.Backdrop)
	Sim.advance(1)
	for _, k in { "Shop", "Powers", "Crates", "Rebirth", "Awards", "Outfits" } do
		Client.click(hud.Stations[k])
		Sim.advance(1.5)
		shot(ctx, "panel_" .. string.lower(k))
		Client.click(root.Backdrop)
		Sim.advance(1)
	end
end

-- every icon, big, on the panel surface and on a coloured button face
list.icons = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	enterLobby(ctx)
	local env = Sim.envRequire
	local lib = Client.player.PlayerScripts.Client.Lib
	local UIKit = env(lib.UIKit)
	local Icons = env(lib.Icons)
	local root = ui(Client).Root
	for _, c in root:GetChildren() do
		if c:IsA("GuiObject") then
			c.Visible = false
		end
	end
	local sheet = UIKit.frame(root, { color = UIKit.Theme.Surface, size = UDim2.fromScale(1, 1), z = 900 })
	sheet.Visible = true
	local kinds = Icons.list()
	local cols = 12
	for i, kind in kinds do
		local col, row = (i - 1) % cols, (i - 1) // cols
		local cell = UIKit.frame(sheet, { color = if row % 2 == 0 then UIKit.Theme.Raised else UIKit.Theme.Accent.Pink, size = UDim2.fromOffset(100, 104), pos = UDim2.fromOffset(12 + col * 106, 12 + row * 112), radius = 12, z = 901 })
		UIKit.icon(cell, kind, 64, UDim2.new(0.5, 0, 0, 8), { anchor = Vector2.new(0.5, 0), z = 902 })
		UIKit.label(cell, kind, { style = "small", size = UDim2.new(1, -6, 0, 18), pos = UDim2.new(0, 3, 1, -22), color = UIKit.Theme.Text, z = 903, max = 14 })
	end
	Sim.advance(0.5)
	shot(ctx, "icons")
end

-- give the local player weapon tools (what the server does when a match starts)
local function giveWeapons(ctx, ids)
	local Sim, Client = ctx.Sim, ctx.Client
	local bp = Client.player:FindFirstChildOfClass("Backpack")
	for _, id in ids do
		local tool = Sim.new("Tool")
		tool.Name = id
		tool:SetAttribute("WeaponId", id)
		local handle = Sim.new("Part")
		handle.Name = "Handle"
		handle.Parent = tool
		tool.Parent = bp
	end
end
Scenarios.giveWeapons = giveWeapons

local function matchScene(ctx, server)
	local Sim, Client = ctx.Sim, ctx.Client
	server.startMatch()
	giveWeapons(ctx, { "Blaster", "BonkBat", "RapidBlaster", "GlitterShotgun", "ZapWand", "HairsprayFlamer" })
	Sim.advance(1)
	local char = Client.player.Character
	local hum = char:FindFirstChildOfClass("Humanoid")
	local bp = Client.player:FindFirstChildOfClass("Backpack")
	local first = bp:GetChildren()[1]
	if first then
		first.Parent = char
	end
	local m = server.match
	m.state = "Wave"
	m.wave = 7
	m.enemiesLeft = 14
	m.myCoins = 1240
	m.myKills = 86
	m.myXP = 410
	m.myGems = 3
	m.baddieHp = 640
	m.boss = { name = "ZOMBIE KING", hp = 3900, max = 5000, family = "Zombie" }
	server.pushMatch()
	hum.Health = 62
	Client.fire("FX", "Combo", 23, 0.23, nil, 4)
	Sim.advance(1.2)
end
Scenarios.matchScene = matchScene

list.matchshots = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	matchScene(ctx, server)
	shot(ctx, "match_1080p")
	local root = ui(Client).Root
	local Config = Sim.envRequire(Client.services.ReplicatedStorage.Shared.Config)
	Client.fire("FX", "BossIntro", "ZOMBIE KING", "He wants her crown.", Config.Colors.Green)
	Sim.advance(0.6)
	shot(ctx, "match_boss")
	Sim.advance(3)
	clickText(ctx, "ALL")
	Sim.advance(0.6)
	shot(ctx, "match_arsenal")
	clickText(ctx, "ALL")
	Sim.advance(0.6)
	local _ = root
	Client.fire("FX", "Wave", 8, false, 18)
	Sim.advance(0.5)
	shot(ctx, "match_banner")
	Client.setInput("Touch")
	Sim.setViewport(844, 390)
	Sim.advance(1)
	shot(ctx, "match_phone")
	Client.setInput("Mouse")
	Sim.setViewport(1024, 768)
	Sim.advance(1)
	shot(ctx, "match_4x3")
	Sim.setViewport(1920, 1080)
	Sim.advance(3)
	server.match.state = "Over"
	server.pushMatch()
	server.gameOver(true)
	Sim.advance(6)
	shot(ctx, "match_gameover")
end

list.match = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local root = ui(Client).Root
	local K = Sim.EnumProxy.KeyCode
	step(ctx, "start match: HUD swaps", function()
		matchScene(ctx, server)
		expect(ctx, root.MatchHUD.Visible, "MatchHUD visible")
		expect(ctx, not root.LobbyHUD.Visible, "LobbyHUD hidden")
		expect(ctx, root.WeaponBar.Visible, "WeaponBar visible")
		expect(ctx, Client.coreGui["Enum.CoreGuiType.Backpack"] == false, "default backpack hidden")
		expect(ctx, Client.coreGui["Enum.CoreGuiType.Health"] == false, "default health bar hidden")
	end)
	layoutSweep(ctx, "match hud", function()
		return { root.MatchHUD, root.WeaponBar }
	end)
	step(ctx, "hotbar keeps slot order when equipping", function()
		local char = Client.player.Character
		Client.key(K.Three)
		Sim.advance(0.3)
		local tool = char:FindFirstChildOfClass("Tool")
		expect(ctx, tool and tool:GetAttribute("WeaponId") == "RapidBlaster", "key 3 equips RapidBlaster (got " .. tostring(tool and tool:GetAttribute("WeaponId")) .. ")")
		Client.key(K.One)
		Sim.advance(0.3)
		tool = char:FindFirstChildOfClass("Tool")
		expect(ctx, tool and tool:GetAttribute("WeaponId") == "Blaster", "key 1 equips Blaster")
		Client.gamepadButton(K.ButtonR1)
		Sim.advance(0.3)
		tool = char:FindFirstChildOfClass("Tool")
		expect(ctx, tool and tool:GetAttribute("WeaponId") == "BonkBat", "R1 cycles to BonkBat")
		Client.gamepadButton(K.ButtonL1)
		Client.gamepadButton(K.ButtonL1)
		Sim.advance(0.3)
		tool = char:FindFirstChildOfClass("Tool")
		expect(ctx, tool and tool:GetAttribute("WeaponId") == "ZapWand", "L1 wraps to the last weapon (got " .. tostring(tool and tool:GetAttribute("WeaponId")) .. ")")
		local slot1 = root.WeaponBar.Hotbar.Slot1
		expect(ctx, slot1.Visible, "slot 1 visible while another weapon is equipped")
	end)
	step(ctx, "arsenal open / equip / close", function()
		clickText(ctx, "ALL", root.WeaponBar)
		expect(ctx, root.WeaponBar.Arsenal.Visible, "arsenal opens")
		local card = root.WeaponBar.Arsenal.Grid:FindFirstChild("Card_BonkBat")
		Client.click(card)
		Sim.advance(0.4)
		local tool = Client.player.Character:FindFirstChildOfClass("Tool")
		expect(ctx, tool and tool:GetAttribute("WeaponId") == "BonkBat", "arsenal card equips")
		Client.click(card)
		Sim.advance(0.4)
		tool = Client.player.Character:FindFirstChildOfClass("Tool")
		expect(ctx, tool and tool:GetAttribute("WeaponId") == "BonkBat", "clicking the equipped card keeps it equipped")
		Client.gamepadButton(K.ButtonB)
		Sim.advance(0.3)
		expect(ctx, not root.WeaponBar.Arsenal.Visible, "B closes arsenal")
	end)
	step(ctx, "abilities: keys + gamepad + cooldown", function()
		Client.log = Client.log
		local before = #Client.remoteLog
		Client.key(K.Q)
		Client.gamepadButton(K.ButtonY)
		Sim.advance(0.3)
		local used = 0
		for i = before + 1, #Client.remoteLog do
			if Client.remoteLog[i][1] == "UseAbility" then
				used += 1
			end
		end
		expect(ctx, used == 2, "Q and gamepad Y both fire UseAbility (got " .. used .. ")")
		-- server puts slot 1 on cooldown
		Client.fire("AbilityState", { slots = { "Heal", "Shockwave", "Nuke" }, levels = { 1, 1, 1 }, ready = { 1790000000 + Sim.now() + 10, 0, 0 }, nukeCharge = 20, nukeNeed = 20 })
		Sim.advance(0.5)
		local cd = Client.find(root.MatchHUD.Abilities.Slot1, function(d)
			return d:IsA("TextLabel") and d.Text ~= "" and tonumber(d.Text) ~= nil
		end)
		expect(ctx, cd ~= nil, "cooldown seconds shown")
	end)
	step(ctx, "player damage + death + respawn", function()
		local hum = Client.player.Character:FindFirstChildOfClass("Humanoid")
		hum.Health = 10
		Sim.advance(0.5)
		hum.Health = 0
		Sim.fireEvent(hum, "Died")
		Sim.advance(1.2)
		local status = Client.find(root.MatchHUD.Vitals, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "BACK IN", 1, true) ~= nil
		end)
		expect(ctx, status ~= nil and status.Visible, "respawn countdown shown")
		Client.spawnCharacter()
		Sim.advance(1)
		expect(ctx, not status.Visible, "countdown hidden after respawn")
	end)
	step(ctx, "solo run hides the squad list", function()
		server.match.members = { server.match.members[1] }
		server.pushMatch()
		Sim.advance(0.5)
		expect(ctx, not root.MatchHUD.Squad.Visible, "squad list hidden when solo")
	end)
	step(ctx, "game over -> lobby button", function()
		server.match.state = "Over"
		server.pushMatch()
		server.gameOver(false)
		Sim.advance(5)
		expect(ctx, root.GameOverPanel.Visible, "game over shows")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
		expect(ctx, root.GameOverPanel.Visible, "game over can't be dismissed by the backdrop")
		clickText(ctx, "LOBBY", root.GameOverPanel)
		Sim.advance(1)
		expect(ctx, not root.MatchHUD.Visible and root.LobbyHUD.Visible, "back in the lobby")
	end)
end

-- every menu + tab, with the main interactions, and screenshots
list.menus = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local root = ui(Client).Root
	local hud = root.LobbyHUD
	local function tab(panelName, id)
		local t = Client.find(root[panelName], function(d)
			return d.Name == "Tab_" .. id
		end)
		expect(ctx, t ~= nil, panelName .. " has tab " .. id)
		if t then
			Client.click(t)
			Sim.advance(0.8)
		end
	end
	step(ctx, "shop: weapons, select, buy, upgrade", function()
		Client.click(hud.Stations.Shop)
		Sim.advance(1)
		expect(ctx, root.ShopPanel.Visible, "shop opens")
		shot(ctx, "shop_weapons")
		local grid = Client.find(root.ShopPanel, function(d)
			return d.Name == "Grid"
		end)
		Client.click(grid.RapidBlaster)
		Sim.advance(0.5)
		shot(ctx, "shop_detail_locked")
		local coins0 = server.data.coins
		clickText(ctx, "BUY  750", root.ShopPanel)
		Sim.advance(1)
		expect(ctx, server.data.weapons.RapidBlaster == true, "bought RapidBlaster")
		expect(ctx, server.data.coins == coins0 - 750, "paid 750")
		local upgrade = Client.buttonWithText(root.ShopPanel, "UPGRADE  150")
		Client.click(grid.Blaster)
		Sim.advance(0.5)
		shot(ctx, "shop_detail_owned")
		local _ = upgrade
		Client.click(grid.PrismSniper)
		Sim.advance(0.5)
		local before = #Sim.errors()
		local b = Client.find(root.ShopPanel, function(d)
			return d:IsA("TextButton") and d:GetAttribute("Disabled") == true
		end)
		expect(ctx, b ~= nil, "unaffordable weapon has a disabled button")
		if b then
			Client.click(b)
			Sim.advance(0.5)
		end
		expect(ctx, #Sim.errors() == before, "clicking a disabled buy is safe")
		local toast = Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "Need", 1, true) == 1
		end)
		expect(ctx, toast ~= nil, "disabled buy explains why (toast)")
		Client.click(grid.BonkBat)
		Sim.advance(0.5)
		shot(ctx, "shop_detail_evolve")
	end)
	step(ctx, "shop: upgrades + boosts tabs", function()
		tab("ShopPanel", "Upgrades")
		shot(ctx, "shop_upgrades")
		local coins0 = server.data.coins
		local btn = Client.find(root.ShopPanel.Pop.Panel.Content.Upgrades, function(d)
			return d:IsA("TextButton") and d:GetAttribute("Disabled") ~= true
		end)
		Client.click(btn)
		Sim.advance(1)
		expect(ctx, server.data.coins < coins0, "upgrade bought")
		tab("ShopPanel", "Boosts")
		shot(ctx, "shop_boosts")
		Client.gamepadButton(Sim.EnumProxy.KeyCode.ButtonL1)
		Sim.advance(0.5)
		Client.click(root.Backdrop)
		Sim.advance(0.5)
	end)
	step(ctx, "powers: select, unlock, equip, upgrade, locked", function()
		Client.click(hud.Stations.Powers)
		Sim.advance(1)
		local p = root.AbilitiesPanel
		expect(ctx, p.Visible, "power studio opens")
		shot(ctx, "powers")
		local grid = Client.find(p, function(d)
			return d.Name == "Grid"
		end)
		local function action()
			return Client.find(p, function(d)
				return d.Name == "Action" and d:IsA("TextButton")
			end)
		end
		-- unlock Slay Dash (level 3, 1,200 coins)
		Client.click(grid.Dash)
		Sim.advance(0.5)
		local coins0 = server.data.coins
		expect(ctx, action() and action():GetAttribute("Disabled") ~= true, "dash can be unlocked")
		Client.click(action())
		Sim.advance(1)
		expect(ctx, server.data.abilities.Dash == 1, "dash unlocked")
		expect(ctx, server.data.coins == coins0 - Sim.envRequire(Client.services.ReplicatedStorage.Shared.Config).Abilities.Dash.Price, "paid for dash")
		-- equip it on slot 2 (E); the old slot-2 power is swapped out
		local equip2 = Client.find(p, function(d)
			return d.Name == "EquipSlot2"
		end)
		Client.click(equip2)
		Sim.advance(1)
		expect(ctx, server.data.loadout[2] == "Dash", "dash equipped on slot 2")
		expect(ctx, grid.Dash.SlotKey.Visible, "equipped tile shows its key")
		expect(ctx, not grid.Shockwave.SlotKey.Visible, "unequipped tile hides its key")
		shot(ctx, "powers_equipped")
		-- clicking the same slot again explains instead of doing nothing silently
		Client.click(equip2)
		Sim.advance(0.5)
		-- a power above your level: disabled with a reason
		Client.click(grid.Decoy)
		Sim.advance(0.5)
		expect(ctx, action():GetAttribute("Disabled") == true, "level-locked power is disabled")
		local before = #Sim.errors()
		Client.click(action())
		Sim.advance(0.5)
		expect(ctx, #Sim.errors() == before, "clicking a locked power is safe")
		local toast = Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "Unlocks at level", 1, true) == 1
		end)
		expect(ctx, toast ~= nil, "locked power explains why (toast)")
		shot(ctx, "powers_locked")
		-- upgrade Heal from the loadout strip
		Client.click(Client.find(p, function(d)
			return d.Name == "Slot1"
		end))
		Sim.advance(0.5)
		local lv0 = server.data.abilities.Heal
		Client.click(action())
		Sim.advance(1)
		expect(ctx, server.data.abilities.Heal == lv0 + 1, "heal upgraded")
		-- controller glyph fallback / touch numbers don't break anything
		Client.setInput("Gamepad")
		Sim.advance(0.3)
		Client.setInput("Touch")
		Sim.advance(0.3)
		shot(ctx, "powers_touch")
		Client.setInput("Mouse")
		Sim.advance(0.3)
		Client.click(root.Backdrop)
		Sim.advance(0.5)
		expect(ctx, not p.Visible, "power studio closes")
	end)
	step(ctx, "crates: open, skip, reveal, again, collection equip", function()
		Client.click(hud.Stations.Crates)
		Sim.advance(1)
		local p = root.CratesPanel
		expect(ctx, p.Visible, "crates panel opens")
		shot(ctx, "crates")
		local coins0 = server.data.coins
		local cards = Client.find(p, function(d)
			return d.Name == "Crates" and d:IsA("Frame") and d:FindFirstChild("Basic") ~= nil
		end)
		Client.click(cards.Basic.Open)
		Sim.advance(1.2)
		local overlay = root.CrateOverlay
		expect(ctx, overlay.Visible, "opening show starts")
		expect(ctx, server.data.coins == coins0 - 2500, "basic crate charged 2,500 coins")
		shot(ctx, "crates_spin")
		Client.click(overlay)
		Sim.advance(1)
		expect(ctx, overlay.Result.Visible, "tap skips to the result")
		shot(ctx, "crates_reveal")
		-- a crate you can't afford explains why
		Client.click(overlay.Buttons.Nice)
		Sim.advance(0.6)
		expect(ctx, not overlay.Visible, "NICE closes the show")
		Client.click(cards.Mythic.Open)
		Sim.advance(0.5)
		expect(ctx, not overlay.Visible, "unaffordable crate doesn't open")
		local toast = Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "more gems", 1, true) ~= nil
		end)
		expect(ctx, toast ~= nil, "unaffordable crate explains why")
		-- collection: the new item is preselected; equip it
		tab("CratesPanel", "Collection")
		shot(ctx, "collection")
		local id = next(server.data.cosmetics)
		local equip = Client.find(p, function(d)
			return d.Name == "Action" and d:IsA("TextButton")
		end)
		expect(ctx, Client.find(p, function(d)
			return d.Name == "Kind_Effect"
		end) ~= nil, "kind buttons exist")
		Client.click(equip)
		Sim.advance(1)
		expect(ctx, server.data.equipped.Effect == id, "equipped the new effect")
		Client.click(Client.find(p, function(d)
			return d.Name == "Kind_Skin"
		end))
		Sim.advance(0.5)
		local grid = Client.find(p, function(d)
			return d.Name == "Grid_Skin"
		end)
		expect(ctx, grid.Visible, "skins grid shows")
		Client.click(grid.SkinGold)
		Sim.advance(0.5)
		expect(ctx, equip:GetAttribute("Disabled") == true, "unowned item can't be equipped")
		shot(ctx, "collection_locked")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
	end)
	step(ctx, "rebirth: locked reason, confirm dialog, perks", function()
		Client.click(hud.Stations.Rebirth)
		Sim.advance(1)
		local p = root.RebirthPanel
		expect(ctx, p.Visible, "rebirth panel opens")
		local btn = Client.find(p, function(d)
			return d.Name == "Rebirth" and d:IsA("TextButton")
		end)
		expect(ctx, btn:GetAttribute("Disabled") == true, "rebirth locked below the level")
		Client.click(btn)
		Sim.advance(0.5)
		expect(ctx, Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "to rebirth. You're level", 1, true) ~= nil
		end) ~= nil, "locked rebirth explains why")
		shot(ctx, "rebirth_locked")
		server.data.level = 30
		server.sync()
		Sim.advance(0.5)
		expect(ctx, btn:GetAttribute("Disabled") ~= true, "rebirth unlocks at the level")
		Client.click(btn)
		Sim.advance(0.6)
		expect(ctx, root.ConfirmDialog.Visible and p.Visible, "confirm dialog over the altar")
		shot(ctx, "rebirth_confirm")
		clickText(ctx, "NOT YET", root.ConfirmDialog)
		Sim.advance(0.5)
		expect(ctx, server.data.rebirths == 0 and p.Visible, "cancel keeps everything")
		Client.click(btn)
		Sim.advance(0.6)
		clickText(ctx, "REBIRTH!", root.ConfirmDialog)
		Sim.advance(1)
		expect(ctx, server.data.rebirths == 1, "rebirthed")
		Sim.advance(6)
		Client.click(hud.Stations.Rebirth)
		Sim.advance(1)
		local buy = Client.find(p, function(d)
			return d.Name == "Buy" and d.Parent and d.Parent.Name == "CoinMagnet"
		end)
		Client.click(buy)
		Sim.advance(1)
		expect(ctx, server.data.perks.CoinMagnet == 1, "bought a perk with the token")
		shot(ctx, "rebirth_perks")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
	end)
	step(ctx, "awards: claim a tier, titles, wear", function()
		Client.click(hud.Stations.Awards)
		Sim.advance(1)
		local p = root.AchievementsPanel
		expect(ctx, p.Visible, "awards panel opens")
		local awards = Client.find(p, function(d)
			return d.Name == "Awards" and d:IsA("ScrollingFrame")
		end)
		expect(ctx, awards.Kills.LayoutOrder <= 3, "claimable rows float to the top")
		shot(ctx, "awards")
		local gems0 = server.data.gems
		Client.click(awards.Kills.Claim)
		Sim.advance(1)
		expect(ctx, server.data.achievements.Kills == 1, "claimed a tier")
		expect(ctx, server.data.gems > gems0, "got gems")
		-- give a title and wear it
		server.data.titles = { Bodyguard = true }
		server.sync()
		tab("AchievementsPanel", "Titles")
		local titles = Client.find(p, function(d)
			return d.Name == "Titles" and d:IsA("ScrollingFrame")
		end)
		Client.click(titles.Bodyguard.Wear)
		Sim.advance(1)
		expect(ctx, server.data.title == "Bodyguard", "wearing the title")
		expect(ctx, titles.Bodyguard.Wear:GetAttribute("Disabled") == true, "worn title shows WEARING")
		shot(ctx, "titles")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
	end)
	step(ctx, "outfits: buy, equip, locked reasons, preview stops when closed", function()
		local rs0 = Sim.connectionsByName().RenderStepped or 0
		Client.click(hud.Stations.Outfits)
		Sim.advance(1)
		local p = root.OutfitPanel
		expect(ctx, p.Visible, "boutique opens")
		local grid = Client.find(p, function(d)
			return d.Name == "Grid"
		end)
		local action = Client.find(p, function(d)
			return d.Name == "Action" and d:IsA("TextButton")
		end)
		Client.click(grid.Bubblegum)
		Sim.advance(0.5)
		Client.click(action)
		Sim.advance(1)
		expect(ctx, server.data.outfits.Bubblegum == true and server.data.outfit == "Bubblegum", "bought + equipped bubblegum")
		shot(ctx, "outfits")
		Client.click(grid.Classic)
		Sim.advance(0.5)
		Client.click(action)
		Sim.advance(1)
		expect(ctx, server.data.outfit == "Classic", "equipped an owned outfit")
		Client.click(grid.Angel)
		Sim.advance(0.5)
		expect(ctx, action:GetAttribute("Disabled") == true, "level-locked outfit is disabled")
		Client.click(action)
		Sim.advance(0.5)
		expect(ctx, Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "Unlocks at level 20", 1, true) == 1
		end) ~= nil, "locked outfit explains why")
		Client.click(grid.Neon)
		Sim.advance(0.5)
		expect(ctx, Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "Creator", 1, true) ~= nil
		end) == nil, "no developer text shown to players")
		shot(ctx, "outfits_locked")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
		expect(ctx, not p.Visible, "boutique closes")
		Sim.advance(0.5)
		expect(ctx, (Sim.connectionsByName().RenderStepped or 0) <= rs0, "preview animation stops when closed")
	end)
end

-- level up / evolve / rebirth moments: full takeover in the lobby, never over a fight
list.celebrate = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local root = ui(Client).Root
	step(ctx, "lobby level-up takeover, queued evolve + rebirth", function()
		Client.fire("FX", "LevelUp", 15, "Bodyguard", 450, true)
		Sim.advance(0.7)
		local o = root.Celebration
		expect(ctx, o.Visible and o.Title.Text == "LEVEL UP!", "level-up takeover shows")
		shot(ctx, "celebrate_levelup")
		Client.fire("FX", "WeaponEvolved", "Blaster")
		Client.fire("FX", "Reborn", 1, 1, "Phoenix Queen outfit + 50 gems")
		Sim.advance(3.6)
		expect(ctx, o.Visible and o.Title.Text == "EVOLVED!", "evolve plays after the level-up")
		shot(ctx, "celebrate_evolve")
		Sim.advance(3.8)
		expect(ctx, o.Visible and o.Title.Text == "REBIRTH!", "rebirth plays next")
		shot(ctx, "celebrate_rebirth")
		Sim.advance(4)
		expect(ctx, not o.Visible, "takeover ends")
	end)
	step(ctx, "match level-up is a notice, not a takeover", function()
		matchScene(ctx, server)
		local rs0 = Sim.connectionsByName().RenderStepped or 0
		Client.fire("FX", "LevelUp", 16, "Bodyguard", 470, false)
		Sim.advance(0.6)
		expect(ctx, not root.Celebration.Visible, "no takeover during a fight")
		expect(ctx, Client.find(root, function(d)
			return d:IsA("TextLabel") and string.find(d.Text, "LEVEL 16!", 1, true) == 1
		end) ~= nil, "level-up notice shows")
		shot(ctx, "celebrate_match")
		expect(ctx, (Sim.connectionsByName().RenderStepped or 0) <= rs0, "no extra per-frame work")
	end)
end


-- connections must reach a steady state: respawns and whole match cycles may not keep adding
list.leaks = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local function cycle()
		server.startMatch()
		Sim.advance(2)
		server.match.state = "Wave"
		server.match.wave = 3
		server.pushMatch()
		Sim.advance(1)
		Client.spawnCharacter()
		Sim.advance(1)
		server.match.state = "Over"
		server.pushMatch()
		server.gameOver(true)
		Sim.advance(8)
		Client.player:SetAttribute("InMatch", false)
		Sim.advance(3)
	end
	local function diff(a, b)
		local out = {}
		for name, n in b do
			local d = n - (a[name] or 0)
			if d ~= 0 then
				table.insert(out, string.format("%+d %s", d, name))
			end
		end
		table.sort(out)
		return table.concat(out, ", ")
	end
	step(ctx, "respawns don't add listeners", function()
		Client.spawnCharacter()
		Sim.advance(1)
		local c0, by0 = Sim.connectionCount(), Sim.connectionsByName()
		for _ = 1, 5 do
			Client.spawnCharacter()
			Sim.advance(1)
		end
		local c1 = Sim.connectionCount()
		expect(ctx, c1 <= c0, `connections grew over 5 respawns: {c0} -> {c1} ({diff(by0, Sim.connectionsByName())})`)
	end)
	step(ctx, "match cycles reach a steady state", function()
		cycle()
		local c0, by0 = Sim.connectionCount(), Sim.connectionsByName()
		local i0 = Sim.instanceCount()
		cycle()
		cycle()
		local c1, i1 = Sim.connectionCount(), Sim.instanceCount()
		print(string.format("  after cycle 1: %d conns %d instances; after cycle 3: %d conns %d instances", c0, i0, c1, i1))
		expect(ctx, c1 <= c0, `connections grew over 2 match cycles: {c0} -> {c1} ({diff(by0, Sim.connectionsByName())})`)
	end)
end

-- smallest text on screen for every menu + HUD at the smallest supported screens
list.readability = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local root = ui(Client).Root
	local hud = root.LobbyHUD
	local FLOOR = tonumber(os.getenv and os.getenv("UISIM_TEXT_FLOOR") or "") or 9
	local screens = {
		{ name = "phone 16:9", w = 667, h = 375, touch = true },
		{ name = "phone 19.5:9", w = 844, h = 390, touch = true },
		{ name = "720p", w = 1280, h = 720 },
	}
	local function report(label, scope)
		for _, res in screens do
			Client.setInput(if res.touch then "Touch" else "Mouse")
			Sim.setViewport(res.w, res.h)
			Sim.advance(0.4)
			local sizes = Layout.textSizes(scope())
			local small = {}
			for _, t in sizes do
				if t.px < FLOOR then
					table.insert(small, t)
				end
			end
			print(string.format("  text %-18s %-13s min %4.1fpx  under %dpx: %d", label, res.name, if sizes[1] then sizes[1].px else 0, FLOOR, #small))
			if res.name == "phone 19.5:9" then
				shot(ctx, "phone_" .. string.gsub(string.lower(label), " ", "_"))
			end
			for i = 1, math.min(#small, tonumber(os.getenv and os.getenv("UISIM_TEXT_LIST") or "") or 6) do
				local t = small[i]
				print(string.format("      %4.1fpx  %-28s %q", t.px, t.inst:GetFullName():gsub("^.-Root%.", ""):sub(1, 60), t.text:sub(1, 40)))
			end
		end
		Client.setInput("Mouse")
		Sim.setViewport(1920, 1080)
		Sim.advance(0.3)
	end
	report("lobby hud", function()
		return hud
	end)
	for _, k in { "Shop", "Powers", "Crates", "Rebirth", "Awards", "Outfits", "Quests", "Daily" } do
		Client.click(hud.Stations[k])
		Sim.advance(1)
		local open = Scenarios.openPanels(Client)[1]
		if open then
			report(k, function()
				return open
			end)
		end
		Client.key(Sim.EnumProxy.KeyCode.Escape)
		Sim.advance(0.6)
	end
	matchScene(ctx, server)
	report("match hud", function()
		return root.MatchHUD
	end)
end

-- controller: focus lands in each panel, bumpers switch tabs, B closes, A activates
list.gamepad = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	local server = enterLobby(ctx)
	local root = ui(Client).Root
	local hud = root.LobbyHUD
	local K = Sim.EnumProxy.KeyCode
	local GS = Client.services.GuiService
	Client.setInput("Gamepad")
	Sim.advance(0.5)
	local function selectedIn(panel)
		local sel = GS.SelectedObject
		return sel ~= nil and sel:IsDescendantOf(panel)
	end
	for _, k in { "Shop", "Powers", "Crates", "Rebirth", "Awards", "Outfits", "Quests", "Daily" } do
		step(ctx, "gamepad: " .. k, function()
			Client.click(hud.Stations[k])
			Sim.advance(1)
			local panel = Scenarios.openPanels(Client)[1]
			expect(ctx, panel ~= nil, k .. " opens")
			if not panel then
				return
			end
			expect(ctx, selectedIn(panel), k .. ": focus starts inside the panel")
			local p = Client.services.ReplicatedStorage and nil
			local _ = p
			local tabs = Client.find(panel, function(d)
				return d.Name == "Tabs"
			end)
			if tabs then
				local function current()
					for _, t in tabs:GetChildren() do
						if t:IsA("TextButton") and t.BackgroundTransparency == 0 then
							return t.Name
						end
					end
					return nil
				end
				local before = current()
				Client.gamepadButton(K.ButtonR1)
				Sim.advance(0.5)
				expect(ctx, current() ~= before, k .. ": R1 switches tab")
				Client.gamepadButton(K.ButtonL1)
				Sim.advance(0.5)
				expect(ctx, current() == before, k .. ": L1 switches back")
			end
			local errs = #Sim.errors()
			Client.gamepadAccept()
			Sim.advance(0.6)
			expect(ctx, #Sim.errors() == errs, k .. ": A on the focused control is safe")
			-- A may have opened a dialog (e.g. rebirth confirm): B backs out of everything
			for _ = 1, 3 do
				if #Scenarios.openPanels(Client) > 0 then
					Client.gamepadButton(K.ButtonB)
					Sim.advance(0.5)
				end
			end
			expect(ctx, #Scenarios.openPanels(Client) == 0, k .. ": B closes")
		end)
	end
	step(ctx, "gamepad: crate reveal focuses NICE", function()
		Client.click(hud.Stations.Crates)
		Sim.advance(1)
		local cards = Client.find(root.CratesPanel, function(d)
			return d.Name == "Crates" and d:IsA("Frame") and d:FindFirstChild("Basic") ~= nil
		end)
		Client.click(cards.Basic.Open)
		Sim.advance(1)
		Client.click(root.CrateOverlay)
		Sim.advance(1)
		expect(ctx, GS.SelectedObject ~= nil and GS.SelectedObject.Name == "Nice", "NICE has focus after the reveal")
		Client.gamepadAccept()
		Sim.advance(0.6)
		expect(ctx, not root.CrateOverlay.Visible, "A on NICE closes the reveal")
		Client.gamepadButton(K.ButtonB)
		Sim.advance(0.5)
	end)
	local _ = server
end

-- station prompts in the game's style: shown, tappable, hidden again
list.prompts = function(ctx)
	local Sim, Client = ctx.Sim, ctx.Client
	enterLobby(ctx)
	local root = ui(Client).Root
	local pg = Client.player.PlayerGui
	local pps = Client.services.ProximityPromptService
	local part = Sim.new("Part")
	part.Parent = Client.workspace
	local prompt = Sim.new("ProximityPrompt")
	prompt.ActionText = "Shop"
	prompt.ObjectText = "Weapon Shop"
	prompt.HoldDuration = 0
	prompt.KeyboardKeyCode = Sim.EnumProxy.KeyCode.F
	prompt.Style = Sim.EnumProxy.ProximityPromptStyle.Custom
	prompt:SetAttribute("Panel", "Shop")
	prompt.Parent = part
	step(ctx, "custom prompt shows, tap opens the shop, hides", function()
		Sim.fireEvent(pps, "PromptShown", prompt, Sim.EnumProxy.ProximityPromptInputType.Keyboard)
		Sim.advance(0.5)
		local gui = pg:FindFirstChild("PTB_Prompt")
		expect(ctx, gui ~= nil, "prompt card shows")
		local action = gui and Client.find(gui, function(d)
			return d:IsA("TextLabel") and d.Text == "SHOP"
		end)
		expect(ctx, action ~= nil, "action text shows")
		local key = gui and Client.find(gui, function(d)
			return d:IsA("TextLabel") and d.Text == "F"
		end)
		expect(ctx, key ~= nil, "key hint shows F")
		-- the renderer can't draw billboards: show the card on a screen layer for the screenshot
		if gui then
			local card = gui.Frame
			local view = Sim.new("ScreenGui")
			view.Name = "PromptPreview"
			view.Parent = pg
			card.Position = UDim2.fromOffset(820, 600)
			card.Parent = view
			Sim.advance(0.1)
			shot(ctx, "prompt")
			card.Parent = gui
			card.Position = UDim2.new()
			view:Destroy()
		end
		Client.click(gui.Frame.Pop.Card)
		Sim.advance(1)
		expect(ctx, root.ShopPanel.Visible, "tapping the card triggers the prompt")
		Client.click(root.Backdrop)
		Sim.advance(0.5)
		Sim.fireEvent(pps, "PromptHidden", prompt)
		Sim.advance(0.5)
		expect(ctx, pg:FindFirstChild("PTB_Prompt") == nil, "prompt card goes away")
		-- a default-style prompt is left to Roblox
		local plain = Sim.new("ProximityPrompt")
		plain.Parent = part
		Sim.fireEvent(pps, "PromptShown", plain, Sim.EnumProxy.ProximityPromptInputType.Keyboard)
		Sim.advance(0.3)
		expect(ctx, pg:FindFirstChild("PTB_Prompt") == nil, "default prompts are not restyled")
	end)
end

function Scenarios.run(name, ctx)
	local fn = list[name]
	assert(fn, "unknown scenario " .. tostring(name))
	print("scenario: " .. name)
	fn(ctx)
end
Scenarios.list = list

return Scenarios
