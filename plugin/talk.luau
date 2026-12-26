--!strict
-- A bot's conversation as the controller holds it. Any length: memory and the panel have its end, and more only while
-- the reader is further up. Three marks say what is where:
--   * bot.n      its last message;
--   * bot.first  the oldest one in memory, `bot.log[first..n]`; older ones are on disk (store.luau);
--   * bot.lo     the oldest one the panel has, nil while it has none.
-- The panel keeps its own copy, so an update carries the messages that changed (`dirty`) and nothing else. Tern hands
-- the panel every update, in order.
local tern = require("tern")
local store = require("./store")

local talk = {}

local PAGE = 240 -- messages loaded at a time; a multiple of history.luau's GROUP
local EDGE = 120 -- the reader this near the oldest one held: get the page before it
local MOST = 3 * PAGE -- held while the reader is at the end

local rev = 0

function talk.today(): string
	return os.date("%Y-%m-%d") :: string
end

-- Hears of every change to a bot's conversation.
talk.touched = function(_id: string) end

-- The messages of a chat that something open elsewhere still writes to, as { { i } }.
talk.pins = function(_id: string): { any }
	return {}
end

function talk.touch(bot: any, i: number)
	talk.touched(bot.id)
	if bot.live then
		store.message(bot.id, i, bot.log[i])
	end
	if bot.lo and i >= bot.lo then
		rev += 1
		bot.dirty[i] = true
	end
end

local function page_start(i: number): number
	return (i - 1) // PAGE * PAGE + 1
end

-- Where the end of a conversation of `n` messages starts: a page's first, one to two pages back.
function talk.tail(n: number): number
	return page_start(math.max(1, n - PAGE))
end

-- Lets go of all but the end, once the reader is there and nothing refers to older messages.
function talk.rest(bot: any)
	if bot.working or bot.near then
		return
	end
	local keep = talk.tail(bot.n)
	for _, list in { bot.asks, bot.questions, talk.pins(bot.id) } do
		for _, open in list do
			keep = math.min(keep, page_start(open.i))
		end
	end
	if bot.live and keep > bot.first then
		for i = bot.first, keep - 1 do
			bot.log[i] = nil
		end
		bot.first = keep
	end
	if bot.lo and keep > bot.lo then
		for i in table.clone(bot.dirty) do
			if i < keep then
				bot.dirty[i] = nil
			end
		end
		bot.lo = keep
	end
end

function talk.push(bot: any, m: any): number
	m.day = talk.today()
	bot.n += 1
	bot.log[bot.n] = m
	talk.touch(bot, bot.n)
	if bot.lo and bot.n - bot.lo >= MOST then
		talk.rest(bot)
	end
	return bot.n
end

local function give(bot: any, from: number)
	local to = if bot.lo then bot.lo - 1 else bot.n
	bot.lo = from
	rev += 1
	for i = from, to do
		bot.dirty[i] = true
	end
end

-- The panel shows another bot now: it drops this one's messages.
function talk.closed(bot: any)
	bot.lo, bot.near = nil, nil
	table.clear(bot.dirty)
	talk.rest(bot)
end

-- The reader is at message `near`, or at the end (nil). Gets the page before what the panel has when that is close.
-- Returns whether the panel needs an update; `arrived` is called when a page came later.
function talk.at(bot: any, near: number?, arrived: () -> ()): boolean
	bot.near = near
	if not near then
		talk.rest(bot)
		return true
	end
	if bot.fetching or not bot.lo or bot.lo == 1 or near - bot.lo > EDGE then
		return true
	end
	local to = bot.lo - 1
	local from = page_start(to)
	if bot.first <= from then
		give(bot, from)
		return true
	end
	bot.fetching = true
	store.page(bot.id, from, bot.first - 1, function(messages)
		bot.fetching = nil
		-- The reader may have gone back to the end, or to another bot, meanwhile.
		if messages and bot.near and bot.lo == to + 1 then
			for i, m in messages do
				bot.log[i] = m
			end
			bot.first = from
			give(bot, from)
			arrived()
		end
	end)
	return true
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
local function native(bot: any, leaves: any): { number }
	local out = tern.json.array()
	local bytes = 0
	local near = math.min(bot.near or bot.n, bot.n)
	for d = 0, NATIVE_REACH do
		for _, i in if d == 0 then { near } else { near - d, near + d } do
			local m = if i >= bot.lo then bot.log[i] else nil
			if m and is_rich(m) then
				bytes += #m.text
				if #out == NATIVE or bytes > NATIVE_BYTES then
					return out
				end
				table.insert(out, i)
				leaves[bot.id .. "-m" .. i] = { kind = "markdown", text = m.text }
			end
		end
	end
	return out
end

-- What the panel is told of the bot it shows.
function talk.feed(bot: any, leaves: any): any
	if not bot.lo then
		give(bot, math.max(bot.first, talk.tail(bot.n)))
	end
	local items = {}
	for i in bot.dirty do
		if bot.log[i] then
			table.insert(items, { i = i, m = bot.log[i] })
		end
	end
	table.clear(bot.dirty)
	return { id = bot.id, rev = rev, lo = bot.lo, total = bot.n, items = items, native = native(bot, leaves) }
end

-- Has the messages from `from` on in memory, for a reader who isn't at the panel.
function talk.reach(bot: any, from: number, done: () -> ())
	if bot.first <= from or bot.fetching then
		done()
		return
	end
	bot.fetching = true
	store.page(bot.id, from, bot.first - 1, function(messages)
		bot.fetching = nil
		if messages then
			for i, m in messages do
				bot.log[i] = m
			end
			bot.first = from
		end
		done()
	end)
end

return talk
