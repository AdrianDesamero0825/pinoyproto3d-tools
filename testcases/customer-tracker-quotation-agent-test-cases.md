# Customer Tracker + Quotation Maker — Agent Test Specification

## Agent instructions
Inspect the tracker, quotation maker, inquiry transfer, payment ledger, Saved Quotations, and Transactions pages. Read `docs/SYSTEM_OVERVIEW.md`, applicable `.cursor/rules/`, and (if present) `docs/private/SYSTEM_AUDIT.md`; keep private audit content private.

### Safety rules
- Test only local or explicitly disposable staging. Never mutate production: no create/edit/refund/delete/upload, production RPC call, migration, deploy, publish, or account-setting change.
- Before any write, prove the configured backend is not production. If uncertain, stop writes and mark cases `BLOCKED — environment not proven safe`.
- Use synthetic records prefixed `QA-CTQ-<run-id>` and synthetic files only. Do not copy real customer data into output.
- Do not change application code. Report defects and unimplemented behavior; do not silently fix it.
- Never treat load errors as empty success or mark a case PASS if it could not be run.
- For missing features, mark `NOT IMPLEMENTED`; do not simulate by unsafe DB writes.
- Clean up only synthetic data in the disposable environment. If payment/inquiry history blocks cleanup, leave it and report synthetic IDs.
- Do not print secrets, tokens, private URLs, real rows, or signed file URLs.

For every case, record status (`PASS`, `FAIL`, `BLOCKED`, `NOT IMPLEMENTED`, `NOT RUN`), environment, role, steps, expected vs actual, evidence, synthetic IDs, and whether data changed. For failures, include severity and a minimal safe fix proposal.

### Suggested fixtures
Customer `QA-CTQ-<run-id>-Alpha`; project `QA-CTQ-<run-id>-Widget`; second customer/project for collision testing. Quote fixture: 2 × 100.00 plus 1 × 50.25 = 250.25. Payment fixtures: 100.00 deposit, then 150.25. Use separate disposable fixtures for refunds, deletion, races, and failures. Roles: signed out, viewer, operator, admin/owner, inactive member. Keep credentials inside the secure test harness only.

## A. Environment, access, inquiry

### ENV-001 — Prove test backend
Inspect target without printing secrets. Expected: write tests proceed only on local/disposable staging; otherwise all writes are BLOCKED.
### ENV-002 — Verify migrations/RPC prerequisites
Check tables and RPCs used for quote workflow, payment, tracker rename/delete, inquiry transfer, quotation identity. Expected: list present/missing; missing dependency fails visibly, with no unsafe fallback.
### AUTH-001 — Signed-out pages
Open Tracker, Quotation Maker, Saved Quotations, Transactions. Attempt protected actions. Expected: no business data leak; writes locked; errors distinct from empty results.
### AUTH-002 — Anonymous read denial
In safe env, try anonymous read-only access to trackers, quotes, projects, payments, inquiries. Expected: protected data denied; do not fetch real rows.
### AUTH-003 — Viewer permissions
As active viewer, attempt reads, tracker create/edit/rename/delete, quote create/edit, payment/refund/adjustment. Expected: only intended reads; all unauthorized writes denied in UI and DB; no state changes.
### AUTH-004 — Operator permissions
As active operator, test permitted create/payment; then existing tracker edit, rename, delete, refund, adjustment, quote identity edit. Expected: intended ops work; admin-only ops denied by UI and server.
### AUTH-005 — Admin/owner permissions
As active admin/owner, perform allowed edits/refund/adjustment/rename and eligible deletion on synthetic fixtures. Expected: confirmation, audit trail, links preserved, no partial write.
### AUTH-006 — Inactive/nonmember/membership lookup failure
Expected: fail closed; no elevated controls; clear permission error.
### AUTH-007 — Session expires during edit/payment
Expected: mutation denied; no partial change; sign-in required.
### AUTH-008 — Direct table/RPC bypass
In staging, call mutations under unauthorized roles. Expected: server/RLS deny regardless of UI; no change.
### INQ-001 — Valid inquiry transfer
Expected: exactly one linked tracker at Inquiry, inquiry retained, no duplicate project/tracker.
### INQ-002 — Inquiry matches one tracker
Expected: reuse exact tracker without overwriting unrelated fields.
### INQ-003 — Inquiry matches multiple trackers
Expected: reject as ambiguous and explain resolution; no row changes.
### INQ-004 — Transfer response lost; retry same inquiry
Expected: idempotent same link; no duplicate tracker or repeated notes.
### INQ-005 — Transfer already-linked inquiry
Expected: safe already-transferred result; no side effects.
### INQ-006 — Invalid inquiry/missing required data
Test invalid ID and missing/whitespace customer/project/contact/details using safe test fixtures. Expected: reject without partial project/tracker creation.
### INQ-007 — Inquiry files
Test allowed/disallowed format and size boundaries with synthetic files; test unauthorized access and expired signed link. Expected: configured limits enforced; private storage; authorized short-lived link only.
### INQ-008 — Delete tracker with linked inquiry
Expected: DB rejects, UI explains before action, no partial unlink/delete.
### INQ-009 — Inquiry queue read error vs empty
Simulate denied/network failure and successful empty result. Expected: distinct error/empty states and retry.

