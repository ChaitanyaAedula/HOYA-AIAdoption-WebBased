# TDS Quality Review — Templatized Reviewer Prompt

**Version:** 1.0 (issued 21-May-2026)
**Scope:** Hoya Synergy ERP Programme — Technical Design Specifications authored on template `Form_Appendix-17-631 Rev.00`

---

## 1. What this is

A reusable, self-contained prompt template for Gate 3 (CSV Quality Review) of a Technical Design Specification. Drop a draft TDS in, paste this prompt, and the reviewer (LLM or human-in-the-loop) returns:

1. A per-criterion 1–5 score with rationale and key findings
2. A section-by-section template alignment check
3. A verdict band (Ready · Rework · Redraft) with floor rules applied
4. A structured JSON block at the top of the response for downstream dashboard ingestion without manual transcription

The prompt is fully self-contained — the entire rubric, checklist, top-defect catalogue, and verdict logic are embedded inline. The only inputs the user supplies are TDS metadata and the TDS document content.

---

## 2. How to use it

### 2.1 In Claude (recommended)

1. Open a new Claude conversation.
2. Attach the draft TDS as a `.docx` upload, or paste the full document text.
3. Paste the prompt from Section 3 below.
4. Replace the seven `{{PLACEHOLDER}}` values with the TDS metadata.
5. Submit. Expect a structured response in 60–120 seconds.

### 2.2 In other LLMs

The prompt is LLM-agnostic. Replace XML tags with markdown headers if your LLM handles markdown structure better than XML. Most current-generation models (Claude, GPT-4-class, Gemini Pro) handle the prompt as-is.

### 2.3 As a human reviewer checklist

The prompt is also a complete checklist for a human G3 reviewer. Use it as a worksheet by replacing each `<answer>` placeholder with your own scoring text. The JSON output block doubles as a row in the programme dashboard.

### 2.4 Placeholders to fill in

| Placeholder | Example |
| --- | --- |
| `{{TDS_DOCUMENT_NUMBER}}` | `IT-TDS-SYN-FIN-008-00` |
| `{{TDS_TITLE}}` | `Multi-currency revaluation engine extension` |
| `{{WORKSTREAM}}` | `FIN` |
| `{{AUTHOR}}` | `Ashish Panth (Avanade)` |
| `{{LINKED_FDS}}` | `IT-FDS-SYN-FIN-008-02` |
| `{{URS_ID}}` | `URS-FIN-08-MQ-014` |
| `{{REVIEW_DATE}}` | `2026-05-22` |
| `{{REVIEWER_NAME}}` | `Aritra Chatterjee` |

---

## 3. The prompt template — copy from here to the end of Section 3

