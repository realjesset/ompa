/** @jsxImportSource @oh-my-pi/pi-tui */
/** Puts the screen and the strip into omp, and omp's dialogs in front of them. */
import type { ExtensionApprovalPrompt, ExtensionContext, ExtensionFormDialogResult, Settings } from "@oh-my-pi/pi-coding-agent";
import { getKeybindings } from "@oh-my-pi/pi-coding-agent/config/keybindings/keybindings";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { presentApproval } from "@oh-my-pi/pi-coding-agent/tools/approval";
import { readImageFromClipboard } from "@oh-my-pi/pi-coding-agent/utils/clipboard";
import type { KeyEvent } from "@oh-my-pi/pi-tui";
import { decodeInput } from "@oh-my-pi/pi-tui/driver/input/decoder";
import { detectPastedSecrets, secretEnds } from "@oh-my-pi/pi-coding-agent/secrets/detect";
import { cfgSecretsEnabled, isSecretsPasteEnabled } from "@oh-my-pi/pi-coding-agent/secrets/settings";
import type { Access, Ask, AskAnswer, Place } from "../engine/protocol";
import type { Change } from "../engine/settings";
import type { Model } from "./model";
import { escape } from "./question";
import { type Dialog, Screen } from "./screen";

/** Shows one of omp's dialogs until it is answered or a key is `taken`, which closes it. `undefined`: closed that way. */
async function until<T>(ctx: ExtensionContext, taken: (key: KeyEvent) => boolean, show: (signal: AbortSignal) => Promise<T> | undefined): Promise<T | undefined> {
	const closed = new AbortController();
	const stop = ctx.ui.onTerminalInput(data => {
		if (!decodeInput(data, { kitty: data.endsWith("u") }).some(event => event.type === "key" && event.key.kind !== "release" && taken(event.key))) return undefined;
		closed.abort();
		return { consume: true };
	});
	try {
		const result = await show(closed.signal);
		return closed.signal.aborted ? undefined : result;
	} finally {
		stop();
	}
}

/** omp's form. There, Esc first hands the keys to the composer; here one Esc leads back to the bots. */
function form(ctx: ExtensionContext, html: string): Promise<ExtensionFormDialogResult | undefined> {
	return until(ctx, key => key.id === "escape", signal => ctx.ui.formDialog?.(html, { signal }));
}

/**
 * omp's approval dialog. What is typed there lands in omp's composer, and sending it denies the call and goes
 * to omp's own chat; here it denies and goes to the bot. With a draft of the user's already in that composer,
 * omp's select asks instead, which leaves the draft alone.
 */
async function approve(ctx: ExtensionContext, model: Model, settings: Settings, ask: Ask, prompt: ExtensionApprovalPrompt, name: string): Promise<AskAnswer | undefined> {
	const { ui } = ctx;
	const from = (text: string): string => text.replace(/\n|$/, end => `\nOrigin: ${name}${end}`);
	const named = { ...prompt, full: from(prompt.full), compact: from(prompt.compact) };
	if (ui.getEditorText()) return presentApproval({ select: (...args) => ui.select(...args) }, named);
	const strict = lookup("tools.approvalKeys")?.get(settings) === "strict";
	const sends = (key: KeyEvent): boolean => !strict && ui.getEditorText().trim() !== "" && getKeybindings().matches(key, "tui.input.submit");
	const answer = await until(ctx, sends, signal => presentApproval(ui, named, signal));
	const typed = ui.getEditorText();
	if (typed) ui.setEditorText("");
	if (answer !== undefined) {
		// Typed but not sent: it stays a draft, in the bot's chat.
		if (typed) model.draft.set({ text: typed, cursor: typed.length });
		return answer;
	}
	await model.answer(ask, "deny");
	await model.run(model.link.ask("send", { to: ask.bot, text: typed.trim() }));
	return undefined;
}

