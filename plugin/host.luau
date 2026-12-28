--!strict
-- The controller: owns the team, runs the bots, and says what toggle.luau and panel.luau draw. It runs in Tern's daemon,
-- so the bots, their routines and the phone go on with every window closed.
--   desk.luau     the window they show in        phone.luau    their chats in Tern's phone app
--   agent.luau    a bot's omp process            workers.luau  the agents it runs in Tern tabs
--   routines.luau work on a schedule             store.luau    what outlives a restart, in SQLite (db.luau)
--   post.luau     what bots say to each other, and groups       tags.luau  how they are called in text
--   talk.luau     a conversation, loaded a page at a time
--   steps.luau    how tool calls read            images.luau   pictures in the composer
--   models.luau   omp's models                   souls.luau    each bot's SOUL.md
--   settings.luau the plugin's own settings
--   place.luau    where a bot works              grow.luau     what the bots learn, and changes to ompa itself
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
local routines = require("./routines")
local post = require("./post")
local tags = require("./tags")
local desk = require("./desk")
local phone = require("./phone")
local place = require("./place")
local grow = require("./grow")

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
	sel = "", tab = "chat", side = true,
	bots = {}, order = {},
	samples = {}, -- the made-up bots' routines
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

-- Whether the bot waits for the user: an approval, or a question it asked. In a group: somebody wrote @you.
local function needs_you(bot: any): boolean
	return #bot.asks > 0 or #bot.questions > 0 or bot.wants == true
end

-- The window posts it, and only while Tern is in the background.
local function notify(bot: any, title: string)
	desk.tell("tabs", "notify", { id = bot.id, title = title, body = bot.last, sound = settings.get("tell_sound") })
end

-- Whether Tern has a chat block of this bot's: Tern itself then says when the bot waits, here and on the phone.
local function on_phone(bot: any): boolean
	return settings.get("phone") and #phone.missing({ bot.id }) == 0
end

-- Only the bot's own turn makes it pending; workers that run while it rests do not.
local function refresh(bot: any)
	local needs = needs_you(bot)
	bot.status = if needs then "warning" elseif bot.working then "pending" else "success"
	if state.ready and bot.live and needs ~= (bot.called == true) then
		if needs and settings.get("tell_needs") and not on_phone(bot) then
			notify(bot, bot.name .. " needs you")
		elseif not needs then
			desk.tell("tabs", "unnotify", bot.id)
		end
	end
	bot.called = needs
	phone.changed(bot.id)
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

local spaces: { [string]: any } = {} -- [bot id] = place.info: files, so read once

local function space(id: string): any
	spaces[id] = spaces[id] or place.info(id)
	return spaces[id]
end

-- Where the bot works, for the line under its name.
local function where(id: string, bot: any): string?
	if not bot.live or bot.group then
		return nil
	end
	if bot.place == "mac" then
		return "on this Mac"
	end
	local label = space(id).label
	return if bot.place == "container" and (not label or label == "macOS sandbox") then "container required" else label or "own space"
end

-- What the panel draws of each bot, without its conversation.
local function summaries(): any
	local out = {}
	for id, b in state.bots do
		local m = models.find(b.model)
		out[id] = { tag = if b.live then tags.of(b.name) else nil, stuck = if b.live and b.group then post.stuck(id) else nil, topic = b.topic,
			name = b.name, role = b.role, group = b.group, members = b.members, model = m.id, model_label = m.label, model_short = m.short,
			effort = b.effort, access = b.access, place = b.place, where = where(id, b), status = b.status, unread = b.unread, last = b.last, time = b.time, day = b.day,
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
		efforts = data.efforts, access = data.access, modes = data.modes, places = data.places, own_ideas = data.own_ideas, ideas = data.ideas, work_ideas = data.work_ideas }
end

local function panel_model(): any
	if not state.ready then
		return { ready = false, why = state.why, on = state.on, open = false, side = true }
	end
	local leaves: any = {}
	if state.soul.text then
		leaves.soul = { kind = "markdown", text = state.soul.text }
	end
	local open = nil
	if state.prefs then
		open = { page = state.prefs, defaults = settings.defaults, version = settings.version, data = tern.plugin.data, grow = grow.rows(), browsers = place.browsers(), spaces = {} }
		for id, b in state.bots do
			if b.live and not b.group then
				open.spaces[id] = space(id)
			end
		end
	end
	return {
		ready = true,
		settings = settings.values(),
		prefs = open,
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
		routines = if #state.samples > 0 then state.samples else routines.rows(),
		soul = { text = state.soul.text, path = state.soul.path, error = state.soul.error, editing = state.editing },
		images = images.previews(selected()),
		attaching = selected().attaching == "pick",
		form = state.form,
		created = state.created,
		nativeLeaves = leaves,
	}
