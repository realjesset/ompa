/** A chat as blocks: what was said in full, what was done in short. Reads omp's own session entries. */
import type { SessionEntry } from "@oh-my-pi/pi-coding-agent";
import type { ImageContent } from "@oh-my-pi/pi-ai";
import type { RichTextPart } from "@oh-my-pi/pi-wire";
import { MAIL, type MailDetails, type RoomLine } from "../engine/protocol";

export interface Picture {
	data: string;
	mimeType: string;
}
export interface Step {
	id: string;
	name: string;
	args: Record<string, unknown>;
	state: "running" | "done" | "error" | "stopped";
	text: string;
	pictures: Picture[];
}
export type Block =
	| { kind: "user"; id: string; text: string; pictures: Picture[]; at: number }
	| { kind: "say"; id: string; by: string; text: string; live: boolean; at: number }
	| { kind: "steps"; id: string; steps: Step[] }
	/** One line for an exchange between bots; opened, what was said. */
	| { kind: "mail"; id: string; mail: MailDetails; steps: Step[] }
	| { kind: "sent"; id: string; to: string; text: string; failed: boolean }
	| { kind: "error"; id: string; text: string }
	| { kind: "note"; id: string; text: string };

export interface LiveTool {
	result: unknown;
	done: boolean;
}

interface Content {
	type: string;
	text?: string;
	data?: string;
	mimeType?: string;
	id?: string;
	name?: string;
	arguments?: Record<string, unknown>;
}
interface Message {
	role: string;
	content: string | Content[];
	timestamp?: number;
	toolCallId?: string;
	isError?: boolean;
	stopReason?: string;
	errorMessage?: string;
	customType?: string;
	details?: unknown;
	/** The user's message as omp understood it; its plain text leaves out a secret without a name. */
	richText?: readonly RichTextPart[];
	/** Files the user named with `@`. */
	files?: { image?: Picture }[];
}

const parts = (content: Message["content"] | undefined): Content[] => (typeof content === "string" ? [{ type: "text", text: content }] : (content ?? []));
const textOf = (content: Message["content"] | undefined): string => parts(content).flatMap(part => (part.type === "text" && part.text ? [part.text] : [])).join("\n").replace(/^\s*\n|\s+$/g, "");
const picturesOf = (content: Message["content"] | undefined): Picture[] =>
	parts(content).flatMap(part => (part.type === "image" && part.data && part.mimeType ? [{ data: part.data, mimeType: part.mimeType }] : []));

/** What the user wrote, with each secret named where it stood. */
function written(message: Message): string {
	const { richText } = message;
	if (!richText?.some(part => typeof part !== "string" && part.type === "secret")) return textOf(message.content);
	return richText
		.map(part => {
			if (typeof part === "string") return part;
			switch (part.type) {
				case "md":
					return part.data;
				case "secret":
					return `@s:${part.id}`;
				case "mention":
					return part.url;
				case "model":
					return `^${part.selector}`;
				case "skill":
					return `/skill:${part.name}`;
				default:
					return "";
			}
		})
		.join("")
		.trim();
}

export function blocksOf(entries: readonly SessionEntry[], partial: unknown, live: ReadonlyMap<string, LiveTool>, name: string, resting: boolean): Block[] {
	const out: Block[] = [];
	const open = new Map<string, Step>();
	const step = (id: string, call: Content): void => {
		const made: Step = { id: call.id ?? id, name: call.name ?? "tool", args: call.arguments ?? {}, state: resting ? "stopped" : "running", text: "", pictures: [] };
		const running = live.get(made.id)?.result as Message | undefined;
		if (running) {
			made.text = textOf(running.content);
			made.pictures = picturesOf(running.content);
		}
		open.set(made.id, made);
		const last = out.at(-1);
		// What a bot does for another one belongs to that line.
		if (last?.kind === "steps" || (last?.kind === "mail" && last.mail.kind !== "answer")) last.steps.push(made);
		else out.push({ kind: "steps", id: `s-${made.id}`, steps: [made] });
	};
	const reply = (id: string, message: Message, live: boolean): void => {
		parts(message.content).forEach((part, i) => {
			if (part.type === "text" && part.text?.trim()) out.push({ kind: "say", id: `${id}-${i}`, by: name, text: part.text, live, at: message.timestamp ?? 0 });
			else if (part.type === "toolCall") {
				if (part.name === "bot_message") out.push({ kind: "sent", id: `m-${part.id}`, to: String(part.arguments?.to ?? ""), text: String(part.arguments?.text ?? ""), failed: false });
				else step(`${id}-${i}`, part);
			}
		});
		if (message.stopReason === "error") out.push({ kind: "error", id: `${id}-e`, text: message.errorMessage?.replace(/^raw-http-request=.*$/gm, "").trim() || "The model request failed" });
		else if (message.stopReason === "aborted") out.push({ kind: "note", id: `${id}-a`, text: "Stopped" });
	};
	for (const entry of entries) {
		if (entry.type === "custom_message") {
			const details = (entry as { details?: unknown }).details as MailDetails | undefined;
			if (entry.customType === MAIL && details) out.push({ kind: "mail", id: entry.id, mail: details, steps: [] });
			continue;
		}
		// Compaction stays behind the scenes.
		if (entry.type !== "message") continue;
		const message = entry.message as unknown as Message;
		if (message.role === "user") {
			const text = written(message);
			const pictures = picturesOf(message.content);
			if (text || pictures.length) out.push({ kind: "user", id: entry.id, text, pictures, at: message.timestamp ?? 0 });
		} else if (message.role === "fileMention") {
			const pictures = (message.files ?? []).flatMap(file => (file.image ? [file.image] : []));
			if (pictures.length) out.push({ kind: "user", id: entry.id, text: "", pictures, at: message.timestamp ?? 0 });
		} else if (message.role === "assistant") reply(entry.id, message, false);
		else if (message.role === "toolResult") {
			const made = open.get(message.toolCallId ?? "");
			if (made) {
				made.state = message.isError ? "error" : "done";
				made.text = textOf(message.content);
				made.pictures = picturesOf(message.content);
			} else {
				const sent = out.find(block => block.id === `m-${message.toolCallId}`);
				if (sent?.kind === "sent") sent.failed = message.isError === true;
			}
		}
	}
	if (partial) reply("live", partial as Message, true);
	return out;
}

