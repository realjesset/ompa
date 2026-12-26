--!strict
-- Work a bot does on a schedule. omp has none that outlives its own process, so the clock is here, in Tern's daemon.
-- A Mac that was asleep or off at the time runs what it missed once, when it is back.
local tern = require("tern")

local routines = {}

local TICK_MS = 15000
local LEAST_EVERY = 5 -- minutes
local MOST = 50

-- When: every so many minutes, at a time on some days ("12345", Monday is 1), or once.
export type When = { every: number?, at: string?, days: string?, once: number? }
export type Routine = {
	id: string,
	bot: string,
	what: string,
	when: When,
	on: boolean,
	next: number?,
	due: boolean?, -- its time has come; it waits for the bot to be free
	last: string?, -- how the last run went, and when
	last_at: number?,
	tone: string?,
}

export type Hooks = {
	free: (bot: string) -> boolean, -- exists and rests
	run: (r: Routine) -> (),
	changed: () -> (),
}

routines.list = {} :: { Routine }
local made = 0
local hooks: Hooks

local DAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local EVERY_DAY, WEEKDAYS, WEEKEND = "1234567", "12345", "67"

-- `when` as it can be kept, or nil and why not.
function routines.check(when: any): (When?, string?)
	if type(when) ~= "table" then
		return nil, "Say when it should run."
	elseif type(when.every) == "number" then
		if when.every < LEAST_EVERY or when.every > 60 * 24 * 7 then
			return nil, "It can run every " .. LEAST_EVERY .. " minutes at most, and at least once a week."
		end
		return { every = math.floor(when.every) }, nil
	elseif type(when.once) == "number" then
		return { once = math.floor(when.once) }, nil
	elseif type(when.at) == "string" then
		local h, m = string.match(when.at, "^(%d%d?):(%d%d)$")
		local hour, minute = tonumber(h), tonumber(m)
		if not hour or not minute or hour > 23 or minute > 59 then
			return nil, "Give the time as 09:00."
		end
		local days = ""
		for d = 1, 7 do
			if when.days == nil or string.find(when.days, tostring(d), 1, true) then
				days ..= d
			end
		end
		if days == "" then
			return nil, "Pick at least one day."
		end
		return { at = string.format("%02d:%02d", hour, minute), days = days }, nil
	end
	return nil, "Say when it should run."
end

-- The first time after `now`, in the Mac's own time zone.
function routines.next(when: When, now: number): number?
	if when.every then
		return now + when.every * 60
	elseif when.once then
		return when.once
	end
	local h, m = string.match(when.at :: string, "^(%d+):(%d+)$")
	local today = os.date("*t", now) :: any
	for ahead = 0, 7 do
		-- Noon exists on every day, whatever the clocks do; it names the date, and the hour is set on that date.
		local noon = os.date("*t", os.time({ year = today.year, month = today.month, day = today.day, hour = 12 } :: any) + ahead * 86400) :: any
		local at = os.time({ year = noon.year, month = noon.month, day = noon.day, hour = tonumber(h), min = tonumber(m), sec = 0 } :: any)
		if at > now and string.find(when.days :: string, tostring((noon.wday + 5) % 7 + 1), 1, true) then
			return at
		end
	end
	return nil
end

local function clock(at: number): string
	local same = os.date("%Y-%m-%d", at) == os.date("%Y-%m-%d")
	return os.date(if same then "%H:%M" else "%a %H:%M", at) :: string
end

function routines.label(when: When): string
	if when.once then
		return "Once, " .. clock(when.once)
	elseif when.every then
		local n = when.every
		if n % 1440 == 0 then
			return if n == 1440 then "Every day" else "Every " .. n // 1440 .. " days"
		elseif n % 60 == 0 then
			return if n == 60 then "Every hour" else "Every " .. n // 60 .. " hours"
		end
		return "Every " .. n .. " min"
	end
	local days = when.days :: string
	local names = "Daily"
	if days == WEEKDAYS then
		names = "Weekdays"
	elseif days == WEEKEND then
		names = "Weekends"
	elseif days ~= EVERY_DAY then
		local list = {}
		for d in string.gmatch(days, "%d") do
			table.insert(list, DAYS[tonumber(d) :: number])
		end
		names = table.concat(list, ", ")
	end
	return names .. " " .. when.at :: string
