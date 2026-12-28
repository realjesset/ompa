/**
 * A model gets a picture's pixels and nothing else. Photos carry the place and time they were taken, the
 * camera, sometimes a thumbnail from before they were cropped; omp sends small ones on as they are.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { ImageContent, TextContent } from "@oh-my-pi/pi-ai";
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

const JPEG_QUALITY = 92;
const PNG_START = 8;
/** The chunks that make up the pixels. Everything not named here counts as hidden data. */
const PNG_PARTS: Record<string, true> = { IHDR: true, PLTE: true, tRNS: true, IDAT: true, IEND: true };
const WEBP_PARTS: Record<string, true> = { "VP8 ": true, VP8L: true, VP8X: true, ALPH: true };
const LEFT_OUT = "[A picture was left out: it could not be opened]";
const AS_IT_WAS = "[This picture was sent with its hidden data, such as the place and time: it could not be removed]";

const viewOf = (bytes: Uint8Array) => new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
const nameAt = (bytes: Uint8Array, at: number) => String.fromCharCode(...bytes.subarray(at, at + 4));

/** The picture's parts that hold pixels, `clean` when there was nothing else; undefined when it isn't whole. */
interface Parts {
	keep: Uint8Array[];
	clean: boolean;
}

/** Pixel size and type from a picture's first bytes; undefined for what neither models nor terminals take. */
export function sniff(bytes: Uint8Array): { w: number; h: number; mime: string } | undefined {
	const view = viewOf(bytes);
	if (bytes.length > 24 && view.getUint32(0) === 0x89504e47) return { w: view.getUint32(16), h: view.getUint32(20), mime: "image/png" };
	if (bytes.length > 10 && view.getUint32(0) === 0x47494638) return { w: view.getUint16(6, true), h: view.getUint16(8, true), mime: "image/gif" };
	if (bytes.length > 30 && view.getUint32(0) === 0x52494646 && view.getUint32(8) === 0x57454250) {
		const kind = nameAt(bytes, 12);
		if (kind === "VP8X") return { w: 1 + (view.getUint32(24, true) & 0xffffff), h: 1 + (view.getUint32(26, true) >>> 8), mime: "image/webp" };
		if (kind === "VP8 ") return { w: view.getUint16(26, true) & 0x3fff, h: view.getUint16(28, true) & 0x3fff, mime: "image/webp" };
		if (kind === "VP8L") {
			const bits = view.getUint32(21, true);
			return { w: 1 + (bits & 0x3fff), h: 1 + ((bits >>> 14) & 0x3fff), mime: "image/webp" };
		}
	}
	if (bytes.length > 4 && view.getUint16(0) === 0xffd8) {
		for (let at = 2; at + 9 < bytes.length; ) {
			if (bytes[at] !== 0xff) return undefined;
			const marker = bytes[at + 1] ?? 0;
			if (marker >= 0xc0 && marker <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(marker)) return { h: view.getUint16(at + 5), w: view.getUint16(at + 7), mime: "image/jpeg" };
			at += 2 + view.getUint16(at + 2);
		}
	}
	return undefined;
}

function pngParts(bytes: Uint8Array): Parts | undefined {
	const view = viewOf(bytes);
	const keep = [bytes.subarray(0, PNG_START)];
	let clean = true;
	for (let at = PNG_START; at + 12 <= bytes.length; ) {
		const end = at + 12 + view.getUint32(at);
		if (end > bytes.length) return undefined;
		const name = nameAt(bytes, at + 4);
		if (PNG_PARTS[name]) keep.push(bytes.subarray(at, end));
		else clean = false;
		if (name === "IEND") return { keep, clean: clean && end === bytes.length };
		at = end;
	}
	return undefined;
}

function jpegParts(bytes: Uint8Array): Parts | undefined {
	const view = viewOf(bytes);
	const keep = [bytes.subarray(0, 2)];
	let clean = true;
	for (let at = 2; at + 4 <= bytes.length; ) {
		if (bytes[at] !== 0xff) return undefined;
		const marker = bytes[at + 1] ?? 0;
		const end = at + 2 + view.getUint16(at + 2);
		if (end > bytes.length) return undefined;
		if (marker === 0xda) {
			// Inside the pixels 0xff is always escaped, so the first end marker is the end.
			const stop = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).indexOf("ffd9", end, "hex");
			if (stop < 0) return undefined;
			keep.push(bytes.subarray(at, stop + 2));
			return { keep, clean: clean && stop + 2 === bytes.length };
		}
		// JFIF without a thumbnail, and Adobe's note on how the colors are stored: both are about decoding.
		const decoding = (marker === 0xe0 && end - at === 18) || (marker === 0xee && end - at === 16);
		if ((marker >= 0xe0 && marker <= 0xef && !decoding) || marker === 0xfe) clean = false;
		else keep.push(bytes.subarray(at, end));
		at = end;
	}
	return undefined;
}

