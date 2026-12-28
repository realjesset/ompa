/**
 * The bots of ompa 0.5, which lived in the data folder of its Tern plugin. Nothing there is ever changed, so the user
 * can go back. What is made for a bot before the team is saved with it is noted in `importing/` under ompa's root,
 * one folder `<bot>.<session>` for each: after a crash that is cleared away and the import starts over.
 */
import { Database, SQLiteError } from "bun:sqlite";
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import { logger, SessionManager } from "@oh-my-pi/pi-coding-agent";
import { findRecentSessionContinuation } from "@oh-my-pi/pi-coding-agent/session/session-listing";
import { type Learned, type Lessons, slug } from "./learn";
import { botDir, botHome, root, spaceDir } from "./paths";
import type { Access, Folder, Place, RoomLine, RoutineSpec } from "./protocol";
import { nextRun, whenText } from "./routines";
import { type Change, CHOICES, type Settings } from "./settings";
import { openable, run } from "./space";
import { starterSoul, writeSoul } from "./store";

/** 0.5 lets go of its file a moment after it was asked to. */
const LOCK_TRIES = 10;
const LOCK_MS = 400;
const COPY_S = 3600;

export interface OldBot {
	id: string;
	name: string;
	role: string;
	model?: string;
	effort?: string;
	access: Access;
	place: Place;
	unread: number;
	line: string;
	at: number;
	/** omp's id for its conversation. */
	session: string;
}
export interface OldRoom {
	id: string;
	name: string;
	topic: string;
	members: string[];
	unread: number;
	messages: OldMessage[];
}
interface OldMessage {
	/** `you`, or a bot's id. */
	from: string;
	by?: string;
	text?: string;
	/** Set for a line of ompa's own. */
	event?: string;
	day?: string;
	time?: string;
}
interface OldRoutine {
	bot: string;
	what: string;
	/** Minutes; or a time on days, where "1" is Monday; or once, in epoch seconds. */
	when: { every: number } | { at: string; days: string } | { once: number };
	on: boolean;
	next?: number;
	last_at?: number;
}
export interface Old {
	bots: OldBot[];
	rooms: OldRoom[];
	routines: OldRoutine[];
	settings: Record<string, unknown>;
}

/** A bot or a group, as 0.5 saved it. */
interface OldRecord {
	group?: boolean;
	name: string;
	role: string;
	model?: string;
	effort?: string;
	access?: string;
	place?: string;
	session?: string;
	last?: string;
	time?: string;
	day?: string;
	unread?: number;
	n: number;
	members?: string[];
	topic?: string;
}

const ACCESS: Record<string, Access> = { "Ask before writes": "ask", "Ask for everything": "ask", "Read only": "read" };
const PLACE: Record<string, Place> = { own: "space", container: "space", mac: "computer" };

const work = (): string => path.join(root(), "importing");
/** 0.5 kept the day and the minute, on the user's own clock. */
const timeOf = ({ day, time }: { day?: string; time?: string }): number => (day && time ? new Date(`${day}T${time}`).getTime() : 0);

// ─── Reading ──────────────────────────────────────────────────────────────

/** All there is in `dir`, or nothing when no 0.5 has been there. */
export async function readOld(dir: string): Promise<Old | undefined> {
	const file = path.join(dir, "bots.db");
	if (!fs.existsSync(file)) return undefined;
	for (let tries = 1; ; tries++) {
		const old = readDb(file);
		if (old !== "busy") return old.bots.length ? old : undefined;
		if (tries === LOCK_TRIES) throw new Error("Another Tern still has your bots open. Close it, then try again");
		await Bun.sleep(LOCK_MS);
	}
}

function readDb(file: string): Old | "busy" {
	// SQLite writes a `-shm` beside a file it only reads. Through a link in a folder of ours that lands here, and a
	// lock on the file still counts.
	const dir = path.join(work(), "db");
	fs.rmSync(dir, { recursive: true, force: true });
	fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
	const link = path.join(dir, "bots.db");
	const state = (): string => [file, `${file}-wal`].map(one => fs.statSync(one, { throwIfNoEntry: false })).map(stat => (stat ? `${stat.size} ${stat.mtimeMs}` : "none")).join();
	let db: Database | undefined;
	try {
		const before = state();
		try {
			fs.linkSync(file, link);
		} catch (error) {
			if (!["EXDEV", "EPERM", "ENOTSUP"].includes((error as NodeJS.ErrnoException).code ?? "")) throw error;
			fs.copyFileSync(file, link); // another disk, or one without links
		}
		if (fs.existsSync(`${file}-wal`)) fs.copyFileSync(`${file}-wal`, `${link}-wal`);
		db = new Database(link, { readonly: true });
		const old = readAll(db);
		// Written to since the copy: the two halves may not belong together.
		return state() === before ? old : "busy";
	} catch (error) {
		if (error instanceof SQLiteError && error.code?.startsWith("SQLITE_BUSY")) return "busy";
		throw error;
	} finally {
		db?.close();
		fs.rmSync(dir, { recursive: true, force: true });
	}
}

