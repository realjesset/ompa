--!strict
-- One SQLite file, through the `sqlite3` every Mac has: the daemon has no database API of its own. The program stays
-- open, so its exclusive lock does too, and it reads requests one at a time: what it prints up to MARK is the answer.
local tern = require("tern")

local db = {}

local MARK = "ompa:end"

export type Done = (rows: { any }, err: string?) -> ()
type Job = { sql: string, done: Done, rows: { string }, errors: { string } }

local child: any = nil
local queue: { Job } = {}
local now: Job? = nil

local function pump()
	local job = queue[1]
	if child and not now and job then
		table.remove(queue, 1)
		now = job
		child:write(job.sql .. "\n;\n.print " .. MARK .. "\n")
	end
end

local function finish(job: Job, err: string?)
	now = nil
	local rows = {}
	if not err and #job.rows > 0 then
		local ok, value = pcall(tern.json.decode, table.concat(job.rows, "\n"))
		if ok then
			rows = value
		else
			err = "SQLite's answer could not be read: " .. tostring(value)
		end
	end
	job.done(rows, err)
	pump()
end

local function received(line: string)
	local job = now
	if not job then
		return
	elseif line == MARK then
		finish(job, if #job.errors > 0 then table.concat(job.errors, "\n") else nil)
		return
	end
	-- Rows come as JSON, a row a line; anything else is an error. Only the last statement's rows are kept.
	local lead = string.sub(line, 1, 1)
	if lead == "[" then
		job.rows = { line }
	elseif lead == "{" then
		table.insert(job.rows, line)
	else
		table.insert(job.errors, line)
	end
end

function db.open(file: string)
	if child then
		return
	end
	-- Errors go where the rows go, so each is read as part of the request it belongs to.
	local this: any
	this = tern.process.spawn({ "/bin/sh", "-c", 'exec /usr/bin/sqlite3 -json "$1" 2>&1', "sh", file }, {
		stdout = received,
		exit = function(r)
			if child == this then
				child = nil
				if now then
					finish(now, "SQLite ended (status " .. r.status .. ")")
				end
			end
		end,
	})
	child = this
	pump()
end

function db.run(sql: string, done: Done)
	table.insert(queue, { sql = sql, done = done, rows = {}, errors = {} })
	pump()
end

-- Writes what is waiting and `sql`, then lets go of the file. Nothing is called back.
function db.close(sql: string?)
	if not child then
		return
	end
	for _, job in queue do
		child:write(job.sql .. "\n;\n")
	end
	if sql then
		child:write(sql .. "\n;\n")
	end
	child:close_stdin()
	child, now = nil, nil
	table.clear(queue)
end

return db
