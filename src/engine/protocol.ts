/**
 * What the engine and its screens say to each other: one JSON object per line over a local socket.
 * Messages of a bot are omp's own session entries and events, untouched, so a screen can draw them
 * with omp's components.
 */
import type { ExtensionApprovalPrompt, ExtensionUIContext, SessionEntry } from "@oh-my-pi/pi-coding-agent";
import type { ImageContent } from "@oh-my-pi/pi-ai";
import type { Block } from "../ui/blocks";
import type { Learned } from "./learn";
import type { Came } from "./offers";
import type { PlainForm } from "./plain";
import type { Change, Settings } from "./settings";

/** Raised when an older screen could misread the engine. The engine restarts itself for a newer screen. */
export const PROTOCOL = 3;

/** What a bot may do without asking. */
export type Access = "ask" | "read" | "full";

/** Where a bot works: a space of its own, away from the user's files, or the computer itself. */
export type Place = "space" | "computer";

/** A folder of the user's that is open to a bot in its space, at the same path. */
export interface Folder {
	path: string;
	write: boolean;
}

export interface BotSpec {
	id: string;
	name: string;
	/** Its one job, in a line. */
	role: string;
	/** An omp model pattern; omp's default when absent. */
	model?: string;
	/** An omp thinking level; omp's default when absent. */
	effort?: string;
	access: Access;
	place: Place;
	/** What its space is; settled when it is first needed, and kept. */
	box?: { kind: "container"; engine: string; sock?: string } | { kind: "sandbox" };
	folders?: Folder[];
	/** The secrets it was given, by id, each with the placeholder its model reads. */
	secrets?: Record<string, string>;
	/** omp's session file: the whole conversation. Absent until the bot has said something. */
	sessionFile?: string;
	unread: number;
}

export interface RoomSpec {
	id: string;
	name: string;
	topic: string;
	members: string[];
	unread: number;
}

export interface RoutineSpec {
	id: string;
	bot: string;
	name: string;
	task: string;
	/** `HH:MM` on `days` (0 is Sunday), or every so many minutes. */
	when: { at: string; days: number[] } | { every: number };
	on: boolean;
	/** Epoch ms of the next run. */
	next: number;
	last?: number;
}

/** Something a bot can't go on without: what omp gave its own dialog, whole, so the screen can hand it to that dialog. */
export type AskBody =
	| { kind: "approval"; title: string; prompt: ExtensionApprovalPrompt }
	/** `plain`: the same for a screen that has no use for the HTML. The answer is `{ data }`, by the questions' names. */
	| { kind: "form"; html: string; plain: PlainForm }
	| { kind: "select"; title: string; options: Parameters<ExtensionUIContext["select"]>[1] }
	| { kind: "confirm"; title: string; message: string }
	| { kind: "input"; title: string; placeholder?: string; secret?: boolean };

export interface Ask {
	id: string;
	bot: string;
	at: number;
	body: AskBody;
	/** The tool call an approval holds up. */
	toolCallId?: string;
}

/** What omp's dialog returned; `null` when closed. */
export type AskAnswer = unknown;

export interface BotView extends Omit<BotSpec, "sessionFile" | "box" | "secrets"> {
	kind: "bot";
	tag: string;
	/** Where it works, for people. */
	where: string;
	state: "ready" | "working" | "needs";
	/** The last thing it said, or what it is doing. */
	line: string;
	at: number;
	asks: Ask[];
	/** The model it runs on once it has started. */
	runs?: string;
	context?: number;
}

export interface RoomView extends RoomSpec {
	kind: "room";
	tag: string;
	/** The member writing now. */
	writing?: string;
	line: string;
	at: number;
}

export interface TeamView {
	bots: BotView[];
	rooms: RoomView[];
	routines: RoutineSpec[];
	settings: Settings;
}

export interface RoomLine {
	id: string;
	at: number;
	/** `user`, a bot's id, or `note` for a line of ours. */
	from: string;
	/** The writer's name then, so it survives the bot. */
	by: string;
	text: string;
}

/** Details of the messages ompa puts into a bot's omp session. */
export interface MailDetails {
	/** `news`: what a screen has to say of something it does for the bot. */
	kind: "mail" | "answer" | "room" | "routine" | "resume" | "news";
	/** The bot, group or routine it is about. */
	name: string;
	/** What was said, without what only the model reads. */
	text: string;
	failed?: boolean;
}
export const MAIL = "ompa.mail";

export type Page<T> = { items: T[]; more: boolean };

/** A tool a screen brings along, see `offers.ts`. */
export interface OfferedTool {
	name: string;
	label: string;
	description: string;
	/** JSON Schema. */
	parameters: Record<string, unknown>;
	/** Every call needs the user's OK. */
	asks: boolean;
}

