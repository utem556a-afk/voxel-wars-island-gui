-- Voxel Wars Island GUI (ScriptNow UI v1) - fixed & improved
-- Fixes: forward-reference (screenCenter/worldToScreen), stale Camera, config Color3 serialization,
-- missing FOV/visible-only controls, safer Drawing/Highlight cleanup, better bot filtering.

local SN = loadstring(game:HttpGet("https://scriptnow.net/ui/v1.luau"))()

local KEY = "SN_VoxelWars_IslandGUI"
local run = (getgenv()[KEY] or 0) + 1
getgenv()[KEY] = run
local function alive() return getgenv()[KEY] == run end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Stats = game:GetService("Stats")
local LP = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local function getCamera()
	local cam = workspace.CurrentCamera
	if cam then Camera = cam end
	return Camera
end

workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	local cam = workspace.CurrentCamera
	if cam then Camera = cam end
end)

local cfg = {
	aimbot = false,
	aimMode = "Hold", -- Hold / Always
	aimPart = "Head",
	aimTarget = "Both", -- Players / Bots / Both
	aimFov = 180,
	aimSmooth = 5,
	teamCheck = true,
	aimVisibleOnly = false,
	showFov = true,
	espBox = false,
	espNames = true,
	espHealth = true,
	tracers = false,
	tracerOrigin = "Bottom", -- Bottom / Top / Mouse
	tracerPart = "Body", -- Head / Torso / Body
	targetMode = "Both", -- Players / Bots / Both (visuals)
	chams = false,
	chamColor = {R = 255, G = 90, B = 90},
	chamTeamColor = true,
	chamTransparency = 0.5,
	maxDistance = 2500,
}

local state = {
	fps = 0, ping = 0, frames = 0, fpsAcc = 0,
	esp = {}, -- [model] = {box, boxOutline, name, hp, tracer, hl}
	conns = {},
	fovCircle = nil,
}

local function color3FromCfg(c, fallback)
	if typeof(c) == "Color3" then return c end
	if type(c) == "table" then
		local r = tonumber(c.R or c.r or 255) or 255
		local g = tonumber(c.G or c.g or 255) or 255
		local b = tonumber(c.B or c.b or 255) or 255
		if r > 1 or g > 1 or b > 1 then return Color3.fromRGB(r, g, b) end
		return Color3.new(r, g, b)
	end
	return fallback or Color3.fromRGB(255, 90, 90)
end

local function cfgColorToTable(c)
	local c3 = color3FromCfg(c, Color3.fromRGB(255, 90, 90))
	return {R = math.floor(c3.R * 255 + 0.5), G = math.floor(c3.G * 255 + 0.5), B = math.floor(c3.B * 255 + 0.5)}
end

local function screenCenter()
	local cam = getCamera()
	local vp = (cam and cam.ViewportSize) or Vector2.new(1920, 1080)
	return Vector2.new(vp.X / 2, vp.Y / 2)
end

local function worldToScreen(pos)
	local cam = getCamera()
	if not cam then return Vector2.new(-1000, -1000), false, 0 end
	local v3, on = cam:WorldToViewportPoint(pos)
	return Vector2.new(v3.X, v3.Y), on, v3.Z
end

local function getRoot(model)
	if not model then return nil end
	return model:FindFirstChild("HumanoidRootPart")
		or model:FindFirstChild("Torso")
		or model:FindFirstChild("UpperTorso")
		or model:FindFirstChildWhichIsA("BasePart")
end

local function getHumanoid(model)
	if not model then return nil end
	local hum = model:FindFirstChildOfClass("Humanoid")
	return hum
end

local function isAliveModel(model)
	local hum = getHumanoid(model)
	return hum and hum.Health > 0
end

local function isVisible(targetPart, targetModel)
	if not cfg.aimVisibleOnly then return true end
	local cam = getCamera()
	if not cam or not targetPart then return false end
	local origin = cam.CFrame.Position
	local dir = targetPart.Position - origin
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = {cam}
	if LP and LP.Character then table.insert(ignore, LP.Character) end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	local res = workspace:Raycast(origin, dir, params)
	if not res then return true end
	local inst = res.Instance
	return inst and targetModel and inst:IsDescendantOf(targetModel)
end

