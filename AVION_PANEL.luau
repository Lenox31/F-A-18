--[[
Fenetre du F/A-18 -> Build a Boat for Treasure. L'onglet Autobuild est rempli par AUTOBUILD.luau ; si LANCER.luau ne l'a pas charge, le panneau s'en occupe.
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
	AUTOBUILD_URL = "https://raw.githubusercontent.com/Lenox31/F-A-18/main/AUTOBUILD.luau",
	AUTOBUILD_GRACE = 3, AUTOBUILD_TIMEOUT = 45,          -- secondes laissees a LANCER pour l'ouvrir, puis par telechargement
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
local setStatus = function(_, _) end          -- branche plus bas sur l'interface
local function say(text, kind)
	env.PlaneAssistStatus = text
	setStatus(text, kind)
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
	if not gearReady(plane) then say("This plane has no powered landing gear", "bad") return false end
	if up and plane.seat.VehicleSeat.AssemblyLinearVelocity.Magnitude < CONFIG.GEAR_MIN_SPEED then
		say("Landing gear: gain some speed first", "warn")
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
	{ "Afterburner", { 118937523258234, 1.0, 0.94, "post" }, { 118937523258234, 0.7, 0.86, "post" }, { 129023216179361, 0.35, 0.9, "vol" }, { 9256552196, 0.2, 0.95, "vite" } },
	{ "Full throttle", { 80026122002509, 0.7, 0.95, "post" }, { 118937523258234, 0.8, 0.88, "post" }, { 129023216179361, 0.3, 0.9, "vol" } },
	{ "Fighter, from behind", { 118423475822395, 0.8, 0.97, "post" }, { 86419250162498, 0.6, 0.92, "post" }, { 128358172117034, 0.3, 1, "vol" } },
	{ "Deep rumble", { 83759823232857, 0.8, 0.8, "post" }, { 118937523258234, 0.8, 0.8, "post" }, { 129023216179361, 0.25, 0.85, "vol" } },
	{ "Roar", { 134867975503106, 0.55, 0.9, "post" }, { 88189724949808, 0.8, 0.9, "post" }, { 9256552196, 0.35, 0.95, "vite" }, { 129023216179361, 0.3, 0.9, "vol" } },
	{ "Simple F-18", { 86419250162498, 0.9, 0.95, "post" }, { 129023216179361, 0.5, 0.9, "vol" }, { 9256552196, 0.35, 1, "vite" } },
}
-- un fichier AVION_SON.mp3, .ogg ou .wav pose dans le dossier de MacSploit devient un choix de plus
for _, extension in ipairs({ "mp3", "ogg", "wav" }) do
	local file = "AVION_SON." .. extension
	local ok, asset = pcall(function() return isfile(file) and getcustomasset(file) end)
	if ok and asset then table.insert(MIXES, { "My own file", { asset, 1, 1, "post" }, { asset, 0.3, 0.8, "vol" } }) break end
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
CONFIG.SOUND_MIX = math.clamp(math.floor(CONFIG.SOUND_MIX), 1, #MIXES)          -- un son enregistre peut ne plus exister

local function buildPanel()
	local rgb, pos = Color3.fromRGB, UDim2.fromOffset
	local C = {
		text = rgb(241,248,255), dim = rgb(175,195,211), accent = rgb(95,232,224),
		good = rgb(112,245,183), warn = rgb(255,201,109), bad = rgb(255,151,145),
		field = rgb(39,60,78), dark = rgb(6,15,25), track = rgb(68,86,103),
		knob = rgb(246,253,255),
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
			TextXAlignment = align or Enum.TextXAlignment.Left, TextWrapped = true }, parent)
	end
	local function plain(class, properties, parent)
		properties.BorderSizePixel = 0
		if class == "TextButton" then properties.AutoButtonColor = false properties.Text = properties.Text or "" end
		return make(class, properties, parent)
	end
	local function animate(o, properties) TweenService:Create(o, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), properties):Play() end
	local RIGHT, CENTER = Enum.TextXAlignment.Right, Enum.TextXAlignment.Center
	local PAGES = {
		{ "Flight", {
			{ "BOOST", "Custom speed", "Off: the game's original speed" },
			{ "AEROBATIC", "Aerobatic flight", "A D (Q D): roll   W S (Z S): pitch" },
			{ "CAMERA_ROLL", "Tilting camera", "Follows the plane's rolls" },
			{ "AUTO_LEVEL", "Auto level", "When you release the controls" },
			{ "GEAR_UP", "Landing gear up", "G key" },
		} },
		{ "Systems", {
			{ "LIGHTEN", "Automatic weight reduction", "Required to take off" },
			{ "INFINITE_FUEL", "Unlimited fuel", "Keeps the tank full" },
			{ "INVINCIBLE", "No collisions", "Fly through obstacles" },
			{ "GUN", "M61 cannon", "Left click to fire at the sight" },
		} },
		{ "Visuals", {
			{ "PILOT_VIEW", "Pilot view", "First person, facing the HUD" },
			{ "JET_SOUND", "Jet engine sound", "Replaces the original noise" },
			{ "JET_FX", "Afterburner", "Flames instead of the rocket trail" },
			{ "DAYLIGHT", "Daylight", "Only you can see it" },
		} },
	}

	local WIDTH, ROW, CONTENT_Y = 388, 52, 134
	local HEIGHTS, FOLDED = { 688, 590, 590, 590 }, { 82, 200, 200, 200 }          -- par onglet ; replie, le vol garde ses mesures
	local current, folded = 1, false
	local function box(parent, name, x,y,w,h, color, alpha, radius, clickable)
		local o = plain(clickable and "TextButton" or "Frame", {
			Name = name, Position = pos(x,y), Size = pos(w,h),
			BackgroundColor3 = color, BackgroundTransparency = alpha,
		}, parent)
		if radius then round(o, radius) end
		return o
	end
	local function caption(parent, text, x,y,w,h, size, color, font, align)
		return label(parent, text, size, color, font or MEDIUM, pos(x,y), pos(w,h), align)
	end
	local function edge(o, color, alpha)
		return make("UIStroke", { Color = color, Transparency = alpha, Thickness = 1,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
	end
	local function shine(o, angle, tint, transparency)
		make("UIGradient", { Rotation = angle, Color = tint, Transparency = transparency }, o)
	end
	local function hover(o, idle, active)
		o.MouseEnter:Connect(function() animate(o, {BackgroundTransparency = active}) end)
		o.MouseLeave:Connect(function() animate(o, {BackgroundTransparency = idle}) end)
	end
	local function beam(parent, x,y,w, color)
		local line = box(parent, "Liseret", x,y,w,1, color, 0)
		shine(line, 0, colors(C.text,C.knob), fades(1,0.28,0,0.28,1))
	end
	local function fit(o, maxSize)
		o.TextScaled = true
		make("UITextSizeConstraint", { MaxTextSize = maxSize, MinTextSize = 1 }, o)
		return o
	end

	-- Verre fume et reflet oblique
	local gui = make("ScreenGui", { Name = "PlanePanel", ResetOnSpawn = false, IgnoreGuiInset = true,
		DisplayOrder = 50, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, nil)
	local card = box(gui, "Cockpit", 0,0,WIDTH,HEIGHTS[1], C.knob, 0.055, 18)
	card.Active, card.ClipsDescendants = true, true
	shine(card, 67, colors(rgb(39,61,79),rgb(18,33,48),rgb(11,21,34),rgb(16,28,42)), fades(0,0.02,0))
	shine(edge(card,C.knob,0.1), 56, colors(C.text,C.accent,C.dim,C.text), fades(0.1,0.68,0.86,0.5))
	local glass = box(card, "Reflet", 0,0,WIDTH,HEIGHTS[1], C.knob, 0,18)
	glass.Size = UDim2.fromScale(1,1)
	shine(glass, 32, colors(C.text,C.dim), fades(0.94,0.98,0.91,0.997,1,1,0.97))
	beam(card,28,1,240,C.accent)
	local scale = make("UIScale", {}, card)

	local header = box(card,"Entete",0,0,330,82,C.dark,1,nil,true)
	for i = 0,2 do
		local stripe = box(header,"Insigne",23+i*7,19,4,19,C.accent,i*0.24,2)
		stripe.Rotation = 24
	end
	caption(header,"F/A-18",55,11,101,34,24,C.text,BOLD)
	caption(header,"BUILD AND FLIGHT",158,15,165,26,12,C.dim,BOLD)
	local dot = box(header,"Etat",21,58,7,7,C.dim,0,4)
	local statusLabel = fit(caption(header,"",37,42,291,38,14,C.text,REGULAR),14)
	local fold = box(card,"Repli",338,17,32,32,C.field,0.25,10,true)
	edge(fold,C.dim,0.74)
	hover(fold,0.25,0)
	box(fold,"Moins",9,15,14,2,C.text,0,1)
	local foldBar = box(fold,"Plus",15,9,2,14,C.text,0,1)
	foldBar.Visible = false
	-- une seule ligne d'etat : celle de la construction sur son onglet ou tant qu'elle travaille, sinon celle de l'avion
	local STATUS_COLORS = { good = C.good, bad = C.bad, warn = C.warn, work = C.warn }
	local planeStatus, buildStatus = { "", "idle" }, { "Autobuild is not loaded", "idle" }
	local function drawStatus()
		local shown = (current == 1 or env.AutobuildBusy) and buildStatus or planeStatus
		statusLabel.Text = shown[1]
		dot.BackgroundColor3 = STATUS_COLORS[shown[2]] or C.dim
	end
	setStatus = function(text, kind) planeStatus = { text, kind } drawStatus() end
	local function setBuildStatus(text, kind) buildStatus = { text, kind } drawStatus() end

	local instruments = box(card,"Mesures",14,CONTENT_Y,360,62,C.dark,0.14,12)
	edge(instruments,C.dim,0.81)
	beam(instruments,15,0,330,C.accent)
	local readings = {}
	for i, name in ipairs({"SPEED","ALTITUDE","FUEL"}) do
		local x = (i-1)*120
		if i > 1 then box(instruments,"Separation",x,13,1,36,C.dim,0.79) end
		caption(instruments,name,x+4,7,112,16,11,C.dim,BOLD,CENTER)
		readings[i] = fit(caption(instruments,"-",x+4,23,112,33,24,C.accent,BOLD,CENTER),24)
	end

	local pages, tabs, instrumentsFrom = {}, {}, {}
	local TAB = 88.5
	local nav = box(card,"Navigation",14,84,360,40,C.dark,0.32,11)
	local selected = box(nav,"Selection",3,3,TAB,34,C.accent,0.8,9)
	edge(selected,C.accent,0.59)
	beam(selected,10,33,TAB-20,C.accent)
	local place          -- defini plus bas
	local function resize() animate(card, { Size = pos(WIDTH, (folded and FOLDED or HEIGHTS)[current]) }) end
	local function showPage(index)
		if not pages[index] then return end
		current = index
		instruments.Visible = index > 1 and instrumentsFrom[index] ~= false
		drawStatus()
		resize()
		place(card.Position.X.Offset, card.Position.Y.Offset)
		for i, page in ipairs(pages) do
			page.Visible = i == index
			tabs[i].TextColor3 = i == index and C.accent or C.dim
		end
		animate(selected,{Position = pos(3+(index-1)*TAB,3)})
	end
	-- onglet ajoute par un autre script : une page vide, les onglets se resserrent
	local function addPage(name, height)
		for i, tab in ipairs(tabs) do if tab.Text == name then pages[i]:ClearAllChildren() showPage(i) return pages[i], i end end
		local index = #pages + 1
		local page = box(card,name,0,CONTENT_Y,WIDTH,height,C.dark,1)
		page.Visible = false
		HEIGHTS[index], FOLDED[index] = math.min(CONTENT_Y + height + 54, HEIGHTS[1]), FOLDED[1]
		local tab = box(nav,"Onglet",0,3,TAB,34,C.text,1,9,true)
		tabs[index], pages[index] = caption(tab,name,0,0,TAB,34,13,C.dim,BOLD,CENTER), page
		tab.Activated:Connect(function() showPage(index) end)
		TAB = 354 / index
		for i, text in ipairs(tabs) do
			text.Parent.Position, text.Parent.Size, text.Size, text.TextSize = pos(3+(i-1)*TAB,3), pos(TAB,34), pos(TAB,34), 13
		end
		selected.Size = pos(TAB,34)
		instrumentsFrom[index] = false
		showPage(index)
		return page, index
	end
	local toggles, onChange = {}, function() end
	local restoreActions = { INVINCIBLE = function(on) if not on then restoreTouch() end end, DAYLIGHT = setDaylight }
	local function paintToggle(key)
		local t, on = toggles[key], CONFIG[key]
		animate(t.track, { BackgroundColor3 = on and C.accent or C.track })
		animate(t.knob, { BackgroundColor3 = on and C.dark or C.knob, Position = UDim2.fromOffset(on and 23 or 3, 3) })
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

	local function addTab(i, name, page)
		local tab = box(nav,"Onglet",3+(i-1)*TAB,3,TAB,34,C.text,1,9,true)
		hover(tab,1,0.94)
		tabs[i] = caption(tab,name,0,0,TAB,34,15,C.dim,BOLD,CENTER)
		tab.Activated:Connect(function() showPage(i) end)
		page.Visible = false
		pages[i] = page
	end
	local buildPage = box(card,"Build",0,CONTENT_Y,WIDTH,500,C.dark,1)          -- rempli par AUTOBUILD.luau
	addTab(1, "Autobuild", buildPage)
	-- seulement si AUTOBUILD ne s'ouvre pas : l'erreur reste lisible, un clic relance
	local buildNote = box(buildPage,"Erreur",14,8,360,170,C.dark,0.05,12,true)
	buildNote.Visible, buildNote.ZIndex = false, 20
	edge(buildNote,C.bad,0.55)
	caption(buildNote,"AUTOBUILD DID NOT START",16,10,328,20,12,C.bad,BOLD)
	local buildError = caption(buildNote,"",16,34,328,92,13,C.text,REGULAR)
	buildError.TextWrapped = true
	caption(buildNote,"Click here to try again",16,136,328,24,14,C.accent,BOLD)
	for i, definition in ipairs(PAGES) do
		local page = box(card,definition[1],14,205,360,327,C.dark,1)
		addTab(i + 1, definition[1], page)
		for n, row in ipairs(definition[2]) do
			local key = row[1]
			local button = box(page,key,0,(n-1)*ROW,360,ROW,C.text,1,9,true)
			hover(button,1,0.94)
			caption(button,row[2],10,4,282,23,16,C.text,BOLD)
			caption(button,row[3],10,26,282,20,13,C.dim,REGULAR)
			local track = box(button,"Etat",306,14,44,24,C.track,0,12)
			edge(track,C.text,0.78)
			shine(track,90,colors(C.knob,C.dim),fades(0,0.04))
			local knob = box(track,"Bouton",3,3,18,18,C.knob,0,9)
			toggles[key] = { track = track, knob = knob }
			paintToggle(key)
			button.Activated:Connect(function() setOption(key, not CONFIG[key]) end)
			if n < #definition[2] then box(button,"Filet",10,51,340,1,C.dim,0.89) end
		end
	end

	local slider = box(pages[2],"Vitesse",0,263,360,62,C.dark,0.34,11,true)
	caption(slider,"Target speed",14,5,220,25,14,C.dim)
	local speedText = caption(slider,"",238,5,108,25,18,C.text,BOLD,RIGHT)
	local rail = box(slider,"Rail",17,41,326,5,C.track,0,3)
	local fill = box(rail,"Niveau",0,0,0,5,C.accent,0,3)
	local thumb = box(rail,"Curseur",0,0,16,16,C.knob,0,8)
	thumb.AnchorPoint = Vector2.new(0.5,0.5)
	edge(thumb,C.accent,0.22)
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

	local note = box(pages[3],"Conseil",0,222,360,88,C.dark,0.36,12)
	caption(note,"BEFORE TAKEOFF",16,9,328,20,12,C.accent,BOLD)
	caption(note,"Wait until the panel says \u{201C}Plane ready\u{201D}\nbefore you launch the plane.",16,31,328,45,14,C.text,REGULAR)
	local audio = box(pages[4],"Profil",0,222,360,88,C.dark,0.36,12)
	caption(audio,"SOUND PROFILE",16,8,328,20,12,C.dim,BOLD,CENTER)
	local mixText = fit(caption(audio,"",60,32,240,40,17,C.text,BOLD,CENTER),17)
	local function setMix(index)
		CONFIG.SOUND_MIX = (index - 1) % #MIXES + 1
		mixText.Text = MIXES[CONFIG.SOUND_MIX][1]
		saveSettings()
	end
	mixText.Text = MIXES[CONFIG.SOUND_MIX][1]

	for _, step in ipairs({-1,1}) do
		local b = box(audio,"Changer",step == -1 and 14 or 306,32,40,40,C.field,0.2,10,true)
		hover(b,0.2,0)
		for _, side in ipairs({-1,1}) do
			local bar = box(b,"Chevron",15,19+side*3,10,2,C.accent,0,1)
			bar.Rotation = -side*step*42
		end
		b.Activated:Connect(function() setMix(CONFIG.SOUND_MIX + step) end)
	end
	local footer = box(card,"Pied",0,0,WIDTH,48,C.dark,1)
	footer.AnchorPoint, footer.Position = Vector2.new(0,1), UDim2.new(0,0,1,0)
	box(footer,"Filet",18,0,352,1,C.dim,0.83)
	local keycap = box(footer,"Raccourci",20,12,82,24,C.field,0.4,6)
	edge(keycap,C.dim,0.72)
	caption(keycap,"Right Shift",0,0,82,24,13,C.text,MEDIUM,CENTER)
	caption(footer,"Hide or show",112,10,94,28,13,C.dim)
	local stop = box(footer,"Arret",246,8,124,32,C.bad,0.92,9,true)
	edge(stop,C.bad,0.7)
	hover(stop,0.92,0.8)
	box(stop,"Carre",13,12,8,8,C.bad,0,2)
	caption(stop,"Stop all",29,0,92,32,14,C.bad,BOLD)

	place = function(x,y)
		local viewport = gui.AbsoluteSize
		if viewport.X <= 0 or viewport.Y <= 0 then return end
		local s = math.clamp(math.min((viewport.X-24)/WIDTH,(viewport.Y-24)/HEIGHTS[1]),0.01,1)          -- l'onglet le plus haut doit tenir
		scale.Scale = s
		local right, bottom = viewport.X-WIDTH*s-12, viewport.Y-HEIGHTS[current]*s-12
		card.Position = pos(math.clamp(x or right,12,math.max(12,right)),
			math.clamp(y or (bottom+12)/2,12,math.max(12,bottom)))
	end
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
			place(p.X.Offset + d.X, p.Y.Offset + d.Y)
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
	fold.Activated:Connect(function()
		folded = not folded
		foldBar.Visible = folded
		resize()
		nav.Visible = not folded or (current > 1 and instrumentsFrom[current] ~= false)
		footer.Visible = not folded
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
			readings[3].Text = turbines[1] and turbines[1].Parent and math.clamp(math.floor(turbines[1].Value / CONFIG.FUEL * 100 + 0.5), 0, 100) .. "%" or "-"
		else
			for _, r in ipairs(readings) do r.Text = "-" end
		end
	end)
	showPage(1)
	gui.Parent = (gethui and gethui()) or player:WaitForChild("PlayerGui")
	connect(gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		place(card.Position.X.Offset, card.Position.Y.Offset)
	end)
	place()
	setDaylight(CONFIG.DAYLIGHT)

	return setOption, paintToggle, setMix, showPage, card, gui, stop, buildPage, setBuildStatus, buildNote, buildError, addPage
end
local setOption, paintToggle, setMix, showPage, card, gui, stop, buildPage, setBuildStatus, buildNote, buildError, addPage = buildPanel()

env.PlaneAssistStop = function()
	alive = false
	if env.Autobuild and env.Autobuild.card == card then pcall(env.AutobuildStop) end          -- il vit dans cette fenetre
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
env.PlanePanel = { testGun = function(on) trigger = on end, bullets = bullets, rigs = rigs, setMix = setMix, mixes = MIXES, set = setOption, config = CONFIG, card = card, gui = gui, showPage = showPage, addPage = addPage, buildPage = buildPage, buildStatus = setBuildStatus }
stop.Activated:Connect(function() if env.PlaneAssistStop then env.PlaneAssistStop() end end)
say("Running, looking for your plane", "idle")

-- onglet Autobuild : LANCER l'ouvre juste apres ce panneau ; sinon le panneau le telecharge lui-meme
local function fetchAutobuild()
	local problem
	for attempt = 1, 3 do
		local done, ok, text = false, false, nil
		task.spawn(function()
			ok, text = pcall(function() return game:HttpGet(CONFIG.AUTOBUILD_URL) end)
			done = true
		end)
		local start = os.clock()
		while not done and os.clock() - start < CONFIG.AUTOBUILD_TIMEOUT do task.wait(0.1) end
		if ok and type(text) == "string" and #text > 1000 then return text end
		problem = not done and "no answer from GitHub" or ok and "unexpected answer from GitHub" or tostring(text)
		task.wait(attempt)
	end
	return nil, "download failed: " .. problem
end
local function autobuildHere() return env.Autobuild ~= nil and env.Autobuild.card == card end
local loadingBuild = false
local function loadAutobuild()
	if loadingBuild or not alive or autobuildHere() then return end
	loadingBuild = true
	buildNote.Visible = false
	setBuildStatus("Loading Autobuild...", "work")
	local source, problem = fetchAutobuild()
	if source and alive and not autobuildHere() then
		local run, syntax = loadstring(source, "AUTOBUILD.luau")
		if run then
			local ok, err = pcall(run)
			problem = not ok and tostring(err) or not autobuildHere() and "it stopped before opening" or nil
		else
			problem = tostring(syntax)
		end
	end
	loadingBuild = false
	if not alive or autobuildHere() and not problem then return end
	warn("[F/A-18] AUTOBUILD: " .. tostring(problem))
	setBuildStatus("Autobuild did not start", "bad")
	buildError.Text, buildNote.Visible = tostring(problem), true
end
buildNote.Activated:Connect(loadAutobuild)
task.delay(CONFIG.AUTOBUILD_GRACE, loadAutobuild)

task.spawn(function()
	local seen = setmetatable({}, { __mode = "k" })   -- par siege : dernier nombre de blocs, controles stables, essais
	while alive do
		local ok, err = pcall(function()
			local root = folder()
			if not root then return end
			if env.AutobuildBusy then say("Building in progress", "warn") return end          -- AUTOBUILD tient les outils : on ne les range pas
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
						if info.stable >= 1 then lightenLocal(plane) say("Weight reduced locally (already launched)", "good") end
					elseif info.tries >= 4 then
						say("Weight reduction failed: check that you own the PropertiesTool", "bad")
					elseif info.stable >= 2 then
						info.tries += 1
						say(("Reducing weight of %d blocks..."):format(plane.count), "warn")
						lighten(plane)
					else
						say(("Heavy plane, still building? %d blocks"):format(plane.count), "warn")
					end
				end
			end
			if not CONFIG.LIGHTEN then
				say(#planes > 0 and "Weight reduction is off" or "Running, no plane found", #planes > 0 and "warn" or "idle")
			elseif heavy == 0 then
				for _, plane in ipairs(planes) do prepareGear(plane) end
				say(#planes > 0 and (#planes > 1 and ("%d planes ready"):format(#planes) or "Plane ready") or "Running, no plane found", #planes > 0 and "good" or "idle")
			end
		end)
		if not ok then say("Error: " .. tostring(err), "bad") end
		task.wait(2)
	end
end)
