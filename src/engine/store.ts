/** The team on disk: one JSON file written whole, and a line-per-message file for each group. */
import * as fs from "node:fs";
import * as path from "node:path";
import { root, roomPath, soulPath } from "./paths";
import type { BotSpec, MailDetails, Page, RoomLine, RoomSpec, RoutineSpec } from "./protocol";
import type { Settings } from "./settings";

/** Work one bot has from another, or a member's turn in a group. */
export interface Job {
	id: string;
	to: string;
	/** Who gets the answer: a bot, or none for a turn in `room`. */
	from?: string;
	room?: string;
	text: string;
	/** The job its sender was on. */
	parent?: string;
	/** How far this is from the last thing the user said. */
	hops: number;
	/** Jobs it waits for. */
	waits: string[];
	said?: string;
	/** Times the user gave the bot something else meanwhile. */
	cut: number;
}

export interface InboxItem {
	mail: MailDetails;
	/** What the model reads. */
	prompt: string;
	job?: string;
	hops: number;
}

export interface Saved {
	version: 1;
	/** Each with its line in the chat list. */
	bots: (BotSpec & { line: string; at: number })[];
	rooms: RoomSpec[];
	routines: RoutineSpec[];
	jobs: Job[];
	inbox: Record<string, InboxItem[]>;
	/** Bots in the middle of something, and the job it is for. */
	busy: Record<string, { job?: string; hops: number }>;
	settings: Partial<Settings>;
	/** Data folders of ompa 0.5 whose bots are on the team, see `import.ts`. */
	imported?: string[];
}

const FILE = (): string => path.join(root(), "team.json");

export function load(): Saved | undefined {
	let text: string;
	try {
		text = fs.readFileSync(FILE(), "utf8");
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
		throw error;
	}
	// A broken file is an error: starting an empty team would overwrite the real one.
	return JSON.parse(text) as Saved;
}

export function save(state: Saved): void {
	fs.mkdirSync(root(), { recursive: true, mode: 0o700 });
	const next = `${FILE()}.next`;
	fs.writeFileSync(next, JSON.stringify(state), { mode: 0o600 });
	fs.renameSync(next, FILE());
}

export function readSoul(id: string): string {
	return fs.readFileSync(soulPath(id), "utf8");
}
export function writeSoul(id: string, text: string): void {
	fs.mkdirSync(path.dirname(soulPath(id)), { recursive: true, mode: 0o700 });
	fs.writeFileSync(soulPath(id), text, { mode: 0o600 });
}

export function starterSoul(name: string, role: string, voice?: string): string {
	return `# ${name}

## Identity
You are ${name}. One job: ${/\p{P}$/u.test(role) ? role : `${role}.`}

## Style
${voice || "Plain and brief. Lead with the result, then what you did."}

## Avoid
- Work outside your one job. Hand it to another bot.
- Changing or deleting anything before saying what and where.
- Guessing. Say what you checked and what you did not.
`;
}

/** A group's messages. Kept in memory: a group is short next to a bot's own chat. */
export class RoomLog {
	readonly lines: RoomLine[];
	readonly #file: string;

	constructor(id: string) {
		this.#file = roomPath(id);
		fs.mkdirSync(path.dirname(this.#file), { recursive: true, mode: 0o700 });
		let text = "";
		try {
			text = fs.readFileSync(this.#file, "utf8");
		} catch (error) {
			if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
		}
		// A crash can cut the last line short; it was never shown as sent.
		const whole = text.slice(0, text.lastIndexOf("\n") + 1);
		if (whole.length !== text.length) fs.writeFileSync(this.#file, whole, { mode: 0o600 });
		this.lines = whole.split("\n").filter(Boolean).map(line => JSON.parse(line) as RoomLine);
	}

	add(line: RoomLine): void {
		this.lines.push(line);
		fs.appendFileSync(this.#file, `${JSON.stringify(line)}\n`, { mode: 0o600 });
	}

	remove(): void {
		fs.rmSync(this.#file, { force: true });
	}
}

/** The `limit` items before the one with id `before`, or the last ones. */
export function page<T extends { id: string }>(all: readonly T[], before: string | undefined, limit: number): Page<T> {
	let end = all.length;
	if (before !== undefined) {
		end = all.findLastIndex(item => item.id === before);
		if (end < 0) return { items: [], more: false };
	}
	const start = Math.max(0, end - limit);
	return { items: all.slice(start, end), more: start > 0 };
}