local function getAimPart(model)
	if not model then return nil end
	local name = cfg.aimPart
	if name == "Nearest" then
		local center = screenCenter()
		local best, bestD = nil, math.huge
		for _, n in ipairs({"Head","UpperTorso","Torso","HumanoidRootPart","LowerTorso"}) do
			local p = model:FindFirstChild(n)
			if p and p:IsA("BasePart") then
				local sp, on, z = worldToScreen(p.Position)
				if on and z > 0 then
					local d = (Vector2.new(sp.X, sp.Y) - center).Magnitude
					if d < bestD then bestD = d; best = p end
				end
			end
		end
		return best or getRoot(model)
	end
	local part = model:FindFirstChild(name)
	if part and part:IsA("BasePart") then return part end
	if name == "Head" then return model:FindFirstChild("Head") or getRoot(model) end
	return model:FindFirstChild("Torso") or model:FindFirstChild("UpperTorso") or getRoot(model)
end

local function getTracerPart(model)
	local p = cfg.tracerPart
	if p == "Head" then
		return model:FindFirstChild("Head") or getRoot(model)
	elseif p == "Torso" then
		return model:FindFirstChild("Torso") or model:FindFirstChild("UpperTorso") or getRoot(model)
	end
	return getRoot(model)
end

local function sameTeam(plr)
	if not cfg.teamCheck then return false end
	if not plr or not LP then return false end
	if LP.Team and plr.Team then return LP.Team == plr.Team end
	if LP.TeamColor and plr.TeamColor then return LP.TeamColor == plr.TeamColor end
	return false
end

local function isEnemyPlayer(plr)
	if plr == LP then return false end
	if not plr.Character then return false end
	if not isAliveModel(plr.Character) then return false end
	if sameTeam(plr) then return false end
	return true
end

