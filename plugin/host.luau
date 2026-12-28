--!strict
-- The controller: a screen over ompa's engine, which owns the bots (the omp half's src/engine). This says what
-- toggle.luau and panel.luau draw, and turns what the user does into requests. It runs in Tern's daemon, so the phone,
-- the workers and the notifications go on with every window closed.
--   engine.luau    the line to the engine          chats.luau     the conversations it streams
--   blocks.luau    its blocks as messages          questions.luau what a bot asks, question by question
--   desk.luau      the window they show in         phone.luau     their chats in Tern's phone app
--   workers.luau   the agents bots run in Tern tabs
--   images.luau    pictures in the composer        thumbs.luau    small ones of those in a chat
--   models.luau    omp's models                    tags.luau      how bots are called in text
--   settings.luau  the engine's settings and Tern's own
local tern = require("tern")
local data = require("./data")
local engine = require("./engine")
local settings = require("./settings")
local blocks = require("./blocks")
local chats = require("./chats")
local questions = require("./questions")
local images = require("./images")
local models = require("./models")
local workers = require("./workers")
local tags = require("./tags")
local desk = require("./desk")
local phone = require("./phone")

local one_line = blocks.one_line

local STREAM_MS = 80 -- how often a streaming reply is redrawn
local ARM_S = 0.6 -- an approval this new ignores its answer: that key was meant for something else
local AGENTS_MS = 4000 -- after opening, Tern takes a moment to know the agents in its tabs again
local SAVE_MS = 300
local BUSY = { "Thinking", "Connecting the dots", "Poking around", "Reading the room", "Following a hunch" }
local SITE = "https://ompa.dev"
local INSTALL = "tern plugin install github.com/realjesset/ompa/plugin --force"
local ENGINE_DIR = (tern.getenv("HOME") or "") .. "/.omp/agent/ompa"

local state: any = {
	ready = false, -- the team is known; until then `why` may say what is wrong, or `doing` what takes so long
	why = nil, doing = nil,
	away = false, -- the engine is gone and being started again; the team shows as it was
	on = false, -- the team list shows beside the terminals
	open = false, -- a bot's screen covers the terminals
	peek = false, -- that screen opened only to hold the New bot dialog
	sel = "", tab = "chat", side = true,
	bots = {}, order = {}, -- the engine's BotView or RoomView, by id
	routines = {},
	soul = {}, editing = false,
	form = nil, creating = false,
	want = nil, -- the bot or group just made, to open once the team has it
	prefs = nil, -- the page the settings opened on, while they are open
	learned = {},
	greeting = nil, -- what to say once a window is there: { title, text }
	back = nil, -- a message that could not be sent: its text goes back into the composer
}
local composing: { [string]: any } = {} -- [chat] = the pictures in its composer
local busy: { [string]: string } = {} -- [bot] = the word for what it is at, for as long as it is
local first_seen: { [string]: number } = {} -- [ask] = when it came
local crews: { [string]: any } = {}
local watching: string? = nil
local following = ""

local function trim(s: string): string
	return string.match(s, "^%s*(.-)%s*$") or ""
end

local function selected(): any
	return state.bots[state.sel]
end

local function composer(id: string): any
	composing[id] = composing[id] or {}
	return composing[id]
end

local function publish()
	desk.changed()
end

local streaming = false
-- For words as they stream in, and anything else that comes in bursts: many changes, one update.
local function publish_soon()
	if not streaming then
		streaming = true
		tern.timer(STREAM_MS, function()
			streaming = false
			desk.changed()
		end)
	end
end

local function sorry(title: string): (any, string?) -> ()
	return function(_, err)
		if err then
			desk.toast("error", title, err)
		end
	end
end

local function not_saved(err: string)
	desk.toast("error", "Not saved", err)
end

-- What waits for the user -------------------------------------------------------------------------------------------

-- The asks of a bot that nobody has answered yet: approvals, and all.
local function waiting(bot: any): (number, number)
	local approvals, all = 0, 0
	for _, ask in bot.asks or {} do
		if not chats.is_answered(ask.id) then
			all += 1
			approvals += if ask.body.kind == "approval" then 1 else 0
		end
	end
	return approvals, all
end

local function needs_you(bot: any): boolean
	local _, all = waiting(bot)
	return all > 0
end

-- The members of a group that can't go on there without the user: their steps are in their own chats.
local function stuck(room: any): { any }
	local out = tern.json.array()
	local who = if room.writing then state.bots[room.writing] else nil
	if who and needs_you(who) then
		table.insert(out, { id = who.id, name = who.name })
	end
	return out
