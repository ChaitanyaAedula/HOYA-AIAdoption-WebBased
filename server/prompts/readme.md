# Backend Document Prompts

Place programme prompts in this folder using the exact names below. Prompt files
are read on every generation; no rebuild is required after editing their content.

| Document Type | Prompt File |
| --- | --- |
| WRICEF Inventory Generator | wricef.md |
| Functional Design Document Review | fdd-review.md |
| Technical Design Document | tdd.md |
| Technical Design Document Review | tdd-review.md |
| Technical Unit Test Case Document | tut-case.md |
| Functional Unit Test Case Document | fut-case.md |

Use UTF-8 Markdown files with one `.md` extension, not `.md.md`. All prompt file names are
lowercase; keep them lowercase (including `wricef.md`) for compatibility with case-sensitive deployments.
The documents the tool generates from them are saved with PascalCase names (for example `Wricef.md`, `TddReview.md`).

## Precedence

- Each document type's `guidance` directly loads its matching prompt file.
- Sections, table columns, ordering, scoring, output style, and naming instructions
  come from that prompt, subject to the application delivery constraints below.
- Missing, empty, or unreadable files fail generation; there is no built-in
  guidance fallback.
- The frontend has no Context window and sends no author context. Reference uploads
  supply source documents, metadata, examples, and design content, not global templates.

## Current Output Limits

The generation pipeline supplies extracted reference text to the model and saves
text returned in `<file>` blocks to the document type's existing `.md` filename.
It does not execute build scripts or generate native `.docx`/`.xlsx` deliverables.
Requested TSV, CSV, and JSON can be preserved as text inside that saved file.

The supplied prompts are retained verbatim, but requests for binary filenames,
Word page layout, Excel formulas or dropdowns, exact template preservation,
embedded-image inspection, and direct ADO import cannot be fulfilled or verified
by prompt loading alone. Generation must disclose unavailable operations rather
than claim they occurred or disguise text as a Word/Excel file.

Local skill paths and tools mentioned in these prompts are not automatically
available to the model. Prompt placeholders must be resolved from supplied source
material; missing inputs must be identified, not invented.

For exact Word/Excel deliverables, add dedicated backend renderers and validators,
supply the required house templates, and provide image-aware source extraction.
Do not treat model output as validated or ADO-importable without those checks.