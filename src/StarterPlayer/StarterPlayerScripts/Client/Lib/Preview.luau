-- Preview: live 3D weapon models in ViewportFrames (shop, hotbar, celebrations), framed to fit.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local WeaponModels = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("WeaponModels"))

local Preview = {}

local spinning = {} -- [viewport] = { model, center, phase, speed }
local spinConn = nil

-- put weapon `id` in `vp` (no-op if it already shows the same weapon / skin / evolution)
-- opts: evolved, skin, angle ("side" | "three-quarter"), padding (1 = snug)
function Preview.weapon(vp, id, opts)
	opts = opts or {}
	local key = `{id}:{opts.evolved == true}:{opts.skin or ""}:{opts.angle or ""}`
	if vp:GetAttribute("PreviewKey") == key then
		return spinning[vp] and spinning[vp].model
	end
	spinning[vp] = nil
	vp:ClearAllChildren()
	vp:SetAttribute("PreviewKey", key)
	local ok, model = pcall(WeaponModels.preview, id, { evolved = opts.evolved, skin = opts.skin })
	if not ok or not model then
		return nil
	end
	local cf, size = model:GetBoundingBox()
	local center = cf.Position
	model.PrimaryPart = nil
	model.WorldPivot = CFrame.new(center)
	model.Parent = vp
	local cam = Instance.new("Camera")
	cam.FieldOfView = 30
	local dist = math.max(size.X, size.Y, size.Z) / (2 * math.tan(math.rad(15))) * (opts.padding or 1.12)
	local offset = if opts.angle == "side" then Vector3.new(dist, dist * 0.16, 0) else Vector3.new(dist, dist * 0.15, dist * 0.2)
	cam.CFrame = CFrame.lookAt(center + offset, center)
	cam.Parent = vp
	vp.CurrentCamera = cam
	vp:SetAttribute("Center", center)
	return model
end

-- slowly turn the model in `vp` while the viewport is on screen
function Preview.spin(vp, speed)
	local model = vp:FindFirstChildOfClass("Model")
	if not model then
		return
	end
	spinning[vp] = { model = model, center = vp:GetAttribute("Center") or model:GetPivot().Position, phase = math.random() * 6, speed = speed or 0.7 }
	if not spinConn then
		spinConn = RunService.RenderStepped:Connect(function(dt)
			local any = false
			for v, s in spinning do
				if not v.Parent or s.model.Parent ~= v then
					spinning[v] = nil
				elseif v.Visible and v:FindFirstAncestorWhichIsA("LayerCollector") then
					any = true
					s.phase += dt * s.speed
					s.model:PivotTo(CFrame.new(s.center) * CFrame.Angles(0, s.phase, 0) * CFrame.Angles(0, 0, math.sin(s.phase * 1.3) * 0.06))
				end
			end
			if not any and next(spinning) == nil and spinConn then
				spinConn:Disconnect()
				spinConn = nil
			end
		end)
	end
end

function Preview.stop(vp)
	spinning[vp] = nil
end

return Preview