/** Every request, with its parameters and its result. */
export interface Ops {
	hello: [{ protocol: number; build: string }, { protocol: number; build: string; pid: number; team: TeamView }];
	send: [{ to: string; text: string; images?: ImageContent[] }, null];
	stop: [{ to: string }, null];
	answer: [{ ask: string; value: AskAnswer }, boolean];
	/** Streams one chat to this connection (`null`: none) and marks it read. `blocks`: as `feed` news instead of omp's entries. */
	watch: [{ to: string | null; blocks?: boolean }, null];
	/** Streams these chats too, as `feed` news and until the next `follow`, without marking them read. */
	follow: [{ to: string[] }, null];
	/** Has the feed of a chat start further back. */
	earlier: [{ to: string }, null];
	history: [{ to: string; before?: string; limit?: number }, Page<SessionEntry>];
	lines: [{ to: string; before?: string; limit?: number }, Page<RoomLine>];
	createBots: [{ bots: { name: string; role: string; voice?: string; model?: string; effort?: string; access?: Access; place?: Place }[] }, string[]];
	createRoom: [{ name: string; topic?: string; members: string[] }, string];
	edit: [{ bot: string; role?: string; model?: string | null; effort?: string | null; access?: Access; place?: Place }, null];
	/** Closes every folder of the user's to the bot but these. */
	folders: [{ bot: string; keep: string[] }, null];
	/** What the team has learned, without `forget`, which are gone for good. */
	learned: [{ forget?: { kind: Learned["kind"]; name: string }[] }, Learned[]];
	/** The names of the user's saved secrets. */
	secrets: [Record<string, never>, string[]];
	/** The id `value` is known by. Without one, `keep` keeps it: under a name for good, or until the engine ends. */
	secret: [{ value: string; keep?: { name?: string } }, string | null];
	remove: [{ id: string }, null];
	/** Starts a new omp session for the bot; the old one stays in omp's session list. */
	fresh: [{ bot: string }, null];
	soul: [{ bot: string; text?: string }, string];
	routine: [{ id: string; on?: boolean; run?: boolean; remove?: boolean }, null];
	/** Adds a routine, or changes the one with `id`. Without a name its task names it. */
	saveRoutine: [{ id?: string; bot: string; name?: string; task: string; when: RoutineSpec["when"] }, RoutineSpec];
	/** Who is in a group from now on. */
	members: [{ room: string; members: string[] }, null];
	settings: [Change, Settings];
	/**
	 * Brings the team of ompa 0.5 from the data folder of its Tern plugin. Returns the names it has here and the
	 * settings 0.5 had saved, as they were; `null` when there is none or it was brought before.
	 */
	import: [{ dir: string }, { bots: string[]; rooms: string[]; settings: Record<string, unknown> } | null];
	/** This screen does these for the bots from now on; `guide` is added to what they are told. */
	offer: [{ tools: OfferedTool[]; guide?: string }, null];
	/** What came of a `call`. */
	did: [{ id: string } & Came, null];
	/** Wakes a bot with news of something that goes on, `about` as `did` named it. `text` is for the chat, `prompt` for the model. */
	wake: [{ bot: string; about?: string; name: string; text: string; prompt: string }, null];
	/** Ends the engine; bots at work go on when it next starts. */
	quit: [Record<string, never>, null];
}
export type Op = keyof Ops;
export type Request = { [K in Op]: { id: number; op: K; params: Ops[K][0] } }[Op];
export type Reply = { id: number; ok: true; result: unknown } | { id: number; ok: false; error: string };

/** A chat as blocks: it has `total`, the screen has those from `lo` on, and `items` are new or changed. See `feed.ts`. */
export interface FeedNews {
	ev: "feed";
	chat: string;
	lo: number;
	total: number;
	items: { i: number; block: Block }[];
}

/** What the engine tells without being asked. `entry`, `partial`, `tool` and `line` go to those who watch the chat. */
export type News =
	| { ev: "team"; team: TeamView }
	| { ev: "entry"; bot: string; entry: SessionEntry }
	/** The reply being written, whole; `null` once its entry is out. */
	| { ev: "partial"; bot: string; message: unknown }
	| { ev: "tool"; bot: string; id: string; result: unknown; done: boolean }
	| { ev: "line"; room: string; line: RoomLine }
	| FeedNews
	/** To the screen that offers the tool. `uncall`: the bot was stopped, nobody waits for it any more. */
	| { ev: "call"; id: string; bot: string; tool: string; args: unknown }
	| { ev: "uncall"; id: string }
	/** Worth telling the user wherever they are. */
	| { ev: "tell"; what: "needs" | "done" | "routine"; id: string; text: string };
