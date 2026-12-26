--!strict
-- The window half: draws what host.luau says, passes on what you do and what Tern's agents do, and does what only a
-- window can (tabs, agents, notifications). The bots themselves run in Tern's daemon and go on without a window.
-- desk.luau is the other end of the line: this side always leaves one call open there and gets news as its answer.
local tern = require("tern")

local AGAIN_MS = 1000 -- after a failed call
local QUIET = 5 -- failed calls before it is worth telling: at a start the line takes a moment
local BUSY_MS = 5000 -- another window has the bots: ask again
local HIDDEN = "ompa" -- the session that holds the bots' chats for the phone
local CHAT = "ompa.chat"

local me = string.format("%x-%x", os.time(), math.random(0, 0x7FFFFFFF))
local link = "wait" -- up, busy (another window has them), down (no host half) or wait
local failures = 0
local why: string? = nil
local on = false -- the list was asked for before the bots were there
local open = false -- a bot's screen covers the terminals
local home: number? = nil -- the tab it covers
local shown: number? = nil -- the last session shown that isn't ours
local started = false -- Tern has restored the window's tabs

local function current_tab(cx: any): number?
	local pane = cx.session:focused()
	return if pane then cx.session:tab_of(pane) else nil
end

local function plain()
	tern.ui.update("panel", { ready = false, why = if link == "busy" then "locked" else why, on = on, open = false, side = true })
	tern.ui.update("toggle", { on = on, waiting = 0, unread = 0 })
end

-- To the host half --------------------------------------------------------------------------------------------------

local poll: (cx: any, take: boolean?) -> ()

local function say(cx: any, data: any)
	if link == "up" then
		data.me = me
		cx.hosts:send("local", data):next(function(taken)
			-- What you do must not get lost: once more, when the line had a moment to come back.
			if not taken and data.op == "event" and not data.again then
				data.again = true
				tern.timer(AGAIN_MS, function(later)
					say(later, data)
				end)
			end
		end)
	end
end

local function event(cx: any, name: string, value: any)
	say(cx, { op = "event", name = name, value = value })
end

-- The bots' chats for the phone -------------------------------------------------------------------------------------

local function is_chat(cx: any, pane: number): boolean
	local info = cx.session:pane(pane)
	return info ~= nil and info.block == CHAT
end

-- Shows a session that isn't ours: the last one, else any, else a new one.
local function back(cx: any)
	local other: number? = nil
	for _, s in cx.session:sessions() do
		if s.id == shown then
			cx.sessions:switch(s.id)
			return
		elseif s.name ~= HIDDEN then
			other = other or s.id
		end
	end
	if other then
		cx.sessions:switch(other)
	else
		cx.sessions:create({})
	end
end

-- Opens a chat block for each of `ids` in our session, and leaves the window as it was: all within one frame.
local function open_chats(cx: any, ids: { string })
	local from = cx.sessions:current()
	local ours = nil
	for _, s in cx.session:sessions() do
		if s.name == HIDDEN then
			ours = s.id
		end
	end
	local spare: number? = nil
	if ours then
		cx.sessions:switch(ours)
	else
		cx.sessions:create({ name = HIDDEN })
		spare = cx.session:focused()
	end
	for _, id in ids do
		cx:new_block(CHAT, { id }, "tab", { focus = false })
	end
	if spare then
		cx.layout:close(spare)
	end
	if from and from.name ~= HIDDEN then
		cx.sessions:switch(from.id)
	else
		back(cx)
	end
end

-- What host.luau may have the window do -----------------------------------------------------------------------------

local ALLOWED: { [string]: { [string]: boolean } } = {
	agents = { list = true, transcript = true, try_ask = true },
	layout = { new_tab = true, name_tab = true, close = true },
	session = { tab_of = true, pane = true, read = true },
}
local OWN: { [string]: (cx: any, ...any) -> any } = {
	notify = function(cx, note)
		return cx:notify(note)
	end,
	unnotify = function(cx, id)
		return cx:remove_notification(id)
	end,
	seen = function(cx, pane)
		return cx.session:clear_alert(pane)
	end,
	chats = open_chats,
}

local function perform(cx: any, call: any)
	local ok, value = pcall(function(): any
		if call.space == "tabs" then
			return OWN[call.fn](cx, table.unpack(call.args))
		end
		assert(ALLOWED[call.space] and ALLOWED[call.space][call.fn], "not allowed")
		local space = cx[call.space]
		return space[call.fn](space, table.unpack(call.args))
	end)
	if call.id then
		say(cx, { op = "did", id = call.id, ok = ok, value = if ok then value else tostring(value) })
	elseif not ok then
		tern.log.warn("ompa: " .. call.fn .. ": " .. tostring(value))
	end