function readAll(db: Database): Old {
	const state = new Map(db.query<{ key: string; body: string }, []>("SELECT key, body FROM state").all().map(({ key, body }) => [key, JSON.parse(body)]));
	const messages = db.query<{ body: string }, [string]>("SELECT body FROM message WHERE bot = ? ORDER BY i");
	const old: Old = { bots: [], rooms: [], routines: state.get("routines")?.list ?? [], settings: state.get("settings") ?? {} };
	for (const id of (state.get("order") ?? []) as string[]) {
		const { name, unread = 0, ...record } = state.get(`bot:${id}`) as OldRecord;
		if (record.group) {
			old.rooms.push({ id, name, unread, topic: record.topic ?? "", members: record.members ?? [], messages: messages.all(id).map(({ body }) => JSON.parse(body)) });
			continue;
		}
		old.bots.push({
			id, name, unread,
			role: record.role,
			...(record.model ? { model: record.model } : {}),
			...(record.effort ? { effort: record.effort } : {}),
			access: ACCESS[record.access ?? ""] ?? "ask",
			place: PLACE[record.place ?? ""] ?? "space",
			// "Ready" is what 0.5 showed for a bot that had said nothing.
			line: record.n ? (record.last ?? "") : "",
			at: record.n ? timeOf(record) : 0,
			session: record.session ?? "",
		});
	}
	return old;
}

// ─── Bots ─────────────────────────────────────────────────────────────────

export interface Brought {
	folders?: Folder[];
	sessionFile?: string;
	/** Why not all of its files came along. */
	lost?: string;
}

/** Makes the new bot `id` of `bot`: its character, its files and its conversation. */
export async function bringBot(dir: string, bot: OldBot, id: string): Promise<Brought> {
	const session = Bun.randomUUIDv7();
	const stage = path.join(work(), `${id}.${session}`);
	fs.mkdirSync(stage, { recursive: true, mode: 0o700 });
	// From here on the id is taken.
	fs.mkdirSync(botHome(id), { recursive: true, mode: 0o700 });
	const soul = path.join(dir, "souls", bot.id, "SOUL.md");
	writeSoul(id, fs.existsSync(soul) ? fs.readFileSync(soul, "utf8") : starterSoul(bot.name, bot.role));

	const space = path.join(process.env.OMPA_HOME ?? path.join(os.homedir(), ".ompa"), "bots", bot.id);
	const recipe = path.join(space, "setup.sh");
	if (fs.existsSync(recipe)) fs.writeFileSync(path.join(botDir(id), "setup.sh"), fs.readFileSync(recipe), { mode: 0o600 });
	const folders = foldersOf(path.join(space, "folders"));
	const lost = await bringFiles(path.join(space, "home"), path.join(stage, "space"), spaceDir(id));
	const sessionFile = await bringSession(path.join(dir, "agents", bot.id, "sessions"), bot, id, session);
	return { ...(folders.length ? { folders } : {}), ...(sessionFile ? { sessionFile } : {}), ...(lost ? { lost } : {}) };
}

/** The user's folders that were open to it, as far as they still may be. */
function foldersOf(file: string): Folder[] {
	if (!fs.existsSync(file)) return [];
	return [...fs.readFileSync(file, "utf8").matchAll(/^(r[ow])\t(.+)$/gm)].flatMap(([, how, given = ""]) => {
		try {
			return [{ path: openable(given), write: how === "rw" }];
		} catch (error) {
			logger.warn("ompa: a folder is not open to a bot any more", { folder: given, error: String(error) });
			return [];
		}
	});
}

/** By way of `stage`: a copy that outlives a crash of ours must not write where the next one does. */
async function bringFiles(from: string, stage: string, to: string): Promise<string | undefined> {
	if (!fs.existsSync(from)) return undefined;
	fs.mkdirSync(stage, { mode: 0o700 });
	const { code, err } = await run(["/bin/cp", "-RPp", `${from}/.`, stage], { seconds: COPY_S });
	if (code !== 0 && (/No space left/i.test(err) || !err.trim())) throw new Error(`A bot's files could not be copied: ${err.trim() || "it took too long"}`);
	fs.renameSync(stage, to);
	// One unreadable file, or a socket, holds nothing else back.
	return code === 0 ? undefined : err.trim();
}

/** omp ties a conversation to the folder named in its first line; a fork is the whole of it with another one there. */
async function bringSession(dir: string, bot: OldBot, id: string, session: string): Promise<string | undefined> {
	const name = bot.session && fs.existsSync(dir) ? fs.readdirSync(dir).find(name => name.endsWith(`_${bot.session}.jsonl`)) : undefined;
	if (!name) return undefined;
	const file = path.join(dir, name);
	// omp goes on in a new file when it can't write to the one it has.
	const newest = (await findRecentSessionContinuation(file))?.session.path ?? file;
	const manager = await SessionManager.forkFrom(newest, botHome(id), undefined, undefined, { sessionId: session, suppressBreadcrumb: true, repairInterruptedTail: true });
	try {
		await manager.setSessionName(bot.name, "user");
		return manager.getSessionFile();
	} finally {
		await manager.close();
	}
}

