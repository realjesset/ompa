--!strict
-- Each bot's chat as an ordinary Tern block, in a session named "ompa". Blocks live in Tern's daemon, so the phone app,
-- iPads and other Macs show them, with Tern's own notifications and its Allow and Deny. window.luau opens them and
-- keeps them out of the way on the desktop, where the Bots panel is. A block draws the end of the chat and holds only
-- what is being typed in it.
local tern = require("tern")
local ui = tern.ui

local phone = {}

local DRAW_MS = 200
local SHOWN, MORE = 30, 40 -- messages drawn, and how many more each time you ask

export type Hooks = {
	bot: (id: string) -> any, -- nil while the team loads, false when there is no such bot
	send: (id: string, text: string) -> (),
	answer: (id: string, allowed: boolean, at: string?) -> (),
	reply: (id: string, question: string, text: string) -> (),
	stop: (id: string) -> (),
	older: (id: string, from: number, done: () -> ()) -> (), -- brings messages from `from` on into memory
	stuck: (id: string) -> { any }, -- members of a group that wait for the user in their own chat
	enter: () -> boolean, -- Enter in an empty message allows the step that waits
}

type Block = { id: string, cx: any, draft: string, caret: number, shown: number, said: string, sent: { [any]: string }, fetching: boolean? }

local hooks: Hooks
local blocks: { [number]: Block } = {} -- [pane]

-- Text --------------------------------------------------------------------------------------------------------------
-- Tern counts in UTF-16 units, Lua in bytes: `caret` is in bytes.

local function units(s: string): number
	local n = 0
	for _, c in utf8.codes(s) do
		n += if c > 0xFFFF then 2 else 1
	end
	return n
end

-- The byte offset of unit `at`.
local function bytes(s: string, at: number): number
	local n = 0
	for p, c in utf8.codes(s) do
		if n >= at then
			return p - 1
		end
		n += if c > 0xFFFF then 2 else 1
	end
	return #s
end

local function insert(b: Block, text: string)
	b.draft = string.sub(b.draft, 1, b.caret) .. text .. string.sub(b.draft, b.caret + 1)
	b.caret += #text
end

-- Where the character before or after the caret ends.
local function before(b: Block): number
	return if b.caret == 0 then 0 else (utf8.offset(b.draft, -1, b.caret + 1) or 1) - 1
end

local function after(b: Block): number
	return if b.caret >= #b.draft then #b.draft else (utf8.offset(b.draft, 2, b.caret + 1) or #b.draft + 1) - 1
end

-- Drawing -----------------------------------------------------------------------------------------------------------

-- Tern picks a tool's icon by its name, and knows omp's tools only.
local LIKE: { [string]: string } = { workers = "bash", worker_start = "bash", worker_read = "read", worker_reply = "edit", worker_done = "todo",
	ask_user = "task", bots = "read", bot_create = "task", group_create = "task", bot_message = "edit", group_post = "edit", routine_add = "todo", routine_list = "todo", routine_remove = "todo" }

