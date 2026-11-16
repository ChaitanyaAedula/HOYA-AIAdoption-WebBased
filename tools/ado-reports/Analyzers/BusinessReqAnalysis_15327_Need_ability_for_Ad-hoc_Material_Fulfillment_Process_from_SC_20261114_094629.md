# Business Requirement Analysis — 15327: Need ability for Ad-hoc Material Fulfillment Process from SCM Warehouse to Production Warehouse (MRN)

- **Work item ID:** 15327
- **Area path:** HSO Global ERP\BPF\Manufacturing
- **Generated:** 2026-11-14 09:46:29

Any tables below (e.g. WRICEF Objects by Complexity) are plain Markdown; paste them into Excel or use
Data > Get Data > From File > From Markdown (or a Markdown-to-Excel converter) to turn them into a
worksheet.

---
## Requirement restatement

Production supervisors need to raise ad-hoc material requests (part number and quantity) against the SCM warehouse. SCM fulfils what it can by transferring stock, with batch numbers captured. Unfulfillable quantity is cancelled rather than left open as demand. The Production Team Lead then confirms the quantity actually received in the production warehouse. The business wants a controlled, traceable request-to-receipt process (who, when, what) that avoids artificial open demand, preserves batch traceability, reduces manual errors, and handles about 420k pcs per week across roughly 30 unique parts per request.

## Fit

Standard D365 covers the physical movement and the inventory side:

- **Transfer orders** move stock between warehouses. They support shipping and receiving, batch-controlled items, and the "ship now / receive now" quantities. Partial shipment with remaining quantity cancelled can be handled by reducing the order line quantity.
- **Warehouse management** provides the work and put-away model for the transfer, with batch numbers captured at picking.
- **Inventory transaction history** holds the batch traceability.
- **Replenishment (the parent process)** covers min/max, wave demand and load demand. It is system-driven, not user-initiated.
- **Receipt confirmation** is standard: transfer order receiving, or warehouse put-away confirmation by the receiver.
- **Security roles** can separate who creates, ships and receives.

## Gap

Standard has no lightweight material request document that the production user raises and the SCM team then fulfils.

- **No request document:** A transfer order is an SCM-side document. A requester cannot raise a request that is separate from the fulfilment document.
- **No audit of the request:** There is no record of the requested quantity versus the fulfilled quantity, nor a cancelled shortfall. Without it, requested, shipped, received and cancelled quantities are not reconciled.
- **Replenishment is demand-driven:** The parent replenishment functionality is not suited to ad-hoc requests. Using it risks artificial open demand.
- **No structured end-to-end flow:** The request, fulfilment and receipt-confirmation steps, each with a different role, are not linked.
- **Volume and error risk:** At about 30 lines per request, manual keying increases the risk of human error.

## Workaround

**Workaround 1:** Use standard transfer orders as the MRN.

- The production supervisor, with a restricted role, creates the transfer order (or uses an Excel add-in or data management import for 30-line requests) with the part and quantity.
- SCM ships it with batch assignment.
- Unfulfilled quantity is removed by reducing the line quantity or cancelling the line.
- The Production Team Lead receives it, using security duties to separate ship from receive.
- Trade-offs: there is no distinct request-versus-fulfilled audit, the requester sees the SCM-facing document, and the workflow is not enforced.

## Customization Required

**Option 1 (based on Workaround 1): Partially Required.**

- **Covered by the workaround:** the stock movement, batch capture, receipt and cancellation of the remainder.
- **Remaining:** a request-versus-fulfilment record and enforcement of the three-step flow.
  - **Workflow:** a request approval/notification flow for the supervisor request and receipt confirmation, possibly 3 actions.
  - **Extension (Form Extension):** on the transfer order, add fields such as request ID, requester, request date and cancelled quantity. Assumed about 5 fields, 1–2 table extension columns and 1–2 code items.

**Option 2: Full custom build.**

- **Extension (New Form):** a Material Request Note (MRN) header and lines form. It would include a number sequence, status (Requested, Fulfilled, Partially fulfilled, Cancelled, Received), requester, part, requested, fulfilled, cancelled and received quantities, and batch. Assumed 2 new tables, 3–4 data sources and about 20 fields.
- **Extension (Business Logic):** a service class that creates and posts the transfer order from the MRN, records batch numbers, auto-cancels the shortfall and handles receipt confirmation. Assumed 2–3 classes.
- **Data Entity:** an MRN entity for bulk upload of about 30 lines per request. Assumed 1 entity with validation.
- **Workflow:** an approval and notification flow for request and receipt confirmation. Assumed 3 actions.
- **Operational Report:** an MRN inquiry for traceability (who, when, what). Assumed greenfield with about 12 fields.

## Complexity Assessment

**Partial-fix route.** The form extension on the transfer order is Small to Medium. With about 5 fields, one table extension column and 1–2 code items it is **Small**. A workflow with 3 actions is **Medium**. The overall rating is **Medium**, confined to the manufacturing and warehouse areas.

**Full-build route.**

- The MRN form has a header and lines, 2 new tables and 3–4 data sources, a number sequence and a security tree. It is **Complex**.
- The business logic class spans transfer order creation, batch handling and cancellation, with 2–3 classes and some inventory interaction. It is **Medium**.
- The data entity is a single entity with validation, rated **Small**. The batch-import throughput target is assumed to stay within the Small floor.
- The workflow has 3 actions, so it is **Medium**.
- The report is Case 4 greenfield with about 12 fields, so **Small**.

The overall rating is **Complex**. It touches production, warehouse, inventory and security, and needs several coordinated components.

| WRICEF Type | 1. Very Simple | 2. Simple | 3. Medium | 4. Complex | 5. Very Complex | Total |
|---|---|---|---|---|---|---|
| Business Document | 0 | 0 | 0 | 0 | 0 | 0 |
| Data Entity | 0 | 1 | 0 | 0 | 0 | 1 |
| Extension | 0 | 0 | 1 | 1 | 0 | 2 |
| Integration | 0 | 0 | 0 | 0 | 0 | 0 |
| Operational Report | 0 | 1 | 0 | 0 | 0 | 1 |
| Workflow | 0 | 0 | 1 | 0 | 0 | 1 |
| **Total** | 0 | 2 | 2 | 1 | 0 | 5 |

## Impact on Standard Dynamics 365 Behavior

**Yes —** the full build (Option 2) creates and posts transfer orders programmatically, so it touches standard inventory movement and warehouse processing.

- The design should call the standard transfer order APIs and use extension points (event handlers or CoC) rather than overriding them.
- The workaround and the Option 1 form extension are largely additive (extra fields, with a workflow layered on top) and do not alter standard posting.
- Performance and concurrency of programmatic transfer order creation at about 30 lines per request should be tested.

## Assumptions and Open Questions

- The object types and scope above (field counts, tables, data sources, classes, workflow actions) are assumptions pending design review.
- Is warehouse management (WMS) enabled on both warehouses? This affects whether work-based put-away or simple transfer order receipt is used.
- Does the request need approval before SCM acts on it, or is it a notification only?
- How should a partial receipt (received quantity below shipped quantity) be handled? Options are variance, in-transit write-off or re-request.
- Is the 420k pcs per week figure per site, and should it be treated as a performance target?
- Are the roles (Production Assistant Supervisor, Supervisor, SCM, Team Lead) already defined in security?
- Does the MRN need to be a separate document for reporting, or are transfer order references sufficient?
- This analysis is a professional opinion for human review, not a validated implementation or estimate.
