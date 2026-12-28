/** How the screen lays out in a terminal. The content draws itself with omp's painters; only the frame is ours. */
import { cardQuestion, fieldQuestions } from "@oh-my-pi/pi-coding-agent/tools/html-form/data";
import { parseHtmlForm } from "@oh-my-pi/pi-coding-agent/tools/html-form/parse";
import type { UiNode } from "@oh-my-pi/pi-tui";
import { clipViewportImages } from "@oh-my-pi/pi-tui/driver/images/viewport";
import { type Block as Painted, defineRolePainter, type Hit, type PaintContext } from "@oh-my-pi/pi-tui/term/paint";
import { defineRoleWidget } from "@oh-my-pi/pi-tui/term/widgets";
import { padTo, truncate, visibleWidth, wrap } from "@oh-my-pi/pi-tui/text/width";
import type { Theme } from "@oh-my-pi/pi-tui/theme/contract";
import { whenText } from "../engine/routines";
import { type Block, locked } from "./blocks";
import { type Chat, type Model, ROUTINES } from "./model";
import type { Question } from "./question";

/** From here on the list stands beside the chat. */
export const WIDE = 96;
const LIST = 32;
/** Prose is easier to read below this. */
const MEASURE = 100;

const term = <T>(node: UiNode): T => ((node.props() as { term?: T }).term ?? {}) as T;
const child = (node: UiNode, key: string): UiNode | undefined => node.children().find(child => child.key() === key);
const dim = (theme: Theme, text: string): string => theme.fg("dim", text);
const bold = (text: string): string => `\x1b[1m${text}\x1b[22m`;

function ends(left: string, right: string, width: number): string {
	const room = Math.max(0, width - visibleWidth(right));
	return padTo(truncate(left, Math.max(0, room - 1)), room) + right;
}

export function clock(at: number): string {
	if (!at) return "";
	const date = new Date(at);
	const day = new Date();
	if (date.toDateString() === day.toDateString()) return `${String(date.getHours()).padStart(2, "0")}:${String(date.getMinutes()).padStart(2, "0")}`;
	return `${date.getDate()} ${date.toLocaleString("en", { month: "short" })}`;
}

/** The state of a chat in one cell, with the glyphs of the user's symbol set. */
export function mark(cx: PaintContext, chat: Chat): string {
	const { theme } = cx;
	const ascii = theme.symbols.preset === "ascii";
	if (chat.kind === "room") return dim(theme, "#");
	if (chat.state === "needs") return theme.fg("warning", ascii ? "!" : "●");
	if (chat.state === "working") {
		const frames = theme.symbols.spinnerFrames;
		const at = cx.spinnerInterval > 0 && frames.length ? Math.floor(cx.now() / cx.spinnerInterval) % frames.length : 0;
		// The ASCII frames come in brackets; a list needs one cell.
		return theme.fg("accent", (frames[at] ?? "*").replace(/^\[(.)\]$/, "$1"));
	}
	return theme.fg("success", ascii ? "o" : "●");
}

