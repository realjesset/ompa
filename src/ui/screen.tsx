/** @jsxImportSource @oh-my-pi/pi-tui */
/** The bots screen as nodes: a terminal draws them with `look.ts`, a Tern draws them itself. */
import { computed, For, type JSXNode, type KeyEvent, type PasteEvent, type Reactive, type TextEdit, type UiNode, untrack } from "@oh-my-pi/pi-tui";
import { detectPastedSecrets } from "@oh-my-pi/pi-coding-agent/secrets/detect";
import { currentTheme } from "@oh-my-pi/pi-tui/theme/runtime";
import { botHome, spaceDir } from "../engine/paths";
import { type Block, label, locked, type Picture, segments, type Step, summary, target } from "./blocks";
import "./look";
import { clock } from "./look";
import { type Model, ROUTINES } from "./model";
import { fate, fromPath, fromSvg, type Shown, shown } from "./pictures";
import { NO_CARET, questionOf, QuestionView, toField } from "./question";

/** Rows a picture may take, so it and what it is about fit on a screen. */
const PICTURE_ROWS = 24;

/** What omp's own dialogs ask: what `model.ask` holds, or a form of ours. */
export type Dialog = "ask" | "bot" | "group" | "soul" | "folders" | "learned" | "settings" | "secret";
/** Commands that open one of our own dialogs. */
const OPENS: Record<string, Dialog> = { "/soul": "soul", "/group": "group", "/folders": "folders", "/learned": "learned", "/settings": "settings" };

export interface ScreenOptions {
	model: Model;
	/** omp's composer shape, as the user set it. */
	shape: string;
	/** Whether pasted secrets are kept from the model, as omp is set. */
	hides: boolean;
	size: () => { columns: number; rows: number };
	dialog: (what: Dialog) => void;
	paste: () => void;
	close: () => void;
}

function Drawn(props: { state: Reactive<Shown | "loading" | "failed">; alt: string }): JSXNode {
	return () => {
		const state = typeof props.state === "function" ? props.state() : props.state;
		if (state === "loading") return <text spans={[{ t: `${props.alt}…`, s: "dim" }]} />;
		if (state === "failed") return <text spans={[{ t: `[${props.alt}: can't be shown]`, s: "dim" }]} />;
		return <image blob={state.blob} w={state.w} h={state.h} alt={`[${props.alt}]`} max={{ h: `${PICTURE_ROWS}lines` }} />;
	};
}

/** What the user has to know about a picture they sent. */
const WARNINGS = {
	"as it was": "Sent with its hidden data (place, time, camera): it could not be removed",
	"not at all": "This picture can't be opened, so the model doesn't see it",
};

function Pictures(props: { pictures: readonly Picture[] }): JSXNode {
	return props.pictures.flatMap((picture, i) => {
		const how = fate(picture);
		const warn = (): string | undefined => {
			const now = how();
			return now === "clean" ? undefined : WARNINGS[now];
		};
		return [
			<Drawn key={`p${i}`} state={shown(Buffer.from(picture.data, "base64")) ?? "failed"} alt={`Picture ${i + 1}`} />,
			() => warn() && <text key={`w${i}`} spans={[{ t: `${currentTheme().symbols.symbol("status.warning")} ${warn()}`, s: "warning" }]} wrap="word" />,
		];
	});
}

const plain = (text: string): string => locked(text, currentTheme().symbols.symbol("chip.secret"));

/** A reply: omp's own Markdown, which draws tables, code and Mermaid; pictures between. */
function Said(props: { text: string; live: boolean; model: Model }): JSXNode {
	const { chat } = props.model;
	const id = props.model.sel.peek();
	const home = botHome(id);
	// A container shows the bot's folder at another path than this machine has it.
	const file = (src: string): string => (chat?.kind === "bot" && chat.place === "space" ? src.replace(home, () => spaceDir(id)) : src);
	const base = chat?.kind === "bot" && chat.place === "space" ? spaceDir(id) : home;
	return segments(plain(props.text)).map((part, i) =>
		part.kind === "md" ? (
			<md key={`t${i}`} text={part.text} stream={props.live} />
		) : part.kind === "svg" ? (
			<Drawn key={`v${i}`} state={() => fromSvg(part.source, currentTheme())()} alt="Figure" />
		) : (
			<Drawn key={`i${i}`} state={fromPath(file(part.path), base)} alt={part.alt} />
		),
	);
}