end

function routines.find(id: string): Routine?
	for _, r in routines.list do
		if r.id == id then
			return r
		end
	end
	return nil
end

-- Adds a routine, or changes the one named `id`. Returns it, or nil and why not.
function routines.save(id: string?, bot: string, what: string, when: any): (Routine?, string?)
	what = string.match(what, "^%s*(.-)%s*$") or ""
	if what == "" then
		return nil, "Say what it should do."
	end
	local fine, why = routines.check(when)
	if not fine then
		return nil, why
	end
	local r = if id then routines.find(id) else nil
	if not r then
		if #routines.list >= MOST then
			return nil, "There are " .. MOST .. " routines already. Remove one first."
		end
		made += 1
		r = { id = "r" .. made, bot = bot, what = what, when = fine, on = true }
		table.insert(routines.list, r :: Routine)
	end
	local it = r :: Routine
	it.what, it.when, it.due = what, fine, nil
	it.next = routines.next(fine, os.time())
	hooks.changed()
	return it, nil
end

function routines.remove(id: string): boolean
	local r = routines.find(id)
	if r then
		table.remove(routines.list, table.find(routines.list, r) :: number)
		hooks.changed()
	end
	return r ~= nil
end

-- Pauses or resumes. What was missed while paused stays missed.
function routines.flip(id: string): boolean
	local r = routines.find(id)
	if r then
		r.on, r.due = not r.on, nil
		r.next = routines.next(r.when, os.time())
	end
	return r ~= nil
end

function routines.forget(bot: string)
	for k = #routines.list, 1, -1 do
		if routines.list[k].bot == bot then
			table.remove(routines.list, k)
		end
	end
end

local function start(r: Routine)
	r.due = nil
	r.last, r.last_at, r.tone = "Running", os.time(), "accent"
	if r.when.once then
		routines.remove(r.id)
	end
	hooks.run(r)
	hooks.changed()
end

-- Runs those whose time has come and whose bot rests; the others wait their turn.
function routines.tick()
	local now = os.time()
	for _, r in table.clone(routines.list) do
		if r.on and r.next and r.next <= now then
			r.due = true
			r.next = if r.when.once then nil else routines.next(r.when, now)
		end
		if r.due and hooks.free(r.bot) then
			start(r)
		end
	end
end

function routines.now(id: string): boolean
	local r = routines.find(id)
	if not r or r.last == "Running" then
		return false
	end
	if hooks.free(r.bot) then
		start(r)
	else
		r.due = true
	end
	return true
end

-- A run ended.
function routines.ended(r: Routine, how: string, tone: string)
	r.last, r.tone = how, tone
	hooks.changed()
end

-- For the panel.
function routines.rows(): { any }
	local out = tern.json.array()
	for _, r in routines.list do
		table.insert(out, {
			id = r.id, bot = r.bot, what = r.what, on = r.on, spec = r.when,
			when = routines.label(r.when),
			next = if r.due then "Waiting for its turn" elseif r.on and r.next then "Next " .. clock(r.next) else nil,
			last = if not r.last then "Never" elseif r.last == "Running" then r.last else r.last .. " · " .. clock(r.last_at :: number),
			tone = r.tone or "muted",
		})
	end
	return out
end

function routines.saved(): any
	return { made = made, list = tern.json.array(table.clone(routines.list)) }
end

