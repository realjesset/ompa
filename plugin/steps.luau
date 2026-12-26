--!strict
-- How a bot's tool calls read in the chat: a row's title and target, and all of what a call would do for its approval
-- card. Arguments arrive as the model wrote them, before omp checks them, so nothing here trusts their types.
local routines = require("./routines")
local settings = require("./settings")

local steps = {}

function steps.one_line(text: string, most: number): string
	local line = string.gsub(text, "%s+", " ")
	line = string.gsub(line, "%*%*", "")
	line = string.gsub(line, "`", "")
	line = string.gsub(line, "%[(Image #%d+)%]", "%1")
	if #line <= most then
		return line
	end
	-- Not within a character.
	while most > 0 and bit32.band(string.byte(line, most + 1), 0xC0) == 0x80 do
		most -= 1
	end
	return string.sub(line, 1, most) .. "…"
end
local one_line = steps.one_line

local function str(value: any): string
	return if type(value) == "string" then value else ""
end

-- The tables in the list `value`.
local function tables(value: any): { any }
	local out = {}
	if type(value) == "table" then
		for _, item in value do
			if type(item) == "table" then
				table.insert(out, item)
			end
		end
	end
	return out
end

local function worker_title(bot: any, args: any): string
	for _, row in bot.crew.rows() do
		if row.id == args.id or (args.pane and row.pane == args.pane) then
			return row.title
		end
	end
	return if args.pane then "Block " .. tostring(args.pane) else str(args.id)
end

-- The helpers a `task` call starts: itself, or each of its `tasks`.
local function helpers(args: any): { any }
	return if type(args.tasks) == "table" then tables(args.tasks) else { args }
end

-- When a routine the bot asks for would run.
function steps.when(args: any): string
	local when = routines.check(routines.wanted(args))
	return if when then routines.label(when) else "No valid time"
end

local REPLY_TITLES: { [string]: string } = { answer = "Answer worker", correction = "Correct worker", next = "Give next task" }

-- The title and target of a call to one of workers.luau's tools or to omp's `task`; nil for any other tool.
local function describe_work(bot: any, name: string, args: any): (string?, string)
	if name == "worker_start" then
		local jobs = tables(args.tasks)
		local titles = {}
		for _, job in jobs do
			table.insert(titles, str(job.title))
		end
		local title = if #jobs ~= 1 then "Start " .. #jobs .. " workers" elseif jobs[1].use then "Hand to session" else "Start worker"
		return title, table.concat(titles, ", ")
	elseif name == "workers" then
		return "Look at sessions", ""
	elseif name == "worker_read" then
		return "Read session", worker_title(bot, args)
	elseif name == "worker_reply" then
		return REPLY_TITLES[str(args.kind)] or "Reply to worker", worker_title(bot, args)
	elseif name == "worker_done" then
		return "Finish with worker", worker_title(bot, args)
	elseif name == "ask_user" then
		return "Ask you", str(args.question)
	elseif name == "bots" then
		return "Look at the team", ""
	elseif name == "bot_message" then
		return "Message", str(args.to)
	elseif name == "group_post" then
		return "Write in group", str(args.group)
	elseif name == "bot_create" then
		local names = {}
		for _, b in tables(args.bots) do
			table.insert(names, str(b.name))
		end
		return if #names == 1 then "Add a bot" else "Add " .. #names .. " bots", table.concat(names, ", ")
	elseif name == "group_create" then
		return "Open a group", str(args.name)
	elseif name == "routine_add" then
		return "Add routine", steps.when(args)
	elseif name == "routine_list" then
		return "Look at routines", ""
	elseif name == "routine_remove" then
		return "Remove routine", str(args.id)
	elseif name == "task" then
		local names = {}
		for _, helper in helpers(args) do
			table.insert(names, if str(helper.name) ~= "" then helper.name else one_line(str(helper.task), 60))
		end
		return if #names == 1 then "Start helper" else "Start " .. #names .. " helpers", table.concat(names, ", ")
	end
	return nil, ""
end

-- The tasks a call hands out, or the bots it adds, for a card that lists them: one approval covers them all.
function steps.jobs(name: string, args: any): { any }?
	if name == "bot_create" then
		local out = {}
		for _, b in tables(args.bots) do
			local access = str(b.access)
			table.insert(out, { title = str(b.name), task = str(b.job) .. "\n" .. str(b.voice), where = string.lower(if access == "" then settings.get("bot_access") else access) })
		end
		return out
	elseif name ~= "worker_start" then
		return nil
	end
	local out = {}
	for _, job in tables(args.tasks) do
		table.insert(out, { title = str(job.title), task = str(job.task),
			where = str(job.cwd) .. (if job.use then " · open session, block " .. tostring(job.use) else " · new tab") })
	end
	return out
end

-- All of what a call would do, for its approval card; omp's wording shortens it or leaves it out.
function steps.whole(bot: any, name: string, args: any): string?
	if name == "worker_reply" then
		return "To " .. worker_title(bot, args) .. "\n\n" .. str(args.text)
	elseif name == "worker_done" then
		return worker_title(bot, args) .. ": " .. str(args.result) .. (if args.close then ", close its tab" else "")
			.. "\n\n" .. str(args.summary) .. "\n\n" .. str(args.proof)
	elseif name == "routine_add" then
		return steps.when(args) .. "\n\n" .. str(args.task)
	elseif name == "bot_message" then
		return "To " .. str(args.to) .. "\n\n" .. str(args.text)
	elseif name == "group_post" then
		return "In " .. str(args.group) .. "\n\n" .. str(args.text)
	elseif name == "group_create" then
		local members = {}
		for _, tag in if type(args.members) == "table" then args.members else {} do
			table.insert(members, str(tag))
		end
		return "With " .. table.concat(members, ", ") .. "\nFor: " .. str(args.topic) .. "\n\n" .. str(args.message)
	elseif name == "task" then
		local out = { "Inside the bot, no tab" }
		if str(args.context) ~= "" then
			table.insert(out, args.context)
		end
		for _, helper in helpers(args) do
			local who = "Helper"
			for _, part in { str(helper.name), str(helper.agent), str(helper.model) } do
				if part ~= "" then
					who ..= " · " .. part
				end
			end
			table.insert(out, who)
			for _, step in if type(helper.steps) == "table" then helper.steps else { helper.task } do
				table.insert(out, str(step))
			end
			if str(helper.solutionSpace) ~= "" then
				table.insert(out, helper.solutionSpace)
			end
		end
		return table.concat(out, "\n\n")
	end
	return if type(args.command) == "string" then args.command else nil
end

-- How a tool call reads as a row: its title, what it acts on, and that thing's kind.
function steps.describe(bot: any, name: string, args: any): any
	local own, on = describe_work(bot, name, args)
	if own then
		return { name = name, title = own, target = one_line(on, 300), targetKind = "text", status = "running" }
	end
	local target, kind = "", "path"
	if type(args.command) == "string" then
		target, kind = args.command, "command"
	elseif type(args.path) == "string" then
		target = args.path
	elseif type(args.input) == "string" then
		target = string.match(args.input, "@@:open ([^\n]+)") or ""
	elseif type(args.pattern or args.query) == "string" then
		target, kind = args.pattern or args.query, "text"
	end
	local title = if type(args.i) == "string" and args.i ~= "" then args.i else string.upper(string.sub(name, 1, 1)) .. string.gsub(string.sub(name, 2), "_", " ")
	return { name = name, title = one_line(title, 48), target = one_line(target, 300), targetKind = kind, status = "running" }
end

return steps