function paintList(node: UiNode, cx: PaintContext): Painted {
	const { model } = term<{ model: Model }>(node);
	const { theme, width } = cx;
	const rows: string[] = [];
	const hits: Hit[] = [];
	const sel = model.sel();
	const { routines } = model.team();
	const bar = theme.symbols.preset === "ascii" ? "|" : "▌";
	const entry = (id: string, glyph: string, name: string, line: string, right: string): void => {
		const on = id === sel;
		const edge = on ? theme.fg("accent", bar) : " ";
		hits.push({ row: rows.length, col: 0, width, height: 2, node, item: id });
		for (const row of [ends(`${edge}${glyph} ${on ? bold(name) : name}`, `${right} `, width), padTo(truncate(`${edge}  ${line}`, width - 1), width)]) rows.push(on ? theme.bg("selectedBg", row) : row);
		rows.push("");
	};
	const chat = (chat: Chat): void => {
		const right = chat.kind === "bot" && chat.asks.length ? theme.fg("warning", String(chat.asks.length)) : chat.unread ? theme.fg("accent", String(chat.unread)) : dim(theme, clock(chat.at));
		const line =
			chat.kind === "bot" && chat.state === "needs"
				? theme.fg("warning", chat.asks[0]?.body.kind === "approval" ? "needs your OK" : "has a question")
				: chat.kind === "bot" && chat.state === "working"
					? theme.fg("accent", "working…")
					: chat.kind === "room" && chat.writing
						? theme.fg("accent", `${model.team().bots.find(bot => bot.id === chat.writing)?.name ?? "A bot"} is writing…`)
						: dim(theme, locked(chat.line, theme.symbols.symbol("chip.secret")) || (chat.kind === "bot" ? chat.role : chat.topic));
		entry(chat.id, mark(cx, chat), chat.name, line, right);
	};
	const { bots, rooms } = model.team();
	rows.push(dim(theme, " BOTS"), "");
	bots.forEach(chat);
	if (rooms.length) {
		rows.push(dim(theme, " GROUPS"), "");
		rooms.forEach(chat);
	}
	if (routines.length) {
		const next = routines.filter(routine => routine.on).sort((a, b) => a.next - b.next)[0];
		rows.push(dim(theme, " LATER"), "");
		entry(ROUTINES, dim(theme, theme.symbols.preset === "ascii" ? "@" : "◷"), "Routines", dim(theme, next ? `${next.name}, ${clock(next.next)}` : "all paused"), dim(theme, String(routines.length)));
	}
	const height = cx.height ?? rows.length;
	const at = hits.find(hit => hit.item === sel);
	const top = at && at.row + 3 > height ? Math.min(rows.length - height, at.row + 3 - height) : 0;
	return { rows: rows.slice(top, top + height), hits: hits.map(hit => ({ ...hit, row: hit.row - top })).filter(hit => hit.row >= 0 && hit.row < height) };
}

/** The chat's blocks one blank row apart, from the row the reader is at. */
function paintLog(node: UiNode, cx: PaintContext): Painted {
	const { model } = term<{ model: Model }>(node);
	const height = cx.height ?? 1;
	const width = Math.min(cx.width, MEASURE);
	const blocks = model.blocks();
	const rows: string[] = [];
	const hits: Hit[] = [];
	const ids: string[] = [];
	const starts: number[] = [];
	node.children().forEach((child, i) => {
		const block = blocks[i];
		const painted = cx.paint(child, block?.kind === "user" ? cx.width : width);
		if (!painted.rows.length || !block) return;
		// Steps, notes and exchanges stand close together: they are one stretch of work.
		const before = blocks[i - 1];
		if (rows.length && !(quiet(block) && before && quiet(before))) rows.push("");
		ids.push(block.id);
		starts.push(rows.length);
		if (block.kind === "steps" || block.kind === "mail" || block.kind === "sent") hits.push({ row: rows.length, col: 0, width, height: 1, node, item: block.id });
		for (const hit of painted.hits ?? []) hits.push({ ...hit, row: hit.row + rows.length });
		rows.push(...painted.rows);
	});
	if (model.more()) rows.unshift(...[dim(cx.theme, "earlier messages load as you scroll up"), ""]);
	const lead = model.more() ? 2 : 0;
	const total = rows.length;
	const anchor = model.anchor();
	const at = anchor ? ids.indexOf(anchor.id) : -1;
	const end = Math.max(0, total - height);
	const top = anchor && at >= 0 ? Math.min(end, (starts[at] ?? 0) + lead + anchor.row) : end;
	model.geometry = { ids, starts: starts.map(start => start + lead), total, height, top };
	const out = rows.slice(top, top + height);
	if (cx.images) clipViewportImages(out, 0, rows, top, Math.min(total, top + height), cx.images.cell().h);
	while (out.length < height) out.push("");
	return {
		rows: out,
		// The whole log takes the wheel; what lies on it comes after, so it wins.
		hits: [{ row: 0, col: 0, width: cx.width, height, node }, ...hits.map(hit => ({ ...hit, row: hit.row + lead - top })).filter(hit => hit.row >= 0 && hit.row < height)],
	};
}

