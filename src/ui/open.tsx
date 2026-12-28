/** @jsxImportSource @oh-my-pi/pi-tui */
/** Puts the screen and the strip into omp, and omp's dialogs in front of them. */
import type { ExtensionContext, ExtensionFormDialogResult, Settings } from "@oh-my-pi/pi-coding-agent";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { readImageFromClipboard } from "@oh-my-pi/pi-coding-agent/utils/clipboard";
import { decodeInput } from "@oh-my-pi/pi-tui/driver/input/decoder";
import type { Access, Ask, AskAnswer } from "../engine/protocol";
import type { Model } from "./model";
import { type Dialog, Screen } from "./screen";

const escape = (text: string): string => text.replace(/[&<>"]/g, char => `&#${char.charCodeAt(0)};`);

/** omp's form. There, Esc first hands the keys to the composer; here one Esc leads back to the bots. */
async function form(ctx: ExtensionContext, html: string): Promise<ExtensionFormDialogResult | undefined> {
	const closed = new AbortController();
	const stop = ctx.ui.onTerminalInput(data => {
		if (!decodeInput(data, { kitty: data.endsWith("u") }).some(event => event.type === "key" && event.key.id === "escape" && event.key.kind !== "release")) return undefined;
		closed.abort();
		return { consume: true };
	});
	try {
		const result = await ctx.ui.formDialog?.(html, { signal: closed.signal });
		return closed.signal.aborted ? undefined : result;
	} finally {
		stop();
	}
}

/** Asks what a bot asked, with the dialog omp would have used. `undefined`: closed, so it stays open. */
async function put(ctx: ExtensionContext, { body }: Ask, name: string): Promise<AskAnswer | undefined> {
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
			return ui.input(body.title, body.placeholder, { secret: body.secret });
		case "approval":
			return undefined;
	}
}

async function newBot(ctx: ExtensionContext, model: Model): Promise<void> {
	const answers = await form(ctx, `<form>
<p><label>Name <input type="text" name="name" required placeholder="Scout"></label></p>
<p><label>What it does <input type="text" name="role" required placeholder="Researches and reads the docs"></label></p>
<p><label>How it talks and works, if you care <textarea name="voice"></textarea></label></p>
<fieldset><legend>What may it do without asking?</legend>
<label><input type="radio" name="access" value="ask" checked> Asks before it changes anything</label>
<label><input type="radio" name="access" value="read"> Only reads</label>
<label><input type="radio" name="access" value="full"> Everything</label>
</fieldset></form>`);
	const { name, role, voice, access } = (answers?.data ?? {}) as Record<string, string | undefined>;
	if (!name?.trim()) return;
	const allowed: Access = access === "read" || access === "full" ? access : "ask";
	const made = await model.run(model.link.ask("createBots", { bots: [{ name: name.trim(), role: role?.trim() ?? "", ...(voice?.trim() ? { voice } : {}), access: allowed }] }));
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
export async function showScreen(ctx: ExtensionContext, model: Model, settings: Settings): Promise<void> {
	const shape = lookup("composer.shape")?.get(settings) as string | undefined;
	for (;;) {
		const what = await ctx.ui.custom<Dialog | undefined>(
			(ui, _theme, _keys, done) => (
				<Screen model={model} shape={shape ?? "box"} size={() => ui.size()} dialog={done} paste={() => void attach(model)} close={() => done(undefined)} />
			),
			{ overlay: true, fullscreen: true, mouse: "click" },
		);
		if (!what) return;
		if (what !== "ask") {
			await (what === "bot" ? newBot : what === "group" ? newGroup : soul)(ctx, model);
			continue;
		}
		const ask = model.ask;
		if (!ask) continue;
		const value = await put(ctx, ask, model.chat?.name ?? "A bot");
		if (value !== undefined) await model.answer(ask, value);
	}
}

export function showStrip(ctx: ExtensionContext, model: Model, keys: string): void {
	ctx.ui.setWidget("ompa", () => <col role="ompa.strip" term={{ model, keys }} />);
}