function StepRow(props: { step: Step; expanded: boolean }): JSXNode {
	const { step, expanded } = props;
	const tail = expanded && plain(step.text);
	const diff = typeof step.args.old_string === "string" || /^@@|^[-+] /m.test(step.text);
	return (
		<tool
			key={step.id}
			name={step.name}
			title={label(step.name)}
			target={plain(target(step))}
			status={step.state === "stopped" ? "cancelled" : step.state}
			frame="inline"
		>
			{tail && (step.name === "edit" && diff ? <diff text={tail} /> : <ansi text={tail.slice(0, 20_000)} />)}
			<Pictures pictures={step.pictures} />
		</tool>
	);
}

function Steps(props: { steps: readonly Step[]; open: boolean; most: number }): JSXNode {
	const { steps, open, most } = props;
	const busy = steps.some(step => step.state === "running");
	if (open || steps.length <= most) return steps.map(step => <StepRow step={step} expanded={open} />);
	const pictures = steps.flatMap(step => step.pictures);
	// While it works, the step it is at; the rest is a number.
	return [
		<text key="sum" spans={[{ t: `${currentTheme().symbols.symbol("nav.expand")} ${steps.length} steps `, s: "muted" }, { t: summary(steps), s: "dim" }]} truncate="end" />,
		busy && <StepRow step={steps.findLast(step => step.state === "running")!} expanded={false} />,
		pictures.length > 0 && <Pictures pictures={pictures} />,
	];
}

function fold(open: boolean): string {
	return currentTheme().symbols.symbol(open ? "nav.collapse" : "nav.expand");
}

function BlockView(props: { block: Block; model: Model }): JSXNode {
	const { block, model } = props;
	const line = (text: string, note: string, tone: string, body: JSXNode): JSXNode => () => {
		const open = model.isOpen(block.id);
		return (
			<col>
				<text spans={[{ t: `${fold(open)} `, s: "dim" }, { t: text, s: tone }, { t: `  ${note}`, s: "dim" }]} truncate="end" />
				{open && <col role="ompa.indent">{body}</col>}
			</col>
		);
	};
	const name = model.chat?.name ?? "";
	switch (block.kind) {
		case "user":
			return (
				<card role="omp.user" tone="user">
					{block.text && <md text={plain(block.text)} />}
					<Pictures pictures={block.pictures} />
				</card>
			);
		case "say":
			return (
				<col>
					<text spans={[{ t: block.by, s: "accent strong" }, { t: `  ${clock(block.at)}`, s: "dim" }]} />
					<Said text={block.text} live={block.live} model={model} />
				</col>
			);
		case "steps":
			return () => <col><Steps steps={block.steps} open={model.isOpen(block.id)} most={model.team().settings.steps} /></col>;
		case "sent": {
			const to = model.team().bots.find(bot => bot.tag === block.to.replace(/^@/, ""))?.name ?? block.to;
			return line(`${name} messaged ${to}`, block.failed ? "not delivered" : "", "accent", <md text={plain(block.text)} />);
		}
		case "mail": {
			const { mail, steps } = block;
			const [text, note] =
				mail.kind === "mail" ? [`${mail.name} messaged ${name}`, ""]
				: mail.kind === "answer" ? [`${mail.name} ${mail.failed ? "couldn't answer" : "answered"}`, ""]
				: mail.kind === "room" ? [`Wrote in ${mail.name}`, ""]
				: mail.kind === "routine" ? [mail.name, "routine"]
				: mail.kind === "news" ? [mail.name, ""]
				: [mail.text, ""];
			const more = steps.length ? `${steps.length} step${steps.length > 1 ? "s" : ""}` : "";
			return line(text, [note, more].filter(Boolean).join(", "), mail.failed ? "error" : mail.kind === "resume" ? "muted" : "accent", (
				<col>
					{mail.kind !== "resume" && <md text={plain(mail.text)} />}
					{steps.map(step => <StepRow step={step} expanded={false} />)}
				</col>
			));
		}
		case "error":
			return <text spans={[{ t: block.text, s: "error" }]} wrap="word" />;
		case "note":
			return <text spans={[{ t: block.text, s: "dim" }]} wrap="word" />;
	}
}

