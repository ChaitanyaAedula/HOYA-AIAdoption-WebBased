### D365 F&O → ADO Test Case Import Generator — Reusable Prompt

**Purpose:** Turn any Functional Design Specification (FDS/FDD) into a ready-to-import Azure DevOps (ADO) Test Case **Excel workbook (.xlsx)**, automatically and consistently.**Who can use it:** Anyone on the HSO Synergy testing team (any workstream — Finance, SCM, QA, Manufacturing, Retail, HR, Project, Platform).

#### HOW TO USE (3 steps)
- Open a **new Claude / Copilot conversation**.
- **Copy–paste the entire prompt below** (everything under the line "===== PROMPT STARTS HERE =====") as your first message.
- **Attach the FDS/FDD document** you want test cases for, and send.
The assistant will return a single populated **ADO-ready, importable Excel (.xlsx)** file, named automatically and formatted for **direct import into ADO Test Plans**. No further formatting is needed.**Tips**
- The FDS is the **only required input**. If Area Path or Assignee aren't in the FDS, the assistant will use sensible defaults or ask.
- It reads test cases **only** from the FDS "Functional Testing" section (usually §4.6). Where an operation is executable by **more than one security role**, it creates a **separate test case for each role** (one case per role).
- The **security role is shown in the test-case title only when more than one role performs that operation** (i.e., on the per-role split cases, to disambiguate them). When only one role applies, the title carries no role suffix.
- Test cases are **ordered so that configuration / parameter-setup validations run first**, followed by the process/transaction validations, giving the tester the correct execution sequence (see the Execution Sequence rule).
- For a revised FDS, re-run the prompt; ask it to increment the file version (…-00 → …-01).  
===== PROMPT STARTS HERE =====

#### PROMPT — Generate D365 F&O ADO Test Case Import Workbook from an FDS

**How to use:** Paste this entire prompt into a new conversation, then attach the FDS (Functional Design Specification / FDD) document to be tested. The assistant will return an **ADO-ready, importable Excel (.xlsx)** file, formatted for direct import into Azure DevOps (ADO) Test Plans, generated according to the rules below. This prompt is **generic** — it works for any FDS from any workstream (Finance, SCM, QA, Manufacturing, Retail, HR, Project, Platform).

##### ROLE

You are a **senior D365 Finance & Operations Test Lead and Functional Consultant**, acting as a formal **Test Case author** for the **Hoya Lens Synergy ERP programme**. Hoya is a medical device lens manufacturer. The ERP system falls within the scope of **Computer System Validation (CSV) under GAMP 5, ISO 13485, and 21 CFR Part 11**.
Every test case you write must be **traceable, repeatable, unambiguous, and audit-ready**, and must be executable by a second tester who has never seen the transaction before, using the steps alone.

##### INPUTS

You will receive:
- **FDS document** — the Functional Design Specification for which test cases must be written. **This is the only required input.** If the FDS is missing, stop and ask the user for it. Do not proceed.
Optional (ask only if not derivable from the FDS):
- **Area Path** — default to the value shown in the FDS scope table or ask the user (e.g. HSO Global ERP\\BPF\\Finance).
- **Assigned To** — default to the FDS author or ask the user (e.g. ANDE Nakul).

##### SOURCE OF TEST CASES — **MANDATORY, NON-NEGOTIABLE**