### INQ-010 — Admin deletes an inquiry
As admin, delete synthetic untransferred and transferred inquiries, with and without uploaded files; also cancel the confirmation. Expected: only the selected inquiry is removed; linked tracker, copied notes, quotations, and payments remain. Uploaded private files are removed, with failures retained in the cleanup queue and retried. Viewer/operator delete-RPC calls are denied; direct browser DELETE remains unavailable; storage DELETE is denied by RLS. Failures are shown explicitly and never reported as a successful deletion.

## B. Tracker create/edit/delete

### TRK-001 — Minimal tracker
Create valid customer/project only. Expected: one tracker at Inquiry, zero paid, correct defaults.
### TRK-002 — Required names
Submit blank and whitespace-only customer/project. Expected: client and DB reject; no record.
### TRK-003 — Optional-field boundaries
Test empty and maximum supported contact/notes/date, then just-over-limit values. Expected: boundaries consistent; no silent truncation/data loss.
### TRK-004 — Edit non-identity fields
As admin change contact, stage, date, notes, file metadata. Expected: only requested fields change; IDs, quote/payment links stay; audit recorded.
### TRK-005 — Non-admin edit existing tracker
As viewer/operator attempt edit. Expected: denied; operator payment-only action remains separate; no partial change.
### TRK-006 — Rename with linked quote/payment
Rename synthetic tracker with quote and payment. Expected: stable IDs, links intact, labels consistent after reload.
### TRK-007 — Rename collision
Rename into existing normalized customer/project key. Expected: clear rejection, source/destination unchanged.
### TRK-008 — Rename shared project identity
Rename one of multiple trackers sharing identity. Expected: reject ambiguity; don't reassign links.
### TRK-009 — Rename succeeds then other edit fails
Force safe validation failure after rename path. Expected: atomic DB rollback; if partial rename occurs, FAIL and capture exact state.
### TRK-010 — Search
Search customer/contact/project/notes, mixed case/whitespace/special chars, and no-match. Expected: correct results; no script execution; no-match distinct from load failure.
### TRK-011 — Stale edit
Modify tracker in second test session, then save old form. Expected: conflict detection or documented behavior; no silent overwrite.
### TRK-012 — Delete unpaid/unlinked draft
As admin confirm deletion in isolated test. Expected: only intended tracker removed; collateral effects on project/quotes explicit.
### TRK-013 — Delete with payment history
Expected: DB rejects, UI explains, all tracker/quote/ledger rows remain.
### TRK-014 — Delete with inquiry but no payment
Expected: UI should pre-disable/explain; if RPC rejects, error visible and no partial change.
### TRK-015 — Quotation item breakdown
Use a local-only LoRaCTS fixture with a current agreed total of PHP 2,060 and a pending quote containing 3D modelling (qty 1, PHP 1,700) and 3D printing (qty 1, PHP 487). Expected: both rows and their line totals render, proposed total is PHP 2,187, and current agreed total remains PHP 2,060 until admin acceptance; long tables remain horizontally usable on mobile and text renders safely.
### TRK-016 — Edit quotation and download from tracker
As operator/admin edit the linked quotation directly in the Customer Tracker table, save a revised quote, then download it. Expected: the edited items appear in a new pending revision, the original quote and agreed tracker total remain unchanged until admin acceptance, and the PDF matches the selected quotation; viewers cannot edit.
### TRK-017 — Revision migration unavailable
Run the revision flow against a database where `accept_quotation_revision` is not installed. Expected: the UI explains that the revision migration is required before saving; the quotation workflow RPC is not called, and no quote, tracker, or payment row changes.
### TRK-018 — Quotation adjustments stay out of payment history
As operator add or edit a quotation line as an adjustment in the Customer Tracker table. Expected: the revised total updates in the table, saving creates a pending quotation revision, and no payment-ledger row is created; payment recording has no record-type selector, while admins can still record an actual refund separately.
### TRK-019 — Project views and filters
As a business member switch between Board and Table, search by customer/project/contact/quotation, and combine stage, due-date, and balance filters. Expected: both views show the same matching active trackers, counts update accurately, and filtering performs no database writes.
### TRK-020 — Consolidated project details
Open a project from either view. Expected: the detail panel shows the recommended next step, current quotation and accepted total, append-only payment history, recent activity, production tasks where applicable, and delivery details without changing ledger values.
### TRK-021 — Inquiry view filters
As an active business member open Inquiries and filter by search text/status. Expected: inquiry rows and signed file access are unchanged; empty, filtered-empty, and load-error states remain distinguishable.
### TRK-022 — Production checklist
With the workflow migration installed, an admin can add, complete, and remove production tasks; a stale concurrent update is rejected with a refresh message. Expected: tasks persist, the completion count is correct, no payment or quotation row changes, and non-admins cannot update tasks.
### TRK-023 — Archive and restore
With the workflow migration installed, archive a tracker that has payment history using each reason category, then restore it. Expected: active views hide it, Archived shows the reason/date, and restore returns it to active views while every payment, quotation, linked inquiry, and audit event remains unchanged; viewers/operators cannot archive or restore.
### TRK-024 — Delivery details
With the workflow migration installed, an admin saves a delivery method and reference on an eligible tracker. Expected: values persist and display in the detail view, values over database limits are rejected visibly, and no stage or payment amount changes.

