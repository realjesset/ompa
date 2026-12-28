--!strict
-- The conversations as this half holds them: those the engine streams, which are the open one and those on the phone.
-- Any length: memory and the panel have the end, and more only while the reader is further up. Message `i` here is the
-- engine's block `i - 1`. After the last one come rows of our own (`tail`): what was sent and isn't in the chat yet, an
-- approval whose step isn't in sight, and the question that waits.
-- The panel keeps its own copy, so an update carries the messages that changed (`dirty`) and nothing else. Tern hands
-- the panel every update, in order.
local tern = require("tern")
local blocks = require("./blocks")
local engine = require("./engine")
local questions = require("./questions")

local chats = {}

local PAGE = 240 -- what the engine sends at a time
local EDGE = 120 -- the reader this near the oldest one held: get the page before it
local MOST = 3 * PAGE -- held while the reader is at the end

export type Hooks = {
	cast: (id: string) -> blocks.Cast,
	changed: (id: string) -> (), -- soon enough for words that stream in
	rewatch: (id: string) -> (), -- have the engine send the end of the open chat anew
}

local hooks: Hooks
local held: { [string]: any } = {}
local rev = 0
local allowed: { [string]: string } = {} -- [tool call] = once or denied, as the user said here
local answered: { [string]: boolean } = {} -- [ask] = answered here; the engine hasn't let go of it yet

function chats.today(): string
	return os.date("%Y-%m-%d") :: string
end

local function touch(C: any, i: number)
	if C.lo and i >= C.lo then
		rev += 1
		C.dirty[i] = true
	end
end

-- A chat's record. Until its first feed it is not `loaded` and has nothing to show.
function chats.get(id: string): any
	local C = held[id]
	if not C then
		C = { id = id, log = {}, raw = {}, first = 1, total = 0, n = 0, dirty = {}, calls = {}, began = {}, took = {}, asks = {}, questions = {}, waiting = {}, tail = {}, sent = {} }
		held[id] = C
	end
	return C
end

function chats.find(id: string): any
	return held[id]
end

function chats.drop(id: string)
	held[id] = nil
end

-- Steps -------------------------------------------------------------------------------------------------------------

-- What this half knows of a message's steps and the engine doesn't say: how long each took, and what the user said.
local function own_words(C: any, m: any, live: boolean)
	local first: number?, last: number? = nil, nil
	local whole = true
	for _, t in m.tools or {} do
		if t.status == "running" then
			if live then
				C.began[t.call] = C.began[t.call] or os.clock()
			end
		elseif C.began[t.call] and not C.took[t.call] then
			C.took[t.call] = os.clock()
		end
		local from, to = C.began[t.call], C.took[t.call]
		if from and to then
			t.took = math.floor((to - from) * 1000)
			first, last = math.min(first or from, from), math.max(last or to, to)
		else
			whole = false
		end
		t.approved = allowed[t.call]
		if t.approved == "denied" then
			t.status = "cancelled"
		end
	end
	if whole and first and last then
		m.span = math.floor((last - first) * 1000)
	end
end

-- The tail ------------------------------------------------------------------------------------------------------------