function webpIsClean(bytes: Uint8Array): boolean {
	const view = viewOf(bytes);
	if (8 + view.getUint32(4, true) !== bytes.length) return false;
	let at = 12;
	while (at + 8 <= bytes.length) {
		if (!WEBP_PARTS[nameAt(bytes, at)]) return false;
		const size = view.getUint32(at + 4, true);
		at += 8 + size + (size & 1);
	}
	return at === bytes.length;
}

function isClean(bytes: Uint8Array): boolean {
	if (bytes.length < 16) return false;
	const view = viewOf(bytes);
	if (view.getUint32(0) === 0x89504e47) return pngParts(bytes)?.clean === true;
	if (view.getUint16(0) === 0xffd8) return jpegParts(bytes)?.clean === true;
	return view.getUint32(0) === 0x52494646 && view.getUint32(8) === 0x57454250 && webpIsClean(bytes);
}

/** The Exif block of a PNG or a WebP. Bun turns a JPEG upright by it, but not these. */
function exifOf(bytes: Uint8Array, format: string): Uint8Array | undefined {
	const view = viewOf(bytes);
	const png = format === "png";
	for (let at = png ? PNG_START : 12; at + 8 <= bytes.length; ) {
		const size = png ? view.getUint32(at) : view.getUint32(at + 4, true);
		const name = nameAt(bytes, png ? at + 4 : at);
		if (name === "eXIf" || name === "EXIF") return bytes.subarray(at + 8, at + 8 + size);
		at += 8 + size + (png ? 4 : size & 1);
	}
	return undefined;
}

/** How the picture has to be turned, 1 to 8 as Exif counts them; 1 is upright. */
function turnOf(exif: Uint8Array): number {
	// Some writers keep the name a JPEG puts before the block.
	const block = nameAt(exif, 0) === "Exif" ? exif.subarray(6) : exif;
	if (block.length < 14) return 1;
	const view = viewOf(block);
	const little = view.getUint16(0) === 0x4949;
	const first = view.getUint32(4, little);
	if (first + 2 > block.length) return 1;
	for (let i = 0, at = first + 2; i < view.getUint16(first, little) && at + 12 <= block.length; i++, at += 12) {
		if (view.getUint16(at, little) === 0x0112) return view.getUint16(at + 8, little);
	}
	return 1;
}

function upright(image: Bun.Image, turn: number): Bun.Image {
	if (turn === 3) return image.rotate(180);
	if (turn === 5 || turn === 6) image.rotate(90);
	if (turn === 7 || turn === 8) image.rotate(270);
	if (turn === 4) return image.flip();
	return turn === 2 || turn === 5 || turn === 7 ? image.flop() : image;
}

const ownFolder = () => fs.promises.mkdtemp(path.join(os.tmpdir(), "ompa-picture-"));