## C. Stage transitions
Run against clean fixtures. Record stage, quote amount, paid total, and ledger count before/after each attempt.

### STG-001 — Initial state
New tracker is Inquiry, zero progress, zero paid.
### STG-002 — Inquiry to Quotation Sent without quote
Expected: blocked, remains Inquiry.
### STG-003 — First valid quotation on Inquiry tracker
Expected: quote/project/tracker linked transactionally; eligible tracker becomes Quotation Sent.
### STG-004 — Paid Downpayment with no payment
Expected: blocked.
### STG-005 — Partial payment below quoted total
Expected: Paid Downpayment permitted only when quote > 0 and 0 < paid < quote.
### STG-006 — Downpayment equals/exceeds quote
Expected: Paid Downpayment blocked; full-payment state required for settled balance.
### STG-007 — Full-payment state underpaid
Expected: blocked, unchanged.
### STG-008 — Full-payment state exact paid amount
Expected: allowed within documented currency precision/tolerance; balance zero.
### STG-009 — Overpayment
Expected: payment and stage claim rejected; totals unchanged.
### STG-010 — Set production status without payment
Expected: blocked; an unpaid tracker remains Pending and the main stage is unchanged.
### STG-011 — Change production status after downpayment or fullpayment
With the production-status migration installed, set Pending, In production, and Completed after either paid stage. Expected: status saves independently without changing the main stage, quotation, or ledger; For delivery remains blocked until production is Completed and payment is full.
### STG-012 — Skip to delivery/completed
Expected: blocked when required stages/payment are missing.
### STG-013 — For delivery before full payment
Expected: blocked under current gate. If COD/terms exception is a requirement, flag policy gap; do not relax it.
### STG-014 — Complete before For delivery
Expected: blocked.
### STG-015 — Complete after For delivery/full payment
Expected: allowed, 100% progress, appears in completed view.
### STG-016 — Regress late-stage tracker to Inquiry
Observe in disposable data. Expected product behavior: do not erase/misrepresent lifecycle; flag if allowed as a cancellation/pause workaround.
### STG-017 — Regress among other stages
Expected: UI and DB agree on allowed transitions; prohibited regressions rejected consistently.
### STG-018 — Save details without changing stage
Expected: valid admin update succeeds without new payment or total change.
### STG-019 — Payment/refund changes stage eligibility
Expected: eligibility recalculates from fresh ledger data, not stale cache.
### STG-020 — Progress rendering
Check each configured stage percentage, production-status display, stage grouping, search, and completed records. Expected: production status is distinct from stage progress, which is not presented as a financial fact.