/** What a folded line holds, set in under it. */
function paintIndent(node: UiNode, cx: PaintContext): Painted {
	const rows: string[] = [];
	const hits: Hit[] = [];
	for (const child of node.children()) {
		const painted = cx.paint(child, Math.max(1, cx.width - 2));
		for (const hit of painted.hits ?? []) hits.push({ ...hit, row: hit.row + rows.length, col: hit.col + 2 });
		for (const row of painted.rows) rows.push(`  ${row}`);
	}
	return { rows, hits };
}

/** One line over omp's own composer while there is something to know; nothing otherwise. */
function paintStrip(node: UiNode, cx: PaintContext): Painted {
	const { model, keys } = term<{ model: Model; keys: string }>(node);
	const { theme, width } = cx;
	const told = model.chats.flatMap((chat): { order: number; chat: Chat; text: string; tone: "warning" | "dim" | "accent" }[] => {
		if (chat.kind === "bot" && chat.state === "needs") return [{ order: 0, chat, text: chat.asks[0]?.body.kind === "approval" ? "needs your OK" : "has a question", tone: "warning" }];
		if (chat.kind === "bot" && chat.state === "working") return [{ order: 1, chat, text: "working", tone: "dim" }];
		if (chat.unread) return [{ order: 2, chat, text: `${chat.unread} new`, tone: "accent" }];
		return [];
	});
	if (!told.length) return { rows: [] };
	const right = dim(theme, keys);
	const parts = told.sort((a, b) => a.order - b.order).map(({ chat, text, tone }) => `${mark(cx, chat)} ${chat.name} ${theme.fg(tone, text)}`);
	let line = "";
	let shown = 0;
	for (const part of parts) {
		const next = line ? `${line}   ${part}` : part;
		if (shown && visibleWidth(next) > width - visibleWidth(right) - 10) break;
		line = next;
		shown++;
	}
	if (shown < parts.length) line += dim(theme, `   +${parts.length - shown}`);
	return { rows: [ends(` ${line}`, `${right} `, width)] };
}
const quiet = (block: Block): boolean => block.kind === "steps" || block.kind === "mail" || block.kind === "sent" || block.kind === "note";

function paintRoutines(node: UiNode, cx: PaintContext): Painted {
	const { model } = term<{ model: Model }>(node);
	const { theme } = cx;
	const width = Math.min(cx.width, MEASURE);
	const rows: string[] = [];
	const { routines, bots } = model.team();
	routines.forEach((routine, i) => {
		const on = i === model.routine();
		const who = bots.find(bot => bot.id === routine.bot)?.name ?? "";
		const state = routine.on ? theme.fg("success", "on") : dim(theme, "paused");
		const head = ends(`${on ? theme.fg("accent", ">") : " "} ${on ? bold(routine.name) : routine.name}  ${dim(theme, who)}`, `${state} `, width);
		rows.push(on ? theme.bg("selectedBg", head) : head);
		rows.push(`  ${dim(theme, whenText(routine.when))}${routine.on ? dim(theme, `, next ${clock(routine.next) === clock(Date.now()) ? "now" : new Date(routine.next).toLocaleString("en", { weekday: "short", hour: "2-digit", minute: "2-digit", hour12: false })}`) : ""}`);
		const text = wrap(locked(routine.task, theme.symbols.symbol("chip.secret")), width - 4);
		for (const line of on ? text : text.slice(0, 1)) rows.push(`  ${on ? line : dim(theme, line)}`);
		rows.push("");
	});
	const height = cx.height ?? rows.length;
	while (rows.length < height) rows.push("");
	return { rows: rows.slice(0, height) };
}

