/** @jsxImportSource @oh-my-pi/pi-tui */
/**
 * A bot's question on the bots' own screen, with the chat still in sight and the answer typed in it. omp keeps its form
 * to itself: a plugin that imports it gets a copy whose nodes omp doesn't take. So this one is ours, on omp's parser,
 * its rules for answers and its text field.
 */
import { batch, type JSXNode, type KeyEvent, type PasteEvent, type Signal, signal, type TextEdit, type UiNode } from "@oh-my-pi/pi-tui";
import { blockText, choiceValue, fieldError, type HtmlFormResult, type HtmlFormValue, textValue } from "@oh-my-pi/pi-coding-agent/tools/html-form/data";
import { type FormBlock, type FormField, type FormSpan, type HtmlForm, parseHtmlForm, spansText } from "@oh-my-pi/pi-coding-agent/tools/html-form/parse";
import { widgetContext, widgetFor } from "@oh-my-pi/pi-tui/term/widgets";
import { currentTheme } from "@oh-my-pi/pi-tui/theme/runtime";
import type { Ask, AskAnswer } from "../engine/protocol";
import type { Model } from "./model";

export const escape = (text: string): string => text.replace(/[&<>"]/g, char => `&#${char.charCodeAt(0)};`);

type Widget = NonNullable<ReturnType<typeof widgetFor>>;

/** Hands a key or a paste to omp's text field at `node`; false when it has no use for it. */
export function toField(node: UiNode | undefined, send: (widget: Widget, node: UiNode, cx: ReturnType<typeof widgetContext>) => boolean | undefined): boolean {
	const widget = node && widgetFor(node);
	if (!node || !widget) return false;
	return send(widget, node, widgetContext([node], { focus: () => {}, pageRows: 10 })) ?? false;
}

/** For a text field that doesn't have the keys: omp's draws its caret always. */
export const NO_CARET = { caret: "none", caretEnd: "none" } as const;

/** The row for an answer in the user's own words. */
const OTHER = -1;

interface Answer {
	checked: ReadonlySet<number>;
	/** A text field's text, or what is typed under Other. */
	text: string;
	cursor: number;
	/** What is typed under Other counts. */
	other: boolean;
}

/** A row the highlight stops at: an option, a text box, or (without a field) Submit. */
interface Stop {
	field?: FormField;
	option?: number;
}

export class Question {
	readonly form: HtmlForm;
	/** Whether the keys go here rather than to the message box. */
	readonly focused: Signal<boolean>;
	readonly at = signal(0);
	readonly stops: readonly Stop[];
	readonly #answers = new Map<FormField, Signal<Answer>>();
	/** The text boxes as they are drawn, by their stop. */
	readonly #boxes = new Map<number, UiNode>();
	#sent = false;

	constructor(
		form: HtmlForm,
		focused: boolean,
		/** Sends the answers; resolves once that is through, well or not. */
		readonly send: (result: HtmlFormResult) => Promise<void>,
	) {
		this.form = form;
		this.focused = signal(focused);
		const stops: Stop[] = [];
		const fields = form.fields.filter(field => field.name);
		for (const field of fields) {
			const checked = field.kind === "choice" ? field.options.flatMap((option, i) => (option.checked ? [i] : [])) : [];
			const text = field.kind === "text" ? field.value : "";
			// Several checked radios: the last one wins, as in a browser.
			this.#answers.set(field, signal<Answer>({ checked: new Set(field.kind === "choice" && !field.multi ? checked.slice(-1) : checked), text, cursor: text.length, other: false }));
			if (field.kind === "text") stops.push({ field });
			else {
				field.options.forEach((option, i) => option.disabled || stops.push({ field, option: i }));
				if (field.other) stops.push({ field, option: OTHER });
			}
		}
		// With one question, Enter on its answer sends it.
		if (fields.length > 1) stops.push({});
		this.stops = stops;
		this.at.set(this.#restOf(stops[0]?.field));
	}

	answer(field: FormField): Answer {
		return this.#answers.get(field)!();
	}

	value(field: FormField): HtmlFormValue | undefined {
		const { checked, text, other } = this.answer(field);
		return field.kind === "text" ? textValue(field, text) : choiceValue(field, checked, other ? text : undefined);
	}

	/** Why the answer breaks the form's rules, once the highlight has moved past it. As in omp it can be sent all the same. */
	error(field: FormField): string | undefined {
		return this.stops.findLastIndex(stop => stop.field === field) < this.at() ? fieldError(field, this.value(field)) : undefined;
	}

	box(index: number, node: UiNode): void {
		this.#boxes.set(index, node);
	}

	#set(field: FormField, change: Partial<Answer>): void {
		const answer = this.#answers.get(field)!;
		answer.set({ ...answer.peek(), ...change });
	}

	/** An edit of a text box, against the text the terminal drew. */
	edit({ field }: Stop, edit: TextEdit): void {
		if (!field) return;
		const { text } = this.#answers.get(field)!.peek();
		if (edit.len !== text.length) return;
		const typed = field.kind === "text" && field.multiline ? edit.text : edit.text.replaceAll("\n", " ");
		const next = text.slice(0, edit.from) + typed + text.slice(edit.to);
		const counts = next.trim() !== "";
		this.#set(field, { text: next, cursor: edit.cursor, ...(field.kind === "choice" ? { other: counts, ...(counts && !field.multi ? { checked: new Set<number>() } : {}) } : {}) });
	}

	/** Chooses an option, or turns one of several on or off. */
	pick({ field, option = OTHER }: Stop): void {
		if (field?.kind !== "choice") return;
		const { checked, text } = this.#answers.get(field)!.peek();
		if (option === OTHER) {
			if (text.trim()) this.#set(field, { other: true, ...(field.multi ? {} : { checked: new Set<number>() }) });
		} else if (field.multi) {
			const now = new Set(checked);
			if (!now.delete(option)) now.add(option);
			this.#set(field, { checked: now });
		} else this.#set(field, { checked: new Set([option]), other: false });
	}

	/** Where the highlight goes in `field`: its answer, else its first row. Without a field: Submit. */
	#restOf(field: FormField | undefined): number {
		const first = this.stops.findIndex(stop => stop.field === field);
		if (field?.kind !== "choice") return Math.max(0, first);
		const { checked, other } = this.#answers.get(field)!.peek();
		const chosen = this.stops.findIndex(stop => stop.field === field && (stop.option === OTHER ? other : checked.has(stop.option ?? OTHER)));
		return chosen < 0 ? first : chosen;
	}

	/** To the question after or before this one. */
	#step(by: 1 | -1): void {
		const at = this.at.peek();
		const here = this.stops[at]?.field;
		const next = by > 0 ? this.stops.slice(at).find(stop => stop.field !== here) : this.stops.slice(0, at).findLast(stop => stop.field !== here);
		if (next) this.at.set(this.#restOf(next.field));
	}

	#onward(): void {
		if (this.stops.some(stop => !stop.field)) this.#step(1);
		else this.submit();
	}

	submit(): void {
		if (this.#sent) return;
		this.#sent = true;
		const data: HtmlFormResult["data"] = Object.create(null);
		for (const [name, value] of this.form.hidden) data[name] = value;
		for (const field of this.#answers.keys()) {
			const value = this.value(field);
			if (value !== undefined) data[field.name] = value;
		}
		// Were it not taken, the question stays and can be sent again.
		void this.send({ data }).finally(() => (this.#sent = false));
	}

	/** A click on a row does what Enter does there, but never sends the answers by itself. */
	click(index: number): void {
		const stop = this.stops[index];
		if (!stop) return;
		batch(() => {
			this.focused.set(true);
			this.at.set(index);
			if (stop.option !== undefined && stop.option !== OTHER) this.pick(stop);
		});
		if (!stop.field) this.submit();
	}

	key(key: KeyEvent): void {
		const at = this.at.peek();
		const stop = this.stops[at] ?? {};
		const { field, option } = stop;
		const types = field?.kind === "text" || option === OTHER;
		const { text, cursor } = field ? this.#answers.get(field)!.peek() : { text: "", cursor: 0 };
		switch (key.id) {
			case "escape":
				return this.focused.set(false);
			case "tab":
				return this.#step(1);
			case "shift+tab":
				return this.#step(-1);
			case "up":
				// In a text of several lines the arrows first go through those.
				if (types && text.slice(0, cursor).includes("\n")) break;
				return this.at.set(Math.max(0, at - 1));
			case "down":
				if (types && text.slice(cursor).includes("\n")) break;
				return this.at.set(Math.min(this.stops.length - 1, at + 1));
			case "enter":
				if (!field) return this.submit();
				if (field.kind === "choice" && !field.multi) {
					// An empty box is no choice, and what was chosen before is not what they are looking at.
					if (option === OTHER && !text.trim()) return;
					this.pick(stop);
				}
				return this.#onward();
			case "space":
				if (!types) return this.pick(stop);
		}
		if (types) toField(this.#boxes.get(at), (widget, node, cx) => widget.key?.(node, key, cx));
	}

	paste(paste: PasteEvent): void {
		toField(this.#boxes.get(this.at.peek()), (widget, node, cx) => widget.paste?.(node, paste, cx));
	}

	/** The keys that matter where the highlight is. */
	hint(): string {
		const { field, option } = this.stops[this.at()] ?? {};
		const enter = !field || this.stops.every(stop => stop.field) ? "enter send" : "enter next";
		const tick = field?.kind === "choice" && field.multi && option !== OTHER ? "space tick   " : "";
		return `${tick}${enter}   ↑↓ move   esc write a message instead`;
	}
}

/** The form that asks `ask`; undefined for what omp's own dialogs ask: approvals, choices, swipe cards, forms with pictures. */
function formOf({ body }: Ask): HtmlForm | undefined {
	if (body.kind === "input") {
		return parseHtmlForm(`<form><p><label>${escape(body.title)} <input type="${body.secret ? "password" : "text"}" name="answer" placeholder="${escape(body.placeholder ?? "")}"></label></p></form>`);
	}
	if (body.kind !== "form") return undefined;
	const form = parseHtmlForm(body.html);
	const plain = form.sections.every(section => section.blocks.every(block => block.kind !== "image" && block.kind !== "svg"));
	return plain && !form.cards.length && form.fields.some(field => field.name && (field.kind === "text" || field.options.some(option => !option.disabled))) ? form : undefined;
}

/** The question open in the chat. What is typed in it stays with it until it is settled, whatever is opened in between. */
export function questionOf(model: Model): Question | undefined {
	const { ask } = model;
	if (!ask) return undefined;
	const { questions } = model;
	if (!questions.has(ask.id)) {
		const open = new Set(model.team.peek().bots.flatMap(bot => bot.asks.map(({ id }) => id)));
		for (const id of questions.keys()) if (!open.has(id)) questions.delete(id);
		const form = formOf(ask);
		const send = ({ data }: HtmlFormResult): Promise<void> => model.answer(ask, (ask.body.kind === "input" ? (data.answer ?? "") : { data }) as AskAnswer);
		// Who is in the middle of a message goes on with it.
		questions.set(ask.id, form && new Question(form, model.draft.peek().text === "", send));
	}
	return questions.get(ask.id);
}

const inline = (spans: readonly FormSpan[]) => spans.map(({ text, style }) => ({ t: text, ...(style ? { s: style === "mark" ? "accent" : style } : {}) }));

function Context(props: { block: FormBlock }): JSXNode {
	const { block } = props;
	if (block.kind === "text") return <text spans={inline(block.spans)} wrap="word" />;
	const text = blockText(block) ?? "";
	return <md text={block.kind === "list" ? text : `\`\`\`${block.kind === "mermaid" ? "mermaid" : ""}\n${text}\n\`\`\``} />;
}

export function QuestionView(props: { question: Question; name: string }): JSXNode {
	const { question, name } = props;
	const { symbols } = currentTheme();
	const on = (index: number): boolean => question.focused() && question.at() === index;
	const lead = (index: number) => ({ t: on(index) ? `${symbols.symbol("nav.cursor")} ` : "  ", s: "accent" });
	const out: JSXNode[] = [];
	const box = (index: number, field: FormField, placeholder: string): JSXNode => {
		const stop = question.stops[index]!;
		const secret = field.kind === "text" && field.type === "password";
		return (
			<editor
				key={`s${index}`}
				ref={(node: UiNode) => question.box(index, node)}
				prompt={() => [lead(index)]}
				text={() => (secret ? "•".repeat(question.answer(field).text.length) : question.answer(field).text)}
				cursor={() => question.answer(field).cursor}
				ghost={() => (question.answer(field).text ? undefined : placeholder)}
				term={() => (on(index) ? {} : NO_CARET)}
				maxLines={6}
				onEdit={(edit: TextEdit) => question.edit(stop, edit)}
			/>
		);
	};
	let gap = false;
	const add = (node: JSXNode): void => {
		if (gap) out.push(<text spans={[{ t: " " }]} />);
		gap = false;
		out.push(node);
	};
	for (const section of question.form.sections) {
		if (section.title.length) add(<text spans={[{ t: spansText(section.title), s: "strong" }]} wrap="word" />);
		for (const block of section.blocks) {
			if (block.kind !== "field") {
				add(<Context block={block} />);
				continue;
			}
			const { field } = block;
			if (!field.name) continue;
			if (field.label.length) add(<text spans={inline(field.label)} wrap="word" />);
			question.stops.forEach((stop, index) => {
				if (stop.field !== field) return;
				if (field.kind === "text") return add(box(index, field, field.placeholder || "Type your answer"));
				if (stop.option === OTHER) return add(box(index, field, "Or in your own words"));
				const option = stop.option ?? 0;
				const mark = (): string => {
					const checked = question.answer(field).checked.has(option);
					return field.multi ? symbols.symbol(checked ? "checkbox.checked" : "checkbox.unchecked") : symbols.symbol(checked ? "radio.selected" : "radio.unselected");
				};
				add(<text key={`s${index}`} spans={() => [lead(index), { t: `${mark()} `, s: question.answer(field).checked.has(option) ? "accent" : "dim" }, ...inline(field.options[option]?.label ?? [])]} wrap="word" />);
			});
			out.push(() => {
				const error = question.error(field);
				return error ? <text spans={[{ t: `  ${error}`, s: "error" }]} /> : null;
			});
			gap = true;
		}
	}
	question.stops.forEach((stop, index) => stop.field || add(<text key={`s${index}`} spans={() => [lead(index), { t: "Send answers", s: on(index) ? "accent strong" : "dim" }]} />));
	return <col key="ask" role="ompa.question" term={{ question, name }}>{out}</col>;
}