end

-- The window posts it, and only while Tern is in the background.
local function notify(id: string, title: string, body: string)
	desk.tell("tabs", "notify", { id = id, title = title, body = body, sound = settings.get("tell_sound") })
end

-- Whether Tern has a chat block of this bot's: Tern itself then says when the bot waits, here and on the phone.
local function on_phone(id: string): boolean
	return settings.get("phone") and #phone.missing({ id }) == 0
end

-- Models ----------------------------------------------------------------------------------------------------------

local function toggle_model(): any
	local wait, unread = 0, 0
	for _, bot in state.bots do
		wait += if needs_you(bot) then 1 else 0
		unread += bot.unread or 0
	end
	return { on = state.on, waiting = wait, unread = unread }
end

local function working(bot: any): string?
	if state.away then
		return "Starting again"
	elseif bot.kind == "room" then
		local who = if bot.writing then state.bots[bot.writing] else nil
		return if who then who.name .. " is writing" else nil
	end
	return if bot.state ~= "ready" then busy[bot.id] else nil
end

-- What it last said, or what it wants.
local function headline(bot: any): string
	for _, ask in bot.asks or {} do
		if not chats.is_answered(ask.id) then
			return one_line(if ask.body.kind == "approval" then ask.body.title else questions.card(ask).text, 80)
		end
	end
	return if bot.line ~= "" then bot.line elseif bot.kind == "room" then "New group" else "Ready"
end

local function model_of(bot: any): any
	local m = models.find(bot.model or models.catalog.default)
	-- What omp's own default turned out to be.
	return if not bot.model and bot.runs then { id = m.id, label = bot.runs, short = (string.gsub(bot.runs, "^Claude ", "")) } else m
end

-- What the panel draws of each bot, without its conversation.
local function summaries(): any
	local out = {}
	for id, b in state.bots do
		local group = b.kind == "room"
		local needs = needs_you(b)
		local approvals, all = waiting(b)
		local at_work = working(b)
		local C = chats.find(id)
		local s: any = { name = b.name, tag = b.tag, unread = if b.unread > 0 then b.unread else nil, last = headline(b), working = at_work, asking = needs, questions = all - approvals,
			time = if b.at > 0 then blocks.clock(b.at) else "", day = if b.at > 0 then blocks.day(b.at) else nil,
			-- Not known before the engine has sent the chat.
			count = if C and C.loaded then C.n else -1, workers = if crews[id] then crews[id].rows() else tern.json.array() }
		if group then
			s.group, s.role, s.topic, s.members, s.stuck = true, "Group", b.topic, b.members, stuck(b)
			s.status = if #s.stuck > 0 then "warning" elseif at_work then "pending" else "success"
		else
			local m = model_of(b)
			s.role, s.access, s.place, s.folders = b.role, b.access, b.place, b.folders
			s.where = if b.place == "computer" then "on " .. b.where elseif b.where == "a space of its own" then "in " .. b.where else b.where
			s.model, s.model_label, s.model_short, s.effort = m.id, m.label, m.short, b.effort or models.catalog.effort or "high"
			s.status = if needs then "warning" elseif at_work then "pending" else "success"
			s.ctx = (b.context or 0) / 100
		end
		out[id] = s
	end
	return out
end

local DAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

-- The engine counts days from Sunday, 0; here Monday is 1 and Sunday 7.
local function days_of(when: any): string
	local out = ""
	for d = 1, 7 do
		if table.find(when.days, d % 7) then
			out ..= d
		end
	end
	return out
end

local function when_label(when: any): string
	if when.every then
		local n = when.every
		if n % 1440 == 0 then
			return if n == 1440 then "Every day" else "Every " .. n // 1440 .. " days"
		elseif n % 60 == 0 then
			return if n == 60 then "Every hour" else "Every " .. n // 60 .. " hours"
		end
		return "Every " .. n .. " min"
	end
	local days = days_of(when)
	local names = if days == "1234567" then "Daily" elseif days == "12345" then "Weekdays" elseif days == "67" then "Weekends" else nil
	if not names then
		local list = {}
		for d in string.gmatch(days, "%d") do
			table.insert(list, DAYS[tonumber(d) :: number])
		end
		names = table.concat(list, ", ")
	end
	return names .. " " .. when.at
end