## D. Quotation Maker input, rendering, and save

### QUO-001 — Single item total
Save 2 × 100.00. Expected line/grand/stored total = 200.00.
### QUO-002 — Multiple items and cents
Save 2 × 100.00 plus 1 × 50.25. Expected total = 250.25 consistently.
### QUO-003 — Quantity boundaries
Test blank/default, zero, one, whole number, negative, fraction, huge integer, malformed input. Expected: documented valid values accepted; negative/fraction rejected in UI and DB.
### QUO-004 — Price boundaries
Test zero, 0.01, two decimals, >2 decimals, negative, nonnumeric, maximum price/total. Expected: sign/precision/size constraints match DB; cents exact.
### QUO-005 — Empty/partial item rows
Test blank row, all-empty quote, partially populated row. Expected: UI/DB behavior explicit and consistent; no misleading total or malformed JSON.
### QUO-006 — Total tampering
In test DB submit items whose computed total differs from declared total. Expected: DB rejects and no quote/project/tracker partial writes.
### QUO-007 — HTML/script-like text
Enter markup/event-handler text in customer, project, contact, address, bill/ship-to, item, description, material, terms. Expected: literal text only in preview/records/PDF; no execution.
### QUO-008 — Quote number/date
Test successive saves, year boundary, malformed/missing date, duplicate number. Expected: date/number policy consistent; no overwrite; clear errors.
### QUO-009 — Customer/project suggestions
Select existing, type new, change customer after project selection, use similar names. Expected: suggestions match current customer; no stale/wrong tracker link.
### QUO-010 — First quote workflow
Expected: one canonical project, appropriate tracker, linked quote; transaction rollback if any step fails.
### QUO-011 — Existing quote: revision choice
Expected: selected quotation is preloaded into the maker; save creates a new revision pending customer acceptance; the prior quote and agreed tracker amount remain unchanged until admin acceptance.
### QUO-012 — Existing quote: separate quote/alternative choice
Expected: independent quote without corrupting revision chain; link and price meaning clear.
### QUO-013 — Workflow RPC fails mid-save
Expected: quote/project/tracker/revision all roll back; retry creates no duplicates.
### QUO-014 — PDF/image export
Test long text, missing optional image, multiple images, non-ASCII. Expected: readable, no clipping; values match saved revision; failure isn't reported as success.
### QUO-015 — Image boundaries
Test supported formats/sizes, unsupported/corrupt image, QR replacement. Expected: limits enforced; failed replacement preserves prior image.
### QUO-016 — Mobile/keyboard quote form
Check 320/375px and keyboard-only operation. Expected: no page overflow; controls/focus/labels usable.

