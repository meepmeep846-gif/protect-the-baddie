--!nocheck
-- Renders the simulated PlayerGui to HTML (absolutely positioned divs), which shoot.js turns
-- into a PNG with headless Chromium. Approximates Roblox's 2D renderer: rects, UICorner,
-- UIStroke, UIGradient, rotation, sibling ZIndex order, clipping, TextScaled fitting, text
-- strokes. 3D (ViewportFrame) and remote images are drawn as placeholders.
local Sim = require("./sim")
local roblox = require("@lune/roblox")
local Color3, Vector2 = roblox.Color3, roblox.Vector2

local Render = {}

local data = Sim.data
local readProp = Sim.readProp
local E = Sim.EnumProxy

local FONT = {
	LuckiestGuy = { family = "'Luckiest Guy'", weight = 400, width = 0.6 },
	FredokaOne = { family = "'Fredoka'", weight = 600, width = 0.56 },
	BuilderSans = { family = "'Nunito'", weight = 600, width = 0.52 },
	BuilderSansMedium = { family = "'Nunito'", weight = 600, width = 0.52 },
	BuilderSansBold = { family = "'Nunito'", weight = 750, width = 0.53 },
	BuilderSansExtraBold = { family = "'Nunito'", weight = 850, width = 0.54 },
	GothamBold = { family = "'Nunito'", weight = 800, width = 0.56 },
}

local function esc(s)
	s = string.gsub(s, "&", "&amp;")
	s = string.gsub(s, "<", "&lt;")
	s = string.gsub(s, ">", "&gt;")
	return s
end

local function rgba(c, transparency)
	return string.format("rgba(%d,%d,%d,%.3f)", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5), 1 - (transparency or 0))
end

local function child(p, class)
	for _, c in data[p].children do
		if data[c].class == class then
			return c
		end
	end
	return nil
end

local function enabledChild(p, class)
	local c = child(p, class)
	if c and readProp(c, "Enabled") == false then
		return nil
	end
	return c
end

local function mulColor(a, b)
	return Color3.new(a.R * b.R, a.G * b.G, a.B * b.B)
end

