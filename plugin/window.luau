--!strict
-- The controller: owns the team and bot mode, runs the bots, and sends toggle.luau and panel.luau the models they draw.
--   agent.luau    a bot's omp process            workers.luau  the agents it runs in Tern tabs
--   store.luau    what outlives the window       talk.luau     a conversation, loaded a page at a time
--   steps.luau    how tool calls read            images.luau   pictures in the composer
--   models.luau   omp's models                   souls.luau    each bot's SOUL.md
--   settings.luau the plugin's own settings
-- Bots marked `live` are real and saved. The others are samples.luau's, off unless asked for: every action on them
-- changes sample state only.
local tern = require("tern")
local data = require("./data")
local settings = require("./settings")
local souls = require("./souls")
local store = require("./store")
local talk = require("./talk")
local steps = require("./steps")
local images = require("./images")
local models = require("./models")
local agent = require("./agent")
local workers = require("./workers")

local push, touch, one_line = talk.push, talk.touch, steps.one_line

local REPLY_MS = 3600
local STREAM_MS = 80 -- how often a streaming reply is redrawn
local ARM_S = 0.6 -- an approval this new ignores its answer: that key was meant for something else
local AGENTS_MS = 4000 -- after opening, Tern takes a moment to know the agents in its tabs again
local MOST_STEPS = 100 -- in one message: they are drawn and sent together
local BUSY = { "Thinking", "Connecting the dots", "Poking around", "Reading the room", "Following a hunch" }
local WAKING = "Waking up" -- until omp starts on the first message
local SITE = "https://ompa.dev"
local INSTALL = "tern plugin install github.com/realjesset/ompa/plugin --force"
local NO_OMP = "**omp isn't installed on this Mac, and I run on it.**\n\n1. Install it: `curl -fsSL https://omp.sh/install | sh`\n"
	.. "2. Run `omp` in a terminal once and sign in\n3. Send your message again"

local state: any = {
	ready = false, -- the saved team is loaded; until then `why` may say what is wrong
	why = nil,
	on = false, -- the team list shows beside the terminals
	open = false, -- a bot's screen covers the terminals
	peek = false, -- that screen opened only to hold the New bot dialog
	home = nil, -- the tab bot mode covers
	sel = "", tab = "chat", side = true,
	bots = {}, order = {}, routines = {},
	soul = {}, editing = false,
	form = nil,
	prefs = nil, -- the page the settings opened on, while they are open
	made = 0, created = 0,
}

local function trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") or ""
end

local function now(): string
	return os.date("%H:%M") :: string
end

local function selected(): any
	return state.bots[state.sel]
end

local function watched(id: string): boolean
	return state.open and state.sel == id
end

-- The line under a bot's name in the list.
local function headline(bot: any, text: string)
	bot.last, bot.time, bot.day = text, now(), talk.today()
end

-- The step waiting for an answer at `at` ("message.step"), or the oldest one.
local function pending(bot: any, at: string?): any
	for _, ask in bot.asks do
		if at == nil or at == "" or at == ask.at then
			return ask
		end
	end
	return nil
end

local function settle(bot: any, ask: any)
	local k = table.find(bot.asks, ask)
	if k then
		table.remove(bot.asks, k)
	end
	touch(bot, ask.i)
end

-- Whether the bot waits for the user: an approval, or a question it asked.
local function needs_you(bot: any): boolean
	return #bot.asks > 0 or #bot.questions > 0
end

-- Tern posts it only while it is in the background. A hook has no `cx` of its own, a timer has.
local function notify(bot: any, title: string)
	tern.timer(0, function(cx)
		cx:notify({ id = bot.id, title = title, body = bot.last, sound = settings.get("tell_sound") })
	end)
end

-- Only the bot's own turn makes it pending; workers that run while it rests do not.
local function refresh(bot: any)
	local needs = needs_you(bot)
	bot.status = if needs then "warning" elseif bot.working then "pending" else "success"
	if state.ready and bot.live and needs ~= (bot.called == true) then
		if needs and settings.get("tell_needs") then
			notify(bot, bot.name .. " needs you")
		elseif not needs then
			tern.timer(0, function(cx)
				cx:remove_notification(bot.id)
			end)
		end
	end
	bot.called = needs
end

-- Models ----------------------------------------------------------------------------------------------------------

local function toggle_model(): any
	local waiting, unread = 0, 0
	for _, bot in state.bots do
		if needs_you(bot) then
			waiting += 1
		end
		unread += bot.unread or 0
	end
	return { on = state.on, waiting = waiting, unread = unread }
