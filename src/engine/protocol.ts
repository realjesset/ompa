/**
 * What the engine and its screens say to each other: one JSON object per line over a local socket.
 * Messages of a bot are omp's own session entries and events, untouched, so a screen can draw them
 * with omp's components.
 */
import type { ExtensionApprovalPrompt, ExtensionUIContext, SessionEntry } from "@oh-my-pi/pi-coding-agent";
import type { ImageContent } from "@oh-my-pi/pi-ai";

/** Raised when an older screen could misread the engine. The engine restarts itself for a newer screen. */
export const PROTOCOL = 2;

/** What a bot may do without asking. */
export type Access = "ask" | "read" | "full";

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
	| { kind: "form"; html: string }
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

export interface BotView extends Omit<BotSpec, "sessionFile"> {
	kind: "bot";
	tag: string;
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
	/** Messages between bots in a row before the user has to say something. */
	hops: number;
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
	kind: "mail" | "answer" | "room" | "routine" | "resume";
	/** The bot, group or routine it is about. */
	name: string;
	/** What was said, without what only the model reads. */
	text: string;
	failed?: boolean;
}
export const MAIL = "ompa.mail";

export type Page<T> = { items: T[]; more: boolean };

/** Every request, with its parameters and its result. */
export interface Ops {
	hello: [{ protocol: number; build: string }, { protocol: number; build: string; pid: number; team: TeamView }];
	send: [{ to: string; text: string; images?: ImageContent[] }, null];
	stop: [{ to: string }, null];
	answer: [{ ask: string; value: AskAnswer }, boolean];
	/** Streams one chat to this connection (`null`: none) and marks it read. */
	watch: [{ to: string | null }, null];
	history: [{ to: string; before?: string; limit?: number }, Page<SessionEntry>];
	lines: [{ to: string; before?: string; limit?: number }, Page<RoomLine>];
	createBots: [{ bots: { name: string; role: string; voice?: string; model?: string; effort?: string; access?: Access }[] }, string[]];
	createRoom: [{ name: string; topic?: string; members: string[] }, string];
	edit: [{ bot: string; role?: string; model?: string | null; effort?: string | null; access?: Access }, null];
	remove: [{ id: string }, null];
	/** Starts a new omp session for the bot; the old one stays in omp's session list. */
	fresh: [{ bot: string }, null];
	soul: [{ bot: string; text?: string }, string];
	routine: [{ id: string; on?: boolean; run?: boolean; remove?: boolean }, null];
	hops: [{ most: number }, null];
	/** Ends the engine; bots at work go on when it next starts. */
	quit: [Record<string, never>, null];
}
export type Op = keyof Ops;
export type Request = { [K in Op]: { id: number; op: K; params: Ops[K][0] } }[Op];
export type Reply = { id: number; ok: true; result: unknown } | { id: number; ok: false; error: string };

/** What the engine tells without being asked. `entry`, `partial`, `tool` and `line` go to those who watch the chat. */
export type News =
	| { ev: "team"; team: TeamView }
	| { ev: "entry"; bot: string; entry: SessionEntry }
	/** The reply being written, whole; `null` once its entry is out. */
	| { ev: "partial"; bot: string; message: unknown }
	| { ev: "tool"; bot: string; id: string; result: unknown; done: boolean }
	| { ev: "line"; room: string; line: RoomLine }
	/** Worth telling the user wherever they are. */
	| { ev: "tell"; what: "needs" | "done" | "routine"; id: string; text: string };