end

local function publish()
	desk.changed()
	store.soon()
end
talk.touched = phone.changed

local streaming, to_save = false, false
-- For a reply's words as they stream in: many changes, one update. store.luau saves them at its own, slower pace.
local function publish_words()
	if not streaming then
		streaming = true
		tern.timer(STREAM_MS, function()
			local save = to_save
			streaming, to_save = false, false
			desk.changed()
			if save then
				store.soon()
			end
		end)
	end
end

-- The same for anything else that comes in bursts, and saves it.
local function publish_soon()
	to_save = true
	publish_words()
end

-- Bot mode --------------------------------------------------------------------------------------------------------

-- The user is looking at the selected bot, so Tern's alert about its chat block has done its job.
local function seen()
	if state.open and needs_you(selected()) then
		for _, pane in phone.panes(state.sel) do
			desk.tell("tabs", "seen", pane)
		end
	end
end

-- The user is in the group somebody wrote @you in.
local function heard(bot: any)
	if bot.wants then
		bot.wants = nil
		refresh(bot)
	end
end

-- Covers the terminals with the selected bot's screen.
local function enter(): boolean
	if state.open then
		return false
	end
	state.on, state.open = true, true
	selected().unread = nil
	seen()
	heard(selected())
	return true
end

local sync_phone: () -> ()

-- Back to the terminals. The team list stays beside them.
local function leave(): boolean
	if not state.open then
		return false
	end
	state.open, state.side, state.peek = false, true, false
	state.form, state.editing = nil, false
	sync_phone()
	return true
end

local function toggle(): boolean
	leave()
	state.on = not state.on
	return true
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
	seen()
	if state.open then
		heard(selected())
	end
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

local function save_soul(text: string): boolean
	if not state.editing then
		return false
	end
	local err = souls.write(state.sel, text)
	if err then
		desk.toast("error", "Not saved", err)
		return false
	end
	state.editing = false
	load_soul()
	desk.toast("success", "Saved", if selected().agent then "It takes effect the next time the bot starts." else selected().name .. "'s SOUL.md")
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

-- The run of a routine is over: its turn, and all the work it handed out.
local function end_routine(bot: any)
	local r = bot.routine
	if not r or bot.working then
		return
	end
	if not needs_you(bot) and not bot.failed then
		for _, w in bot.crew.rows() do
			if w.state ~= "done" and w.state ~= "failed" then
				return
			end
		end
	end
	bot.routine = nil
	if bot.failed then
		routines.ended(r, "Failed", "error")
	elseif needs_you(bot) then
		routines.ended(r, "Asked you", "accent")
	else
		routines.ended(r, "Done", "success")
	end
	if settings.get("tell_routine") and not needs_you(bot) then
		notify(bot, bot.name .. (if bot.failed then ": a routine failed" else " ran a routine"))
	end
end

local hands: any = desk.hands