## E. Quote revisions and customer mind changes
Quote acceptance is implemented through the pending-revision workflow below. Pause, cancellation, and reopen features remain `NOT IMPLEMENTED`; do not simulate them by unsafe DB writes.

### CHG-001 — Customer accepts quote
Expected: admin acceptance marks the revision accepted; the tracker agreed total changes atomically; prior accepted revision and payment rows remain auditable.
### CHG-002 — Customer declines
Expected: declined/reason retained; quote history remains; tracker not deleted.
### CHG-003 — Quote expires/no response
Expected: pending/expired distinct from accepted/declined; follow-up doesn't alter quote values.
### CHG-004 — Scope change before payment
Expected: new revision/change order preserves prior sent quote; customer acceptance required before new total is agreed.
### CHG-005 — Higher total after deposit
Expected: old/proposed totals, paid-to-date and new balance displayed; no added work/payment silently assumed.
### CHG-006 — Lower total after deposit
Expected: block silent change; explicitly choose refund, customer credit, or approved retained amount; reconcile ledger.
### CHG-007 — Scope change after production starts
Expected: pause, preserve old approval, get new scope/price/time approval before resume, record work already done.
### CHG-008 — Customer asks to pause/wait
Expected: separate paused/waiting state with reason, responsible party, next follow-up, and resume stage; no reset to Inquiry.
### CHG-009 — Cancel before payment
Expected: cancelled outcome/reason/date, retain inquiry and quotations, not completed or deleted.
### CHG-010 — Cancel after deposit
Expected: explicit refund/retained amount; immutable original payments retained and ledger reconciles.
### CHG-011 — Cancel during/after production
Expected: record work completed, cancellation terms, material/file disposition, final refund/balance, approver.
### CHG-012 — Reopen completed order
Expected: explicit reason/resume stage or linked new tracker; never silently reset to Inquiry.
### CHG-013 — Delivery/payment-term exception
Expected: no silent bypass; documented policy, approver, reason, and outstanding amount.
### CHG-014 — New project/repeat order
Expected: distinct work history; old quote/payment data stays attached to old order.
### CHG-015 — Pending revision leaves current quote unchanged
Start with an accepted/saved quote of 2,060.00 and payment history; create a 2,187.00 revision. Expected: new quote is pending acceptance, old quote remains intact, tracker quoted amount and balance stay based on 2,060.00, and paid ledger rows are unchanged.
### CHG-016 — Accept higher revision after partial payment
Accept the pending 2,187.00 revision when net paid-to-date is below that amount. Expected: accepted quote becomes current; tracker total is 2,187.00; payment rows are unchanged; balance is 2,187.00 minus net paid-to-date.
### CHG-017 — Reject revision below paid-to-date
Attempt to accept a pending quote below the net payment-ledger total. Expected: acceptance fails with a reconciliation message; quote remains pending; tracker amount, stage, and all ledger rows are unchanged.
### CHG-018 — Acceptance authorization
Attempt acceptance as signed-out, viewer, and operator users, then as an active admin. Expected: only the admin can accept; failed attempts leave quotation, tracker, and payments unchanged.
### CHG-019 — Replace an already pending revision
Create a second revision from the pending revision. Expected: new revision is pending, previous pending revision is superseded, and the previously agreed tracker amount remains unchanged.
### CHG-020 — Reject stale or cross-project revision source
Try to revise a superseded/non-latest quote and submit a revision payload with a different customer or project identity. Expected: server rejects both; no extra quotation or tracker changes are committed.

## F. Payments, refunds, and ledger integrity

