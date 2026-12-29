--[[
Panneau avion -> Build a Boat for Treasure. Remplace AVION_ASSIST.luau.
Lancer :  loadstring(readfile("AVION_PANEL.luau"))()
Maj droite : afficher ou cacher. Glisser l'en-tete pour deplacer. Les reglages sont gardes dans AVION_PANEL_reglages.json.
L'allegement passe par le PropertiesTool du jeu ; si l'avion est deja lance, il est fait en local. Le reste est local.
Relancer le script l'arrete proprement avant de le redemarrer.
]]
local CONFIG = {
	LIGHTEN = true, INFINITE_FUEL = true, AUTO_LEVEL = true, INVINCIBLE = true, PILOT_VIEW = true, BOOST = true, DAYLIGHT = false, AEROBATIC = false, CAMERA_ROLL = true, JET_SOUND = true, JET_FX = true, SOUND_MIX = 1, GUN = true,
	GUN_RATE = 50, GUN_SPEED = 2600, GUN_RANGE = 3500, GUN_SPREAD = 0.0025,   -- balles tracantes par seconde, studs par seconde, studs, radians
	GEAR_UP = false,        -- train rentre ; volontairement non sauvegarde
	GEAR_KEY = Enum.KeyCode.G, GEAR_MIN_SPEED = 40, MAIN_GEAR_ANGLE = 90, NOSE_GEAR_ANGLE = 90,
	SPEED = 200, SPEED_MIN = 50, SPEED_MAX = 600, SPEED_STEP = 10,
	LEVEL_SPEED = 0.8,      -- vitesse maximale de remise a plat, en radians par seconde
	ROLL_RATE = 2.8, PITCH_RATE = 1.8, TURN_RATE = 0.9, RAMP = 3.5,   -- vol acrobatique : radians par seconde ; RAMP = rapidite de montee en puissance
	AERO_MIN_SPEED = 40,    -- en dessous, conduite normale du jeu pour rouler au sol
	HULL_DENSITY = "0.4",   -- MetalBlock, GoldBlock, FabricBlock
	WHEEL_MASS = 50, TURBINE_MASS = 40,
	HEAVY = 1200,           -- au-dela, l'avion est considere comme non allege
	FUEL = 90,
}
local SAVED = { "LIGHTEN", "INFINITE_FUEL", "AUTO_LEVEL", "INVINCIBLE", "PILOT_VIEW", "BOOST", "DAYLIGHT", "AEROBATIC", "CAMERA_ROLL", "JET_SOUND", "JET_FX", "SOUND_MIX", "GUN", "SPEED" }
local SETTINGS_FILE = "AVION_PANEL_reglages.json"

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local player = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G
if env.PlaneAssistStop then pcall(env.PlaneAssistStop) end

pcall(function()
	if not (isfile and isfile(SETTINGS_FILE)) then return end
	local data = HttpService:JSONDecode(readfile(SETTINGS_FILE))
	for _, key in ipairs(SAVED) do
		if type(data[key]) == type(CONFIG[key]) then CONFIG[key] = data[key] end
	end
	CONFIG.SPEED = math.clamp(CONFIG.SPEED, CONFIG.SPEED_MIN, CONFIG.SPEED_MAX)
end)
local function saveSettings()
	local data = {}
	for _, key in ipairs(SAVED) do data[key] = CONFIG[key] end
	pcall(function() writefile(SETTINGS_FILE, HttpService:JSONEncode(data)) end)
end

