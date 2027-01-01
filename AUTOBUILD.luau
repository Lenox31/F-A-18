--[[
AUTOBUILD -> Build a Boat for Treasure
Construit n'importe quel fichier .Build (format LP_LIST / LP_BUILD) avec les outils normaux du jeu : tout est pose cote serveur.
Lancer :  loadstring(game:HttpGet("https://raw.githubusercontent.com/Lenox31/F-A-18/main/AUTOBUILD.luau"))()
Fichiers cherches : dossier "_luau.pro - FILE MARKET", dossier "AUTOBUILD" et racine du dossier de l'executeur ; ou un lien direct colle dans la recherche.
Si la fenetre du F/A-18 est ouverte, il s'installe dans son onglet Build ; seul, il ouvre sa fenetre (F4 : afficher ou masquer).

Appels du jeu, verifies en jeu les 28 et 29/12/2026 ; ils dependent de la version du jeu :
  BuildingTool.RF(kind, stock, piece touchee ou nil, position relative ou nil, ancre, cframe, false, false)
  ScalingTool.RF(model, size, cframe)      seulement les types dont le nom contient "Block"
  PaintingTool.RF({ { model, color }, ... })
  PropertiesTool.SetPropertieRF(nom, models, valeur ou rien)      rien = bascule vrai / faux
  BindTool.RF({ [action] = { valeurs Bind } }, commandes, touches, false, siege)
  DeleteTool.RF(model)
Boutique, PAS encore verifiee en jeu (relevee dans des scripts publics le 01/01/2027) :
  workspace.ItemBoughtFromShop(nom, nombre de lots)      or du joueur : Data.Gold
]]
local CONFIG = {
	FOLDERS = { "_luau.pro - FILE MARKET", "AUTOBUILD", "" },
	THREADS = 300, THREADS_MIN = 50, THREADS_MAX = 600, THREADS_STEP = 50,   -- blocs traites en meme temps ; baisse si beaucoup de reprises
	SLOT_STEP = 2.6,
	PASSES = 3,             -- reprises des blocs refuses
	MAX_BLOCKS = 12000,
	PREVIEW_MAX = 4000,
	MOVE_STEP = 5,          -- studs par clic
	POSITION_TOLERANCE = 0.06, SIZE_TOLERANCE = 0.06,
	KEY = Enum.KeyCode.F4,
	SHOP_REMOTE = "ItemBoughtFromShop",
	SHOP = { MetalBlock = true, IceBlock = true, FabricBlock = true, ObsidianBlock = true, GlassBlock = true },   -- noms acceptes par la boutique d'apres les scripts publics
	SHOP_WAIT = 5, SHOP_PAUSE = 0.4, SHOP_REQUESTS = 150,          -- attente d'une livraison, pause entre achats (secondes), achats maximum par type
}
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local player = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G
if env.AutobuildStop then pcall(env.AutobuildStop) end

-- ===== lecture du fichier (pur) =====
local function isNumberList(t, n)
	if type(t) ~= "table" then return false end
	for i = 1, n do
		local v = t[i]
		if type(v) ~= "number" or v ~= v or math.abs(v) > 1e6 then return false end
	end
	return true
end
local function parseBuild(text, decode)
	local _, stop = text:find("LP_BUILD", 1, true)
	if not stop then return nil, "not a .Build file (LP_BUILD is missing)" end
	local first = text:find("{", stop, true)
	if not first then return nil, "the file is empty" end
	local ok, data = pcall(decode, text:sub(first))
	if not ok or type(data) ~= "table" then return nil, "unreadable content" end
	local items, skipped = {}, 0
	for kind, list in pairs(data) do
		if type(kind) == "string" and type(list) == "table" then
			for _, b in ipairs(list) do
				if #items >= CONFIG.MAX_BLOCKS then return nil, "more than " .. CONFIG.MAX_BLOCKS .. " blocks" end
				if type(b) == "table" and isNumberList(b.Position, 3) and isNumberList(b.Rotation or { 0, 0, 0 }, 3) then
					local r = b.Rotation or { 0, 0, 0 }
					local scalable = kind:find("Block", 1, true) ~= nil and isNumberList(b.Size, 3)
					items[#items + 1] = {
						kind = kind, id = b.ID,
						cf = CFrame.new(b.Position[1], b.Position[2], b.Position[3]) * CFrame.Angles(math.rad(r[1]), math.rad(r[2]), math.rad(r[3])),
						size = scalable and Vector3.new(math.max(0.05, b.Size[1]), math.max(0.05, b.Size[2]), math.max(0.05, b.Size[3])) or nil,
						color = isNumberList(b.Color, 3) and Color3.new(math.clamp(b.Color[1], 0, 1), math.clamp(b.Color[2], 0, 1), math.clamp(b.Color[3], 0, 1)) or nil,
						anchored = b.Anchored ~= false, collide = b.CanCollide ~= false, shadow = b.ShowShadow ~= false,
						transparency = type(b.Transparency) == "number" and math.clamp(b.Transparency, 0, 1) or 0,
						values = type(b.NumberValues) == "table" and b.NumberValues or {},
						binds = type(b.BindTable) == "table" and b.BindTable or {},
					}
				else
					skipped += 1
				end
			end
		end
	end
	if #items == 0 then return nil, "no valid block" end
	return items, skipped
end
local function costOf(item)
	return item.size and math.max(1, math.ceil(item.size.X * item.size.Y * item.size.Z / 8 - 1e-9)) or 1
end

-- ===== jeu =====
local function owned(kind)
	local data = player:FindFirstChild("Data")
	local value = data and data:FindFirstChild(kind)
	return value and tonumber(value.Value) or 0
end
local function blocksFolder()
	local blocks = workspace:FindFirstChild("Blocks")
	return blocks and blocks:FindFirstChild(player.Name)
end
local function zonePart()
	local zone = workspace:FindFirstChild(tostring(player.TeamColor) .. "Zone")
	return zone and zone:IsA("BasePart") and zone or nil
end
local function mainPart(model) return model and model.Parent and model:FindFirstChild("PPart") or nil end
local function template(kind) return ReplicatedStorage.BuildingParts:FindFirstChild(kind) end

local state = { stop = false, busy = false, items = nil, name = nil, turn = 0, shift = Vector3.zero, preview = true }
local ui = { status = function(_, _) end, progress = function(_) end, refresh = function() end }

local function origin()
	local zone = zonePart()
	if not zone then return nil end
	return zone.CFrame * CFrame.new(state.shift) * CFrame.Angles(0, math.rad(state.turn), 0)