### PAY-001 — One valid payment
Expected: one immutable entry; tracker paid total equals signed ledger sum; balance = agreed quote minus net paid.
### PAY-002 — Multiple partial payments
Expected: separate dated entries; correct sum/balance after refresh.
### PAY-003 — Exact final balance
Expected: accepted once; net paid equals agreed total; balance zero.
### PAY-004 — Payment without quote/project link
Expected: rejected with clear message; no row changes.
### PAY-005 — Zero/negative/excess precision/oversized amount
Expected: rejected in UI and DB; no entry.
### PAY-006 — Payment exceeds remaining balance
Expected: reject; existing totals unchanged.
### PAY-007 — Same idempotency key and payload
Expected: original result returned; one ledger entry and one paid increment.
### PAY-008 — Same key, changed tracker/amount/date/details
Expected: key conflict rejected; original entry unchanged.
### PAY-009 — Retry after timeout/response loss
Expected: retry same request safely; no duplicate; UI confirms using same request ID.
### PAY-010 — Date/method/reference/note validation
Expected: date required; length limits enforced; invalid request creates no row.
### PAY-011 — Operator payment
Expected: permitted only to active operator/admin for eligible tracker; no unrelated tracker fields change.
### PAY-012 — Viewer/nonmember payment
Expected: UI and server reject; no financial change.
### PAY-013 — Non-admin refund/adjustment
Expected: reject in UI and server; no ledger change.
### PAY-014 — Admin refund missing reason
Expected: reject blank reason; valid reason creates separate refund row.
### PAY-015 — Refund/decrease greater than net paid
Expected: rejected; net never negative.
### PAY-016 — Partial/full refund
Expected: correct signed total/balance; original payment remains; refund independently auditable.
### PAY-017 — Adjustment increase/decrease
Expected: admin-only, reason required, positive amount; correct sign; decrease cannot make net negative.
### PAY-018 — Direct table mutation
Expected: browser-role insert/update/delete/truncate denied if ledger is RPC-only.
### PAY-019 — Pre-existing ledger/tracker mismatch
Expected: new payment blocked with reconciliation guidance; no silent repair/invented entry.
### PAY-020 — Payment races quote revision
Expected: serialize/validate against current accepted quote; no payment against stale total.
### PAY-021 — Opening balance with unknown date
Expected: null/unknown stays unknown; reporting does not invent a payment date.
### PAY-022 — Payment after quote total reduction below paid amount
Expected: cannot continue until credit/refund/retained-amount decision resolves the mismatch.

## G. Identity, links, history, and deletion

### INT-001 — Rename linked entities
Expected: stable IDs; tracker/project/quote/payment relationships intact; labels agree after refresh.
### INT-002 — Normalize names
Test case, whitespace, punctuation, accents, near-match names. Expected: documented normalization consistent; no accidental customer merge.
### INT-003 — Duplicate project creation
Expected: unique identity constraint prevents duplicates; concurrent creates resolve safely.
### INT-004 — Multiple trackers per project
Expected: relationships visible; rename/delete/link never changes the wrong tracker.
### INT-005 — Revision chain
Expected: correct supersedes relationship; no cycle, cross-project edge, duplicate revision number, or lost history.
### INT-006 — Quotation identity update with payments
Expected: update obeys payment/revision constraints; project links stay consistent.
### INT-007 — Quote totals
Expected: every stored total matches item arithmetic; displayed agreed/current total is explicitly defined.
### INT-008 — Paid totals
Expected: tracker paid amount equals net immutable ledger (opening, payment, refund, adjustment).
### INT-009 — No orphan links after delete/transfer
Expected: remaining quote/inquiry/payment references valid intended entities; transaction is atomic.
### INT-010 — Audit history
Expected: actor/time and useful before/after context for create/edit/rename/stage/payment/refund/cancel; no secret/private URL leakage.
### INT-011 — Delete unpaid/unlinked draft
Expected: only confirmed target removed; quote/project side effects explicit and no unrelated row removed.
### INT-012 — Delete tracker with payment history
Expected: DB rejects; UI explains; all rows remain.
### INT-013 — Delete tracker with inquiry but no payment
Expected: UI explains/blocks; RPC rejection leaves tracker and quotation links untouched.

## H. Concurrency, outages, storage, and recovery