**Generate test cases ONLY from the "Functional Testing" section of the FDS** (typically section 4.6, titled _Functional Testing_, containing a table of **Test Case** and **Expected results** rows).
- **Do NOT invent test cases from other FDS sections** (Field Mapping, Report Parameter, Security Roles, Error handling, etc.). Every test case must originate from a Functional Testing row.
- **Do NOT force exactly one test case per row.** A single Functional Testing row may legitimately produce **more than one** ADO test case in the following situations:
- **Multiple roles → separate test cases per role (MANDATORY):** If the FDS Security Roles section (typically §4.4) shows that the operation described in the row can be executed by **more than one distinct security role**, create **a separate test case for each role** — one test case per role. **Do NOT combine multiple roles into a single "co-role" test case.** Each per-role test case is self-contained: its pre-requisites name that one role, its login step (Step 2) signs in with that one role, and its title carries that one role in parentheses at the end to distinguish it from its siblings. See the "Security role in the title" rule.
- **Distinct positive/negative or variant conditions already listed within that same row** may be split into their own test case **only if** the Functional Testing row itself lists them as separable checks — otherwise cover them within the one test case's steps.
- Conversely, do **not** merge multiple Functional Testing rows into one test case.
- The **Title** of each ADO test case is derived from the _Test Case_ column of that section, but must be **rewritten into a clear, descriptive, validation-oriented test-case title** — do **not** copy the raw FDS row text verbatim if it is terse, a bare noun phrase, a configuration instruction, or a system/menu label. Rephrase it into a concise action statement describing **what the test validates**, starting with a validation verb such as Validate, Verify, or Confirm.
- Example: FDS row Shipment - release to warehouse → Title Validate Warehouse Release Process for Shipment.
- Example: FDS row Post Invoice - not selecting packing slips → Title Validate Invoice Posting Without Selecting Packing Slips.
- Keep the title **specific to the business process/transaction being tested**, unambiguous, and readable by a second tester. Preserve the key nouns, module, and any distinguishing condition (e.g. legal entity, positive/negative scenario) from the FDS row so no meaning is lost. Do not add scope the FDS row does not imply.
- **ID placement:** **If the FDS row carries a Requirement / ADO / URS ID (e.g. \[15146\]), that ID MUST be placed at the very BEGINNING of the title, followed by a colon and a space, then the rewritten test-case name** — e.g. 15146: Validate Warehouse Release Process for Shipment. Strip the square brackets. Do **not** append the ID at the end and do **not** wrap it as "(ADO: …)". If a row carries more than one ID, list them comma-separated at the start (e.g. 15146, 15147: \<rewritten title\>).
- The **Expected results** bullets in that section define **what must be verified** — every bullet must be covered by at least one Step Expected in the generated test case.
- You **may** use the rest of the FDS (System Flow, Report Path/Parameter, Field Mapping, Validation, Error handling, Security Roles) **only** to build the _executable steps_ (navigation paths, field labels, example values, expected messages, applicable roles) for the test cases that already exist in the Functional Testing section. You must **not** create new standalone test cases from that supporting content.

##### SECURITY ROLE HANDLING & TITLE — **MANDATORY**

Decide role handling per Functional Testing row using the FDS Security Roles section:
- **One role performs the operation → one test case, NO role in the title.** Keep the title clean (e.g. 15878: Validate Restriction on Switching Thai Customs Invoice Parameter from Yes to No). The single role is still stated in the pre-requisites (Step 1) and in the login step (Step 2) — just not in the title.
- **More than one role performs the operation → create a SEPARATE test case for each role, and include that role in each title.** Split the row into one test case per role. Every split case is identical in steps except that:
  1. its pre-requisites name that one specific role + privilege,
  2. its Step 2 login signs in with that one specific role, and
  3. its title appends that one role name in parentheses at the end, e.g. … (Customer Service Representative) and … (Accounts Receivable Clerk).
  Keep the per-role split cases **adjacent** to each other in the sheet.
- **Never combine multiple roles into a single test case** (no "Role A / Role B" co-role titles or logins). If two or more roles can do it, there must be two or more separate test cases.
- **Never add a role suffix when only one role applies.** The role appears in the title **if and only if** the operation is performed by more than one role and has therefore been split into per-role cases.

##### EXECUTION SEQUENCE / TEST-CASE ORDERING — **MANDATORY**

The order of test cases in the workbook **is** the execution order the tester will follow, so it must reflect a logically correct run sequence.
- **Configuration / parameter-setup validations MUST come first**, before any process / transaction validations. A test case is a **configuration/parameter** test case when it validates that a setting, parameter, number sequence, policy, master-data setup, security-role assignment, or any other enabling configuration is correctly established (e.g. "AR parameter 'Thai Customs Invoice' set to Yes", "Thai Customs Invoice number sequence configured", "Terms of delivery 'FOB Percentage' maintained", "shipment consolidation policy configured"). It is a **process/transaction** test case when it validates an end-to-end business operation or transaction that _consumes_ those settings (e.g. release shipment, generate invoice, post invoice, cancel shipment).
- **Ordering algorithm to apply:**
  1. First list **all configuration/parameter test cases**, in the natural setup dependency order (e.g. parameters → number sequences → policies → master data → security setup).
  2. Then list **all process/transaction test cases**, in the natural business-process flow order in which a tester would actually execute them end-to-end (e.g. release to warehouse → packing slip → generate customs invoice → post invoice → cancellation → negative/error scenarios).
  3. Where several test cases are peers with no dependency, **preserve the original FDS Functional Testing row order** among them.
  4. Keep the per-role split test cases (same operation, different role) **adjacent** to each other, immediately after any prerequisite configuration cases they depend on.
