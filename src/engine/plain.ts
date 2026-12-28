/** omp's question form for a screen that can't read its HTML: the questions one after the other, in plain text. */
import { cardContext, cardQuestion, fieldContexts, fieldQuestions, type HtmlFormValue } from "@oh-my-pi/pi-coding-agent/tools/html-form/data";
import { type FormBlock, parseHtmlForm, spansText } from "@oh-my-pi/pi-coding-agent/tools/html-form/parse";

export interface PlainQuestion {
	/** What the answer goes by in the form's `data`. */
	name: string;
	question: string;
	/** What stands around it. */
	context: string;
	/** Empty for one answered in words. */
	options: { value: string | boolean; label: string; chosen: boolean }[];
	/** Several options at once: the answer is a list. */
	multi: boolean;
	/** Words of the user's own are an answer too. */
	words: boolean;
	/** The answer is a number. */
	number: boolean;
	/** What a text field starts with. */
	text: string;
}

export interface PlainForm {
	/** Goes back untouched with the answers. */
	hidden: Record<string, HtmlFormValue>;
	questions: PlainQuestion[];
}

const pictures = (blocks: readonly FormBlock[]): string[] => blocks.flatMap(block => (block.kind === "image" || block.kind === "svg" ? [`[Picture: ${block.alt || "no description"}]`] : []));

export function plainForm(html: string): PlainForm {
	const form = parseHtmlForm(html);
	const asked = fieldQuestions(form);
	const around = fieldContexts(form);
	const shown = pictures(form.sections.flatMap(section => section.blocks));
	const questions = form.fields.filter(field => field.name).map((field, i): PlainQuestion => ({
		name: field.name,
		question: asked.get(field) ?? field.name,
		context: [around.get(field) ?? "", ...(i ? [] : shown)].filter(Boolean).join("\n\n"),
		...(field.kind === "choice"
			? { options: field.options.filter(option => !option.disabled).map(({ value, label, checked }) => ({ value, label: spansText(label), chosen: checked })), multi: field.multi, words: field.other, number: false, text: "" }
			: { options: [], multi: false, words: true, number: field.type === "number" || field.type === "range", text: field.value }),
	}));
	const cards = form.cards.filter(card => card.name).map((card): PlainQuestion => ({
		name: card.name,
		question: cardQuestion(card),
		context: [cardContext(card), ...pictures(card.blocks)].filter(Boolean).join("\n\n"),
		options: [{ value: true, label: card.yes, chosen: false }, { value: false, label: card.no, chosen: false }],
		multi: false,
		words: false,
		number: false,
		text: "",
	}));
	return { hidden: Object.fromEntries(form.hidden), questions: [...questions, ...cards] };
}