end

-- The open call -----------------------------------------------------------------------------------------------------

local function later(ms: number)
	tern.timer(ms, function(cx)
		poll(cx)
	end)
end

function poll(cx: any, take: boolean?)
	cx.hosts:send("local", { op = "poll", me = me, take = take, on = on }):next(function(answer, err, next_cx)
		if err or not answer then
			failures += 1
			link, open = "down", false
			why = if failures > QUIET then "Tern's background service didn't answer: " .. tostring(err) else nil
			plain()
			later(AGAIN_MS)
			return
		elseif answer.busy then
			link, open = "busy", false
			plain()
			later(BUSY_MS)
			return
		end
		local first = link ~= "up"
		link, failures = "up", 0
		if answer.panel then
			if answer.panel.open and not open then
				home = current_tab(next_cx)
			end
			open = answer.panel.open == true
			on = answer.panel.on == true
			tern.ui.update("panel", answer.panel)
			tern.ui.update("toggle", answer.toggle)
		end
		for _, call in answer.calls or {} do
			perform(next_cx, call)
		end
		if first and (started or next_cx.session:focused()) then
			started = true
			event(next_cx, "back", "")
		end
		poll(next_cx)
	end)
end

tern.timer(0, function(cx)
	poll(cx)
end)

-- Tern's events -----------------------------------------------------------------------------------------------------

tern.on("window_start", function(cx)
	if not started then
		started = true
		event(cx, "back", "")
	end
end)

for _, name in { "agent_state", "agent_finished", "pane_closed" } do
	tern.on(name, function(ev, cx)
		say(cx, { op = "tern", name = name, ev = ev })
	end)
end

-- A click on one of ompa's notifications: the bot it was about.
tern.on("notification_action", function(ev, cx)
	event(cx, "visit", ev.id)
end)

-- `focus` also fires for a split or click within the covered tab, and when that tab closes on its own (its shell
-- exits) and Tern shows a neighbour. Only a move away from a tab that is still there is the user's switch.
tern.on("focus", function(ev, cx)
	if ev.pane and is_chat(cx, ev.pane) then
		if cx.session:focused() ~= ev.pane then
			return -- `open_chats` was just there and is gone again
		end
		-- A phone's chat came up here, by the session list or one of Tern's alerts: show the bot itself instead.
		local pane = ev.pane
		back(cx)
		event(cx, "visit_pane", pane)
		return
	end
	local now = cx.sessions:current()
	if now and now.name ~= HIDDEN then
		shown = now.id
	end
	if not open or ev.tab == home then
		return
	end
	if home and not cx.session:layout(home) then
		home = ev.tab
		return
	end
	event(cx, "close", "")
end)

-- With the last tab gone there is no `focus` event, so the next tab the user opens must count as a switch.
tern.on("tab_closed", function(ev, cx)
	if open and ev.tab == home then
		home = current_tab(cx)
	end
end)

-- What you do -------------------------------------------------------------------------------------------------------

-- Shows a worker's tab. The screen closes here, not in the `focus` handler: that one stays when the pane is in the tab
-- the screen covers.
local function jump(value: string, cx: any)
	local pane = tonumber(value)
	if not pane or not cx.session:pane(pane) then
		cx:toast("warning", "That tab is gone")
		return
	end
	open = false
	event(cx, "close", "")
	cx.layout:focus(pane)
end

local function toggle(cx: any)
	if link == "up" then
		event(cx, "toggle", "")
	else
		on = not on
		plain()
	end
end

local function failed(_reason: string, err: string?, cx: any)
	cx:toast("error", "ompa stopped", err)
end

tern.ui.mount("panel", {
	ui = "panel",
	slot = "sidebar.panel",
	model = { ready = false, on = false, open = false, side = true },
	event = function(ev, cx)
		if link ~= "up" then
			if ev.ev == "side" then
				toggle(cx)
			elseif ev.ev == "retry" then
				poll(cx, true)
			end
		elseif ev.ev == "jump" then
			jump(ev.value, cx)
		else
			event(cx, ev.ev, ev.value)
		end
	end,
	closed = failed,
})

tern.ui.mount("toggle", {
	ui = "toggle",
	slot = "sidebar.panel",
	model = { on = false, waiting = 0, unread = 0 },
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
	run = function(cx)
		event(cx, "settings", "")
	end,
})
