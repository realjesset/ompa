--!strict
-- The engine's blocks (the omp half's src/ui/blocks.ts) as the messages the panel and the phone draw. Arguments of a
-- tool call are as the model wrote them, so nothing here trusts their types.
local tern = require("tern")
local tags = require("./tags")
local thumbs = require("./thumbs")

local blocks = {}

local MOST_STEPS = 100 -- of one message: they are drawn and sent together

export type Cast = {
	id: string, -- the chat
	name: string,
	group: boolean,
	member: (name: string) -> string?, -- the bot of that name
	tagged: (tag: string) -> string?, -- the bot or group a tag calls
	name_of: (id: string) -> string,
	pane: (title: string) -> number?, -- the tab of this bot's worker of that name
	arrived: () -> (), -- a picture is ready: read the block again
}

local function one_line(text: string, most: number): string
	local line = string.gsub(text, "%s+", " ")
	line = string.match(line, "^ ?(.-) ?$") or ""
	if #line <= most then
		return line
	end
	-- Not within a character.
	while most > 0 and bit32.band(string.byte(line, most + 1), 0xC0) == 0x80 do
		most -= 1
	end
	return string.sub(line, 1, most) .. "…"
end
blocks.one_line = one_line

local function str(value: any): string
	return if type(value) == "string" then value else ""
end