/** Clears away what an import has made for bots that did not get onto the team. */
export async function clearImport(onTeam: (id: string) => boolean): Promise<void> {
	if (!fs.existsSync(work())) return;
	for (const name of fs.readdirSync(work())) {
		const [, id, session] = /^([a-z0-9-]+)\.([0-9a-f-]{36})$/.exec(name) ?? [];
		if (!id || !session || onTeam(id)) continue;
		const sessions = SessionManager.getDefaultSessionDir(botHome(id));
		for (const file of fs.readdirSync(sessions)) if (file.includes(session)) fs.rmSync(path.join(sessions, file), { recursive: true, force: true });
		fs.rmSync(botDir(id), { recursive: true, force: true });
	}
	// Last, as it says what to clear. A copy cut off from us may still write here; what stays goes the next time.
	await run(["/bin/rm", "-rf", work()], { seconds: COPY_S });
}

// ─── The rest ─────────────────────────────────────────────────────────────

export function linesOf(room: OldRoom, ids: ReadonlyMap<string, string>): RoomLine[] {
	let at = 0;
	return room.messages.flatMap((message): RoomLine[] => {
		const { from, by, text, event } = message;
		if (!text) return [];
		at = timeOf(message) || at;
		const who = event ? { from: "note", by: "ompa" } : from === "you" ? { from: "user", by: "You" } : { from: ids.get(from) ?? `gone:${from}`, by: by ?? "A bot" };
		return [{ id: crypto.randomUUID(), at, ...who, text }];
	});
}

/** The next run is always ahead: what was missed stays missed. */
export function routineOf({ what, when, on, next = 0, last_at }: OldRoutine, bot: string, now: number): RoutineSpec {
	const made = { id: crypto.randomUUID(), bot, task: what, on, ...(last_at ? { last: last_at * 1000 } : {}) };
	if ("every" in when) return { ...made, name: what, when, next: next * 1000 > now ? next * 1000 : nextRun(when, now) };
	if ("at" in when) {
		const days = { at: when.at, days: [...when.days].map(day => Number(day) % 7) };
		return { ...made, name: what, when: days, next: nextRun(days, now) };
	}
	// There is no "once" here. Paused at its time it is not lost, and does not come back every week by itself.
	const once = new Date(when.once * 1000);
	const day = { at: once.toTimeString().slice(0, 5), days: [once.getDay()] };
	return { ...made, name: `Once, ${whenText(day)}: ${what}`, when: day, on: false, next: nextRun(day, now) };
}

/** What the user had changed, of the settings that are still there and that they have not changed here. */
export function settingsOf(old: Record<string, unknown>, now: Settings, defaults: Readonly<Settings>): Change {
	const { steps, talk, hops, learn, browser, bot_model, bot_effort, bot_access, bot_place } = old;
	const change = {
		steps, talk, hops, learn, bot_model, bot_effort,
		browser: (CHOICES.browser as readonly unknown[]).includes(browser) ? browser : undefined,
		bot_access: ACCESS[String(bot_access)],
		bot_place: PLACE[String(bot_place)],
	};
	return Object.fromEntries(Object.entries(change).filter(([key, value]) => value !== undefined && now[key as keyof Settings] === defaults[key as keyof Settings])) as Change;
}

/** Skills and tools. One that is there already is left alone, so this can run again. */
export function bringLessons(dir: string, lessons: Lessons): void {
	const files = (kind: string): string[] => {
		const from = path.join(dir, kind);
		return fs.existsSync(from) ? fs.readdirSync(from).filter(file => /^[a-z0-9-]+\.\w+$/.test(file)).sort().map(file => path.join(from, file)) : [];
	};
	const skill = (file: string): Learned => {
		const text = fs.readFileSync(file, "utf8");
		// One the user wrote by hand has no head.
		const [, about, by, body] = /^---\napi: \d+\nabout: ([^\n]*)\nby: ([^\n]*)\n---\n([^]*)$/.exec(text) ?? [];
		return { kind: "skill", name: path.parse(file).name, about: about ?? text.slice(0, 120), by: by ?? "", text: body ?? text };
	};
	const tool = (file: string): Learned => {
		const { about = "", by = "", input = [], script } = JSON.parse(fs.readFileSync(file, "utf8"));
		return { kind: "tool", name: path.parse(file).name, about, by, input, text: script };
	};
	const keep = (file: string, read: (file: string) => Learned): void => {
		try {
			const item = read(file);
			const base = slug(item.name);
			for (let name = base, n = 2; ; name = `${base.slice(0, 36)}-${n++}`) {
				const had = lessons.all.find(other => other.kind === item.kind && other.name === name);
				if (had?.text === item.text) return;
				if (!had) return void lessons.save({ ...item, name });
			}
		} catch (error) {
			// Too long, broken or one too many: the others and the bots come all the same.
			logger.warn("ompa: a skill or tool of 0.5 was left behind", { file, error: String(error) });
		}
	};
	for (const file of files("skills")) keep(file, skill);
	for (const file of files("tools")) keep(file, tool);
}