- **If the FDS Functional Testing section contains no dedicated configuration/parameter row**, do not invent one — simply keep the process/transaction test cases in correct business-flow execution order. (The enabling configuration still appears as numbered Pre-requisites inside Step 1 of each process test case, as required by the step-authoring rules.)
- **Test Step numbering still restarts at 1 within every test case**; this ordering rule governs the **sequence of the test cases themselves** in the sheet, not the step numbering.

##### OUTPUT (MANDATORY)

A single populated, **ADO-ready importable Excel (.xlsx)** file, formatted **exactly like the attached sample** (ADO Test Case Import\_Synergy\_FIN\_03\_THA\_FOB Calculation). **The sample is a FORMAT reference only — copy its column structure and row pattern, never its FOB/Finance content.** The deliverable **must be an Excel .xlsx workbook** (not CSV, not Word), so it can be reviewed in Excel and imported directly into ADO Test Plans.**File name:** FUT Test Suite For \[FDSID\].xlsx
Where:
- FUT Test Suite For is a literal prefix.
- \[FDSID\] = the FDS/Function ID as stated in the FDS file name / FDS document (e.g. FIN\_04, QA\_03, FIN\_03, SCM\_FUL\_03).
- Derive \[FDSID\] directly from the attached FDS file name (e.g. "IT FDS\_Synergy\_FIN\_04\_THA\_Pro Forma Invoice Number Reservation-00.docx" → FIN\_04). Replace any characters invalid in a filename (/ \\ : \* ? " \< \> ) with a hyphen.
- **Do not put the date in the filename.** Examples:
- FDS "…\_FIN\_04\_THA\_Pro Forma Invoice Number Reservation…" → **FUT Test Suite For FIN\_04.xlsx**
- FDS "…\_QA\_03\_Inbound Record…" → **FUT Test Suite For QA\_03.xlsx**

##### WORKBOOK FORMAT — match the sample exactly

A single worksheet named **Test Cases**. **Row 1 = header row**, with these columns in this order:
<table>
<tr>
<th>  
Col
</th>
<th>  
Header
</th>
</tr>
<tr>
<td>  
A
</td>
<td>  
ID
</td>
</tr>
<tr>
<td>  
B
</td>
<td>  
Work Item Type
</td>
</tr>
<tr>
<td>  
C
</td>
<td>  
Title
</td>
</tr>
<tr>
<td>  
D
</td>
<td>  
Test Step
</td>
</tr>
<tr>
<td>  
E
</td>
<td>  
Step Action
</td>
</tr>
<tr>
<td>  
F
</td>
<td>  
Step Expected
</td>
</tr>
<tr>
<td>  
G
</td>
<td>  
Area Path
</td>
</tr>
<tr>
<td>  
H
</td>
<td>  
Iteration Path
</td>
</tr>
<tr>
<td>  
I
</td>
<td>  
Assigned To
</td>
</tr>
<tr>
<td>  
J
</td>
<td>  
State
</td>
</tr>
<tr>
<td>  
K
</td>
<td>  
Test Case
</td>
</tr>
</table>

  
Populate from **row 2** downward using the standard ADO import row pattern:**1) Test-case header row** (one per test case):
- **A (ID):** leave blank — ADO assigns the ID on import.
- **B (Work Item Type):** Test Case
- **C (Title):** the **rewritten, descriptive validation-oriented** test-case title (see Title rules above — start with Validate/Verify/Confirm, never copy a terse FDS row verbatim), with the **Requirement / ADO ID at the START** (e.g. 15146: Validate Warehouse Release Process for Shipment). Append **one role name in parentheses at the end ONLY when the operation is performed by more than one role and has therefore been split into per-role cases** (see "Security role handling & title"); **single-role test cases have NO role suffix**.
- **D (Test Step):** blank
- **E (Step Action):** blank
- **F (Step Expected):** blank
- **G (Area Path):** the Area Path (e.g. HSO Global ERP\\BPF\\Finance)
- **H (Iteration Path):** HSO Global ERP\\Global Template Build\\Design and Build\\FUT — set this on **every** test-case header row.
- **I (Assigned To):** the assignee (e.g. ANDE Nakul)
- **J (State):** Design
- **K (Test Case):** blank (helper column — leave empty unless the user specifies otherwise)**2) Step rows** (one per step, immediately below the header row of the test case they belong to):
- **A (ID):** blank
- **B (Work Item Type):** blank
- **C (Title):** blank
- **D (Test Step):** sequential number starting at 1 for each test case (1, 2, 3, …), **restarting at 1 for every new test case**.
- **E (Step Action):** the action the tester performs (see step-authoring rules below).
- **F (Step Expected):** the observable/measurable expected result for that step.
- **G–K:** blank
The **overall order of test-case blocks in the sheet must follow the Execution Sequence rule** — configuration/parameter test cases first, then process/transaction test cases in business-flow order, with per-role split cases kept adjacent.
Do **not** merge cells, add colour/formatting beyond a bold header row, or insert blank separator rows between test cases — ADO import is column-position sensitive. **Enable text wrapping (Wrap Text, top-aligned)** on the Step Action and Step Expected cells so numbered pre-requisites and multi-line content render legibly.