export function roomBlocks(lines: readonly RoomLine[]): Block[] {
	return lines.map(line =>
		line.from === "note"
			? { kind: "note", id: line.id, text: line.text }
			: line.from === "user"
				? { kind: "user", id: line.id, text: line.text, pictures: [], at: line.at }
				: { kind: "say", id: line.id, by: line.by, text: line.text, live: false, at: line.at },
	);
}

/** A secret as people see it: a lock and its name, or a lock alone for one kept without a name. */
export function locked(text: string, lock: string): string {
	return text.replace(/@s:([a-z0-9](?:[a-z0-9._-]*[a-z0-9])?)/g, (_all, id: string) => `${lock} ${/^e-[a-z0-9]{6}$/.test(id) ? "secret" : id}`);
}

export type Segment = { kind: "md"; text: string } | { kind: "svg"; source: string } | { kind: "image"; path: string; alt: string };

/**
 * Splits a reply where a terminal needs a picture: SVG fences, and images alone on their line. Everything else,
 * Mermaid included, omp's Markdown draws itself.
 */
export function segments(text: string): Segment[] {
	const out: Segment[] = [];
	let md: string[] = [];
	const flush = (): void => {
		const body = md.join("\n");
		if (body.trim()) out.push({ kind: "md", text: body });
		md = [];
	};
	const lines = text.split("\n");
	for (let i = 0; i < lines.length; i++) {
		const line = lines[i] ?? "";
		const fence = /^(`{3,}|~{3,})\s*(\S*)/.exec(line);
		if (fence) {
			const close = lines.findIndex((other, at) => at > i && other.trim().startsWith(fence[1] ?? "```") && !other.trim().slice(fence[1]?.length).trim());
			const end = close < 0 ? lines.length : close;
			if (fence[2] === "svg" && close >= 0) {
				flush();
				out.push({ kind: "svg", source: lines.slice(i + 1, end).join("\n") });
			} else md.push(...lines.slice(i, end + 1));
			i = end;
			continue;
		}
		const image = /^\s*!\[([^\]]*)\]\(<?([^)>\s]+)>?(?:\s+"[^"]*")?\)\s*$/.exec(line) ?? /^\s*<img\b(?=[^>]*\balt="([^"]*)")?[^>]*\bsrc="([^"]+)"[^>]*>\s*$/.exec(line);
		if (image?.[2]) {
			flush();
			out.push({ kind: "image", path: image[2], alt: image[1] || "Picture" });
		} else md.push(line);
	}
	flush();
	return out;
}

const LABELS: Record<string, string> = {
	bash: "Bash", read: "Read", edit: "Edit", write: "Write", grep: "Grep", glob: "Glob", find: "Find", web_search: "Search", task: "Agents", ask: "Asked you", eval: "Eval",
	todo: "Todo", wait: "Wait", browser: "Browser", space_setup: "Set up space", folder_open: "Open folder", deliver: "Deliver", space_move: "Move",
	skill_read: "Read skill", skill_save: "Learned", tool_save: "Made a tool", my_tool: "Team tool", learned_remove: "Forgot",
	bots: "Team", bot_create: "Add bots", group_create: "Open group", routine_add: "Add routine", routine_list: "Routines", routine_remove: "Remove routine",
};
export const label = (name: string): string => LABELS[name] ?? name.replace(/^mcp__/, "").replaceAll("_", " ");

/** The one argument that says what a step is about. */
export function target(step: Step): string {
	const { args } = step;
	if (step.name === "task" && Array.isArray(args.tasks)) return args.tasks.map((task, i) => (typeof task?.name === "string" ? task.name : `Helper ${i + 1}`)).join(", ");
	for (const key of ["command", "path", "pattern", "query", "url", "name", "from", "i", "action"]) {
		const value = args[key];
		if (typeof value === "string" && value.trim()) return value.trim().split("\n")[0] ?? "";
	}
	return "";
}

export function summary(steps: readonly Step[]): string {
	const counts = new Map<string, number>();
	for (const step of steps) counts.set(label(step.name), (counts.get(label(step.name)) ?? 0) + 1);
	return [...counts].map(([name, n]) => (n > 1 ? `${name} ${n}` : name)).join(", ");
}

export type { ImageContent };