end
-- besoin par type, et ce qui sort du terrain
local function survey(items)
	local need, order = {}, {}
	for _, item in ipairs(items) do
		if not need[item.kind] then need[item.kind] = 0 order[#order + 1] = item.kind end
		need[item.kind] += costOf(item)
	end
	table.sort(order, function(a, b) return need[a] > need[b] end)
	local missing = {}
	for _, kind in ipairs(order) do
		if not template(kind) then missing[#missing + 1] = kind .. " (not in this game)"
		elseif owned(kind) < need[kind] then missing[#missing + 1] = ("%d %s"):format(need[kind] - owned(kind), kind) end
	end
	local zone, base, outside = zonePart(), origin(), 0
	if zone and base then
		for _, item in ipairs(items) do
			local p = zone.CFrame:PointToObjectSpace((base * item.cf).Position)
			if math.abs(p.X) > zone.Size.X / 2 or math.abs(p.Z) > zone.Size.Z / 2 or p.Y < zone.Size.Y / 2 - 1 then outside += 1 end
		end
	end
	return need, order, missing, outside
end

local function findTool(name) return player.Backpack:FindFirstChild(name) or (player.Character and player.Character:FindFirstChild(name)) end
-- plusieurs outils en main a la fois : aucun temps perdu a en changer
local function hold(names)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then error("your character is not ready", 0) end
	local moved = false
	for _, name in ipairs(names) do
		local tool = findTool(name)
		if not tool then error("you are missing the " .. name .. ", or your boat is already launched", 0) end
		if tool.Parent ~= character then tool.Parent = character moved = true end
	end
	if moved then task.wait(0.35) end
end
local function heldRemote(name, remoteName)
	local tool = player.Character and player.Character:FindFirstChild(name)
	if not tool then hold({ name }) tool = player.Character:FindFirstChild(name) end
	return tool:FindFirstChild(remoteName or "RF") or error(name .. " has changed: call not found", 0)
end
local function invoke(remote, ...)
	local args, done, ok = table.pack(...), false, false
	task.spawn(function()
		ok = pcall(function() remote:InvokeServer(table.unpack(args, 1, args.n)) end)
		done = true
	end)
	local start = os.clock()
	while not done and os.clock() - start < 10 do task.wait() end
	return done and ok
end
local function waitUntil(seconds, condition)
	local start = os.clock()
	repeat
		if condition() then return true end
		task.wait()
	until os.clock() - start > seconds or state.stop
	return condition()
end
local function parallel(list, work)
	local nextIndex, active = 1, 0
	for worker = 1, math.min(CONFIG.THREADS, #list) do
		active += 1
		task.spawn(function()
			while nextIndex <= #list and not state.stop do
				local entry = list[nextIndex]
				nextIndex += 1
				local ok, err = pcall(work, entry, worker)
				if not ok then warn("[Autobuild] " .. tostring(err)) end
			end
			active -= 1
		end)
	end
	while active > 0 do task.wait() end
end
local function split(list, size)
	local out = {}
	for at = 1, #list, size do out[#out + 1] = table.move(list, at, math.min(at + size - 1, #list), 1, {}) end
	return out
end

-- ===== construction =====
local VALUE_NAMES = {          -- valeur du fichier -> nom du reglage dans le PropertiesTool, selon le type
	{ "TargetAngle", "Servo angle", function(k) return k == "Servo" end },
	{ "ExtendLength", "Piston length", function(k) return k == "Piston" end },
	{ "Speed", "Piston speed", function(k) return k == "Piston" end },
	{ "MaxSpeed", "Jet speed", function(k) return k:find("JetTurbine", 1, true) ~= nil end },
	{ "MaxSpeed", "Wheel speed", function(k) return k:find("Wheel", 1, true) ~= nil end },
	{ "FuseTime", "Fuse time", function(_) return true end },
}
local function build(items)
	local folder, zone, base = blocksFolder(), zonePart(), origin()
	if not folder then error("your blocks folder was not found", 0) end
	if not (zone and base) then error("no plot found for your team", 0) end
	for _, name in ipairs({ "BuildingTool", "ScalingTool", "PaintingTool", "PropertiesTool", "BindTool", "DeleteTool" }) do
		if not findTool(name) then error("you are missing the " .. name .. ", or your boat is already launched", 0) end
	end
	env.AutobuildBusy = true
	local started = os.clock()
	local scaled, fixed, left, top, byId, report = {}, {}, {}, zone.Position.Y, {}, { placed = 0, noStock = 0, props = 0, binds = 0, bindsWanted = 0 }
	for _, item in ipairs(items) do
		item.model, item.target = nil, base * item.cf
		left[item.kind] = left[item.kind] or owned(item.kind)
		local cost = costOf(item)
		if template(item.kind) and left[item.kind] >= cost then
			left[item.kind] -= cost
			table.insert(item.size and scaled or fixed, item)
			top = math.max(top, item.target.Position.Y)
			if item.id ~= nil then byId[tostring(item.id)] = item end
		else
			report.noStock += 1
		end
	end
	local total = #scaled + #fixed
	-- modeles apparus et pas encore attribues
	local fresh = {}
	local watcher = folder.ChildAdded:Connect(function(model) fresh[model] = true end)
	local function claim(kind, position)
		for model in pairs(fresh) do
			local part = mainPart(model)
			if model.Name == kind and part and (part.Position - position).Magnitude < 0.8 then
				fresh[model] = nil
				return model
			end
		end
		return nil
	end
	local function inPlace(item)
		local part = mainPart(item.model)
		return part ~= nil and (part.Position - item.target.Position).Magnitude < CONFIG.POSITION_TOLERANCE
			and (not item.size or (part.Size - item.size).Magnitude < CONFIG.SIZE_TOLERANCE)
	end
	local function drop(list)
		if #list == 0 then return end
		local remote = heldRemote("DeleteTool")
		parallel(list, function(item)
			if mainPart(item.model) then invoke(remote, item.model) end
			item.model = nil
		end)
	end
	local function count() report.placed = 0 for _, item in ipairs(items) do if item.model then report.placed += 1 end end end
	local function show(step)
		count()
		ui.progress(report.placed / math.max(total, 1))
		ui.status(("%s: %d / %d"):format(step, report.placed, total), "work")
	end
	local ok, err = pcall(function()
		-- 1. blocs redimensionnables : poses au-dessus, puis mis a taille et en place (le jeu les soude alors a leurs voisins)
		hold({ "BuildingTool", "ScalingTool", "PaintingTool", "PropertiesTool", "BindTool", "DeleteTool" })
		local placing, scaling = heldRemote("BuildingTool"), heldRemote("ScalingTool")
		local columns = math.clamp(math.floor((zone.Size.X - 8) / CONFIG.SLOT_STEP), 4, 25)
		local slots = {}          -- un emplacement d'attente par ouvrier
		for i = 0, CONFIG.THREADS - 1 do
			local p = zone.CFrame * Vector3.new((i % columns - (columns - 1) / 2) * CONFIG.SLOT_STEP, 0, (math.floor(i / columns) - math.floor(CONFIG.THREADS / columns) / 2) * CONFIG.SLOT_STEP)
			slots[i + 1] = CFrame.new(p.X, top + 8, p.Z)
		end
		for pass = 1, CONFIG.PASSES do
			local todo = {}
			for _, item in ipairs(scaled) do if not item.model then todo[#todo + 1] = item end end
			if #todo == 0 then break end
			report.retries = pass - 1
			local stuck, done, nextShow = {}, #scaled - #todo, 0
			parallel(todo, function(item, worker)
				local slot = slots[worker]
				invoke(placing, item.kind, owned(item.kind), nil, nil, true, slot, false, false)
				waitUntil(3, function() item.model = item.model or claim(item.kind, slot.Position) return item.model ~= nil end)
				if item.model then
					for _ = 1, 2 do
						invoke(scaling, item.model, item.size, item.target)
						if waitUntil(2, function() return inPlace(item) end) then break end
					end
					if inPlace(item) then done += 1 else stuck[#stuck + 1] = item end
				end
				if os.clock() > nextShow then
					nextShow = os.clock() + 0.1
					ui.progress(done / math.max(total, 1))
					ui.status(("%s: %d / %d"):format(pass == 1 and "Building" or "Retry " .. (pass - 1), done, total), "work")
				end
			end)
			drop(stuck)
			report.mainSeconds = os.clock() - started
			if state.stop then return end
		end
		-- 2. pieces speciales : posees directement, soudees a une piece qu'elles touchent
		local overlap = OverlapParams.new()
		overlap.FilterType = Enum.RaycastFilterType.Include
		overlap.FilterDescendantsInstances = { folder }
		for pass = 1, CONFIG.PASSES do
			local todo = {}
			for _, item in ipairs(fixed) do if not item.model then todo[#todo + 1] = item end end
			if #todo > 0 then
				parallel(todo, function(item)
					local part = template(item.kind):FindFirstChild("PPart")
					local extent = (part and part.Size or Vector3.one * 2) + Vector3.one * 0.1
					local touching, best = nil, math.huge
					for _, p in ipairs(workspace:GetPartBoundsInBox(item.target, extent, overlap)) do
						local distance = (p.Position - item.target.Position).Magnitude
						if p.Name == "PPart" and distance < best then touching, best = p, distance end
					end
					invoke(placing, item.kind, owned(item.kind), touching, touching and touching.CFrame:ToObjectSpace(item.target) or nil, true, item.target, false, false)
					waitUntil(3, function() item.model = item.model or claim(item.kind, item.target.Position) return item.model ~= nil end)
				end)
				show(pass == 1 and "Special parts" or "Retry " .. (pass - 1))
			end
			if state.stop then return end
		end
		-- 3. couleurs
		-- un seul envoi : cet outil refuse les demandes simultanees, mais accepte tout le plan d'un coup
		local function toPaint()
			local list = {}
			for _, item in ipairs(items) do
				local part = mainPart(item.model)
				if part and item.color and (Vector3.new(part.Color.R, part.Color.G, part.Color.B) - Vector3.new(item.color.R, item.color.G, item.color.B)).Magnitude > 0.012 then list[#list + 1] = { item.model, item.color } end
			end
			return list
		end
		for _ = 1, 3 do
			local list = toPaint()
			if #list == 0 or state.stop then break end
			ui.status("Painting " .. #list .. " blocks", "work")
			invoke(heldRemote("PaintingTool"), list)
			waitUntil(2, function() return #toPaint() == 0 end)
		end
		report.unpainted = #toPaint()
		if state.stop then return end
		-- 4. reglages : regroupes par valeur ; les vrai / faux sont des bascules, donc seulement les blocs qui different
		local groups, order = {}, {}
		local function want(name, value, item)
			local key = name .. "|" .. tostring(value)
			if not groups[key] then groups[key] = { name = name, value = value, models = {} } order[#order + 1] = key end
			table.insert(groups[key].models, item.model)
		end
		for _, item in ipairs(items) do
			local part = mainPart(item.model)
			if part then
				if (item.model:GetAttribute("Transparency") or part.Transparency) ~= item.transparency and math.abs(part.Transparency - item.transparency) > 0.004 then
					want("Transparency", ("%g"):format(math.floor(item.transparency * 1000 + 0.5) / 10), item)
				end
				if part.CastShadow ~= item.shadow then want("Cast shadow", nil, item) end
				if item.model:HasTag("NotCanCollideByTool") == item.collide then want("Collision", nil, item) end
				for _, rule in ipairs(VALUE_NAMES) do
					local wanted, holder = item.values[rule[1]], item.model:FindFirstChild(rule[1])
					if type(wanted) == "number" and rule[3](item.kind) and holder and math.abs(holder.Value - wanted) > 0.01 then want(rule[2], ("%g"):format(wanted), item) end
				end
				if item.values.ReverseRotation ~= nil and item.kind == "Servo" then
					local holder = item.model:FindFirstChild("ReverseRotation")
					if holder and holder.Value ~= (item.values.ReverseRotation == true) then want("Reverse rotation", nil, item) end
				end
			end
		end
		if #order > 0 then
			local remote = heldRemote("PropertiesTool", "SetPropertieRF")
			ui.status(("Settings: %d"):format(#order), "work")
			local calls = {}
			for _, key in ipairs(order) do
				local g = groups[key]
				for _, models in ipairs(split(g.models, 150)) do calls[#calls + 1] = { name = g.name, value = g.value, models = models } end
				report.props += #g.models
			end
			parallel(calls, function(c)
				if c.value ~= nil then invoke(remote, c.name, c.models, c.value) else invoke(remote, c.name, c.models) end
			end)
			if state.stop then return end
		end
		-- 5. liaisons siege / interrupteur -> moteur, roue, servo... notees une fois ou deux dans le fichier
		local links = {}
		for _, item in ipairs(items) do
			if item.model and item.id ~= nil then
				for _, bind in ipairs(item.binds) do
					local other = type(bind) == "table" and byId[tostring(bind[1])]
					if other and other.model and type(bind[2]) == "string" then
						local a, b = item.model, other.model
						local command, driven = nil, nil
						if a:HasTag("B1") or (b:HasTag("B3") and not a:HasTag("B3")) then command, driven = item, other
						elseif b:HasTag("B1") or (a:HasTag("B3") and not b:HasTag("B3")) then command, driven = other, item
						else command, driven = other, item end          -- deux pieces mixtes : le proprietaire de la ligne est commande
						local holder = driven.model:FindFirstChild(bind[2])
						local action = holder and holder:FindFirstChild("ActionName")
						if action then
							local key = tostring(command.id) .. ">" .. tostring(driven.id)
							links[key] = links[key] or { command = command.model, driven = driven.model, actions = {}, keys = {} }
							links[key].actions[action.Value] = { holder }
							local code = tonumber(bind[3])
							if code and code >= 0 then links[key].keys[action.Value] = code end
						end
					end
				end
			end
		end
		local function linked(link)
			for _, ref in ipairs(link.driven:GetChildren()) do if ref.Name == "ControllerRef" and ref.Value == link.command then return true end end
			return false
		end
		if next(links) then
			ui.status("Linking the controls", "work")
			local remote, list = heldRemote("BindTool"), {}
			for _, link in pairs(links) do list[#list + 1] = link end
			report.bindsWanted = #list
			for _ = 1, 3 do          -- un par un : cet outil refuse aussi les demandes simultanees
				for _, link in ipairs(list) do
					if state.stop then return end
					if not linked(link) then
						invoke(remote, link.actions, { link.command }, link.keys, false, next(link.keys) ~= nil and link.command:HasTag("SeatInput"))
						waitUntil(0.6, function() return linked(link) end)
					end
				end
			end
			for _, link in ipairs(list) do if linked(link) then report.binds += 1 end end
			if state.stop then return end
		end
		-- 6. en dernier : les blocs que le fichier veut libres
		local free = {}
		for _, item in ipairs(items) do local part = mainPart(item.model) if part and part.Anchored and not item.anchored then free[#free + 1] = item.model end end
		if #free > 0 then
			local remote = heldRemote("PropertiesTool", "SetPropertieRF")
			parallel(split(free, 150), function(models) invoke(remote, "Anchored", models) end)
		end
	end)
	watcher:Disconnect()
	-- blocs poses mais jamais attribues (reponse arrivee trop tard) : on les retire
	local strays = {}
	for model in pairs(fresh) do if mainPart(model) then strays[#strays + 1] = { model = model } end end
	if #strays > 0 and findTool("DeleteTool") then
		local stopped = state.stop
		state.stop = false
		pcall(drop, strays)
		state.stop = stopped
	end
	pcall(function() player.Character:FindFirstChildOfClass("Humanoid"):UnequipTools() end)
	count()
	report.seconds, report.total = os.clock() - started, #items
	env.AutobuildBusy = nil
	if not ok then error(err, 0) end
	return report
end
local function clearPlot()
	local list = {}
	for _, model in ipairs(blocksFolder():GetChildren()) do if mainPart(model) then list[#list + 1] = model end end
	local remote, count = heldRemote("DeleteTool"), #list
	local done = 0
	parallel(list, function(model)
		invoke(remote, model)
		done += 1
		if done % 40 == 0 then ui.progress(done / count) ui.status(("Deleting: %d / %d"):format(done, count), "work") end
	end)
	pcall(function() player.Character:FindFirstChildOfClass("Humanoid"):UnequipTools() end)
	return count
end

-- ===== boutique =====
-- prix et taille des lots : jamais supposes, mesures sur un premier lot puis gardes pour la session
local shop = {}          -- type -> { price, lot }
local function gold()
	local data = player:FindFirstChild("Data")
	local value = data and data:FindFirstChild("Gold")
	return value and tonumber(value.Value) or nil
end
local function shortage(items)
	local need, order = survey(items)
	local buyable, others = {}, {}
	for _, kind in ipairs(order) do
		if owned(kind) < need[kind] then table.insert(CONFIG.SHOP[kind] and template(kind) and buyable or others, { kind = kind, need = need[kind] }) end
	end
	return buyable, others
end
local function lotsFor(entry) return math.max(0, math.ceil((entry.need - owned(entry.kind)) / shop[entry.kind].lot)) end
-- or encore necessaire ; nil si un prix n'est pas encore connu
local function shopCost(buyable)
	local total = 0
	for _, entry in ipairs(buyable) do
		if not shop[entry.kind] then return nil end
		total += lotsFor(entry) * shop[entry.kind].price
	end
	return total
end
-- un achat, puis ce qui a vraiment change : pieces recues, or depense
local function purchase(kind, lots)
	local remote = workspace:FindFirstChild(CONFIG.SHOP_REMOTE)
	if not remote then error("the shop call was not found in this game version", 0) end
	local stock, money = owned(kind), gold()
	if not money then error("your gold was not found", 0) end
	if remote:IsA("RemoteFunction") then invoke(remote, kind, lots) else remote:FireServer(kind, lots) end
	waitUntil(CONFIG.SHOP_WAIT, function() return owned(kind) > stock and gold() < money end)
	local start, before = os.clock(), nil
	repeat          -- livraison finie quand le stock et l'or ne bougent plus : un lot mal mesure ferait trop acheter
		before = { owned(kind), gold() }
		task.wait(CONFIG.SHOP_PAUSE)
	until (owned(kind) == before[1] and gold() == before[2]) or os.clock() - start > CONFIG.SHOP_WAIT * 2
	return owned(kind) - stock, money - (gold() or money)
end
local function buyMissing(items)
	local buyable, others = shortage(items)
	local spent = 0
	local function check(kind, got, paid)
		spent += math.max(0, paid)
		if got <= 0 and paid > 0 then error(("%s: %d gold spent but nothing received, stopped"):format(kind, paid), 0) end
	end
	-- 1. un lot de chaque type inconnu, pour connaitre le prix total avant de depenser le reste
	for _, entry in ipairs(buyable) do
		if state.stop then return spent, others, false end
		if not shop[entry.kind] then
			ui.status("Checking the price of " .. entry.kind, "work")
			local got, paid = purchase(entry.kind, 1)
			check(entry.kind, got, paid)
			if got <= 0 then error(entry.kind .. ": purchase refused (not enough gold, or not sold)", 0) end
			if paid <= 0 then error(entry.kind .. ": price could not be read, stopped", 0) end
			shop[entry.kind] = { price = paid, lot = got }
		end
	end
	local total = shopCost(buyable)
	if total > (gold() or 0) then error(("Need %d gold, you have %d"):format(total, gold() or 0), 0) end
	-- 2. le reste, en reverifiant le stock et l'or apres chaque achat
	for index, entry in ipairs(buyable) do
		local known, single = shop[entry.kind], false
		for _ = 1, CONFIG.SHOP_REQUESTS do
			local lots = lotsFor(entry)
			if lots == 0 or state.stop then break end
			if single then lots = 1 end
			ui.status(("Buying %s: %d / %d"):format(entry.kind, owned(entry.kind), entry.need), "work")
			ui.progress((index - 1 + math.min(1, owned(entry.kind) / entry.need)) / #buyable)
			local got, paid = purchase(entry.kind, lots)
			check(entry.kind, got, paid)
			if paid > lots * known.price then
				shop[entry.kind] = nil
				error(entry.kind .. ": the price went up, stopped", 0)
			end
			if got <= 0 then
				if single then error(entry.kind .. ": purchase refused", 0) end
				single = true          -- plusieurs lots d'un coup refuses : un par un
			end
		end
	end
	local complete = #(shortage(items)) == 0
	return spent, others, complete
end

-- ===== apercu (local) =====
local ghost
local function dropGhost() if ghost then ghost:Destroy() ghost = nil end end
local ghostTicket = 0
local function drawGhost()
	ghostTicket += 1
	local ticket = ghostTicket
	dropGhost()
	local base = origin()
	if not (state.preview and state.items and base) or state.busy then return end
	local model = Instance.new("Model")
	model.Name = "AutobuildApercu"
	ghost = model
	model.Parent = workspace
	local stride = math.max(1, math.ceil(#state.items / CONFIG.PREVIEW_MAX))
	for i = 1, #state.items, stride do
		if ticket ~= ghostTicket then model:Destroy() return end
		local item = state.items[i]
		if item.transparency < 0.95 then
			local source = not item.size and template(item.kind)
			local shape = source and source:FindFirstChild("PPart")
			local part = Instance.new("Part")
			part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = true, false, false, false, false
			part.Material = Enum.Material.SmoothPlastic
			part.Size = item.size or (shape and shape.Size) or Vector3.one * 2
			part.Color = item.color or (shape and shape.Color) or Color3.fromRGB(160, 165, 172)
			part.Transparency = 0.35 + item.transparency * 0.6
			part.CFrame = base * item.cf
			part.Parent = model
		end
		if i % 400 == 0 then task.wait() end
	end
end

-- ===== fichiers =====
local function listBuilds()
	local out, seen = {}, {}
	for _, folderName in ipairs(CONFIG.FOLDERS) do
		local known, exists = pcall(function() return folderName == "" or isfolder(folderName) end)          -- selon l'executeur, un dossier absent peut etre une erreur
		if known and exists then
			local ok, files = pcall(listfiles, folderName)
			for _, path in ipairs(ok and type(files) == "table" and files or {}) do
				path = tostring(path)
				if path:lower():sub(-6) == ".build" and not seen[path] then
					seen[path] = true
					out[#out + 1] = { path = path, name = path:match("([^/\\]+)%.[^%.]+$") or path }
				end
			end
		end
	end
	table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
	return out
end
-- un seul telechargement a la fois : deux HttpGet simultanes se perdent ou font planter MacSploit
local fetching = false
local function fetch(url, seconds)
	local limit = os.clock() + 60
	while fetching and os.clock() < limit do task.wait() end
	local request = {}          -- une demande abandonnee qui finit plus tard ne libere pas la suivante
	fetching = request
	local done, ok, text = false, false, nil
	task.spawn(function()
		ok, text = pcall(function() return game:HttpGet(url) end)
		done = true
	end)
	local start = os.clock()
	while not done and os.clock() - start < (seconds or 45) do task.wait() end
	if fetching == request then fetching = false end
	if not done then error("no answer from the server", 0) end
	if not ok then error(text, 0) end
	return text
end
-- plans du depot GitHub : tout .Build depose dans le dossier plans/ apparait dans la liste
local ONLINE = {
	API = "https://api.github.com/repos/Lenox31/F-A-18/contents/plans?ref=main",
	RAW = "https://raw.githubusercontent.com/Lenox31/F-A-18/main/plans/",
	DEFAULT = { "AVION_TRAIN" },          -- affiches tout de suite, et gardes si GitHub ne donne pas la liste (60 demandes par heure)
}
local function defaultOnline()
	local out = {}
	for i, name in ipairs(ONLINE.DEFAULT) do out[i] = { path = ONLINE.RAW .. name .. ".Build", name = name, online = true } end
	return out
end
local function listOnline()
	local out = {}
	local ok, files = pcall(function() return HttpService:JSONDecode(fetch(ONLINE.API, 10)) end)
	if ok and type(files) == "table" then
		for _, file in ipairs(files) do
			if type(file) == "table" and type(file.name) == "string" and type(file.download_url) == "string" and file.name:lower():sub(-6) == ".build" then
				out[#out + 1] = { path = file.download_url, name = file.name:sub(1, -7), online = true }
			end
		end
	end
	return #out > 0 and out or defaultOnline()
end
local onlineText = {}
local function readEntry(entry)
	if not entry.online then return readfile(entry.path) end
	local problem
	for attempt = 1, 3 do
		if onlineText[entry.path] then return onlineText[entry.path] end
		local ok, text = pcall(fetch, entry.path)
		if ok and type(text) == "string" and text:find("LP_BUILD", 1, true) then
			onlineText[entry.path] = text
			return text
		end
		problem = ok and "unexpected answer" or tostring(text)
		if attempt < 3 then task.wait(attempt) end
	end
	error(problem, 0)
end
-- plan enregistre hors du terrain : on le recentre et on le pose au sol
local function recenter(items)
	state.shift, state.turn, state.moved = Vector3.zero, 0, false
	local zone = zonePart()
	if not zone then return end
	local _, _, _, outside = survey(items)
	if outside * 2 < #items then return end
	local xs, ys, zs = {}, {}, {}
	for i, item in ipairs(items) do xs[i], ys[i], zs[i] = item.cf.X, item.cf.Y - (item.size and item.size.Y / 2 or 1), item.cf.Z end
	table.sort(xs) table.sort(ys) table.sort(zs)
	local middle, low = math.ceil(#items / 2), math.max(1, math.ceil(#items * 0.02))          -- mediane : quelques blocs perdus au loin ne comptent pas
	state.shift = Vector3.new(math.floor(0.5 - xs[middle]), math.ceil(zone.Size.Y / 2 + 0.2 - ys[low]), math.floor(0.5 - zs[middle]))
	state.moved = true
end
local function loadText(text, name)
	local items, problem = parseBuild(text, function(t) return HttpService:JSONDecode(t) end)
	if not items then return false, problem end
	state.items, state.name, state.skipped = items, name, problem
	recenter(items)
	return true
end
local function download(url)
	if not url:match("^https://") then return false, "the link must start with https://" end
	url = url:gsub("^https://github%.com/([^/]+)/([^/]+)/blob/", "https://raw.githubusercontent.com/%1/%2/")
	local ok, text = pcall(fetch, url)
	if not ok or type(text) ~= "string" then return false, "download failed" end
	local raw = (url:gsub("[?#].*$", ""):match("([^/]+)$") or "import"):gsub("%%20", " "):gsub("%.[Bb]uild$", "")
	local name = raw:gsub("[^%w%-_ ]", "_"):sub(1, 60)
	local good, problem = loadText(text, name)
	if good then
		pcall(function()
			if not isfolder("AUTOBUILD") then makefolder("AUTOBUILD") end
			writefile("AUTOBUILD/" .. name .. ".Build", text)
		end)
	end
	return good, problem
end

-- ===== interface =====
local connections = {}
local function connect(signal, callback) local c = signal:Connect(callback) connections[#connections + 1] = c return c end
local rgb, pos = Color3.fromRGB, UDim2.fromOffset
local C = {
	text = rgb(241, 248, 255), dim = rgb(160, 180, 197), accent = rgb(95, 232, 224), good = rgb(112, 245, 183), warn = rgb(255, 201, 109), bad = rgb(255, 151, 145),
	field = rgb(39, 60, 78), dark = rgb(6, 15, 25), track = rgb(68, 86, 103), knob = rgb(246, 253, 255),
}
local REGULAR, MEDIUM, BOLD = Enum.Font.BuilderSans, Enum.Font.BuilderSansMedium, Enum.Font.BuilderSansBold
local WIDTH, HEIGHT, HEAD = 388, 608, 74
local function make(class, properties, parent)
	local o = Instance.new(class)
	for key, value in pairs(properties) do o[key] = value end
	o.Parent = parent
	return o
end
local function box(parent, x, y, w, h, color, alpha, radius, class)
	local properties = { Position = pos(x, y), Size = pos(w, h), BackgroundColor3 = color, BackgroundTransparency = alpha, BorderSizePixel = 0 }
	if class == "TextButton" then properties.Text, properties.AutoButtonColor = "", false end
	local o = make(class or "Frame", properties, parent)
	if radius then make("UICorner", { CornerRadius = UDim.new(0, radius) }, o) end
	return o
end
local function edge(o, color, alpha) return make("UIStroke", { Color = color, Transparency = alpha, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o) end
local function sequence(...)
	local list, points = { ... }, {}
	for i, v in ipairs(list) do
		local t = (i - 1) / (#list - 1)
		points[i] = type(v) == "number" and NumberSequenceKeypoint.new(t, v) or ColorSequenceKeypoint.new(t, v)
	end
	return type(list[1]) == "number" and NumberSequence.new(points) or ColorSequence.new(points)
end
local function label(parent, text, x, y, w, h, size, color, font, align)
	return make("TextLabel", { Position = pos(x, y), Size = pos(w, h), BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = color, Font = font or REGULAR,
		TextXAlignment = align or Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, parent)
end
local function animate(o, properties) TweenService:Create(o, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), properties):Play() end
local function hover(o, idle, active)
	o.MouseEnter:Connect(function() animate(o, { BackgroundTransparency = active }) end)
	o.MouseLeave:Connect(function() animate(o, { BackgroundTransparency = idle }) end)
end
local CENTER, RIGHT = Enum.TextXAlignment.Center, Enum.TextXAlignment.Right

-- dans la fenetre du F/A-18 si elle est ouverte (onglet Build), sinon dans sa propre fenetre
local panel = env.PlanePanel
local host = panel and panel.buildPage and panel.buildPage.Parent and panel.buildPage
local gui, card, body, scale, header, fold, close
if host then
	card, ui.status = panel.card, panel.buildStatus
	body = box(host, 0, 0, WIDTH, 496, C.dark, 1)
else
	gui = make("ScreenGui", { Name = "AutobuildPanel", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 45, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, nil)
	card = box(gui, 20, 20, WIDTH, HEIGHT, C.knob, 0.05, 18)
	card.Active, card.ClipsDescendants = true, true
	make("UIGradient", { Rotation = 67, Color = sequence(rgb(39, 61, 79), rgb(18, 33, 48), rgb(11, 21, 34), rgb(16, 28, 42)) }, card)
	edge(card, C.dim, 0.55)
	local glass = box(card, 0, 0, WIDTH, HEIGHT, C.knob, 0, 18)
	make("UIGradient", { Rotation = 32, Transparency = sequence(0.94, 0.98, 0.91, 0.997, 1, 1, 0.97) }, glass)
	scale = make("UIScale", {}, card)

	-- en-tete
	header = box(card, 0, 0, WIDTH, HEAD, C.dark, 1, nil, "TextButton")
	label(header, "Autobuild", 20, 12, 200, 28, 23, C.text, BOLD)
	local dot = box(header, 21, 53, 7, 7, C.dim, 0, 4)
	local statusLabel = label(header, "", 37, 44, 330, 24, 14, C.text)
	local function iconButton(x)
		local b = box(card, x, 14, 30, 30, C.field, 0.25, 9, "TextButton")
		edge(b, C.dim, 0.76)
		hover(b, 0.25, 0)
		return b
	end
	fold, close = iconButton(300), iconButton(338)
	box(fold, 9, 14, 12, 2, C.text, 0)
	for _, angle in ipairs({ 45, -45 }) do box(close, 9, 14, 12, 2, C.text, 0).Rotation = angle end
	ui.status = function(text, kind)
		statusLabel.Text = text
		dot.BackgroundColor3 = kind == "good" and C.good or kind == "bad" and C.bad or kind == "work" and C.warn or C.dim
	end
	label(card, "F4: hide or show", 18, HEIGHT - 32, 160, 24, 13, C.dim)
	body = box(card, 0, HEAD + 2, WIDTH, 496, C.dark, 1)
end

-- recherche et liste
local searchBox = box(body, 14, 0, 360, 36, C.dark, 0.2, 10)
edge(searchBox, C.dim, 0.8)
local search = make("TextBox", { Position = pos(12, 0), Size = pos(290, 36), BackgroundTransparency = 1, Text = "", PlaceholderText = "Search, or paste a .Build link", PlaceholderColor3 = C.dim,
	TextColor3 = C.text, TextSize = 14, Font = REGULAR, TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false, ClipsDescendants = true }, searchBox)
local reload = box(searchBox, 302, 4, 54, 28, C.field, 0.3, 7, "TextButton")
hover(reload, 0.3, 0)
label(reload, "Reload", 0, 0, 54, 28, 13, C.accent, MEDIUM, CENTER)
local list = make("ScrollingFrame", { Position = pos(14, 44), Size = pos(360, 140), BackgroundColor3 = C.dark, BackgroundTransparency = 0.35, BorderSizePixel = 0, ScrollBarThickness = 3,
	ScrollBarImageColor3 = C.accent, CanvasSize = UDim2.new(), ScrollingDirection = Enum.ScrollingDirection.Y }, body)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, list)

-- detail du plan
local detail = box(body, 14, 194, 360, 112, C.dark, 0.2, 12)
edge(detail, C.dim, 0.82)
local nameLabel = label(detail, "No plan selected", 14, 8, 332, 24, 17, C.text, BOLD)
local countLabel = label(detail, "Pick a plan from the list.", 14, 32, 332, 20, 14, C.dim)
local needLabel = label(detail, "", 14, 53, 332, 50, 13, C.dim)
local buy = box(detail, 238, 10, 110, 30, C.accent, 0.82, 8, "TextButton")
edge(buy, C.accent, 0.55)
hover(buy, 0.82, 0.65)
local buyText = label(buy, "Buy missing", 0, 0, 110, 30, 13, C.accent, MEDIUM, CENTER)
buy.Visible = false
needLabel.TextWrapped, needLabel.TextYAlignment, needLabel.TextTruncate = true, Enum.TextYAlignment.Top, Enum.TextTruncate.AtEnd

-- placement
local options = box(body, 14, 316, 360, 112, C.dark, 0.35, 12)
local function stepper(x, y, title, read, change)
	label(options, title, x, y, 104, 16, 12, C.dim, MEDIUM, CENTER)
	local value = label(options, "", x + 28, y + 18, 48, 26, 15, C.text, BOLD, CENTER)
	for _, side in ipairs({ -1, 1 }) do
		local b = box(options, side < 0 and x or x + 76, y + 18, 28, 26, C.field, 0.3, 7, "TextButton")
		hover(b, 0.3, 0)
		box(b, 9, 12, 10, 2, C.accent, 0)
		if side > 0 then box(b, 13, 8, 2, 10, C.accent, 0) end
		b.Activated:Connect(function()
			if state.busy then return end
			change(side)
			ui.refresh()
		end)
	end
	return function() value.Text = read() end
end
local repaint = {}
local function shiftBy(x, y, z) state.shift += Vector3.new(x, y, z) task.spawn(drawGhost) end
repaint[1] = stepper(12, 6, "Left / right", function() return ("%d"):format(state.shift.X) end, function(s) shiftBy(s * CONFIG.MOVE_STEP, 0, 0) end)
repaint[2] = stepper(128, 6, "Forward / back", function() return ("%d"):format(state.shift.Z) end, function(s) shiftBy(0, 0, s * CONFIG.MOVE_STEP) end)
repaint[3] = stepper(244, 6, "Height", function() return ("%d"):format(state.shift.Y) end, function(s) shiftBy(0, s, 0) end)
repaint[4] = stepper(12, 58, "Rotation", function() return state.turn .. "\u{00B0}" end, function(s) state.turn = (state.turn + s * 90) % 360 task.spawn(drawGhost) end)
repaint[5] = stepper(128, 58, "Build rate", function() return tostring(CONFIG.THREADS) end, function(s) CONFIG.THREADS = math.clamp(CONFIG.THREADS + s * CONFIG.THREADS_STEP, CONFIG.THREADS_MIN, CONFIG.THREADS_MAX) end)
label(options, "Preview", 244, 58, 104, 16, 12, C.dim, MEDIUM, CENTER)
local previewButton = box(options, 274, 77, 44, 24, C.track, 0, 12, "TextButton")
local previewKnob = box(previewButton, 3, 3, 18, 18, C.knob, 0, 9)
local function paintPreview()
	animate(previewButton, { BackgroundColor3 = state.preview and C.accent or C.track })
	animate(previewKnob, { Position = pos(state.preview and 23 or 3, 3), BackgroundColor3 = state.preview and C.dark or C.knob })
end
previewButton.Activated:Connect(function() state.preview = not state.preview paintPreview() task.spawn(drawGhost) end)

-- actions
local rail = box(body, 14, 438, 360, 4, C.track, 0.4, 2)
local fill = box(rail, 0, 0, 0, 4, C.accent, 0, 2)
ui.progress = function(t) fill.Size = UDim2.new(math.clamp(t, 0, 1), 0, 1, 0) end
local go = box(body, 14, 452, 230, 42, C.accent, 0.08, 11, "TextButton")
hover(go, 0.08, 0)
local goText = label(go, "Autobuild", 0, 0, 230, 42, 17, C.dark, BOLD, CENTER)
local clear = box(body, 254, 452, 120, 42, C.bad, 0.9, 11, "TextButton")
edge(clear, C.bad, 0.65)
hover(clear, 0.9, 0.78)
local clearText = label(clear, "Clear plot", 0, 0, 120, 42, 14, C.bad, MEDIUM, CENTER)

local missing, outside = {}, 0
ui.refresh = function()
	for _, f in ipairs(repaint) do f() end
	if state.items then
		local need, order
		need, order, missing, outside = survey(state.items)
		nameLabel.Text = state.name
		countLabel.Text = ("%d blocks, %d types"):format(#state.items, #order) .. ((state.skipped or 0) > 0 and (", %d unreadable"):format(state.skipped) or "")
		if #missing > 0 then
			needLabel.Text, needLabel.TextColor3 = "You are missing: " .. table.concat(missing, ", "), C.warn
		elseif outside > 0 then
			needLabel.Text, needLabel.TextColor3 = ("%d blocks are outside your plot: move the plan."):format(outside), C.warn
		else
			local parts = {}
			for i = 1, math.min(4, #order) do parts[i] = ("%s %d / %d"):format(order[i], need[order[i]], owned(order[i])) end
			needLabel.Text, needLabel.TextColor3 = "Enough blocks.  " .. table.concat(parts, "   "), C.dim
		end
	end
	local canBuy = state.items ~= nil and not state.busy and #(shortage(state.items)) > 0
	buy.Visible = canBuy
	nameLabel.Size, countLabel.Size = pos(canBuy and 216 or 332, 24), pos(canBuy and 216 or 332, 20)
	goText.Text = state.busy and "Stop" or (#missing > 0 and state.items) and "Autobuild without them" or "Autobuild"
	go.BackgroundColor3 = state.busy and C.bad or state.items and C.accent or C.track
end

local builds, rows, online, choice = {}, {}, defaultOnline(), 0
local function choose(entry)
	if state.busy then return end
	choice += 1
	local mine = choice
	ui.status((entry.online and "Downloading " or "Reading ") .. entry.name, "work")
	local ok, text = pcall(readEntry, entry)
	if mine ~= choice or state.busy then return end          -- un autre plan a ete choisi pendant le telechargement
	local good, problem = false, "unreadable file"
	if ok then good, problem = loadText(text, entry.name) elseif entry.online then problem = "download failed (" .. tostring(text) .. ")" end
	if not good then onlineText[entry.path] = nil end
	state.path = good and entry.path or state.path
	ui.status(good and (state.moved and "Plan centred on your plot" or "Plan ready") or entry.name .. ": " .. tostring(problem), good and "good" or "bad")
	ui.refresh()
	for _, row in ipairs(rows) do row.paint() end
	task.spawn(drawGhost)
end
local function drawList()
	for _, row in ipairs(rows) do row.frame:Destroy() end
	rows = {}
	local filter = search.Text:lower()
	if filter:match("^https?://") then filter = "" end
	for _, entry in ipairs(builds) do
		if filter == "" or entry.name:lower():find(filter, 1, true) then
			local frame = box(list, 4, 4 + #rows * 34, 348, 32, C.text, 1, 7, "TextButton")
			local text = label(frame, entry.name, 10, 0, entry.online and 264 or 328, 32, 14, C.text, MEDIUM)
			if entry.online then label(frame, "online", 278, 0, 60, 32, 12, C.dim, MEDIUM, CENTER) end
			local function paint()
				local on = state.path == entry.path
				frame.BackgroundColor3, frame.BackgroundTransparency = on and C.accent or C.text, on and 0.82 or 1
				text.TextColor3 = on and C.accent or C.text
			end
			frame.MouseEnter:Connect(function() if state.path ~= entry.path then frame.BackgroundTransparency = 0.94 end end)
			frame.MouseLeave:Connect(paint)
			frame.Activated:Connect(function() choose(entry) end)
			rows[#rows + 1] = { frame = frame, paint = paint }
			paint()
		end
	end
	list.CanvasSize = pos(0, 8 + #rows * 34)
end
local offline = {}
local function showBuilds()
	builds = table.clone(online)
	for _, entry in ipairs(offline) do builds[#builds + 1] = entry end
	drawList()
end
local function gather()
	offline = listBuilds()
	showBuilds()
end
local function rescan()
	showBuilds()          -- les plans en ligne d'abord : ils ne dependent pas des fichiers de l'executeur
	local function found() if not state.busy then ui.status(#builds .. (#builds == 1 and " plan found" or " plans found"), "idle") end end
	found()
	local first = choice
	task.spawn(function()
		gather()
		if choice == first then found() end
	end)
	task.spawn(function()
		local before = choice
		local found = listOnline()
		if not env.Autobuild or env.Autobuild.card ~= card then return end
		online, onlineText = found, {}
		showBuilds()
		if not state.busy and choice == before then ui.status(#builds .. (#builds == 1 and " plan found" or " plans found"), "idle") end
	end)
end
reload.Activated:Connect(rescan)
connect(search:GetPropertyChangedSignal("Text"), drawList)
connect(search.FocusLost, function(enter)
	local url = search.Text:match("^%s*(https?://%S+)")
	if not (enter and url) or state.busy then return end
	ui.status("Downloading...", "work")
	local good, problem = download(url)
	if good then search.Text = "" state.path = nil gather() end
	ui.status(good and "Plan downloaded" or tostring(problem), good and "good" or "bad")
	ui.refresh()
	task.spawn(drawGhost)
end)

local function run(work)
	state.busy, state.stop = true, false
	dropGhost()
	ui.refresh()
	ui.progress(0)
	task.spawn(function()
		local ok, result = pcall(work)
		state.busy = false
		if not ok then ui.status(tostring(result), "bad") end
		ui.refresh()
	end)
end
go.Activated:Connect(function()
	if state.busy then
		state.stop = true
		ui.status("Stopping...", "work")
	elseif not state.items then
		ui.status("Pick a plan first", "bad")
	else
		run(function()
			local r = build(state.items)
			env.AutobuildReport = r
			local lost = r.total - r.placed + (r.unpainted or 0)
			local text = ("%d / %d blocks in %d s"):format(r.placed, r.total, math.floor(r.seconds + 0.5))
			if r.bindsWanted > 0 then text ..= (", links %d / %d"):format(r.binds, r.bindsWanted) end
			ui.status((state.stop and "Stopped: " or "Done: ") .. text, (state.stop or lost > 0 or r.binds < r.bindsWanted) and "bad" or "good")
		end)
	end
end)
local buyUntil, buyFor = 0, nil
buy.Activated:Connect(function()
	if state.busy or not state.items then return end
	if os.clock() > buyUntil or buyFor ~= state.items then          -- deux clics : l'or depense ne revient pas
		buyUntil, buyFor = os.clock() + 6, state.items
		local cost = shopCost((shortage(state.items)))
		buyText.Text = "Spend gold?"
		ui.status(cost and ("Costs %d gold, you have %d"):format(cost, gold() or 0) or ("Price checked on 1 lot each. You have %d gold"):format(gold() or 0), "work")
		local mine = buyUntil
		task.delay(6, function() if buyUntil == mine then buyText.Text = "Buy missing" end end)
		return
	end
	buyUntil = 0
	buyText.Text = "Buy missing"
	run(function()
		local spent, others, complete = buyMissing(state.items)
		local text = ("%d gold spent"):format(spent)
		if #others > 0 then text ..= (", %d %s not in the shop"):format(#others, #others == 1 and "type" or "types") end
		ui.status((state.stop and "Stopped: " or "Done: ") .. text, (complete and #others == 0) and "good" or "bad")
	end)
end)
local confirmUntil = 0
clear.Activated:Connect(function()
	if state.busy then return end
	if os.clock() > confirmUntil then          -- deux clics : la suppression est definitive
		confirmUntil = os.clock() + 4
		clearText.Text = "Confirm?"
		task.delay(4, function() clearText.Text = "Clear plot" end)
		return
	end
	confirmUntil = 0
	clearText.Text = "Clear plot"
	run(function() ui.status(clearPlot() .. " blocks deleted", "good") ui.progress(0) end)
end)

if not host then
	local folded = false
	fold.Activated:Connect(function() folded = not folded animate(card, { Size = pos(WIDTH, folded and HEAD or HEIGHT) }) end)
	local dragging
	local function isPress(input) return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch end
	connect(header.InputBegan, function(input) if isPress(input) then dragging = { input.Position, card.Position } end end)
	connect(UserInputService.InputChanged, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d, p = input.Position - dragging[1], dragging[2]
			card.Position = pos(p.X.Offset + d.X, p.Y.Offset + d.Y)
		end
	end)
	connect(UserInputService.InputEnded, function(input) if isPress(input) then dragging = nil end end)
	connect(UserInputService.InputBegan, function(input, typing) if not typing and input.KeyCode == CONFIG.KEY then gui.Enabled = not gui.Enabled end end)
	gui.Parent = (gethui and gethui()) or player:WaitForChild("PlayerGui")
	local viewport = workspace.CurrentCamera.ViewportSize
	scale.Scale = math.clamp((viewport.Y - 40) / HEIGHT, 0.55, 1)
	card.Position = pos(20, math.max(20, (viewport.Y - HEIGHT * scale.Scale) / 2))
	close.Activated:Connect(function() if env.AutobuildStop then env.AutobuildStop() end end)
end

env.AutobuildStop = function()
	state.stop = true
	env.AutobuildBusy = nil
	ghostTicket += 1
	dropGhost()
	for _, c in ipairs(connections) do c:Disconnect() end
	if gui then gui:Destroy() else body:Destroy() ui.status("Autobuild is not loaded", "idle") end
	env.AutobuildStop, env.Autobuild = nil, nil
end
env.Autobuild = { state = state, config = CONFIG, refresh = function() ui.refresh() end, drop = function(models) local remote = heldRemote("DeleteTool") parallel(models, function(m) if m.Parent then invoke(remote, m) end end) end, choose = choose, builds = function() return builds end, build = function() return build(state.items) end, clear = clearPlot, buy = function() return buyMissing(state.items) end, card = card, survey = survey, run = run }
paintPreview()
rescan()
ui.refresh()
