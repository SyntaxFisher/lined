# Lined

Lined is a handwritten note-taking app for iPad with AI at your fingertips.
You write, annotate and study with Apple Pencil, and the AI is part of the page instead of a chat window next to it: circle anything you don't understand and Lined explains it right there.

Lined is in early development and not available yet.

## What works today

- A library with nested folders and notebook covers. Drag notebooks and folders into folders, or select several to move or delete them at once.
- A4 notebooks on blank, lined, squared or dotted paper, and notebooks made from imported PDFs.
- PDFs shared from other apps through the share sheet, as a new notebook or added to the open one.
- Pages added after the current one or at the end of the page overview, on any paper or from a PDF, and rearranged by dragging them in the overview.
- Several pages selected in the overview at once, to copy them into the same or another notebook, delete them or export them.
- Export as PDF: a whole notebook from the library, the open page or all pages from the notebook's title, or the pages selected in the overview.
- Dark paper in dark mode, with black ink shown in white. Only the view changes; the notebook and its exports keep their colours, and PDFs with colours stay light. A PDF that is purely black and white turns dark like paper.
- Handwriting with Apple Pencil on every page, sharp at any zoom, saved as you write.
- A fineliner pen, an eraser and a lasso in a tool bar that docks to any edge of the screen.
- Shapes: draw a line, circle, ellipse, triangle, rectangle or other polygon and hold the pen at the end, and it becomes the clean shape. A line that is no shape, like a curve or a loop, is smoothed where it lies. Keep the pen down to resize and turn a shape, or tap it later with a finger to move it or drag its handles. Line ends cling lightly to shapes that are already there and to the horizontal and vertical, so shapes drawn in several strokes join cleanly.
- Scribble to erase: scribble back and forth over writing with the pen to take it away. Undo brings the writing back with the scribble on it, and undo again removes the scribble.

- Circle to explain: choose the sparkles tool or squeeze Apple Pencil Pro, circle anything on the page, and a card beside it explains it and answers your questions. The AI looks at other pages of the notebook by itself, searches the text of PDFs, calculates and draws diagrams. If you allow it, the AI reads your notebooks ahead of time in the background, so that it knows which page explains what, handwriting included. This is in testing and needs an access link to a [Lined backend](docs/backend.md).

## Planned features

- Handwritten notes, PDFs, pages and tabs, built for Apple Pencil.
- Pencil gestures for the AI without choosing a tool first, such as drawing a question mark beside a passage.
- An AI that knows what you are learning, opens the documents and pages where you should continue, and answers questions with a quick shortcut or by voice.

## Requirements

- An iPad with Apple Pencil.
- For the AI, access to a Lined backend. Everything else works without it and offline. Lined asks whether you want the AI, and without it nothing in the app offers it. Whether it may also work in the background is a choice of its own.

## Privacy

Your notebooks are stored on your iPad. When you ask the AI, pictures of what you circled, of its page and of other pages of that notebook the AI needs go through the backend, which stores none of them, to Claude by Anthropic, which may keep them for up to 30 days. If you let the AI work in the background, every page of all your notebooks goes the same way once, and again after you change it. Otherwise nothing is sent until you ask.

## Development

Lined is a native iPadOS app written in Swift. See [docs/development.md](docs/development.md) to build it.

## License

Lined is open source under the [MIT License](LICENSE).