function blocks.clock(ms: number): string
	return os.date("%H:%M", ms // 1000) :: string
end

function blocks.day(ms: number): string
	return os.date("%Y-%m-%d", ms // 1000) :: string
end

-- A secret as people see it: a lock and its name, or a lock alone for one kept without a name.
function blocks.locked(text: string): string
	if not string.find(text, "@s:", 1, true) then
		return text
	end
	return (string.gsub(text, "@s:([a-z0-9][a-z0-9%._%-]*)", function(id)
		local tail = string.match(id, "[%._%-]*$") or ""
		local name = string.sub(id, 1, #id - #tail)
		return "🔒 " .. (if string.match(name, "^e%-[a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9][a-z0-9]$") then "secret" else name) .. tail
	end))
end

-- Steps -------------------------------------------------------------------------------------------------------------

local function names(list: any, key: string): string
	local out = {}
	for _, item in if type(list) == "table" then list else {} do
		table.insert(out, if type(item) == "table" then str(item[key]) else str(item))
	end
	return table.concat(out, ", ")
end

-- Tools that read better in our words than by omp's `i`: { title, the argument they are about }.
local TITLES: { [string]: { string } } = {
	workers = { "Look at sessions" },
	worker_read = { "Read session", "id" },
	worker_reply = { "Reply to worker", "id" },
	worker_done = { "Finish with worker", "id" },
	bots = { "Look at the team" },
	group_create = { "Open a group", "name" },
	folder_open = { "Open a folder", "path" },
	deliver = { "Put on your computer", "to" },
	space_setup = { "Set up its space" },
	space_move = { "Work somewhere else" },
	skill_read = { "Look up a skill", "name" },
	skill_save = { "Remember how", "about" },
	tool_save = { "Make a tool", "about" },
	my_tool = { "Run its tool", "name" },
	learned_remove = { "Forget", "name" },
	routine_add = { "Add a routine", "name" },
	routine_list = { "Look at routines" },
	routine_remove = { "Remove a routine" },
	ask = { "Ask you" },
}
-- What a yes to these changes stays that way, so their cards don't say “once”.
local LASTING: { [string]: boolean } = { folder_open = true, space_move = true, skill_save = true, tool_save = true, bot_create = true, group_create = true, routine_add = true }
local ABOUT = { { "path", "path" }, { "pattern", "text" }, { "query", "text" }, { "url", "text" }, { "target", "text" }, { "name", "text" }, { "action", "text" } }
local STATES: { [string]: string } = { running = "running", done = "done", error = "error", stopped = "cancelled" }

-- How a tool call reads as a row: its title, what it acts on, and that thing's kind.
local function describe(name: string, args: any): any
	local t: any = { name = name, title = "", target = "", targetKind = "text", lasting = LASTING[name] }
	local own = TITLES[name]
	if own then
		t.title, t.target = own[1], if own[2] then str(args[own[2]]) else ""
	elseif name == "worker_start" then
		local n = if type(args.tasks) == "table" then #args.tasks else 1
		t.title, t.target = if n == 1 then "Start worker" else "Start " .. n .. " workers", names(args.tasks, "title")
	elseif name == "bot_create" then
		t.title, t.target = "Add bots", names(args.bots, "name")
	elseif name == "task" then
		local n = if type(args.tasks) == "table" then #args.tasks else 1
		t.title, t.target = if n == 1 then "Start helper" else "Start " .. n .. " helpers", if n == 1 and type(args.tasks) ~= "table" then str(args.name) else names(args.tasks, "name")
	else
		local label = string.gsub(string.gsub(name, "^mcp__", ""), "_", " ")
		t.title = if str(args.i) ~= "" then args.i else string.upper(string.sub(label, 1, 1)) .. string.sub(label, 2)
		if type(args.command) == "string" then
			t.target, t.targetKind = args.command, "command"
		elseif type(args.input) == "string" then
			t.target, t.targetKind = string.match(args.input, "@@:open ([^\n]+)") or "", "path"
		else
			for _, about in ABOUT do
				if str(args[about[1]]) ~= "" then
					t.target, t.targetKind = args[about[1]], about[2]
					break
				end
			end
		end
	end
	t.title, t.target = one_line(t.title, 48), one_line(blocks.locked(t.target), 300)
	return t
end

-- The steps of a block, as the message `m` has them. `call` is what an approval names its step by.
local function take_steps(cast: Cast, m: any, steps: { any })
	if #steps == 0 then
		return
	end
	local from = math.max(1, #steps - MOST_STEPS + 1)
	m.skipped = if from > 1 then from - 1 else nil
	m.tools = {}
	for k = from, #steps do
		local s = steps[k]
		local t = describe(s.name, if type(s.args) == "table" then s.args else {})
		t.call, t.status = s.id, STATES[s.state] or "done"
		t.images = thumbs.of(s.pictures, cast.arrived)
		table.insert(m.tools, t)
	end
end

-- Messages ----------------------------------------------------------------------------------------------------------

local function mail(cast: Cast, m: any, about: any)
	local text = blocks.locked(about.text)
	if about.kind == "routine" then
		m.event, m.text = "routine", "Routine: " .. about.name
	elseif about.kind == "resume" then
		m.event, m.text = "resume", text
	elseif about.kind == "news" then
		m.event, m.text, m.pane = "news", text, cast.pane(about.name)
	else
		m.event = "mail"
		m.text, m.ask, m.state = "", text, "plain"
		if about.kind == "room" then
			m.a, m.b, m.room, m.aid, m.bid = about.name, cast.name, cast.tagged(tags.of(about.name)), nil, cast.id
			m.group = true
		elseif about.kind == "answer" then
			m.a, m.b, m.aid, m.bid = cast.name, about.name, cast.id, cast.member(about.name)
			m.ask, m.text, m.answer = "", text, true
			m.state = if about.failed then "failed" else "done"
		else
			m.a, m.b, m.aid, m.bid = about.name, cast.name, cast.member(about.name), cast.id
		end
	end
end

-- Block `b` as a message. Its time and day are missing when the block doesn't say.
function blocks.message(cast: Cast, b: any): any
	local m: any = { from = cast.id, text = "" }
	if b.at and b.at > 0 then
		m.time, m.day = blocks.clock(b.at), blocks.day(b.at)
	end
	if b.kind == "user" then
		m.from, m.text = "you", blocks.locked(b.text)
		m.images = thumbs.of(b.pictures, cast.arrived)
	elseif b.kind == "say" then
		m.text = blocks.locked(b.text)
		m.open = if b.live then true else nil
		if cast.group then
			m.from, m.by = cast.member(b.by) or "gone " .. b.by, b.by
		end
	elseif b.kind == "steps" then
		take_steps(cast, m, b.steps)
	elseif b.kind == "mail" then
		mail(cast, m, b.mail)
		take_steps(cast, m, b.steps)
	elseif b.kind == "sent" then
		local to = cast.tagged(tags.of(b.to))
		m.event, m.ask, m.state = "mail", blocks.locked(b.text), if b.failed then "unsent" else "plain"
		m.a, m.b, m.aid, m.bid = cast.name, if to then cast.name_of(to) else b.to, cast.id, to
	elseif b.kind == "error" then
		m.text = "**That request failed.** " .. b.text
	else
		m.event, m.text = "note", b.text
	end
	return m
end

return blocks
