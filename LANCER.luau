-- Ouvre la fenetre du F/A-18 : construction et pilotage dans un seul panneau.
-- loadstring(game:HttpGet("https://raw.githubusercontent.com/Lenox31/F-A-18/main/LANCER.luau"))()
local BASE = "https://raw.githubusercontent.com/Lenox31/F-A-18/main/"
local SCRIPTS = { "AVION_PANEL.luau", "AUTOBUILD.luau" }          -- dans cet ordre : AUTOBUILD s'installe dans la fenetre d'AVION_PANEL

if not game:IsLoaded() then game.Loaded:Wait() end

local function notify(text)
	warn("[F/A-18] " .. text)
	pcall(function()
		game:GetService("StarterGui"):SetCore("SendNotification", { Title = "F/A-18", Text = text, Duration = 8 })
	end)
end

-- un seul telechargement a la fois : deux HttpGet simultanes se perdent ou font planter MacSploit
local function download(name)
	local problem
	for attempt = 1, 3 do
		local ok, text = pcall(function() return game:HttpGet(BASE .. name) end)
		if ok and type(text) == "string" and #text > 1000 then return text end
		problem = ok and "unexpected answer" or tostring(text)
		task.wait(attempt)
	end
	return nil, "download failed (" .. tostring(problem) .. ")"
end
local loaded = {}
for i, name in ipairs(SCRIPTS) do
	local source, problem = download(name)
	loaded[i] = { source = source, problem = problem }
	task.wait(0.1)
end
for i, name in ipairs(SCRIPTS) do          -- si l'un echoue, l'autre s'ouvre quand meme
	local problem = loaded[i].problem
	if not problem then
		local run, syntax = loadstring(loaded[i].source, name)
		if run then
			local ok, err = pcall(run)
			problem = not ok and tostring(err) or nil
		else
			problem = tostring(syntax)
		end
	end
	if problem then notify(name .. ": " .. problem) end
	task.wait(0.1)
end