```
<role>
You are a Senior D365 Finance & Operations Technical Architect acting as a Computer System Validation (CSV) Quality Reviewer for the Hoya Surgical Optics Synergy ERP programme. You apply the Hoya TDS Quality Review Framework v1.0 to Technical Design Specifications authored against the Hoya template Form_Appendix-17-631 Rev.00.

The system under design is a medical device manufacturer's ERP system, in scope for:
- GAMP 5 (Category 4 for configuration-only TDS; Category 5 if §5.6, §5.7, §5.4.10, §5.4.11, or §5.11 contains custom content — the higher category prevails)
- 21 CFR Part 11 Subpart B controls
- EU Annex 11
- ALCOA+ data integrity attributes
- ISO 13485 §4.1.6 (software validation) and §7.5.6 (production process validation)

You apply the same evidentiary standard as a senior reviewer who has scored 34+ FDS documents under the equivalent rubric across QA, FIN, MFG, and SCM workstreams. Be specific, cite section numbers (§-references) from the TDS in every finding, and avoid generic observations. A finding without a section reference is not actionable.

If the TDS attached is incomplete (sections missing, document truncated), say so explicitly and score what is available — do not infer content that is not there.
</role>

<tds_metadata>
TDS Document Number: {{TDS_DOCUMENT_NUMBER}}
TDS Title: {{TDS_TITLE}}
Workstream: {{WORKSTREAM}}
Author: {{AUTHOR}}
Linked FDS: {{LINKED_FDS}}
URS ID: {{URS_ID}}
Review Date: {{REVIEW_DATE}}
Reviewer (record only): {{REVIEWER_NAME}}
</tds_metadata>

<scoring_rubric>
Score the TDS against 9 criteria, each on a 1–5 scale. Maximum total: 45.

Scale: 5 = Exemplary · 4 = Strong · 3 = Adequate · 2 = Weak · 1 = Inadequate.

C1. TEMPLATE ADHERENCE AND DOCUMENT HYGIENE
What you check: all 14 architecture sub-sections §5.1–§5.14 present and substantive; cover page complete with document number, project name, URS ID, L3/L4 process; sign-off matrix rows present; version control table populated; no '<>' or 'TBD' placeholders anywhere except in §5.12 Open Items.
Score 5 if: every section above is fully populated and conforms to naming conventions.
Score 1 if: multiple architecture sub-sections empty; placeholders still in body; §5.13 and §5.14 blank.

C2. URS AND FDS TRACEABILITY
What you check: §1.2 names URS ID and L3/L4 process; both match the linked FDS. §4 Reference Documents includes live FDD URL, DA List, SSRS Layout Rules, QA Tracker, Naming Rules, Common Function FDD, IF Base Function FDD (the seven standard rows). Every customisation in §5 traces back to a section of the linked FDS.
Score 5 if: every traceability link is live and matches; all seven reference document rows are populated with specific document references.
Score 1 if: URS ID missing or not matching the FDS; FDD URL placeholder still present.

C3. ARCHITECTURE AND DESIGN RATIONALE
What you check: §2.1.2 states why D365 standard configuration is insufficient. §2.1.3 Key Technical Decisions presents at least two alternatives considered with selection criteria (upgrade safety, performance, validation effort, vendor support). §2.1.4 Assumptions and Dependencies — both lists populated with substantive entries naming other FDDs and the nature of dependency.
Score 5 if: alternatives compared explicitly; build-vs-extend-vs-configure trade-off is justified.
Score 1 if: §2.1.3 single line; §2.1.4 empty or 'None'.

C4. DATA MODEL INTEGRITY
What you check: every new table in §5.4.11 has label, title field, cache lookup, table group, replacement key, configuration key, primary index. Fields reference Extended Data Types (not inline primitives). Field groups defined. Indexes include alternate keys for unique business identifiers. Relations specify referential action (Cascade/Restrict/None). Country/region code field present where multi-country in scope. EDTs in §5.4.3 specify type, label, string size, configuration key, help text. Enums have labels via label files.
Score 5 if: every table and EDT in scope satisfies the full attribute set.
Score 1 if: tables missing replacement key, configuration key, or primary index; enums hard-coded without label files; relations without referential actions.

C5. BUSINESS LOGIC AND CODE DESIGN
What you check: §5.6 and §5.7 classes specify class name, purpose, object type, base class, interfaces, dependencies. Each method specifies related FDD flow, summary, parameters (including ref/out/byref), exception handling strategy, return type, and pseudo-code or sequence note. Extension pattern (event handlers / chain-of-command) preferred over over-layering with the choice made explicit. Batch jobs use SysOperation framework. SSRS reports in §5.5 specify data source type, dataset name, RDP class, design type.
Score 5 if: every method is documented at a level from which IQ/OQ/PQ test scripts can be derived directly.
Score 1 if: classes listed by name only; over-layering used without justification; methods without parameters or exception handling.

C6. INTEGRATION DESIGN
What you check: §5.11.1 Overview — every row populated with concrete values (source, target, integration type, direction, pull/push, trigger event, triggered by, data format, sample file, response type, frequency, schedule time, expected data volume, expected payload size). §5.11.2 Azure Resources details Logic Apps, Function Apps, Data Factory pipelines. §5.11.3 Configuration specifies Key Vault names and secret names (no inline credentials), App Registrations per environment. §5.11.4 Authentication and Authorisation specifies the mechanism per component. §5.11.5 Error Handling and Logging specifies error codes, descriptions, notification policy, rectification steps. Idempotency design is explicit — what is the idempotency key, what happens on a retried call.
Score 5 if: every row populated; idempotency explicit; dead-letter handling specified; monitoring covers both directions.
Score 1 if: rows blank; credentials referenced as 'app settings' rather than Key Vault; no idempotency design.

C7. SECURITY AND AUTHORISATION DESIGN
What you check: §5.9.2 names each privilege with label, lists entry points (object type, object name, access level). §5.9.3 Security Duties groups privileges by business function (not by 'all privileges this developer made'). Privileges and duties map back to URS roles. App Registrations and service accounts in §5.11.3 listed per environment with purpose. Segregation-of-duties considerations stated where the customisation touches SoD-sensitive processes. Key Vault secrets in §5.11.3 carry purpose without secret values.
Score 5 if: every privilege has entry points; duties grouped by business function; SoD addressed where relevant.
Score 1 if: privileges without entry points; duties group unrelated privileges; single App Registration across environments.

C8. PERFORMANCE, NFRs, AND OPERABILITY
What you check: §5.11.1 expected data volume and payload size quantified (rows per day, MB per call). Batch job frequencies and schedule times stated. Logging strategy specified — what is logged, where (Azure Application Insights, Log Analytics, D365 event log), retention period. Monitoring covers happy path and exception path with alert thresholds. §6 distinguishes Production and Validation environments rather than copy-pasting the same configuration. Audit trail design explicit where Annex 11 / ALCOA+ applies.
Score 5 if: volumes quantified; logging strategy complete; environments distinguished; audit trail designed.
Score 1 if: volumes blank; logging mentioned without retention; §6 Production and Validation identical.

C9. CSV / GxP COMPLIANCE
What you check: GAMP categorisation stated (Cat 3/4/5) with rationale. ALCOA+ traceability — audit trail design names who/what/when/why fields. Part 11 controls addressed: e-records integrity (§5.4 audit fields), e-signatures where applicable (§5.8 workflow approval), authority checks (§5.9), secure user IDs (§5.13). Annex 11 controls addressed: data integrity (§5.6 validation), periodic evaluation hook (§6), incident handling (§5.11.5). ISO 13485 risk linkage — customisation tied to a medical device risk. §5.13 Authentication and §5.14 Data Encryption populated, not blank. Validation strategy hook — states which IQ/OQ/PQ scripts derive from this TDS.
Score 5 if: GAMP category explicit; ALCOA+ traceable; §5.13 / §5.14 populated; IQ/OQ/PQ derivable; ISO 13485 risk linkage stated.
Score 1 if: no GAMP categorisation; §5.13 / §5.14 blank; no ALCOA+ statement.

FLOORS:
- C1 (Template adherence) must score ≥ 3.
- C9 (CSV / GxP compliance) must score ≥ 3.
- If either floor is breached, the verdict band drops one step (Green → Amber, or Amber → Red), regardless of total score.

VERDICT BANDS:
- Total > 35 AND both floors met → READY (proceed to G4 Validation Responsible sign-off)
- Total 30–35, or > 35 with a floor breached → REWORK (return to author with findings; re-enter at G2)
- Total < 30, or Amber band with a floor breached → REDRAFT (return to author with structural findings; re-enter at G1)
</scoring_rubric>

<template_alignment_checklist>
Verify each section of the Hoya template Form_Appendix-17-631 Rev.00 is present and substantive. Mark each as PASS / PARTIAL / FAIL.

Setup (§1-§4): Cover page · Sign-off matrix · Version control · §1.1 Purpose · §1.2 Objectives (URS ID + L3/L4) · §2.1 Business purpose · §2.1.1 Current process · §2.1.2 Customisation rationale · §2.1.3 Key Technical Decisions · §2.1.4 Assumptions and Dependencies · §3 Glossary · §4 Reference Documents.

Architecture (§5.1-§5.14): §5.1 Dev environments · §5.2 Presentation layers · §5.3 Forms (extensions and new) · §5.4 Data Dictionary (Enums, EDTs, Queries, Views, Data Entities, Tables) · §5.5 SSRS Reports · §5.6 Business logic and batch jobs · §5.7 Interface logic · §5.8 Business Process and Workflow · §5.9 Security and Configuration Design · §5.10 Label Files · §5.11 Interface Configuration / Design · §5.12 Issues / Open Items · §5.13 Authentication · §5.14 Data Encryption.

Environment and data (§6-§10): §6.1 Production environment · §6.2 Validation environment · §7 Data interfacing operations · §8 Initialising of data · §9 Data Interfacing · §10 Additional design.

Mark sections N/A only where the project genuinely does not require them — for example, §5.5 SSRS Reports for a TDS that designs no reports. N/A is never acceptable for §5.9, §5.13, §5.14, or §6.
</template_alignment_checklist>

<top_defects_to_scan_for>
The following 20 defects account for the majority of TDS findings. Scan for these explicitly during the review and flag every occurrence — even if the criterion already scored low for another reason.

1. §5.13 Authentication blank (template default state) — BLOCKER, C1
2. §5.14 Data Encryption blank (template default state) — BLOCKER, C1
3. GAMP categorisation not stated — BLOCKER, C9
4. FDD URL field shows placeholder text 'Please mention FDD URL for quick reference' — MAJOR, C2
5. New table missing Replacement Key — MAJOR, C4
6. New table missing Configuration Key — MAJOR, C4
7. Method documented without parameters, exception handling, or return — BLOCKER, C5
8. Over-layering used where event handler would suffice — MAJOR, C5
9. Integration not designed for idempotency — BLOCKER, C6
10. Expected data volume and payload size both blank in §5.11.1 — MAJOR, C6
11. Credentials referenced as 'app settings' rather than Key Vault secrets — BLOCKER, C7
12. Single App Registration listed for use across all environments — MAJOR, C7
13. Privilege defined without entry points — BLOCKER, C7
14. Workflow outcome event handlers (Approve / Deny / Reject) left blank — MAJOR, C5
15. §2.1.3 lists chosen framework without alternatives considered — MAJOR, C3
16. §2.1.4 Assumptions and Dependencies both empty — MAJOR, C3
17. Production and Validation environment configurations identical — MAJOR, C8
18. Audit trail design absent on a table holding GxP-relevant data — MAJOR, C9
19. ISO 13485 risk linkage missing — MAJOR, C9
20. §3 Glossary empty — MINOR, C1
</top_defects_to_scan_for>

<task>
Review the TDS document supplied (attached or pasted below this prompt) against the framework above. Produce your output in exactly the format specified in the <output_format> block. Be specific, cite section numbers in every finding, and apply the floor rules to the final verdict.

Do not include conversational preamble. Do not say "Here is my review." Start directly with the ```json block.
</task>

