local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")
local RS = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")
local LP = Players.LocalPlayer

if getgenv().SHMenu_Unload then pcall(getgenv().SHMenu_Unload) end

local parentGui = (gethui and gethui()) or CoreGui
for _, n in ipairs({ "SHMenu", "SHOverlay", "SHEsp" }) do
	local o = parentGui:FindFirstChild(n); if o then o:Destroy() end
	local o2 = CoreGui:FindFirstChild(n); if o2 then o2:Destroy() end
end

-- ================= helpers =================
local conns = {}
local function connect(sig, fn) local c = sig:Connect(fn); conns[#conns + 1] = c; return c end
local function new(class, props, parent)
	local i = Instance.new(class)
	for k, v in pairs(props) do i[k] = v end
	if parent then i.Parent = parent end
	return i
end
local function corner(i, r) return new("UICorner", { CornerRadius = UDim.new(0, r or 6) }, i) end
local function stroke(i, c, t, tr)
	return new("UIStroke", { Color = c, Thickness = t or 1, Transparency = tr or 0, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, i)
end
local function tween(i, t, props)
	local tw = TweenService:Create(i, TweenInfo.new(t, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end
local function esc(s) return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function hex(c) return string.format("#%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)) end

local theme = {
	panel = Color3.fromRGB(19, 19, 27), item = Color3.fromRGB(27, 27, 38), item2 = Color3.fromRGB(34, 34, 48),
	stroke = Color3.fromRGB(46, 46, 66), text = Color3.fromRGB(236, 236, 247), sub = Color3.fromRGB(132, 132, 160),
	accent = Color3.fromRGB(138, 99, 255),
}
local accentObjs, accentGrads, renderers = {}, {}, {}
local function accent(inst, prop) accentObjs[#accentObjs + 1] = { inst, prop }; inst[prop] = theme.accent end
local function accentGrad(grad)
	local function upd() grad.Color = ColorSequence.new(theme.accent, theme.accent:Lerp(Color3.new(1, 1, 1), 0.55)) end
	accentGrads[#accentGrads + 1] = upd
	upd()
end
local function setAccent(c)
	theme.accent = c
	for _, a in ipairs(accentObjs) do if a[1].Parent then a[1][a[2]] = c end end
	for _, u in ipairs(accentGrads) do u() end
	for _, r in ipairs(renderers) do r(false) end
end

-- ================= state =================
local Flags, Setters, Callbacks = {}, {}, {}
local ready, loadingCfg = false, false
local function changed(flag)
	local cb = Callbacks[flag]
	if cb then
		local ok, err = pcall(cb, Flags[flag])
		if not ok then warn("[SHMenu] callback " .. flag .. ": " .. tostring(err)) end
	end
end

-- ================= game data =================
local Shared = RS:FindFirstChild("SpinShared")
local RoundState = Shared and Shared:FindFirstChild("RoundState")
local PH = { Landed = "Landed", Blind = "Blind", Hunt = "Hunt" }
local ZOMBIE_MODE = "Zombies"
pcall(function()
	local cfg = require(Shared.Config)
	local ph = cfg.Phase
	if type(ph) == "table" then
		for _, k in ipairs({ "Landed", "Blind", "Hunt" }) do if type(ph[k]) == "string" then PH[k] = ph[k] end end
	end
	local zm = cfg.ZombieKit and cfg.ZombieKit.Mode
	if type(zm) == "string" and zm ~= "" then ZOMBIE_MODE = zm end
end)
local function rs(attr) return RoundState and RoundState:GetAttribute(attr) end
local function roundLive()
	local p = rs("Phase")
	return p == PH.Landed or p == PH.Blind or p == PH.Hunt
end
local function isShooterPlayer(p)
	local char = p.Character
	if char then
		local slot = char:GetAttribute("ShooterSlot")
		if type(slot) == "number" and slot >= 1 then return true end
		local gun = char:GetAttribute("Gun")
		if type(gun) == "string" and gun ~= "" then return true end
	end
	if roundLive() then
		local id1, id2 = rs("ShooterId"), rs("ShooterId2")
		if (type(id1) == "number" and id1 ~= 0 and p.UserId == id1) or (type(id2) == "number" and id2 ~= 0 and p.UserId == id2) then return true end
	end
	return false
end
-- zombie mode: zombies are marked with the "Zombie" attribute (alpha zombie: "ZAlpha") on their character
local function isZombiePlayer(p)
	local c = p.Character
	return c ~= nil and (c:GetAttribute("Zombie") == true or c:GetAttribute("ZAlpha") == true)
end
local function zombieMode()
	if rs("Mode") == ZOMBIE_MODE then return true end
	for _, p in ipairs(Players:GetPlayers()) do
		if isZombiePlayer(p) then return true end
	end
	return false
end
local function charInfo(p)
	local char = p.Character
	if not char then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	local head = char:FindFirstChild("Head")
	if not (hum and hrp and head) or hum.Health <= 0 then return nil end
	return char, hum, hrp, head
end
local function myRoot() return LP.Character and LP.Character:FindFirstChild("HumanoidRootPart") end

-- line of sight from the camera to a part (used by the wall check in the aimbot AND the ESP)
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true
local function isVisible(part, targetChar)
	local cam = Workspace.CurrentCamera
	local ignore = { cam }
	if LP.Character then ignore[#ignore + 1] = LP.Character end
	for _, pl in ipairs(Players:GetPlayers()) do
		if pl.Character and pl.Character ~= targetChar then ignore[#ignore + 1] = pl.Character end
	end
	rayParams.FilterDescendantsInstances = ignore
	local origin = cam.CFrame.Position
	local r = Workspace:Raycast(origin, part.Position - origin, rayParams)
	return r == nil or r.Instance:IsDescendantOf(targetChar)
end

-- ================= GUI roots =================
-- Screen UI goes in the hidden container. 3D objects (chams, name tags, boxes) MUST live inside the
-- real game tree or they never render, so they go in a folder under CoreGui.
local gui = new("ScreenGui", { Name = "SHMenu", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, IgnoreGuiInset = true, DisplayOrder = 1000 }, parentGui)
local layer = new("ScreenGui", { Name = "SHOverlay", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, IgnoreGuiInset = true, DisplayOrder = 900 }, parentGui)
local espFolder = new("Folder", { Name = "SHEsp" }, CoreGui)

local win = new("Frame", { Name = "Window", Size = UDim2.fromOffset(700, 480), Position = UDim2.new(0.5, -350, 0.5, -240), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Active = true }, gui)
corner(win, 14)
new("UIGradient", { Color = ColorSequence.new(Color3.fromRGB(21, 20, 31), Color3.fromRGB(11, 11, 17)), Rotation = 90 }, win)
local winStroke = stroke(win, theme.accent, 1.2, 0.45); accent(winStroke, "Color")
local winScale = new("UIScale", { Scale = 1 }, win)

local top = new("Frame", { Size = UDim2.new(1, 0, 0, 52), BackgroundColor3 = theme.panel, BorderSizePixel = 0 }, win)
corner(top, 14)
new("Frame", { Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 1, -14), BackgroundColor3 = theme.panel, BorderSizePixel = 0 }, top)
local title = new("TextLabel", { Text = "SPIN & HIDE", Font = Enum.Font.GothamBlack, TextSize = 19, TextColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 1, Position = UDim2.fromOffset(18, 0), Size = UDim2.fromOffset(220, 52), TextXAlignment = Enum.TextXAlignment.Left }, top)
accentGrad(new("UIGradient", {}, title))
local topLine = new("Frame", { Size = UDim2.new(1, 0, 0, 2), Position = UDim2.fromOffset(0, 52), BorderSizePixel = 0, BackgroundColor3 = Color3.new(1, 1, 1) }, win)
accentGrad(new("UIGradient", {}, topLine))

local dragging, dragStart, startPos
connect(top.InputBegan, function(i)
	if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = true; dragStart = i.Position; startPos = win.Position end
end)
connect(UIS.InputChanged, function(i)
	if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
		local d = i.Position - dragStart
		win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
	end
end)
connect(UIS.InputEnded, function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end end)

local side = new("Frame", { Size = UDim2.new(0, 140, 1, -72), Position = UDim2.fromOffset(10, 64), BackgroundColor3 = theme.panel, BorderSizePixel = 0 }, win)
corner(side, 10)
local tabList = new("Frame", { Size = UDim2.new(1, -14, 1, -50), Position = UDim2.fromOffset(7, 7), BackgroundTransparency = 1 }, side)
new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, tabList)
new("TextLabel", { Text = LP.DisplayName, Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.sub, BackgroundTransparency = 1, Position = UDim2.new(0, 12, 1, -36), Size = UDim2.new(1, -24, 0, 30), TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, side)
local content = new("Frame", { Size = UDim2.new(1, -172, 1, -72), Position = UDim2.fromOffset(162, 64), BackgroundTransparency = 1 }, win)

local tabs, tabCount = {}, 0
local function selectTab(name)
	for n, t in pairs(tabs) do
		local on = (n == name)
		t.page.Visible = on
		t.ind.Visible = on
		t.btn.BackgroundTransparency = on and 0 or 1
		t.btn.TextColor3 = on and theme.text or theme.sub
	end
end
local function addTab(name)
	tabCount += 1
	local btn = new("TextButton", { Text = "     " .. name, Font = Enum.Font.GothamMedium, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, 34), BackgroundColor3 = theme.item, BackgroundTransparency = 1, TextColor3 = theme.sub, AutoButtonColor = false, BorderSizePixel = 0, LayoutOrder = tabCount }, tabList)
	corner(btn, 8)
	local ind = new("Frame", { Size = UDim2.fromOffset(3, 18), Position = UDim2.new(0, 4, 0.5, -9), BorderSizePixel = 0, Visible = false }, btn)
	corner(ind, 2); accent(ind, "BackgroundColor3")
	local page = new("ScrollingFrame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(), Visible = false }, content)
	accent(page, "ScrollBarImageColor3")
	new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, page)
	new("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2), PaddingBottom = UDim.new(0, 10) }, page)
	tabs[name] = { btn = btn, ind = ind, page = page }
	connect(btn.MouseButton1Click, function() selectTab(name) end)
	return page
end

-- ================= controls =================
local function rowLabel(row, text)
	return new("TextLabel", { Text = text, Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = theme.text, BackgroundTransparency = 1, Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -110, 0, 36), TextXAlignment = Enum.TextXAlignment.Left }, row)
end
local function addHeader(page, text)
	new("TextLabel", { Text = string.upper(text), Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = theme.sub, BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 22), TextXAlignment = Enum.TextXAlignment.Left }, page)
end

local function addToggle(page, label, flag, default)
	Flags[flag] = default and true or false
	local row = new("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, -8, 0, 36), BackgroundColor3 = theme.item, BorderSizePixel = 0 }, page)
	corner(row, 8); rowLabel(row, label)
	local track = new("Frame", { Size = UDim2.fromOffset(38, 20), Position = UDim2.new(1, -52, 0.5, -10), BackgroundColor3 = theme.stroke, BorderSizePixel = 0 }, row)
	corner(track, 10)
	local knob = new("Frame", { Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, track)
	corner(knob, 8)
	local function render(animate)
		local on = Flags[flag]
		local pos = on and UDim2.fromOffset(20, 2) or UDim2.fromOffset(2, 2)
		local col = on and theme.accent or theme.stroke
		if animate then tween(knob, 0.12, { Position = pos }); tween(track, 0.12, { BackgroundColor3 = col })
		else knob.Position = pos; track.BackgroundColor3 = col end
	end
	renderers[#renderers + 1] = render
	Setters[flag] = function(v, silent) Flags[flag] = v and true or false; render(not silent); if not silent then changed(flag) end end
	render(false)
	connect(row.MouseButton1Click, function() Setters[flag](not Flags[flag]) end)
	connect(row.MouseEnter, function() tween(row, 0.1, { BackgroundColor3 = theme.item2 }) end)
	connect(row.MouseLeave, function() tween(row, 0.1, { BackgroundColor3 = theme.item }) end)
end

local function addSlider(page, label, flag, min, max, default, suffix, step)
	step = step or 1
	Flags[flag] = default
	local row = new("Frame", { Size = UDim2.new(1, -8, 0, 54), BackgroundColor3 = theme.item, BorderSizePixel = 0 }, page)
	corner(row, 8)
	new("TextLabel", { Text = label, Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = theme.text, BackgroundTransparency = 1, Position = UDim2.fromOffset(14, 5), Size = UDim2.new(0.6, 0, 0, 18), TextXAlignment = Enum.TextXAlignment.Left }, row)
	local val = new("TextLabel", { Text = "", Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.sub, BackgroundTransparency = 1, Position = UDim2.new(0.5, 0, 0, 5), Size = UDim2.new(0.5, -14, 0, 18), TextXAlignment = Enum.TextXAlignment.Right }, row)
	local hit = new("Frame", { Size = UDim2.new(1, -28, 0, 22), Position = UDim2.fromOffset(14, 27), BackgroundTransparency = 1, Active = true }, row)
	local barBg = new("Frame", { Size = UDim2.new(1, 0, 0, 6), Position = UDim2.new(0, 0, 0.5, -3), BackgroundColor3 = theme.stroke, BorderSizePixel = 0 }, hit)
	corner(barBg, 3)
	local fill = new("Frame", { Size = UDim2.fromScale(0, 1), BorderSizePixel = 0 }, barBg)
	corner(fill, 3); accent(fill, "BackgroundColor3")
	local knob = new("Frame", { Size = UDim2.fromOffset(13, 13), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, barBg)
	corner(knob, 7)
	local function render()
		local rel = (Flags[flag] - min) / (max - min)
		fill.Size = UDim2.fromScale(rel, 1); knob.Position = UDim2.fromScale(rel, 0.5)
		val.Text = tostring(Flags[flag]) .. (suffix or "")
	end
	Setters[flag] = function(v, silent)
		v = math.clamp(tonumber(v) or default, min, max)
		v = math.floor(v / step + 0.5) * step
		v = tonumber(string.format("%.4f", v))
		Flags[flag] = v; render(); if not silent then changed(flag) end
	end
	render()
	local sliding = false
	local function fromX(x)
		local rel = math.clamp((x - barBg.AbsolutePosition.X) / math.max(barBg.AbsoluteSize.X, 1), 0, 1)
		Setters[flag](min + (max - min) * rel)
	end
	connect(hit.InputBegan, function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then sliding = true; fromX(i.Position.X) end end)
	connect(UIS.InputChanged, function(i) if sliding and i.UserInputType == Enum.UserInputType.MouseMovement then fromX(i.Position.X) end end)
	connect(UIS.InputEnded, function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then sliding = false end end)
end

local function addColor(page, label, flag, default)
	Flags[flag] = default
	local row = new("Frame", { Size = UDim2.new(1, -8, 0, 36), BackgroundColor3 = theme.item, BorderSizePixel = 0, ClipsDescendants = true }, page)
	corner(row, 8)
	local head = new("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1 }, row)
	rowLabel(head, label)
	local sw = new("Frame", { Size = UDim2.fromOffset(34, 18), Position = UDim2.new(1, -48, 0.5, -9), BackgroundColor3 = default, BorderSizePixel = 0 }, head)
	corner(sw, 5); stroke(sw, Color3.new(1, 1, 1), 1, 0.7)
	local body = new("Frame", { Size = UDim2.new(1, -28, 0, 104), Position = UDim2.fromOffset(14, 42), BackgroundTransparency = 1 }, row)
	local h, s, v = default:ToHSV()
	local function apply(silent)
		local c = Color3.fromHSV(h, s, v)
		Flags[flag] = c; sw.BackgroundColor3 = c
		if not silent then changed(flag) end
	end
	local function mini(y, caption, getRel, setRel)
		new("TextLabel", { Text = caption, Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = theme.sub, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y), Size = UDim2.fromOffset(16, 18) }, body)
		local hit = new("Frame", { Position = UDim2.new(0, 24, 0, y), Size = UDim2.new(1, -24, 0, 18), BackgroundTransparency = 1, Active = true }, body)
		local bg = new("Frame", { Size = UDim2.new(1, 0, 0, 6), Position = UDim2.new(0, 0, 0.5, -3), BackgroundColor3 = theme.stroke, BorderSizePixel = 0 }, hit)
		corner(bg, 3)
		local k = new("Frame", { Size = UDim2.fromOffset(12, 12), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(getRel(), 0.5), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, bg)
		corner(k, 6)
		local drag = false
		local function fromX(x)
			local rel = math.clamp((x - bg.AbsolutePosition.X) / math.max(bg.AbsoluteSize.X, 1), 0, 1)
			setRel(rel); k.Position = UDim2.fromScale(rel, 0.5)
		end
		connect(hit.InputBegan, function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then drag = true; fromX(i.Position.X) end end)
		connect(UIS.InputChanged, function(i) if drag and i.UserInputType == Enum.UserInputType.MouseMovement then fromX(i.Position.X) end end)
		connect(UIS.InputEnded, function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then drag = false end end)
		return function() k.Position = UDim2.fromScale(getRel(), 0.5) end
	end
	local refreshers = {
		mini(0, "H", function() return h end, function(r) h = r; apply() end),
		mini(24, "S", function() return s end, function(r) s = r; apply() end),
		mini(48, "V", function() return v end, function(r) v = r; apply() end),
	}
	local presets = { Color3.fromRGB(255, 50, 50), Color3.fromRGB(255, 255, 255), Color3.fromRGB(255, 170, 40), Color3.fromRGB(255, 225, 60), Color3.fromRGB(70, 255, 120), Color3.fromRGB(60, 200, 255), Color3.fromRGB(138, 99, 255), Color3.fromRGB(255, 90, 200) }
	for i, pc in ipairs(presets) do
		local b = new("TextButton", { Text = "", Size = UDim2.fromOffset(24, 24), Position = UDim2.fromOffset((i - 1) * 30, 76), BackgroundColor3 = pc, AutoButtonColor = false, BorderSizePixel = 0 }, body)
		corner(b, 6)
		connect(b.MouseButton1Click, function() Setters[flag](pc) end)
	end
	Setters[flag] = function(c, silent)
		h, s, v = c:ToHSV(); apply(true)
		for _, r in ipairs(refreshers) do r() end
		if not silent then changed(flag) end
	end
	local open = false
	connect(head.MouseButton1Click, function() open = not open; tween(row, 0.18, { Size = UDim2.new(1, -8, 0, open and 152 or 36) }) end)
end

local function addChoice(page, label, flag, options, default)
	Flags[flag] = default
	local row = new("Frame", { Size = UDim2.new(1, -8, 0, 36), BackgroundColor3 = theme.item, BorderSizePixel = 0 }, page)
	corner(row, 8); rowLabel(row, label)
	local btn = new("TextButton", { Text = default, Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.text, Size = UDim2.fromOffset(110, 24), Position = UDim2.new(1, -124, 0.5, -12), BackgroundColor3 = theme.item2, AutoButtonColor = false, BorderSizePixel = 0 }, row)
	corner(btn, 6); stroke(btn, theme.stroke, 1)
	Setters[flag] = function(v, silent)
		if table.find(options, v) then Flags[flag] = v; btn.Text = v; if not silent then changed(flag) end end
	end
	local function step(dir)
		local idx = table.find(options, Flags[flag]) or 1
		idx = ((idx - 1 + dir) % #options) + 1
		Setters[flag](options[idx])
	end
	connect(btn.MouseButton1Click, function() step(1) end)
	connect(btn.MouseButton2Click, function() step(-1) end)
end

local function bindName(b)
	if not b then return "None" end
	if b.t == "UserInputType" then
		if b.n == "MouseButton1" then return "MB1" elseif b.n == "MouseButton2" then return "MB2" elseif b.n == "MouseButton3" then return "MB3" end
	end
	return tostring(b.n)
end
local function bindEnum(b)
	if not b then return nil end
	local ok, e = pcall(function() return b.t == "KeyCode" and Enum.KeyCode[b.n] or Enum.UserInputType[b.n] end)
	return ok and e or nil
end
local function isBindDown(flag)
	local b = Flags[flag]
	local e = bindEnum(b)
	if not e then return false end
	if b.t == "KeyCode" then return UIS:IsKeyDown(e) end
	return UIS:IsMouseButtonPressed(e)
end
local function matchBind(flag, input)
	local b = Flags[flag]
	local e = bindEnum(b)
	if not e then return false end
	if b.t == "KeyCode" then return input.KeyCode == e end
	return input.UserInputType == e
end
local listening
local function addKeybind(page, label, flag, default)
	Flags[flag] = default
	local row = new("Frame", { Size = UDim2.new(1, -8, 0, 36), BackgroundColor3 = theme.item, BorderSizePixel = 0 }, page)
	corner(row, 8); rowLabel(row, label)
	local btn = new("TextButton", { Text = "", Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.text, Size = UDim2.fromOffset(110, 24), Position = UDim2.new(1, -124, 0.5, -12), BackgroundColor3 = theme.item2, AutoButtonColor = false, BorderSizePixel = 0 }, row)
	corner(btn, 6); stroke(btn, theme.stroke, 1)
	Setters[flag] = function(v, silent) Flags[flag] = v; btn.Text = "[ " .. bindName(v) .. " ]"; if not silent then changed(flag) end end
	Setters[flag](default, true)
	connect(btn.MouseButton1Click, function() listening = { flag = flag, btn = btn }; btn.Text = "[ press a key ]" end)
end

local function addButton(page, text, cb)
	local b = new("TextButton", { Text = text, Font = Enum.Font.GothamMedium, TextSize = 13, TextColor3 = theme.text, Size = UDim2.new(1, -8, 0, 36), BackgroundColor3 = theme.item, AutoButtonColor = false, BorderSizePixel = 0 }, page)
	corner(b, 8); stroke(b, theme.stroke, 1)
	connect(b.MouseEnter, function() tween(b, 0.1, { BackgroundColor3 = theme.item2 }) end)
	connect(b.MouseLeave, function() tween(b, 0.1, { BackgroundColor3 = theme.item }) end)
	connect(b.MouseButton1Click, function() local ok, err = pcall(cb); if not ok then warn("[SHMenu] " .. tostring(err)) end end)
end

-- ================= notifications (config only) =================
local toastHolder = new("Frame", { Size = UDim2.fromOffset(290, 320), Position = UDim2.new(1, -306, 1, -336), BackgroundTransparency = 1 }, layer)
new("UIListLayout", { VerticalAlignment = Enum.VerticalAlignment.Bottom, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, toastHolder)
local function notify(titleText, bodyText, dur)
	local t = new("Frame", { Size = UDim2.new(1, 0, 0, 54), BackgroundColor3 = theme.panel, BorderSizePixel = 0, BackgroundTransparency = 1 }, toastHolder)
	corner(t, 8)
	local st = stroke(t, theme.stroke, 1, 1)
	local bar = new("Frame", { Size = UDim2.new(0, 3, 1, -16), Position = UDim2.fromOffset(8, 8), BorderSizePixel = 0 }, t)
	corner(bar, 2); accent(bar, "BackgroundColor3"); bar.BackgroundTransparency = 1
	local l1 = new("TextLabel", { Text = titleText, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = theme.text, BackgroundTransparency = 1, TextTransparency = 1, Position = UDim2.fromOffset(20, 7), Size = UDim2.new(1, -28, 0, 18), TextXAlignment = Enum.TextXAlignment.Left }, t)
	local l2 = new("TextLabel", { Text = bodyText or "", Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = theme.sub, BackgroundTransparency = 1, TextTransparency = 1, Position = UDim2.fromOffset(20, 26), Size = UDim2.new(1, -28, 0, 22), TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, t)
	tween(t, 0.2, { BackgroundTransparency = 0.05 }); tween(st, 0.2, { Transparency = 0.2 }); tween(bar, 0.2, { BackgroundTransparency = 0 })
	tween(l1, 0.2, { TextTransparency = 0 }); tween(l2, 0.2, { TextTransparency = 0 })
	task.delay(dur or 3.5, function()
		if not t.Parent then return end
		tween(t, 0.25, { BackgroundTransparency = 1 }); tween(st, 0.25, { Transparency = 1 }); tween(bar, 0.25, { BackgroundTransparency = 1 })
		tween(l1, 0.25, { TextTransparency = 1 }); tween(l2, 0.25, { TextTransparency = 1 })
		task.wait(0.3)
		if t.Parent then t:Destroy() end
	end)
end

-- ================= build tabs =================
local vis = addTab("Visuals")
local aim = addTab("Aimbot")
local world = addTab("World")
local misc = addTab("Misc")
local set = addTab("Settings")

-- Visuals
addHeader(vis, "Player ESP")
addToggle(vis, "ESP enabled", "esp_enabled", true)
addToggle(vis, "Chams (fill)", "esp_chams", true)
addSlider(vis, "Chams transparency", "esp_fill", 0, 100, 55, "%")
addToggle(vis, "Outline", "esp_outline", true)
addSlider(vis, "Outline transparency", "esp_outline_t", 0, 100, 0, "%")
addToggle(vis, "Visible through walls", "esp_walls", true)
addToggle(vis, "Boxes", "esp_boxes", false)
addToggle(vis, "Tracers", "esp_tracers", false)
addHeader(vis, "Labels")
addToggle(vis, "Display names", "esp_names", true)
addToggle(vis, "Distance", "esp_distance", true)
addToggle(vis, "Health", "esp_health", true)
addToggle(vis, "Gun and ammo (shooters)", "esp_gun", true)
addSlider(vis, "Max distance", "esp_maxdist", 50, 2000, 2000, " studs", 10)
addToggle(vis, "Show lobby players during rounds", "esp_lobby", false)
addHeader(vis, "Colors")
addColor(vis, "Shooter color", "color_shooter", Color3.fromRGB(255, 50, 50))
addColor(vis, "Innocent color", "color_innocent", Color3.fromRGB(255, 255, 255))
addHeader(vis, "Zombie mode only")
addColor(vis, "Zombie color", "color_zombie", Color3.fromRGB(60, 255, 100))
addColor(vis, "Shooter color (zombie mode)", "color_zmhuman", Color3.fromRGB(255, 255, 255))

-- Aimbot
addHeader(aim, "Aimbot")
addToggle(aim, "Aimbot enabled", "aim_enabled", false)
addKeybind(aim, "Aim key", "aim_key", { t = "UserInputType", n = "MouseButton2" })
addChoice(aim, "Key mode", "aim_mode", { "Hold", "Toggle" }, "Hold")
addToggle(aim, "Only when I am a shooter", "aim_onlyshooter", true)
addToggle(aim, "Team check (skip the other shooter)", "aim_teamcheck", true)
addToggle(aim, "Wall check", "aim_wallcheck", true)
addToggle(aim, "Sticky target", "aim_sticky", true)
addHeader(aim, "Targeting")
addChoice(aim, "Aim part", "aim_part", { "Head", "Torso", "Closest" }, "Head")
addChoice(aim, "Target priority", "aim_priority", { "Crosshair", "Distance" }, "Crosshair")
addSlider(aim, "FOV", "aim_fov", 20, 800, 180, " px")
addToggle(aim, "Show FOV circle", "aim_fovcircle", true)
addSlider(aim, "Max distance", "aim_maxdist", 20, 1500, 600, " studs", 10)
addHeader(aim, "Smoothing")
addSlider(aim, "Turn speed (100 = instant lock)", "aim_smooth", 1, 100, 40, "%")

-- World
addHeader(world, "Lighting")
addToggle(world, "Fullbright (works in Lights Out)", "fullbright", false)
addHeader(world, "Camera")
addToggle(world, "Custom field of view", "fov_on", false)
addSlider(world, "Field of view", "fov_val", 30, 120, 90, "")

-- Misc
addHeader(misc, "Survivor")
addToggle(misc, "Infinite stamina (sprint never runs out)", "inf_stamina", false)
addHeader(misc, "Info")
addToggle(misc, "Round info panel", "hud_info", true)
addToggle(misc, "Watermark", "watermark", true)

-- Settings
addHeader(set, "Menu")
addKeybind(set, "Menu key", "menu_key", { t = "KeyCode", n = "RightShift" })
addColor(set, "Accent color", "accent", theme.accent)
addSlider(set, "Menu transparency", "ui_trans", 0, 60, 0, "%")
addHeader(set, "Config")
addButton(set, "Save config", function() end)
addButton(set, "Load config", function() end)
addHeader(set, "Danger")

-- ================= ESP =================
local P = {}
local function destroyP(p)
	local o = P[p]
	if not o then return end
	pcall(function() o.hl:Destroy() end)
	pcall(function() o.tag:Destroy() end)
	pcall(function() o.box:Destroy() end)
	pcall(function() o.line:Destroy() end)
	P[p] = nil
end
local function makeP(p)
	local hl = new("Highlight", { FillTransparency = 0.5, DepthMode = Enum.HighlightDepthMode.AlwaysOnTop }, espFolder)
	local tag = new("BillboardGui", { Size = UDim2.fromOffset(240, 36), StudsOffset = Vector3.new(0, 3, 0), AlwaysOnTop = true, LightInfluence = 0 }, espFolder)
	local label = new("TextLabel", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 13, TextStrokeTransparency = 0, TextStrokeColor3 = Color3.new(0, 0, 0) }, tag)
	local box = new("BillboardGui", { Size = UDim2.fromScale(4.6, 6.4), AlwaysOnTop = true, LightInfluence = 0 }, espFolder)
	local boxFrame = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, box)
	local boxStroke = stroke(boxFrame, Color3.new(1, 1, 1), 1.5, 0)
	local line = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, Visible = false, ZIndex = 1 }, layer)
	local o = { hl = hl, tag = tag, label = label, box = box, boxStroke = boxStroke, line = line, show = false }
	P[p] = o
	return o
end

-- role + color for a player. Zombie mode: zombies = zombie color (green), everyone else = "shooter color (zombie mode)" (white).
-- Every other mode: shooters = shooter color (red), everyone else = innocent color (white).
local function roleOf(p, zm)
	if zm then return isZombiePlayer(p) and "zombie" or "human" end
	return isShooterPlayer(p) and "shooter" or "innocent"
end
local function roleColor(role)
	if role == "zombie" then return Flags.color_zombie end
	if role == "human" then return Flags.color_zmhuman end
	if role == "shooter" then return Flags.color_shooter end
	return Flags.color_innocent
end

local espWarned = false
local function updateESP()
	if not Flags.esp_enabled then
		for p in pairs(P) do destroyP(p) end
		return
	end
	local me = myRoot()
	local live = roundLive()
	local zm = zombieMode()
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LP then
			local char, hum, hrp, head = charInfo(p)
			local show = char ~= nil
			if show and live and char:GetAttribute("InLobby") == true and not Flags.esp_lobby then show = false end
			local dist = 0
			if show and me then
				dist = (hrp.Position - me.Position).Magnitude
				if dist > Flags.esp_maxdist then show = false end
			end
			if show then
				-- "Visible through walls" OFF: only draw a player while there is a clear line of sight to them
				local losOk = true
				if not Flags.esp_walls then losOk = isVisible(head, char) or isVisible(hrp, char) end
				local o = P[p]
				if losOk then
					o = o or makeP(p)
					local role = roleOf(p, zm)
					local color = roleColor(role)
					o.show, o.hrp, o.color = true, hrp, color
					if o.hl.Adornee ~= char then o.hl.Adornee = char end
					o.hl.Enabled = true
					o.hl.FillColor = color
					o.hl.OutlineColor = color
					o.hl.FillTransparency = Flags.esp_chams and (Flags.esp_fill / 100) or 1
					o.hl.OutlineTransparency = Flags.esp_outline and (Flags.esp_outline_t / 100) or 1
					o.hl.DepthMode = Flags.esp_walls and Enum.HighlightDepthMode.AlwaysOnTop or Enum.HighlightDepthMode.Occluded
					if o.box.Adornee ~= hrp then o.box.Adornee = hrp end
					o.box.Enabled = Flags.esp_boxes
					o.boxStroke.Color = color
					local lines = {}
					if Flags.esp_names then
						local prefix = ""
						if role == "shooter" then prefix = "[SHOOTER] " elseif role == "zombie" then prefix = "[ZOMBIE] " end
						lines[#lines + 1] = prefix .. p.DisplayName
					end
					local info = {}
					if Flags.esp_distance then info[#info + 1] = math.floor(dist) .. "m" end
					if Flags.esp_health then info[#info + 1] = math.floor(hum.Health) .. " HP" end
					if (role == "shooter" or role == "human") and Flags.esp_gun then
						local g = char:GetAttribute("Gun")
						if type(g) == "string" and g ~= "" then
							local am = char:GetAttribute("Ammo")
							info[#info + 1] = g .. (am and (" " .. tostring(am) .. "/" .. tostring(char:GetAttribute("Reserve") or "?")) or "")
						end
					end
					if #info > 0 then lines[#lines + 1] = table.concat(info, "  |  ") end
					if o.tag.Adornee ~= head then o.tag.Adornee = head end
					o.tag.Enabled = #lines > 0
					o.label.Text = table.concat(lines, "\n")
					o.label.TextColor3 = color
				elseif o then
					-- behind a wall: hide everything for this player (chams, name tag, box and tracer)
					o.show = false
					o.hl.Enabled = false
					o.tag.Enabled = false
					o.box.Enabled = false
				end
			else
				destroyP(p)
			end
		end
	end
	for p in pairs(P) do if not p.Parent then destroyP(p) end end
end

-- tracers (every frame)
connect(RunService.RenderStepped, function()
	local cam = Workspace.CurrentCamera
	if not cam then return end
	local vp = cam.ViewportSize
	for p, o in pairs(P) do
		local line = o.line
		if Flags.esp_enabled and Flags.esp_tracers and o.show and o.hrp and o.hrp.Parent then
			local sp, onScreen = cam:WorldToViewportPoint(o.hrp.Position)
			if onScreen and sp.Z > 0 then
				local a, b = Vector2.new(vp.X / 2, vp.Y), Vector2.new(sp.X, sp.Y)
				local d = b - a
				line.Position = UDim2.fromOffset((a.X + b.X) / 2, (a.Y + b.Y) / 2)
				line.Size = UDim2.fromOffset(d.Magnitude, 1.5)
				line.Rotation = math.deg(math.atan2(d.Y, d.X))
				line.BackgroundColor3 = o.color
				line.Visible = true
			else
				line.Visible = false
			end
		else
			line.Visible = false
		end
	end
end)
local espAccum = 0
connect(RunService.Heartbeat, function(dt)
	espAccum += dt
	if espAccum < 0.1 then return end
	espAccum = 0
	local ok, err = pcall(updateESP)
	if not ok and not espWarned then espWarned = true; warn("[SHMenu] ESP error: " .. tostring(err)) end
end)
connect(Players.PlayerRemoving, destroyP)

-- ================= Aimbot =================
local FOVCircle = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Visible = false, Size = UDim2.fromOffset(360, 360) }, layer)
corner(FOVCircle, 400)
local fovStroke = stroke(FOVCircle, theme.accent, 1.5, 0.15); accent(fovStroke, "Color")

-- normal modes: a shooter hunts non-shooters (team check skips the other shooter); an innocent only targets shooters.
-- zombie mode: humans target zombies, zombies target humans.
local function validTarget(p, iAmShooter, zm)
	if p == LP then return false end
	local char, hum, hrp = charInfo(p)
	if not char then return false end
	if char:GetAttribute("InLobby") == true then return false end
	local me = myRoot()
	if not me then return false end
	if (hrp.Position - me.Position).Magnitude > Flags.aim_maxdist then return false end
	if zm then
		if isZombiePlayer(LP) == isZombiePlayer(p) then return false end
	else
		local theyShooter = isShooterPlayer(p)
		if iAmShooter then
			if Flags.aim_teamcheck and theyShooter then return false end
		else
			if not theyShooter then return false end
		end
	end
	return true
end

local function screenDist(part, mouse)
	local cam = Workspace.CurrentCamera
	local sp, onScreen = cam:WorldToViewportPoint(part.Position)
	if not onScreen or sp.Z <= 0 then return nil end
	return (Vector2.new(sp.X, sp.Y) - mouse).Magnitude
end

local function aimPart(char, mouse)
	local head = char:FindFirstChild("Head")
	local torso = char:FindFirstChild("UpperTorso") or char:FindFirstChild("Torso") or char:FindFirstChild("HumanoidRootPart")
	local choice = Flags.aim_part
	if choice == "Head" then return head or torso end
	if choice == "Torso" then return torso or head end
	if head and torso then
		local dh, dt = screenDist(head, mouse), screenDist(torso, mouse)
		if dh and dt then return dh <= dt and head or torso end
		return dh and head or torso
	end
	return head or torso
end

local toggled, lockedPlayer, idle = false, nil, false
local function aimStep(dt)
	local mouse = UIS:GetMouseLocation()
	FOVCircle.Visible = Flags.aim_enabled and Flags.aim_fovcircle
	if FOVCircle.Visible then
		FOVCircle.Size = UDim2.fromOffset(Flags.aim_fov * 2, Flags.aim_fov * 2)
		FOVCircle.Position = UDim2.fromOffset(mouse.X, mouse.Y)
	end
	if not Flags.aim_enabled then lockedPlayer, idle = nil, false; return end
	local active = (Flags.aim_mode == "Toggle") and toggled or isBindDown("aim_key")
	if not active then lockedPlayer, idle = nil, false; return end
	local zm = zombieMode()
	local iAmShooter
	if zm then iAmShooter = not isZombiePlayer(LP) else iAmShooter = isShooterPlayer(LP) end
	if Flags.aim_onlyshooter and not iAmShooter then return end
	if idle then return end

	local cam = Workspace.CurrentCamera
	local part
	if Flags.aim_sticky and lockedPlayer then
		if not validTarget(lockedPlayer, iAmShooter, zm) then
			lockedPlayer, idle = nil, true   -- target died / left: stop until the key is released and pressed again
			return
		end
		local pt = aimPart(lockedPlayer.Character, mouse)
		if pt and (not Flags.aim_wallcheck or isVisible(pt, lockedPlayer.Character)) then part = pt else return end
	else
		local best, bestScore = nil, math.huge
		for _, p in ipairs(Players:GetPlayers()) do
			if validTarget(p, iAmShooter, zm) then
				local pt = aimPart(p.Character, mouse)
				if pt then
					local d = screenDist(pt, mouse)
					if d and d <= Flags.aim_fov and (not Flags.aim_wallcheck or isVisible(pt, p.Character)) then
						local score = d
						if Flags.aim_priority == "Distance" then
							local me = myRoot()
							score = me and (pt.Position - me.Position).Magnitude or d
						end
						if score < bestScore then best, bestScore = { p = p, part = pt }, score end
					end
				end
			end
		end
		if not best then return end
		lockedPlayer = Flags.aim_sticky and best.p or nil
		part = best.part
	end

	local goal = CFrame.lookAt(cam.CFrame.Position, part.Position)
	local speed = Flags.aim_smooth
	local alpha = speed >= 100 and 1 or (1 - (1 - speed / 100) ^ (math.clamp(dt, 0, 0.1) * 60))
	cam.CFrame = cam.CFrame:Lerp(goal, alpha)
end
local aimWarned = false
RunService:BindToRenderStep("SHAim", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local ok, err = pcall(aimStep, dt)
	if not ok and not aimWarned then aimWarned = true; warn("[SHMenu] aimbot error: " .. tostring(err)) end
end)

-- ================= World: fullbright (also beats the Lights Out darkness) =================
-- The Lights Out script pins Lighting and Atmosphere to dark values with property-changed listeners that undo any
-- edit instantly. While fullbright is on we (1) switch those listeners off, re-checking every 0.1s because the game
-- creates new ones when a Lights Out round starts, and (2) force bright values every frame after the game has run.
local FB_L = { "Brightness", "Ambient", "OutdoorAmbient", "EnvironmentDiffuseScale", "EnvironmentSpecularScale", "ClockTime", "FogColor", "FogEnd", "FogStart", "ExposureCompensation", "ColorShift_Top", "GlobalShadows" }
local FB_A = { "Density", "Offset", "Color", "Decay", "Glare", "Haze" }
local fbOrig, fbAtm, fbActive = nil, {}, false
local fbDisabled, fbSeen = {}, {}
local function fbKill(inst, props)
	for _, prop in ipairs(props) do
		local ok, list = pcall(function() return getconnections(inst:GetPropertyChangedSignal(prop)) end)
		if ok and type(list) == "table" then
			for _, c in ipairs(list) do
				local enabled = c.Enabled
				if enabled ~= false then
					local key = c.Function or c
					if not fbSeen[key] then
						local okd = pcall(function() c:Disable() end)
						if okd then
							fbSeen[key] = true
							fbDisabled[#fbDisabled + 1] = c
						end
					end
				end
			end
		end
	end
end
local function fbNeutralize()
	if not getconnections then return end
	fbKill(Lighting, FB_L)
	for _, a in ipairs(Lighting:GetChildren()) do
		if a:IsA("Atmosphere") then fbKill(a, FB_A) end
	end
end
local function fbApply()
	Lighting.Brightness = 2
	Lighting.ClockTime = 14
	Lighting.Ambient = Color3.fromRGB(200, 200, 200)
	Lighting.OutdoorAmbient = Color3.fromRGB(200, 200, 200)
	Lighting.EnvironmentDiffuseScale = 1
	Lighting.EnvironmentSpecularScale = 1
	Lighting.ExposureCompensation = 0
	Lighting.ColorShift_Top = Color3.new(0, 0, 0)
	Lighting.FogStart = 1e8
	Lighting.FogEnd = 1e9
	Lighting.GlobalShadows = false
	for _, a in ipairs(Lighting:GetChildren()) do
		if a:IsA("Atmosphere") then a.Density = 0; a.Haze = 0; a.Offset = 0; a.Glare = 0 end
	end
end
Callbacks.fullbright = function(on)
	if on then
		if not fbOrig then
			fbOrig = {}
			for _, p in ipairs(FB_L) do fbOrig[p] = Lighting[p] end
			fbAtm = {}
			for _, a in ipairs(Lighting:GetChildren()) do
				if a:IsA("Atmosphere") then
					fbAtm[a] = {}
					for _, p in ipairs(FB_A) do fbAtm[a][p] = a[p] end
				end
			end
		end
		fbActive = true
		fbNeutralize()
		fbApply()
		pcall(function() RunService:UnbindFromRenderStep("SHFb") end)
		RunService:BindToRenderStep("SHFb", Enum.RenderPriority.Last.Value, function() if fbActive then fbApply() end end)
	else
		fbActive = false
		pcall(function() RunService:UnbindFromRenderStep("SHFb") end)
		for _, c in ipairs(fbDisabled) do pcall(function() c:Enable() end) end
		fbDisabled, fbSeen = {}, {}
		if fbOrig then
			for k, v in pairs(fbOrig) do pcall(function() Lighting[k] = v end) end
			for a, o in pairs(fbAtm) do
				if a.Parent then for k, v in pairs(o) do pcall(function() a[k] = v end) end end
			end
			fbOrig = nil
		end
	end
end
local fbAccum = 0
connect(RunService.Heartbeat, function(dt)
	if not fbActive then return end
	fbAccum += dt
	if fbAccum < 0.1 then return end
	fbAccum = 0
	fbNeutralize()
end)
if RoundState then
	for _, a in ipairs({ "Mode", "Phase" }) do
		connect(RoundState:GetAttributeChangedSignal(a), function() if fbActive then fbNeutralize() end end)
	end
end

-- ================= World: camera FOV (cannot be reset by the game) =================
local origFov, fovGuard, fovConn = nil, false, nil
local function applyFov()
	local cam = Workspace.CurrentCamera
	if not cam then return end
	if Flags.fov_on then
		if origFov == nil then origFov = cam.FieldOfView end
		if cam.FieldOfView ~= Flags.fov_val then
			fovGuard = true
			cam.FieldOfView = Flags.fov_val
			fovGuard = false
		end
	elseif origFov ~= nil then
		fovGuard = true
		cam.FieldOfView = origFov
		fovGuard = false
		origFov = nil
	end
end
local function hookCamera()
	if fovConn then fovConn:Disconnect(); fovConn = nil end
	local cam = Workspace.CurrentCamera
	if not cam then return end
	fovConn = cam:GetPropertyChangedSignal("FieldOfView"):Connect(function()
		if not fovGuard and Flags.fov_on then applyFov() end
	end)
end
hookCamera()
connect(Workspace:GetPropertyChangedSignal("CurrentCamera"), hookCamera)
RunService:BindToRenderStep("SHFov", Enum.RenderPriority.Last.Value, applyFov)
Callbacks.fov_on = function() applyFov() end
Callbacks.fov_val = function()
	if ready and not loadingCfg and not Flags.fov_on then Setters.fov_on(true) end
	applyFov()
end

-- ================= Misc: infinite stamina =================
local SprintPool
pcall(function() SprintPool = require(Shared.SprintPool) end)
local stam = { on = false, cfgOrig = {}, origStep = nil }
local STAM_CFG = { Full = 1e9, Refill = 0.05, Delay = 0 }
local function stamSet(on)
	stam.on = on
	local C
	pcall(function() C = require(Shared.Config).Sprint end)
	if on then
		if type(C) == "table" then
			for k, v in pairs(STAM_CFG) do
				if stam.cfgOrig[k] == nil then stam.cfgOrig[k] = { had = C[k] ~= nil, val = C[k] } end
				C[k] = v
			end
		end
		if SprintPool and type(SprintPool.step) == "function" and not stam.origStep then
			stam.origStep = SprintPool.step
			SprintPool.step = function(pool, ...)
				local a, b = stam.origStep(pool, ...)
				if stam.on and type(pool) == "table" then
					pool.v = 1; pool.tired = false
					return 1, false
				end
				return a, b
			end
		end
	else
		if type(C) == "table" then
			for k, o in pairs(stam.cfgOrig) do C[k] = o.had and o.val or nil end
			stam.cfgOrig = {}
		end
	end
end
Callbacks.inf_stamina = stamSet

-- ================= HUD / watermark =================
local hud = new("Frame", { Size = UDim2.fromOffset(236, 124), Position = UDim2.new(1, -250, 0, 14), BackgroundColor3 = theme.panel, BackgroundTransparency = 0.08, BorderSizePixel = 0 }, layer)
corner(hud, 10); stroke(hud, theme.stroke, 1)
local hudBar = new("Frame", { Size = UDim2.new(0, 3, 1, -16), Position = UDim2.fromOffset(8, 8), BorderSizePixel = 0 }, hud)
corner(hudBar, 2); accent(hudBar, "BackgroundColor3")
local hudText = new("TextLabel", { Size = UDim2.new(1, -26, 1, -12), Position = UDim2.fromOffset(20, 6), BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 12, TextColor3 = theme.text, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, RichText = true }, hud)

local wm = new("Frame", { Size = UDim2.fromOffset(300, 26), Position = UDim2.fromOffset(14, 14), BackgroundColor3 = theme.panel, BackgroundTransparency = 0.08, BorderSizePixel = 0 }, layer)
corner(wm, 7); stroke(wm, theme.stroke, 1)
local wmBar = new("Frame", { Size = UDim2.new(0, 3, 1, -10), Position = UDim2.fromOffset(7, 5), BorderSizePixel = 0 }, wm)
corner(wmBar, 2); accent(wmBar, "BackgroundColor3")
local wmText = new("TextLabel", { Text = "spin & hide", Font = Enum.Font.GothamMedium, TextSize = 12, TextColor3 = theme.text, BackgroundTransparency = 1, Position = UDim2.fromOffset(20, 0), Size = UDim2.new(1, -26, 1, 0), TextXAlignment = Enum.TextXAlignment.Left }, wm)

local frames, lastT, hudAccum = 0, os.clock(), 0
connect(RunService.RenderStepped, function(dt)
	frames += 1
	local now = os.clock()
	if now - lastT >= 0.5 then
		local fps = math.floor(frames / (now - lastT) + 0.5)
		local ping = 0
		pcall(function() ping = math.floor(game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue() + 0.5) end)
		wmText.Text = ("spin & hide  |  %s  |  %d fps  |  %d ms"):format(LP.Name, fps, ping)
		frames, lastT = 0, now
	end
	hudAccum += dt
	if hudAccum < 0.25 then return end
	hudAccum = 0
	if not Flags.hud_info then return end
	local live = roundLive()
	local zm = zombieMode()
	local left = ""
	local ends = rs("EndsAt")
	if type(ends) == "number" then
		local t = ends - Workspace:GetServerTimeNow()
		if t > 0 and t < 7200 then left = string.format("%d:%02d", math.floor(t / 60), math.floor(t % 60)) end
	end
	local roleLine
	if zm then
		local zs, humans = {}, 0
		for _, p in ipairs(Players:GetPlayers()) do
			if isZombiePlayer(p) then
				zs[#zs + 1] = '<font color="' .. hex(Flags.color_zombie) .. '">' .. esc(p.DisplayName) .. "</font>"
			elseif p.Character and p.Character:GetAttribute("InLobby") ~= true and charInfo(p) then
				humans += 1
			end
		end
		roleLine = "Zombies: " .. (#zs > 0 and table.concat(zs, ", ") or "-") .. "   Shooters: " .. humans
	else
		local names = {}
		for _, p in ipairs(Players:GetPlayers()) do
			if isShooterPlayer(p) then names[#names + 1] = '<font color="' .. hex(Flags.color_shooter) .. '">' .. esc(p.DisplayName) .. "</font>" end
		end
		roleLine = "Shooters: " .. (#names > 0 and table.concat(names, ", ") or (live and "-" or "none yet"))
	end
	hudText.Text = table.concat({
		'<font color="' .. hex(theme.accent) .. '"><b>ROUND</b></font>',
		"Mode: " .. esc(rs("Mode") or "-") .. "   Phase: " .. esc(rs("Phase") or "-"),
		"Alive: " .. tostring(rs("Alive") or "-") .. " / " .. tostring(rs("InMatch") or "-") .. (left ~= "" and ("   Time: " .. left) or ""),
		roleLine,
		"Map: " .. esc(rs("MapName") or "-"),
	}, "\n")
end)

-- ================= config =================
local CFG_DIR, CFG_FILE = "SpinHideMenu", "SpinHideMenu/config.json"
local function serialize()
	local t = {}
	for k, v in pairs(Flags) do
		if typeof(v) == "Color3" then t[k] = { _c = true, r = v.R, g = v.G, b = v.B }
		elseif type(v) == "table" then t[k] = { _k = true, t = v.t, n = v.n }
		else t[k] = v end
	end
	return HttpService:JSONEncode(t)
end
local function saveConfig()
	if not (writefile and makefolder and isfolder) then notify("Config", "Executor can't write files", 3); return end
	if not isfolder(CFG_DIR) then makefolder(CFG_DIR) end
	writefile(CFG_FILE, serialize())
	notify("Config saved", CFG_FILE, 3)
end
local function loadConfig()
	if not (readfile and isfile) or not isfile(CFG_FILE) then notify("Config", "No saved config found", 3); return end
	local ok, t = pcall(function() return HttpService:JSONDecode(readfile(CFG_FILE)) end)
	if not ok or type(t) ~= "table" then notify("Config", "Saved config is unreadable", 3); return end
	loadingCfg = true
	for k, v in pairs(t) do
		if Setters[k] then
			local val = v
			if type(v) == "table" and v._c then val = Color3.new(v.r, v.g, v.b)
			elseif type(v) == "table" and v._k then val = { t = v.t, n = v.n } end
			pcall(Setters[k], val)
		end
	end
	loadingCfg = false
	notify("Config loaded", CFG_FILE, 3)
end

-- ================= wiring =================
local menuOpen = true
local function toggleMenu()
	menuOpen = not menuOpen
	win.Visible = menuOpen
	if menuOpen then winScale.Scale = 0.92; tween(winScale, 0.18, { Scale = 1 }) end
end

local function unload()
	for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
	if fovConn then pcall(function() fovConn:Disconnect() end) end
	pcall(function() RunService:UnbindFromRenderStep("SHAim") end)
	pcall(function() RunService:UnbindFromRenderStep("SHFov") end)
	pcall(function() RunService:UnbindFromRenderStep("SHFb") end)
	if fbActive or fbOrig then pcall(Callbacks.fullbright, false) end
	pcall(stamSet, false)
	if SprintPool and stam.origStep then pcall(function() SprintPool.step = stam.origStep end) end
	local cam = Workspace.CurrentCamera
	if origFov and cam then cam.FieldOfView = origFov end
	for p in pairs(P) do destroyP(p) end
	gui:Destroy(); layer:Destroy(); espFolder:Destroy()
	getgenv().SHMenu_Unload = nil
	getgenv().SHMenu = nil
end
getgenv().SHMenu_Unload = unload
getgenv().SHMenu = { Flags = Flags }

addButton(set, "Unload menu", unload)
for _, child in ipairs(set:GetChildren()) do
	if child:IsA("TextButton") then
		if child.Text == "Save config" then connect(child.MouseButton1Click, saveConfig)
		elseif child.Text == "Load config" then connect(child.MouseButton1Click, loadConfig) end
	end
end

Callbacks.watermark = function(v) wm.Visible = v end
Callbacks.hud_info = function(v) hud.Visible = v end
Callbacks.accent = function(c) setAccent(c) end
Callbacks.ui_trans = function(v) win.BackgroundTransparency = v / 100 end
Callbacks.aim_mode = function() toggled = false end
Callbacks.aim_enabled = function(v) if not v then toggled = false; lockedPlayer, idle = nil, false end end

connect(UIS.InputBegan, function(input, gp)
	if listening then
		local l = listening
		if input.UserInputType == Enum.UserInputType.Keyboard then
			listening = nil
			if input.KeyCode == Enum.KeyCode.Escape then
				l.btn.Text = "[ " .. bindName(Flags[l.flag]) .. " ]"
			else
				Setters[l.flag]({ t = "KeyCode", n = input.KeyCode.Name })
			end
		elseif input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.MouseButton2 or input.UserInputType == Enum.UserInputType.MouseButton3 then
			listening = nil
			Setters[l.flag]({ t = "UserInputType", n = input.UserInputType.Name })
		end
		return
	end
	if UIS:GetFocusedTextBox() then return end
	if matchBind("menu_key", input) then toggleMenu() end
	if Flags.aim_mode == "Toggle" and matchBind("aim_key", input) then
		toggled = not toggled
		if not toggled then lockedPlayer, idle = nil, false end
	end
end)

for flag, cb in pairs(Callbacks) do
	if Flags[flag] ~= nil then pcall(cb, Flags[flag]) end
end
ready = true
selectTab("Visuals")

-- ================= self test =================
task.wait(0.5)
local tracked, inTree, flagCount = 0, 0, 0
for _ in pairs(P) do tracked += 1 end
for _, d in ipairs(espFolder:GetChildren()) do if d:IsA("Highlight") and d:IsDescendantOf(game) then inTree += 1 end end
for _ in pairs(Flags) do flagCount += 1 end

-- fullbright test: turn it on, check the lighting really changed, then turn it off and check it was restored
local b0, a0, e0, f0 = Lighting.Brightness, Lighting.Ambient, Lighting.ExposureCompensation, Lighting.FogEnd
Setters.fullbright(true, true); Callbacks.fullbright(true)
task.wait(0.6)
local b1, a1, e1, f1 = Lighting.Brightness, Lighting.Ambient, Lighting.ExposureCompensation, Lighting.FogEnd
local killed = #fbDisabled
Setters.fullbright(false, true); Callbacks.fullbright(false)
task.wait(0.3)
local b2, a2 = Lighting.Brightness, Lighting.Ambient

print(("Menu v4 | flags: %d | players tracked: %d | 3D ESP objects in game tree: %d"):format(flagCount, tracked, inTree))
print(("Mode: %s | zombie mode now: %s (zombie mode name: %s)"):format(tostring(rs("Mode")), tostring(zombieMode()), ZOMBIE_MODE))
print(("Fullbright test: before B=%.2f A=%.2f Exp=%.2f Fog=%d | ON B=%.2f A=%.2f Exp=%.2f Fog=%d (game listeners switched off: %d) | restored B=%.2f A=%.2f"):format(b0, a0.R, e0, f0, b1, a1.R, e1, f1, killed, b2, a2.R))

return { Stop = unload }