/** Everything on the screen, `height` rows of it. */
function paintScreen(node: UiNode, cx: PaintContext): Painted {
	const { model, rows: screen } = term<{ model: Model; rows: () => number }>(node);
	const { theme, width } = cx;
	const height = Math.max(8, cx.height ?? screen());
	const wide = width >= WIDE;
	const out: string[] = [];
	const hits: Hit[] = [];
	let cursor: Painted["cursor"];
	const place = (painted: Painted, row: number, col: number): void => {
		for (const hit of painted.hits ?? []) hits.push({ ...hit, row: hit.row + row, col: hit.col + col });
		if (painted.cursor) cursor = { row: painted.cursor.row + row, col: painted.cursor.col + col };
	};
	const list = child(node, "list");
	const chat = child(node, "chat");
	if (wide && list && chat) {
		const left = cx.paint(list, LIST, height - 1);
		const right = cx.paint(chat, width - LIST - 3, height);
		place(left, 1, 0);
		place(right, 0, LIST + 2);
		const line = theme.fg("borderMuted", theme.symbols.box.vertical);
		for (let row = 0; row < height; row++) out.push(`${padTo(row ? (left.rows[row - 1] ?? "") : "", LIST)}${line} ${right.rows[row] ?? ""}`);
	} else {
		const one = model.list() ? list : chat;
		if (one) {
			const painted = cx.paint(one, width - 2, model.list() ? height - 2 : height);
			const lead = model.list() ? 1 : 0;
			place(painted, lead, 1);
			if (lead) out.push("");
			for (const row of painted.rows) out.push(` ${row}`);
			if (model.list()) {
				while (out.length < height - 1) out.push("");
				out.push(truncate(dim(theme, " ↑↓ choose   enter open   ctrl+n new bot   esc back to omp"), width));
			}
		}
	}
	return { rows: out.slice(0, height), hits, ...(cursor ? { cursor } : {}) };
}

/** Header, log, what waits for the user, the composer, the keys. */
function paintChat(node: UiNode, cx: PaintContext): Painted {
	const height = cx.height ?? 20;
	const { width, theme } = cx;
	const parts = ["ask", "choices", "notice", "composer", "keys"].flatMap(key => {
		const found = child(node, key);
		// What waits may be long; the chat keeps a few rows.
		return found ? [cx.paint(found, width, key === "ask" ? Math.max(5, Math.floor(height * 0.55)) : undefined)] : [];
	});
	const head = child(node, "head");
	const top = head ? cx.paint(head, width).rows : [];
	const rule = theme.fg("borderMuted", theme.symbols.box.horizontal.repeat(width));
	const used = top.length + 2 + parts.reduce((sum, part) => sum + part.rows.length, 0);
	const room = Math.max(1, height - used - 1);
	const log = child(node, "log");
	const body = log ? cx.paint(log, width, room) : { rows: [] };
	const { model } = term<{ model: Model }>(node);
	const below = model.sel() === ROUTINES ? 0 : model.geometry.total - model.geometry.height - model.geometry.top;
	const more = below > 0 ? `${theme.symbols.preset === "ascii" ? "v" : "↓"} ${below} more line${below > 1 ? "s" : ""}` : "";
	const out = [...top, rule, "", ...body.rows, `${" ".repeat(Math.max(0, Math.floor((width - visibleWidth(more)) / 2)))}${theme.fg("accent", more)}`];
	const hits: Hit[] = (body.hits ?? []).map(hit => ({ ...hit, row: hit.row + top.length + 2 }));
	let cursor: Painted["cursor"];
	for (const part of parts) {
		for (const hit of part.hits ?? []) hits.push({ ...hit, row: hit.row + out.length });
		if (part.cursor) cursor = { row: part.cursor.row + out.length, col: part.cursor.col };
		out.push(...part.rows);
	}
	return { rows: out, hits, ...(cursor ? { cursor } : {}) };
}