local function moment(ms: number): string
	return if blocks.day(ms) == chats.today() then blocks.clock(ms) else os.date("%a %H:%M", ms // 1000) :: string
end

local function routine_rows(): any
	local out = tern.json.array()
	for _, r in state.routines do
		table.insert(out, { id = r.id, bot = r.bot, what = r.name, task = r.task, on = r.on, when = when_label(r.when),
			spec = if r.when.every then { every = r.when.every } else { at = r.when.at, days = days_of(r.when) },
			next = if r.on then "Next " .. moment(r.next) else nil, last = if r.last then moment(r.last) else "Never", tone = if r.last then "success" else "muted" })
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
	return { models = tern.json.array(table.clone(models.catalog.models)), providers = tern.json.array(table.clone(models.catalog.providers)),
		efforts = data.efforts, access = data.access, places = data.places, own_ideas = data.own_ideas, work_ideas = data.work_ideas }
end

local function panel_model(): any
	if not state.ready then
		return { ready = false, why = state.why, doing = state.doing, on = state.on, open = false, side = true }
	end
	local leaves: any = {}
	if state.soul.text then
		leaves.soul = { kind = "markdown", text = state.soul.text }
	end
	return {
		ready = true,
		settings = settings.values(),
		prefs = if state.prefs then { page = state.prefs, defaults = settings.defaults, version = engine.version, data = ENGINE_DIR, learned = state.learned, mac = tern.runtime.os == "macos" } else nil,
		on = state.on,
		open = state.open,
		sel = state.sel,
		tab = state.tab,
		side = state.side,
		today = chats.today(),
		order = state.order,
		bots = summaries(),
		-- Only a bot's screen needs these, and what the panel is told at once must stay small: it gets 50 ms by the clock.
		fixed = if state.open or state.prefs then fixed() else nil,
		feed = if state.open then chats.feed(state.sel, leaves) else nil,
		routines = routine_rows(),
		soul = { text = state.soul.text, error = state.soul.error, loading = state.soul.loading, editing = state.editing },
		images = images.previews(composer(state.sel)),
		attaching = composer(state.sel).attaching == "pick",
		form = state.form,
		back = state.back,
		nativeLeaves = leaves,
	}
end

-- Which chats the engine streams --------------------------------------------------------------------------------------

-- The open one, while a window shows it. Being watched also marks it read.
local function sync_watch(again: boolean?)
	local want = if state.ready and state.open and desk.here() then state.sel else nil
	if engine.up() and (want ~= watching or again) then
		watching = want
		if want then
			chats.get(want)
			chats.asks(want, state.bots[want].asks or {})
		end
		engine.ask("watch", { to = want or tern.json.null, blocks = true })
	end
end

local function sync_follow()
	if not engine.up() or not state.ready then
		return
	end
	local ids = tern.json.array()
	for _, id in phone.ids() do
		if state.bots[id] then
			table.insert(ids, id)
			chats.get(id)
			chats.asks(id, state.bots[id].asks or {})
		end
	end
	local list = table.concat(ids, "\n")
	if list ~= following then
		following = list
		engine.ask("follow", { to = ids })
	end
end

local function forget_chat(id: string)
	if id ~= state.sel and #phone.panes(id) == 0 then
		chats.drop(id)
	end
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

-- Covers the terminals with the selected bot's screen.
local function enter(): boolean
	if state.open then
		return false
	end
	state.on, state.open = true, true
	sync_watch()
	seen()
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
	sync_watch()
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
	local id = state.sel
	state.soul = { loading = true }
	engine.ask("soul", { bot = id }, function(text, err)
		if state.sel == id and state.tab == "soul" and not state.editing then
			state.soul = { text = if err then nil else text, error = err }
			publish()
		end
	end)
end

local function show(id: string, tab: string): boolean
	if not state.bots[id] or (id == state.sel and tab == state.tab) then
		return false
	end
	local before = state.sel
	state.sel, state.tab, state.editing, state.soul = id, tab, false, {}
	if id ~= before then
		chats.closed(before)
		forget_chat(before)
		sync_watch()
	end
	seen()
	if tab == "soul" and selected().kind == "bot" then
		load_soul()
	end
	return true
end

local function edit_soul(): boolean
	if state.tab ~= "soul" or not state.soul.text then
		return false
	end
	state.editing = true
	return true
end

local function save_soul(text: string): boolean
	if not state.editing then
		return false
	end
	local bot = selected()
	engine.ask("soul", { bot = bot.id, text = text }, function(kept, err)
		if err then
			not_saved(err)
			return
		end
		desk.toast("success", "Saved", bot.name .. "'s character")
		if state.sel == bot.id and state.tab == "soul" then
			state.editing, state.soul = false, { text = kept }
			publish()
		end
	end)
	return false
end

-- Workers in tabs -------------------------------------------------------------------------------------------------------

local saving = false
local function save_workers()
	if not saving then
		saving = true
		tern.timer(SAVE_MS, function()
			saving = false
			local out = {}
			for id, crew in crews do
				out[id] = crew.saved()
			end
			tern.kv.set("workers", out)
		end)
	end
end

local function hire(bot: any)
	local id = bot.id
	local saved = (tern.kv.get("workers") or {})[id]
	crews[id] = workers.new(id, bot.name, {
		changed = function()
			save_workers()
			publish_soon()
		end,
		wake = function(title, line, prompt, about)
			engine.ask("wake", { bot = id, about = about, name = title, text = line, prompt = prompt }, nil, "always")
		end,
		owner = function(pane)
			for other, crew in crews do
				if other ~= id and crew.owns(pane) then
					return state.bots[other].name
				end
			end
			return nil
		end,
		apart = function()
			return state.bots[id] == nil or state.bots[id].place ~= "computer"
		end,
	}, saved)
end

local calls: { [string]: boolean } = {} -- calls of the engine's that wait for their answer

local function called(news: any)
	local crew = crews[news.bot]
	calls[news.id] = true
	local function answer(text: string, failed: boolean?, goes: { string }?)
		if calls[news.id] then
			calls[news.id] = nil
			engine.ask("did", { id = news.id, text = text, failed = failed == true, goes = if goes and #goes > 0 then goes else nil })
		end
	end
	if crew then
		desk.run(crew.call, news.tool, news.args or {}, desk.hands, answer)
	else
		answer("That bot is not on the team any more", true)
	end
end

-- The team ----------------------------------------------------------------------------------------------------------------

local tabs_back = false
-- A window is there with its tabs, and Tern knows the agents in them.
local settled = false

-- Sees to it that every bot has a chat block, or that none has when the user wants none. Only a window can open one,
-- and it shows their session for a moment to do so: that would take the keys from a screen of ours, so those come first.
function sync_phone()
	if not settled or not state.ready or state.open or state.prefs then
		return
	elseif not settings.get("phone") then
		phone.close()
		return
	end
	local ids = phone.missing(state.order)
	if #ids > 0 then
		desk.tell("tabs", "chats", ids)
	end
end

-- A window is there with its tabs: what became of the workers meanwhile. Once for each time one comes.
local function catch_up()
	if not tabs_back or not state.ready then
		return
	end
	desk.run(function()
		for _, crew in table.clone(crews) do
			crew.back(desk.hands)
		end
	end)
	tern.timer(AGENTS_MS, function()
		if not tabs_back then
			return
		end
		settled = true
		sync_phone()
		desk.run(function()
			for _, crew in table.clone(crews) do
				crew.caught_up(desk.hands)
			end
		end)
	end)
end

-- Whether the turn of the open chat that just ended was the user's: not one for another bot or a group.
local function was_yours(id: string): boolean
	local C = chats.find(id)
	for i = if C then C.total else 0, if C then C.first else 1, -1 do
		local m = C.log[i]
		if m and m.from == "you" then
			return true
		elseif m and m.event == "mail" and not m.answer and m.bid == id then
			return false
		end
	end
	return true
end

local function take_team(team: any)
	local was = state.bots
	state.bots, state.order, state.routines = {}, tern.json.array(), team.routines
	settings.take(team.settings)
	local open: { [string]: boolean } = {}
	for _, list in { team.bots, team.rooms } do
		for _, view in list do
			state.bots[view.id] = view
			table.insert(state.order, view.id)
		end
	end
	for id, bot in state.bots do
		local old = was[id]
		for _, ask in bot.asks or {} do
			open[ask.id] = true
			first_seen[ask.id] = first_seen[ask.id] or os.clock()
		end
		if bot.kind == "bot" then
			if not crews[id] then
				hire(bot)
			end
			if bot.state == "ready" then
				busy[id] = nil
			else
				busy[id] = if not bot.runs then "Waking up" elseif busy[id] and busy[id] ~= "Waking up" then busy[id] else BUSY[math.random(#BUSY)]
			end
			if old and #old.asks > 0 and #bot.asks == 0 then
				desk.tell("tabs", "unnotify", id)
			end
			-- The engine doesn't tell of the chat it knows to be open; it can't know that Tern is in the background.
			if old and old.state == "working" and bot.state == "ready" and watching == id and settings.get("tell_done") and was_yours(id) then
				notify(id, bot.name .. " is done", bot.line)
			end
		end
	end
	for id in table.clone(first_seen) do
		if not open[id] then
			first_seen[id] = nil
		end
	end
	chats.keep(open)
	questions.keep(open)
	for id in table.clone(crews) do
		if not state.bots[id] then
			crews[id] = nil
			save_workers()
		end
	end
	for id in was do
		if not state.bots[id] then
			chats.drop(id)
			composing[id], busy[id] = nil, nil
			desk.tell("tabs", "unnotify", id)
			phone.changed(id)
		end
	end
	if not state.bots[state.sel] then
		state.sel, state.tab, state.editing, state.soul = state.order[1], "chat", false, {}
	end
	for id, bot in state.bots do
		chats.asks(id, bot.asks or {})
		if bot.kind == "room" or bot.state == "ready" then
			chats.unsent(id)
		end
		phone.changed(id)
	end
	if state.want and state.bots[state.want] then
		local id = state.want
		state.want = nil
		show(id, "chat")
	end
end

-- The engine --------------------------------------------------------------------------------------------------------------

-- Asks omp for its models: a model is about to be chosen, or none is known yet.
local function list_models()
	models.refresh(function()
		fixed_due = true
		publish()
	end)
end

local function greet()
	if state.greeting and desk.here() then
		desk.toast("success", state.greeting[1], state.greeting[2])
		state.greeting = nil
	end
end

local imported = false
-- What ompa 0.5 left in this plugin's folder. The engine takes it once.
local function import()
	if imported then
		return
	end
	engine.ask("import", { dir = tern.plugin.data }, function(came, err)
		if err then
			desk.toast("error", "Your earlier bots did not come along", err)
			return
		end
		imported = true
		if type(came) == "table" then
			settings.import(came.settings)
			local n, rooms = #came.bots, #came.rooms
			if n + rooms > 0 then
				state.greeting = { "Your bots came along", n .. (if n == 1 then " bot" else " bots") .. (if rooms > 0 then " and " .. rooms .. (if rooms == 1 then " group" else " groups") else "")
					.. ", with their chats. They now also open in omp: type /bots there." }
				greet()
			end
			sync_phone()
			publish()
		end
	end)
end

local function told(news: any)
	local bot = state.bots[news.id]
	if not bot then
		return
	elseif news.what == "needs" then
		if settings.get("tell_needs") and not on_phone(news.id) then
			notify(news.id, bot.name .. " needs you", news.text)
		end
	elseif news.what == "done" then
		if settings.get("tell_done") then
			notify(news.id, bot.name .. " is done", news.text)
		end
	elseif settings.get("tell_routine") then
		notify(news.id, bot.name .. " runs a routine", news.text)
	end
end

local hear: { [string]: (news: any) -> () } = {
	team = function(news)
		take_team(news.team)
		sync_watch()
		sync_follow()
		sync_phone()
		publish_soon()
	end,
	feed = chats.take,
	call = called,
	uncall = function(news)
		calls[news.id] = nil
	end,
	tell = told,
}

local function start_engine()
	engine.start({
		up = function(hello)
			local first = not state.ready
			state.ready, state.why, state.doing, state.away = true, nil, nil, false
			take_team(hello.team)
			watching, following = nil, ""
			engine.ask("offer", { tools = workers.tools, guide = tern.fs.read("guide.md") })
			import()
			sync_watch(true)
			sync_follow()
			if first then
				state.on = state.on or settings.get("start")
				if #models.catalog.models == 0 then
					list_models()
				end
				phone.all()
				catch_up()
			end
			publish()
		end,
		down = function()
			table.clear(calls)
			state.away = state.ready
			publish()
		end,
		failed = function(why)
			table.clear(calls)
			leave()
			state.prefs = nil
			state.ready, state.away, state.why, state.doing = false, false, why, nil
			publish()
		end,
		doing = function(what)
			state.doing = what
			publish()
		end,
		news = function(news)
			local handler = hear[news.ev]
			if handler then
				handler(news)
			end
		end,
	})
end

tern.on("unload", engine.stop)

-- What the user does --------------------------------------------------------------------------------------------------
-- Each handler returns whether it changed what shows. What the engine does with a request shows with its news.

local function send_to(id: string, text: string, shown: any, content: any)
	local row = chats.sending(id, text, shown)
	engine.ask("send", { to = id, text = text, images = content }, function(_, err)
		if err then
			chats.unsent(id, row)
			desk.toast("error", "Not sent", err)
			-- The pictures are gone from the composer, and so are their names.
			state.back = { id = id, text = trim((string.gsub(text, "%[Image #%d+%]", ""))), n = (if state.back then state.back.n else 0) + 1 }
			publish()
		else
			row.taken = true
		end
	end, "once")
end

local function send(value: string): boolean
	local text = trim(value)
	local id = state.sel
	local box = composer(id)
	if text == "" and #(box.images or {}) == 0 then
		return false
	end
	text = images.marked(box, text)
	local shown, content = images.take(box)
	chats.at(id, nil)
	send_to(id, text, shown, content)
	return true
end

-- Sends an answer. Until the engine has let go of the ask, it shows as answered here.
local function give(ask: any, value: any)
	local id = ask.bot
	chats.answered(ask.id, true)
	chats.again(id)
	phone.changed(id)
	engine.ask("answer", { ask = ask.id, value = value }, function(first, err)
		if err then
			chats.answered(ask.id, false)
			if ask.toolCallId then
				chats.said(ask.toolCallId, nil)
			end
			chats.again(id)
			phone.changed(id)
			desk.toast("error", "Not answered", err)
			publish()
		elseif first == false then
			if ask.toolCallId then
				chats.said(ask.toolCallId, nil)
			end
			desk.toast("info", "Answered already", "Another screen was faster, or it no longer waits.")
		end
	end)
end

-- Allows or denies the step waiting at `at` ("message.step"), or the oldest one.
local function approve(id: string, yes: boolean, at: string?): boolean
	local C, bot = chats.find(id), state.bots[id]
	for _, open in if C and bot then C.asks else {} do
		if at == nil or at == "" or at == open.at then
			local ask: any = nil
			for _, one in bot.asks do
				ask = if one.id == open.id then one else ask
			end
			if not ask or os.clock() - (first_seen[open.id] or 0) < ARM_S then
				return false
			end
			chats.said(open.tool.call, if yes then "once" else "denied")
			give(ask, if yes then "once" else "deny")
			return true
		end
	end
	return false
end

local function reply(id: string, qid: string, chosen: { number }, words: string): boolean
	local ask_id, current = questions.of(qid)
	local bot = state.bots[id]
	for _, ask in if current and bot then bot.asks else {} do
		if ask.id == ask_id then
			local came = questions.answer(ask, chosen, words)
			if came.why then
				desk.toast("warning", came.why)
				return false
			elseif came.done then
				give(ask, came.value)
			else
				chats.again(id)
				phone.changed(id)
			end
			return true
		end
	end
	return false
end

local function places_in(list: string): { number }
	local out = {}
	for k in string.gmatch(list, "%d+") do
		table.insert(out, tonumber(k) :: number)
	end
	return out
end

local function find_routine(id: string?): any
	for _, r in state.routines do
		if r.id == id then
			return r
		end
	end
	return nil
end

-- The routine form, as pages.luau sends it: { id?, what, when }.
local function save_routine(value: string): boolean
	local f = tern.json.decode(value)
	local when: any = { every = f.when.every }
	if not f.when.every then
		local days = tern.json.array()
		for d in string.gmatch(f.when.days, "%d") do
			table.insert(days, tonumber(d) :: number % 7)
		end
		when = { at = if #f.when.at == 4 then "0" .. f.when.at else f.when.at, days = days }
	end
	-- A name that isn't just the start of its old task was chosen, and stays.
	local old = find_routine(f.id)
	local start = if old then string.gsub(old.name, "…$", "") else ""
	local name = if old and string.sub(one_line(old.task, 200), 1, #start) ~= start then old.name else nil
	engine.ask("saveRoutine", { id = f.id, bot = if old then old.bot else state.sel, name = name, task = f.what, when = when }, function(r, err)
		if err then
			desk.toast("error", "Routine not saved", err)
		else
			desk.toast("success", "Routine saved", when_label(r.when))
		end
	end)
	return false
end

local function routine(id: string, change: any): boolean
	change.id = id
	engine.ask("routine", change, sorry("The routine did not change"))
	return false
end

-- The dialog's Create, as pages.luau sends it.
local function create(value: string): boolean
	if state.creating then
		return false
	end
	local f = tern.json.decode(value)
	state.creating = true
	local function made(id: string?, err: string?)
		state.creating = false
		if err then
			state.form = if state.form then { error = err } else nil
		else
			state.form, state.peek = nil, false
			if state.bots[id] then
				show(id :: string, "chat")
			else
				state.want = id
			end
		end
		publish()
	end
	if f.kind == "group" then
		engine.ask("createRoom", { name = f.name, topic = f.job, members = tern.json.array(f.members) }, made)
	else
		local bot = { name = f.name, role = f.job, voice = if trim(f.voice) ~= "" then f.voice else nil, model = f.model, access = f.access, place = f.place }
		engine.ask("createBots", { bots = { bot } }, function(ids, err)
			made(if ids then ids[1] else nil, err)
		end)
	end
	return false
end

-- "<bot id>\n<value>"
local function pair(value: string): (any, string)
	local id, text = string.match(value, "^([^\n]+)\n(.*)$")
	return if id then state.bots[id] else nil, text or ""
end

local function edit(bot: any, change: any): boolean
	if bot and bot.kind == "bot" then
		change.bot = bot.id
		engine.ask("edit", change, sorry("Not changed"))
	end
	return false
end

local function learned(forget: any)
	engine.ask("learned", { forget = forget }, function(all, err)
		if err then
			desk.toast("error", "Not changed", err)
			return
		end
		state.learned = tern.json.array()
		for _, l in all do
			table.insert(state.learned, { kind = l.kind, name = l.name, about = l.about, by = l.by })
		end
		publish()
	end)
end

local function open_settings(page: string): boolean
	state.prefs = if page == "" then "chat" else page
	state.form = nil
	list_models()
	learned(nil)
	return true
end

-- In or out of the selected group.
local function member(id: string): boolean
	local room = selected()
	if room.kind ~= "room" then
		return false
	end
	local list = tern.json.array()
	for _, other in room.members do
		if other ~= id then
			table.insert(list, other)
		end
	end
	if #list == #room.members then
		table.insert(list, id)
	end
	engine.ask("members", { room = room.id, members = list }, sorry("Not changed"))
	return false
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
	engine.ask("stop", { to = id }, sorry("Not stopped"))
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
	-- "<question>\n<places of the options chosen>\n<words>": with neither, the question is skipped.
	reply = function(value)
		local qid, chosen, words = string.match(value, "^([^\n]*)\n([^\n]*)\n(.*)$")
		return qid ~= nil and reply(state.sel, qid, places_in(chosen :: string), words :: string)
	end,
	-- The first event of a panel that just started. Tern can restart one by itself (its Reload button, after stopping
	-- it), and what was sent only once is gone with the old one: the next update carries all of it again.
	hello = function()
		fixed_due = true
		chats.closed(state.sel)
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
		return edit(selected(), { model = id })
	end,
	effort = function(id)
		return edit(selected(), { effort = id })
	end,
	settings = open_settings,
	settled = function()
		state.prefs = nil
		sync_phone()
		return true
	end,
	-- "<setting>\n<value>"
	set = function(value)
		local key, text = string.match(value, "^([%w_]+)\n(.*)$")
		return key ~= nil and settings.set(key, text :: string, not_saved)
	end,
	reset = function(key)
		settings.reset(key, not_saved)
		return true
	end,
	access = function(value)
		local bot, access = pair(value)
		return edit(bot, { access = access })
	end,
	place = function(value)
		local bot, place = pair(value)
		return edit(bot, { place = place })
	end,
	folder_close = function(value)
		local bot, path = pair(value)
		local keep = tern.json.array()
		for _, folder in if bot then bot.folders or {} else {} do
			if folder.path ~= path then
				table.insert(keep, folder.path)
			end
		end
		if bot then
			engine.ask("folders", { bot = bot.id, keep = keep }, sorry("The folder is still open"))
		end
		return false
	end,
	space_files = function(id)
		local dir = ENGINE_DIR .. "/bots/" .. id .. "/space"
		if tern.fs.exists(dir) then
			desk.open(dir)
		else
			desk.toast("info", "Nothing there yet", "Its space is made with its first command.")
		end
		return false
	end,
	-- "<skill or tool>/<name>"
	forget = function(value)
		local kind, name = string.match(value, "^(%a+)/(.+)$")
		if kind then
			learned({ { kind = kind, name = name } })
		end
		return false
	end,
	clear = function(id)
		if state.bots[id] and state.bots[id].kind == "bot" then
			engine.ask("fresh", { bot = id }, function(_, err)
				if err then
					desk.toast("error", "Chat not cleared", err)
				elseif id == watching then
					sync_watch(true)
				end
			end)
		end
		return false
	end,
	delete = function(id)
		engine.ask("remove", { id = id }, sorry("Not deleted"))
		return false
	end,
	folder = function()
		desk.open(ENGINE_DIR)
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
	allow = function(at)
		return approve(state.sel, true, at)
	end,
	deny = function(at)
		return approve(state.sel, false, at)
	end,
	stop = function()
		stop(state.sel)
		return false
	end,
	member = member,
	attach = function(how)
		if selected().kind == "room" then
			if how == "pick" then
				desk.toast("info", "Pictures go to one bot", "Send it in that bot's own chat.")
			end
			return false
		end
		return images.attach(composer(state.sel), how, desk.toast, publish)
	end,
	detach = function(id)
		return images.detach(composer(state.sel), id)
	end,
	near = function(at)
		chats.at(state.sel, tonumber(at))
		return true
	end,
	flip = function(id)
		local r = find_routine(id)
		return r ~= nil and routine(id, { on = not r.on })
	end,
	routine = save_routine,
	routine_now = function(id)
		return routine(id, { run = true })
	end,
	routine_remove = function(id)
		return routine(id, { remove = true })
	end,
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

-- What works before the team is there.
local early: { [string]: (value: string) -> boolean } = {
	side = handlers.side,
	toggle = toggle,
	retry = function()
		state.why = nil
		engine.connect()
		return true
	end,
}

-- The window ------------------------------------------------------------------------------------------------------

desk.start({
	attached = function(again)
		if again then
			desk.changed()
			tabs_back = true
			sync_watch()
			catch_up()
			return
		end
		-- A new panel has nothing yet, and starts beside the terminals.
		leave()
		state.prefs = nil
		fixed_due = true
		if state.ready then
			state.on = state.on or settings.get("start")
			chats.closed(state.sel)
		end
	end,
	detached = function()
		tabs_back, settled = false, false
		sync_watch()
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
		greet()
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
			if state.ready then
				seen()
			end
			return true
		end
		-- What happened to a pane, for the bots whose worker it is.
		for _, crew in table.clone(crews) do
			desk.run(crew[data.name], data.ev, desk.hands)
		end
	end
	return true
end)

-- The chats ---------------------------------------------------------------------------------------------------------

local function by_tag(tag: string): string?
	for _, id in state.order do
		if state.bots[id].tag == tag then
			return id
		end
	end
	return nil
end

chats.start({
	cast = function(id)
		local bot = state.bots[id]
		return {
			id = id, name = bot.name, group = bot.kind == "room",
			member = function(name)
				local other = by_tag(tags.of(name))
				return if other and state.bots[other].kind == "bot" then other else nil
			end,
			tagged = by_tag,
			name_of = function(other)
				return state.bots[other].name
			end,
			pane = function(title)
				return if crews[id] then crews[id].tab(title) else nil
			end,
			arrived = function()
				chats.pictures(id)
			end,
		}
	end,
	changed = function(id)
		phone.changed(id)
		if id == state.sel and state.open then
			publish_soon()
		end
	end,
	rewatch = function(id)
		if id == watching then
			sync_watch(true)
		end
	end,
})

-- The phone -------------------------------------------------------------------------------------------------------

phone.start({
	bot = function(id)
		if not state.ready then
			return nil
		end
		local bot = state.bots[id]
		if not bot then
			return false
		end
		local C = chats.get(id)
		C.name, C.role, C.group, C.working = bot.name, bot.role, bot.kind == "room", working(bot)
		if C.group then
			local names = {}
			for _, other in bot.members do
				table.insert(names, state.bots[other].name)
			end
			C.label = table.concat(names, ", ")
		else
			C.label = model_of(bot).short
		end
		return C
	end,
	send = function(id, text)
		send_to(id, text, nil, nil)
		publish()
	end,
	answer = function(id, yes, at)
		if approve(id, yes, at) then
			publish()
		end
	end,
	reply = function(id, qid, chosen, words)
		if reply(id, qid, chosen, words) then
			publish()
		end
	end,
	stop = function(id)
		if state.bots[id] and working(state.bots[id]) then
			stop(id)
		end
	end,
	older = chats.earlier,
	shown = sync_follow,
	enter = function()
		return settings.get("enter")
	end,
	stuck = function(id)
		return if state.bots[id].kind == "room" then stuck(state.bots[id]) else {}
	end,
})

tern.timer(0, start_engine)