-- CSS for a UIGradient applied to a base colour
local function gradientCss(g, base, transparency)
	local rot = readProp(g, "Rotation") or 0
	local cs = readProp(g, "Color")
	local ts = readProp(g, "Transparency")
	local offset = readProp(g, "Offset") or Vector2.zero
	local stops = {}
	local times = {}
	for _, k in cs.Keypoints do
		times[k.Time] = true
	end
	for _, k in ts.Keypoints do
		times[k.Time] = true
	end
	local sorted = {}
	for t in times do
		table.insert(sorted, t)
	end
	table.sort(sorted)
	local function colorAt(t)
		local kps = cs.Keypoints
		for i = 1, #kps - 1 do
			local a, b = kps[i], kps[i + 1]
			if t >= a.Time and t <= b.Time then
				local f = (t - a.Time) / math.max(b.Time - a.Time, 1e-6)
				return a.Value:Lerp(b.Value, f)
			end
		end
		return kps[#kps].Value
	end
	local function transAt(t)
		local kps = ts.Keypoints
		for i = 1, #kps - 1 do
			local a, b = kps[i], kps[i + 1]
			if t >= a.Time and t <= b.Time then
				local f = (t - a.Time) / math.max(b.Time - a.Time, 1e-6)
				return a.Value + (b.Value - a.Value) * f
			end
		end
		return kps[#kps].Value
	end
	local shift = (offset.X + offset.Y) * 100
	for _, t in sorted do
		local c = mulColor(base, colorAt(t))
		local tr = 1 - (1 - transparency) * (1 - transAt(t))
		table.insert(stops, string.format("%s %.1f%%", rgba(c, tr), t * 100 + shift))
	end
	return string.format("linear-gradient(%ddeg, %s)", rot + 90, table.concat(stops, ", "))
end

local function fitText(text, w, h, maxPx, font, wrapped)
	local len = math.max(#text, 1)
	local cw = font.width
	local best = 1
	for lines = 1, if wrapped then 4 else 1 do
		local byH = h / (lines * 1.12)
		local byW = (w * lines) / (len * cw)
		local s = math.min(byH, byW)
		if s > best then
			best = s
		end
	end
	return math.max(1, math.min(best, maxPx))
end

local function stripRich(s)
	s = string.gsub(s, "<font color=[\"']#?(%x+)[\"']>", function(hex)
		return "\1" .. hex .. "\2"
	end)
	s = string.gsub(s, "</font>", "\3")
	s = string.gsub(s, "<[^>]+>", "")
	return s
end

local function richHtml(s)
	s = esc(stripRich(s))
	s = string.gsub(s, "\1(%x+)\2", "<span style='color:#%1'>")
	s = string.gsub(s, "\3", "</span>")
	return s
end

local function isTextObj(p)
	return Sim.isA(p, "TextLabel") or Sim.isA(p, "TextButton") or Sim.isA(p, "TextBox")
end

local out = {}

local function emit(p, parentAbs, depth)
	if not readProp(p, "Visible") then
		return
	end
	local pos, size, k = Sim.rect(p)
	local x, y = pos.X - parentAbs.X, pos.Y - parentAbs.Y
	local w, h = size.X, size.Y
	local styles = {
		"position:absolute",
		string.format("left:%.1fpx", x),
		string.format("top:%.1fpx", y),
		string.format("width:%.1fpx", w),
		string.format("height:%.1fpx", h),
		string.format("z-index:%d", readProp(p, "ZIndex") or 1),
	}
	local rot = readProp(p, "Rotation") or 0
	if rot ~= 0 then
		table.insert(styles, string.format("transform:rotate(%.2fdeg)", rot))
	end
	local corner = child(p, "UICorner")
	if corner then
		local r = readProp(corner, "CornerRadius")
		local px = r.Scale * math.min(w, h) + r.Offset * k
		table.insert(styles, string.format("border-radius:%.1fpx", math.min(px, math.min(w, h) / 2)))
	end
	local bgT = readProp(p, "BackgroundTransparency") or 0
	local bg = readProp(p, "BackgroundColor3")
	local grad = enabledChild(p, "UIGradient")
	if bgT < 1 and bg then
		if grad and not isTextObj(p) then
			table.insert(styles, "background:" .. gradientCss(grad, bg, bgT))
		else
			table.insert(styles, "background:" .. rgba(bg, bgT))
		end
	end
	if Sim.isA(p, "CanvasGroup") then
		table.insert(styles, string.format("opacity:%.3f", 1 - (readProp(p, "GroupTransparency") or 0)))
	end
	if readProp(p, "ClipsDescendants") or Sim.isA(p, "ScrollingFrame") then
		table.insert(styles, "overflow:hidden")
	end
	-- border stroke
	local shadows = {}
	for _, c in data[p].children do
		if data[c].class == "UIStroke" and readProp(c, "Enabled") ~= false and readProp(c, "ApplyStrokeMode") == E.ApplyStrokeMode.Border then
			local t = (readProp(c, "Thickness") or 1) * k
			table.insert(shadows, string.format("0 0 0 %.1fpx %s", t, rgba(readProp(c, "Color"), readProp(c, "Transparency"))))
		end
	end
	if #shadows > 0 then
		table.insert(styles, "box-shadow:" .. table.concat(shadows, ","))
	end
	local inner = ""
	if isTextObj(p) then
		local text = readProp(p, "Text") or ""
		if Sim.isA(p, "TextBox") and text == "" then
			text = readProp(p, "PlaceholderText") or ""
		end
		if text ~= "" then
			local fontEnum = readProp(p, "Font")
			local font = FONT[fontEnum and fontEnum.Name or ""] or FONT.FredokaOne
			local tsc = child(p, "UITextSizeConstraint")
			local maxPx = if tsc then (readProp(tsc, "MaxTextSize") or 100) * k else 100 * k
			local fs
			if readProp(p, "TextScaled") then
				fs = fitText(stripRich(text), w, h, maxPx, font, readProp(p, "TextWrapped") ~= false)
			else
				fs = (readProp(p, "TextSize") or 14) * k
			end
			local color = readProp(p, "TextColor3") or Color3.new(1, 1, 1)
			if Sim.isA(p, "TextBox") and readProp(p, "Text") == "" then
				color = readProp(p, "PlaceholderColor3") or color
			end
			local tt = readProp(p, "TextTransparency") or 0
			local ax = readProp(p, "TextXAlignment")
			local ay = readProp(p, "TextYAlignment")
			local justify = if ax == E.TextXAlignment.Left then "flex-start" elseif ax == E.TextXAlignment.Right then "flex-end" else "center"
			local align = if ay == E.TextYAlignment.Top then "flex-start" elseif ay == E.TextYAlignment.Bottom then "flex-end" else "center"
			local tStyle = {
				"position:absolute",
				"inset:0",
				"display:flex",
				"justify-content:" .. justify,
				"align-items:" .. align,
				"text-align:" .. (if ax == E.TextXAlignment.Left then "left" elseif ax == E.TextXAlignment.Right then "right" else "center"),
				"font-family:" .. font.family,
				"font-weight:" .. font.weight,
				string.format("font-size:%.1fpx", fs),
				"line-height:1.08",
				"color:" .. rgba(color, tt),
				"white-space:" .. (if readProp(p, "TextWrapped") then "normal" else "nowrap"),
				"overflow-wrap:anywhere",
				"white-space:pre-line",
			}
			for _, c in data[p].children do
				if data[c].class == "UIStroke" and readProp(c, "Enabled") ~= false and readProp(c, "ApplyStrokeMode") ~= E.ApplyStrokeMode.Border then
					local t = (readProp(c, "Thickness") or 1) * k
					local st = math.max(tt, readProp(c, "Transparency") or 0)
					table.insert(tStyle, string.format("-webkit-text-stroke:%.1fpx %s", t * 2, rgba(readProp(c, "Color"), st)))
					table.insert(tStyle, "paint-order:stroke fill")
				end
			end
			if grad then
				-- gradient-tinted text
				table.insert(tStyle, "background:" .. gradientCss(grad, color, tt))
				table.insert(tStyle, "-webkit-background-clip:text")
				table.insert(tStyle, "color:transparent")
			end
			inner = string.format("<div style=\"%s\">%s</div>", table.concat(tStyle, ";"), if readProp(p, "RichText") then "<span>" .. richHtml(text) .. "</span>" else esc(text))
		end
	elseif Sim.isA(p, "ImageLabel") or Sim.isA(p, "ImageButton") then
		local img = readProp(p, "Image") or ""
		if string.find(img, "rbxthumb", 1, true) then
			inner = "<div style='position:absolute;inset:8%;border-radius:50%;background:radial-gradient(circle at 50% 35%, #ffd5b8 0 28%, #6b4fa8 29% 100%)'></div>"
		elseif img ~= "" then
			inner = "<div style='position:absolute;inset:0;background:repeating-linear-gradient(45deg,rgba(255,255,255,.08) 0 6px,transparent 6px 12px)'></div>"
		end
	elseif Sim.isA(p, "ViewportFrame") then
		inner = string.format("<div style='position:absolute;inset:0;display:flex;align-items:center;justify-content:center;color:rgba(255,255,255,.35);font:700 %dpx Nunito'>3D</div>", math.max(10, math.floor(h * 0.18)))
	end
	table.insert(out, string.format("<div data-n=\"%s\" style=\"%s\">%s", esc(data[p].name), table.concat(styles, ";"), inner))
	-- children, sibling order by ZIndex then insertion
	local kids = {}
	for i, c in data[p].children do
		if Sim.isA(c, "GuiObject") then
			table.insert(kids, { c = c, i = i, z = readProp(c, "ZIndex") or 1 })
		end
	end
	table.sort(kids, function(a, b)
		if a.z ~= b.z then
			return a.z < b.z
		end
		return a.i < b.i
	end)
	for _, e in kids do
		emit(e.c, pos, depth + 1)
	end
	table.insert(out, "</div>")
end

-- opts.background: "world" (busy fake scene) | "dark"
function Render.html(playerGui, opts)
	opts = opts or {}
	out = {}
	local vp = Sim.viewport
	local fontDir = opts.fontDir
	table.insert(out, "<!doctype html><html><head><meta charset='utf-8'><style>")
	table.insert(out, string.format("@font-face{font-family:'Luckiest Guy';src:url('file://%s/LuckiestGuy.ttf')}", fontDir))
	table.insert(out, string.format("@font-face{font-family:'Fredoka';src:url('file://%s/Fredoka.ttf');font-weight:300 700}", fontDir))
	table.insert(out, string.format("@font-face{font-family:'Nunito';src:url('file://%s/Nunito.ttf');font-weight:200 1000}", fontDir))
	table.insert(out, "html,body{margin:0;padding:0;overflow:hidden}")
	table.insert(out, string.format("#vp{position:relative;width:%dpx;height:%dpx;overflow:hidden}", vp.X, vp.Y))
	table.insert(out, "#world{position:absolute;inset:0;background:linear-gradient(180deg,#8fd3ff 0%,#ffc9e9 46%,#5bd17a 47%,#3c9b57 100%)}")
	table.insert(out, "#world i{position:absolute;display:block;border-radius:8px}")
	table.insert(out, string.format("#topbar{position:absolute;left:0;top:0;width:100%%;height:%dpx;background:rgba(0,0,0,.25)}", Sim.topInset))
	table.insert(out, "</style></head><body><div id='vp'><div id='world'>")
	-- a few props so HUD contrast is judged against a busy scene
	local props = {
		"left:8%;top:30%;width:9%;height:22%;background:#ff7ac8",
		"left:60%;top:24%;width:14%;height:28%;background:#7b2cff",
		"left:78%;top:38%;width:6%;height:14%;background:#ffd23f",
		"left:30%;top:52%;width:22%;height:6%;background:#e8e2f5",
		"left:44%;top:40%;width:5%;height:12%;background:#2a1a4a;border-radius:40% 40% 8px 8px",
		"left:20%;top:62%;width:8%;height:10%;background:#29e0ff",
		"left:70%;top:66%;width:10%;height:8%;background:#ff3b5c",
	}
	for _, s in props do
		table.insert(out, "<i style='" .. s .. "'></i>")
	end
	table.insert(out, "</div>")
	if opts.blur then
		table.insert(out, "<style>#world{filter:blur(6px)}</style>")
	end
	table.insert(out, "<div id='topbar'></div>")
	local guis = {}
	for _, g in playerGui:GetChildren() do
		if g:IsA("ScreenGui") and readProp(g, "Enabled") ~= false then
			table.insert(guis, g)
		end
	end
	table.sort(guis, function(a, b)
		return (readProp(a, "DisplayOrder") or 0) < (readProp(b, "DisplayOrder") or 0)
	end)
	for _, g in guis do
		local gpos = Sim.rect(g)
		table.insert(out, string.format("<div data-gui=\"%s\" style=\"position:absolute;left:0;top:%.1fpx;width:%dpx;height:%dpx\">", esc(g.Name), gpos.Y, vp.X, vp.Y - gpos.Y))
		for _, c in g:GetChildren() do
			if c:IsA("GuiObject") then
				emit(c, gpos, 1)
			end
		end
		table.insert(out, "</div>")
	end
	table.insert(out, "</div></body></html>")
	return table.concat(out, "\n")
end

return Render
