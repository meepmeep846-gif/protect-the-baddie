--!nocheck
-- uisim scenario runner. Usage: lune run tools/uisim/run.luau <api.luau> <src> [scenario]
local process = require("@lune/process")
local Sim = require("./sim")
local Client = require("./client")
local FakeServer = require("./fakeserver")

local apiPath, srcPath, scenario = process.args[1], process.args[2], process.args[3] or "boot"
Sim.init(apiPath, srcPath)

local Scenarios = require("./scenarios")
Sim.trace = process.env.UISIM_TRACE ~= nil
local shotDir = process.env.UISIM_SHOTS
local ok, err = pcall(Scenarios.run, scenario, {
	Sim = Sim,
	Client = Client,
	FakeServer = FakeServer,
	src = srcPath,
	debugThreads = process.env.UISIM_THREADS ~= nil,
	shotDir = shotDir,
	fontDir = process.env.UISIM_FONTS,
})
if shotDir and #Scenarios.shots > 0 then
	local args = { process.env.UISIM_SHOOT or "tools/uisim/shoot.js", shotDir }
	for _, f in Scenarios.shots do
		table.insert(args, f)
	end
	local res = process.exec("node", args)
	print(res.stdout)
	if not res.ok then
		print(res.stderr)
	end
end
if not ok then
	print("SCENARIO CRASHED: " .. tostring(err))
end

local errors = table.clone(Sim.errors())
if not ok then
	-- a crashed scenario is a failure, and must show up in the summary line
	table.insert(errors, 1, "SCENARIO CRASHED: " .. tostring(err))
end
local warnings = Sim.warnings()
print(string.format("\n== %d error(s), %d warning(s) ==", #errors, #warnings))
for i, e in errors do
	print(string.format("\n[E%d] %s", i, e))
end
for i, w in warnings do
	print(string.format("[W%d] %s", i, w))
end
local pending = Sim.pendingWaiters()
if #pending > 0 then
	print("\nInfinite yields still pending:")
	for _, p in pending do
		print("  " .. p)
	end
end
process.exit(if #errors == 0 and ok then 0 else 1)