local function place_tail(C: any)
	local rows = {}
	for _, w in C.waiting do
		table.insert(rows, w.m)
	end
	local tail: { [string]: any } = {}
	local open: { [any]: boolean } = {}
	C.asks, C.questions = {}, {}
	for _, ask in C.open or {} do
		if answered[ask.id] then
			continue
		elseif ask.body.kind == "approval" then
			local at = if ask.toolCallId then C.calls[ask.toolCallId] else nil
			local m = if at then C.log[at.i] else nil
			local t = if m then m.tools[at.k] else nil
			if t then
				if t.status ~= "ask" then
					t.status, t.detail = "ask", ask.body.prompt.full
					touch(C, at.i)
				end
				open[t] = true
				table.insert(C.asks, { id = ask.id, i = at.i, at = at.i .. "." .. at.k, tool = t, title = ask.body.title })
			else
				local row = C.tail[ask.id]
				if not row then
					row = { from = C.id, text = "", time = blocks.clock(ask.at), day = blocks.day(ask.at),
						tools = { { name = "bash", title = ask.body.title, target = "", targetKind = "text", status = "ask", detail = ask.body.prompt.full, call = "" } } }
				end
				tail[ask.id] = row
				table.insert(rows, row)
				table.insert(C.asks, { id = ask.id, i = C.total + #rows, at = (C.total + #rows) .. ".1", tool = row.tools[1], title = ask.body.title })
			end
		elseif #C.questions == 0 then
			-- The oldest one; the next comes when that is answered.
			local card = questions.card(ask)
			local row = C.tail[card.id]
			if not row then
				row = { from = C.id, text = "", time = blocks.clock(ask.at), day = blocks.day(ask.at), question = card }
			end
			tail[card.id] = row
			table.insert(rows, row)
			table.insert(C.questions, { i = C.total + #rows, question = card, ask = ask })
		end
	end
	-- Steps whose approval is over go on.
	for t, i in C.held or {} do
		if not open[t] and t.status == "ask" then
			t.status, t.detail, t.approved = "running", nil, allowed[t.call]
			if t.approved == "denied" then
				t.status = "cancelled"
			end
			touch(C, i)
		end
	end
	C.held = {}
	for _, ask in C.asks do
		if open[ask.tool] then
			C.held[ask.tool] = ask.i
		end
	end
	C.tail = tail
	local n = C.total + #rows
	for k, m in rows do
		local i = C.total + k
		if C.log[i] ~= m then
			C.log[i] = m
			touch(C, i)
		end
	end
	for i = n + 1, C.n do
		C.log[i], C.dirty[i] = nil, nil
	end
	if n ~= C.n then
		C.n = n
		rev += 1
	end
end

-- What the engine sends -----------------------------------------------------------------------------------------------

local function read(C: any, i: number, live: boolean)
	local b = C.raw[i]
	local m = blocks.message(hooks.cast(C.id), b)
	if not m.time then
		-- Steps and mail don't say when. One that just came in did now, or belongs to the message before it.
		local before = C.log[i - 1]
		if live and i == C.total and not (before and before.from == m.from and not before.event) then
			local old = C.log[i]
			m.time, m.day = if old then old.time else os.date("%H:%M"), if old then old.day else chats.today()
		elseif before then
			m.time, m.day = before.time, before.day
		end
	end
	own_words(C, m, live)
	local old = C.log[i]
	if old and tern.json.encode(old) == tern.json.encode(m) then
		return -- a chat opened again comes whole, and most of it is as it was
	end
	for k, t in m.tools or {} do
		C.calls[t.call] = { i = i, k = k }
	end
	C.log[i] = m
	touch(C, i)
end

local function pictured(b: any): boolean
	if b.pictures and #b.pictures > 0 then
		return true
	end
	for _, s in b.steps or {} do
		if s.pictures and #s.pictures > 0 then
			return true
		end
	end
	return false
end

-- Takes `feed` news.
function chats.take(news: any)
	local C = held[news.chat]
	if not C then
		return
	end
	local live = C.loaded == true
	local before = C.total
	-- Rows of ours stand where new messages go.
	for i = C.total + 1, C.n do
		C.log[i] = nil
	end
	for i = news.total + 1, C.total do
		C.log[i], C.raw[i], C.dirty[i] = nil, nil, nil
	end
	for i = C.first, news.lo do
		C.log[i], C.raw[i], C.dirty[i] = nil, nil, nil
	end
	C.first, C.total, C.loaded = news.lo + 1, news.total, true
	if C.lo and C.lo ~= C.first then
		C.lo = C.first
		rev += 1
	end
	for _, it in news.items do
		local i = it.i + 1
		C.raw[i] = it.block
		read(C, i, live)
		if it.block.kind == "user" and live and i > before and #C.waiting > 0 then
			-- What was sent from here has arrived. Its pictures show as they did until their small ones are made.
			local w = table.remove(C.waiting, 1)
			C.log[i].images = C.log[i].images or w.m.images
		end
		if not pictured(it.block) then
			C.raw[i] = nil -- only one that waits for its small pictures is read again
		end
	end
	-- The first messages of a page may stand before any that says when.
	local day, time = chats.today(), ""
	for i = C.total, C.first, -1 do
		local m = C.log[i]
		if m then
			if m.time then
				day, time = m.day, m.time
			else
				m.day, m.time = day, time
			end
		end
	end
	place_tail(C)
	if live and C.total > before then
		chats.rest(C)
	end
	hooks.changed(C.id)
end

-- A small picture is ready.
function chats.pictures(id: string)
	local C = held[id]
	if not C then
		return
	end
	local old = {}
	for i in C.raw do
		table.insert(old, i)
	end
	for _, i in old do
		if i >= C.first and i <= C.total then
			local was = C.log[i]
			read(C, i, false)
			C.log[i].time, C.log[i].day = was.time, was.day
		end
	end
	place_tail(C)
	hooks.changed(id)
end

-- What waits for the user in this chat, as the team's news has it.
function chats.asks(id: string, asks: { any })
	local C = held[id]
	if C then
		C.open = asks
		place_tail(C)
	end
end

-- Something was sent: it shows at the end until the engine has it in the chat.
function chats.sending(id: string, text: string, images: any): any
	local C = chats.get(id)
	local w = { m = { from = "you", text = text, images = images, time = os.date("%H:%M"), day = chats.today() }, taken = false }
	table.insert(C.waiting, w)
	place_tail(C)
	return w
end

-- Takes such a row away again; without one, all that the engine took while the bot rests now, which means they
-- never reached the chat.
function chats.unsent(id: string, w: any?)
	local C = held[id]
	if not C or #C.waiting == 0 then
		return
	end
	for k = #C.waiting, 1, -1 do
		if C.waiting[k] == w or (not w and C.waiting[k].taken) then
			table.remove(C.waiting, k)
		end
	end
	place_tail(C)
end

-- The user's say -------------------------------------------------------------------------------------------------------

function chats.answered(ask: string, on: boolean)
	answered[ask] = if on then true else nil
end

function chats.is_answered(ask: string): boolean
	return answered[ask] == true
end

-- Whether a step was allowed, for its row.
function chats.said(call: string, how: string?)
	if call ~= "" then
		allowed[call] = how
	end
end

-- Forgets the answers to asks that are over.
function chats.keep(open: { [string]: boolean })
	for id in table.clone(answered) do
		if not open[id] then
			answered[id] = nil
		end
	end
end

function chats.again(id: string)
	local C = held[id]
	if C then
		place_tail(C)
	end
end

-- The reader -----------------------------------------------------------------------------------------------------------

-- The panel shows another chat now, or none: it drops this one's messages.
function chats.closed(id: string)
	local C = held[id]
	if C then
		C.lo, C.near = nil, nil
		table.clear(C.dirty)
	end
end

-- Lets go of all but the end, once the reader is there.
function chats.rest(C: any)
	if not C.near and C.lo and C.n - C.first >= MOST and not C.fetching then
		hooks.rewatch(C.id)
	end
end

-- Has the engine send the page before what is held. `done` runs when it is there.
function chats.earlier(id: string, done: () -> ())
	local C = held[id]
	if not C or C.fetching or C.first == 1 then
		done()
		return
	end
	C.fetching = true
	engine.ask("earlier", { to = id }, function()
		C.fetching = nil
		done()
	end)
end

-- The reader is at message `near`, or at the end (nil).
function chats.at(id: string, near: number?)
	local C = held[id]
	if not C then
		return
	end
	C.near = near
	if not near then
		chats.rest(C)
	elseif C.first > 1 and near - C.first <= EDGE then
		chats.earlier(id, function() end)
	end
end

-- Tern's own Markdown view ------------------------------------------------------------------------------------------
-- It draws the replies nearest the reader that have more than prose: tables, highlighted code, diagrams, callouts.
-- Each update grants their text again, so few of them, and Tern takes 64 at most.

local NATIVE, NATIVE_BYTES, ONE_NATIVE, NATIVE_REACH = 24, 160000, 60000, 60
local RICH = { "\n[%s|:%-]+|[%s|:%-]*%-", "\n%s*|.*|", "^%s*|.*|", "```", "\n> %[!", "^> %[!", "\n:::", "^:::", "%$%$", "\\%[", "<details", "%- %[[ xX]%]", "%[[^%]]+%]%(", "~~" }
local rich: { [any]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function is_rich(m: any): boolean
	if m.from == "you" or m.open or m.event or m.question then
		return false
	end
	local known = rich[m]
	if known == nil then
		known = false
		if #m.text <= ONE_NATIVE then
			for _, pattern in RICH do
				if string.find(m.text, pattern) then
					known = true
					break
				end
			end
		end
		rich[m] = known
	end
	return known
end

-- Adds them to `leaves` and returns their places in the conversation.
local function native(C: any, leaves: any): { number }
	local out = tern.json.array()
	local bytes = 0
	local near = math.min(C.near or C.n, C.n)
	for d = 0, NATIVE_REACH do
		for _, i in if d == 0 then { near } else { near - d, near + d } do
			local m = if i >= C.lo then C.log[i] else nil
			if m and is_rich(m) then
				bytes += #m.text
				if #out == NATIVE or bytes > NATIVE_BYTES then
					return out
				end
				table.insert(out, i)
				leaves[C.id .. "-m" .. i] = { kind = "markdown", text = m.text }
			end
		end
	end
	return out
end

-- What the panel is told of the chat it shows; nil until there is something to tell.
function chats.feed(id: string, leaves: any): any
	local C = held[id]
	if not C or not C.loaded then
		return nil
	end
	if not C.lo then
		C.lo = C.first
		rev += 1
		for i = C.first, C.n do
			C.dirty[i] = true
		end
	end
	local items = tern.json.array()
	for i in C.dirty do
		if C.log[i] then
			table.insert(items, { i = i, m = C.log[i] })
		end
	end
	table.clear(C.dirty)
	return { id = id, rev = rev, lo = C.lo, total = C.n, items = items, native = native(C, leaves) }
end

function chats.start(h: Hooks)
	hooks = h
end

return chats
