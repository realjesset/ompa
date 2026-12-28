/** Pictures for the terminal: attached ones, files a reply names, and SVG turned into pixels. */
import * as os from "node:os";
import * as path from "node:path";
import { rasterizeSvg } from "@oh-my-pi/pi-natives";
import { type Signal, signal } from "@oh-my-pi/pi-tui";
import { registerBlob } from "@oh-my-pi/pi-tui/native/blobs";
import type { Theme } from "@oh-my-pi/pi-tui/theme/contract";
import { type Fate, fateOf, sniff } from "../engine/photos";
import type { Picture } from "./blocks";

export interface Shown {
	blob: string;
	w: number;
	h: number;
}

const MOST_BYTES = 20 * 1024 * 1024;

export function shown(bytes: Uint8Array): Shown | undefined {
	const found = sniff(bytes);
	return found && { blob: registerBlob(bytes, found.mime), w: found.w, h: found.h };
}

type State = Shown | "loading" | "failed";
const MOST_CACHED = 64;

/** `first` until `make` is done, then what it made; kept by key for as long as the last few are. */
function keeper<T>(): (key: string, first: T, make: () => Promise<T>, failed: T) => () => T {
	const cache = new Map<string, Signal<T>>();
	return (key, first, make, failed) => {
		let state = cache.get(key);
		if (!state) {
			const made = signal<T>(first);
			state = made;
			cache.set(key, made);
			if (cache.size > MOST_CACHED) cache.delete(cache.keys().next().value ?? "");
			make().then(result => made.set(result), () => made.set(failed));
		}
		return state;
	};
}

const drawn = keeper<State>();
const once = (key: string, make: () => Promise<Shown | undefined>): (() => State) => drawn(key, "loading", async () => (await make()) ?? "failed", "failed");

const fates = keeper<Fate>();
export const fate = (picture: Picture): (() => Fate) => fates(`${picture.data.length}:${Bun.hash(picture.data)}`, "clean", () => fateOf(picture), "not at all");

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