local function getPlayerTargets()
	local out = {}
	for _, plr in ipairs(Players:GetPlayers()) do
		if isEnemyPlayer(plr) then
			out[#out+1] = {model = plr.Character, player = plr, kind = "Player"}
		end
	end
	return out
end

local function isPlayerCharacter(model)
	if not model then return false end
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character == model then return true end
	end
	return false
end

local botCache = {t = 0, list = {}}
local function getBotTargets()
	local now = os.clock()
	if now - botCache.t < 0.5 then return botCache.list end
	local out = {}
	local seen = {}
	local function add(model)
		if not model or seen[model] then return end
		if not model:IsA("Model") then return end
		if isPlayerCharacter(model) then return end
		local hum = getHumanoid(model)
		local root = getRoot(model)
		if not hum or not root or hum.Health <= 0 then return end
		seen[model] = true
		out[#out+1] = {model = model, player = nil, kind = "Bot"}
	end

	-- Voxel Wars confirmed container
	local botRigs = workspace:FindFirstChild("BotRigs")
	if botRigs then
		for _, m in ipairs(botRigs:GetChildren()) do
			if m:IsA("Model") then add(m) end
		end
	end
	-- common bot containers (general)
	for _, name in ipairs({"Bots", "Enemies", "NPCs", "Zombies", "Mobs", "BotFolder", "Live", "Units"}) do
		local folder = workspace:FindFirstChild(name)
		if folder then
			for _, d in ipairs(folder:GetDescendants()) do
				if d:IsA("Model") and d:FindFirstChildOfClass("Humanoid") then add(d) end
			end
		end
	end
	-- fallback: bounded scan only when no known container had bots
	if #out == 0 then
		local n = 0
		for _, d in ipairs(workspace:GetDescendants()) do
			if d:IsA("Model") and d:FindFirstChildOfClass("Humanoid") then
				add(d)
				n = n + 1
				if n > 250 then break end
			end
		end
	end
	botCache.list = out
	botCache.t = now
	return out
end

local function getTargetsFor(mode)
	local out = {}
	if mode == "Players" or mode == "Both" then
		for _, t in ipairs(getPlayerTargets()) do out[#out+1] = t end
	end
	if mode == "Bots" or mode == "Both" then
		for _, t in ipairs(getBotTargets()) do out[#out+1] = t end
	end
	return out
end

local function tracerOriginPos()
	local cam = getCamera()
	local vp = (cam and cam.ViewportSize) or Vector2.new(1920, 1080)
	if cfg.tracerOrigin == "Top" then return Vector2.new(vp.X / 2, 0) end
	if cfg.tracerOrigin == "Mouse" then
		local ok, m = pcall(function() return UIS:GetMouseLocation() end)
		if ok and m then return Vector2.new(m.X, m.Y) end
	end
	return Vector2.new(vp.X / 2, vp.Y)
end

local drawingOk = false
pcall(function()
	local l = Drawing.new("Line")
	l.Visible = false
	l:Remove()
	drawingOk = true
end)

local function newDrawing(kind, props)
	if not drawingOk then return nil end
	local ok, obj = pcall(function() return Drawing.new(kind) end)
	if not ok or not obj then return nil end
	for k, v in pairs(props or {}) do
		pcall(function() obj[k] = v end)
	end
	return obj
end

local function removeDrawing(obj)
	if obj then pcall(function() obj:Remove() end) end
end

local function getUiParent()
	local p = nil
	pcall(function() if gethui then p = gethui() end end)
	if p then return p end
	local ok, cg = pcall(function() return game:GetService("CoreGui") end)
	if ok and cg then return cg end
	return LP:FindFirstChildOfClass("PlayerGui") or LP:WaitForChild("PlayerGui")
end

local function ensureEsp(model)
	local e = state.esp[model]
	if e then return e end
	e = {}
	if drawingOk then
		e.boxOutline = newDrawing("Square", {Thickness=3, Filled=false, Transparency=1, Visible=false, Color=Color3.new(0,0,0), ZIndex=1})
		e.box = newDrawing("Square", {Thickness=1, Filled=false, Transparency=1, Visible=false, ZIndex=2})
		e.name = newDrawing("Text", {Size=13, Center=true, Outline=true, Visible=false, Transparency=1, ZIndex=3})
		e.hp = newDrawing("Text", {Size=12, Center=true, Outline=true, Visible=false, Transparency=1, ZIndex=3})
		e.tracer = newDrawing("Line", {Thickness=1, Transparency=1, Visible=false, ZIndex=2})
	end
	local ok, hl = pcall(function()
		local h = Instance.new("Highlight")
		h.Name = "SN_Cham"
		h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		h.FillTransparency = 0.5
		h.OutlineTransparency = 0
		h.Enabled = false
		h.Adornee = model
		h.Parent = getUiParent()
		return h
	end)
	e.hl = ok and hl or nil
	state.esp[model] = e
	return e
end

local function hideEsp(e)
	if not e then return end
	for _, k in ipairs({"box","boxOutline","name","hp","tracer"}) do
		if e[k] then pcall(function() e[k].Visible = false end) end
	end
	if e.hl then pcall(function() e.hl.Enabled = false end) end
end

local function removeEsp(model)
	local e = state.esp[model]
	if not e then return end
	for _, k in ipairs({"box","boxOutline","name","hp","tracer"}) do
		removeDrawing(e[k])
		e[k] = nil
	end
	if e.hl then pcall(function() e.hl:Destroy() end) e.hl = nil end
	state.esp[model] = nil
end

local function clearDeadEsp()
	for model, _ in pairs(state.esp) do
		if not model or not model.Parent or not getHumanoid(model) then
			removeEsp(model)
		end
	end
end

local function isTargetModeEnabled(mode, kind)
	return mode == "Both" or mode == kind .. "s" or mode == kind
end

local function getModelName(model, player)
	if player then return player.DisplayName or player.Name end
	return model and model.Name or "Bot"
end

local function modelColor(model, player)
	if player and player.TeamColor then
		local ok, c = pcall(function() return player.TeamColor.Color end)
		if ok and typeof(c) == "Color3" then return c end
	end
	if model then
		-- some NPCs use TeamColor attribute/brickcolor-like hints
		local tc = model:GetAttribute("TeamColor")
		if typeof(tc) == "BrickColor" then return tc.Color end
	end
	return Color3.fromRGB(255, 90, 90)
end

local function playerCount()
	local n = 0
	for _ in ipairs(Players:GetPlayers()) do n = n + 1 end
	return n
end

local function cleanup()
	aimHeld = false
	for model, _ in pairs(state.esp) do
		removeEsp(model)
	end
	removeDrawing(state.fovCircle)
	state.fovCircle = nil
	for _, c in ipairs(state.conns) do
		pcall(function() c:Disconnect() end)
	end
	state.conns = {}
end

local function getTargetsRaw()
	local players = getPlayerTargets()
	local bots = getBotTargets()
	return players, bots
end

local function getClosestTarget(mode)
	local center = screenCenter()
	local best, bestPart, bestDist = nil, nil, math.huge
	local cam = getCamera()
	local camPos = cam and cam.CFrame.Position or Vector3.zero

	for _, t in ipairs(getTargetsFor(mode)) do
		local model = t.model
		local hum = getHumanoid(model)
		local part = getAimPart(model)
		if model and hum and hum.Health > 0 and part then
			local d3 = (part.Position - camPos).Magnitude
			if d3 <= cfg.maxDistance then
				local sp, on, z = worldToScreen(part.Position)
				if on and z > 0 then
					local d2 = (Vector2.new(sp.X, sp.Y) - center).Magnitude
					if d2 <= cfg.aimFov and d2 < bestDist then
						if isVisible(part, model) then
							best = t
							bestPart = part
							bestDist = d2
						end
					end
				end
			end
		end
	end
	return best, bestPart, bestDist
end

local aimHeld = false
local function isAimActive()
	if not cfg.aimbot then return false end
	if cfg.aimMode == "Always" then return true end
	-- Hold mode: RMB
	return aimHeld
end

local function aimStep()
	if not isAimActive() then return end
	local cam = getCamera()
	if not cam then return end
	local t, part = getClosestTarget(cfg.aimTarget)
	if not t or not part then return end
	local toPos = part.Position
	local camPos = cam.CFrame.Position
	local targetCF = CFrame.new(camPos, toPos)
	local smooth = math.clamp(tonumber(cfg.aimSmooth) or 5, 1, 20)
	local alpha = math.clamp(1 / smooth, 0.05, 1)
	cam.CFrame = cam.CFrame:Lerp(targetCF, alpha)
end

local function updateFovCircle()
	if not drawingOk then return end
	if not state.fovCircle then
		state.fovCircle = newDrawing("Circle", {Thickness=1, Filled=false, Transparency=1, NumSides=64, Visible=false, ZIndex=10})
	end
	local c = state.fovCircle
	if not c then return end
	if cfg.showFov and cfg.aimbot then
		pcall(function()
			c.Visible = true
			c.Radius = cfg.aimFov
			c.Position = screenCenter()
			c.Color = isAimActive() and Color3.fromRGB(255, 80, 80) or Color3.fromRGB(255, 255, 255)
		end)
	else
		pcall(function() c.Visible = false end)
	end
end

local function updateVisuals()
	updateFovCircle()
	clearDeadEsp()

	local mode = cfg.targetMode or cfg.tracerTarget or "Both"
	local wantPlayers = (mode == "Players" or mode == "Both")
	local wantBots = (mode == "Bots" or mode == "Both")

	-- collect active targets for visuals
	local active = {}
	local cam = getCamera()
	local camPos = cam and cam.CFrame.Position or Vector3.zero

	local function handle(t)
		local model = t.model
		if not model or not model.Parent then return end
		local hum = getHumanoid(model)
		local root = getRoot(model)
		if not hum or not root or hum.Health <= 0 then
			removeEsp(model)
			return
		end
		local dist = (root.Position - camPos).Magnitude
		if dist > cfg.maxDistance then
			local e = state.esp[model]
			if e then hideEsp(e) end
			return
		end

		active[model] = true
		local e = ensureEsp(model)
		local color = (cfg.chamTeamColor and modelColor(model, t.player)) or color3FromCfg(cfg.chamColor)
		local showBox = cfg.espBox and drawingOk
		local showTrace = cfg.tracers and drawingOk
		local showCham = cfg.chams

		-- compute screen box
		local spRoot, onRoot, zRoot = worldToScreen(root.Position)
		local head = model:FindFirstChild("Head")
		local topPos = (head and (head.Position + Vector3.new(0, 0.8, 0))) or (root.Position + Vector3.new(0, 3, 0))
		local botPos = root.Position - Vector3.new(0, 3, 0)
		local spTop, onTop = worldToScreen(topPos)
		local spBot, onBot = worldToScreen(botPos)
		local on = onRoot and onTop and onBot and zRoot > 0

		if (showBox or cfg.espNames or cfg.espHealth) and on then
			local h = math.abs(spBot.Y - spTop.Y)
			local w = math.clamp(h * 0.55, 20, 400)
			local x = spRoot.X - (w / 2)
			local y = spTop.Y
			if e.boxOutline then
				pcall(function()
					e.boxOutline.Visible = showBox
					e.boxOutline.Size = Vector2.new(w, h)
					e.boxOutline.Position = Vector2.new(x, y)
				end)
			end
			if e.box then
				pcall(function()
					e.box.Visible = showBox
					e.box.Size = Vector2.new(w, h)
					e.box.Position = Vector2.new(x, y)
					e.box.Color = color
				end)
			end
			if e.name then
				pcall(function()
					e.name.Visible = cfg.espNames
					e.name.Text = getModelName(model, t.player)
					e.name.Position = Vector2.new(spRoot.X, y - 14)
					e.name.Color = color
				end)
			end
			if e.hp then
				local hp = math.floor(hum.Health)
				local maxHp = math.floor(hum.MaxHealth > 0 and hum.MaxHealth or 100)
				pcall(function()
					e.hp.Visible = cfg.espHealth
					e.hp.Text = tostring(hp) .. "/" .. tostring(maxHp)
					e.hp.Position = Vector2.new(spRoot.X, y + h + 2)
					e.hp.Color = Color3.fromRGB(80, 255, 120)
				end)
			end
		else
			if e.box then pcall(function() e.box.Visible = false end) end
			if e.boxOutline then pcall(function() e.boxOutline.Visible = false end) end
			if e.name then pcall(function() e.name.Visible = false end) end
			if e.hp then pcall(function() e.hp.Visible = false end) end
		end

		-- tracer
		if e.tracer then
			local tPart = getTracerPart(model)
			if showTrace and tPart then
				local sp, onT, zT = worldToScreen(tPart.Position)
				if onT and zT > 0 then
					pcall(function()
						e.tracer.Visible = true
						e.tracer.From = tracerOriginPos()
						e.tracer.To = Vector2.new(sp.X, sp.Y)
						e.tracer.Color = color
					end)
				else
					pcall(function() e.tracer.Visible = false end)
				end
			else
				pcall(function() e.tracer.Visible = false end)
			end
		end

		-- chams
		if e.hl then
			pcall(function()
				e.hl.Enabled = showCham
				e.hl.Adornee = model
				e.hl.FillColor = color
				e.hl.OutlineColor = Color3.new(1, 1, 1)
				e.hl.FillTransparency = 0.45
				e.hl.OutlineTransparency = 0
				e.hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
			end)
		end
	end

	if wantPlayers then
		for _, t in ipairs(getPlayerTargets()) do handle(t) end
	end
	if wantBots then
		for _, t in ipairs(getBotTargets()) do handle(t) end
	end

	-- hide ESP for models not currently active (or target mode changed)
	for model, e in pairs(state.esp) do
		if not active[model] then
			-- keep bot models around if bot scanning is periodic; just hide
			local keep = false
			if model and model.Parent and getHumanoid(model) then keep = true end
			if keep then
				hideEsp(e)
			else
				removeEsp(model)
			end
		end
	end
end

-- =========================
-- UI
-- =========================
local window = SN:Window({
	Title = "Voxel Wars",
	Subtitle = "Island Hub",
	Icon = "gamepad-2",
	Size = UDim2.fromOffset(640, 500),
	Open = true,
	ConfigFolder = "SN_VoxelWars_IslandHub",
	AutoSave = true,
})

local island = window:Tab({ Title = "Island", Icon = "palmtree" })
local combat = window:Tab({ Title = "Combat", Icon = "crosshair" })
local visual = window:Tab({ Title = "Visual", Icon = "eye" })

-- Island tab
local profile = island:AddSection("Profile")
local avatarId = LP.UserId or 0
local avatarUrl = ("https://www.roblox.com/headshot-thumbnail/image?userId=%d&width=150&height=150&format=png"):format(avatarId)
profile:AddImage({ Height = 84, Image = avatarUrl })

local nameLabel = profile:AddParagraph({
	Title = (LP.DisplayName or LP.Name or "Player"),
	Content = "@" .. (LP.Name or "unknown") .. " | UserId: " .. tostring(avatarId),
})
local statusLabel = profile:AddParagraph({
	Title = "Session",
	Content = "Initializing...",
})

local serverSec = island:AddSection("Server")
local playersLabel = serverSec:AddParagraph({ Title = "Players", Content = "Players: ..." })
local fpsLabel = serverSec:AddParagraph({ Title = "FPS", Content = "FPS: ..." })
local pingLabel = serverSec:AddParagraph({ Title = "Ping", Content = "Ping: ..." })
local teamLabel = serverSec:AddParagraph({ Title = "Team", Content = "Team: ..." })

serverSec:AddButton({
	Title = "Refresh Info",
	Icon = "refresh-cw",
	Callback = function()
		playersLabel:Set("Players: " .. tostring(playerCount()))
		teamLabel:Set("Team: " .. (LP.Team and LP.Team.Name or "None"))
		statusLabel:Set("Connected to Voxel Wars. Local GUI running.")
		SN:Notify({ Title = "Island Hub", Content = "Info refreshed.", Duration = 2 })
	end
})

-- Combat tab
local aimSec = combat:AddSection("Aimbot")
aimSec:AddToggle({
	Title = "Enable Aimbot",
	Default = false,
	Callback = function(on)
		cfg.aimbot = on
		print("[SN] aimbot=" .. tostring(on))
	end
})
aimSec:AddDropdown({
	Title = "Aim Mode",
	Values = {"Hold", "Always"},
	Default = "Hold",
	Callback = function(v)
		cfg.aimMode = v
	end
})
aimSec:AddDropdown({
	Title = "Aim Part",
	Values = {"Head", "Torso", "Nearest"},
	Default = "Head",
	Callback = function(v)
		cfg.aimPart = v
	end
})
aimSec:AddDropdown({
	Title = "Target Mode",
	Values = {"Players", "Bots", "Both"},
	Default = "Both",
	Callback = function(v)
		cfg.aimTarget = v
	end
})
aimSec:AddDropdown({
	Title = "Aim Mode",
	Values = {"Hold", "Always"},
	Default = "Hold",
	Callback = function(v)
		cfg.aimMode = v
	end
})
aimSec:AddToggle({
	Title = "Team Check",
	Default = true,
	Callback = function(on)
		cfg.teamCheck = on
	end
})
aimSec:AddToggle({
	Title = "Visible Only",
	Default = false,
	Callback = function(on)
		cfg.aimVisibleOnly = on
	end
})
aimSec:AddToggle({
	Title = "Show FOV Circle",
	Default = true,
	Callback = function(on)
		cfg.showFov = on
	end
})
aimSec:AddSlider({
	Title = "FOV",
	Min = 30, Max = 600, Default = 180, Suffix = "px",
	Callback = function(v)
		cfg.aimFov = tonumber(v) or 180
	end
})
aimSec:AddSlider({
	Title = "Smoothness",
	Min = 1, Max = 20, Default = 5,
	Callback = function(v)
		cfg.aimSmooth = tonumber(v) or 5
	end
})
aimSec:AddSlider({
	Title = "Max Distance",
	Min = 100, Max = 5000, Default = 2500, Suffix = " studs",
	Callback = function(v)
		cfg.maxDistance = tonumber(v) or 2500
	end
})
combat:AddParagraph({
	Title = "Aimbot Notes",
	Content = "Smooth camera aim toward the closest valid target inside FOV. Supports Players/Bots/Both, Head/Torso/Nearest, team check, visible-only ray check, and distance limit."
})

-- Visual tab
local espSec = visual:AddSection("ESP")
espSec:AddToggle({
	Title = "ESP Box",
	Default = false,
	Callback = function(on)
		cfg.espBox = on
		print("[SN] espBox=" .. tostring(on))
	end
})
espSec:AddToggle({
	Title = "Show Names",
	Default = true,
	Callback = function(on)
		cfg.espNames = on
	end
})
espSec:AddToggle({
	Title = "Show Health",
	Default = true,
	Callback = function(on)
		cfg.espHealth = on
	end
})
espSec:AddDropdown({
	Title = "Visual Target Mode",
	Values = {"Players", "Bots", "Both"},
	Default = "Both",
	Callback = function(v)
		cfg.targetMode = v
		cfg.tracerTarget = v
	end
})

local tracerSec = visual:AddSection("Tracers")
tracerSec:AddToggle({
	Title = "Enable Tracers",
	Default = false,
	Callback = function(on)
		cfg.tracers = on
		print("[SN] tracers=" .. tostring(on))
	end
})
tracerSec:AddDropdown({
	Title = "Tracer Origin",
	Values = {"Bottom", "Top", "Mouse"},
	Default = "Bottom",
	Callback = function(v)
		cfg.tracerOrigin = v
	end
})
tracerSec:AddDropdown({
	Title = "Tracer Point",
	Values = {"Body", "Head", "Torso"},
	Default = "Body",
	Callback = function(v)
		cfg.tracerPart = v
	end
})

local chamSec = visual:AddSection("Chams")
chamSec:AddToggle({
	Title = "Enable Chams",
	Default = false,
	Callback = function(on)
		cfg.chams = on
		print("[SN] chams=" .. tostring(on))
	end
})
chamSec:AddToggle({
	Title = "Team Color Chams",
	Default = true,
	Callback = function(on)
		cfg.chamTeamColor = on
	end
})
chamSec:AddColorPicker({
	Title = "Cham Color",
	Default = color3FromCfg(cfg.chamColor),
	Callback = function(c)
		if typeof(c) == "Color3" then cfg.chamColor = cfgColorToTable(c) end
	end
})

visual:AddParagraph({
	Title = "Visual Notes",
	Content = "ESP/Tracers use Drawing (when supported). Chams use Highlight (works without Drawing). Bot detection uses humanoid models not matching Players and rescans periodically; Voxel Wars bot models may vary by match."
})

-- Config (ScriptNow UI built-in config system; AutoSave also enabled on window)
island:CreateConfigSection("Config")

-- input (aim hold)
state.conns[#state.conns+1] = UIS.InputBegan:Connect(function(input, gpe)
	if gpe then return end
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		aimHeld = true
	end
end)
state.conns[#state.conns+1] = UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton2 then
		aimHeld = false
	end
end)

-- runtime
local lastDeadCleanup = false
state.conns[#state.conns+1] = RunService.RenderStepped:Connect(function(dt)
	if not alive() then
		if not lastDeadCleanup then
			lastDeadCleanup = true
			cleanup()
		end
		return
	end
	state.frames = state.frames + 1
	state.fpsAcc = state.fpsAcc + dt
	if state.fpsAcc >= 0.5 then
		state.fps = math.floor(state.frames / state.fpsAcc)
		state.frames = 0
		state.fpsAcc = 0
		local ping = 0
		pcall(function()
			local net = Stats:FindFirstChild("Network")
			local serverStats = net and net:FindFirstChild("ServerStatsItem")
			local dataPing = serverStats and serverStats:FindFirstChild("Data Ping")
			if dataPing and dataPing.GetValue then ping = math.floor(dataPing:GetValue()) end
		end)
		state.ping = ping
		pcall(function()
			fpsLabel:Set("FPS: " .. tostring(state.fps))
			pingLabel:Set("Ping: " .. tostring(state.ping) .. " ms")
			playersLabel:Set("Players: " .. tostring(playerCount()))
			teamLabel:Set("Team: " .. (LP.Team and LP.Team.Name or "None"))
			statusLabel:Set("Connected. Drawing: " .. (drawingOk and "ON" or "OFF") .. " | GUI running.")
		end)
	end
	pcall(aimStep)
	pcall(updateVisuals)
end)

state.conns[#state.conns+1] = Players.PlayerRemoving:Connect(function(plr)
	if plr == LP then cleanup() end
end)

-- Cleanup when window is destroyed (best-effort)
pcall(function()
	if window and window.OnClose then
		window:OnClose(function() cleanup() end)
	end
end)

print("[SN] Voxel Wars Island GUI loaded. drawing=" .. tostring(drawingOk) .. " players=" .. tostring(playerCount()))
SN:Notify({ Title = "Voxel Wars Hub", Content = "Loaded. Island/Combat/Visual ready. Drawing: " .. (drawingOk and "ON" or "OFF"), Duration = 3 })
pcall(function() window:SelectTab("Island") end)
pcall(function() window:LoadConfig() end)
