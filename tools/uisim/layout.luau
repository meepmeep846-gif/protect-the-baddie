--!nocheck
-- Layout checks for uisim: at a given viewport, find HUD blocks that leave the screen or
-- overlap each other, and panels that don't fit.
--
-- A "block" is a rendered direct child of a HUD container (LobbyHUD, MatchHUD, WeaponBar...)
-- or an open panel. Blocks can opt out of overlap checks with the attribute AllowOverlap.
local Sim = require("./sim")

local Layout = {}

Layout.RESOLUTIONS = {
	{ name = "1080p 16:9", w = 1920, h = 1080 },
	{ name = "720p 16:9", w = 1280, h = 720 },
	{ name = "1440p 16:9", w = 2560, h = 1440 },
	{ name = "4K 16:9", w = 3840, h = 2160 },
	{ name = "16:10", w = 1680, h = 1050 },
	{ name = "4:3", w = 1024, h = 768 },
	{ name = "21:9", w = 2560, h = 1080 },
	{ name = "small window", w = 1100, h = 640 },
	{ name = "phone 19.5:9", w = 844, h = 390, touch = true },
	{ name = "phone 16:9", w = 667, h = 375, touch = true },
	{ name = "tablet 4:3", w = 1024, h = 768, touch = true },
}

local function rectOf(g)
	local pos, size = Sim.rect(g)
	return pos.X, pos.Y, pos.X + size.X, pos.Y + size.Y
end

local function overlap(a, b, tol)
	local ax1, ay1, ax2, ay2 = rectOf(a)
	local bx1, by1, bx2, by2 = rectOf(b)
	local w = math.min(ax2, bx2) - math.max(ax1, bx1)
	local h = math.min(ay2, by2) - math.max(ay1, by1)
	return w > tol and h > tol, w, h
end

-- blocks: list of GuiObjects; screenGui gives the bounds
function Layout.check(blocks, screenGui, opts)
	opts = opts or {}
	local problems = {}
	local sx1, sy1, sx2, sy2 = rectOf(screenGui)
	if opts.bounds then
		sx1, sy1, sx2, sy2 = table.unpack(opts.bounds)
	end
	local tol = opts.tolerance or 2
	for _, b in blocks do
		local x1, y1, x2, y2 = rectOf(b)
		if x2 - x1 > 0 and y2 - y1 > 0 then
			if x1 < sx1 - tol or y1 < sy1 - tol or x2 > sx2 + tol or y2 > sy2 + tol then
				table.insert(problems, string.format("OFFSCREEN %s  [%d,%d - %d,%d] screen [%d,%d - %d,%d]", b.Name, x1, y1, x2, y2, sx1, sy1, sx2, sy2))
			end
		end
	end
	for i = 1, #blocks do
		for j = i + 1, #blocks do
			local a, b = blocks[i], blocks[j]
			if not a:GetAttribute("AllowOverlap") and not b:GetAttribute("AllowOverlap") then
				local hit, w, h = overlap(a, b, tol)
				if hit then
					table.insert(problems, string.format("OVERLAP %s x %s (%dx%d)", a.Name, b.Name, w, h))
				end
			end
		end
	end
	return problems
end

-- rendered direct children of the given containers
function Layout.blocksOf(containers)
	local out = {}
	for _, c in containers do
		if c and Sim.isRendered(c) then
			for _, child in c:GetChildren() do
				if child:IsA("GuiObject") and Sim.isRendered(child) then
					local _, size = Sim.rect(child)
					if size.X > 0 and size.Y > 0 then
						table.insert(out, child)
					end
				end
			end
		end
	end
	return out
end

-- estimated on-screen text size (px) of every visible text object under `root`, the same way
-- the renderer sizes text: TextScaled fits the box (capped by UITextSizeConstraint), otherwise
-- TextSize; both scaled by the UI scale.
local EM = { LuckiestGuy = 0.53, BuilderSans = 0.53, BuilderSansBold = 0.53, BuilderSansExtraBold = 0.53 }
local function stripRich(t)
	return (string.gsub(t, "<[^>]+>", ""))
end
function Layout.textSizes(root)
	local out = {}
	for _, d in root:GetDescendants() do
		if (d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox")) and Sim.isRendered(d) then
			local text = stripRich(d.Text or "")
			if text ~= "" and (d.TextTransparency or 0) < 0.9 then
				local _, size, k = Sim.rect(d)
				if size.X > 1 and size.Y > 1 then
					local px
					if d.TextScaled then
						local tsc = d:FindFirstChildOfClass("UITextSizeConstraint")
						local maxPx = (if tsc then tsc.MaxTextSize else 100) * (k or 1)
						local em = EM[d.Font and d.Font.Name or ""] or 0.58
						local best = 1
						for lines = 1, if d.TextWrapped then 4 else 1 do
							best = math.max(best, math.min(size.Y / (lines * 1.12), (size.X * lines) / (#text * em)))
						end
						px = math.min(best, maxPx)
					else
						px = (d.TextSize or 14) * (k or 1)
					end
					table.insert(out, { inst = d, px = px, text = text })
				end
			end
		end
	end
	table.sort(out, function(a, b)
		return a.px < b.px
	end)
	return out
end

function Layout.describe(g)
	local pos, size = Sim.rect(g)
	return string.format("%s @ (%d,%d) %dx%d", g.Name, pos.X, pos.Y, size.X, size.Y)
end

return Layout
