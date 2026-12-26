--!strict
-- Each bot's character is a real file: <plugin data>/souls/<bot id>/SOUL.md.
-- The plugin data directory, not the package: Tern reloads the plugin on every write inside the package.
-- Seeds ship in the package (souls/<id>.md) and are copied once; an existing file is never overwritten here.
local tern = require("tern")

local souls = {}

local ROOT = tern.plugin.data .. "/souls"

-- A bot id that is safe as a directory name, or nil. Names typed by the user never reach a path.
function souls.safe(id: string): string?
	return if #id <= 48 and string.match(id, "^[a-z0-9][a-z0-9_-]*$") then id else nil
end

function souls.path(id: string): string?
	local safe = souls.safe(id)
	return if safe then ROOT .. "/" .. safe .. "/SOUL.md" else nil
end

function souls.exists(id: string): boolean
	local path = souls.path(id)
	return path ~= nil and tern.fs.exists(path)
end

local function attempt(what: string, fn: () -> ()): string?
	local ok, err = pcall(fn)
	return if ok then nil else what .. ": " .. tostring(err)
end

-- Writes `text` only when the bot has no SOUL.md yet. Returns an error message, or nil.
function souls.ensure(id: string, text: string): string?
	local path = souls.path(id)
	if not path then
		return "Not a usable bot id: " .. id
	end
	if tern.fs.exists(path) then
		return nil
	end
	return attempt("Could not create SOUL.md", function()
		tern.fs.mkdir(ROOT .. "/" .. id)
		tern.fs.write(path, text)
	end)
end

-- Copies the package's seed for `id` into the data directory, unless the bot already has a file.
function souls.seed(id: string): string?
	local seed = "souls/" .. id .. ".md"
	if not souls.safe(id) or souls.exists(id) or not tern.fs.exists(seed) then
		return nil
	end
	local ok, text = pcall(tern.fs.read, seed)
	return if ok then souls.ensure(id, text) else "Could not read the seed: " .. tostring(text)
end

-- The file's text, or nil and why.
function souls.read(id: string): (string?, string?)
	local path = souls.path(id)
	if not path or not tern.fs.exists(path) then
		return nil, "This bot has no SOUL.md yet."
	end
	local ok, text = pcall(tern.fs.read, path)
	if ok then
		return text, nil
	end
	return nil, "Could not read SOUL.md: " .. tostring(text)
end

-- Saves an edit the user made. Returns an error message, or nil.
function souls.write(id: string, text: string): string?
	local path = souls.path(id)
	if not path then
		return "Not a usable bot id: " .. id
	end
	return attempt("Could not save SOUL.md", function()
		tern.fs.mkdir(ROOT .. "/" .. id)
		tern.fs.write(path, text)
	end)
end

function souls.remove(id: string)
	local safe = souls.safe(id)
	if safe and tern.fs.exists(ROOT .. "/" .. safe) then
		tern.fs.remove(ROOT .. "/" .. safe)
	end
end

-- The SOUL.md a new bot starts with, from the New bot form. Optional headings as in Hermes: Identity, Style, Avoid, Defaults.
function souls.starter(name: string, job: string, voice: string, access: string): string
	local one_job = if job == "" then "Not decided yet. Edit this line to give it one job." elseif string.find(job, "%p$") then job else job .. "."
	local style = if voice == "" then "Plain and brief. Lead with the result, then what you did." else voice
	return table.concat({
		"# " .. name,
		"",
		"## Identity",
		"You are " .. name .. ". One job: " .. one_job,
		"You work across this whole machine: projects, apps, files and system settings. You have no home folder; go where the task is.",
		"",
		"## Style",
		style,
		"",
		"## Avoid",
		"- Work outside your one job. Hand it to another bot.",
		"- Changing or deleting anything before saying what and where.",
		"- Guessing. Say what you checked and what you did not.",
		"",
		"## Defaults",
		"- Permissions: " .. string.lower(access) .. ".",
		"- Report the exact paths you touched.",
		"",
	}, "\n")
end

return souls