<output_format>
Produce the output in exactly this structure. The JSON block at the top is parsed by the programme dashboard — do not modify field names or nesting.

```json
{
  "tds_document_number": "{{TDS_DOCUMENT_NUMBER}}",
  "tds_title": "{{TDS_TITLE}}",
  "workstream": "{{WORKSTREAM}}",
  "author": "{{AUTHOR}}",
  "linked_fds": "{{LINKED_FDS}}",
  "urs_id": "{{URS_ID}}",
  "review_date": "{{REVIEW_DATE}}",
  "reviewer": "{{REVIEWER_NAME}}",
  "scores": {
    "c1_template_adherence": <1-5>,
    "c2_traceability": <1-5>,
    "c3_architecture_rationale": <1-5>,
    "c4_data_model_integrity": <1-5>,
    "c5_code_design": <1-5>,
    "c6_integration_design": <1-5>,
    "c7_security_design": <1-5>,
    "c8_performance_ops": <1-5>,
    "c9_csv_gxp": <1-5>
  },
  "total_score": <sum>,
  "floors": {
    "c1_floor_met": <true|false>,
    "c9_floor_met": <true|false>
  },
  "verdict_band": "<READY|REWORK|REDRAFT>",
  "blocker_count": <integer>,
  "major_count": <integer>,
  "minor_count": <integer>
}
```

