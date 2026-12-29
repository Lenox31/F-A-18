-- Lance les deux panneaux en meme temps : AUTOBUILD (construction) et AVION_PANEL (pilotage).
-- loadstring(game:HttpGet("https://raw.githubusercontent.com/Lenox31/F-A-18/main/LANCER.luau"))()
local BASE = "https://raw.githubusercontent.com/Lenox31/F-A-18/main/"
local SCRIPTS = { "AUTOBUILD.luau", "AVION_PANEL.luau" }

if not game:IsLoaded() then game.Loaded:Wait() end

local function notify(text)
	warn("[F/A-18] " .. text)
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", { Title = "F/A-18", Text = text, Duration = 8 })
	end)
end

-- chaque script a son propre fil : si l'un echoue, l'autre s'ouvre quand meme
for _, name in ipairs(SCRIPTS) do
	task.spawn(function()
		local source, problem
		for attempt = 1, 3 do
			local ok, result = pcall(function() return game:HttpGet(BASE .. name) end)
			if ok and type(result) == "string" and #result > 1000 then source = result break end
			problem = ok and "reponse inattendue" or tostring(result)
			task.wait(attempt)
		end
		if not source then return notify(name .. " : telechargement impossible (" .. tostring(problem) .. ")") end
		local run, syntax = loadstring(source, name)
		if not run then return notify(name .. " : " .. tostring(syntax)) end
		local ok, err = pcall(run)
		if not ok then notify(name .. " : " .. tostring(err)) end
	end)
end