local function tool(i: number, j: number, t: any): any
	local asks = t.status == "ask"
	local body = {}
	local jobs = t.jobs or {}
	for k, job in if asks then jobs else {} do
		table.insert(body, ui.node("md", { key = "job" .. k, text = "**" .. k .. ". " .. job.title .. "** · " .. job.where .. "\n\n" .. job.task }))
	end
	if asks and t.detail then
		table.insert(body, ui.node("code", { key = "all", text = t.detail }))
	end
	return ui.node("tool", {
		key = "t" .. i .. "-" .. j, name = LIKE[t.name] or t.name, title = t.title, target = t.target, targetKind = t.targetKind, status = t.status, took = t.took,
		frame = if asks then "card" else "inline", approved = t.approved, note = t.note,
		ask = if asks then { allow = if #jobs > 1 then "Allow all " .. #jobs elseif t.lasting then "Allow" else "Allow once", always = false } else nil,
	}, body)
end

local function question(q: any): { any }
	if q.status ~= "open" then
		return { ui.node("md", { key = "q", text = q.text .. "\n\n**" .. (if q.status == "chat" then "Answered in chat" else q.answer or "") .. "**" }) }
	end
	local options = {}
	for k, option in q.options do
		table.insert(options, ui.node("button", { key = "o" .. k, text = option, variant = if option == q.recommend then "primary" else "default",
			actions = { click = "pick:" .. q.id .. ":" .. k } }))
	end
	return {
		ui.node("md", { key = "q", text = "**" .. q.text .. "**\n\n" .. q.why }),
		ui.node("row", { key = "opts", gap = "sm", wrap = true }, options),
	}
end

local function picture(b: Block, m: any, k: number): any
	local image = m.images[k]
	-- Tern keeps the bytes under their hash, so sending them once a block is enough.
	b.sent[image] = b.sent[image] or b.cx:blob(tern.base64.decode(image.thumb), "image/jpeg")
	return ui.node("image", { key = "i" .. k, blob = b.sent[image], alt = image.name, w = image.w, h = image.h, max = { h = "8lines" } })
end

-- `follows`: the message before it is the same author's, in the same minute.
-- What bots said to each other: a card to unfold. A step in it that waits for you shows under it.
local function mail(i: number, m: any): any
	local body = {}
	if m.ask ~= "" then
		table.insert(body, ui.node("md", { key = "ask", text = "**" .. m.a .. "**\n\n" .. m.ask }))
	end
	table.insert(body, ui.node("md", { key = "answer", text = "**" .. m.b .. "**\n\n" .. (if m.text ~= "" then m.text elseif m.state == "failed" then "No answer" else "No answer yet") }))
	local title = if m.room then m.b .. (if m.state == "working" then " is at work in " else " worked in ") .. m.a else m.a .. " messaged " .. m.b
	local out = { ui.node("card", { key = "card", icon = "message", head = title, collapsible = true, collapsed = true }, body) }
	for j, t in m.tools or {} do
		if t.status == "ask" then
			table.insert(out, tool(i, j, t))
		end
	end
	return ui.node("col", { key = "m" .. i, chatPart = "note", gap = "sm" }, out)
end

local function message(b: Block, bot: any, i: number, m: any, follows: boolean): any
	if m.event == "mail" then
		return mail(i, m)
	elseif m.event then
		return ui.node("text", { key = "m" .. i, chatPart = "note", spans = { ui.span(m.text, "muted") } })
	elseif m.from == "you" then
		local body = {}
		for k in m.images or {} do
			table.insert(body, picture(b, m, k))
		end
		if m.text ~= "" then
			table.insert(body, ui.node("md", { key = "text", text = m.text }))
		end
		return ui.node("message", { key = "m" .. i, chatPart = "prompt", side = "end", author = "You", time = m.time, continued = follows }, body)
	end
	local body = {}
	if m.text ~= "" then
		table.insert(body, ui.node("md", { key = "text", text = m.text }))
	end
	for _, node in if m.question then question(m.question) else {} do
		table.insert(body, node)
	end
	for j, t in m.tools or {} do
		table.insert(body, tool(i, j, t))
	end
	return ui.node("message", { key = "m" .. i, chatPart = "reply", author = m.by or bot.name, time = m.time, continued = follows }, body)
end

local function view(b: Block): any
	local bot = hooks.bot(b.id)
	if not bot then
		return { main = ui.col({ ui.node("spinner", { label = "Loading" }) }) }
	end
	local rows = {}
	local from = math.max(bot.first, bot.n - b.shown + 1)
	if from > 1 then
		table.insert(rows, ui.node("button", { key = "older", text = "Earlier messages", size = "sm", variant = "quiet", busy = b.fetching, actions = { click = "older" } }))
	end
	local last: any = nil
	for i = from, bot.n do
		local m = bot.log[i]
		if m then
			table.insert(rows, message(b, bot, i, m, last ~= nil and not last.event and last.from == m.from and last.time == m.time))
			last = m
		end
	end
	if bot.n == 0 then
		table.insert(rows, ui.node("card", { key = "welcome", chatPart = "welcome", head = bot.name }, {
			ui.node("md", { text = if bot.group then "Write to all of them, or call one with @." else bot.role .. ". Say what you want done." }),
		}))
	end
	local dock = {}
	local stuck = hooks.stuck(b.id)[1]
	if bot.working then
		table.insert(dock, ui.node("row", { key = "working", chatPart = "working", gap = "sm" }, {
			ui.node("spinner", { key = "s", style = "starburst", label = if stuck then stuck.name .. " needs your OK in its own chat" else bot.working .. "…" }),
			ui.node("button", { key = "stop", text = "Stop", size = "sm", variant = "quiet", actions = { click = "stop" } }),
		}))
	end
	table.insert(dock, ui.node("col", { key = "composer", composerPart = "composer" }, {
		ui.node("editor", { key = "draft", text = b.draft, cursor = units(string.sub(b.draft, 1, b.caret)), placeholder = "Message " .. bot.name, sendable = true, maxLines = 8 }),
		ui.node("row", { key = "bar", composerPart = "bar", hostChips = tern.json.array() }, {
			ui.node("text", { key = "model", composerPart = "model", spans = { ui.span(bot.label, "muted") } }),
			ui.node("col", { key = "gap", grow = 1 }),
			ui.node("button", { key = "send", text = "Send", size = "sm", variant = if b.draft == "" then "default" else "primary", actions = { click = "submit" } }),
		}),
	}))
	return { main = ui.node("col", {}, rows), dock = ui.node("col", {}, dock) }
end

-- Tells Tern how the bot is: its phone notifications, Allow and Deny and the Live Activity follow from it.
local function report(b: Block)
	local bot = hooks.bot(b.id)
	if not bot then
		return
	end
	local ask, asked = bot.asks[1], bot.questions[1]
	local stuck = hooks.stuck(b.id)[1]
	local state, kind, msg = "idle", nil, nil
	if ask then
		state, kind, msg = "blocked", "permission", ask.tool.title .. (if ask.tool.target ~= "" then ": " .. ask.tool.target else "")
	elseif asked then
		state, kind, msg = "blocked", "question", asked.question.text
	elseif bot.wants then
		state, kind, msg = "blocked", "question", bot.last
	elseif bot.working then
		state, msg = "working", if stuck then stuck.name .. " needs your OK in its own chat" else bot.working
	end
	local said = state .. "\n" .. (kind or "") .. "\n" .. (msg or "")
	if said ~= b.said then
		b.said = said
		b.cx:status(state, { kind = kind, msg = msg and string.sub(string.gsub(msg, "%s+", " "), 1, 300) })
	end
end

-- Input -------------------------------------------------------------------------------------------------------------

local function submit(b: Block)
	local bot = hooks.bot(b.id)
	if not bot then
		return
	end
	local text = string.match(b.draft, "^%s*(.-)%s*$") or ""
	if text ~= "" then
		b.draft, b.caret = "", 0
		hooks.send(b.id, text)
	elseif bot.asks[1] and hooks.enter() then
		hooks.answer(b.id, true)
	end
end

local KEYS: { [string]: (b: Block, k: any) -> () } = {
	enter = function(b, k)
		if k.shift or k.alt then
			insert(b, "\n")
		else
			submit(b)
		end
	end,
	backspace = function(b)
		local to = before(b)
		b.draft = string.sub(b.draft, 1, to) .. string.sub(b.draft, b.caret + 1)
		b.caret = to
	end,
	delete = function(b)
		b.draft = string.sub(b.draft, 1, b.caret) .. string.sub(b.draft, after(b) + 1)
	end,
	left = function(b)
		b.caret = before(b)
	end,
	right = function(b)
		b.caret = after(b)
	end,
	home = function(b)
		b.caret = 0
	end,
	["end"] = function(b)
		b.caret = #b.draft
	end,
	escape = function(b)
		hooks.stop(b.id)
	end,
}

local function key(b: Block, k: any): boolean?
	if k.ctrl or k.meta then
		if k.name == "c" and k.ctrl then
			if b.draft == "" then
				hooks.stop(b.id)
			end
			b.draft, b.caret = "", 0
			return nil
		elseif k.name == "j" and k.ctrl then
			insert(b, "\n")
			return nil
		end
		return false
	end
	local act = KEYS[k.name]
	if act then
		act(b, k)
	elseif k.text and not k.alt then
		insert(b, (string.gsub(k.text, "\r\n?", "\n")))
	else
		return false
	end
	return nil
end

local function event(b: Block, ev: any)
	if ev.ev == "edit" then
		if ev.len == units(b.draft) then
			local from, to = bytes(b.draft, ev.from), bytes(b.draft, ev.to)
			b.draft = string.sub(b.draft, 1, from) .. ev.text .. string.sub(b.draft, to + 1)
			b.caret = bytes(b.draft, ev.cursor)
		end
	elseif ev.ev == "send" then
		hooks.send(b.id, ev.text)
	elseif ev.ev == "action" then
		local i, j = string.match(ev.id, "t(%d+)%-(%d+)$")
		local qid, k = string.match(ev.act, "^pick:([^:]+):(%d+)$")
		if i and (ev.act == "allow" or ev.act == "deny") then
			hooks.answer(b.id, ev.act == "allow", i .. "." .. j)
		elseif qid then
			local bot = hooks.bot(b.id)
			for _, o in if bot then bot.questions else {} do
				if o.question.id == qid then
					hooks.reply(b.id, qid, o.question.options[tonumber(k) :: number])
					break
				end
			end
		elseif ev.act == "stop" then
			hooks.stop(b.id)
		elseif ev.act == "submit" then
			submit(b)
		elseif ev.act == "older" then
			local bot = hooks.bot(b.id)
			if bot and not b.fetching then
				b.shown += MORE
				b.fetching = true
				hooks.older(b.id, math.max(1, bot.n - b.shown + 1), function()
					b.fetching = nil
					b.cx:render()
				end)
			end
		end
	end
end

-- The blocks --------------------------------------------------------------------------------------------------------

local stale: { [string]: boolean } = {}
local armed = false

local function draw()
	armed = false
	local ids = stale
	stale = {}
	for _, b in blocks do
		if ids[b.id] then
			if hooks.bot(b.id) == false then
				b.cx:exit(0)
			else
				report(b)
				b.cx:render()
			end
		end
	end
end

-- Something of bot `id` changed. Its blocks are drawn again a few times a second at most.
function phone.changed(id: string)
	if next(blocks) == nil then
		return
	end
	stale[id] = true
	if not armed then
		armed = true
		tern.timer(DRAW_MS, draw)
	end
end

-- The team is loaded: every block has something to draw, or no bot any more.
function phone.all()
	for _, b in blocks do
		phone.changed(b.id)
	end
end

function phone.owns(pane: number): boolean
	return blocks[pane] ~= nil
end

-- The blocks that show bot `id`.
function phone.panes(id: string): { number }
	local out = {}
	for pane, b in blocks do
		if b.id == id then
			table.insert(out, pane)
		end
	end
	return out
end

-- The bot a block shows.
function phone.whose(pane: number): string?
	return if blocks[pane] then blocks[pane].id else nil
end

-- The bots of `ids` that have no block.
function phone.missing(ids: { string }): { string }
	local out = {}
	for _, id in ids do
		local found = false
		for _, b in blocks do
			found = found or b.id == id
		end
		if not found then
			table.insert(out, id)
		end
	end
	return out
end

function phone.close()
	for _, b in blocks do
		b.cx:exit(0)
	end
end

function phone.start(h: Hooks)
	hooks = h
	tern.block.define("chat", {
		mode = "inline",
		chat = true,
		font = "sans",
		features = { "edit", "send" },
		init = function(cx, args, saved)
			local id = if saved then saved.id else args[1] or ""
			local draft = if saved then saved.draft else ""
			local b: Block = { id = id, cx = cx, draft = draft, caret = #draft, shown = SHOWN, said = "", sent = setmetatable({}, { __mode = "k" }) :: any }
			blocks[cx.pane] = b
			phone.changed(id)
			return b
		end,
		view = view,
		title = function(b)
			local bot = hooks.bot(b.id)
			return if bot then bot.name else nil
		end,
		save = function(b)
			return { id = b.id, draft = b.draft }
		end,
		unmount = function(b)
			blocks[b.cx.pane] = nil
		end,
		key = key,
		event = event,
	})
end

return phone