function routines.load(saved: any)
	made = if saved then saved.made else 0
	routines.list = if saved then table.move(saved.list, 1, #saved.list, 1, {}) else {}
	for _, r in routines.list do
		if r.last == "Running" then
			r.last, r.tone = "Cut off", "error"
		end
	end
end

function routines.begin(h: Hooks)
	hooks = h
	local function again()
		tern.timer(TICK_MS, again)
		routines.tick()
	end
	tern.timer(TICK_MS, again)
end

-- The bot's own tools -----------------------------------------------------------------------------------------------

local TOOLS = {
	{
		name = "routine_add",
		description = "Schedule work for yourself: at a time on chosen days, every so many minutes, or once. Use it when the user wants something done regularly or later. You are woken with `task` each time, in this same conversation. The user approves it.",
		loadMode = "essential",
		parameters = {
			type = "object",
			properties = {
				task = { type = "string", description = "What to do each time, complete in itself: absolute paths, what to report, when to stay quiet" },
				at = { type = "string", description = "Local time as HH:MM, for daily or weekly work" },
				days = { type = "array", items = { type = "string", enum = { "mon", "tue", "wed", "thu", "fri", "sat", "sun" } }, description = "With `at`: the days; leave out for every day" },
				every_minutes = { type = "integer", minimum = LEAST_EVERY, description = "Instead of `at`: run again this many minutes after the last time" },
				in_minutes = { type = "integer", minimum = 1, description = "Instead of `at`: run once, this many minutes from now" },
			},
			required = { "task" },
			additionalProperties = false,
		},
	},
	{
		name = "routine_list",
		description = "List your routines: id, what, when, whether each is paused, and how its last run went.",
		loadMode = "essential",
		parameters = { type = "object", properties = {} :: any, additionalProperties = false },
	},
	{
		name = "routine_remove",
		description = "Delete one of your routines for good.",
		loadMode = "essential",
		parameters = { type = "object", properties = { id = { type = "string", description = "Its id from `routine_list`" } }, required = { "id" }, additionalProperties = false },
	},
}

function routines.tools(): { any }
	return TOOLS
end

routines.approval = { routine_add = "prompt", routine_remove = "prompt", routine_list = "allow" }

-- What a bot's `routine_add` asks for.
function routines.wanted(args: any): any
	if type(args.in_minutes) == "number" then
		return { once = os.time() + args.in_minutes * 60 }
	elseif type(args.every_minutes) == "number" then
		return { every = args.every_minutes }
	end
	local days: string? = nil
	if type(args.days) == "table" and #args.days > 0 then
		days = ""
		for k, name in DAYS do
			if table.find(args.days, string.lower(name)) then
				days = days :: string .. k
			end
		end
	end
	return { at = args.at, days = days }
end

-- Runs one of the tools for `bot`; nil when `name` is none of them.
function routines.call(name: string, bot: string, args: any): (string?, boolean?)
	if name == "routine_add" then
		local r, why = routines.save(nil, bot, tostring(args.task or ""), routines.wanted(args))
		if not r then
			return why, true
		end
		return "Saved as " .. r.id .. ": " .. routines.label(r.when) .. (if r.next then ", next " .. clock(r.next) else "")
			.. ". It runs while this Mac is awake; what it misses asleep runs once when it wakes."
	elseif name == "routine_list" then
		local out = tern.json.array()
		for _, row in routines.rows() do
			if row.bot == bot then
				table.insert(out, { id = row.id, what = row.what, when = row.when, paused = not row.on, next = row.next, last = row.last })
			end
		end
		return tern.json.encode(out)
	elseif name == "routine_remove" then
		local r = routines.find(tostring(args.id))
		if not r or r.bot ~= bot then
			return "You have no routine " .. tostring(args.id) .. ". Look with routine_list.", true
		end
		routines.remove(r.id)
		return r.id .. " is gone."
	end
	return nil
end

-- What a bot is told when a routine wakes it.
function routines.prompt(r: Routine): string
	return "Your routine " .. r.id .. " is due (" .. routines.label(r.when) .. "). The user set it up earlier and is probably not watching now.\n\n"
		.. r.what .. "\n\nDo it from start to finish, as far as you can without the user; ask only when you can't go on otherwise. "
		.. "End with the result in a line or two, the important part first: it may be read on a phone. If nothing is worth reporting, say so in one short line."
end

return routines