/** Asks what the screen has no form for, with the dialog omp would have used. `undefined`: nothing to answer, it was closed or has its answer. */
async function put(ctx: ExtensionContext, model: Model, settings: Settings, ask: Ask): Promise<AskAnswer | undefined> {
	const { body } = ask;
	const name = model.chat?.name ?? "A bot";
	const { ui } = ctx;
	switch (body.kind) {
		case "form":
			return form(ctx, body.html.replace(/<form\b[^>]*>/i, open => `${open}<p>${escape(name)} asks</p>`));
		case "select":
			return ui.select(body.title, body.options);
		case "confirm": {
			const answer = await ui.select(`${body.title}\n${body.message}`, ["Yes", "No"]);
			return answer === undefined ? undefined : answer === "Yes";
		}
		case "input":
			return undefined;
		case "approval":
			return approve(ctx, model, settings, ask, body.prompt, name);
	}
}

const PLACES: [Place, string][] = [["space", "Its own container"], ["computer", "This computer"]];
const ACCESS: [Access, string][] = [["ask", "Ask before changes"], ["read", "Only read"], ["full", "Change anything"]];
const YES = [["yes", "Yes"], ["no", "No"]] as const;
/** One choice of several, with the one of now chosen. */
const pick = (name: string, legend: string, options: readonly (readonly [string, string])[], now: string): string =>
	`<fieldset><legend>${legend}</legend>${options.map(([value, label]) => `<label><input type="radio" name="${name}" value="${value}"${value === now ? " checked" : ""}> ${label}</label>`).join("")}</fieldset>`;

async function newBot(ctx: ExtensionContext, model: Model): Promise<void> {
	const { bot_access, bot_place } = model.team.peek().settings;
	const answers = await form(ctx, `<form>
<p><label>Name <input type="text" name="name" required placeholder="Norm"></label></p>
<p><label>What it does <input type="text" name="role" required placeholder="Researches and reads the docs"></label></p>
<p><label>How it talks and works, if you care <textarea name="voice"></textarea></label></p>
${pick("place", "Where does it work? In its own container it sees only the folders you open to it", PLACES, bot_place)}
${pick("access", "What may it do with your files?", ACCESS, bot_access)}</form>`);
	const { name, role, voice, access, place } = (answers?.data ?? {}) as Record<string, string | undefined>;
	if (!name?.trim()) return;
	const allowed: Access = access === "read" || access === "full" ? access : "ask";
	const works: Place = place === "computer" ? place : "space";
	const made = await model.run(model.link.ask("createBots", { bots: [{ name: name.trim(), role: role?.trim() ?? "", ...(voice?.trim() ? { voice } : {}), access: allowed, place: works }] }));
	if (made?.[0]) await model.arrived(made[0]);
}

async function newGroup(ctx: ExtensionContext, model: Model): Promise<void> {
	const { bots } = model.team.peek();
	const answers = await form(ctx, `<form>
<p><label>Name <input type="text" name="name" required placeholder="Release"></label></p>
<p><label>What it is about <input type="text" name="topic"></label></p>
<fieldset><legend>Who is in it?</legend>${bots.map(bot => `<label><input type="checkbox" name="members" value="${escape(bot.id)}" checked> ${escape(bot.name)}</label>`).join("")}</fieldset></form>`);
	const { name, topic, members } = (answers?.data ?? {}) as { name?: string; topic?: string; members?: string | string[] };
	if (!name?.trim()) return;
	const made = await model.run(model.link.ask("createRoom", { name: name.trim(), topic: topic?.trim() ?? "", members: [members ?? []].flat() }));
	if (made) await model.arrived(made);
}

