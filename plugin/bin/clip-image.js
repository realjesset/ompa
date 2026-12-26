// Writes the image on the clipboard to argv[0] and prints its file's path, if it has one. Exits 1 when there is none.
// An image file copied in Finder counts, as does any picture copied from an app. BOTS_PASTEBOARD names another
// pasteboard, so this can be tried without touching the user's.
ObjC.import('AppKit');
function run(argv) {
	const name = $.NSProcessInfo.processInfo.environment.objectForKey('BOTS_PASTEBOARD');
	const board = name.isNil() ? $.NSPasteboard.generalPasteboard : $.NSPasteboard.pasteboardWithName(name);
	const file = board.stringForType('public.file-url');
	if (!file.isNil()) {
		const url = $.NSURL.URLWithString(file);
		if (/\.(png|jpe?g|gif|webp|heic|tiff?|bmp)$/i.test(url.path.js)) {
			$.NSData.dataWithContentsOfURL(url).writeToFileAtomically(argv[0], true);
			return url.path.js;
		}
		// Another kind of file: its clipboard picture is only an icon.
		$.exit(1);
	}
	for (const type of ['public.png', 'public.jpeg', 'public.tiff']) {
		const data = board.dataForType(type);
		if (!data.isNil()) {
			data.writeToFileAtomically(argv[0], true);
			return '';
		}
	}
	$.exit(1);
}