### REL-001 — Two admins edit one tracker
Expected: stale update detected or conflict surfaced; no silent overwrite.
### REL-002 — Concurrent same-project/quote creation
Expected: uniqueness/transaction prevents duplicates and orphan quotes; conflict is recoverable.
### REL-003 — Concurrent transfer of same inquiry
Expected: one tracker/link; repeat is idempotent or safe conflict; no duplicate notes.
### REL-004 — Concurrent payments with same idempotency key
Expected: exactly one ledger row and one paid increment.
### REL-005 — Network fails before request reaches server
Expected: no phantom success; safe retry.
### REL-006 — Network fails after commit before response
Expected: confirm by stable ID/key; retry does not duplicate.
### REL-007 — File upload succeeds, tracker save fails
Expected: previous file remains linked; orphan removed or queued for cleanup; failure visible.
### REL-008 — File upload fails before DB save
Expected: tracker unchanged; no broken file path stored.
### REL-009 — Signed URL expires/access revoked
Expected: refresh private URL only after authorization; no public fallback.
### REL-010 — Tracker/quote/payment/membership query errors
Expected: visible error distinct from empty data; dependent actions disabled.
### REL-011 — Auth result arrives after user/account switch
Expected: stale membership result cannot unlock another user's controls.
### REL-012 — Required RPC/migration is absent
Expected: clear safe error and dependency reported; no direct-table workaround.
### REL-013 — Browser reload after a successful but unconfirmed write
Expected: existing record is found; no duplicate submission on refresh/retry.
### REL-014 — Partial failure across rename, upload, and tracker save
Expected: DB changes atomic; prior file preserved; new file cleanup retryable and visible.

## I. UX, accessibility, and regression

### UX-001 — Loading/empty/no-match/error states
Expected: four states are distinguishable; errors never say “no records.”
### UX-002 — Validation feedback
Expected: field-specific correction, invalid input retained where useful, no success message on failure.
### UX-003 — Destructive confirmation
Expected: delete/clear action explains impact; cancel confirmation performs no mutation.
### UX-004 — Financial summary clarity
Expected: accepted quote/revision, paid-to-date, refunds/adjustments, balance are labeled and reconcile.
### UX-005 — Activity/history visibility
Expected: quote decisions/revisions, stage changes, payments/refunds and edits distinguishable; notes not sole evidence.
### UX-006 — Keyboard/screen-reader usability
Expected: labels, accessible names, focus states, error announcements, dialog controls and tab order work without mouse.
### UX-007 — Responsive layouts
Check 320/375/768/desktop; long names/notes/tables. Expected: no unintended horizontal page overflow and controls remain usable.
### UX-008 — Refresh/back/reopen/deep link
Expected: no duplicate saves; correct view restored; stale forms handled safely.
### UX-009 — PDF matches saved revision
Expected: fields, items, totals, dates, terms, payment instructions and images match that exact revision.
### UX-010 — Sensitive data absent from artifacts
Expected: console, screenshots, traces, and report contain no secrets, real customer data, or signed URLs.

## J. Final report required from the agent

1. Environment proof and safety confirmation; never disclose secret values.
2. Pages, RPCs, migrations, role policies inspected.
3. Counts by PASS / FAIL / BLOCKED / NOT IMPLEMENTED / NOT RUN.
4. Each failure: test ID, severity, steps, expected/actual, evidence, data impact, minimal safe fix.
5. Each missing feature: test ID, product decision needed, expected safe behavior; do not implement without authorization.
6. Synthetic data integrity: item total vs quote total; accepted quote vs tracker amount; tracker paid vs signed ledger; duplicate/orphan links.
7. Role matrix for signed-out/viewer/operator/admin/owner.
8. Browser, accessibility, responsive, and console outcomes.
9. Cleanup performed or blocked; synthetic IDs only.
10. Label status accurately: `repository verified`, `live verified` only in approved non-production staging, `conversation-reported`, or `not yet verified`.
