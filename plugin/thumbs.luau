--!strict
-- Small versions of the pictures in a chat: the engine sends them full size, which is far too much for the panel. Each
-- is made once and kept in a file, named by what is in the picture.
local tern = require("tern")

local thumbs = {}

local DIR = tern.plugin.data .. "/thumbs"
local AT_ONCE = 3
local DAYS = 30

type Small = { w: number, h: number, name: string, thumb: string }

local made: { [string]: Small | false } = {} -- false: it can't be read
local wanted: { [string]: { () -> () } } = {} -- who waits for one that is being made
local queue: { () -> () } = {}
local running = 0
tern.process.run({ "/usr/bin/find", DIR, "-type", "f", "-mtime", "+" .. DAYS, "-delete" }, function() end)

-- The picture's length and some of its data: as good as a hash of it, and there is none here.
local function key_of(data: string): string
	local mid = #data // 2
	return #data .. "-" .. string.gsub(string.sub(data, mid, mid + 23) .. string.sub(data, -40, -3), "[^%w]", "_")
end

local function pump()
	while running < AT_ONCE and #queue > 0 do
		running += 1
		table.remove(queue, 1)()
	end
end

local function settle(key: string, small: Small | false)
	made[key] = small
	local waiting = wanted[key] or {}
	wanted[key] = nil
	for _, tell in waiting do
		tell()
	end
end

local function make(key: string, data: string)
	local file = DIR .. "/" .. key
	local ok, kept = pcall(function()
		return tern.json.decode(tern.fs.read(file .. ".json"))
	end)
	if ok and type(kept) == "table" and kept.thumb then
		made[key] = kept
		return
	end
	wanted[key] = {}
	table.insert(queue, function()
		tern.fs.mkdir(DIR)
		tern.fs.write(file, tern.base64.decode(data))
		tern.process.run({ "/bin/sh", tern.plugin.dir .. "/bin/thumb.sh", file }, { timeout_ms = 20000 }, function(r)
			running -= 1
			local w, h = string.match(r.stdout, "^(%d+) (%d+)")
			local small: Small | false = false
			if r.status == 0 and w and h then
				small = { w = tonumber(w) :: number, h = tonumber(h) :: number, name = "Picture", thumb = tern.base64.encode(tern.fs.read(file .. ".jpg")) }
				tern.fs.write(file .. ".json", tern.json.encode(small))
			end
			for _, left in { file, file .. ".jpg" } do
				pcall(tern.fs.remove, left)
			end
			settle(key, small)
			pump()
		end)
	end)
end

-- The small ones of `pictures` ({ data, mimeType }), or nil without any. Those still to be made are left out, and
-- `arrived` is called when there is another.
function thumbs.of(pictures: any, arrived: () -> ()): { Small }?
	if type(pictures) ~= "table" or #pictures == 0 then
		return nil
	end
	local out = {}
	for _, picture in pictures do
		local key = key_of(picture.data)
		if made[key] == nil and not wanted[key] then
			make(key, picture.data)
		end
		if wanted[key] then
			table.insert(wanted[key], arrived)
		elseif made[key] then
			table.insert(out, made[key] :: Small)
		end
	end
	pump()
	return if #out > 0 then out else nil
end

return thumbs
