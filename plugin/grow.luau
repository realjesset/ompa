--!strict
-- How the team gets better with use, in three steps, each kept through updates of ompa:
--   skills    notes on how something is done, <data>/skills/<name>.md: every bot sees their list
--   tools     small scripts the bots wrote for themselves, <data>/tools/<name>.json, run where the calling bot works
--   changes   to ompa's own code (bin/evolve.sh): made in the bot's space, shown to the user as a diff, tried in a Tern
--             without a window, and taken back by themselves when ompa does not start with them
-- The first two are data to ompa, so a new version can't break them: their format is `API`, and only ever added to.
local tern = require("tern")
local settings = require("./settings")
local place = require("./place")

local grow = {}

local API = 1
local DATA = tern.plugin.data
local SKILLS, TOOLS = DATA .. "/skills", DATA .. "/tools"
local EVOLVE = tern.plugin.dir .. "/bin/evolve.sh"
local TRIAL = tern.getenv("OMPA_TRIAL") ~= nil -- we are the copy being tried: hands off
local MOST_SKILL, MOST_ITEMS = 20000, 60
local MOST_DIFF = 14000 -- on the approval card
local POLL_MS = 700
local LOST_S = 240 -- an install that says nothing for this long was cut off

export type Hooks = {
	event: (id: string, kind: string, text: string) -> (), -- a line in a bot's chat
	tell: (id: string, text: string) -> (), -- wakes a bot
	first: () -> string, -- the bot that hears what concerns the whole team
	quiet: () -> boolean, -- nobody is working, so ompa may restart
	changed: () -> (),
	toast: (kind: string, title: string, text: string?) -> (),
}
local hooks: Hooks

local function slug(name: any): string
	local s = string.gsub(string.lower(if type(name) == "string" then name else ""), "[^a-z0-9]+", "-")
	s = string.gsub(s, "^%-+", "")
	return (string.gsub(string.sub(s, 1, 40), "%-+$", ""))
end
local function str(value: any): string
	return if type(value) == "string" then value else ""
end
local function line(value: any, most: number): string
	return string.sub((string.gsub(str(value), "%s+", " ")), 1, most)
end

-- What is learned -----------------------------------------------------------------------------------------------------

export type Item = { kind: "skill" | "tool", name: string, about: string, by: string?, tool: any?, text: string? }
local items: { [string]: Item } = {} -- [kind .. "/" .. name]

local function read_all()
	table.clear(items)
	for _, dir in { SKILLS, TOOLS } do
		for _, file in if tern.fs.exists(dir) then tern.fs.list(dir) else {} do
			local ok, text = pcall(tern.fs.read, dir .. "/" .. file)
			local name = string.match(file, "^([a-z0-9-]+)%.%w+$")
			if ok and name and dir == SKILLS then
				local about, by, body = string.match(text, "^%-%-%-\napi: %d+\nabout: ([^\n]*)\nby: ([^\n]*)\n%-%-%-\n(.*)$")
				-- A file the user wrote themselves needs no head.
				items["skill/" .. name] = { kind = "skill", name = name, about = about or line(text, 120), by = by, text = body or text }
			elseif ok and name then
				local fine, t = pcall(tern.json.decode, text)
				if fine and type(t) == "table" and type(t.script) == "string" and (tonumber(t.api) or 1) <= API then
					items["tool/" .. name] = { kind = "tool", name = name, about = line(t.about, 200), by = t.by, tool = t }
				end
			end
		end
	end
end

local function sorted(kind: string): { Item }
	local out = {}
	for _, item in items do
		if item.kind == kind then
			table.insert(out, item)
		end
	end
	table.sort(out, function(a, b)
		return a.name < b.name
	end)
	return out
end