function paintHead(node: UiNode, cx: PaintContext): Painted {
	const { model } = term<{ model: Model }>(node);
	const { theme, width } = cx;
	const chat = model.chat;
	if (!chat) return { rows: ["", ends(bold(model.sel() === ROUTINES ? "Routines" : "ompa"), "", width)] };
	const about = chat.kind === "bot" ? chat.role : chat.members.map(id => model.team().bots.find(bot => bot.id === id)?.name).filter(Boolean).join(", ");
	// In a space of its own a bot asks only for what crosses its border, so there is nothing to say about that.
	const may = chat.kind !== "bot" ? "" : chat.access === "read" ? "read only" : chat.place === "space" ? "" : chat.access === "full" ? "full access" : "asks first";
	const facts = chat.kind === "bot" ? [chat.runs, chat.where, may].filter(Boolean).join(theme.symbols.symbol("sep.dot")) : chat.topic;
	return { rows: ["", ends(`${mark(cx, chat)} ${bold(chat.name)}  ${dim(theme, about)}`, width > 70 ? dim(theme, facts) : "", width)] };
}

function questions(html: string): string[] {
	const form = parseHtmlForm(html);
	return [...fieldQuestions(form).values(), ...form.cards.map(cardQuestion)].filter(Boolean);
}

/** A question answered where it stands. When it is taller than its room, the row with the highlight stays in sight. */
function paintQuestion(node: UiNode, cx: PaintContext): Painted {
	const { question, name } = term<{ question: Question; name: string }>(node);
	const { theme } = cx;
	const width = Math.min(cx.width, MEASURE);
	const inner = width - 4;
	const box = theme.symbols.box;
	const edge = (text: string): string => theme.fg(question.focused() ? "warning" : "borderMuted", text);
	const here = `s${question.at()}`;
	const rows: string[] = [];
	const hits: Hit[] = [];
	let cursor: Painted["cursor"];
	let active = { from: 0, to: 0 };
	for (const child of node.children()) {
		const painted = cx.paint(child, inner);
		const key = child.key();
		const [, stop] = /^s(\d+)$/.exec(key ?? "") ?? [];
		if (stop) hits.push({ row: rows.length, col: 0, width, height: painted.rows.length, node, item: stop });
		if (key === here) active = { from: rows.length, to: rows.length + painted.rows.length };
		if (painted.cursor) cursor = { row: painted.cursor.row + rows.length, col: painted.cursor.col + 2 };
		rows.push(...painted.rows);
	}
	const room = Math.max(1, (cx.height ?? rows.length + 2) - 2);
	const top = rows.length > room ? Math.min(active.from, Math.max(0, active.to - room)) : 0;
	const border = (left: string, text: string, right: string): string => {
		const said = text ? ` ${truncate(text, inner - 2)} ` : "";
		return `${edge(left + box.horizontal)}${said}${edge(box.horizontal.repeat(Math.max(0, width - 3 - visibleWidth(said))) + right)}`;
	};
	const below = rows.length - top - room;
	return {
		rows: [
			border(box.topLeft, bold(theme.fg("warning", `${name} asks`)), box.topRight),
			...rows.slice(top, top + room).map(row => `${edge(box.vertical)} ${padTo(row, inner)} ${edge(box.vertical)}`),
			border(box.bottomLeft, below > 0 ? dim(theme, `${below} more line${below > 1 ? "s" : ""}`) : "", box.bottomRight),
		],
		hits: hits.map(hit => ({ ...hit, row: hit.row - top + 1 })).filter(hit => hit.row > 0 && hit.row <= room),
		...(cursor && cursor.row >= top && cursor.row < top + room ? { cursor: { row: cursor.row - top + 1, col: cursor.col } } : {}),
	};
}