end

-- What the panel draws of each bot, without its conversation.
local function summaries(): any
	local out = {}
	for id, b in state.bots do
		local m = models.find(b.model)
		out[id] = { name = b.name, role = b.role, group = b.group, members = b.members, model = m.id, model_label = m.label, model_short = m.short,
			effort = b.effort, access = b.access, status = b.status, unread = b.unread, last = b.last, time = b.time, day = b.day,
			working = b.working, ctx = b.ctx, live = b.live, asking = needs_you(b), questions = #b.questions,
			workers = if b.crew then b.crew.rows() else {}, mode = b.mode, count = b.n }
	end
	return out
end

-- What seldom changes is sent once, and again when it does; the panel keeps it.
local fixed_due = true

local function fixed(): any
	if not fixed_due then
		return nil
	end
	fixed_due = false
	return { models = tern.json.array(models.catalog.models), providers = tern.json.array(models.catalog.providers), default_model = models.catalog.default,
		efforts = data.efforts, access = data.access, modes = data.modes, ideas = data.ideas, work_ideas = data.work_ideas }
end

local function panel_model(): any
	if not state.ready then
		return { ready = false, why = state.why, on = state.on, open = false, side = true }
	end
	local leaves: any = {}
	if state.soul.text then
		leaves.soul = { kind = "markdown", text = state.soul.text }
	end
	return {
		ready = true,
		settings = settings.values(),
		prefs = if state.prefs then { page = state.prefs, defaults = settings.defaults, version = settings.version, data = tern.plugin.data } else nil,
		on = state.on,
		open = state.open,
		sel = state.sel,
		tab = state.tab,
		side = state.side,
		today = talk.today(),
		order = state.order,
		bots = summaries(),
		-- Only a bot's screen needs these, and what the panel is told at once must stay small: it gets 50 ms by the clock.
		fixed = if state.open or state.prefs then fixed() else nil,
		feed = if state.open then talk.feed(selected(), leaves) else nil,
		routines = state.routines,
		soul = { text = state.soul.text, path = state.soul.path, error = state.soul.error, editing = state.editing },
		images = images.previews(selected()),
		attaching = selected().attaching == "pick",
		form = state.form,
		created = state.created,
		nativeLeaves = leaves,
	}
end

local function publish()
	tern.ui.update("panel", panel_model())
	tern.ui.update("toggle", toggle_model())
	store.soon()
end

local streaming = false
-- For what streams in: many changes, one update.
local function publish_soon()
	if not streaming then
		streaming = true
		tern.timer(STREAM_MS, function()
			streaming = false
			publish()
		end)
	end
end

-- Bot mode --------------------------------------------------------------------------------------------------------

local function current_tab(cx: any): number?
	local pane = cx.session:focused()
	return if pane then cx.session:tab_of(pane) else nil
end

-- Covers the terminals with the selected bot's screen.
local function enter(cx: any): boolean
	if state.open then
		return false
	end
	state.on, state.open, state.home = true, true, current_tab(cx)
	selected().unread = nil
	return true
end

-- Back to the terminals. The team list stays beside them.
local function leave(): boolean
	if not state.open then
		return false
	end
	state.open, state.side, state.peek = false, true, false
	state.form, state.editing = nil, false
	return true
end

local function toggle(_cx: any)
	leave()
	state.on = not state.on
	publish()
end

-- Characters ------------------------------------------------------------------------------------------------------

local function load_soul()
	local text, err = souls.read(state.sel)
	state.soul = { text = text, error = err, path = souls.path(state.sel) }
end

local function show(id: string, tab: string): boolean
	if id == state.sel and tab == state.tab then
		return false
	end
	if id ~= state.sel then
		talk.closed(selected())
	end
	state.sel, state.tab, state.editing, state.soul = id, tab, false, {}
	selected().unread = nil
	if tab == "soul" and not selected().group then
		load_soul()
	end
	return true
end

local function edit_soul(): boolean
	if state.tab ~= "soul" or selected().group then
		return false
	end
	state.editing = true
	return true
end

local function save_soul(text: string, cx: any): boolean
	if not state.editing then
		return false
	end
	local err = souls.write(state.sel, text)
	if err then
		cx:toast("error", "Not saved", err)
		return false
	end
	state.editing = false
	load_soul()
	cx:toast("success", "Saved", if selected().agent then "It takes effect the next time the bot starts." else selected().name .. "'s SOUL.md")
	return true
end