async function folders(ctx: ExtensionContext, model: Model): Promise<void> {
	const chat = model.chat;
	if (chat?.kind !== "bot") return;
	const open = chat.folders ?? [];
	if (!open.length) return model.notice.set(chat.place === "space" ? `${chat.name} sees none of your folders. It asks when it needs one` : `${chat.name} works on this computer, so all your folders are open to it`);
	const answers = await form(ctx, `<form><fieldset><legend>Which of your folders stay open to ${escape(chat.name)}?</legend>${open
		.map(({ path, write }) => `<label><input type="checkbox" name="keep" value="${escape(path)}" checked> ${escape(path)} (${write ? "may change it" : "read only"})</label>`)
		.join("")}</fieldset></form>`);
	if (!answers) return;
	const { keep } = (answers.data ?? {}) as { keep?: string | string[] };
	await model.run(model.link.ask("folders", { bot: chat.id, keep: [keep ?? []].flat() }));
}

async function settings(ctx: ExtensionContext, model: Model): Promise<void> {
	const now = await model.run(model.link.ask("settings", {}));
	if (!now) return;
	const answers = await form(ctx, `<form>
${pick("talk", "May bots message each other?", YES, now.talk ? "yes" : "no")}
<p><label>Messages between them in a row before you have to say something <input type="number" name="hops" min="1" max="30" value="${now.hops}"></label></p>
${pick("learn", "How do they save skills and tools?", [["auto", "By themselves"], ["ask", "Ask me first"], ["off", "Not at all"]], now.learn)}
${pick("browser", "What do bots in a container open public pages in? Never with your sign-ins", [["auto", "The best there is"], ["agent-browser", "agent-browser"], ["ardia", "Ardia"], ["container", "Only a browser in the container"]], now.browser)}
${process.platform === "darwin" ? pick("login", "Start your bots when you log in, so routines run after a restart?", YES, now.login ? "yes" : "no") : ""}
<p><label>Steps shown before a run of them folds <input type="number" name="steps" min="1" max="12" value="${now.steps}"></label></p>
${pick("bot_place", "Where does a new bot work?", PLACES, now.bot_place)}
${pick("bot_access", "What may a new bot do with your files?", ACCESS, now.bot_access)}
<p><label>A new bot's model; empty is omp's own <input type="text" name="bot_model" value="${escape(now.bot_model)}"></label></p>
<p><label>How hard a new bot thinks; empty is omp's own <input type="text" name="bot_effort" value="${escape(now.bot_effort)}"></label></p></form>`);
	if (!answers) return;
	const { talk, login, hops, steps, ...rest } = (answers.data ?? {}) as Record<string, string | number | undefined>;
	const count = (value: string | number | undefined, had: number): number => (value === undefined || value === "" ? had : Number(value));
	// Words of their own under a yes or no change nothing.
	const yes = (value: string | number | undefined, had: boolean): boolean => value === "yes" || (value !== "no" && had);
	const change = { bot_model: "", bot_effort: "", ...rest, talk: yes(talk, now.talk), login: yes(login, now.login), hops: count(hops, now.hops), steps: count(steps, now.steps) } as Change;
	await model.run(model.link.ask("settings", change));
}

async function learned(ctx: ExtensionContext, model: Model): Promise<void> {
	const items = await model.run(model.link.ask("learned", {}));
	if (!items) return;
	if (!items.length) return model.notice.set("Your bots have not learned anything yet. They save what helps as they work");
	const answers = await form(ctx, `<form><fieldset><legend>What your bots learned. Untick what they should forget</legend>${items
		.map(({ kind, name, about, by }, i) => `<label><input type="checkbox" name="keep" value="${i}" checked> ${escape(name)} (${kind}, by ${escape(by)}): ${escape(about)}</label>`)
		.join("")}</fieldset></form>`);
	if (!answers) return;
	const { keep } = (answers.data ?? {}) as { keep?: string | string[] };
	const kept = new Set([keep ?? []].flat());
	const forget = items.filter((_item, i) => !kept.has(String(i))).map(({ kind, name }) => ({ kind, name }));
	if (forget.length) await model.run(model.link.ask("learned", { forget }));
}

const HIDE = "Hide it from the model";
const SAVE = "Hide it, and save it under a name";
const PLAIN = "Not a secret, paste it as text";

