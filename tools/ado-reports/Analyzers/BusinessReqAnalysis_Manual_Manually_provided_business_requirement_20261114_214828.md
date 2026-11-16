# Business Requirement Analysis — Manual: Manually provided business requirement

- **Work item ID:** Manual
- **Area path:** 
- **Generated:** 2026-11-14 21:48:28

Any tables below (e.g. WRICEF Objects by Complexity) are plain Markdown; paste them into Excel or use
Data > Get Data > From File > From Markdown (or a Markdown-to-Excel converter) to turn them into a
worksheet.

---
## Restated Requirement

The business needs to create a sales order for a customer and item, then post a sales order invoice from it. The invoice must show the fields the business expects to see on a customer invoice. The description does not name those fields, so the fit for the invoice content can only be partly confirmed until they are listed.

## Fit

Creating and posting a sales order invoice is standard Dynamics 365 Finance and Operations functionality. A sales order is created in Accounts receivable > Sales orders > All sales orders with a customer account, and items are added as sales lines. Posting the invoice from the sales order (Sales order > Invoice > Packing slip/Invoice) creates the customer transaction, and the standard sales invoice output is produced through the sales invoice Electronic Reporting (ER) format. This covers the order-to-invoice cycle end to end, including customer and item master data, pricing, tax, and general ledger posting.

The standard invoice also covers the usual commercial header and line data, such as invoice and order numbers, dates, customer and billing details, item lines, quantities, prices, discounts, taxes, and totals. Whether the required fields are fully covered depends on which fields the business means. Standard fields are fit; any field outside the standard invoice data model is not.

## Gap

The gap sits in the invoice content, not the order-to-invoice process. If the business expects fields that are not in the standard sales order or invoice data model, such as a custom reference, a project or contract code, or a customer-specific attribute, the standard invoice cannot show them. Users would then have to produce invoices that omit required information, or handle it outside the system.

Practically, this means invoices could be posted without key reference data, which may be rejected by the customer or create compliance and audit risk. Without the field list, the scope of this gap cannot be confirmed.

## Workaround

**Workaround 1:** Use the standard Free text invoice field on the sales order header. Its text prints on the standard sales invoice and can carry reference values such as a PO or contract number. This only works for free text, not for structured, validated, or reportable data, and the value is not stored in a queryable field.

No other configuration-only option closes the gap if fields need to be stored, validated, or printed at a specific position on the invoice.

## Customization Required

**Option 1 — based on Workaround 1:**
**Partially Required.** Workaround 1 covers free-text reference information on the printed invoice. The remaining part is any structured field that must be captured on the sales order, carried to the invoice, and printed in the standard layout. That requires an **Extension (Form Extension)** on the sales order form to add the fields through a table extension, plus a **Business Document** change to the sales invoice ER format so the fields print.

**Option 2 — full customization alternative:**
- **Extension (Form Extension):** Add the required fields to the sales order header and sales line forms through table extensions, with default and validation logic where needed. Scope assumption: about 4–8 fields and one table extension.
- **Business Document (sales invoice, Electronic Reporting):** Extend the standard sales invoice ER format to print the added fields. Scope assumption: about 3–6 new output fields, with no new data sources.

## Complexity Assessment

**Option 1 route (partial fix):** The remaining Extension (Form Extension) is Simple. It touches one area, Accounts receivable sales orders, with a small field set and a single table extension. Overall complexity is **Simple**.

**Option 2 route (full build):** The Form Extension is Simple, with 4–8 fields and one table extension column. The invoice ER change is Simple under Case 6 (GER extension), with 3–6 fields, no added data sources, and 2–4 transformations. The two objects span sales order entry and invoice output, so overall complexity is **Medium**.

**WRICEF Objects by Complexity (Option 2)**

| WRICEF Type | 1. Very Simple | 2. Simple | 3. Medium | 4. Complex | 5. Very Complex | Total |
|---|---|---|---|---|---|---|
| Business Document | 0 | 1 | 0 | 0 | 0 | 1 |
| Data Entity | 0 | 0 | 0 | 0 | 0 | 0 |
| Extension | 0 | 1 | 0 | 0 | 0 | 1 |
| Integration | 0 | 0 | 0 | 0 | 0 | 0 |
| Operational Report | 0 | 0 | 0 | 0 | 0 | 0 |
| Workflow | 0 | 0 | 0 | 0 | 0 | 0 |
| **Total** | 0 | 2 | 0 | 0 | 0 | 2 |

## Impact on Standard Dynamics 365 Behavior

**No —** the proposed changes are additive and do not alter standard posting logic. Form extensions and ER format extensions sit on supported extension points. The invoice posting, tax, and general ledger logic remain standard. If any new field is later required to drive posting or tax calculation, that would need a separate review.

## Assumptions and Open Questions

- **Assumption:** The customization scope (about 4–8 form fields with one table extension, and about 3–6 invoice output fields) is an estimate pending design review.
- **Open question:** Which specific fields must appear on the customer invoice, and are they standard or custom?
- **Open question:** Must any field be stored and reported on the sales order, or is printing on the invoice enough?
- **Open question:** Is the current sales invoice ER format already in use, or is the standard layout used as is?
- **Open question:** Does the business need to post the invoice from the sales order in one step, or through a different flow such as a packing slip first?

This is a professional opinion for human review, not a validated implementation, estimate, or scope commitment.
