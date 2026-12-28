/** Cleaning a picture on its own; `engine.test.ts` follows one to the model. */
import { expect, test } from "bun:test";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { inflateSync } from "node:zlib";
import { cleanBytes, cleanOrAsIs, fateOf } from "../src/engine/photos";
import { jpeg, marksIn, png, webp } from "./photo";

const size = async (bytes: Uint8Array) => {
	const { width, height, format } = await new Bun.Image(bytes).metadata();
	return `${format} ${width}x${height}`;
};

test("a photo keeps only its pixels, and stands upright without the note that turned it", async () => {
	const photo = await jpeg();
	expect(marksIn(photo)).toEqual(["Exif", "MAKER-MARK", "XMP-MARK", "ICC_PROFILE", "PLACE-MARK", "NOTE-MARK", "AFTER-MARK"]);
	const clean = await cleanBytes(photo);
	expect(marksIn(clean)).toEqual([]);
	expect(await size(clean)).toBe("jpeg 300x400");
	// Red was on the left; a quarter turn to the right puts it on top.
	expect(await colors(clean)).toEqual(["red", "green", "blue", "blue"]);
});

test("every way a photo can lie is set upright, in a WebP and a PNG as in a JPEG", async () => {
	for (let turn = 1; turn <= 8; turn++) {
		const right = await cleanBytes(await jpeg({ turn }));
		const webpToo = await cleanBytes(await webp(turn));
		expect([turn, await colors(webpToo)]).toEqual([turn, await colors(right)]);
		const [a, b] = [await new Bun.Image(await cleanBytes(await png(turn))).metadata(), await new Bun.Image(right).metadata()];
		expect([turn, a.width, a.height]).toEqual([turn, b.width, b.height]);
	}
});

test.skipIf(process.platform !== "darwin")("a HEIC as an iPhone takes it becomes an upright JPEG, with nothing left beside it", async () => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "ompa-test-"));
	const [from, to] = [path.join(dir, "a.jpg"), path.join(dir, "a.heic")];
	fs.writeFileSync(from, await jpeg());
	expect(Bun.spawnSync(["/usr/bin/sips", "-s", "format", "heic", from, "--out", to]).exitCode).toBe(0);
	const photo = fs.readFileSync(to);
	expect(marksIn(photo)).toContain("MAKER-MARK");
	const clean = await cleanBytes(photo);
	expect(marksIn(clean)).toEqual([]);
	expect(await size(clean)).toBe("jpeg 300x400");
	expect(await colors(clean)).toEqual(["red", "green", "blue", "blue"]);
	fs.rmSync(dir, { recursive: true });
	expect(fs.readdirSync(os.tmpdir()).filter(name => name.startsWith("ompa-picture-"))).toEqual([]);
});

test("a PNG and a WebP lose theirs too, and see-through stays see-through", async () => {
	const [a, b] = [await png(), await webp()];
	expect(marksIn(a)).toEqual(["eXIf", "MAKER-MARK", "NOTE-MARK", "AFTER-MARK"]);
	expect(marksIn(b)).toEqual(["EXIF", "MAKER-MARK"]);
	expect(marksIn(await cleanBytes(a))).toEqual([]);
	expect(marksIn(await cleanBytes(b))).toEqual([]);
	expect((await pixel(await cleanBytes(a), 200, 390))[3]).toBe(0);
});

test("a picture with nothing hidden is not touched", async () => {
	for (const make of [jpeg, png, webp]) {
		const clean = await cleanBytes(await make());
		expect(await cleanBytes(clean)).toBe(clean);
	}
});

test("what is no picture is refused", async () => {
	expect(cleanBytes(Buffer.from("not a picture at all"))).rejects.toThrow();
	expect(cleanBytes((await jpeg()).subarray(0, 200))).rejects.toThrow();
});

test("a picture that can't be cleaned goes on as it is, and the chat can tell", async () => {
	const photo = await png();
	expect(await fateOf({ data: photo.toBase64(), mimeType: "image/png" })).toBe("clean");
	photo.fill(0x55, photo.indexOf("IDAT") + 4, photo.indexOf("IDAT") + 40);
	const image = { type: "image" as const, data: photo.toBase64(), mimeType: "image/png" };
	expect(await cleanOrAsIs(image)).toBe(image);
	expect(await fateOf(image)).toBe("not at all");
	expect(cleanOrAsIs({ ...image, data: Buffer.from("no picture").toBase64() })).rejects.toThrow();
});

/** What is in the corners: top left, top right, bottom left, bottom right. */
async function colors(bytes: Uint8Array): Promise<string[]> {
	const { width, height } = await new Bun.Image(bytes).metadata();
	const at = [[20, 20], [width - 20, 20], [20, height - 20], [width - 20, height - 20]] as const;
	return Promise.all(at.map(async ([x, y]) => {
		const [r = 0, g = 0, b = 0] = await pixel(bytes, x, y);
		return r > 200 ? "red" : g > 200 ? "green" : b > 200 ? "blue" : "none";
	}));
}

/** Reads a pixel through a PNG whose rows Bun leaves unfiltered at level 0. */
async function pixel(bytes: Uint8Array, x: number, y: number): Promise<number[]> {
	const out = Buffer.from(await new Bun.Image(bytes).png({ compressionLevel: 0 }).bytes());
	const width = out.readUInt32BE(16);
	const channels = out[25] === 6 ? 4 : 3;
	const parts: Buffer[] = [];
	for (let at = 8; at < out.length; at += 12 + out.readUInt32BE(at)) if (out.toString("latin1", at + 4, at + 8) === "IDAT") parts.push(out.subarray(at + 8, at + 8 + out.readUInt32BE(at)));
	const rows = inflateSync(Buffer.concat(parts));
	const at = y * (1 + width * channels) + 1 + x * channels;
	return [...rows.subarray(at, at + channels)];
}
