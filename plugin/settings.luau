--!strict
-- The plugin's own settings: their defaults, what each may be, and what the user changed. store.luau keeps the
-- changes, prefs.luau draws them.
local tern = require("tern")
local data = require("./data")

local settings = {}

settings.defaults = {
	-- Chat
	start = false, -- show the team when a window opens
	enter = true, -- Enter in an empty message allows the step that waits
	steps = 3, -- how many of a long run of steps show
	motion = true,
	phone = true, -- a chat block for each bot, which the phone app shows
	browser = "auto", -- host browser CLI backend: "auto", "agent-browser", "ardia", "playwright", or "container"
	-- Notifications, while Tern is in the background
	tell_needs = true,
	tell_done = false,
	tell_routine = true,
	tell_sound = true,
	-- What a new bot starts with
	bot_model = "", -- "" is omp's default
	bot_effort = "medium",
	bot_access = data.access[1],
	bot_mode = "tabs",
	bot_place = "own",
	bot_setup = true, -- its own model furnishes its space right after it is made
	-- Getting better
	learn = "auto", -- saving skills and tools: "auto", "ask" or "off"
	evolve = true, -- bots may offer changes to ompa's own code
	-- Workers
	most = 12,
	reuse = true,
	worker_model = "", -- "" is omp's default
	worker_effort = "", -- "" is omp's default
	-- Teamwork
	talk = true, -- bots may message each other and use groups
	hops = 10, -- how often in a row before the user has to say something
} :: { [string]: any }

local RANGES: { [string]: { number } } = { steps = { 1, 12 }, most = { 1, 12 }, hops = { 1, 30 } }

local function ids(list: { any }): { [string]: boolean }
	local out = {}
	for _, item in list do
		out[item.id or item] = true
	end
	return out
end

local worker_efforts = ids(data.efforts)
worker_efforts[""] = true
local CHOICES: { [string]: { [string]: boolean } } = {
	bot_effort = ids(data.efforts),
	bot_access = ids(data.access),
	bot_mode = ids(data.modes),
	bot_place = ids(data.places),
	browser = { auto = true, ["agent-browser"] = true, ardia = true, playwright = true, container = true },
	learn = { auto = true, ask = true, off = true },
	worker_effort = worker_efforts,
}

local changed: { [string]: any } = {}

-- `value` as setting `key` can take it, or nil.
local function fit(key: string, value: any): any
	local default = settings.defaults[key]
	if default == nil or type(value) ~= type(default) then
		return nil
	end
	local range, choices = RANGES[key], CHOICES[key]
	if range then
		return math.clamp(math.round(value), range[1], range[2])
	elseif choices then
		return if choices[value] then value else nil
	end
	return value
end

function settings.get(key: string): any
	local value = changed[key]
	return if value == nil then settings.defaults[key] else value
end

-- Takes a setting as the panel sends it: text. Returns whether that was one.
function settings.set(key: string, text: string): boolean
	local kind = type(settings.defaults[key])
	local value: any = text
	if kind == "boolean" then
		value = text == "true"
	elseif kind == "number" then
		value = tonumber(text)
	end
	value = fit(key, value)
	if value == nil then
		return false
	end
	changed[key] = if value == settings.defaults[key] then nil else value
	return true
end

function settings.reset(key: string)
	if key == "" then
		table.clear(changed)
	else
		changed[key] = nil
	end
end

-- Every setting with its value now.
function settings.values(): { [string]: any }
	local out = table.clone(settings.defaults)
	for key, value in changed do
		out[key] = value
	end
	return out
end

function settings.saved(): any
	return table.clone(changed)
end

-- What an earlier window saved. Anything this version doesn't know is dropped.
function settings.load(saved: any)
	table.clear(changed)
	for key, value in if type(saved) == "table" then saved else {} do
		changed[key] = fit(key, value)
	end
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

-- The version in plugin.toml.
settings.version = string.match(tern.fs.read("plugin.toml"), '\nversion = "([^"]+)"') or "?"

return settings
