--!strict
-- The settings. Those of the whole team are the engine's, and the same on every screen; what only Tern has is kept
-- here. prefs.luau draws both.
local tern = require("tern")
local data = require("./data")
local engine = require("./engine")

local settings = {}

local OWN: { [string]: any } = {
	-- Chat
	start = false, -- show the team when a window opens
	enter = true, -- Enter in an empty message allows the step that waits
	motion = true,
	phone = true, -- a chat block for each bot, which the phone app shows
	-- Notifications, while Tern is in the background
	tell_needs = true,
	tell_done = false,
	tell_routine = true,
	tell_sound = true,
	-- Workers
	most = 12,
	reuse = true,
	worker_model = "", -- "" is omp's default
	worker_effort = "",
}
-- The engine's own defaults (the omp half's src/engine/settings.ts), to show what was changed.
local SHARED: { [string]: any } = {
	steps = 3, talk = true, hops = 10, learn = "auto", browser = "auto", login = false,
	bot_model = "", bot_effort = "", bot_access = "ask", bot_place = "space",
}

settings.defaults = table.clone(OWN)
for key, value in SHARED do
	settings.defaults[key] = value
end

local changed: { [string]: any } = tern.kv.get("settings") or {}
local shared: { [string]: any } = table.clone(SHARED)

-- `value` as setting `key` of this half can take it, or nil.
local function fit(key: string, value: any): any
	if OWN[key] == nil or type(value) ~= type(OWN[key]) then
		return nil
	elseif key == "most" then
		return math.clamp(math.round(value), 1, 12)
	elseif key == "worker_effort" and value ~= "" and data.effort(value) == value then
		return nil
	end
	return value
end

local function keep(key: string, value: any)
	changed[key] = if value == OWN[key] then nil else value
end

function settings.get(key: string): any
	if OWN[key] == nil then
		return shared[key]
	end
	local value = changed[key]
	return if value == nil then OWN[key] else value
end

-- The team's settings, as the engine has them now.
function settings.take(now: { [string]: any })
	shared = now
end

local function tell(change: any, failed: (why: string) -> ())
	engine.ask("settings", change, function(_, err)
		if err then
			failed(err)
		end
	end)
end

-- Takes a setting as the panel sends it: text. Returns whether it shows at once.
function settings.set(key: string, text: string, failed: (why: string) -> ()): boolean
	local kind = type(settings.defaults[key])
	local value: any = text
	if kind == "boolean" then
		value = text == "true"
	elseif kind == "number" then
		value = tonumber(text)
	end
	if SHARED[key] ~= nil then
		if value ~= nil then
			tell({ [key] = value }, failed)
		end
		return false
	end
	value = fit(key, value)
	if value == nil then
		return false
	end
	keep(key, value)
	tern.kv.set("settings", changed)
	return true
end

-- Setting `key` back to its default, or all of them.
function settings.reset(key: string, failed: (why: string) -> ())
	if key == "" then
		changed = {}
		local all = {}
		for name in SHARED do
			all[name] = tern.json.null
		end
		tell(all, failed)
	elseif SHARED[key] ~= nil then
		tell({ [key] = tern.json.null }, failed)
		return
	else
		changed[key] = nil
	end
	tern.kv.set("settings", changed)
end

-- What ompa 0.5 had saved, where the user has not chosen anew. What this half doesn't know is the engine's or gone.
function settings.import(saved: { [string]: any })
	for key, value in saved do
		local fine = fit(key, value)
		if fine ~= nil and changed[key] == nil then
			keep(key, fine)
		end
	end
	tern.kv.set("settings", changed)
end

-- Every setting with its value now.
function settings.values(): { [string]: any }
	local out = table.clone(OWN)
	for key, value in changed do
		out[key] = value
	end
	for key, value in shared do
		out[key] = value
	end
	return out
end

-- omp's flags for a worker.
function settings.worker_flags(): { string }
	local out = {}
	if settings.get("worker_model") ~= "" then
		table.insert(out, "--model")
		table.insert(out, settings.get("worker_model"))
	end
	if settings.get("worker_effort") ~= "" then
		table.insert(out, "--thinking")
		table.insert(out, settings.get("worker_effort"))
	end
	return out
end

return settings
