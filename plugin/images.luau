--!strict
-- Pictures waiting in a bot's composer. Their data stays in files until the message goes; the panel gets previews.
local tern = require("tern")

local images = {}

local DIR = tern.plugin.data .. "/images"
local MOST = 8
local attached = 0
local run = os.time() -- file names no earlier run used
tern.process.run({ "/usr/bin/find", DIR, "-type", "f", "-mtime", "+0", "-delete" }, function() end)

-- Gets a picture: `how` is paste or pick. Returns whether that shows at once; `arrived` runs when it is over.
function images.attach(bot: any, how: string, toast: (level: string, text: string) -> (), arrived: () -> ()): boolean
	bot.images = bot.images or {}
	if bot.attaching or #bot.images >= MOST then
		return false
	end
	attached += 1
	local id = "img" .. attached
	local out = DIR .. "/" .. run .. "-" .. id
	tern.fs.mkdir(DIR)
	bot.attaching = how
	tern.process.run({ "/bin/sh", tern.plugin.dir .. "/bin/attach.sh", how, out }, function(r)
		bot.attaching = nil
		local w, h, mime, name = string.match(r.stdout, "^(%d+) (%d+) (%S+) ([^\n]*)")
		if r.status == 0 and w then
			local thumb_bytes = tern.fs.read(out .. ".thumb.jpg")
			table.insert(bot.images, { id = id, w = tonumber(w), h = tonumber(h), mime = mime, name = name,
				thumb = tern.base64.encode(thumb_bytes), file = out .. ".raw" })
			tern.fs.remove(out .. ".thumb.jpg")
		elseif r.status == 2 then
			toast("error", "Couldn't read that image")
		end
		arrived()
	end)
	-- A paste is usually text, so only a chosen file shows as on its way.
	return how == "pick"
end

local function forget(image: any)
	pcall(tern.fs.remove, image.file)
end

function images.detach(bot: any, id: string): boolean
	local list = bot.images or {}
	for k, image in list do
		if image.id == id then
			forget(image)
			table.remove(list, k)
			return true
		end
	end
	return false
end

-- `text` with a marker for every waiting picture: the ones it doesn't name go at its end.
function images.marked(bot: any, text: string): string
	for k in bot.images or {} do
		local marker = "[Image #" .. k .. "]"
		if not string.find(text, marker, 1, true) then
			text ..= (if text == "" then "" else " ") .. marker
		end
	end
	return text
end

-- Takes the waiting pictures: previews for the transcript, and what the engine is sent.
function images.take(bot: any): (any, any)
	local list = bot.images
	if not list or #list == 0 then
		return nil, nil
	end
	local shown, content = {}, {}
	for _, image in list do
		table.insert(shown, { w = image.w, h = image.h, name = image.name, thumb = image.thumb })
		table.insert(content, { type = "image", data = tern.base64.encode(tern.fs.read(image.file)), mimeType = image.mime })
		forget(image)
	end
	bot.images = {}
	return shown, content
end

function images.previews(bot: any): any
	local out = {}
	for _, image in bot.images or {} do
		table.insert(out, { id = image.id, w = image.w, h = image.h, name = image.name, thumb = image.thumb })
	end
	return out
end

return images