function applyEdit(model: Model, edit: TextEdit): void {
	const { text } = model.draft.peek();
	if (edit.len !== text.length) return;
	model.draft.set({ text: text.slice(0, edit.from) + edit.text + text.slice(edit.to), cursor: edit.cursor });
	model.choice.set(0);
}

export function Screen(options: ScreenOptions): JSXNode {
	const { model, size } = options;
	let field: UiNode | undefined;
	const wide = (): boolean => size().columns >= 96;
	const move = (by: number): void => {
		const rows = model.rows;
		const at = rows.indexOf(model.sel.peek());
		void model.open(rows[(at + by + rows.length) % rows.length] ?? "");
	};

	/** By its id: news of the team comes with the same question in a new object. */
	const asked = computed(() => model.ask?.id);
	const question = () => (asked() ? untrack(() => questionOf(model)) : undefined);
	/** The question, while the keys are its. */
	const answering = () => {
		const form = question();
		return form?.focused() ? form : undefined;
	};

	/** The routine a first `d` named; the notice saying so is what arms the second. */
	let doomed: string | undefined;
	const onRoutines = (key: KeyEvent): boolean => {
		const list = model.team.peek().routines;
		const at = Math.min(model.routine.peek(), list.length - 1);
		const routine = list[at];
		if (!routine) return false;
		const armed = doomed === routine.id && model.notice.peek() !== undefined;
		doomed = undefined;
		model.notice.set(undefined);
		if (key.id === "j" || key.id === "right") model.routine.set(Math.min(list.length - 1, at + 1));
		else if (key.id === "k" || key.id === "left") model.routine.set(Math.max(0, at - 1));
		else if (key.id === "space") void model.run(model.link.ask("routine", { id: routine.id, on: !routine.on }));
		else if (key.id === "r") void model.run(model.link.ask("routine", { id: routine.id, run: true }));
		else if (key.id === "d" && armed) void model.run(model.link.ask("routine", { id: routine.id, remove: true }));
		else if (key.id === "d") {
			doomed = routine.id;
			model.notice.set(`Press d again to delete ${routine.name}`);
		} else return false;
		return true;
	};

	const onKey = (key: KeyEvent): boolean => {
		if (key.kind === "release") return true;
		const inList = !wide() && model.list.peek();
		const form = inList ? undefined : untrack(answering);
		if (form && !["ctrl+n", "ctrl+g", "ctrl+o", "ctrl+c", "shift+up", "shift+down", "pageUp", "pageDown"].includes(key.id)) {
			model.notice.set(undefined);
			form.key(key);
			return true;
		}
		const empty = model.draft.peek().text === "";
		const choices = model.choices();
		if (choices.length && !inList) {
			const at = Math.min(model.choice.peek(), choices.length - 1);
			if (key.id === "up") return model.choice.set((at - 1 + choices.length) % choices.length), true;
			if (key.id === "down") return model.choice.set((at + 1) % choices.length), true;
			const taken = choices[at];
			if (taken && (key.id === "tab" || key.id === "enter")) return model.take(taken), true;
		}
		switch (key.id) {
			case "escape":
				if (!wide() && !model.list.peek()) model.list.set(true);
				else options.close();
				return true;
			case "ctrl+n":
				options.dialog("bot");
				return true;
			case "ctrl+g": {
				const next = model.nextWaiting();
				if (next) void model.open(next);
				return true;
			}
			case "ctrl+o":
				model.turned.set(new Set());
				model.expanded.set(!model.expanded.peek());
				return true;
			case "ctrl+c":
				if (!empty) model.draft.set({ text: "", cursor: 0 });
				else if (model.chat) void model.run(model.link.ask("stop", { to: model.chat.id }));
				return true;
			case "ctrl+v":
				options.paste();
				return true;
			case "pageUp":
			case "pageDown":
				model.scroll((key.id === "pageUp" ? -1 : 1) * Math.max(1, model.geometry.height - 2));
				return true;
			case "shift+up":
			case "shift+down":
				model.scroll(key.id === "shift+up" ? -3 : 3);
				return true;
			case "up":
			case "down":
				if (!empty && !inList) break;
				move(key.id === "up" ? -1 : 1);
				return true;
			case "tab":
				if (!wide()) model.list.set(!model.list.peek());
				return true;
			case "shift+tab":
				untrack(question)?.focused.set(true);
				return true;
			case "enter": {
				if (inList) return model.list.set(false), true;
				if (model.ask && empty) {
					const form = untrack(question);
					if (form) form.focused.set(true);
					else options.dialog("ask");
					return true;
				}
				const text = model.draft.peek().text.trim();
				const opens = OPENS[text];
				if (opens) {
					model.draft.set({ text: "", cursor: 0 });
					options.dialog(opens);
				} else void model.send();
				return true;
			}
		}
		if (inList) return true;
		if (model.sel.peek() === ROUTINES) return onRoutines(key) || true;
		return toField(field, (widget, node, cx) => widget.key?.(node, key, cx));
	};

	const keys = (): string => {
		if (model.sel() === ROUTINES) return "j/k routine   space pause   r run now   d delete   ↑↓ chat   esc back";
		const form = answering();
		if (form) return form.hint();
		if (question()) return `shift+tab answer   ${wide() ? "↑↓ chat" : "tab chats"}   ctrl+o details   esc back`;
		const wait = model.nextWaiting() ? "ctrl+g next that waits   " : "";
		return wide() ? `↑↓ chat   ${wait}ctrl+o details   ctrl+n new bot   / commands   esc back` : `tab chats   ${wait}ctrl+o details   esc back`;
	};
	const composer = (
		<col key="composer" role="omp.editor" term={() => ({ shape: options.shape, border: model.ask ? "warning" : "borderAccent" })}>
			<row key="line">
				<editor
					ref={(node: UiNode) => (field = node)}
					text={() => model.draft().text}
					cursor={() => model.draft().cursor}
					term={() => (answering() ? NO_CARET : {})}
					placeholder={() => (model.chat ? `Message ${model.chat.name}, @ brings in another bot` : "")}
					maxLines={8}
					onEdit={(edit: TextEdit) => applyEdit(model, edit)}
				/>
			</row>
		</col>
	);
	const onPaste = (paste: PasteEvent): boolean => {
		// Controls other than tab and new line would reach the terminal as they are.
		const text = paste.text.replace(/\r\n?/g, "\n").replace(/[\x00-\x08\x0b-\x1f\x7f-\x9f]/g, "");
		const form = untrack(answering);
		if (form) {
			const { body } = model.ask ?? {};
			// Only a message can carry a hidden secret; an answer would show it to the model.
			if (options.hides && !(body?.kind === "input" && body.secret) && detectPastedSecrets(text).length) {
				model.notice.set("That looks like a secret, and an answer can't hide it. Press esc and paste it in a message");
			} else form.paste({ ...paste, text });
			return true;
		}
		if (options.hides && model.chat && detectPastedSecrets(text).length) {
			model.pasted = text;
			options.dialog("secret");
			return true;
		}
		return toField(field, (widget, node, cx) => widget.paste?.(node, paste, cx));
	};
	const term = { model };
	return (
		<col
			role="ompa.screen"
			term={{ model, rows: () => size().rows }}
			onKey={onKey}
			onPaste={onPaste}
		>
			<col key="list" role="ompa.list" term={term} />
			<col key="chat" role="ompa.chat" term={term} grow={1}>
				<col key="head" role="ompa.head" term={term} />
				{() =>
					model.sel() === ROUTINES ? (
						<col key="log" role="ompa.routines" term={term} />
					) : (
						<col key="log" role="ompa.log" term={term}>
							<For each={model.blocks}>{block => <BlockView block={block} model={model} />}</For>
						</col>
					)
				}
				{() => {
					if (!asked()) return null;
					const form = question();
					if (!form) return <col key="ask" role="ompa.ask" term={term} />;
					return <QuestionView question={form} name={untrack(() => model.chat?.name) ?? "A bot"} />;
				}}
				{() => model.choices().length > 0 && <col key="choices" role="ompa.choices" term={term} />}
				{() => model.notice() && <text key="notice" spans={[{ t: model.notice() ?? "", s: "error" }]} truncate="end" />}
				{() => model.images().length > 0 && <text key="notice" spans={[{ t: `${model.images().length} picture${model.images().length > 1 ? "s" : ""} attached`, s: "accent" }]} />}
				{() => model.sel() !== ROUTINES && composer}
				<text key="keys" spans={() => [{ t: keys(), s: "dim" }]} truncate="end" />
			</col>
		</col>
	);
}