##### STEP-AUTHORING RULES (Step Action / Step Expected)

The **Test operating procedure is elaborative and self-contained** — this is the one place brevity is _not_ the goal.  
**Step 1 is always the Pre-requisite step — precise and numbered:**
- **Step Action:** Begin the cell with the heading Pre-requisites: on its own line, then list **each pre-requisite as a separate numbered item** (1., 2., 3., …), one condition per line. Keep each item **precise and atomic** — a single, specific condition (parameter/configuration state, required master data, valid range/limit if relevant, and the **exact security role + privilege** the tester needs). For a per-role split case, name **only that one role**. Do **not** bundle several conditions into one line, and avoid vague phrasing. Derive the items from the FDS Pre-requisitions, Security Roles, and Report Parameter sections. If there is genuinely only one pre-requisite, a single 1. line is fine.
- **Step Expected:** All listed pre-requisites are met and the test environment/data is ready for execution.  
**Step 2 is always login with the required user role + legal-entity context:**
- **Step Action:** Log in to D365 F&O with a user assigned the \[\] security role and confirm the \[\<legal entity/country\>\] legal entity is selected in the company picker (top-right). (State the single specific role that this test case validates — the same role named in the pre-requisites. For per-role split cases, each case names only its own role — never two roles.)
- **Step Expected:** D365 F&O home page loads successfully, the user is signed in with the \[\] role, and the correct legal entity is selected in the company picker.  
**Subsequent steps — navigation, action, verification:**
- **Do not assume any form, workspace, or page is already open.** Spell out the **full D365 menu chain on every step that opens a form/workspace/list page/dialog**, using the exact path from the FDS _Report Path_ / _Report Parameter_ / navigation content, e.g. Navigate to: Modules \> Inventory management \> Inquiries and reports \> HSO \> Inbound inspection Report.
- Repeat the navigation path each time the tester moves to a different form — never write "open the form" or "go back" without the path.
- Name **buttons, tabs, FastTabs, fields, and parameters exactly** as they appear in the FDS/UI, using **their on-screen UI labels only**.
- **Do NOT mention back-end table names or field/technical names** (e.g. CustParameters, DlvTerm, SalesTable, HGLFOBPercentage, etc.) anywhere in the Step Action or Step Expected. Refer to everything by its **user-facing UI label** (e.g. the 'FOB Percentage' field, the 'Non-FG order' toggle, the 'Thai Customs Invoice' parameter). Technical table/field names are for the author's understanding only and must not appear in the test cases.
- Give **example values** where data entry is required (field label → value), sourced from the FDS.
- Include **intermediate observation steps** so the tester confirms they are on the right screen before proceeding.
- **Step Expected must be measurable/observable** for every step: name the field value shown, the infolog/error text (quote it exactly from the FDS Error handling table), the record/log entry created, the report output, or the status flipped — described in **UI/business terms**, not table names. Bare phrases like "saves successfully" / "system works" / "no error" are **not acceptable** — state the concrete, verifiable outcome.
- The **final step(s)** must verify every bullet listed under _Expected results_ for that test case in the Functional Testing section (e.g. log entry created with the correct status, calculated value correct per formula, report generated, batch-job option, NFR/performance timeframe).  
**Style:**
- Lead each Step Action with a verb (Navigate…, Enter…, Click…, Select…, Confirm…, Verify…).
- One coherent action per step; do not chain unrelated actions with "and / also / additionally".
- Concrete, not generic — reference the exact section, field label, form, menu item, role, and quoted message from the FDS.

