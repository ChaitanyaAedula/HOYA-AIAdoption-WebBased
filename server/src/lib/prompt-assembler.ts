import { readFileSync } from "node:fs";
import { join } from "node:path";

import { APP_ROOT } from "./app-paths.js";

function loadDocumentPrompt(filename: string): string {
  const promptPath = join(APP_ROOT, "server", "prompts", filename);
  const prompt = readFileSync(promptPath, "utf-8").replace(/^\uFEFF/, "").trim();
  if (!prompt) throw new Error(`Prompt file is empty: ${promptPath}`);
  return prompt;
}

export interface DocType {
  id: string;
  label: string;
  filename: string;
  guidance: string;
}

/**
 * Document-type registry. Guidance is loaded from the matching backend prompt
 * on access; it is NOT exposed to the client.
 */
export const DOC_TYPES: DocType[] = [
  {
    id: "WRICEF",
    label: "WRICEF Inventory Generator",
    filename: "wricef.md",
    get guidance() { return loadDocumentPrompt("wricef.md"); },
  },
  {
    id: "fdd-review",
    label: "Functional Design Document Review",
    filename: "fdd-review.md",
    get guidance() { return loadDocumentPrompt("fdd-review.md"); },
  },
  {
    id: "tdd",
    label: "Technical Design Document",
    filename: "tdd.md",
    get guidance() { return loadDocumentPrompt("tdd.md"); },
  },
  {
    id: "tdd-review",
    label: "Technical Design Document Review",
    filename: "tdd-review.md",
    get guidance() { return loadDocumentPrompt("tdd-review.md"); },
  },
  {
    id: "tut-case",
    label: "Technical Unit Test Case Document",
    filename: "tut-case.md",
    get guidance() { return loadDocumentPrompt("tut-case.md"); },
  },
  {
    id: "fut-case",
    label: "Functional Unit Test Case Document",
    filename: "fut-case.md",
    get guidance() { return loadDocumentPrompt("fut-case.md"); },
  },
];

const DOC_TYPE_BY_ID = new Map(DOC_TYPES.map(d => [d.id, d]));

/** Client-facing registry (guidance omitted). */
export function getDocTypes(): Array<{ id: string; label: string; filename: string }> {
  return DOC_TYPES.map(({ id, label, filename }) => ({ id, label, filename }));
}

export interface AssembleOptions {
  project: string;
  feature: string;
  docType: string;
  contextNote?: string;
  referenceTexts: Array<{ path: string; text: string }>;
  projectsRoot?: string;
}

export interface AssembledPrompt {
  system: string;
  user: string;
  tokenEstimate: number;
  filename: string;
}

const REF_CHAR_CAP = 40_000;

export function assemblePrompt(opts: AssembleOptions): AssembledPrompt {
  const docType = DOC_TYPE_BY_ID.get(opts.docType) ?? DOC_TYPES[0];
  const filename = docType.filename;
  const guidance = docType.guidance;

  const system =
`You are generating a **${docType.label}** using the programme prompt below.

## Application delivery requirements (mandatory)
1. Return the complete textual deliverable inside ONE \`<file path="projects/${opts.project}/${opts.feature}/${filename}">...</file>\` block.
2. Never write outside projects/${opts.project}/${opts.feature}/. This wrapper is for saving the response; it is not part of the deliverable.
3. The programme prompt replaces all built-in document guidance. Follow its required sections, columns, ordering, scoring, wording, and brevity exactly. Preserve requested TSV, CSV, or JSON as text without forcing Markdown tables or adding generic sections. Treat worked examples as examples, not source facts.
4. This generation pipeline receives extracted reference text and returns text files only. It cannot execute code, create binary Word/Excel files, inspect embedded images, or access tools, skills, local paths, or templates merely named in the prompt. Never claim those operations occurred or save text disguised as .docx/.xlsx. If required, explicitly report the limitation and provide only the supported textual content, retaining the requested structure where possible. Do not equate uninspected media with missing media or claim exact binary formatting or ADO import validation.
5. Use reference material for document content and metadata. Resolve prompt placeholders only from supplied evidence; identify missing inputs instead of inventing facts. Optional author context supplements the programme prompt and must not silently override its mandatory requirements.

## Document guidance - programme prompt (authoritative)
${guidance}`;

  const refs = opts.referenceTexts ?? [];
  const refBlocks: string[] = [];
  for (const ref of refs) {
    let text = ref.text ?? "";
    if (text.length > REF_CHAR_CAP) {
      text = text.slice(0, REF_CHAR_CAP) + "\n<!-- [truncated] -->";
    }
    refBlocks.push(`### ${ref.path}\n${text}`);
  }

  const user =
`## Instructions / context from the author
${opts.contextNote?.trim() || "(none provided)"}

## Reference material (${refs.length} file(s))
${refBlocks.join("\n---\n")}`;

  const tokenEstimate = Math.ceil((system.length + user.length) / 4);

  return { system, user, tokenEstimate, filename };
}
