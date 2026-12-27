--!strict
-- Pictures waiting in a bot's composer. Their data stays in files until the message goes; the panel gets previews.
-- The bot is told where each picture's file is, so pasted ones are kept for a day.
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
		local w, h, mime, name, path = string.match(r.stdout, "^(%d+) (%d+) (%S+) ([^\n]*)\n([^\n]*)")
		if r.status == 0 and w and path and path ~= "" then
			local thumb_bytes = tern.fs.read(out .. ".thumb.jpg")
			table.insert(bot.images, { id = id, w = tonumber(w), h = tonumber(h), mime = mime, name = name,
				thumb = tern.base64.encode(thumb_bytes), file = out .. ".raw", path = path })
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

-- omp's own wording for a picture's file (its image-attachment.md). omp says it itself only for files it opened.
local SOURCE = [[The user attached an image as `[Image #%d]` in their visible message.

Source path: `%s`

The image is attached to this message — do not `read` the file just to view it again. Use the source path with file tools only when you need the file's bytes — to copy, upload, or pass it to a tool that cannot take an image.]]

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

-- Takes the waiting pictures: previews for the transcript, what omp is sent, and `text` as omp's own composer
-- would send it: markers with sizes, then what only the bot reads.
function images.take(bot: any, text: string): (any, any, string)
	local list = bot.images
	if not list or #list == 0 then
		return nil, nil, text
	end
	local prompt = string.gsub(text, "%[Image #(%d+)%]", function(digits)
		local image = list[tonumber(digits)]
		return if image then string.format("[Image #%s, %dx%d]", digits, image.w, image.h) else nil
	end)
	local shown, content = {}, {}
	for k, image in list do
		prompt ..= "\n\n" .. string.format(SOURCE, k, image.path)
		table.insert(shown, { w = image.w, h = image.h, name = image.name, thumb = image.thumb })
		if bot.live then
			table.insert(content, { type = "image", data = tern.base64.encode(tern.fs.read(image.file)), mimeType = image.mime })
		end
		forget(image)
	end
	bot.images = {}
	return shown, content, prompt
end

function images.previews(bot: any): any
	local out = {}
	for _, image in bot.images or {} do
		table.insert(out, { id = image.id, w = image.w, h = image.h, name = image.name, thumb = image.thumb })
	end
	return out
end

return images