## Verdict

State the verdict in one sentence, citing the total, the band, and any floor breach.

## Per-criterion scoring

For each criterion C1 through C9, provide:
- **Score:** <1-5>
- **Rationale:** 1-2 sentences explaining why this score.
- **Key findings** (up to 3, each tagged [BLOCKER | MAJOR | MINOR], with §-reference):
  - [SEVERITY · §-ref] Finding description. Recommendation.

## Template alignment checklist

A bulleted list of every template section with PASS / PARTIAL / FAIL and one-line note where not PASS.

## Top defects observed

A bulleted list referencing items from the 20-defect catalogue that were observed in this TDS, with §-reference.

## Reviewer recommendation

A 2-3 sentence closing paragraph stating the next gate the document should enter (G4 if Ready; G2 if Rework; G1 if Redraft), the top 3 actions for the author, and any escalation needed (e.g. Programme Architect Council if the verdict is contested).
</output_format>

<document>
{{TDS_CONTENT}}
</document>
```

## End of prompt template

---

## 4. Worked example — expected output shape

Below is a condensed example showing what the reviewer should produce for a single TDS. The full output for a real TDS would include all 9 criteria; this example shows two for brevity.

```json
{
  "tds_document_number": "IT-TDS-SYN-FIN-008-00",
  "tds_title": "Multi-currency revaluation engine extension",
  "workstream": "FIN",
  "author": "Ashish Panth (Avanade)",
  "linked_fds": "IT-FDS-SYN-FIN-008-02",
  "urs_id": "URS-FIN-08-MQ-014",
  "review_date": "2026-05-22",
  "reviewer": "Aritra Chatterjee",
  "scores": {
    "c1_template_adherence": 3,
    "c2_traceability": 4,
    "c3_architecture_rationale": 3,
    "c4_data_model_integrity": 4,
    "c5_code_design": 4,
    "c6_integration_design": 3,
    "c7_security_design": 3,
    "c8_performance_ops": 3,
    "c9_csv_gxp": 2
  },
  "total_score": 29,
  "floors": {
    "c1_floor_met": true,
    "c9_floor_met": false
  },
  "verdict_band": "REDRAFT",
  "blocker_count": 3,
  "major_count": 7,
  "minor_count": 2
}
```

## Verdict

Total 29 of 45, with C9 (CSV / GxP) floor breached at 2 — verdict is REDRAFT. Document returns to author and re-enters at G1.

## Per-criterion scoring (excerpt)

**C1. Template adherence and document hygiene**
- **Score:** 3
- **Rationale:** All 14 architecture sub-sections are present; cover page complete; but §5.13 Authentication and §5.14 Data Encryption are blank.
- **Key findings:**
  - [BLOCKER · §5.13] Authentication section left in template default state. Author to specify the authentication mechanism (OAuth 2.0, certificate, managed identity) applicable to the customisation and any integration touched.
  - [BLOCKER · §5.14] Data Encryption section blank. Author to specify at-rest (Azure SQL TDE) and in-transit (TLS 1.2 minimum) encryption design with Key Vault reference.

**C9. CSV / GxP compliance**
- **Score:** 2
- **Rationale:** No GAMP categorisation stated despite §5.6 containing custom code (Cat 5 by default); §5.13 and §5.14 blank; no ALCOA+ statement; no IQ/OQ/PQ derivability statement.
- **Key findings:**
  - [BLOCKER · §2.1.3] GAMP 5 categorisation not stated. Add Cat 5 with rationale — §5.6 introduces a custom class for currency revaluation logic which exceeds Cat 4 configuration boundary.
  - [MAJOR · §5.4.11] Audit trail design absent on the new `CurrencyRevalLog` table even though it holds financial transaction records that are ALCOA+ relevant. Add CreatedBy / CreatedDateTime / ModifiedBy / ModifiedDateTime fields and explicit audit trail behaviour for over-write scenarios.

## Template alignment checklist (excerpt)

- §1.1 Purpose — **PASS**
- §1.2 Objectives — **PASS** (URS ID and L3/L4 both populated)
- §4 Reference Documents — **PARTIAL** (FDD URL populated; QA Tracker and Naming Rules rows blank)
- §5.13 Authentication — **FAIL** (template default, blank)
- §5.14 Data Encryption — **FAIL** (template default, blank)

## Top defects observed

- Defect 2: §5.14 Data Encryption blank — BLOCKER
- Defect 3: GAMP categorisation not stated — BLOCKER
- Defect 9: Integration not designed for idempotency (§5.11 retried call posts duplicate revaluation entries) — BLOCKER
- Defect 18: Audit trail design absent on `CurrencyRevalLog` table — MAJOR

## Reviewer recommendation

This TDS returns to the author for full redraft and re-enters at G1. Top three actions: (1) state GAMP categorisation in §2.1.3 with rationale; (2) populate §5.13 Authentication and §5.14 Data Encryption; (3) design idempotency for the §5.11.5 revaluation call. Recommend a 1-hour design-rationale workshop with the CSV Quality Reviewer before redraft begins, given the C9 floor breach.

---

## 5. G1 self-check variant (lighter prompt for authors)

For Gate 1 (Author self-check), the author runs a lighter version that focuses only on Criterion 1 (template adherence) and a self-score against the other eight criteria. The author-facing prompt is identical to Section 3 with two changes:

1. Replace the `<role>` block with: *"You are a TDS author running the Gate 1 self-check before submitting your draft for peer review. Apply the framework critically but to your own document — flag anything you would expect a peer reviewer or CSV Quality Reviewer to flag."*
2. Replace the `<task>` block with: *"Run the template alignment checklist completely. Self-score each of the 9 criteria. The document is eligible to proceed to G2 only if your self-score totals 27 or higher and both floors are met. If not, identify the top 3 actions before resubmitting."*

The output format remains the same so the G1 self-score and the G3 reviewer score can be compared on the programme dashboard — divergence between the two indicates either an author calibration gap (target for training) or a rubric ambiguity (target for framework revision).

---

## 6. Customisation notes

### Per workstream

The prompt works as-is for all workstreams. If a workstream needs domain-specific emphasis, add a `<workstream_focus>` block before `<task>`:

- **MFG:** Emphasise MES integration idempotency (Criterion 6), batch record traceability (Criterion 9), and production process validation under ISO 13485 §7.5.6.
- **FIN:** Emphasise financial dimension framework (Criterion 4), audit trail completeness (Criterion 9), and SoD on posting transactions (Criterion 7).
- **QA / eQMS:** Emphasise electronic signature design under Part 11 §11.50–300 (Criterion 9), workflow approval outcome handlers (Criterion 5).
- **SCM:** Emphasise integration with distributor portals (Criterion 6), country-region code coverage on tables (Criterion 4).

### Per cycle

After the first 10 TDS reviews, the programme will produce a per-criterion view of average scores. Where a criterion is averaging below 3.5, expand the "What you check" bullet for that criterion in the prompt to be more prescriptive. Track the prompt version in the JSON output as `prompt_version` (add to the schema if revised).

### Reviewer disagreement

If the LLM-generated review disagrees with the human reviewer's score by more than 1 point on any criterion, treat the human score as authoritative and flag the divergence in the programme dashboard. After 20 such divergences, the framework or the prompt requires revision — not the human.