local alive = true
local connections = {}
local function connect(signal, callback)
	local c = signal:Connect(callback)
	connections[#connections + 1] = c
	return c
end
local setStatus = function(_) end          -- branche plus bas sur l'interface
local function say(text)
	env.PlaneAssistStatus = text
	setStatus(text)
end

local function folder()
	local blocks = workspace:FindFirstChild("Blocks")
	return blocks and blocks:FindFirstChild(player.Name)
end

local function massOf(model)
	local total = 0
	for _, part in ipairs(model:GetDescendants()) do
		if part:IsA("BasePart") then total += part.Mass end
	end
	return total
end

-- ===== carburant et vitesse =====
local turbines = {}
local originalSpeeds = {}   -- valeurs du jeu, remises a l'arret du script
local function applySpeed(turbine)
	for _, name in ipairs({ "MaxSpeed", "MaxStageSpeed" }) do
		local value = turbine:FindFirstChild(name)
		if value then
			if originalSpeeds[value] == nil then originalSpeeds[value] = value.Value end
			local wanted = CONFIG.BOOST and CONFIG.SPEED or originalSpeeds[value]
			if value.Value ~= wanted then value.Value = wanted end
		end
	end
end
connect(RunService.Heartbeat, function()
	for index = #turbines, 1, -1 do
		local fuel = turbines[index]
		if not fuel.Parent then
			table.remove(turbines, index)
			continue
		end
		applySpeed(fuel.Parent)
		if CONFIG.INFINITE_FUEL and fuel.Value > 0 and fuel.Value < CONFIG.FUEL - 1 then
			fuel.Value = CONFIG.FUEL
		end
	end
end)

-- ===== remise a plat =====
-- touches du PilotSeat : W S A D et fleches haut, bas, droite, gauche ; le jeu les note en attributs sur le siege
local STEER_KEYS = { "Input119", "Input115", "Input97", "Input100", "Input273", "Input274", "Input275", "Input276" }
connect(RunService.Heartbeat, function()
	if not CONFIG.AUTO_LEVEL or CONFIG.AEROBATIC then return end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seatPart = humanoid and humanoid.SeatPart
	local seat = seatPart and seatPart.Parent
	if not (seat and seat.Name == "PilotSeat" and not seatPart.Anchored) then return end
	if seatPart.AssemblyLinearVelocity.Magnitude < 25 then return end   -- au sol ou a l'arret : on ne touche a rien
	for _, key in ipairs(STEER_KEYS) do
		if seat:GetAttribute(key) then return end
	end
	local up = seatPart.CFrame.UpVector
	local axis = up:Cross(Vector3.yAxis)
	if up.Y < 0 then
		axis = axis.Magnitude > 1e-3 and axis.Unit or seatPart.CFrame.LookVector   -- sur le dos : on part du cote le plus court
	end
	local spin = axis * 2
	if spin.Magnitude > CONFIG.LEVEL_SPEED then spin = spin.Unit * CONFIG.LEVEL_SPEED end
	seatPart.AssemblyAngularVelocity = spin
end)

-- ===== vol acrobatique =====
-- Q/D : roulis progressif (tonneau si on reste appuye) ; Z/S : tangage (looping) ; l'avion incline vire tout seul du cote ou il penche.
-- Calcul pur : cadre de l'avion, vitesses de roulis et de tangage voulues, remise a plat -> vitesse angulaire
local function aerobaticSpin(cf, roll, pitch, level)
	local spin = cf.LookVector * roll + cf.RightVector * pitch + Vector3.yAxis * (cf.RightVector.Y * CONFIG.TURN_RATE)
	if level then
		local up = cf.UpVector
		local axis = up:Cross(Vector3.yAxis)
		if up.Y < 0 then axis = axis.Magnitude > 1e-3 and axis.Unit or cf.LookVector end
		local flat = axis * 1.6
		if flat.Magnitude > 1.1 then flat = flat.Unit * 1.1 end
		spin += flat
	end
	return spin
end
local rollRate, pitchRate = 0, 0
connect(RunService.Stepped, function(_, dt)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seatPart = humanoid and humanoid.SeatPart
	local seat = seatPart and seatPart.Parent
	if not CONFIG.AEROBATIC or not (seat and seat.Name == "PilotSeat" and not seatPart.Anchored)
		or seatPart.AssemblyLinearVelocity.Magnitude < CONFIG.AERO_MIN_SPEED then
		rollRate, pitchRate = 0, 0
		return
	end
	local function held(a, b) return (seat:GetAttribute(a) or seat:GetAttribute(b)) and 1 or 0 end
	local rollInput = held("Input100", "Input275") - held("Input97", "Input276")
	local pitchInput = held("Input119", "Input273") - held("Input115", "Input274")
	local blend = 1 - math.exp(-CONFIG.RAMP * dt)
	rollRate += (rollInput * CONFIG.ROLL_RATE - rollRate) * blend
	pitchRate += (pitchInput * CONFIG.PITCH_RATE - pitchRate) * blend
	local active = rollInput ~= 0 or pitchInput ~= 0
	local spin = aerobaticSpin(seatPart.CFrame, rollRate, pitchRate, CONFIG.AUTO_LEVEL and not active)
	local mover = seatPart:FindFirstChild("BAV")
	if mover and mover.MaxTorque.X > 0 then mover.AngularVelocity = spin end   -- touche enfoncee : on remplace la consigne du jeu
	seatPart.AssemblyAngularVelocity = spin
end)

-- ===== vue pilote =====
-- le jeu met la camera 5 studs au-dessus du siege ; en premiere personne, on la descend en face du HUD
local EYE_HEIGHT = 3.05
-- Roulis de l'avion autour de son axe. La reference "haut" est transportee avec le nez : un looping ne retourne pas la vue d'un coup,
-- un tonneau fait bien tourner la camera de 360 degres. Calcul pur : renvoie la nouvelle reference et l'angle.
local function trackRoll(reference, cf, dt)
	local look, up = cf.LookVector, cf.UpVector
	reference = reference or Vector3.yAxis
	reference -= look * reference:Dot(look)
	reference = reference.Magnitude > 1e-3 and reference.Unit or up
	local level = Vector3.yAxis - look * look.Y
	if up.Y > 0.3 and level.Magnitude > 0.3 then          -- a peu pres a l'endroit : on se recale doucement sur l'horizon
		local mixed = reference:Lerp(level.Unit, 1 - math.exp(-3 * dt))
		if mixed.Magnitude > 1e-3 then reference = mixed.Unit end
	end
	return reference, math.atan2(reference:Cross(up):Dot(look), reference:Dot(up))
end
local rollReference, rollWeight, plainCamera = nil, 0, nil
-- le script de camera du jeu repart de la vue precedente : on lui rend la vue non inclinee avant son calcul
RunService:BindToRenderStep("AvionCameraAvant", Enum.RenderPriority.Camera.Value - 1, function()
	local camera = workspace.CurrentCamera
	if plainCamera and camera then camera.CFrame = plainCamera end
	plainCamera = nil
end)
RunService:BindToRenderStep("AvionVuePilote", Enum.RenderPriority.Camera.Value + 1, function(dt)
	local camera = workspace.CurrentCamera
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seatPart = humanoid and humanoid.SeatPart
	if not (camera and seatPart and seatPart.Parent and seatPart.Parent.Name == "PilotSeat") then
		rollReference, rollWeight = nil, 0
		return
	end
	local plain, moved = camera.CFrame, false
	if CONFIG.PILOT_VIEW and (camera.CFrame.Position - camera.Focus.Position).Magnitude <= 1.5 then
		local shift = seatPart.CFrame.UpVector * (EYE_HEIGHT - seatPart.CFrame:PointToObjectSpace(camera.Focus.Position).Y)
		camera.CFrame += shift
		camera.Focus += shift
		moved = true
	end
	local roll
	rollReference, roll = trackRoll(rollReference, seatPart.CFrame, dt)
	local flying = CONFIG.CAMERA_ROLL and not seatPart.Anchored and seatPart.AssemblyLinearVelocity.Magnitude > 25
	rollWeight += ((flying and 1 or 0) - rollWeight) * (1 - math.exp(-6 * dt))
	if rollWeight > 0.01 then
		local pivot = CFrame.new(camera.Focus.Position)
		camera.CFrame = pivot * CFrame.fromAxisAngle(seatPart.CFrame.LookVector, roll * rollWeight) * pivot:Inverse() * camera.CFrame
		moved = true
	end
	if moved then plainCamera = plain end
end)

-- ===== plein jour =====
local savedClock
local function setDaylight(on)
	if on then
		savedClock = savedClock or Lighting.ClockTime
	elseif savedClock then
		Lighting.ClockTime = savedClock
		savedClock = nil
	end
end
connect(RunService.Heartbeat, function()
	if CONFIG.DAYLIGHT and math.abs(Lighting.ClockTime - 14.5) > 0.01 then Lighting.ClockTime = 14.5 end
end)

-- ===== allegement =====
local function findPlanes(root)
	local planes = {}
	local models = root:GetChildren()
	for _, seat in ipairs(models) do
		local seatPart = seat.Name == "PilotSeat" and seat:FindFirstChild("PPart")
		if seatPart then
			local linked = {}
			for _, part in ipairs(seatPart:GetConnectedParts(true)) do linked[part] = true end
			for _, model in ipairs(models) do          -- pieces portees par les servos du train
				if model.Name == "Servo" and model:FindFirstChild("PPart") and linked[model.PPart] and model:FindFirstChild("Part") then
					for _, part in ipairs(model.Part:GetConnectedParts(true)) do linked[part] = true end
				end
			end
			local plane = { seat = seat, models = {}, count = 0, mass = 0, hull = {}, wheels = {}, turbines = {}, servos = {}, switches = {} }
			for _, model in ipairs(models) do
				local part = model:FindFirstChild("PPart")
				if part and (linked[part] or model == seat) then
					plane.count += 1
					table.insert(plane.models, model)
					plane.mass += massOf(model)
					if model.Name == "MetalBlock" or model.Name == "GoldBlock" or model.Name == "FabricBlock" then
						table.insert(plane.hull, model)
					elseif model.Name:find("Wheel") then
						table.insert(plane.wheels, model)
					elseif model.Name == "Servo" then
						table.insert(plane.servos, model)
					elseif model.Name == "Switch" then
						table.insert(plane.switches, model)
					elseif model.Name == "JetTurbine" then
						table.insert(plane.turbines, model)
					end
				end
			end
			if #plane.turbines > 0 then table.insert(planes, plane) end
		end
	end
	return planes
end

-- ===== invincibilite =====
local touched = {}   -- part -> { CanTouch, CanCollide } d'origine
local function setGhost(plane, piloted)
	for _, model in ipairs(plane.models) do
		local isWheel = model.Name:find("Wheel") ~= nil
		for _, part in ipairs(model:GetDescendants()) do
			if part:IsA("BasePart") and not part:IsA("VehicleSeat") then
				local original = touched[part]
				if not original then
					original = { part.CanTouch, part.CanCollide }
					touched[part] = original
				end
				local canTouch = original[1] and not piloted
				local canCollide = original[2] and (not piloted or (isWheel and not CONFIG.GEAR_UP))
				if part.CanTouch ~= canTouch then part.CanTouch = canTouch end
				if part.CanCollide ~= canCollide then part.CanCollide = canCollide end
			end
		end
	end
end
local function restoreTouch()
	for part, original in pairs(touched) do
		if part.Parent then
			part.CanTouch, part.CanCollide = original[1], original[2]
		end
	end
	table.clear(touched)
end

local function lighten(plane)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local tool = player.Backpack:FindFirstChild("PropertiesTool") or (character and character:FindFirstChild("PropertiesTool"))
	if not (humanoid and humanoid.Health > 0 and tool) then return false end
	if tool.Parent ~= character then
		humanoid:EquipTool(tool)
		task.wait(0.4)
	end
	local remote = tool:FindFirstChild("SetPropertieRF")
	if not remote then return false end
	local function toMass(models, mass)
		local first = models[1]
		if not first then return end
		local density = first.PPart.CurrentPhysicalProperties.Density
		remote:InvokeServer("Density", models, ("%.4f"):format(density * mass / massOf(first)))
		task.wait(0.4)
	end
	remote:InvokeServer("Density", plane.hull, CONFIG.HULL_DENSITY)
	task.wait(0.4)
	toMass(plane.wheels, CONFIG.WHEEL_MASS)
	toMass(plane.turbines, CONFIG.TURBINE_MASS)
	task.wait(1)
	humanoid:UnequipTools()
	return true
end

-- plan B : bateau deja lance, le jeu a retire les outils. Allegement local, valable parce que ton client simule l'avion que tu pilotes.
local function lightenLocal(plane)
	local function setDensity(part, density)
		local old = part.CurrentPhysicalProperties
		part.CustomPhysicalProperties = PhysicalProperties.new(math.max(density, 0.01), old.Friction, old.Elasticity, old.FrictionWeight, old.ElasticityWeight)
	end
	for _, model in ipairs(plane.hull) do
		for _, part in ipairs(model:GetDescendants()) do
			if part:IsA("BasePart") then setDensity(part, tonumber(CONFIG.HULL_DENSITY)) end
		end
	end
	local function toMass(models, target)
		for _, model in ipairs(models) do
			local ratio = target / math.max(massOf(model), 0.01)
			if ratio < 1 then
				for _, part in ipairs(model:GetDescendants()) do
					if part:IsA("BasePart") then setDensity(part, part.CurrentPhysicalProperties.Density * ratio) end
				end
			end
		end
	end
	toMass(plane.wheels, CONFIG.WHEEL_MASS)
	toMass(plane.turbines, CONFIG.TURBINE_MASS)
end
local function hasTool()
	local character = player.Character
	return player.Backpack:FindFirstChild("PropertiesTool") or (character and character:FindFirstChild("PropertiesTool"))
end

-- ===== train motorise =====
-- plan AVION_TRAIN.Build : 2 servos relies a 1 interrupteur. Actionne par le systeme d'entrees du jeu, donc visible par tous.
local gearPlane          -- avion pilote, s'il a un train motorise
local inputBulk = game:GetService("ReplicatedStorage"):WaitForChild("InputLocalScript"):WaitForChild("AddBulk")
local function gearReady(plane) return plane and plane.seat.Parent and #plane.servos > 0 and #plane.switches > 0 end
local function prepareGear(plane)          -- avant le lancement : angles et liaisons que l'autobuild n'aurait pas poses
	if not (gearReady(plane) and hasTool() and plane.seat.PPart.Anchored) then return true end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (humanoid and humanoid.Health > 0) then return false end
	local function use(name)
		local tool = character:FindFirstChild(name) or player.Backpack:FindFirstChild(name)
		if tool and tool.Parent ~= character then humanoid:EquipTool(tool) task.wait(0.4) end
		return tool
	end
	local good = true
	for _, servo in ipairs(plane.servos) do
		local isMain = plane.seat.VehicleSeat.CFrame:PointToObjectSpace(servo.PPart.Position).Z > 10
		local angle = isMain and CONFIG.MAIN_GEAR_ANGLE or CONFIG.NOSE_GEAR_ANGLE
		if math.abs(servo.TargetAngle.Value - angle) > 0.5 then
			good = false
			local tool = use("PropertiesTool")
			if tool then tool.SetPropertieRF:InvokeServer("Servo angle", { servo }, tostring(angle)) task.wait(0.3) end
		end
		local bound = false
		for _, ref in ipairs(servo:GetChildren()) do
			if ref.Name == "ControllerRef" and ref.Value == plane.switches[1] then bound = true end
		end
		if not bound then
			good = false
			local bind, tool = servo.BindLeft, use("BindTool")
			if tool then tool.RF:InvokeServer({ [bind.ActionName.Value] = { bind } }, { plane.switches[1] }, {}, false, false) task.wait(0.3) end
		end
	end
	if not good then humanoid:UnequipTools() end
	return good
end
local GEAR_SOUNDS = { motor = 82736478975986, lockUp = 85215599577429, lockDown = 81981366308864 }          -- bruitages mecaniques, sans voix
local function gearSound(plane, up)
	if not CONFIG.JET_SOUND then return end
	local seatPart = plane.seat:FindFirstChild("VehicleSeat")
	if not seatPart then return end
	local function play(id, volume, after, speed)
		local s = Instance.new("Sound")
		s.Name = "AvionTrain"
		s.SoundId = "rbxassetid://" .. id
		s.Volume = volume
		s.PlaybackSpeed = speed
		s.RollOffMinDistance = 50
		s.Parent = seatPart
		task.delay(after, function() if s.Parent then s:Play() end end)
		game:GetService("Debris"):AddItem(s, 6)
	end
	local speed = up and 1 or 0.85          -- plus grave quand le train sort
	play(GEAR_SOUNDS.motor, 2.2, 0, speed)
	play(up and GEAR_SOUNDS.lockUp or GEAR_SOUNDS.lockDown, 2.5, 1.25 / speed, speed)
end
local function moveGear(up)          -- renvoie faux si le train ne peut pas bouger
	local plane = gearPlane
	if not gearReady(plane) then say("Pas de train motoris\u{00E9} sur cet avion") return false end
	if up and plane.seat.VehicleSeat.AssemblyLinearVelocity.Magnitude < CONFIG.GEAR_MIN_SPEED then
		say("Train : prends d'abord de la vitesse")
		return false
	end
	inputBulk:Fire(player.UserId, { { plane.switches[1], true, false, false, player.Character, true, true, true, up } })
	gearSound(plane, up)
	local function wheels(collide)
		for _, model in ipairs(plane.wheels) do
			for _, part in ipairs(model:GetDescendants()) do
				if part:IsA("BasePart") then
					touched[part] = touched[part] or { part.CanTouch, part.CanCollide }
					part.CanCollide = collide and touched[part][2]
				end
			end
		end
	end
	if up then
		wheels(false)          -- rentrees, les roues traversent la coque
	else
		task.delay(0.6, function() if not CONFIG.GEAR_UP then wheels(true) end end)
	end
	return true
end

-- ===== son et flammes de reacteur (local) =====
-- sons publics de la bibliotheque Roblox, charges et mesures le 29/12/2026
-- couche : { numero du son, volume, vitesse de lecture, quand : "vol" = moteur tournant, "post" = reacteur allume, "vite" = monte avec la vitesse }
local MIXES = {
	{ "Postcombustion", { 118937523258234, 1.0, 0.94, "post" }, { 118937523258234, 0.7, 0.86, "post" }, { 129023216179361, 0.35, 0.9, "vol" }, { 9256552196, 0.2, 0.95, "vite" } },
	{ "Plein gaz", { 80026122002509, 0.7, 0.95, "post" }, { 118937523258234, 0.8, 0.88, "post" }, { 129023216179361, 0.3, 0.9, "vol" } },
	{ "Chasseur, arri\u{00E8}re", { 118423475822395, 0.8, 0.97, "post" }, { 86419250162498, 0.6, 0.92, "post" }, { 128358172117034, 0.3, 1, "vol" } },
	{ "Souffle grave", { 83759823232857, 0.8, 0.8, "post" }, { 118937523258234, 0.8, 0.8, "post" }, { 129023216179361, 0.25, 0.85, "vol" } },
	{ "Rugissement", { 134867975503106, 0.55, 0.9, "post" }, { 88189724949808, 0.8, 0.9, "post" }, { 9256552196, 0.35, 0.95, "vite" }, { 129023216179361, 0.3, 0.9, "vol" } },
	{ "F-18 simple", { 86419250162498, 0.9, 0.95, "post" }, { 129023216179361, 0.5, 0.9, "vol" }, { 9256552196, 0.35, 1, "vite" } },
}
-- un fichier AVION_SON.mp3, .ogg ou .wav pose dans le dossier de MacSploit devient un choix de plus
for _, extension in ipairs({ "mp3", "ogg", "wav" }) do
	local file = "AVION_SON." .. extension
	local ok, asset = pcall(function() return isfile(file) and getcustomasset(file) end)
	if ok and asset then table.insert(MIXES, { "Mon fichier", { asset, 1, 1, "post" }, { asset, 0.3, 0.8, "vol" } }) break end
end
local NOZZLES = { Vector3.new(1.5, -0.3, 46.8), Vector3.new(-1.5, -0.3, 46.8) }          -- tuyeres, repere du siege
local rigs = {}          -- siege -> effets
local rocketVolume, rocketTrail = {}, {}          -- valeurs du jeu, remises a l'arret

local function loopLayer(id, parent)          -- deux lecteurs en fondu croise : les sons font 3 a 5 s, la boucle simple s'entendrait
	local voices = {}
	for i = 1, 2 do
		voices[i] = Instance.new("Sound")
		voices[i].Name = "AvionF18"
		voices[i].SoundId = type(id) == "number" and "rbxassetid://" .. id or id
		voices[i].Volume = 0
		voices[i].RollOffMinDistance = 60
		voices[i].RollOffMaxDistance = 2500
		voices[i].Parent = parent
	end
	local layer = { voices = voices, current = 1 }
	function layer.update(volume, speed)
		local a, b = voices[layer.current], voices[3 - layer.current]
		local length = a.TimeLength
		if length <= 0 or volume < 0.01 then
			for _, v in ipairs(voices) do if v.IsPlaying then v:Stop() end end
			return
		end
		a.PlaybackSpeed, b.PlaybackSpeed = speed, speed
		local fade = length * 0.3
		if not a.IsPlaying then a.TimePosition = 0 a:Play() end
		local left = length - a.TimePosition
		if left < fade then
			if not b.IsPlaying then b.TimePosition = 0 b:Play() end
			local t = math.clamp(1 - left / fade, 0, 1)
			a.Volume = volume * math.cos(t * math.pi / 2)
			b.Volume = volume * math.sin(t * math.pi / 2)
			if t > 0.97 then a:Stop() layer.current = 3 - layer.current end
		else
			a.Volume = b.IsPlaying and a.Volume or volume
			if b.IsPlaying then b:Stop() end
			a.Volume = volume
		end
	end
	return layer
end
local function colors(...)
	local list, points = { ... }, {}
	for i, c in ipairs(list) do points[i] = ColorSequenceKeypoint.new((i - 1) / (#list - 1), c) end
	return ColorSequence.new(points)
end
local function fades(...)
	local list, points = { ... }, {}
	for i, v in ipairs(list) do points[i] = NumberSequenceKeypoint.new((i - 1) / (#list - 1), v) end
	return NumberSequence.new(points)
end
local function makeRig(seatPart, turbine)
	local rig = { seat = seatPart, turbine = turbine, power = 0, objects = {}, beams = {}, emitters = {}, lights = {} }
	local function new(class, properties, parent)
		local o = Instance.new(class)
		o.Name = "AvionF18"
		for key, value in pairs(properties) do o[key] = value end
		o.Parent = parent
		rig.objects[#rig.objects + 1] = o
		return o
	end
	for _, nozzle in ipairs(NOZZLES) do
		local function beam(from, to, w0, w1, color, fade)
			local a0 = new("Attachment", { Position = nozzle + Vector3.new(0, 0, from) }, seatPart)
			local a1 = new("Attachment", { Position = nozzle + Vector3.new(0, 0, to) }, seatPart)
			local b = new("Beam", { Attachment0 = a0, Attachment1 = a1, FaceCamera = true, Segments = 2, Width0 = w0, Width1 = w1, LightEmission = 1, LightInfluence = 0, Color = color, Transparency = fade, Enabled = false }, seatPart)
			rig.beams[#rig.beams + 1] = { beam = b, a0 = a0, a1 = a1, from = from, to = to, nozzle = nozzle, w0 = w0, w1 = w1 }
		end
		beam(0, 11, 2.1, 0.5, colors(Color3.fromRGB(255, 170, 80), Color3.fromRGB(255, 110, 50), Color3.fromRGB(110, 90, 255)), fades(0.35, 0.6, 1))
		beam(0, 7.5, 1.5, 0.2, colors(Color3.fromRGB(255, 245, 220), Color3.fromRGB(255, 200, 120), Color3.fromRGB(150, 150, 255)), fades(0.1, 0.35, 1))
		for i = 0, 3 do          -- disques de choc de la postcombustion
			local z, w = 1.1 + i * 1.55, 1.05 - i * 0.18
			local white = colors(Color3.fromRGB(255, 250, 235), Color3.fromRGB(255, 225, 170))
			beam(z, z + 0.55, 0.1, w, white, fades(0.6, 0.15 + i * 0.12))
			beam(z + 0.55, z + 1.2, w, 0.1, white, fades(0.15 + i * 0.12, 0.8))
		end
		local mouth = new("Attachment", { CFrame = CFrame.new(nozzle) * CFrame.Angles(math.rad(90), 0, 0) }, seatPart)          -- haut de l'attache vers l'arriere
		rig.emitters[#rig.emitters + 1] = new("ParticleEmitter", {
			Texture = "rbxasset://textures/particles/fire_main.dds", LockedToPart = true, EmissionDirection = Enum.NormalId.Top, Enabled = false,
			Speed = NumberRange.new(38, 52), Lifetime = NumberRange.new(0.1, 0.2), Rate = 90, SpreadAngle = Vector2.new(3, 3), Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-200, 200),
			Size = fades(1.7, 1.2, 0.3), Transparency = fades(0.45, 0.65, 1), LightEmission = 1, LightInfluence = 0,
			Color = colors(Color3.fromRGB(255, 215, 150), Color3.fromRGB(255, 120, 50)),
		}, mouth)
		rig.lights[#rig.lights + 1] = new("PointLight", { Color = Color3.fromRGB(255, 150, 80), Range = 16, Brightness = 0, Shadows = false }, mouth)
	end
	local speaker = new("Attachment", { Position = Vector3.new(0, 0, 44) }, seatPart)
	rig.speaker, rig.layers = speaker, {}
	return rig
end
local function loadMix(rig)
	for _, layer in ipairs(rig.layers) do for _, v in ipairs(layer.voices) do v:Destroy() end end
	rig.layers = {}
	rig.mix = CONFIG.SOUND_MIX
	for i, spec in ipairs(MIXES[CONFIG.SOUND_MIX]) do
		if i > 1 then
			local layer = loopLayer(spec[1], rig.speaker)
			layer.volume, layer.speed, layer.mode = spec[2], spec[3], spec[4]
			for _, v in ipairs(layer.voices) do          -- plus de corps dans les graves, moins de sifflement
				local eq = Instance.new("EqualizerSoundEffect")
				eq.LowGain, eq.MidGain, eq.HighGain = 5, 0, -5
				eq.Parent = v
			end
			table.insert(rig.layers, layer)
		end
	end
end
local function muteRocket(turbine)          -- rejoue a chaque passage : le jeu relance le son et la trainee a l'allumage
	local sound = turbine:FindFirstChild("PPart") and turbine.PPart:FindFirstChild("Sound")
	if sound then
		if rocketVolume[sound] == nil then rocketVolume[sound] = sound.Volume end
		local wanted = CONFIG.JET_SOUND and 0 or rocketVolume[sound]
		if sound.Volume ~= wanted then sound.Volume = wanted end
	end
	local noseCone = turbine:FindFirstChild("Nose")
	for _, trail in ipairs(noseCone and noseCone:GetChildren() or {}) do
		if trail:IsA("Trail") then
			if CONFIG.JET_FX and not rocketTrail[trail] then
				rocketTrail[trail] = trail.Transparency
				trail.Transparency = NumberSequence.new(1)
			elseif not CONFIG.JET_FX and rocketTrail[trail] then
				trail.Transparency = rocketTrail[trail]
				rocketTrail[trail] = nil
			end
		end
	end
end
local function dropRig(seatPart)
	local rig = rigs[seatPart]
	if not rig then return end
	for _, layer in ipairs(rig.layers) do for _, v in ipairs(layer.voices) do v:Destroy() end end
	for _, o in ipairs(rig.objects) do o:Destroy() end
	rigs[seatPart] = nil
end
local function refreshJets(planes)
	local seen = {}
	for _, plane in ipairs(planes) do
		local seatPart, turbine = plane.seat:FindFirstChild("VehicleSeat"), plane.turbines[1]
		if seatPart and turbine then
			seen[seatPart] = true
			for _, t in ipairs(plane.turbines) do muteRocket(t) end
			if not rigs[seatPart] then rigs[seatPart] = makeRig(seatPart, turbine) end
		end
	end
	for seatPart in pairs(rigs) do if not seen[seatPart] then dropRig(seatPart) end end
end
connect(RunService.RenderStepped, function(dt)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	for seatPart, rig in pairs(rigs) do
		if not seatPart.Parent or not rig.turbine.Parent then dropRig(seatPart) continue end
		local lit = rig.turbine:GetAttribute("On") == true
		rig.power += ((lit and 1 or 0) - rig.power) * (1 - math.exp(-5 * dt))
		local p, now = rig.power, os.clock()
		local visible = CONFIG.JET_FX and p > 0.03
		for i, b in ipairs(rig.beams) do
			b.beam.Enabled = visible
			if visible then
				local flicker = 1 + 0.07 * math.sin(now * 47 + i * 1.7) + 0.05 * math.sin(now * 83 + i)
				b.a0.Position = b.nozzle + Vector3.new(0, 0, b.from * p)
				b.a1.Position = b.nozzle + Vector3.new(0, 0, b.to * p * (b.from == 0 and flicker or 1))
				b.beam.Width0, b.beam.Width1 = b.w0 * (0.6 + 0.4 * p), b.w1 * p
			end
		end
		for _, e in ipairs(rig.emitters) do e.Enabled = visible end
		for _, l in ipairs(rig.lights) do l.Brightness = visible and 2.4 * p * (1 + 0.15 * math.sin(now * 60)) or 0 end
		local aboard = humanoid and humanoid.SeatPart == seatPart
		local speed = math.clamp(seatPart.AssemblyLinearVelocity.Magnitude / 400, 0, 1.2)
		local sound = CONFIG.JET_SOUND
		if rig.mix ~= CONFIG.SOUND_MIX then loadMix(rig) end
		for _, layer in ipairs(rig.layers) do
			local gain = layer.mode == "post" and p or layer.mode == "vite" and p * math.min(speed, 1) or math.max(aboard and 0.8 or 0, p)
			layer.update(sound and layer.volume * gain or 0, layer.speed * (0.96 + 0.08 * speed))
		end
	end
end)
local function stopJets()
	for seatPart in pairs(rigs) do dropRig(seatPart) end
	for sound, volume in pairs(rocketVolume) do if sound.Parent then sound.Volume = volume end end
	for trail, transparency in pairs(rocketTrail) do if trail.Parent then trail.Transparency = transparency end end
end

-- ===== canon M61 (local : ni degats ni balles chez les autres) =====
-- bouche du canon modelise dans AVION_TRAIN.Build, repere du siege. Tout ce qui brille est attache au siege :
-- le moteur le dessine avec l'avion, sans retard, quelle que soit la vitesse.
local GUN_PORT = Vector3.new(0, 1.3, -13.25)
local GUN_LOOP, GUN_TAIL = 8509434715, 9116921379          -- boucle M61 Vulcan ; echo metallique a la fin de la rafale
local trigger, gunDebt, bullets, freeTracers, gunRig = false, 0, {}, {}, nil
local gunFolder = Instance.new("Folder")
gunFolder.Name = "AvionCanon"
gunFolder.Parent = workspace
local function ghostPart(properties)
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	for key, value in pairs(properties) do p[key] = value end
	p.Parent = gunFolder
	return p
end
local FAR = CFrame.new(0, -5000, 0)
local impactPart = ghostPart({ Transparency = 1, Size = Vector3.new(0.2, 0.2, 0.2), CFrame = FAR })
local sparks = Instance.new("ParticleEmitter")
sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
sparks.Rate, sparks.Lifetime, sparks.Speed = 0, NumberRange.new(0.15, 0.45), NumberRange.new(20, 55)
sparks.SpreadAngle, sparks.Acceleration = Vector2.new(70, 70), Vector3.new(0, -90, 0)
sparks.Size, sparks.Transparency = fades(0.9, 0.1), fades(0, 1)
sparks.Color, sparks.LightEmission = colors(Color3.fromRGB(255, 240, 190), Color3.fromRGB(255, 130, 40)), 1
sparks.Parent = impactPart
local dust = Instance.new("ParticleEmitter")
dust.Texture = "rbxasset://textures/particles/smoke_main.dds"
dust.Rate, dust.Lifetime, dust.Speed, dust.SpreadAngle = 0, NumberRange.new(0.5, 1), NumberRange.new(4, 12), Vector2.new(40, 40)
dust.Size, dust.Transparency, dust.Color = fades(1, 4.5), fades(0.5, 1), colors(Color3.fromRGB(150, 145, 135), Color3.fromRGB(110, 108, 104))
dust.Parent = impactPart
local gunRandom = Random.new()

local function dropGunRig()
	if not gunRig then return end
	for _, o in ipairs(gunRig.objects) do o:Destroy() end
	gunRig = nil
end
local function makeGunRig(seatPart)
	local rig = { seat = seatPart, objects = {}, flashes = {}, heat = 0 }
	local function new(class, properties, parent)
		local o = Instance.new(class)
		o.Name = "AvionCanon"
		for key, value in pairs(properties) do o[key] = value end
		o.Parent = parent
		rig.objects[#rig.objects + 1] = o
		return o
	end
	local muzzle = new("Attachment", { CFrame = CFrame.new(GUN_PORT) * CFrame.Angles(math.rad(-90), 0, 0) }, seatPart)          -- haut de l'attache vers l'avant
	rig.light = new("PointLight", { Color = Color3.fromRGB(255, 196, 110), Range = 20, Brightness = 0, Shadows = false }, muzzle)
	local hot = colors(Color3.fromRGB(255, 248, 225), Color3.fromRGB(255, 200, 110), Color3.fromRGB(255, 120, 40))
	for i, shape in ipairs({ { 0, 0, 1, 3.4, 0.55 }, { 0.55, 0.35, 0.8, 1.5, 0.4 }, { -0.55, 0.35, 0.8, 1.5, 0.4 }, { 0, 0.7, 0.75, 1.3, 0.4 } }) do          -- flamme de bouche en etoile
		local direction = Vector3.new(shape[1], shape[2], -shape[3]).Unit
		local a0 = new("Attachment", { Position = GUN_PORT }, seatPart)
		local a1 = new("Attachment", { Position = GUN_PORT + direction }, seatPart)
		local beam = new("Beam", { Attachment0 = a0, Attachment1 = a1, FaceCamera = true, Segments = 1, Width0 = shape[5], Width1 = 0.05, LightEmission = 1, LightInfluence = 0, Color = hot, Transparency = fades(0.05, 0.3, 1), Enabled = false }, seatPart)
		rig.flashes[i] = { beam = beam, tip = a1, direction = direction, length = shape[4], width = shape[5] }
	end
	rig.smoke = new("ParticleEmitter", {
		Texture = "rbxasset://textures/particles/smoke_main.dds", Rate = 26, Enabled = false, LockedToPart = true, EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(5, 9), Lifetime = NumberRange.new(0.15, 0.35), SpreadAngle = Vector2.new(14, 14), Rotation = NumberRange.new(0, 360),
		Size = fades(0.4, 1.6), Transparency = fades(0.72, 1), Color = colors(Color3.fromRGB(190, 188, 184), Color3.fromRGB(150, 150, 150)),
	}, muzzle)
	local function sound(id, volume, speed, looped)
		local v = new("Sound", { SoundId = "rbxassetid://" .. id, Volume = volume, PlaybackSpeed = speed, Looped = looped, RollOffMinDistance = 60, RollOffMaxDistance = 3000 }, muzzle)
		local eq = Instance.new("EqualizerSoundEffect")
		eq.LowGain, eq.MidGain, eq.HighGain = 6, 1, -4
		eq.Parent = v
		return v
	end
	rig.loop, rig.body, rig.tail = sound(GUN_LOOP, 0, 1, true), sound(GUN_LOOP, 0, 0.55, true), sound(GUN_TAIL, 1.6, 0.9, false)          -- tir, grondement une octave plus bas, echo
	return rig
end

connect(UserInputService.InputBegan, function(input, onInterface)
	if input.UserInputType == Enum.UserInputType.MouseButton1 and not onInterface then trigger = true end
end)
connect(UserInputService.InputEnded, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then trigger = false end
end)
connect(UserInputService.WindowFocusReleased, function() trigger = false end)
local function recycle(index)
	local b = bullets[index]
	b.part.CFrame = FAR
	freeTracers[#freeTracers + 1] = b.part
	bullets[index] = bullets[#bullets]
	bullets[#bullets] = nil
end
local rayFilter = RaycastParams.new()
rayFilter.FilterType = Enum.RaycastFilterType.Exclude

-- viseur : remplace le curseur du systeme tant que l'avion est arme et que la souris n'est pas sur un bouton
local sightGui = Instance.new("ScreenGui")
sightGui.Name, sightGui.ResetOnSpawn, sightGui.IgnoreGuiInset, sightGui.Enabled, sightGui.DisplayOrder = "AvionViseur", false, true, false, 40
local sight = Instance.new("Frame")
sight.Size, sight.AnchorPoint, sight.BackgroundTransparency = UDim2.fromOffset(44, 44), Vector2.new(0.5, 0.5), 1
sight.Parent = sightGui
local SIGHT_COLOR = Color3.fromRGB(120, 255, 160)
local function mark(x, y, w, h)
	local f = Instance.new("Frame")
	f.AnchorPoint, f.Position, f.Size, f.BorderSizePixel, f.BackgroundColor3 = Vector2.new(0.5, 0.5), UDim2.new(0.5, x, 0.5, y), UDim2.fromOffset(w, h), 0, SIGHT_COLOR
	f.Parent = sight
end
mark(0, 0, 2, 2) mark(0, -18, 1, 7) mark(0, 18, 1, 7) mark(-18, 0, 7, 1) mark(18, 0, 7, 1)
local circle = Instance.new("Frame")
circle.Size, circle.AnchorPoint, circle.Position, circle.BackgroundTransparency, circle.Parent = UDim2.fromOffset(26, 26), Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5), 1, sight
local circleCorner, circleStroke = Instance.new("UICorner"), Instance.new("UIStroke")
circleCorner.CornerRadius, circleCorner.Parent = UDim.new(1, 0), circle
circleStroke.Color, circleStroke.Thickness, circleStroke.Transparency, circleStroke.Parent = SIGHT_COLOR, 1, 0.25, circle
sightGui.Parent = (gethui and gethui()) or player:WaitForChild("PlayerGui")
local overPanel = function(_, _) return false end          -- branche par l'interface
local cursorHidden = false
local function hideCursor(on)
	if on then
		UserInputService.MouseIconEnabled = false          -- repete a chaque image : le jeu peut le reactiver
	elseif cursorHidden then
		UserInputService.MouseIconEnabled = true
	end
	cursorHidden = on
end
local function overButton(x, y)
	if overPanel(x, y) then return true end
	local inset = game:GetService("GuiService"):GetGuiInset()
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	for _, o in ipairs(playerGui and playerGui:GetGuiObjectsAtPosition(x - inset.X, y - inset.Y) or {}) do
		if o:IsA("GuiButton") and o.Active then return true end
	end
	return false
end

connect(RunService.RenderStepped, function(dt)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local seatPart = humanoid and humanoid.SeatPart
	local camera = workspace.CurrentCamera
	local armed = CONFIG.GUN and camera and seatPart and seatPart.Parent and seatPart.Parent.Name == "PilotSeat" and true or false
	local mouse = UserInputService:GetMouseLocation()
	local aiming = armed and not game:GetService("GuiService").MenuIsOpen and not overButton(mouse.X, mouse.Y)
	sightGui.Enabled = aiming
	hideCursor(aiming)
	if gunRig and (not armed or gunRig.seat ~= seatPart) then dropGunRig() end
	if armed and not gunRig then gunRig = makeGunRig(seatPart) end
	rayFilter.FilterDescendantsInstances = { character or gunFolder, folder() or gunFolder, gunFolder }
	local firing = armed and trigger
	if armed then
		sight.Position = UDim2.fromOffset(mouse.X, mouse.Y)
		local rig = gunRig
		for _, f in ipairs(rig.flashes) do
			local lit = firing and gunRandom:NextNumber() < 0.75
			f.beam.Enabled = lit
			if lit then
				f.tip.Position = GUN_PORT + f.direction * f.length * gunRandom:NextNumber(0.55, 1.15)
				f.beam.Width0 = f.width * gunRandom:NextNumber(0.7, 1.2)
			end
		end
		rig.light.Brightness = firing and gunRandom:NextNumber(1.5, 6) or 0
		rig.smoke.Enabled = firing
		-- montee franche, extinction courte puis echo
		rig.heat = math.clamp(rig.heat + (firing and dt * 18 or -dt * 9), 0, 1)
		rig.loop.Volume, rig.body.Volume = 1.3 * rig.heat, 0.9 * rig.heat
		rig.loop.PlaybackSpeed = 0.94 + 0.06 * rig.heat
		if firing and not rig.loop.IsPlaying then
			rig.loop:Play() rig.body:Play() rig.tail:Stop() rig.fired = true
		elseif not firing then
			if rig.fired then rig.fired = false rig.tail.TimePosition = 0 rig.tail:Play() end
			if rig.heat <= 0 and rig.loop.IsPlaying then rig.loop:Stop() rig.body:Stop() end
		end
		if firing then
			local ray = camera:ViewportPointToRay(mouse.X, mouse.Y)
			local hit = workspace:Raycast(ray.Origin, ray.Direction * CONFIG.GUN_RANGE, rayFilter)
			local target = hit and hit.Position or ray.Origin + ray.Direction * CONFIG.GUN_RANGE
			local velocity = seatPart.AssemblyLinearVelocity
			local port = seatPart.CFrame * GUN_PORT + velocity * dt          -- position de la bouche au moment ou l'image s'affiche
			gunDebt = math.min(gunDebt + dt * CONFIG.GUN_RATE, 6)
			while gunDebt >= 1 do
				gunDebt -= 1
				local spread = CFrame.Angles(gunRandom:NextNumber(-1, 1) * CONFIG.GUN_SPREAD, gunRandom:NextNumber(-1, 1) * CONFIG.GUN_SPREAD, 0)
				local direction = (CFrame.lookAt(port, target) * spread).LookVector
				local part = table.remove(freeTracers) or ghostPart({ Material = Enum.Material.Neon, Color = Color3.fromRGB(255, 190, 90), Size = Vector3.new(0.14, 0.14, 12) })
				bullets[#bullets + 1] = { part = part, position = port + direction * gunRandom:NextNumber(7, 7 + CONFIG.GUN_SPEED * dt), direction = direction, speed = CONFIG.GUN_SPEED + math.max(velocity:Dot(direction), 0), travelled = 0 }
			end
		else
			gunDebt = 0
		end
	end
	for index = #bullets, 1, -1 do
		local b = bullets[index]
		local step = b.direction * b.speed * dt
		local hit = workspace:Raycast(b.position, step, rayFilter)
		if hit then
			impactPart.CFrame = CFrame.lookAt(hit.Position, hit.Position + hit.Normal) * CFrame.Angles(math.rad(-90), 0, 0)
			sparks:Emit(5)
			dust:Emit(1)
			recycle(index)
		else
			b.position += step
			b.travelled += b.speed * dt
			if b.travelled > CONFIG.GUN_RANGE then recycle(index) else b.part.CFrame = CFrame.lookAt(b.position, b.position + b.direction) end
		end
	end
end)
local function stopGun()
	trigger = false
	dropGunRig()
	hideCursor(false)
	gunFolder:Destroy()
	sightGui:Destroy()
end

-- ===== interface =====
local C = {
	panel = Color3.fromRGB(19, 21, 24), field = Color3.fromRGB(27, 30, 34), line = Color3.fromRGB(43, 47, 53), track = Color3.fromRGB(56, 61, 69),
	text = Color3.fromRGB(228, 231, 235), dim = Color3.fromRGB(134, 141, 151), accent = Color3.fromRGB(122, 162, 199), knob = Color3.fromRGB(236, 239, 243),
	good = Color3.fromRGB(116, 176, 136), warn = Color3.fromRGB(205, 163, 92), bad = Color3.fromRGB(205, 104, 96),
}
local REGULAR, MEDIUM, BOLD = Enum.Font.BuilderSans, Enum.Font.BuilderSansMedium, Enum.Font.BuilderSansBold
local function make(class, properties, parent)
	local o = Instance.new(class)
	for key, value in pairs(properties) do o[key] = value end
	o.Parent = parent
	return o
end
local function round(o, radius) make("UICorner", { CornerRadius = UDim.new(0, radius) }, o) end
local function label(parent, text, size, color, font, position, extent, align)
	return make("TextLabel", { BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = color, Font = font, Position = position, Size = extent,
		TextXAlignment = align or Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, parent)
end
local function plain(class, properties, parent)
	properties.BorderSizePixel = 0
	if class == "TextButton" then properties.AutoButtonColor = false properties.Text = properties.Text or "" end
	return make(class, properties, parent)
end
local function animate(o, properties) TweenService:Create(o, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), properties):Play() end
local RIGHT, CENTER = Enum.TextXAlignment.Right, Enum.TextXAlignment.Center

CONFIG.SOUND_MIX = math.clamp(math.floor(CONFIG.SOUND_MIX), 1, #MIXES)
local PAGES = {
	{ "Vol", {
		{ "BOOST", "Vitesse r\u{00E9}glable", "Coup\u{00E9} : vitesse d'origine du jeu" },
		{ "AEROBATIC", "Vol acrobatique", "Q D : roulis   Z S : tangage" },
		{ "CAMERA_ROLL", "Cam\u{00E9}ra inclin\u{00E9}e", "Suit les tonneaux de l'avion" },
		{ "AUTO_LEVEL", "Remise \u{00E0} plat", "Au rel\u{00E2}chement des commandes" },
		{ "GEAR_UP", "Train rentr\u{00E9}", "Touche G" },
	} },
	{ "Syst\u{00E8}me", {
		{ "LIGHTEN", "All\u{00E8}gement automatique", "N\u{00E9}cessaire pour d\u{00E9}coller" },
		{ "INFINITE_FUEL", "Carburant illimit\u{00E9}", "R\u{00E9}servoir maintenu plein" },
		{ "INVINCIBLE", "Vol sans contact", "Traverse les obstacles" },
		{ "GUN", "Canon M61", "Clic gauche, tir au viseur" },
	} },
	{ "Rendu", {
		{ "PILOT_VIEW", "Vue pilote", "Premi\u{00E8}re personne, face au HUD" },
		{ "JET_SOUND", "Son du r\u{00E9}acteur", "Remplace le bruit d'origine" },
		{ "JET_FX", "Postcombustion", "Flammes \u{00E0} la place de la tra\u{00EE}n\u{00E9}e" },
		{ "DAYLIGHT", "Lumi\u{00E8}re de jour", "Visible par toi seul" },
	} },
}
local WIDTH, PAD, ROW, HEAD = 320, 16, 48, 58
local DATA_Y, TABS_Y = HEAD, HEAD + 58
local PAGE_Y = TABS_Y + 44
local PAGE_H = 5 * ROW + 62
local HEIGHT = PAGE_Y + PAGE_H + 44

local gui = make("ScreenGui", { Name = "PlanePanel", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 50, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, nil)
local card = plain("Frame", { Size = UDim2.fromOffset(WIDTH, HEIGHT), Position = UDim2.new(1, -WIDTH - 20, 0.5, -HEIGHT / 2), BackgroundColor3 = C.panel, ClipsDescendants = true, Active = true }, gui)
round(card, 8)
make("UIStroke", { Color = C.line, Thickness = 1 }, card)
local scale = make("UIScale", {}, card)
if workspace.CurrentCamera then scale.Scale = math.clamp((workspace.CurrentCamera.ViewportSize.Y - 40) / HEIGHT, 0.6, 1) end
local function rule(parent, y) plain("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.fromOffset(0, y), BackgroundColor3 = C.line }, parent) end

-- en-tete
local header = plain("TextButton", { Size = UDim2.new(1, 0, 0, HEAD), BackgroundTransparency = 1 }, card)
label(header, "F/A-18", 18, C.text, BOLD, UDim2.fromOffset(PAD, 11), UDim2.fromOffset(120, 20))
local dot = plain("Frame", { Size = UDim2.fromOffset(6, 6), Position = UDim2.fromOffset(PAD, 39), BackgroundColor3 = C.dim }, header)
round(dot, 3)
local statusLabel = label(header, "", 13, C.dim, REGULAR, UDim2.fromOffset(PAD + 13, 33), UDim2.new(1, -PAD * 2 - 13, 0, 18))
local fold = plain("TextButton", { Size = UDim2.fromOffset(28, 28), Position = UDim2.new(1, -PAD - 22, 0, 8), BackgroundTransparency = 1 }, header)
plain("Frame", { Size = UDim2.fromOffset(12, 1), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = C.dim }, fold)
local foldBar = plain("Frame", { Size = UDim2.fromOffset(1, 12), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = C.dim, Visible = false }, fold)
setStatus = function(text)
	statusLabel.Text = text
	dot.BackgroundColor3 = text:find("^Avion pr") and C.good or (text:find("^Erreur") or text:find("ne passe pas")) and C.bad or text:find("^Actif") and C.dim or C.warn
end

-- instruments
rule(card, DATA_Y)
local readings = {}
for i, name in ipairs({ "VITESSE", "ALTITUDE", "CARBURANT" }) do
	local x = (i - 1) / 3
	local cell = plain("Frame", { Size = UDim2.new(1 / 3, 0, 0, 57), Position = UDim2.new(x, 0, 0, DATA_Y + 1), BackgroundTransparency = 1 }, card)
	label(cell, name, 11, C.dim, MEDIUM, UDim2.fromOffset(PAD, 9), UDim2.new(1, -PAD, 0, 14))
	readings[i] = label(cell, "-", 20, C.text, MEDIUM, UDim2.fromOffset(PAD, 24), UDim2.new(1, -PAD, 0, 24))
	if i > 1 then plain("Frame", { Size = UDim2.fromOffset(1, 57), BackgroundColor3 = C.line }, cell) end
end
rule(card, TABS_Y)

-- onglets
local pages, tabs = {}, {}
local underline = plain("Frame", { Size = UDim2.new(1 / 3, 0, 0, 2), Position = UDim2.fromOffset(0, TABS_Y + 42), BackgroundColor3 = C.accent, ZIndex = 2 }, card)
rule(card, TABS_Y + 43)
local function showPage(index)
	for i, page in ipairs(pages) do
		page.Visible = i == index
		tabs[i].TextColor3 = i == index and C.text or C.dim
	end
	animate(underline, { Position = UDim2.new((index - 1) / 3, 0, 0, TABS_Y + 42) })
end

-- interrupteurs
local toggles, onChange = {}, function() end
local restoreActions = { INVINCIBLE = function(on) if not on then restoreTouch() end end, DAYLIGHT = setDaylight }
local function paintToggle(key)
	local t, on = toggles[key], CONFIG[key]
	animate(t.track, { BackgroundColor3 = on and C.accent or C.track })
	animate(t.knob, { Position = UDim2.fromOffset(on and 18 or 2, 2) })
end
local function setOption(key, on)
	if key == "GEAR_UP" and on ~= CONFIG.GEAR_UP and not moveGear(on) then return end
	CONFIG[key] = on
	if restoreActions[key] then restoreActions[key](on) end
	paintToggle(key)
	if key == "JET_SOUND" or key == "JET_FX" then for _, rig in pairs(rigs) do muteRocket(rig.turbine) end end
	onChange()
	saveSettings()
end
for i, definition in ipairs(PAGES) do
	tabs[i] = plain("TextButton", { Size = UDim2.new(1 / 3, 0, 0, 43), Position = UDim2.new((i - 1) / 3, 0, 0, TABS_Y + 1), BackgroundTransparency = 1, Text = definition[1], TextSize = 15, Font = MEDIUM, TextColor3 = C.dim }, card)
	tabs[i].Activated:Connect(function() showPage(i) end)
	local page = plain("Frame", { Size = UDim2.new(1, 0, 0, PAGE_H), Position = UDim2.fromOffset(0, PAGE_Y), BackgroundTransparency = 1, Visible = false }, card)
	pages[i] = page
	for n, row in ipairs(definition[2]) do
		local key = row[1]
		local button = plain("TextButton", { Size = UDim2.new(1, 0, 0, ROW), Position = UDim2.fromOffset(0, (n - 1) * ROW), BackgroundColor3 = C.field, BackgroundTransparency = 1 }, page)
		label(button, row[2], 15, C.text, MEDIUM, UDim2.fromOffset(PAD, 7), UDim2.new(1, -PAD * 2 - 48, 0, 18))
		label(button, row[3], 13, C.dim, REGULAR, UDim2.fromOffset(PAD, 25), UDim2.new(1, -PAD * 2 - 48, 0, 16))
		local track = plain("Frame", { Size = UDim2.fromOffset(36, 20), Position = UDim2.new(1, -PAD - 36, 0.5, -10), BackgroundColor3 = C.track }, button)
		round(track, 10)
		local knob = plain("Frame", { Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(2, 2), BackgroundColor3 = C.knob }, track)
		round(knob, 8)
		toggles[key] = { track = track, knob = knob }
		paintToggle(key)
		button.MouseEnter:Connect(function() button.BackgroundTransparency = 0 end)
		button.MouseLeave:Connect(function() button.BackgroundTransparency = 1 end)
		button.Activated:Connect(function() setOption(key, not CONFIG[key]) end)
	end
	rule(page, #definition[2] * ROW)
end

-- onglet Vol : vitesse du reacteur
local slider = plain("TextButton", { Size = UDim2.new(1, 0, 0, 61), Position = UDim2.fromOffset(0, 5 * ROW + 1), BackgroundTransparency = 1 }, pages[1])
label(slider, "Vitesse du r\u{00E9}acteur", 14, C.dim, REGULAR, UDim2.fromOffset(PAD, 9), UDim2.fromOffset(180, 18))
local speedText = label(slider, "", 15, C.text, MEDIUM, UDim2.new(1, -PAD - 80, 0, 9), UDim2.fromOffset(80, 18), RIGHT)
local rail = plain("Frame", { Size = UDim2.new(1, -PAD * 2, 0, 3), Position = UDim2.fromOffset(PAD, 42), BackgroundColor3 = C.track }, slider)
local fill = plain("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = C.accent }, rail)
local thumb = plain("Frame", { Size = UDim2.fromOffset(14, 14), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = C.knob }, rail)
round(thumb, 7)
local function drawSpeed()
	local t = (CONFIG.SPEED - CONFIG.SPEED_MIN) / (CONFIG.SPEED_MAX - CONFIG.SPEED_MIN)
	fill.Size = UDim2.fromScale(t, 1)
	thumb.Position = UDim2.fromScale(t, 0.5)
	speedText.Text = tostring(CONFIG.SPEED)
	fill.BackgroundColor3 = CONFIG.BOOST and C.accent or C.dim
	speedText.TextColor3 = CONFIG.BOOST and C.text or C.dim
end
onChange = drawSpeed
drawSpeed()
local function slideTo(x)
	local t = math.clamp((x - rail.AbsolutePosition.X) / math.max(rail.AbsoluteSize.X, 1), 0, 1)
	local raw = CONFIG.SPEED_MIN + t * (CONFIG.SPEED_MAX - CONFIG.SPEED_MIN)
	CONFIG.SPEED = math.clamp(math.floor(raw / CONFIG.SPEED_STEP + 0.5) * CONFIG.SPEED_STEP, CONFIG.SPEED_MIN, CONFIG.SPEED_MAX)
	drawSpeed()
end

-- onglet Systeme : aide au decollage
label(pages[2], "Avant Launch, attends que l'\u{00E9}tat indique \u{00AB} Avion pr\u{00EA}t \u{00BB}.", 13, C.dim, REGULAR, UDim2.fromOffset(PAD, 4 * ROW + 1), UDim2.new(1, -PAD * 2, 0, 60)).TextWrapped = true

-- onglet Rendu : choix du son
label(pages[3], "Son", 14, C.dim, REGULAR, UDim2.fromOffset(PAD, 4 * ROW + 1), UDim2.fromOffset(60, 60))
local mixText = label(pages[3], "", 14, C.text, MEDIUM, UDim2.new(1, -PAD - 190, 0, 4 * ROW + 1), UDim2.fromOffset(162, 60), CENTER)
local function setMix(index)
	CONFIG.SOUND_MIX = (index - 1) % #MIXES + 1
	mixText.Text = MIXES[CONFIG.SOUND_MIX][1]
	saveSettings()
end
mixText.Text = MIXES[CONFIG.SOUND_MIX][1]
for _, step in ipairs({ { -1, "<", UDim2.new(1, -PAD - 218, 0, 4 * ROW + 17) }, { 1, ">", UDim2.new(1, -PAD - 28, 0, 4 * ROW + 17) } }) do
	local b = plain("TextButton", { Size = UDim2.fromOffset(28, 28), Position = step[3], BackgroundColor3 = C.field, Text = step[2], TextSize = 15, Font = MEDIUM, TextColor3 = C.dim }, pages[3])
	round(b, 4)
	b.Activated:Connect(function() setMix(CONFIG.SOUND_MIX + step[1]) end)
end

-- pied
rule(card, HEIGHT - 44)
label(card, "Maj droite : masquer", 13, C.dim, REGULAR, UDim2.new(0, PAD, 0, HEIGHT - 43), UDim2.fromOffset(170, 42))
local stop = plain("TextButton", { Size = UDim2.fromOffset(110, 42), Position = UDim2.new(1, -PAD - 110, 0, HEIGHT - 43), BackgroundTransparency = 1, Text = "Tout arr\u{00EA}ter", TextSize = 14, Font = MEDIUM, TextColor3 = C.bad, TextXAlignment = RIGHT }, card)

-- glisser, replier, afficher
local dragging, sliding
local function isPress(input) return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch end
connect(header.InputBegan, function(input) if isPress(input) then dragging = { input.Position, card.Position } end end)
connect(slider.InputBegan, function(input) if isPress(input) then sliding = true slideTo(input.Position.X) end end)
connect(UserInputService.InputChanged, function(input)
	if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then return end
	if sliding then
		slideTo(input.Position.X)
	elseif dragging then
		local d, p = input.Position - dragging[1], dragging[2]
		card.Position = UDim2.new(p.X.Scale, p.X.Offset + d.X, p.Y.Scale, p.Y.Offset + d.Y)
	end
end)
connect(UserInputService.InputEnded, function(input)
	if not isPress(input) then return end
	if sliding then saveSettings() end
	dragging, sliding = nil, nil
end)
connect(UserInputService.InputBegan, function(input, typing)
	if typing then return end
	if input.KeyCode == Enum.KeyCode.RightShift then gui.Enabled = not gui.Enabled end
	if input.KeyCode == CONFIG.GEAR_KEY and gearPlane then setOption("GEAR_UP", not CONFIG.GEAR_UP) end
end)
local folded = false
fold.Activated:Connect(function()
	folded = not folded
	foldBar.Visible = folded
	animate(card, { Size = UDim2.fromOffset(WIDTH, folded and TABS_Y or HEIGHT) })
end)
overPanel = function(x, y)
	if not gui.Enabled then return false end
	local p, size = card.AbsolutePosition + game:GetService("GuiService"):GetGuiInset(), card.AbsoluteSize
	return x >= p.X and x <= p.X + size.X and y >= p.Y and y <= p.Y + size.Y
end
local nextReading = 0
connect(RunService.Heartbeat, function()
	if os.clock() < nextReading or not gui.Enabled then return end
	nextReading = os.clock() + 0.1
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local seatPart = humanoid and humanoid.SeatPart
	if seatPart and seatPart.Parent and seatPart.Parent.Name == "PilotSeat" then
		readings[1].Text = tostring(math.floor(seatPart.AssemblyLinearVelocity.Magnitude + 0.5))
		readings[2].Text = tostring(math.floor(seatPart.Position.Y + 0.5))
		readings[3].Text = turbines[1] and turbines[1].Parent and math.clamp(math.floor(turbines[1].Value / CONFIG.FUEL * 100 + 0.5), 0, 100) .. " %" or "-"
	else
		for _, r in ipairs(readings) do r.Text = "-" end
	end
end)
showPage(1)
gui.Parent = (gethui and gethui()) or player:WaitForChild("PlayerGui")
setDaylight(CONFIG.DAYLIGHT)

env.PlaneAssistStop = function()
	alive = false
	for _, c in ipairs(connections) do c:Disconnect() end
	pcall(function() RunService:UnbindFromRenderStep("AvionVuePilote") end)
	pcall(function() RunService:UnbindFromRenderStep("AvionCameraAvant") end)
	restoreTouch()
	stopJets()
	stopGun()
	setDaylight(false)
	for value, original in pairs(originalSpeeds) do
		if value.Parent then value.Value = original end
	end
	gui:Destroy()
	env.PlaneAssistStop, env.PlanePanel = nil, nil
end
env.PlanePanel = { testGun = function(on) trigger = on end, bullets = bullets, rigs = rigs, setMix = setMix, mixes = MIXES, set = setOption, config = CONFIG, card = card, gui = gui, showPage = showPage }
stop.Activated:Connect(function() if env.PlaneAssistStop then env.PlaneAssistStop() end end)
say("Actif, recherche de l'avion")

task.spawn(function()
	local seen = setmetatable({}, { __mode = "k" })   -- par siege : dernier nombre de blocs, controles stables, essais
	while alive do
		local ok, err = pcall(function()
			local root = folder()
			if not root then return end
			table.clear(turbines)
			for _, model in ipairs(root:GetChildren()) do
				local fuel = model.Name == "JetTurbine" and model:FindFirstChild("Fuel")
				if fuel then table.insert(turbines, fuel) end
			end
			local planes = findPlanes(root)
			local heavy = 0
			local pilot = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
			local pilotSeat = pilot and pilot.SeatPart and pilot.SeatPart.Parent
			refreshJets(planes)
			gearPlane = nil
			for _, plane in ipairs(planes) do
				if plane.seat == pilotSeat and gearReady(plane) then gearPlane = plane end
			end
			if gearPlane then          -- l'interrupteur du cockpit peut aussi etre clique a la main
				local isUp = gearPlane.switches[1]:GetAttribute("On") == true
				if isUp ~= CONFIG.GEAR_UP then
					gearSound(gearPlane, isUp)
					CONFIG.GEAR_UP = isUp
					paintToggle("GEAR_UP")
				end
			end
			if CONFIG.INVINCIBLE then
				local character = player.Character
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				local mySeat = humanoid and humanoid.SeatPart and humanoid.SeatPart.Parent
				for _, plane in ipairs(planes) do
					local piloted = plane.seat == mySeat
					if piloted or touched[plane.seat.PPart] then setGhost(plane, piloted) end
				end
				for part in pairs(touched) do
					if not part.Parent then touched[part] = nil end
				end
			end
			for _, plane in ipairs(planes) do
				if plane.mass > CONFIG.HEAVY and CONFIG.LIGHTEN then
					heavy += 1
					local info = seen[plane.seat] or { count = -1, stable = 0, tries = 0 }
					seen[plane.seat] = info
					info.stable = plane.count == info.count and info.stable + 1 or 0
					info.count = plane.count
					if not hasTool() and not plane.seat.PPart.Anchored then
						if info.stable >= 1 then lightenLocal(plane) say("All\u{00E9}gement local (d\u{00E9}j\u{00E0} lanc\u{00E9})") end
					elseif info.tries >= 4 then
						say("L'allegement ne passe pas : verifie que tu as le PropertiesTool")
					elseif info.stable >= 2 then
						info.tries += 1
						say(("Allegement de %d blocs..."):format(plane.count))
						lighten(plane)
					else
						say(("Avion lourd, construction en cours ? %d blocs"):format(plane.count))
					end
				end
			end
			if not CONFIG.LIGHTEN then
				say(#planes > 0 and "All\u{00E9}gement coup\u{00E9}" or "Actif, aucun avion")
			elseif heavy == 0 then
				for _, plane in ipairs(planes) do prepareGear(plane) end
				say(#planes > 0 and ("Avion pr\u{00EA}t (%d)"):format(#planes) or "Actif, aucun avion")
			end
		end)
		if not ok then say("Erreur : " .. tostring(err)) end
		task.wait(2)
	end
end)
