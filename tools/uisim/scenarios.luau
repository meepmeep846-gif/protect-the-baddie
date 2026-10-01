--!nocheck
-- uisim scenarios: each drives the client through a realistic flow and asserts on the UI.
local Scenarios = {}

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
		Client.key(Sim.EnumProxy.KeyCode.Return)
		Sim.advance(2)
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
		server.gameOver(false)
		Sim.advance(8)
	end)
	monkeyPanel(ctx, "game over panel", function() end)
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

function Scenarios.run(name, ctx)
	local fn = list[name]
	assert(fn, "unknown scenario " .. tostring(name))
	print("scenario: " .. name)
	fn(ctx)
end
Scenarios.list = list

return Scenarios
