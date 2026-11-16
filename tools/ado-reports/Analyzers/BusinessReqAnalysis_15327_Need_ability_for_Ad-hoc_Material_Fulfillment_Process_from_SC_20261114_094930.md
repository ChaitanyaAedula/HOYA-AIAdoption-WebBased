# Business Requirement Analysis — 15327: Need ability for Ad-hoc Material Fulfillment Process from SCM Warehouse to Production Warehouse (MRN)

- **Work item ID:** 15327
- **Area path:** HSO Global ERP\BPF\Manufacturing
- **Generated:** 2026-11-14 09:49:30

Any tables below (e.g. WRICEF Objects by Complexity) are plain Markdown; paste them into Excel or use
Data > Get Data > From File > From Markdown (or a Markdown-to-Excel converter) to turn them into a
worksheet.

---
## Restated Requirement

Production areas need materials at unpredictable times, so the replenishment of the production warehouse from the SCM warehouse cannot be scheduled in advance. The business needs an ad-hoc request-and-fulfil cycle with three steps. A Production Assistant Supervisor or Supervisor raises a request for a part and quantity. The SCM team transfers available stock, records the batch numbers used, and cancels any shortfall so it does not remain as open demand. A Production Team Lead then confirms the quantity received on the shop floor. The process must be fast, avoid artificial open demand and inventory distortion, and leave a clear trail of who requested what and when, with batch traceability throughout.

This sits under the replenishment process for production locations. Standard replenishment (wave, min/max, load demand) is driven by demand signals such as production orders and location thresholds. It does not cover an unscheduled, manually initiated request.

## Fit

Standard D365 F&O covers the movement and execution side of this requirement. Warehouse-to-warehouse transfer orders in Inventory management let SCM create a transfer from the source warehouse to the production warehouse, pick and ship against available on-hand stock, and capture batch numbers at shipment for batch-controlled items. Receipt at the destination warehouse is executed through the standard receive step, typically via warehouse mobile, and the received quantity is recorded against the transfer order. Partial shipment is supported, and remaining quantity on a line can be cancelled rather than shipped, so the basic cycle of ship, record batches, and receive is in standard scope.

Standard F&O does not provide a distinct request document for the supervisor's ad-hoc need. A transfer order is an inventory movement document, so using it as the request means the request and the fulfilment are the same record. Standard functionality also does not automatically close the unfulfilled residual at the point of shipment, and it does not enforce the request-to-receipt sequence as a controlled business status.

## Gap

The real shortfall is the request and governance layer. Standard F&O has no formal material request that captures the requester, timestamp, part and quantity as a business record before SCM acts on it. Traceability of "who, when, what" for the request therefore depends on transfer order audit data and on users recording the request context correctly.

The second shortfall is residual handling. The requirement is that any unfulfilled quantity is cancelled and not left open or pending. In standard transfer orders, a partially shipped line keeps its remaining quantity open until someone cancels it manually. That leaves open demand in the system, which is exactly the distortion the business wants to prevent, and it depends on user discipline.

The parent replenishment process does not close this gap. Its standard triggers are demand-driven, so an ad-hoc request does not fit those mechanisms without a manual document.

The practical consequences are as follows. Without a request record, the supervisor's request is not auditable at source. Without automatic residual cancellation, open transfer lines can accumulate and distort inventory and planning figures. Both issues increase the risk of human error at the very volume the business describes, roughly 420k pieces per week across 30 parts per request.

## Workaround

**Workaround 1:** Use standard transfer orders as the execution vehicle. SCM creates a warehouse-to-warehouse transfer order from the supervisor's request, which is captured by agreed procedure, for example by entering the requester and reference in the transfer order's reference or notes fields. SCM ships with batch selection so batch numbers are recorded at shipment, and cancels the remaining quantity on each line manually at the end of shipping. The Production Team Lead performs the receive step using a role that has receive permission for the production warehouse. Security roles should be configured so supervisors can create requests and the Production Team Lead can receive without being able to change quantities. This closes the batch recording and receipt confirmation parts of the gap. Its limitation is that the request is not a separate governed record, the who/when trail is only as good as the entered reference and audit logs, and the residual cancellation depends on a manual step, so open demand is not prevented automatically.

## Customization Required