/** What omp asks when a secret is pasted into its own composer. The value goes to the engine, never into a chat. */
async function secret(ctx: ExtensionContext, model: Model): Promise<void> {
	const text = model.pasted ?? "";
	model.pasted = undefined;
	const decided = new Map<string, string>();
	let out = "";
	let end = 0;
	for (const { start, end: stop, value, label } of detectPastedSecrets(text)) {
		let put = decided.get(value);
		if (put === undefined) {
			const known = await model.run(model.link.ask("secret", { value }));
			// Not a word of it is pasted when the engine can't be asked.
			if (known === undefined) return;
			put = known ? `@s:${known}` : undefined;
			for (let wrong = ""; put === undefined; ) {
				const { head, tail } = secretEnds(value);
				const about = `Secret detected: ${head}…${tail} (${label}, ${value.length} characters)`;
				const how = await ctx.ui.select(wrong ? `${wrong}\n${about}` : about, [HIDE, SAVE, PLAIN]);
				if (how === undefined) return model.notice.set("Nothing was pasted");
				if (how === PLAIN) put = value;
				else {
					const name = how === SAVE ? (await ctx.ui.input("Its name, to use it again as @s:name", "danville-github"))?.trim() : undefined;
					if (how === SAVE && !name) continue;
					try {
						put = `@s:${await model.link.ask("secret", { value, keep: name ? { name } : {} })}`;
					} catch (error) {
						wrong = error instanceof Error ? error.message : String(error);
					}
				}
			}
			decided.set(value, put);
		}
		out += text.slice(end, start) + put;
		end = stop;
	}
	model.insert(out + text.slice(end));
	await learn(model);
}

async function learn(model: Model): Promise<void> {
	model.secrets.set((await model.run(model.link.ask("secrets", {}))) ?? []);
}

async function soul(ctx: ExtensionContext, model: Model): Promise<void> {
	const chat = model.chat;
	if (chat?.kind !== "bot") return;
	const now = await model.run(model.link.ask("soul", { bot: chat.id }));
	if (now === undefined) return;
	const text = await ctx.ui.editor(`Who ${chat.name} is`, now);
	if (text !== undefined && text !== now) await model.run(model.link.ask("soul", { bot: chat.id, text }));
}

async function attach(model: Model): Promise<void> {
	const image = await model.run(readImageFromClipboard());
	if (image) model.images.set([...model.images.peek(), { type: "image", data: Buffer.from(image.data).toBase64(), mimeType: image.mimeType }]);
	else model.notice.set("No picture in the clipboard");
}

/**
 * Resolves when the user goes back to omp. omp draws its dialogs under a fullscreen view, so the screen
 * steps aside for one and comes back after it; the model keeps the chat, the draft and the place in it.
 */
export async function showScreen(ctx: ExtensionContext, model: Model, omps: Settings): Promise<void> {
	const shape = lookup("composer.shape")?.get(omps) as string | undefined;
	const hides = isSecretsPasteEnabled(cfgSecretsEnabled.get(omps));
	if (hides) void learn(model);
	for (;;) {
		const what = await ctx.ui.custom<Dialog | undefined>(
			(ui, _theme, _keys, done) => (
				<Screen model={model} shape={shape ?? "box"} hides={hides} size={() => ui.size()} dialog={done} paste={() => void attach(model)} close={() => done(undefined)} />
			),
			{ overlay: true, fullscreen: true, mouse: "click" },
		);
		if (!what) return;
		if (what !== "ask") {
			await { bot: newBot, group: newGroup, soul, folders, learned, settings, secret }[what](ctx, model);
			continue;
		}
		const ask = model.ask;
		if (!ask) continue;
		const value = await put(ctx, model, omps, ask);
		if (value !== undefined) await model.answer(ask, value);
	}
}

export function showStrip(ctx: ExtensionContext, model: Model, keys: string): void {
	ctx.ui.setWidget("ompa", () => <col role="ompa.strip" term={{ model, keys }} />);
}