-- Live bots ---------------------------------------------------------------------------------------------------------

-- The user dealt with the open questions in the chat.
local function close_questions(bot: any)
	local open = bot.questions
	bot.questions = {}
	for _, o in open do
		o.question.status = "chat"
		touch(bot, o.i)
		bot.crew.answered(o.question.id)
	end
end

local function start(id: string): any
	local bot = state.bots[id]
	local reply: number? = nil -- the message being written
	local calls: { [string]: any } = {} -- [tool call id] = { i, tool, at }
	local requests: { [string]: boolean } = {} -- calls to our own tools omp still waits for
	local mode = bot.mode or "tabs"

	local function writing(): number
		if not reply then
			reply = push(bot, { from = id, time = now(), text = "" })
		end
		return reply :: number
	end
	local function say(text: string)
		push(bot, { from = id, time = now(), text = text })
		headline(bot, one_line(text, 80))
		publish_soon()
	end
	-- The message a new step goes under. omp starts a message for every round of calls; rounds without a word
	-- between them are one run of steps here.
	local function step_home(): number
		local last = bot.log[bot.n]
		if not reply and last and last.from == id and last.tools then
			reply = bot.n
		end
		local i = writing()
		if #(bot.log[i].tools or {}) >= MOST_STEPS then
			reply = nil
			i = writing()
		end
		return i
	end
	local began: { [number]: number } = {} -- [message] = when its first step started
	local function add_tool(key: string, tool: any): any
		local i = step_home()
		local m = bot.log[i]
		m.tools = m.tools or {}
		table.insert(m.tools, tool)
		began[i] = began[i] or os.clock()
		calls[key] = { i = i, tool = tool, at = i .. "." .. #m.tools, since = os.clock() }
		touch(bot, i)
		return calls[key]
	end

	return agent.start(id, {
		soul = souls.read(id) or ("You are " .. bot.name .. "."),
		session = bot.session,
		model = bot.model,
		effort = bot.effort,
		access = bot.access,
		mode = mode,
		tools = workers.tools(mode, bot.access),
		approval = workers.approval(mode, bot.access),
	}, {
		busy = function(working)
			if working then
				reply = nil
				if not bot.working or bot.working == WAKING then
					bot.working = BUSY[bot.n % #BUSY + 1]
				end
			elseif bot.working then
				bot.working = nil
				if not watched(id) then
					bot.unread = (bot.unread or 0) + 1
				end
				if settings.get("tell_done") and not needs_you(bot) then
					notify(bot, bot.name .. " is done")
				end
			end
			refresh(bot)
			publish_soon()
		end,
		message = function()
			reply = nil
		end,
		text = function(delta)
			local i = writing()
			bot.log[i].text ..= delta
			bot.log[i].open = true
			touch(bot, i)
			publish_soon()
		end,
		ended = function(text, err)
			if text ~= "" then
				local i = writing()
				bot.log[i].text, bot.log[i].open = text, nil
				touch(bot, i)
				headline(bot, one_line(text, 80))
			end
			if err then
				say("**That request failed.** " .. err)
			end
			publish_soon()
		end,
		tool = function(call, name, args)
			local c = add_tool(call, steps.describe(bot, name, args))
			c.command, c.jobs = steps.whole(bot, name, args), steps.jobs(name, args)
			publish_soon()
		end,
		call = function(request, name, args, cx)
			requests[request] = true
			bot.crew.call(name, args, cx, function(text, failed)
				if requests[request] then
					requests[request] = nil
					bot.agent.result(request, text, failed)
				end
			end)
		end,
		call_gone = function(request)
			requests[request] = nil
		end,
		helper = function(h)
			bot.crew.helper(h)
		end,
		tool_done = function(call, failed)
			local c = calls[call]
			if c then
				calls[call] = nil
				if c.tool.status ~= "cancelled" then
					c.tool.status = if failed then "error" else "done"
				end
				c.tool.took = math.floor((os.clock() - c.since) * 1000)
				bot.log[c.i].span = math.floor((os.clock() - began[c.i]) * 1000)
				touch(bot, c.i)
				publish_soon()
			end
		end,
		ask = function(request, call, title)
			local c = if call then calls[call] else nil
			if not c or c.tool.status == "ask" then
				c = add_tool("ask " .. request, { name = "bash", title = "Permission", target = "", targetKind = "text" })
			end
			c.tool.status = "ask"
			c.tool.jobs = c.jobs
			c.tool.detail = if c.jobs then nil else c.command or title
			table.insert(bot.asks, { i = c.i, at = c.at, tool = c.tool, request = request, since = os.clock() })
			headline(bot, "Wants to: " .. c.tool.title)
			refresh(bot)
			touch(bot, c.i)
			publish_soon()
		end,
		ask_gone = function(request)
			for _, ask in bot.asks do
				if ask.request == request then
					ask.tool.status, ask.tool.detail, ask.tool.jobs = "cancelled", nil, nil
					settle(bot, ask)
					break
				end
			end
			refresh(bot)
			publish_soon()
		end,
		context = function(fraction)
			bot.ctx = fraction
			publish_soon()
		end,
		model = function(selector)
			-- The user's choice stands; this only names what omp's default turned out to be.
			if not bot.model then
				bot.model = selector
				publish_soon()
			end
		end,
		failed = say,
		stopped = function(why)
			bot.agent, bot.working = nil, nil
			table.clear(requests)
			if reply then
				bot.log[reply].open = nil
				touch(bot, reply)
			end
			for _, c in calls do
				c.tool.status, c.tool.detail, c.tool.jobs = "cancelled", nil, nil
				touch(bot, c.i)
			end
			table.clear(bot.asks)
			bot.crew.reset()
			refresh(bot)
			say(if why then "**I stopped.** Send a message to start me again; I'll go on from here.\n\n```\n" .. why .. "\n```" else NO_OMP)
			publish_soon()
		end,
	})
end

-- Gives the bot a message, starting it when it isn't running. What the chat shows of it is the caller's.
local function deliver(id: string, bot: any, prompt: string, content: any?)
	bot.working = bot.working or (if bot.agent then BUSY[bot.n % #BUSY + 1] else WAKING)
	local ok, err = pcall(function()
		bot.agent = bot.agent or start(id)
		bot.agent.prompt(prompt, content)
	end)
	if not ok then
		bot.working = nil
		push(bot, { from = id, time = now(), text = "**I couldn't start omp.**\n\n```\n" .. tostring(err) .. "\n```" })
	end
	refresh(bot)
end

local function send_live(id: string, bot: any, text: string, shown: any, content: any, prompt: string)
	close_questions(bot)
	push(bot, { from = "you", time = now(), text = text, images = shown })
	headline(bot, if text == "" then "Image" else one_line(text, 80))
	deliver(id, bot, prompt, content)
end

-- An answer picked on a question's card: the question's id, a line break, the answer.
local function answer_question(value: string): boolean
	local bot = selected()
	local qid, text = string.match(value, "^([^\n]*)\n(.*)$")
	text = trim(text or "")
	for k, o in bot.questions do
		if o.question.id == qid and text ~= "" then
			table.remove(bot.questions, k)
			o.question.status, o.question.answer = "answered", text
			touch(bot, o.i)
			headline(bot, one_line(text, 80))
			bot.crew.answered(o.question.id)
			deliver(state.sel, bot, "The user answered your question " .. o.question.id .. ' ("' .. o.question.text .. '"): ' .. text)
			return true
		end
	end
	return false
end

local function crew_for(id: string, bot: any, saved: any): any
	return workers.new(id, bot.name, {
		changed = publish_soon,
		event = function(e)
			push(bot, { from = id, time = now(), text = e.text, event = e.kind, worker = e.worker, pane = e.pane })
			publish_soon()
		end,
		tell = function(text)
			deliver(id, bot, text)
			publish_soon()
		end,
		ask = function(question)
			local i = push(bot, { from = id, time = now(), text = "", question = question })
			table.insert(bot.questions, { i = i, question = question })
			headline(bot, one_line(question.text, 80))
			if not watched(id) then
				bot.unread = (bot.unread or 0) + 1
			end
			refresh(bot)
			publish_soon()
		end,
		owner = function(pane)
			for _, other in state.bots do
				if other ~= bot and other.crew and other.crew.owns(pane) then
					return other.name
				end
			end
			return nil
		end,
	}, saved)
end

local function known_mode(mode: any): string?
	for _, m in data.modes do
		if m.id == mode then
			return mode
		end
	end
	return nil
end

-- A lowercase UUID, as omp wants a session's id.
local function uuid(): string
	return (string.gsub("xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx", "x", function()
		return string.format("%x", math.random(0, 15))
	end))
end

-- The team --------------------------------------------------------------------------------------------------------

-- Gives a bot's record what only the running plugin keeps. `log` has the messages from `first` on.
local function adopt(id: string, bot: any, log: any, first: number, crew: any)
	bot.id, bot.log, bot.first = id, log, first
	bot.dirty, bot.asks, bot.questions = {}, {}, {}
	if bot.live then
		bot.crew = crew_for(id, bot, crew)
	end
	refresh(bot)
	state.bots[id] = bot
end

-- Puts a real bot into the team. One whose mode was never chosen has none: the chat asks for it.
local function add_live(id: string, bot: any)
	bot.live, bot.session, bot.n = true, uuid(), 0
	adopt(id, bot, {}, 1, nil)
end

-- What is saved, for store.luau: every real bot under `bot:<id>`, and their order.
local function snapshot(): any
	local out: any = {}
	if not state.ready then
		return out -- half a team, still loading, must not replace the whole one
	end
	local order = tern.json.array()
	for _, id in state.order do
		local b = state.bots[id]
		if b.live then
			table.insert(order, id)
			local asked = tern.json.array()
			for _, o in b.questions do
				table.insert(asked, o.i)
			end
			out["bot:" .. id] = { name = b.name, role = b.role, model = b.model, effort = b.effort, access = b.access, mode = b.mode,
				session = b.session, last = b.last, time = b.time, day = b.day, ctx = b.ctx, unread = b.unread, n = b.n,
				questions = asked, crew = b.crew.saved(), working = b.working ~= nil }
		end
	end
	out.order = order
	out.settings = settings.saved()
	if #models.catalog.models > 0 then
		out.models = models.catalog
	end
	return out
end

-- Brings a message that was under way when the window closed to rest.
local function rested(bot: any, i: number, m: any)
	local changed = m.open ~= nil
	m.open = nil
	for _, t in m.tools or {} do
		if t.status == "running" or t.status == "ask" then
			t.status, t.detail, t.jobs = "cancelled", nil, nil
			changed = true
		end
	end
	if changed then
		touch(bot, i)
	end
end

-- Tern has its tabs back: what became of the workers. Once a window, or once a reload.
local caught_up = false
local function catch_up(cx: any)
	if caught_up or not state.ready then
		return
	end
	caught_up = true
	for _, bot in state.bots do
		if bot.crew then
			bot.crew.back(cx)
		end
	end
	tern.timer(AGENTS_MS, function(later)
		for id, bot in state.bots do
			if bot.live and not bot.agent then
				if not bot.crew.caught_up(later, bot.cut == true) and bot.cut then
					push(bot, { from = id, time = now(), event = "closed", text = "The window closed while I was working. Say “go on” and I'll pick it up." })
					publish()
				end
				bot.cut = nil
			end
		end
	end)
end

local tabs_back = false -- Tern has restored the window's tabs
tern.on("window_start", function(cx)
	tabs_back = true
	catch_up(cx)
end)

-- Asks omp for its models: a model is about to be chosen, or none is known yet.
local function list_models()
	models.refresh(function()
		for _, bot in state.bots do
			if bot.live and not bot.model then
				bot.model = models.catalog.default
			end
		end
		fixed_due = true
		publish()
	end)
end

-- Everything is loaded.
local function begin(cx: any)
	if tern.kv.get("samples") == true then
		local team = require("./samples").team()
		for _, id in team.order do
			local bot = team.bots[id]
			bot.n = #bot.log
			local status = bot.status
			adopt(id, bot, bot.log, 1, nil)
			for i, m in bot.log do
				for j, t in m.tools or {} do
					if t.status == "ask" then
						table.insert(bot.asks, { i = i, at = i .. "." .. j, tool = t })
					end
				end
			end
			bot.status = status
			table.insert(state.order, id)
		end
		state.routines = team.routines
	end
	for _, id in state.order do
		local err = souls.seed(id)
		if err then
			tern.log.warn(err)
		end
	end
	state.sel, state.ready, state.why = state.order[1], true, nil
	state.on = state.on or settings.get("start")
	if #models.catalog.models == 0 then
		list_models()
	end
	-- `window_start` comes once a window, so after a reload of the plugin nothing else says the tabs are there.
	if tabs_back or cx.session:focused() then
		catch_up(cx)
	end
	publish()
end

-- Loads the last messages of each saved bot, one bot after the other.
local function restore(saved: any, cx: any)
	if saved.models then
		models.catalog = saved.models
	end
	settings.load(saved.settings)
	local ids = saved.order or {}
	local function step(k: number, cx: any)
		local id = ids[k]
		if not id then
			begin(cx)
			return
		end
		local r = saved["bot:" .. id]
		local first = talk.tail(r.n)
		for _, i in r.questions do
			first = math.min(first, i)
		end
		store.page(id, first, r.n, cx, function(messages, later)
			if not messages then
				state.why = "Couldn't read " .. r.name .. "'s messages."
				publish()
				return
			end
			local crew, asked = r.crew, r.questions
			r.cut = if r.working then true else nil
			r.crew, r.questions, r.working, r.live = nil, nil, nil, true
			adopt(id, r, messages, first, crew)
			for i, m in messages do
				rested(r, i, m)
			end
			for _, i in asked do
				if messages[i] and messages[i].question then
					table.insert(r.questions, { i = i, question = messages[i].question })
				end
			end
			refresh(r)
			table.insert(state.order, id)
			step(k + 1, later)
		end)
	end
	if #ids == 0 then
		add_live("foreman", data.foreman())
		state.order = { "foreman" }
		begin(cx)
	else
		step(1, cx)
	end
end

local function load(cx: any)
	state.why, state.bots, state.order = nil, {}, {}
	store.open(cx, snapshot, function(why, later)
		later:toast("error", "Chats not saved", why)
	end, function(saved, why, later)
		if saved then
			restore(saved, later)
		else
			state.why = why
			publish()
		end
	end)
end
tern.timer(0, load)

for _, name in { "agent_state", "agent_finished", "pane_closed" } do
	tern.on(name, function(ev, cx)
		for _, bot in state.bots do
			if bot.crew then
				bot.crew[name](ev, cx)
			end
		end
	end)
end

tern.on("unload", function()
	for _, bot in state.bots do
		if bot.agent then
			bot.agent.stop()
		end
	end
end)

-- Samples -----------------------------------------------------------------------------------------------------------

-- Who answers a message: in a group the first member it mentions, else Scout.
local function speaker_for(id: string, text: string): string
	local bot = state.bots[id]
	if not bot.group then
		return id
	end
	local lower = string.lower(text)
	for _, member in bot.members do
		if string.find(lower, "@" .. string.lower(state.bots[member].name), 1, true) then
			return member
		end
	end
	return "scout"
end

local function reply(id: string, speaker: string, via: string)
	local bot = state.bots[id]
	bot.working = nil
	push(bot, { from = speaker, time = now(), via = via, text = "I'm a sample, so no agent answers here." })
	headline(bot, "Sample reply")
	if not state.on or state.sel ~= id then
		bot.unread = (bot.unread or 0) + 1
	end
	publish()
end

-- Handlers --------------------------------------------------------------------------------------------------------
-- Each returns whether it changed the state.

local function send(value: string, cx: any): boolean
	local text = trim(value)
	local id, bot = state.sel, selected()
	if text == "" and #(bot.images or {}) == 0 then
		return false
	end
	text = images.marked(bot, text)
	local shown, content, prompt = images.take(bot, text)
	talk.at(bot, nil, cx, publish)
	if bot.live then
		send_live(id, bot, text, shown, content, prompt)
		return true
	end
	local speaker = speaker_for(id, text)
	-- Taken now: the reply names the model and thinking level the message was sent with.
	local via = models.find(bot.model).short .. " · " .. string.lower(data.effort(bot.effort)) .. " thinking"
	push(bot, { from = "you", time = now(), text = text, images = shown })
	headline(bot, one_line(text, 80))
	bot.working = BUSY[bot.n % #BUSY + 1]
	bot.ctx = math.min(1, bot.ctx + 0.01)
	tern.timer(REPLY_MS, function()
		reply(id, speaker, via)
	end)
	return true
end

local function answer(allowed: boolean, at: string): boolean
	local bot = selected()
	local ask = pending(bot, at)
	if not ask or (ask.since and os.clock() - ask.since < ARM_S) then
		return false
	end
	local t = ask.tool
	t.approved = if allowed then "once" else "denied"
	t.detail, t.jobs = nil, nil
	settle(bot, ask)
	if ask.request then
		t.status = if allowed then "running" else "cancelled"
		bot.agent.answer(ask.request, allowed)
		refresh(bot)
		return true
	end
	t.status = if allowed then "done" else "cancelled"
	refresh(bot)
	headline(bot, if allowed then "Allowed" else "Denied")
	return true
end

local function flip(id: string): boolean
	for _, r in state.routines do
		if r.id == id then
			r.on = not r.on
			return true
		end
	end
	return false
end

-- The id, and so the SOUL.md path, never comes from the typed name. Skips ids an earlier run left a file for.
local function next_id(): string
	local id: string
	repeat
		state.made += 1
		id = "bot-" .. state.made
	until not state.bots[id] and not souls.exists(id)
	return id
end

local function create(value: string, cx: any): boolean
	local f = tern.json.decode(value)
	local name, job, voice = trim(f.name), trim(f.job), trim(f.voice)
	if name == "" then
		state.form = { error = "Give the bot a name" }
		return true
	end
	local id = next_id()
	local err = souls.ensure(id, souls.starter(name, job, voice, f.access))
	if err then
		cx:toast("error", "No SOUL.md", err)
	end
	add_live(id, { name = name, role = if job == "" then "New bot" else job, model = if f.model == "" then models.catalog.default else f.model,
		effort = settings.get("bot_effort"), access = f.access, mode = known_mode(f.mode) or "tabs", last = "Ready", time = "", ctx = 0 })
	table.insert(state.order, 1, id)
	state.form, state.peek = nil, false
	state.created += 1
	return show(id, "chat")
end

-- What omp was started with changed. A resting bot starts anew with its next message, in the same conversation.
local function restart(bot: any, cx: any)
	if not bot.agent then
		return
	elseif bot.working or needs_you(bot) then
		cx:toast("info", "Saved", "It applies the next time " .. bot.name .. " starts.")
		return
	end
	bot.agent.stop()
	bot.agent = nil
	bot.crew.reset()
end

local function set_mode(value: string, cx: any): boolean
	local bot, mode = selected(), known_mode(value)
	if not bot.live or not mode or mode == bot.mode then
		return false
	end
	bot.mode = mode
	restart(bot, cx)
	return true
end

-- Settings ----------------------------------------------------------------------------------------------------------

local function open_settings(page: string): boolean
	state.prefs = if page == "" then "chat" else page
	state.form = nil
	list_models()
	return true
end

-- "<setting>\n<value>"
local function set_setting(value: string): boolean
	local key, text = string.match(value, "^([%w_]+)\n(.*)$")
	return key ~= nil and settings.set(key, text)
end

-- "<bot id>\n<permission>"
local function set_access(value: string, cx: any): boolean
	local id, access = string.match(value, "^([^\n]+)\n(.*)$")
	local bot = if id then state.bots[id] else nil
	if not bot or not bot.live or bot.access == access or not table.find(data.access, access) then
		return false
	end
	bot.access = access
	restart(bot, cx)
	return true
end

-- Ends a bot's process and forgets its conversation. Its workers' tabs are the user's and stay.
local function wipe(bot: any)
	if bot.agent then
		bot.agent.stop()
		bot.agent = nil
	end
	for _, o in bot.questions do
		bot.crew.answered(o.question.id)
	end
	bot.crew.reset()
	bot.asks, bot.questions, bot.working, bot.cut = {}, {}, nil, nil
	store.drop(bot.id)
end

local function clear_chat(id: string): boolean
	local bot = state.bots[id]
	if not bot or not bot.live then
		return false
	end
	wipe(bot)
	agent.forget(id, bot.session)
	bot.session = uuid()
	bot.log, bot.dirty, bot.n, bot.first, bot.lo, bot.near = {}, {}, 0, 1, nil, nil
	bot.last, bot.time, bot.day, bot.unread, bot.ctx = "Ready", "", nil, nil, 0
	refresh(bot)
	return true
end

local function delete_bot(id: string): boolean
	local bot = state.bots[id]
	if not bot or not bot.live or #state.order == 1 then
		return false
	end
	wipe(bot)
	refresh(bot)
	state.bots[id] = nil
	table.remove(state.order, table.find(state.order, id) :: number)
	agent.forget(id)
	souls.remove(id)
	if state.sel == id then
		state.sel, state.tab, state.editing, state.soul = state.order[1], "chat", false, {}
	end
	return true
end

-- Shows a worker's tab. Leaves bot mode here, not in the `focus` handler: that one stays when the pane is in the
-- tab bot mode covers.
local function jump(value: string, cx: any): boolean
	local pane = tonumber(value)
	if not pane or not cx.session:pane(pane) then
		cx:toast("warning", "That tab is gone")
		return false
	end
	local left = leave()
	cx.layout:focus(pane)
	return left
end

local handlers: { [string]: (value: string, cx: any) -> boolean } = {
	open = function(id, cx)
		local moved = show(id, if state.open then state.tab else "chat")
		return enter(cx) or moved
	end,
	close = leave,
	character = function(id)
		return show(id, "soul")
	end,
	tab = function(tab)
		return show(state.sel, tab)
	end,
	side = function()
		if state.open then
			state.side = not state.side
		else
			state.on = false
		end
		return true
	end,
	send = send,
	reply = answer_question,
	jump = jump,
	mode = set_mode,
	-- The first event of a panel that just started. Tern can restart one by itself (its Reload button, after stopping
	-- it), and what was sent only once is gone with the old one: the next update carries all of it again.
	hello = function()
		fixed_due = true
		talk.closed(selected())
		return false
	end,
	again = function()
		return true
	end,
	models = function()
		list_models()
		return false
	end,
	model = function(id)
		local bot = selected()
		bot.model = id
		if bot.agent then
			bot.agent.model(id, bot.effort)
		end
		return true
	end,
	settings = open_settings,
	settled = function()
		state.prefs = nil
		return true
	end,
	set = set_setting,
	reset = function(key)
		settings.reset(key)
		return true
	end,
	access = set_access,
	clear = clear_chat,
	delete = delete_bot,
	folder = function(_value, cx)
		cx:open(tern.plugin.data)
		return false
	end,
	site = function(_value, cx)
		cx:open(SITE)
		return false
	end,
	update = function(_value, cx)
		cx:copy(INSTALL)
		cx:toast("success", "Update command copied", "Run it in any terminal")
		return false
	end,
	effort = function(id)
		selected().effort = id
		if selected().agent then
			selected().agent.effort(id)
		end
		return true
	end,
	allow = function(at)
		return answer(true, at)
	end,
	deny = function(at)
		return answer(false, at)
	end,
	stop = function()
		if selected().agent then
			selected().agent.abort()
		end
		return false
	end,
	attach = function(how, cx)
		return images.attach(selected(), how, cx, publish)
	end,
	detach = function(id)
		return images.detach(selected(), id)
	end,
	near = function(at, cx)
		return talk.at(selected(), tonumber(at), cx, publish)
	end,
	flip = flip,
	edit = edit_soul,
	discard = function()
		state.editing = false
		return true
	end,
	save = save_soul,
	new = function(_value, cx)
		if enter(cx) then
			state.peek = true
		end
		state.editing, state.form = false, {}
		list_models()
		return true
	end,
	cancel = function()
		state.form = nil
		if state.peek then
			leave()
		end
		return true
	end,
	create = create,
}

-- What works before the team is loaded.
local early: { [string]: (value: string, cx: any) -> boolean } = {
	side = handlers.side,
	retry = function(_value, cx)
		load(cx)
		return true
	end,
}

-- Mounts ----------------------------------------------------------------------------------------------------------

local function failed(_reason: string, err: string?, cx: any)
	cx:toast("error", "ompa stopped", err)
end

tern.ui.mount("panel", {
	ui = "panel",
	slot = "sidebar.panel",
	model = panel_model(),
	event = function(ev, cx)
		local handler = (if state.ready then handlers else early)[ev.ev]
		if handler and handler(ev.value, cx) then
			publish()
		end
	end,
	closed = failed,
})

tern.ui.mount("toggle", {
	ui = "toggle",
	slot = "sidebar.panel",
	model = toggle_model(),
	event = function(ev, cx)
		if ev.key == "toggle" and ev.ev == "click" then
			toggle(cx)
		end
	end,
	closed = failed,
})

tern.command({
	id = "toggle",
	title = "Show/hide bots",
	icon = "users",
	keys = { "cmd+alt+b" },
	run = toggle,
})

tern.command({
	id = "settings",
	title = "ompa settings…",
	icon = "sliders",
	run = function()
		if state.ready and open_settings("") then
			publish()
		end
	end,
})

-- A click on one of the notifications above: the bot it was about.
tern.on("notification_action", function(ev, cx)
	if state.ready and state.bots[ev.id] then
		state.prefs = nil
		show(ev.id, "chat")
		enter(cx)
		publish()
	end
end)

-- `focus` also fires for a split or click within the covered tab, and when that tab closes on its own (its shell
-- exits) and Tern shows a neighbour. Only a move away from a tab that is still there is the user's switch.
tern.on("focus", function(ev, cx)
	if not state.open or ev.tab == state.home then
		return
	end
	if state.home and not cx.session:layout(state.home) then
		state.home = ev.tab
		return
	end
	leave()
	publish()
end)

-- With the last tab gone there is no `focus` event, so the next tab the user opens must count as a switch.
tern.on("tab_closed", function(ev, cx)
	if state.open and ev.tab == state.home then
		state.home = current_tab(cx)
	end
end)