/** What needs the user and is no question of ours (see `question.tsx`), pinned above the composer: never up in the scroll. */
function paintAsk(node: UiNode, cx: PaintContext): Painted {
	const { model } = term<{ model: Model }>(node);
	const ask = model.ask;
	if (!ask) return { rows: [] };
	const { theme } = cx;
	const width = Math.min(cx.width, MEASURE);
	const inner = width - 4;
	const box = theme.symbols.box;
	const edge = (text: string): string => theme.fg("warning", text);
	const { body } = ask;
	const asked = body.kind === "form" ? questions(body.html) : [];
	const title = body.kind === "form" ? (asked.length === 1 ? (asked[0] ?? "") : `${asked.length || "Some"} questions for you`) : body.title;
	const lines =
		body.kind === "approval"
			? locked(body.prompt.full, theme.symbols.symbol("chip.secret")).split("\n").slice(1).flatMap(line => wrap(line.replaceAll("\t", "  "), inner))
			: body.kind === "confirm"
				? wrap(body.message, inner)
				: body.kind === "select"
					? body.options.map(option => dim(theme, typeof option === "string" ? option : option.label))
					: asked.length > 1
						? asked.flatMap(question => wrap(question, inner))
						: [];
	const room = Math.max(1, (cx.height ?? 20) - 4);
	const cut = !model.expanded() && lines.length > room;
	const shown = cut ? [...lines.slice(0, room - 1), dim(theme, `… ${lines.length - room + 1} more lines, ctrl+o shows them`)] : lines;
	const row = (text: string): string => `${edge(box.vertical)} ${padTo(truncate(text, inner), inner)} ${edge(box.vertical)}`;
	return {
		rows: [
			edge(`${box.topLeft}${box.horizontal.repeat(width - 2)}${box.topRight}`),
			row(bold(truncate(title, inner))),
			...shown.map(row),
			row(theme.fg("accent", `\x1b[7m enter ${body.kind === "approval" ? "Decide" : "Answer"} \x1b[27m`)),
			edge(`${box.bottomLeft}${box.horizontal.repeat(width - 2)}${box.bottomRight}`),
		],
	};
}

function paintChoices(node: UiNode, cx: PaintContext): Painted {
	const { model } = term<{ model: Model }>(node);
	const { theme } = cx;
	const choices = model.choices();
	const at = Math.min(model.choice(), choices.length - 1);
	const from = Math.max(0, at - 6);
	const wide = Math.max(0, ...choices.map(choice => visibleWidth(choice.label)));
	return {
		rows: choices.slice(from, from + 7).map((choice, i) => {
			const row = padTo(truncate(` ${padTo(choice.label, wide)}  ${dim(theme, choice.note)}`, cx.width), cx.width);
			return i + from === at ? theme.bg("selectedBg", row) : row;
		}),
	};
}

for (const [role, painter] of [
	["ompa.screen", paintScreen], ["ompa.list", paintList], ["ompa.chat", paintChat], ["ompa.head", paintHead], ["ompa.log", paintLog],
	["ompa.routines", paintRoutines], ["ompa.ask", paintAsk], ["ompa.question", paintQuestion], ["ompa.choices", paintChoices], ["ompa.indent", paintIndent], ["ompa.strip", paintStrip],
] as const) defineRolePainter("col", role, painter);

/** The wheel scrolls; a click on a folded line opens it. */
defineRoleWidget("col", "ompa.log", {
	mouse(node, mouse, _at, _cx, hit) {
		const { model } = term<{ model: Model }>(node);
		if (mouse.button === "wheel-up" || mouse.button === "wheel-down") model.scroll(mouse.button === "wheel-up" ? -3 : 3);
		else if (mouse.button === "left" && mouse.action === "press" && hit.item) model.turn(hit.item);
		else return false;
		return true;
	},
});

/** A click chooses an answer, or goes to where one is typed. */
defineRoleWidget("col", "ompa.question", {
	mouse(node, mouse, _at, _cx, hit) {
		if (mouse.button !== "left" || mouse.action !== "press" || !hit.item) return false;
		term<{ question: Question }>(node).question.click(Number(hit.item));
		return true;
	},
});

/** A click on a chat opens it. */
defineRoleWidget("col", "ompa.list", {
	mouse(node, mouse, _at, _cx, hit) {
		if (mouse.button !== "left" || mouse.action !== "press" || !hit.item) return false;
		const { model } = term<{ model: Model }>(node);
		model.list.set(false);
		void model.open(hit.item);
		return true;
	},
});
