--!strict
-- What outlives Tern: <plugin data>/bots.db, a SQLite file. `state` holds small records as JSON (each bot's,
-- their order, the model list), `message` one row for each message of a chat.
-- Changes are gathered and written a few times a second at most: a daemon that is killed runs no Lua, so little may wait
-- for the end. One Tern at a time has the file: SQLite's exclusive lock goes with the plugin's VM, however that ends.
local tern = require("tern")
local db = require("./db")

local store = {}

local FILE = tern.plugin.data .. "/bots.db"
local FORMAT = 1 -- of the records; a plugin older than its file must not write to it
local SAVE_MS = 300
local STREAM_SAVE_MS = 2000 -- for a reply still streaming in: every save writes all of it again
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

local ready = false
local records: () -> Records = function()
	return {}
end
local complain: (why: string) -> () = function() end
local waiting: { [string]: { [number]: any } } = {} -- [bot][i] = a message to write, as it is when written
local dropped: { [string]: boolean } = {} -- [bot] = the messages on disk go before new ones are written
local written: { [string]: string } = {} -- [key] = the record's text on disk
local saving, due = false, false

local function quoted(text: string): string
	return "'" .. string.gsub(text, "'", "''") .. "'"
end

local soon: () -> ()

-- Takes what is to be written, as statements. nil when nothing is.
local function gather(): (string?, { [string]: { [number]: any } }, { [string]: boolean }, { [string]: string })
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
	return if #sql == 0 then nil else "BEGIN;\n" .. table.concat(sql, ";\n") .. ";\nCOMMIT", batch, drops, texts
end

local function flush()
	if saving then
		due = true -- once this one is done
		return
	end
	local sql, batch, drops, texts = gather()
	if not sql then
		return
	end
	saving = true
	db.run(sql, function(_, err)
		saving = false
		if err then
			db.run("ROLLBACK", function() end)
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
			complain(err)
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

local armed_timer: any = nil
local armed_ms = 0
-- Something `records` reports may have changed.
local function schedule(ms: number)
	if not ready then
		return
	end
	if armed_timer and ms >= armed_ms then
		return
	end
	if armed_timer then
		armed_timer:cancel()
	end
	armed_ms = ms
	armed_timer = tern.timer(ms, function()
		armed_timer, armed_ms = nil, 0
		flush()
	end)
end

function soon()
	schedule(SAVE_MS)
end
store.soon = soon

-- Message `i` of a bot is new or changed. Streaming deltas (`m.open`) flush every 2s; finished messages flush at 300ms.
function store.message(bot: string, i: number, m: any)
	local messages = waiting[bot]
	if not messages then
		messages = {}
		waiting[bot] = messages
	end
	messages[i] = m
	schedule(if m and m.open then STREAM_SAVE_MS else SAVE_MS)
end

-- Deletes a bot's messages, and its record when it is off the team.
function store.drop(bot: string)
	waiting[bot] = nil
	dropped[bot] = true
	soon()
end

-- Messages `from` to `to` of a bot, as { [i] = message }, or nil when they can't be read.
function store.page(bot: string, from: number, to: number, done: (messages: { [number]: any }?) -> ())
	db.run("SELECT i, body FROM message WHERE bot = " .. quoted(bot) .. " AND i BETWEEN " .. from .. " AND " .. to, function(rows, err)
		if err then
			complain(err)
			done(nil)
			return
		end
		local out: { [number]: any } = {}
		for _, row in rows do
			out[row.i] = tern.json.decode(row.body)
		end
		done(out)
	end)
end

-- Opens the file, new or not. `done` gets the saved records, or nil and why: "locked" when another Tern has it.
-- From then on `snapshot` says what the records are now, and `failed` hears of a write that did not work.
function store.open(snapshot: () -> Records, failed: (why: string) -> (), done: (saved: Records?, why: string?) -> ())
	local began = tern.now()
	local attempt: () -> ()
	local function refused(err: string)
		local locked = string.find(err, "locked", 1, true) ~= nil
		if locked and tern.now() - began < LOCK_FOR then
			tern.timer(LOCK_MS, attempt)
		else
			db.close()
			done(nil, if locked then "locked" else err)
		end
	end
	local function load()
		db.run("SELECT key, body FROM state", function(rows, err)
			if err then
				refused(err)
				return
			end
			local saved: Records = {}
			for _, row in rows do
				written[row.key] = row.body
				saved[row.key] = tern.json.decode(row.body)
			end
			if (saved.format or FORMAT) > FORMAT then
				refused("These chats were saved by a newer version of the plugin. Update it to open them.")
				return
			end
			records = function()
				local out = snapshot()
				out.format = FORMAT
				return out
			end
			complain, ready = failed, true
			done(saved, nil)
		end)
	end
	function attempt()
		db.run(OPEN, function(_, err)
			if not err then
				load()
				return
			end
			db.run("ROLLBACK", function() end)
			refused(err)
		end)
	end
	tern.fs.mkdir(tern.plugin.data)
	db.open(FILE)
	attempt()
end

-- Writes what is left and lets go of the file.
function store.close()
	db.close(if ready then gather() else nil)
	ready = false
end

return store