local function usage(item: Item): string
	local names = {}
	for _, input in item.tool.input or {} do
		table.insert(names, input.name .. (if input.about and input.about ~= "" then " (" .. input.about .. ")" else ""))
	end
	return "- `" .. item.name .. "`: " .. item.about .. (if #names > 0 then ". Input: " .. table.concat(names, ", ") else "")
end

-- For a bot's instructions.
function grow.about(): string
	local out = { "## What the team has learned" }
	local skills, tools = sorted("skill"), sorted("tool")
	if #skills > 0 then
		table.insert(out, "Read the one that fits with `skill_read` before you start:")
		for _, item in skills do
			table.insert(out, "- `" .. item.name .. "`: " .. item.about)
		end
	end
	if #tools > 0 then
		table.insert(out, "Tools the team made; run them with `my_tool`:")
		for _, item in tools do
			table.insert(out, usage(item))
		end
	end
	if #out == 1 then
		table.insert(out, "Nothing yet.")
	end
	if settings.get("learn") ~= "off" then
		table.insert(out, (tern.fs.read("learn.md")))
	end
	return table.concat(out, "\n")
end

local function remove(kind: string, name: string): boolean
	local item = items[kind .. "/" .. name]
	if not item then
		return false
	end
	tern.fs.remove(if kind == "skill" then SKILLS .. "/" .. name .. ".md" else TOOLS .. "/" .. name .. ".json")
	items[kind .. "/" .. name] = nil
	return true
end

-- Changes to ompa ---------------------------------------------------------------------------------------------------

type Staged = { n: number, bot: string, files: { string }, diff: string, sick: string? }
local staged: Staged? = nil
local checks = 0
local checking = false
local changes: { any } = {} -- what the user has on top of the release: { id, date, title }
local linked = false

local function evolve(args: { string }, done: (out: string, err: string, status: number) -> ())
	local argv = { "/bin/bash", EVOLVE, args[1], DATA, tern.plugin.dir }
	table.move(args, 2, #args, #argv + 1, argv)
	tern.process.run(argv, { cwd = "/" }, function(r)
		done(r.stdout, r.stderr, r.status)
	end)
end

local function list_changes()
	tern.process.run({ "/bin/bash", EVOLVE, "list", DATA }, { cwd = "/" }, function(r)
		changes = {}
		for id, date, title in string.gmatch(r.stdout, "(%x+)\t([^\t\n]+)\t([^\n]*)") do
			table.insert(changes, { id = id, date = date, title = title })
		end
		hooks.changed()
	end)
end

-- What is being installed: { bot, title, what, since }. In the store, for ompa restarts in the middle.
local function pending(): any
	return tern.kv.get("change")
end

local function ended(out: string)
	local p = pending()
	tern.kv.set("change", nil)
	pcall(tern.fs.remove, DATA .. "/outcome")
	if not p then
		return
	end
	local what, why = string.match(out, "^(%a+)\t?([^\n]*)")
	local good = what == "ok"
	list_changes()
	if p.what == "apply" then
		if good then
			hooks.event(p.bot, "changed", "ompa has changed: " .. p.title)
			hooks.tell(p.bot, "Your change “" .. p.title .. "” is installed and ompa runs with it. Tell the user in a sentence what is new and how to use it, and that they can undo it in ompa's settings under Growing.")
		elseif what == "same" then
			hooks.tell(p.bot, "Nothing was installed: your copy is the same as what runs.")
		else
			hooks.event(p.bot, "failed", "Not changed: " .. p.title .. ". ompa is as it was")
			hooks.tell(p.bot, "Your change “" .. p.title .. "” is not installed, and ompa runs as before. "
				.. (if what == "trial" then "It did not work in the trial: " else "It was taken back: ") .. (why or "") .. "\n\nFind the cause in your copy, then `ompa_check` and `ompa_apply` again.")
		end
	elseif good then
		hooks.event(hooks.first(), "changed", p.title)
	else
		hooks.event(hooks.first(), "failed", "Not done: " .. p.title .. (if what == "clash" then ". A later change builds on it: undo that one first" else ". ompa is as it was"))
	end
end

local function watch()
	tern.timer(POLL_MS, function()
		local p = pending()
		if not p then
			return
		end
		local ok, out = pcall(tern.fs.read, DATA .. "/outcome")
		if ok then
			ended(out)
		elseif os.time() - (p.since or 0) > LOST_S then
			ended("back\tit was cut off")
		else
			watch()
		end
	end)
end

-- Restarts ompa, so it waits until no bot is at work.
local function install(what: string, bot: string, title: string, args: { string })
	tern.kv.set("change", { bot = bot, title = title, what = what, since = 0 })
	pcall(tern.fs.remove, DATA .. "/outcome")
	local function try()
		if not hooks.quiet() then
			tern.timer(POLL_MS, try)
			return
		end
		tern.kv.set("change", { bot = bot, title = title, what = what, since = os.time() })
		hooks.toast("info", "Changing ompa", "Your bots are back in a moment")
		evolve(args, function() end) -- answered in DATA/outcome
		watch()
	end
	try()
end

-- After every start: a new release was installed over the user's changes, or not.
local function sync()
	evolve({ "sync" }, function(out, err, status)
		if status ~= 0 then
			tern.log.warn("ompa: its changes could not be looked at: " .. err)
			return
		end
		local parts = string.split((string.gsub(out, "\n.*", "")), "\t")
		linked = parts[1] == "linked"
		list_changes()
		local v = parts[2]
		if parts[1] == "release" then
			hooks.event(hooks.first(), "changed", "ompa is now " .. v)
		elseif parts[1] == "merged" and tern.kv.get("stuck") ~= v then
			tern.kv.set("stuck", v) -- once: when it does not work out, the release stays
			install("settle", hooks.first(), "ompa is now " .. v .. ", with your " .. (if parts[3] == "1" then "change" else parts[3] .. " changes"), { "settle" })
		elseif parts[1] == "clash" and tern.kv.get("stuck") ~= v then
			tern.kv.set("stuck", v)
			hooks.event(hooks.first(), "failed", "ompa is now " .. v .. ". Your own changes to it don't fit yet and are kept aside: say “bring my changes back”")
		end
	end)
end

function grow.start(h: Hooks)
	hooks = h
	tern.fs.write(DATA .. "/alive", settings.version) -- bin/evolve.sh waits for this
	read_all()
	if TRIAL then
		return
	end
	local p = pending()
	if p and p.since == 0 then
		tern.kv.set("change", nil) -- never begun
	elseif p then
		watch()
		return -- it is at work on the very files
	end
	sync()
end

-- For the settings.
function grow.rows(): any
	local learned = tern.json.array()
	for _, kind in { "skill", "tool" } do
		for _, item in sorted(kind) do
			table.insert(learned, { kind = kind, name = item.name, about = item.about, by = item.by })
		end
	end
	return { learned = learned, changes = tern.json.array(table.clone(changes)), linked = linked, busy = pending() ~= nil }
end

function grow.forget(value: string): boolean
	local kind, name = string.match(value, "^(%a+)/([a-z0-9-]+)$")
	return kind ~= nil and remove(kind :: string, name :: string)
end

function grow.undo(id: string)
	for _, c in changes do
		if c.id == id and not pending() then
			install("undo", hooks.first(), "Undone: " .. c.title, { "undo", id })
		end
	end
end

function grow.reset()
	if not pending() then
		install("reset", hooks.first(), "ompa is back to the original " .. settings.version, { "reset" })
	end
end

-- Tools ---------------------------------------------------------------------------------------------------------------

local function tool(name: string, description: string, properties: any, required: { string }?): any
	return { name = name, description = description, loadMode = "essential",
		parameters = { type = "object", properties = properties, required = required, additionalProperties = false } }
end
local function text(description: string): any
	return { type = "string", description = description }
end

local READ = tool("skill_read", "Read a skill the team saved.", { name = text("Its name, as listed") }, { "name" })
local RUN = tool("my_tool", "Run a tool the team made. It runs where you work.", {
	name = text("Its name, as listed"),
	input = { type = "object", description = "A value for each of its inputs", additionalProperties = true },
}, { "name" })
local SAVE = tool("skill_save", "Save how something is done, for the whole team and for good: what worked, in which order, what to avoid, the user's preferences. Saving under a name that exists replaces it. Never secrets.", {
	name = text("Two to four words"),
	about = text("When to use it, in one line"),
	text = text("The skill, in Markdown: short, exact, complete in itself"),
}, { "name", "about", "text" })
local MAKE = tool("tool_save", "Save a bash script as a tool for the whole team, for something that comes up again. Try the script first. Saving under a name that exists replaces it. Never put secrets in it.", {
	name = text("Two to four words"),
	about = text("What it does, in one line"),
	input = { type = "array", description = "Its inputs. The script finds each in the variable IN_<NAME>, in capitals", items = {
		type = "object", properties = { name = text("Letters and digits"), about = text("What to give") }, required = { "name", "about" }, additionalProperties = false } },
	script = text("The bash script. It prints its result"),
}, { "name", "about", "script" })
local DROP = tool("learned_remove", "Remove a skill or tool that is wrong or no longer needed.", { kind = { type = "string", enum = { "skill", "tool" } }, name = text("Its name") }, { "kind", "name" })
local SOURCE = tool("ompa_source", "Put a copy of the code of ompa, the app you live in, in `~/ompa`, to change how it looks or works. Only when the user wants ompa itself changed. Read `~/ompa/CHANGING.md` first.", {})
local CHECK = tool("ompa_check", "Check your copy in `~/ompa` before you ask for it to be installed: what changed and whether it reads as code. Gives you the number `ompa_apply` wants.", {})
local APPLY = tool("ompa_apply", "Ask the user to install your changed copy of ompa. They see the difference. It is tried out first and taken back if ompa doesn't start with it.", {
	check = { type = "integer", description = "The number from `ompa_check`" },
	title = text("What is new, for the user: up to eight words"),
	why = text("What they get from it, in one or two plain sentences"),
}, { "check", "title", "why" })
local CHANGES = tool("ompa_changes", "The changes the user has made to ompa, as patches: also those that an update left aside.", {})

function grow.tools(bot: any): { any }
	local out = { READ, RUN }
	if settings.get("learn") ~= "off" then
		table.move({ SAVE, MAKE, DROP }, 1, 3, #out + 1, out)
	end
	if settings.get("evolve") and bot.access ~= "Read only" then
		table.insert(out, CHANGES)
		if bot.place ~= "mac" then
			table.move({ SOURCE, CHECK, APPLY }, 1, 3, #out + 1, out)
		end
	end
	return out
end

function grow.approval(bot: any): { [string]: string }
	local say = if settings.get("learn") == "ask" or bot.access == "Ask for everything" then "prompt" else "allow"
	return {
		skill_read = "allow", skill_save = say, tool_save = say, learned_remove = say,
		-- On the Mac itself a script asks as any other command does.
		my_tool = if bot.place == "mac" or bot.access == "Ask for everything" then "prompt" else "allow",
		ompa_source = "allow", ompa_check = "allow", ompa_changes = "allow", ompa_apply = "prompt",
	}
end

-- All of what a call does, for its approval card.
function grow.whole(name: string, args: any): string?
	if name == "ompa_apply" then
		local s = staged
		if not s or s.n ~= args.check then
			return "This is not what was checked last. Deny it."
		end
		return str(args.why) .. "\n\nChanges " .. table.concat(s.files, ", ") .. "\n\n"
			.. s.diff
	elseif name == "my_tool" then
		local item = items["tool/" .. slug(args.name)]
		local ok, input = pcall(tern.json.encode, args.input or {})
		return (if item then item.tool.script else "There is no such tool") .. "\n\nInput: " .. (if ok then input else "?")
	elseif name == "skill_save" then
		return str(args.about) .. "\n\n" .. str(args.text)
	elseif name == "tool_save" then
		return str(args.about) .. "\n\n" .. str(args.script)
	end
	return nil
end

local function full(): boolean
	local n = 0
	for _ in items do
		n += 1
	end
	return n >= MOST_ITEMS
end

local calls: { [string]: (id: string, bot: any, args: any, answer: place.Answer) -> (() -> ())? } = {
	skill_read = function(_, _, args, answer)
		local item = items["skill/" .. slug(args.name)]
		if item then
			answer(item.text or "")
		else
			answer("There is no skill of that name. " .. grow.about(), true)
		end
		return nil
	end,
	skill_save = function(id, bot, args, answer)
		local name, body = slug(args.name), str(args.text)
		if name == "" or body == "" or #body > MOST_SKILL then
			answer("It needs a name with letters or digits, and a text of up to " .. MOST_SKILL .. " bytes.", true)
			return nil
		elseif not items["skill/" .. name] and full() then
			answer("The team has " .. MOST_ITEMS .. " skills and tools, which is the most. Merge or remove some first.", true)
			return nil
		end
		local old = items["skill/" .. name] ~= nil
		tern.fs.mkdir(SKILLS)
		tern.fs.write(SKILLS .. "/" .. name .. ".md", "---\napi: " .. API .. "\nabout: " .. line(args.about, 200) .. "\nby: " .. bot.name .. "\n---\n" .. body)
		items["skill/" .. name] = { kind = "skill", name = name, about = line(args.about, 200), by = bot.name, text = body }
		hooks.event(id, "learned", (if old then "Learned more: " else "Learned: ") .. line(args.about, 120))
		answer("Saved as `" .. name .. "`. The others see it from their next start.")
		return nil
	end,
	tool_save = function(id, bot, args, answer)
		local name, script = slug(args.name), str(args.script)
		if name == "" or script == "" or #script > MOST_SKILL then
			answer("It needs a name with letters or digits, and a script of up to " .. MOST_SKILL .. " bytes.", true)
			return nil
		elseif not items["tool/" .. name] and full() then
			answer("The team has " .. MOST_ITEMS .. " skills and tools, which is the most. Merge or remove some first.", true)
			return nil
		end
		local input = tern.json.array()
		for _, one in if type(args.input) == "table" then args.input else {} do
			local key = if type(one) == "table" then string.match(str(one.name), "^%a[%w_]*$") else nil
			if not key then
				answer("Each input needs a name of letters and digits.", true)
				return nil
			end
			table.insert(input, { name = key, about = line(one.about, 120) })
		end
		local t = { api = API, about = line(args.about, 200), by = bot.name, input = input, script = script }
		tern.fs.mkdir(TOOLS)
		tern.fs.write(TOOLS .. "/" .. name .. ".json", tern.json.encode(t))
		items["tool/" .. name] = { kind = "tool", name = name, about = t.about, by = bot.name, tool = t }
		hooks.event(id, "learned", "Made a tool: " .. line(args.about, 120))
		answer("Saved. Run it with `my_tool` and the name `" .. name .. "`.")
		return nil
	end,
	learned_remove = function(_, _, args, answer)
		local gone = remove(str(args.kind), slug(args.name))
		answer(if gone then "Removed." else "There is none of that name.", not gone)
		return nil
	end,
	my_tool = function(id, bot, args, answer)
		local item = items["tool/" .. slug(args.name)]
		if not item then
			answer("There is no tool of that name. " .. grow.about(), true)
			return nil
		end
		local argv = { "env" }
		for _, input in item.tool.input or {} do
			local value = if type(args.input) == "table" then args.input[input.name] else nil
			table.insert(argv, "IN_" .. string.upper(input.name) .. "=" .. (if value == nil then "" elseif type(value) == "table" then tern.json.encode(value) else tostring(value)))
		end
		table.move({ "bash", "-c", "exec 2>&1\n" .. item.tool.script }, 1, 3, #argv + 1, argv)
		return place.exec(id, bot, "~", 600, argv, nil, function(status, out, err)
			out = if #out > 30000 then string.sub(out, 1, 30000) .. "\n[Cut here]" else out
			answer(out .. err .. (if status ~= 0 then "\n[Exit code " .. status .. ". If the tool is at fault, mend it with `tool_save`.]" else ""), status ~= 0)
		end)
	end,
	ompa_source = function(id, bot, _, answer)
		return place.run({ "/bin/bash", "-c", 'set -o pipefail; bash "$1" source "$2" "$3" | bash "$4" exec "$5" "$6" "~" 120 sh -c "rm -rf ompa && mkdir ompa && tar xf - -C ompa"', "sh",
			EVOLVE, DATA, tern.plugin.dir, tern.plugin.dir .. "/bin/place.sh", place.dir(id), id }, { env = place.env(bot) }, function(status, _, err)
			answer(if status == 0 then "It is in `~/ompa`, as it runs now. Read `~/ompa/CHANGING.md` first." else err, status ~= 0)
		end)
	end,
	ompa_check = function(id, bot, _, answer)
		if pending() or checking then
			answer("Another change is being checked or installed. Try again after it finishes.", true)
			return nil
		end
		checking = true
		checks += 1
		local n = checks
		staged = nil
		return place.run({ "/bin/bash", "-c", 'set -o pipefail; bash "$4" exec "$5" "$6" "~" 120 tar -C ompa --exclude .git -cf - . | bash "$1" stage "$2" "$3"', "sh",
			EVOLVE, DATA, tern.plugin.dir, tern.plugin.dir .. "/bin/place.sh", place.dir(id), id }, { env = place.env(bot) }, function(status, out, err)
			checking = false
			if status ~= 0 then
				answer(if err ~= "" then err else out, true)
				return
			end
			local files, sick = {}, {}
			for file in string.gmatch(out, "[^\n]+") do
				table.insert(files, file)
				local path = DATA .. "/staged/" .. file
				if string.find(file, "%.luau$") and tern.fs.exists(path) then
					-- Only read as code, never run: that waits for the user's yes.
					local chunk, why = loadstring(tern.fs.read(path), "=" .. file)
					if not chunk then
						table.insert(sick, tostring(why))
					end
				end
			end
			if #files == 0 then
				answer("Your copy is the same as what runs.", true)
			elseif #sick > 0 then
				answer("These don't read as Luau:\n" .. table.concat(sick, "\n"), true)
			else
				local diff = tern.fs.read(DATA .. "/staged.diff")
				if #diff > MOST_DIFF or string.find(diff, "\nGIT binary patch\n", 1, true) then
					answer("This change won't fit in a review card. Make a smaller text-only change so the user can see the full patch.", true)
					return
				end
				staged = { n = n, bot = id, files = files, diff = diff }
				answer("Check " .. n .. " is fine. Changed: " .. table.concat(files, ", ") .. ". Look the difference over yourself, then call `ompa_apply` with check " .. n .. ".")
			end
		end)
	end,
	ompa_apply = function(id, _, args, answer)
		local s = staged
		if not s or s.n ~= args.check or s.bot ~= id then
			answer("That is not the copy that was checked last. Call `ompa_check` again.", true)
			return nil
		elseif pending() then
			answer("Another change is being installed. Try again when it is done.", true)
			return nil
		end
		staged = nil
		install("apply", id, line(args.title, 80), { "apply", line(args.title, 80) })
		answer("The user agreed. It is tried and installed once every bot rests, and ompa restarts for it. End your turn now without a report; you are woken with what came of it.")
		return nil
	end,
	ompa_changes = function(_, _, _, answer)
		if #changes == 0 then
			answer("The user has not changed ompa.")
			return nil
		end
		local out, left = {}, #changes
		for k, c in changes do
			tern.process.run({ "/bin/bash", EVOLVE, "show", DATA, c.id }, { cwd = "/" }, function(r)
				out[k] = r.stdout
				left -= 1
				if left == 0 then
					answer(string.sub(table.concat(out, "\n\n"), 1, 60000))
				end
			end)
		end
		return nil
	end,
}

-- Runs a call to one of `grow.tools`. Returns whether it was one, and what stops it.
function grow.call(name: string, id: string, bot: any, args: any, answer: place.Answer): (boolean, (() -> ())?)
	local fn = calls[name]
	if not fn then
		return false, nil
	end
	if name == "ompa_source" or name == "ompa_check" or name == "ompa_apply" then
		if not settings.get("evolve") or bot.access == "Read only" or TRIAL then
			answer("Changes to ompa are unavailable.", true)
			return true, nil
		elseif bot.place == "mac" then
			answer("Move to a space of your own before changing ompa.", true)
			return true, nil
		end
	end
	return true, fn(id, bot, args, answer)
end

return grow
