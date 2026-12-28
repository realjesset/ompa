/** Photos with everything a phone, an editor or a chat app may leave in them, each piece marked so a test can find it. */
import { crc32, deflateSync } from "node:zlib";

const u16 = (n: number) => Buffer.from([n >> 8, n & 0xff]);
const u32 = (n: number) => Buffer.from([n >>> 24, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff]);
const segment = (marker: number, body: Buffer) => Buffer.concat([Buffer.from([0xff, marker]), u16(body.length + 2), body]);
const chunk = (name: string, body: Buffer) => Buffer.concat([u32(body.length), Buffer.from(name), body, u32(crc32(Buffer.concat([Buffer.from(name), body])))]);

/** Exif with how to turn the picture (6: a quarter to the right), and a camera called MAKER-MARK. */
const exifOf = (turn: number) => Buffer.concat([
	Buffer.from("MM\0*"), u32(8), u16(2),
	u16(0x0112), u16(3), u32(1), u16(turn), u16(0),
	u16(0x010f), u16(2), u32(11), u32(38),
	u32(0), Buffer.from("MAKER-MARK\0"),
]);

const MARKS = ["Exif", "eXIf", "EXIF", "MAKER-MARK", "XMP-MARK", "ICC_PROFILE", "iCCP", "ICCP", "PLACE-MARK", "NOTE-MARK", "AFTER-MARK"];
export const marksIn = (bytes: Uint8Array): string[] => MARKS.filter(mark => Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength).includes(mark));

/** `width`×`height`: red on the left, blue on the right, or see-through instead of blue; green along the left's top. */
async function plain(width: number, height: number, clear = false): Promise<Buffer> {
	const row = Buffer.alloc(1 + width * 4);
	for (let x = 0; x < width; x++) row.set(x < width / 2 ? [255, 0, 0, 255] : clear ? [0, 0, 0, 0] : [0, 0, 255, 255], 1 + x * 4);
	const header = Buffer.concat([u32(width), u32(height), Buffer.from([8, 6, 0, 0, 0])]);
	const top = Buffer.from(row);
	for (let x = 0; x < width / 2; x++) top.set([0, 255, 0, 255], 1 + x * 4);
	const pixels = deflateSync(Buffer.concat(Array.from({ length: height }, (_, y) => (y < height / 4 ? top : row))));
	return Buffer.concat([Buffer.from("89504e470d0a1a0a", "hex"), chunk("IHDR", header), chunk("IDAT", pixels), chunk("IEND", Buffer.alloc(0))]);
}

export async function jpeg({ turn = 6, width = 400, height = 300 } = {}): Promise<Buffer> {
	const made = Buffer.from(await new Bun.Image(await plain(width, height)).jpeg({ quality: 90 }).bytes());
	return Buffer.concat([
		made.subarray(0, 2),
		segment(0xe1, Buffer.concat([Buffer.from("Exif\0\0"), exifOf(turn)])),
		segment(0xe1, Buffer.from("http://ns.adobe.com/xap/1.0/\0XMP-MARK")),
		segment(0xe2, Buffer.from("ICC_PROFILE\0\x01\x01PLACE-MARK")),
		segment(0xed, Buffer.from("Photoshop 3.0\0PLACE-MARK")),
		segment(0xfe, Buffer.from("NOTE-MARK")),
		made.subarray(2),
		Buffer.from("AFTER-MARK"),
	]);
}

export async function png(turn = 6): Promise<Buffer> {
	const made = await plain(400, 300, true);
	return Buffer.concat([made.subarray(0, 33), chunk("eXIf", exifOf(turn)), chunk("tEXt", Buffer.from("Comment\0NOTE-MARK")), made.subarray(33), Buffer.from("AFTER-MARK")]);
}

export async function webp(turn = 6): Promise<Buffer> {
	const exif = exifOf(turn);
	const made = Buffer.from(await new Bun.Image(await plain(400, 300)).webp({ quality: 90 }).bytes());
	const size = Buffer.alloc(4);
	size.writeUInt32LE(exif.length);
	const all = Buffer.concat([made, Buffer.from("EXIF"), size, exif, Buffer.alloc(exif.length & 1)]);
	all.writeUInt32LE(all.length - 8, 4);
	return all;
}
