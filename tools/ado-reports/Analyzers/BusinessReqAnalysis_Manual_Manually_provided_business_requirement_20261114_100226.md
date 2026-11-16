# Business Requirement Analysis — Manual: Manually provided business requirement

- **Work item ID:** Manual
- **Area path:** 
- **Generated:** 2026-11-14 10:02:26

Any tables below (e.g. WRICEF Objects by Complexity) are plain Markdown; paste them into Excel or use
Data > Get Data > From File > From Markdown (or a Markdown-to-Excel converter) to turn them into a
worksheet.

---
## Restated Requirement

The business needs sales order invoices to be posted through the standard Dynamics 365 Finance and Operations flow, with the customer invoice journal carrying five additional business attributes. Users need to see those attributes on the journal form, and they need to be populated consistently from the originating sales order, not re-keyed after posting. The source of the five values and the exact target form are not defined, so this analysis assumes the values originate on the sales order and must be visible on the customer invoice journal.

## Fit

Posting a sales order invoice is standard functionality. Confirming the sales order (or invoicing it from the sales order invoice action) creates a sales invoice journal that posts to the customer invoice journal header (CustInvoiceJour) and its lines (CustInvoiceTrans), with the associated general ledger and subledger entries. Standard tax, pricing, number sequences, and document posting all work without modification. This part of the requirement is fully covered.

Adding the five attributes to the invoice journal is only partly covered. The standard product does not provide free-form custom fields on the invoice journal. Financial dimensions can carry categorised values (for example, department, project, or region) from the sales order to the invoice journal and display them on the standard invoice inquiry without code, so any of the five attributes that fit that pattern are standard.

## Gap

The shortfall is any of the five attributes that cannot be expressed as a financial dimension, such as free text, dates, or numeric values. For those, the standard product has no field on CustInvoiceJour to hold the value, no standard form that displays it, and no mechanism that copies it from the sales order into the posted invoice at posting time.

The practical consequence is significant. If left unaddressed, users would either lose the data entirely at posting, or hold it in a side spreadsheet or memo field that is not reliably linked to the posted invoice. Because the posted invoice is locked after posting, any correction would require a reversal and re-invoice. This creates audit and reporting risk for a financial document.

## Workaround

**Workaround 1:** Map the attributes that are categorical codes to financial dimension attributes. Dimension values flow from the sales order to the customer invoice journal automatically during posting and appear on the standard invoice inquiry. The limitation is that this only works for coded values that fit the dimension model, and it does not add a true field to the invoice journal. Free-text, date, and numeric values cannot be handled this way, so this closes only part of the gap.

No other configuration-only option closes the remainder. Using existing text fields such as customer reference, purchase order number, or document text is possible for a single value at most, but it overloads fields that have fixed business meaning and is not recommended.

## Customization Required

**Option 1 — based on Workaround 1 above:**

**Partially Required.** Workaround 1 covers any of the five attributes that are categorical and can be modelled as financial dimensions. The remaining attributes need development. Assuming all five are non-dimension values in the worst case, the remainder consists of:

- A table extension on the customer invoice journal header (CustInvoiceJour) to hold the attributes. This is absorbed into the form extension row below.
- A form extension on the customer invoice journal inquiry form to display the attributes.
- A chain-of-command extension on the sales invoice posting flow to copy the attributes from the sales order to the invoice journal at posting. This is a business logic extension.

**Option 2 — full customization alternative:**

A workaround-free build would add the five attributes to the sales order form so they can be entered at source, copy them to the invoice journal at posting, and display them on the invoice journal form. The pieces are:

- **Extension (Form Extension)** on the sales order form, adding five entry fields, with a table extension on the sales order header absorbed into this row. Scope is about five fields and five table extension columns.
- **Extension (Form Extension)** on the customer invoice journal inquiry form, adding five display fields, with a table extension on CustInvoiceJour absorbed into this row. Scope is about five fields and five table extension columns.
- **Extension (Business Logic)** as a chain-of-command on the sales invoice posting flow to copy the five values into the invoice journal header. This touches financial posting and carries retry and validation requirements.

## Complexity Assessment

**Option 1 (partial route):** The form extension for displaying five fields sits in the Small band for field count (4–8), but five new table extension columns exceed the 0–1 column band for Small. That is a one-tier uplift, so the form extension is rated **Medium**. The posting chain-of-command overrides standard financial posting behaviour and must be tested for rollback and validation, so it is rated **Complex**. The overall complexity for the partial route is **Complex**, because the two pieces span sales and accounts receivable modules and the posting change carries most of the risk.

**Option 2 (full route):** The sales order form extension is rated **Medium** for the same reasons as the invoice journal form extension. The posting chain-of-command is rated **Complex**. The overall complexity for the full build is **Complex**. The additional sales order form adds regression surface on a high-volume transactional form, which is why it does not reduce the overall tier below Complex.

**Security and BP notes:** The customer invoice tables hold financial data, so an audit policy and database log are likely required (`[SEC Gap: Audit policy required]`), which would uplift the absorbing form extension by one tier if confirmed. Every new AOT element needs a ConfigurationKey, which should be confirmed at design. Posting logic changes are subject to the BP gate.

### WRICEF Objects by Complexity (Option 2)

| WRICEF Type | 1. Very Simple | 2. Simple | 3. Medium | 4. Complex | 5. Very Complex | Total |
|---|---|---|---|---|---|---|
| Business Document | 0 | 0 | 0 | 0 | 0 | 0 |
| Data Entity | 0 | 0 | 0 | 0 | 0 | 0 |
| Extension | 0 | 0 | 2 | 1 | 0 | 3 |
| Integration | 0 | 0 | 0 | 0 | 0 | 0 |
| Operational Report | 0 | 0 | 0 | 0 | 0 | 0 |
| Workflow | 0 | 0 | 0 | 0 | 0 | 0 |
| **Total** | 0 | 0 | 2 | 1 | 0 | 3 |

## Impact on Standard Dynamics 365 Behavior

**Yes —** the posting change adds logic inside the standard sales invoice posting flow. It is layered on through a chain-of-command extension rather than replacing the standard posting method, so standard tax, ledger, and subledger posting still run unchanged. However, it executes within the financial posting transaction, so any defect would affect the posted invoice, and the change must be regression-tested against standard posting.

## Assumptions and Open Questions

- **Scope estimate (assumption, pending design review):** Option 2 comprises two form extensions of about five fields each, with five table extension columns each, and one posting chain-of-command. The partial route assumes all five attributes are non-dimension values.
- Which five attributes are required, with data types, and whether each is a dimension candidate.
- Where the five values originate (sales order, customer master, or manual entry at invoice time).
- Which form is the "custinvoice journal form" (customer invoice inquiry, sales invoice journal, or both).
- Whether values must be mandatory at posting, and whether they must be editable after posting (posted invoices are normally locked).
- Whether the invoice attributes must be included in the external invoice document or only in the inquiry.
- Whether audit policy and XDS requirements apply to the financial tables.

This is a professional opinion for human review, not a validated implementation, estimate, or scope commitment.