**Option 1 — based on Workaround 1:**
**Partially Required.** Workaround 1 covers the transfer execution, batch recording at shipment, and receipt confirmation at the production warehouse. The remaining gap needs development in two areas:

- **Extension (New Form):** a custom ad-hoc material request form with header and line tables. It captures requester, date and time, part, requested quantity, status, and a link to the resulting transfer order. This provides the auditable request record that standard functionality lacks.
- **Extension (Business Logic):** a Chain-of-Command extension on the transfer order line status handling, so that shipped quantity below the requested quantity is automatically cancelled once the shipment is confirmed, and the linked request status is updated.

**Option 2 — full customization alternative:**
A workaround-free build would replace the manual request-and-cancel steps with a custom process. It would consist of the following pieces:

- **Extension (New Form):** a custom MRN request form with header and line structure (about 12 fields, 2 new tables, 2 data sources, number sequence, and a full security tree).
- **Extension (Business Logic):** a custom service class that generates the inventory transfer from each MRN, captures batch selections, and automatically cancels any residual quantity. This is built on standard inventory APIs, with supporting logic for status and linkage. It covers two to three modules and involves inventory movement, so it is a larger build.
- **Operational Report:** a greenfield inquiry (Case 4) showing MRN status, requester, timestamps, batch numbers, and received quantities for traceability. It is estimated at about 10 fields.

## Complexity Assessment

**Partial route (Option 1):** The remaining pieces are the custom request form and the residual-cancellation logic. The request form is an Extension (New Form) that spans the header-line structure, two new tables, and a security tree. This places it at Complex. The residual-cancellation logic is an Extension (Business Logic) that uses a Chain-of-Command on standard transfer order handling. It touches one module and needs unit tests, so it is Medium. Overall, the partial route is rated Complex, because it spans SCM execution and the new request governance layer, so it cannot be treated as a single simple change.

**Full route (Option 2):** The full build adds the custom transfer generation service, which is a Complex Business Logic item because it spans multiple modules and inventory movement. The new request form is also Complex. The traceability inquiry is a Small Operational Report, since it is a greenfield report of about 10 fields. The overall full route is rated Complex. It is not Very Complex, because the scope is limited to one functional area and no external integration is required.

**WRICEF Objects by Complexity (Option 2):**

| WRICEF Type | 1. Very Simple | 2. Simple | 3. Medium | 4. Complex | 5. Very Complex | Total |
|---|---|---|---|---|---|---|
| Business Document | 0 | 0 | 0 | 0 | 0 | 0 |
| Data Entity | 0 | 0 | 0 | 0 | 0 | 0 |
| Extension | 0 | 0 | 0 | 2 | 0 | 2 |
| Integration | 0 | 0 | 0 | 0 | 0 | 0 |
| Operational Report | 0 | 1 | 0 | 0 | 0 | 1 |
| Workflow | 0 | 0 | 0 | 0 | 0 | 0 |
| **Total** | 0 | 1 | 0 | 2 | 0 | 3 |

## Impact on Standard Dynamics 365 Behavior

**Yes — the residual-cancellation logic changes standard transfer order line handling.** It is layered onto standard transfer order processing through Chain-of-Command rather than replacing it, but it alters how shipped quantities and remaining line quantities are closed. Standard batch shipment, inventory issue and receipt posting remain unchanged, and the custom logic should use standard inventory APIs rather than writing directly to inventory tables. Because the change touches a transactional status, regression testing against standard transfer, reservation and open-demand behaviour is required.

## Assumptions and Open Questions

- **Scope estimate (assumption, pending design review):** One Complex New Form (about 12 fields, 2 new tables, 2 data sources), one Medium Business Logic extension for residual cancellation, and in the full route one Complex Business Logic service plus one Small greenfield inquiry (about 10 fields).
- Is the supervisor's request expected to be approved before SCM acts, or is it informational only? This determines whether a workflow step is needed.
- Which items are batch-controlled, and is serial tracking in scope?
- Are the SCM and production warehouses in the same legal entity, and do they share item or location setup?
- Is the requirement for open demand prevention limited to transfer orders, or does it also apply to production order reservations?
- What is the expected volume for the MRN inquiry, and is near-real-time reporting required?
- Which roles currently hold transfer order create and receive permissions?

This is a professional opinion for human review. It is not a validated implementation, estimate, or scope commitment.