local function start(id: string): any
	local bot = state.bots[id]
	local reply: number? = nil -- the message being written
	local calls: { [string]: any } = {} -- [tool call id] = { i, tool, at }
	local requests: { [string]: (() -> ()) | boolean } = {} -- calls to our own tools omp still waits for, and what stops each
	local mode = bot.mode or "tabs"

	local function writing(): number
		local job = post.captured(bot)
		if job then
			return post.line(job)
		end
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
		if post.captured(bot) then
			return writing()
		end
		local last = bot.log[bot.n]
		if not reply and last and last.from == id and last.tools and not last.event then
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
	local worker_access = if bot.place == "container" then "Read only" else bot.access
	local tools = table.clone(workers.tools(mode, worker_access))
	table.move(routines.tools(), 1, #routines.tools(), #tools + 1, tools)
	local own = post.tools(bot.access)
	table.move(own, 1, #own, #tools + 1, tools)
	local workspace = { place = bot.place, access = bot.access, name = bot.name }
	local approval = table.clone(workers.approval(mode, worker_access))
	for _, theirs in { place.tools(workspace), grow.tools(workspace) } do
		table.move(theirs, 1, #theirs, #tools + 1, tools)
	end
	for _, more in { routines.approval, post.approval(bot.access), place.approval(workspace), grow.approval(workspace) } do
		for name, how in more do
			approval[name] = how
		end
	end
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
		tools = tools,
		approval = approval,
		window = desk.key() or "",
		team = place.about(id, bot) .. "\n\n" .. grow.about() .. "\n\n" .. post.roster(id),
		own = bot.place ~= "mac",
		container = bot.place == "container",
	}, {
		busy = function(working)
			if working then
				reply = nil
				bot.failed = nil
				if not bot.working or bot.working == WAKING then
					bot.working = BUSY[bot.n % #BUSY + 1]
				end
			elseif bot.working then
				bot.working = nil
				local job = post.captured(bot) -- then nothing here was said to the user
				if not job and not watched(id) then
					bot.unread = (bot.unread or 0) + 1
				end
				if settings.get("tell_done") and not job and not needs_you(bot) and not bot.routine then
					notify(bot, bot.name .. " is done")
				end
				end_routine(bot)
			end
			refresh(bot)
			publish_soon()
		end,
		rested = function()
			local to = bot.moving
			if to then
				bot.moving, bot.place = nil, to
			end
			if bot.place ~= workspace.place or bot.access ~= workspace.access then
				bot.agent.stop()
				bot.agent = nil
			end
			post.rested(id)
			if to then
				local location = if to == "mac" then "on the user's Mac itself" elseif to == "container" then "only in your container" else "in a space of your own"
				post.news(id, "You now work " .. location .. ". Go on with what the user asked for.")
			end
			publish_soon()
		end,
		message = function()
			reply = nil
			if bot.turn then
				bot.turn.fresh = true
			end
		end,
		text = function(delta)
			local job = post.captured(bot)
			if job and not job.i then
				return -- a turn in a group: only its last words count, and whether there are any shows at the end
			end
			local i = writing()
			local m = bot.log[i]
			-- A job's line holds the bot's latest message, not all of them.
			m.text = if job and bot.turn.fresh then delta else m.text .. delta
			if job then
				bot.turn.fresh = false
			end
			m.open = true
			touch(bot, i)
			publish_words()
		end,
		ended = function(text, err)
			local job = post.captured(bot)
			if bot.turn then
				bot.turn.said = if text ~= "" then text else bot.turn.said
				bot.turn.failed = err
			end
			if job then
				if text ~= "" and job.i then
					local m = bot.log[job.i]
					m.text, m.open = text, nil
					touch(bot, job.i)
				end
				publish_soon()
				return
			end
			if text ~= "" then
				local i = writing()
				bot.log[i].text, bot.log[i].open = text, nil
				touch(bot, i)
				headline(bot, one_line(text, 80))
			end
			if err then
				bot.failed = true
				say("**That request failed.** " .. err)
			end
			publish_soon()
		end,
		tool = function(call, name, args)
			if post.quiet(name, bot.access) then
				return
			end
			local c = add_tool(call, steps.describe(bot, name, args))
			c.command, c.jobs = steps.whole(bot, name, args), steps.jobs(name, args)
			publish_soon()
		end,
		call = function(request, name, args)
			requests[request] = true
			local function answer(text: string, failed: boolean?, image: any?)
				if requests[request] and bot.agent then
					requests[request] = nil
					bot.agent.result(request, text, failed, image)
				end
			end
			for _, mine in { place, grow } :: { any } do
				local ours, halt = mine.call(name, id, workspace, args or {}, answer)
				if ours then
					if halt and requests[request] then
						requests[request] = halt
					end
					return
				end
			end
			local text, failed = routines.call(name, id, args or {})
			if not text then
				text, failed = post.call(name, id, args or {})
			end
			if text then
				answer(text, failed)
			else
				desk.run(bot.crew.call, name, args, hands, answer)
			end
		end,
		call_gone = function(request)
			local halt = requests[request]
			requests[request] = nil
			if type(halt) == "function" then
				halt()
			end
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
			bot.agent, bot.working, bot.failed = nil, nil, true
			for _, halt in table.clone(requests) do
				if type(halt) == "function" then
					halt()
				end
			end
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
			end_routine(bot)
			if bot.turn then
				bot.turn.failed = if why then "its omp stopped" else "omp isn't installed on this Mac"
			end
			post.rested(id)
			publish_soon()
		end,
	})
end

-- Gives the bot a message, starting it when it isn't running. What the chat shows of it is the caller's.
local function deliver(id: string, bot: any, prompt: string, content: any?)
	post.own(id)
	bot.working = bot.working or (if bot.agent then BUSY[bot.n % #BUSY + 1] else WAKING)
	local ok, err = pcall(function()
		bot.agent = bot.agent or start(id)
		bot.agent.prompt(prompt, content)
	end)
	if not ok then
		bot.working, bot.failed = nil, true
		push(bot, { from = id, time = now(), text = "**I couldn't start omp.**\n\n```\n" .. tostring(err) .. "\n```" })
		end_routine(bot)
		bot.turn.failed = "its omp did not start"
		post.rested(id)
	end
	refresh(bot)
end

local function send_live(id: string, bot: any, text: string, shown: any, content: any, prompt: string)
	headline(bot, if text == "" then "Image" else one_line(text, 80))
	if bot.group then
		post.say(id, text, shown, content, prompt)
		return
	end
	close_questions(bot)
	push(bot, { from = "you", time = now(), text = text, images = shown })
	post.user(id)
	deliver(id, bot, prompt .. post.note(id, text), content)
end

-- An answer picked on a question's card.
local function answer_question(id: string, qid: string, text: string): boolean
	local bot = state.bots[id]
	text = trim(text)
	for k, o in bot.questions do
		if o.question.id == qid and text ~= "" then
			table.remove(bot.questions, k)
			o.question.status, o.question.answer = "answered", text
			touch(bot, o.i)
			headline(bot, one_line(text, 80))
			bot.crew.answered(o.question.id)
			post.answered(id, "The user answered your question " .. o.question.id .. ' ("' .. o.question.text .. '"): ' .. text, o.question.job)
			return true
		end
	end
	return false
end

local function crew_for(id: string, bot: any, saved: any): any
	return workers.new(id, bot.name, {
		changed = function()
			if state.bots[id] == bot then
				end_routine(bot)
			end
			publish_soon()
		end,
		event = function(e)
			push(bot, { from = id, time = now(), text = e.text, event = e.kind, worker = e.worker, pane = e.pane })
			publish_soon()
		end,
		tell = function(text, worker)
			post.news(id, text, worker)
			publish_soon()
		end,
		ask = function(question)
			local job = post.captured(bot)
			question.job = job and job.id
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
	bot.dirty, bot.asks, bot.questions, bot.inbox = {}, {}, {}, {}
	if bot.live and not bot.group then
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

-- A group's id and its bots'. It has a chat and members, and no omp of its own.
local function add_room(id: string, name: string, members: { string }, topic: string)
	adopt(id, { live = true, group = true, name = name, role = "Group", topic = topic, members = members, room = post.new_room(), n = 0, last = "New group", time = "", ctx = 0 }, {}, 1, nil)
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
			local job = post.captured(b)
			out["bot:" .. id] = { group = b.group, members = b.members, topic = b.topic, room = b.room, wants = b.wants,
				name = b.name, role = b.role, model = b.model, effort = b.effort, access = b.access, mode = b.mode, place = b.place,
				session = b.session, last = b.last, time = b.time, day = b.day, ctx = b.ctx, unread = b.unread, n = b.n,
				-- A job that is cut off is taken up again by itself (post.resume).
				questions = asked, crew = if b.crew then b.crew.saved() else nil, working = b.working ~= nil and not b.group and job == nil }
		end
	end
	out.order = order
	out.routines = routines.saved()
	out.post = post.saved()
	out.settings = settings.saved()
	if #models.catalog.models > 0 then
		out.models = models.catalog
	end
	return out
end

-- Brings a message that was under way when Tern stopped to rest.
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

-- The bot's own turn was cut off, and nothing else will wake it.
local function say_cut(id: string, bot: any)
	bot.cut = nil
	push(bot, { from = id, time = now(), event = "closed", text = "Tern stopped while I was working. Say “go on” and I'll pick it up." })
	publish()
end

-- A window is there with its tabs, and Tern knows the agents in them.
local settled = false

-- Sees to it that every real bot has a chat block, or that none has when the user wants none. Only a window can open one,
-- and it shows their session for a moment to do so: that would take the keys from a screen of ours, so those come first.
function sync_phone()
	if not settled or state.open or state.prefs then
		return
	elseif not settings.get("phone") then
		phone.close()
		return
	end
	local ids = {}
	for _, id in state.order do
		if state.bots[id].live then
			table.insert(ids, id)
		end
	end
	ids = phone.missing(ids)
	if #ids > 0 then
		desk.tell("tabs", "chats", ids)
	end
end

-- A window is there with its tabs: what became of the workers meanwhile. Once for each time one comes.
local tabs_back = false
local function catch_up()
	if not tabs_back or not state.ready then
		return
	end
	desk.run(function()
		for _, bot in table.clone(state.bots) do
			if bot.crew then
				bot.crew.back(hands)
			end
		end
	end)
	tern.timer(AGENTS_MS, function()
		if not tabs_back then
			return
		end
		settled = true
		sync_phone()
		desk.run(function()
			for id, bot in table.clone(state.bots) do
				if bot.crew and not bot.crew.caught_up(hands, bot.cut == true) and bot.cut then
					say_cut(id, bot)
				end
				bot.cut = nil
			end
		end)
	end)
end

-- Asks omp for its models: a model is about to be chosen, or none is known yet.
local function list_models()
	models.refresh(function()
		for _, bot in state.bots do
			if bot.live and not bot.group and not bot.model then
				bot.model = models.catalog.default
			end
		end
		fixed_due = true
		publish()
	end)
end

-- A routine's time has come.
local function run_routine(r: any)
	local bot = state.bots[r.bot]
	if bot.routine and bot.routine ~= r then
		routines.ended(bot.routine, "Done", "success") -- its workers go on, and so does what they report
	end
	bot.routine, bot.failed = r, nil
	push(bot, { from = r.bot, time = now(), event = "routine", text = "Routine: " .. one_line(r.what, 160) })
	headline(bot, one_line(r.what, 80))
	deliver(r.bot, bot, routines.prompt(r))
	publish_soon()
end

-- Everything is loaded.
local function begin()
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
		state.samples = team.routines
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
	if not place.browsers() then
		place.detect_browsers(publish_soon)
	end
	for id, bot in state.bots do
		if bot.cut and #bot.crew.rows() == 0 then
			say_cut(id, bot)
		end
	end
	grow.start({
		event = function(id, kind, text)
			if state.bots[id] then
				push(state.bots[id], { from = id, time = now(), event = kind, text = text })
				publish_soon()
			end
		end,
		tell = function(id, text)
			post.news(id, text)
			publish_soon()
		end,
		first = function()
			return state.order[1]
		end,
		quiet = function()
			for _, bot in state.bots do
				if bot.live and (bot.working or bot.turn) then
					return false
				end
			end
			return true
		end,
		changed = publish_soon,
		toast = desk.toast,
	})
	for id, bot in state.bots do
		if bot.live and not bot.group and bot.place ~= "mac" and not space(id).label then
			place.prepare(id, bot)
		end
		if bot.moved_in then
			bot.moved_in = nil
			push(bot, { from = id, time = now(), event = "space",
				text = "New: " .. bot.name .. " now works in a space of its own, away from your files. It asks when it needs a folder. To change that: Settings › Your bots" })
		end
	end
	phone.all()
	post.resume()
	routines.begin({
		free = function(id)
			local bot = state.bots[id]
			return bot ~= nil and not bot.working and not bot.turn
		end,
		run = run_routine,
		changed = publish_soon,
	})
	catch_up()
	publish()
end

-- Loads the last messages of each saved bot, one bot after the other.
local function restore(saved: any)
	if saved.models then
		models.catalog = saved.models
	end
	settings.load(saved.settings)
	routines.load(saved.routines)
	post.load(saved.post)
	local ids = saved.order or {}
	local function step(k: number)
		local id = ids[k]
		if not id then
			begin()
			return
		end
		local r = saved["bot:" .. id]
		local first = talk.tail(r.n)
		for _, i in r.questions do
			first = math.min(first, i)
		end
		for _, pin in post.pins(id) do
			first = math.min(first, pin.i)
		end
		store.page(id, first, r.n, function(messages)
			if not messages then
				state.why = "Couldn't read " .. r.name .. "'s messages."
				publish()
				return
			end
			local crew, asked = r.crew, r.questions
			r.cut = if r.working then true else nil
			if not r.group and not r.place then
				r.place, r.moved_in = "own", true -- from before bots had a place
			end
			r.crew, r.questions, r.working, r.live = nil, nil, nil, true
			if r.group then
				r.members = table.move(r.members, 1, #r.members, 1, tern.json.array())
				r.room.queue = table.move(r.room.queue, 1, #r.room.queue, 1, tern.json.array())
			end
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
			step(k + 1)
		end)
	end
	if #ids == 0 then
		add_live("monogram", data.monogram())
		state.order = { "monogram" }
		begin()
	else
		step(1)
	end
end

local function load()
	state.why, state.bots, state.order = nil, {}, {}
	store.open(snapshot, function(why)
		desk.toast("error", "Chats not saved", why)
	end, function(saved, why)
		if saved then
			restore(saved)
		else
			state.why = if why == "locked" then "Another Tern on this Mac has your bots open. Close it and try again." else why
			publish()
		end
	end)
end

tern.on("unload", function()
	for _, bot in state.bots do
		if bot.agent then
			bot.agent.stop()
		end
	end
	place.stop()
	store.close()
end)

-- Samples -----------------------------------------------------------------------------------------------------------

-- Who answers a message: in a group the first member it mentions, else Irving.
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
	return "irving"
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

local function send(value: string): boolean
	local text = trim(value)
	local id, bot = state.sel, selected()
	if text == "" and #(bot.images or {}) == 0 then
		return false
	end
	text = images.marked(bot, text)
	local shown, content, prompt = images.take(bot, text)
	talk.at(bot, nil, publish)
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

local function answer(bot: any, allowed: boolean, at: string?): boolean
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
	for _, r in state.samples do
		if r.id == id then
			r.on = not r.on
			return true
		end
	end
	return routines.flip(id)
end

-- The routine form, as pages.luau sends it: { id?, what, when }.
local function save_routine(value: string): boolean
	local f = tern.json.decode(value)
	local bot = selected()
	if not bot.live or bot.group then
		return false
	end
	local r, why = routines.save(f.id, state.sel, f.what, f.when)
	if r then
		desk.toast("success", "Routine saved", routines.label(r.when))
	else
		desk.toast("error", "Routine not saved", why)
	end
	return true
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

-- A new bot of the user's, or one a bot was allowed to add. Returns its id, or nil and why not.
local function make_bot(f: any): (string?, string?)
	local why = post.refuse_name(f.name)
	if why then
		return nil, why
	end
	local access = if table.find(data.access, f.access) then f.access else settings.get("bot_access")
	local id = next_id()
	local err = souls.ensure(id, souls.starter(f.name, f.job, f.voice, access))
	if err then
		desk.toast("error", "No SOUL.md", err)
	end
	local model = f.model or settings.get("bot_model")
	add_live(id, { name = f.name, role = if f.job == "" then "New bot" else f.job, model = if model == "" then models.catalog.default else model,
		effort = settings.get("bot_effort"), access = access, mode = known_mode(f.mode) or settings.get("bot_mode"),
		place = place.known(f.place) or settings.get("bot_place"), last = "Ready", time = "", ctx = 0 })
	table.insert(state.order, id)
	local bot = state.bots[id]
	if bot.place ~= "mac" then
		place.prepare(id, bot, function()
			if settings.get("bot_setup") and state.bots[id] == bot and bot.n == 0 then
				push(bot, { from = id, time = now(), event = "space", text = bot.name .. " is setting up its own space" })
				post.news(id, place.welcome(bot))
				publish_soon()
			end
		end)
	end
	return id, nil
end

local function make_room(name: string, members: { string }, topic: string): string
	local n = 0
	local id: string
	repeat
		n += 1
		id = "room-" .. n
	until not state.bots[id]
	add_room(id, name, table.move(members, 1, #members, 1, tern.json.array()), topic)
	table.insert(state.order, id)
	return id
end

-- The dialog's Create, as pages.luau sends it.
local function create(value: string): boolean
	local f = tern.json.decode(value)
	f.name, f.job, f.voice = trim(f.name), trim(f.job), trim(f.voice)
	local id: string?, why: string? = nil, nil
	if f.name == "" then
		why = if f.kind == "group" then "Give the group a name" else "Give the bot a name"
	elseif f.kind == "group" then
		why = post.refuse_name(f.name)
		if not why and #f.members == 0 then
			why = "Pick at least one bot"
		end
		id = if why then nil else make_room(f.name, f.members, f.job)
	else
		id, why = make_bot(f)
	end
	if not id then
		state.form = { error = why }
		return true
	end
	state.form, state.peek = nil, false
	state.created += 1
	return show(id, "chat")
end

-- What omp was started with changed. A resting bot starts anew with its next message, in the same conversation.
local function restart(bot: any)
	if not bot.agent then
		return
	elseif bot.working or bot.turn or needs_you(bot) then
		desk.toast("info", "Saved", "It applies the next time " .. bot.name .. " starts.")
		return
	end
	bot.agent.stop()
	bot.agent, bot.turn = nil, nil
	bot.crew.reset()
end

local function set_mode(value: string): boolean
	local bot, mode = selected(), known_mode(value)
	if not bot.live or bot.group or not mode or mode == bot.mode then
		return false
	end
	bot.mode = mode
	restart(bot)
	return true
end

-- Settings ----------------------------------------------------------------------------------------------------------

local function open_settings(page: string): boolean
	state.prefs = if page == "" then "chat" else page
	state.form = nil
	list_models()
	place.detect_browsers(publish_soon)
	return true
end

-- "<setting>\n<value>"
local function set_setting(value: string): boolean
	local key, text = string.match(value, "^([%w_]+)\n(.*)$")
	return key ~= nil and settings.set(key, text)
end

-- "<bot id>\n<permission>"
local function set_access(value: string): boolean
	local id, access = string.match(value, "^([^\n]+)\n(.*)$")
	local bot = if id then state.bots[id] else nil
	if not bot or not bot.live or bot.group or bot.access == access or not table.find(data.access, access) then
		return false
	end
	bot.access = access
	restart(bot)
	return true
end

-- "<bot id>\n<where>"
local function set_place(value: string): boolean
	local id, to = string.match(value, "^([^\n]+)\n(.*)$")
	local bot = if id then state.bots[id] else nil
	if not bot or not bot.live or bot.group or not place.known(to) or bot.place == to then
		return false
	end
	bot.place, bot.moving = to, nil
	if to == "container" or (to == "own" and not space(id :: string).label) then
		place.prepare(id :: string, bot)
	end
	restart(bot)
	return true
end

-- Ends a bot's process and forgets its conversation. Its workers' tabs are the user's and stay.
local function wipe(bot: any, gone: boolean)
	if bot.agent then
		bot.agent.stop()
		bot.agent = nil
	end
	for _, o in bot.questions do
		bot.crew.answered(o.question.id)
	end
	if bot.crew then
		bot.crew.reset()
	end
	bot.asks, bot.questions, bot.working, bot.cut, bot.routine = {}, {}, nil, nil, nil
	post.forget(bot.id, gone)
	store.drop(bot.id)
end

local function clear_chat(id: string): boolean
	local bot = state.bots[id]
	if not bot or not bot.live then
		return false
	end
	wipe(bot, false)
	if bot.session then
		agent.forget(id, bot.session)
		bot.session = uuid()
	end
	bot.log, bot.dirty, bot.n, bot.first, bot.lo, bot.near = {}, {}, 0, 1, nil, nil
	bot.last, bot.time, bot.day, bot.unread, bot.ctx = "Ready", "", nil, nil, 0
	refresh(bot)
	return true
end

local function delete_bot(id: string): boolean
	local bot = state.bots[id]
	local left = 0
	for _, other in state.bots do
		left += if other ~= bot and not other.group then 1 else 0
	end
	if not bot or not bot.live or left == 0 then
		return false
	end
	wipe(bot, true)
	refresh(bot)
	state.bots[id] = nil
	table.remove(state.order, table.find(state.order, id) :: number)
	routines.forget(id)
	phone.changed(id)
	agent.forget(id)
	place.forget(id)
	spaces[id] = nil
	souls.remove(id)
	if state.sel == id then
		state.sel, state.tab, state.editing, state.soul = state.order[1], "chat", false, {}
	end
	return true
end

-- Something outside the panel asks for a bot: a notification, or its chat block coming up on the desktop.
local function visit(id: string?): boolean
	if not id or not state.bots[id] then
		return false
	end
	state.prefs = nil
	local moved = show(id, "chat")
	return enter() or moved
end

local function stop(id: string)
	local bot = state.bots[id]
	if bot and bot.group and bot.live then
		post.stop_room(id, stop)
	elseif bot and bot.agent then
		if bot.turn then
			bot.turn.stopped = true
		end
		bot.agent.abort()
	end
end

local handlers: { [string]: (value: string) -> boolean } = {
	toggle = toggle,
	visit = visit,
	visit_pane = function(pane)
		return visit(phone.whose(pane :: any))
	end,
	open = function(id)
		local moved = show(id, if state.open then state.tab else "chat")
		return enter() or moved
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
	reply = function(value)
		local qid, text = string.match(value, "^([^\n]*)\n(.*)$")
		return qid ~= nil and answer_question(state.sel, qid, text :: string)
	end,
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
	rescan_browsers = function()
		place.detect_browsers(publish_soon)
		return false
	end,
	model = function(id)
		local bot = selected()
		if bot.group then
			return false
		end
		bot.model = id
		if bot.agent then
			bot.agent.model(id, bot.effort)
		end
		return true
	end,
	settings = open_settings,
	settled = function()
		state.prefs = nil
		sync_phone()
		return true
	end,
	set = set_setting,
	reset = function(key)
		settings.reset(key)
		return true
	end,
	access = set_access,
	place = set_place,
	folder_close = function(value)
		local id, path = string.match(value, "^([^\n]+)\n(.+)$")
		if id and state.bots[id] then
			place.close(id, path :: string)
		end
		return false
	end,
	space_files = function(id)
		desk.open(place.dir(id) .. "/home")
		return false
	end,
	forget = grow.forget,
	change_undo = function(id)
		grow.undo(id)
		return true
	end,
	change_reset = function()
		grow.reset()
		return true
	end,
	clear = clear_chat,
	delete = delete_bot,
	folder = function()
		desk.open(tern.plugin.data)
		return false
	end,
	site = function()
		desk.open(SITE)
		return false
	end,
	update = function()
		desk.copy(INSTALL)
		desk.toast("success", "Update command copied", "Run it in any terminal")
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
		return answer(selected(), true, at)
	end,
	deny = function(at)
		return answer(selected(), false, at)
	end,
	stop = function()
		stop(state.sel)
		return true
	end,
	-- "<bot id>": in or out of the selected group.
	member = function(id)
		return post.member(state.sel, id)
	end,
	attach = function(how)
		return images.attach(selected(), how, desk.toast, publish)
	end,
	detach = function(id)
		return images.detach(selected(), id)
	end,
	near = function(at)
		return talk.at(selected(), tonumber(at), publish)
	end,
	flip = flip,
	routine = save_routine,
	routine_now = routines.now,
	routine_remove = routines.remove,
	edit = edit_soul,
	discard = function()
		state.editing = false
		return true
	end,
	save = save_soul,
	new = function()
		if enter() then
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
local early: { [string]: (value: string) -> boolean } = {
	side = handlers.side,
	toggle = toggle,
	retry = function()
		load()
		return true
	end,
}

-- The window ------------------------------------------------------------------------------------------------------

desk.start({
	attached = function(again)
		if again then
			desk.changed()
			tabs_back = true
			catch_up()
			return
		end
		-- A new panel has nothing yet, and starts beside the terminals.
		leave()
		state.prefs = nil
		fixed_due = true
		if state.ready then
			state.on = state.on or settings.get("start")
			talk.closed(selected())
		end
	end,
	detached = function()
		tabs_back, settled = false, false
	end,
	model = function()
		return { panel = panel_model(), toggle = toggle_model() }
	end,
})

-- The bots' chats are agents to Tern too, but nobody a bot could give work to.
local all_agents = desk.hands.agents.list
desk.hands.agents.list = function(self: any): any
	local out = {}
	for _, a in all_agents(self) do
		if not phone.owns(a.pane) then
			table.insert(out, a)
		end
	end
	return out
end

local function on_event(name: string, value: any)
	if name == "back" then
		tabs_back = true
		catch_up()
		return
	end
	local handler = (if state.ready then handlers else early)[name]
	if handler and handler(value) then
		publish()
	end
end

tern.on("message", function(ev, cx)
	local data = ev.data
	if data.op == "poll" then
		if not desk.mine(ev) then
			state.on = state.on or data.on == true
		end
		desk.poll(ev, cx)
		return nil -- answered when there is something to say
	elseif not desk.mine(ev) then
		return false
	elseif data.op == "did" then
		desk.did(data)
	elseif data.op == "event" then
		on_event(data.name, data.value)
	elseif data.op == "tern" then
		if data.name == "agent_state" and phone.whose(data.ev.pane) then
			seen()
			return true
		end
		-- What happened to a pane, for the bots whose worker it is.
		for _, bot in table.clone(state.bots) do
			if bot.crew then
				desk.run(bot.crew[data.name], data.ev, hands)
			end
		end
	end
	return true
end)

-- The phone -------------------------------------------------------------------------------------------------------

phone.start({
	bot = function(id)
		if not state.ready then
			return nil
		end
		local bot = state.bots[id]
		if not bot or not bot.live then
			return false
		end
		if bot.group then
			local names = {}
			for _, member in bot.members do
				table.insert(names, state.bots[member].name)
			end
			bot.label = table.concat(names, ", ")
		else
			bot.label = models.find(bot.model).short
		end
		return bot
	end,
	send = function(id, text)
		send_live(id, state.bots[id], text, nil, nil, text)
		publish()
	end,
	answer = function(id, allowed, at)
		if answer(state.bots[id], allowed, at) then
			publish()
		end
	end,
	reply = function(id, qid, text)
		if answer_question(id, qid, text) then
			publish()
		end
	end,
	stop = function(id)
		if state.bots[id] and state.bots[id].working then
			stop(id)
			publish()
		end
	end,
	older = function(id, from, done)
		talk.reach(state.bots[id], from, done)
	end,
	enter = function()
		return settings.get("enter")
	end,
	stuck = post.stuck,
})

place.start({
	moved = function(id, to)
		state.bots[id].moving = to
	end,
	changed = function(id)
		spaces[id] = nil
		publish_soon()
	end,
})

post.start({
	bots = function()
		return state.bots
	end,
	order = function()
		return state.order
	end,
	prompt = function(id, text, pictures)
		deliver(id, state.bots[id], text, pictures)
	end,
	headline = headline,
	refresh = refresh,
	changed = publish_soon,
	watched = watched,
	news = function(room)
		if settings.get("tell_done") and not needs_you(room) then
			notify(room, room.name .. " is done")
		end
	end,
	make_bot = make_bot,
	make_room = make_room,
	one_line = one_line,
})

tern.timer(0, load)