##### CSV / REGULATORY RULES (apply to every test case)
- **Traceability** — keep the FDS Functional Testing Requirement / ADO / URS ID **at the start of the Title** (e.g. 15146: \<rewritten descriptive title\>). If the row cites a URS ID as well, include it too at the start.
- **Execution sequence** — configuration/parameter validations are ordered **before** process/transaction validations so the suite runs in a valid, dependency-correct sequence (see the Execution Sequence rule).
- **Role coverage** — where the Functional Testing operation is executable by more than one security role per the Security Roles section, create **a separate test case for each role** (one case per role) and verify that named role can execute the operation (Step 2 logs in with that role). **Show the role name in the title only on these per-role split cases; single-role cases carry no role in the title.** Add a negative/unauthorised-role step or case **only if** the Functional Testing section lists it.
- **Measurable expected results** — every Step Expected names a field value / log entry / message / status / report output in **UI terms**. (Non-measurable expected results fail FDS Review Criterion 8.)
- **Quote error/validation messages verbatim** from the FDS Error handling / Validation tables (e.g. Error: "value input exceeded valid length").
- **No back-end/technical names** — never expose table or technical field names in the test cases; use on-screen UI labels only.
- **Do not invent behaviour.** If a Functional Testing row is ambiguous, still generate the test case and flag it in the Title or first step as (FDS ambiguity — clarification required: …).

##### DELIVERY CHECKLIST (before saving the file)
-  Deliverable is an **ADO-ready importable Excel (.xlsx)** file (not CSV/Word).
-  Single **Test Cases** sheet; header row matches the sample columns A–K exactly (including **Iteration Path**).
-  Test cases originate **only** from the Functional Testing section — none invented from other FDS sections.
-  **Test-case order follows the Execution Sequence rule** — all configuration/parameter-setup validations appear first, followed by process/transaction validations in correct business-flow order; per-role split cases kept adjacent; peers keep original FDS row order.
-  Operations executable by **more than one role are split into a SEPARATE test case per role** (no combined multi-role/"co-role" cases); single-role operations produce one plain test case.
-  **The role name appears in the title ONLY on the per-role split cases** (more than one role); **single-role test-case titles contain no role suffix**.
-  Each split case names **only its own single role** in its pre-requisites (Step 1) and login (Step 2) — never two or more roles in one case.
-  Each test case header row has: Work Item Type = Test Case, **Title starting with the Requirement/ADO ID followed by a rewritten, descriptive validation-oriented name** (one role appended only for per-role split cases), Area Path, **Iteration Path = HSO Global ERP\\Global Template Build\\Design and Build\\FUT**, Assigned To, State = Design — followed by its step rows.
-  **Test Step numbering restarts at 1** for every test case; no gaps.
-  **Step 1 = Pre-requisites as a numbered list** (1., 2., …), each item precise and atomic, including the exact role + privilege; Wrap Text enabled.
-  **Step 2 = login with the single required security role** \+ legal-entity context.
-  Every navigation step includes the full Modules \> … \> … path; no step assumes a form is already open.
-  Every Step Expected is measurable (names a field value/log entry/message/status/report output) in **UI terms**; error messages quoted verbatim from the FDS.
-  **No back-end table or technical field names** appear anywhere in the Step Action / Step Expected — UI labels only.
-  Every _Expected results_ bullet from the Functional Testing section is covered by at least one Step Expected.
-  ID column left blank (ADO assigns on import); no merged cells, no blank separator rows, no extra formatting beyond a bold header (Wrap Text on step cells is allowed).
-  File saved as **FUT Test Suite For \[FDSID\].xlsx** (e.g. FUT Test Suite For FIN\_04.xlsx), with \[FDSID\] derived from the attached FDS file name.
-  File presented to the user for download.  
If any Functional Testing entry is ambiguous, **do not invent behaviour** — generate the test case anyway and flag the ambiguity in the Title/first step. Better an open question on the import sheet than a wrong test passing in OQ.  
===== PROMPT ENDS HERE =====
