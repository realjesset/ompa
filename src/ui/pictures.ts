/** Pictures for the terminal: attached ones, files a reply names, and SVG turned into pixels. */
import * as os from "node:os";
import * as path from "node:path";
import { rasterizeSvg } from "@oh-my-pi/pi-natives";
import { signal } from "@oh-my-pi/pi-tui";
import { registerBlob } from "@oh-my-pi/pi-tui/native/blobs";
import type { Theme } from "@oh-my-pi/pi-tui/theme/contract";

export interface Shown {
	blob: string;
	w: number;
	h: number;
}

const MOST_BYTES = 20 * 1024 * 1024;

/** Pixel size and type from a picture's first bytes; undefined for what terminals don't draw. */
export function sniff(bytes: Uint8Array): { w: number; h: number; mime: string } | undefined {
	const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
	if (bytes.length > 24 && view.getUint32(0) === 0x89504e47) return { w: view.getUint32(16), h: view.getUint32(20), mime: "image/png" };
	if (bytes.length > 10 && view.getUint32(0) === 0x47494638) return { w: view.getUint16(6, true), h: view.getUint16(8, true), mime: "image/gif" };
	if (bytes.length > 30 && view.getUint32(0) === 0x52494646 && view.getUint32(8) === 0x57454250) {
		const kind = String.fromCharCode(...bytes.subarray(12, 16));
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

export function shown(bytes: Uint8Array): Shown | undefined {
	const found = sniff(bytes);
	return found && { blob: registerBlob(bytes, found.mime), w: found.w, h: found.h };
}

type State = Shown | "loading" | "failed";
const cache = new Map<string, ReturnType<typeof signal<State>>>();
const MOST_CACHED = 64;

function once(key: string, make: () => Promise<Shown | undefined>): ReturnType<typeof signal<State>> {
	let state = cache.get(key);
	if (!state) {
		const made = signal<State>("loading");
		state = made;
		cache.set(key, made);
		if (cache.size > MOST_CACHED) cache.delete(cache.keys().next().value ?? "");
		make().then(result => made.set(result ?? "failed"), () => made.set("failed"));
	}
	return state;
}

/** A picture a reply names. Files on this machine and data URIs only: a reply must not make the screen call the web. */
export function fromPath(src: string, home: string): () => State {
	return once(`path:${home}:${src}`, async () => {
		const data = /^data:image\/[\w.+-]+;base64,(.+)$/s.exec(src)?.[1];
		if (data) return shown(Buffer.from(data, "base64"));
		if (/^[a-z][\w+.-]*:/i.test(src) && !src.startsWith("file://")) return undefined;
		const plain = src.startsWith("file://") ? Bun.fileURLToPath(src) : src.replace(/^~(?=\/)/, os.homedir());
		const file = Bun.file(path.resolve(home, plain));
		if (file.size > MOST_BYTES) return undefined;
		if (/\.svg$/i.test(plain)) return raster(await file.text(), "#c8c8c8");
		return shown(await file.bytes());
	});
}

const SCALE = 2;
async function raster(source: string, ink: string): Promise<Shown | undefined> {
	const coloured = source.replace(/<svg\b/i, `<svg color="${ink}"`);
	const png = await rasterizeSvg(Buffer.from(coloured), 1600, 1200, SCALE);
	return shown(png);
}

/** The theme's color for each name a reply's SVG may use (`var(--accent)`), as omp's own figures take them. */
export function fromSvg(source: string, theme: Theme): () => State {
	const named: Record<string, string> = {
		fg: "text", muted: "muted", border: "borderMuted", surface: "userMessageBg", accent: "accent", success: "success", warning: "warning", error: "error",
		c1: "accent", c2: "success", c3: "warning", c4: "error", c5: "syntaxKeyword", c6: "syntaxType",
	};
	const hex = (key: string): string => {
		const value = theme.hex(key as never);
		return typeof value === "string" && value ? value : theme.dark ? "#d8d8d8" : "#202020";
	};
	const ink = hex("text");
	const inked = source.replace(/var\(--([\w-]+)(?:\s*,[^)]*)?\)/g, (_all, name: string) => hex(named[name] ?? "text"));
	return once(`svg:${ink}:${Bun.hash(inked)}`, () => raster(inked, ink));
}
