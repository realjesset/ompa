--!strict
-- The Tern window the bots show in. This half runs in Tern's daemon, with or without a window; window.luau is the
-- other end. Only a window can call here, so it always leaves one call open ("poll"), and its answer carries what
-- changed and what the window should do. One window at a time has the bots: a second one is told so and may take over.
local tern = require("tern")

local desk = {}

local HOLD_MS = 8000 -- a poll is answered at least this often, so a closed window is noticed
local GONE_MS = 6000 -- after an answer, a window that is there polls again long before this
local NO_WINDOW = "No Tern window is open on this Mac, so its tabs can't be reached. Do what you can with your own tools, and say what has to wait for a window."

export type Hooks = {
	attached: (again: boolean) -> (), -- a window took the bots; `again`: the last one, which was only slow to answer
	detached: () -> (),
	model: () -> any, -- what the panel and the button draw
}

local hooks: Hooks
local me: string? = nil -- the window's VM
local last: string? = nil -- the one before it was given up
local key: string? = nil -- its window key
local held: any = nil -- its open call
local effects: any = nil -- its cx: toast, open and copy need no answer
local calls: { any } = {} -- for its next answer
local waiting: { [number]: thread } = {} -- [call] = who waits for what came of it
local made = 0
local due, armed = false, false
local watch: any = nil

function desk.here(): boolean
	return me ~= nil
end

function desk.key(): string?
	return key
end

local function resume(co: thread, ...: any)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		tern.log.warn("ompa: " .. tostring(err))
	end
end

-- Runs `fn`, which may wait for the window (`desk.hands`).
function desk.run(fn: (...any) -> (), ...: any)
	resume(coroutine.create(fn), ...)
end

local function gone()
	last = me
	me, key, held, effects = nil, nil, nil, nil
	table.clear(calls)
	local lost = waiting
	waiting = {}
	hooks.detached()
	for _, co in lost do
		resume(co, false, NO_WINDOW)
	end
end

local function guard(ms: number, fn: () -> ())
	if watch then
		watch:cancel()
	end
	watch = tern.timer(ms, function()
		watch = nil
		fn()
	end)
end

local function answer()
	local ev = held
	if not ev then
		return
	end
	held = nil
	local out: any = if due then hooks.model() else {}
	due = false
	if #calls > 0 then
		out.calls = calls
		calls = {}
	end
	ev:reply(out)
	guard(GONE_MS, gone)
end

-- Something the window draws changed. It hears of it once, when the current call is over.
function desk.changed()
	due = true
	if held and not armed then
		armed = true
		tern.timer(0, function()
			armed = false
			answer()
		end)
	end
end

local function push(call: any)
	table.insert(calls, call)
	if held and not armed then
		armed = true
		tern.timer(0, function()
			armed = false
			answer()
		end)
	end
end

local function call(space: string, fn: string, ...: any): any
	if not me then
		error(NO_WINDOW, 0)
	end
	made += 1
	waiting[made] = coroutine.running()
	push({ id = made, space = space, fn = fn, args = { ... } })
	local ok, value = coroutine.yield()
	if not ok then
		error(value, 0)
	end
	return value
end

local function space(name: string): any
	return setmetatable({}, { __index = function(_, fn)
		return function(_self, ...)
			return call(name, fn, ...)
		end
	end })
end

-- A window's `cx` from afar: `desk.hands.agents:list()` and the like. Each call waits, so only within `desk.run`, and
-- raises when there is no window. window.luau names the functions it lets through.
desk.hands = { agents = space("agents"), layout = space("layout"), session = space("session"), tabs = space("tabs") }

-- Has the window do something nobody waits for.
function desk.tell(name: string, fn: string, ...: any)
	if me then
		push({ space = name, fn = fn, args = { ... } })
	end
end

function desk.toast(level: string, text: string, sub: string?)
	if effects then
		effects:toast(level, text, sub)
	end
end

function desk.open(target: string)
	if effects then
		effects:open(target)
	end
end

function desk.copy(text: string)
	if effects then
		effects:copy(text)
	end
end

-- Whether a message is from the window that has the bots. One that was given up for its silence has them again.
function desk.mine(ev: any): boolean
	if me == nil and last ~= nil and ev.data.me == last then
		me, key = last, ev.window
		hooks.attached(true)
		guard(GONE_MS, gone)
	end
	return ev.data.me == me
end

function desk.poll(ev: any, cx: any)
	local data = ev.data
	if desk.mine(ev) then
		held, effects = ev, cx
	else
		-- The same window with a new VM was reloaded. Another one waits until this one is gone, unless the user insists.
		if me and ev.window ~= key and not data.take then
			ev:reply({ busy = true })
			return
		end
		if held then
			held:reply({ busy = true })
			held = nil
		end
		if me then
			gone()
		end
		me, key, effects = data.me, ev.window, cx
		held, due = ev, true
		hooks.attached(false)
	end
	guard(HOLD_MS, answer)
	if due or #calls > 0 then
		answer()
	end
end

-- What came of a call.
function desk.did(data: any)
	local co = waiting[data.id]
	if co then
		waiting[data.id] = nil
		resume(co, data.ok, data.value)
	end
end

function desk.start(h: Hooks)
	hooks = h
end

return desk
