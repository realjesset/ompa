--!strict
-- What outlives the window: <plugin data>/bots.db, a SQLite file. `state` holds small records as JSON (each bot's,
-- their order, the model list), `message` one row for each message of a chat.
-- Tern runs SQLite off the window's thread. Changes are gathered and written a few times a second at most; a closing
-- window runs no Lua, so nothing may wait for the end.
-- One window at a time has the file: SQLite's exclusive lock goes with the plugin's VM, however that ends.
local tern = require("tern")

local store = {}

local FILE = tern.plugin.data .. "/bots.db"
local FORMAT = 1 -- of the records; a plugin older than its file must not write to it
local SAVE_MS = 300
local LOCK_MS, LOCK_FOR = 300, 4000 -- after a reload the last VM may still hold the lock for a moment

local OPEN = [[
PRAGMA locking_mode = EXCLUSIVE;
PRAGMA journal_mode = WAL;
PRAGMA synchronous = NORMAL;
BEGIN IMMEDIATE;
CREATE TABLE IF NOT EXISTS state(key TEXT PRIMARY KEY, body TEXT NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS message(bot TEXT NOT NULL, i INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY(bot, i)) WITHOUT ROWID;
COMMIT;]]

type Records = { [string]: any }

local connection: number? = nil
local ready = false
local records: () -> Records = function()
	return {}
end
local complain: (why: string, cx: any) -> () = function() end
local waiting: { [string]: { [number]: any } } = {} -- [bot][i] = a message to write, as it is when written
local dropped: { [string]: boolean } = {} -- [bot] = the messages on disk go before new ones are written
local written: { [string]: string } = {} -- [key] = the record's text on disk
local saving, due = false, false

local function quoted(text: string): string
	return "'" .. string.gsub(text, "'", "''") .. "'"
end

local soon: () -> ()

local function flush(cx: any)
	if saving then
		due = true -- once this one is done
		return
	end
	local sql: { string } = {}
	local now = records() -- before the messages are taken off `waiting`: an error here must not lose them
	local batch, drops = waiting, dropped
	waiting, dropped = {}, {}
	for bot in drops do
		table.insert(sql, "DELETE FROM message WHERE bot = " .. quoted(bot))
		if now["bot:" .. bot] == nil then
			table.insert(sql, "DELETE FROM state WHERE key = " .. quoted("bot:" .. bot))
			written["bot:" .. bot] = nil
		end
	end
	for bot, messages in batch do
		for i, m in messages do
			table.insert(sql, "INSERT OR REPLACE INTO message VALUES(" .. quoted(bot) .. "," .. i .. "," .. quoted(tern.json.encode(m)) .. ")")
		end
	end
	local texts: { [string]: string } = {}
	for key, value in now do
		local text = tern.json.encode(value)
		if written[key] ~= text then
			texts[key] = text
			table.insert(sql, "INSERT OR REPLACE INTO state VALUES(" .. quoted(key) .. "," .. quoted(text) .. ")")
		end
	end
	if #sql == 0 then
		return
	end
	saving = true
	cx.db:exec(connection, "BEGIN;" .. table.concat(sql, ";") .. ";COMMIT"):next(function(_, err, later)
		saving = false
		if err then
			later.db:exec(connection, "ROLLBACK"):next(function() end)
			-- They go with the next change.
			for bot, messages in batch do
				if dropped[bot] then
					continue -- cleared since: what was to be written is gone
				end
				waiting[bot] = waiting[bot] or {}
				for i, m in messages do
					waiting[bot][i] = waiting[bot][i] or m
				end
			end
			for bot in drops do
				dropped[bot] = true
			end
			complain(tostring(err), later)
		else
			for key, text in texts do
				written[key] = text
			end
		end
		if due then
			due = false
			soon()
		end
	end)
end

local armed = false
-- Something `records` reports may have changed.
function soon()
	if ready and not armed then
		armed = true
		tern.timer(SAVE_MS, function(cx)
			armed = false
			flush(cx)
		end)
	end
end
store.soon = soon

-- Message `i` of a bot is new or changed.
function store.message(bot: string, i: number, m: any)
	local messages = waiting[bot]
	if not messages then
		messages = {}
		waiting[bot] = messages
	end
	messages[i] = m
	soon()
end

-- Deletes a bot's messages, and its record when it is off the team.
function store.drop(bot: string)
	waiting[bot] = nil
	dropped[bot] = true
	soon()
end

-- Messages `from` to `to` of a bot, as { [i] = message }, or nil when they can't be read.
function store.page(bot: string, from: number, to: number, cx: any, done: (messages: { [number]: any }?, cx: any) -> ())
	cx.db:query(connection, "SELECT i, body FROM message WHERE bot = " .. quoted(bot) .. " AND i BETWEEN " .. from .. " AND " .. to, { limit = to - from + 1 })
		:next(function(result, err, later)
			if err then
				complain(tostring(err), later)
				done(nil, later)
				return
			end
			local out: { [number]: any } = {}
			for _, row in result.rows do
				out[row[1]] = tern.json.decode(row[2])
			end
			done(out, later)
		end)
end

-- Opens the file, new or not. `done` gets the saved records, or nil and why: "locked" when another window has it.
-- From then on `snapshot` says what the records are now, and `failed` hears of a write that did not work.
function store.open(cx: any, snapshot: () -> Records, failed: (why: string, cx: any) -> (), done: (saved: Records?, why: string?, cx: any) -> ())
	local began = tern.now()
	local attempt: (cx: any) -> ()
	local function refused(err: any, cx: any)
		local locked = string.find(tostring(err), "locked", 1, true) ~= nil
		if locked and tern.now() - began < LOCK_FOR then
			tern.timer(LOCK_MS, attempt)
		else
			done(nil, if locked then "locked" else tostring(err), cx)
		end
	end
	local function load(cx: any)
		cx.db:query(connection, "SELECT key, body FROM state", { limit = 100000 }):next(function(result, err, later)
			if err then
				done(nil, tostring(err), later)
				return
			end
			local saved: Records = {}
			for _, row in result.rows do
				written[row[1]] = row[2]
				saved[row[1]] = tern.json.decode(row[2])
			end
			if (saved.format or FORMAT) > FORMAT then
				done(nil, "These chats were saved by a newer version of the plugin. Update it to open them.", later)
				return
			end
			records = function()
				local out = snapshot()
				out.format = FORMAT
				return out
			end
			complain, ready = failed, true
			done(saved, nil, later)
		end)
	end
	local function take(cx: any)
		cx.db:exec(connection, OPEN):next(function(_, err, later)
			if not err then
				load(later)
				return
			end
			later.db:exec(connection, "ROLLBACK"):next(function() end)
			refused(err, later)
		end)
	end
	function attempt(cx: any)
		if connection then
			take(cx)
			return
		end
		-- SQLite takes an empty file for a new database; Tern opens only files that exist.
		local made, err = pcall(function()
			if not tern.fs.exists(FILE) then
				tern.fs.write(FILE, "")
			end
		end)
		if not made then
			done(nil, tostring(err), cx)
			return
		end
		cx.db:open(FILE, { read_only = false }):next(function(db, failure, later)
			if failure then
				refused(failure, later)
				return
			end
			connection = db
			take(later)
		end)
	end
	attempt(cx)
end

return store