/** HEIC and AVIF keep the turn outside Exif, where Bun does not look; macOS moves it into the JPEG it makes. */
async function heifToJpeg(bytes: Uint8Array): Promise<Uint8Array> {
	if (process.platform !== "darwin") throw new Error("HEIC and AVIF pictures can only be sent from a Mac. Save it as JPEG or PNG first");
	const dir = await ownFolder();
	try {
		const [from, to] = [path.join(dir, "in"), path.join(dir, "out.jpg")];
		await fs.promises.writeFile(from, bytes, { mode: 0o600 });
		const made = Bun.spawn(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", "95", from, "--out", to], { stdin: "ignore", stdout: "ignore", stderr: "ignore" });
		if ((await made.exited) !== 0) throw new Error("The picture could not be read");
		return await fs.promises.readFile(to);
	} finally {
		await fs.promises.rm(dir, { recursive: true, force: true });
	}
}

/**
 * The same picture without its hidden data, upright; the bytes themselves when they had none.
 * Decodes and encodes again rather than cutting known fields out, so that fields nobody thought of go too.
 */
export async function cleanBytes(bytes: Uint8Array): Promise<Uint8Array> {
	if (isClean(bytes)) return bytes;
	const { format } = await new Bun.Image(bytes).metadata();
	if (format === "heic" || format === "avif") return cleanBytes(await heifToJpeg(bytes));
	const photo = format === "jpeg";
	const exif = format === "png" || format === "webp" ? exifOf(bytes, format) : undefined;
	const image = upright(new Bun.Image(bytes), exif ? turnOf(exif) : 1);
	const again = await (photo ? image.jpeg({ quality: JPEG_QUALITY }) : image.png()).bytes();
	// The encoder writes the color profile back, and a profile can name the device.
	const parts = photo ? jpegParts(again) : pngParts(again);
	if (!parts) throw new Error("The picture could not be read");
	return Buffer.concat(parts.keep);
}

export async function cleanImage(image: ImageContent): Promise<ImageContent> {
	const bytes = Buffer.from(image.data, "base64");
	const clean = await cleanBytes(bytes);
	return clean === bytes ? image : { ...image, data: Buffer.from(clean).toBase64(), mimeType: clean[0] === 0xff ? "image/jpeg" : "image/png" };
}

/** What the user sends: cleaned, else as it is. Only what no model could open is refused, and the draft stays. */
export async function cleanOrAsIs(image: ImageContent): Promise<ImageContent> {
	try {
		return await cleanImage(image);
	} catch (error) {
		if (sniff(Buffer.from(image.data, "base64"))) return image;
		throw error;
	}
}

/** Every request carries the whole chat, so a picture that needed cleaning would need it each time. */
const MOST_KEPT = 32;
const kept = new Map<string, Promise<ImageContent | undefined>>();

/** How a picture in a chat reached the model. omp takes one out that can't be opened: a provider would refuse the whole chat over it. */
export type Fate = "clean" | "as it was" | "not at all";
export async function fateOf({ data, mimeType }: { data: string; mimeType: string }): Promise<Fate> {
	if (await cleanOnce({ type: "image", data, mimeType })) return "clean";
	const opens = await new Bun.Image(Buffer.from(data, "base64")).resize(8, 8).png().bytes().catch(() => undefined);
	return opens ? "as it was" : "not at all";
}

/** `undefined` when it can't be cleaned. */
function cleanOnce(image: ImageContent): Promise<ImageContent | undefined> {
	const key = `${image.data.length}:${Bun.hash(image.data)}`;
	const known = kept.get(key);
	if (known) return known;
	const made = cleanImage(image).then(
		clean => {
			if (clean === image) kept.delete(key);
			return clean;
		},
		() => undefined,
	);
	kept.set(key, made);
	if (kept.size > MOST_KEPT) kept.delete(kept.keys().next().value ?? "");
	return made;
}

/** What goes to the model for `image`: clean, else as it was; undefined for what no model could open. */
async function forModel(image: ImageContent): Promise<ImageContent | undefined> {
	return (await cleanOnce(image)) ?? (sniff(Buffer.from(image.data, "base64")) && image);
}

/** `content` with its pictures cleaned; undefined when there was nothing to do. */
async function cleanContent<T extends { type: string }>(content: readonly T[]): Promise<(T | TextContent)[] | undefined> {
	let changed = false;
	const out = await Promise.all(
		content.map(async part => {
			if (part.type !== "image") return part;
			const image = part as unknown as ImageContent;
			const clean = await forModel(image);
			if (clean === image) return part;
			changed = true;
			return clean ? (clean as unknown as T) : { type: "text" as const, text: LEFT_OUT };
		}),
	);
	return changed ? out : undefined;
}

const PHOTO_NAME = /\.(jpe?g|png|webp|gif|bmp|tiff?|hei[cf]|avif)$/i;

/** For each bot and, as omp hands its extensions on, for the helpers a bot starts. */
export function photoRules(pi: ExtensionAPI): void {
	const copies = new Map<string, string>();
	const asTheyWere = new Set<string>();

	// `read photo.jpg?q=…` sends the file to a vision model from inside the tool, so it gets a clean copy to read.
	pi.on("tool_call", async (event, ctx) => {
		if (event.toolName !== "read") return;
		const target = "path" in event.input ? event.input.path : undefined;
		const [, name, question] = (typeof target === "string" && /^(.*?)(\?q=.*)$/s.exec(target)) || [];
		if (!name || !question || /^https?:/i.test(name)) return;
		const file = path.resolve(ctx.cwd, name.replace(/^~(?=\/)/, os.homedir()));
		const bytes = await fs.promises.readFile(file).catch(() => undefined);
		if (!bytes) return;
		const clean = await cleanBytes(bytes).catch(() => undefined);
		// omp's `?q=` also takes JSON, PDF pages and SVG, which are no pictures with hidden data.
		if (!clean && PHOTO_NAME.test(name)) asTheyWere.add(event.toolCallId);
		if (!clean || clean === bytes) return;
		const dir = await ownFolder();
		copies.set(event.toolCallId, dir);
		const copy = path.join(dir, `picture${clean[0] === 0xff ? ".jpg" : ".png"}`);
		await fs.promises.writeFile(copy, clean, { mode: 0o600 });
		return { input: { ...event.input, path: `${copy}${question}` } };
	});

	pi.on("tool_result", async event => {
		const dir = copies.get(event.toolCallId);
		if (dir) {
			copies.delete(event.toolCallId);
			await fs.promises.rm(dir, { recursive: true, force: true });
		}
		const content = await cleanContent(event.content);
		if (!asTheyWere.delete(event.toolCallId) || event.isError) return content && { content };
		return { content: [...(content ?? event.content), { type: "text" as const, text: AS_IT_WAS }] };
	});

	// What came in by neither road: files named with @ in a message, and chats from before.
	pi.on("context", async event => {
		let changed = false;
		const messages = await Promise.all(
			event.messages.map(async message => {
				if (message.role === "fileMention") {
					const files = await Promise.all(
						message.files.map(async file => {
							const image = file.image && (await forModel(file.image));
							if (image === file.image) return file;
							changed = true;
							return image ? { ...file, image } : { ...file, image: undefined, content: LEFT_OUT };
						}),
					);
					return { ...message, files };
				}
				if (!("content" in message) || !Array.isArray(message.content)) return message;
				const content = await cleanContent(message.content as { type: string }[]);
				if (!content) return message;
				changed = true;
				return { ...message, content } as typeof message;
			}),
		);
		return changed ? { messages } : undefined;
	});
}
