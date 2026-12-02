# Customer Tracker + Quotation Test Progress

**Updated:** 2026-12-03 02:31 (+08:00)
**Source suite:** [customer-tracker-quotation-agent-test-cases.md](./customer-tracker-quotation-agent-test-cases.md)
**Overall:** Incomplete. The source suite contains 143 manual cases after adding INQ-010; no complete case-by-case pass count is available. Partial checks below are not full-case passes.

## Environment and safety

- The local preview used the production backend. The user explicitly authorized production testing, so writes were limited to the synthetic `QA-CTQ-20261203-0154` fixture.
- This was not isolated staging; under the source suite's reporting rule, do not label these results `live verified`.
- No migrations were applied and no deployment was performed. The preview server was stopped after testing.
- The fixture remains in production because it has payment history. Do not delete it or mistake it for customer data.

## Checks completed or observed

### Directly checked in this run

- **Quotation revision flow (QUO-011; partial):** Saved revision `2026-00012`. Saved Quotations displayed both `2026-00011` and `2026-00012`. A read-only query found two linked quotations, revisions 1–2, one supersedes link, and matching line-item totals. Full immutability and all revision-chain edge cases were not tested.
- **Revision history (INT-005; partial):** The revision link and history were present. Cycles, cross-project links, and duplicate revision-number cases were not exercised.
- **Tracker/transaction latest-quote selection:** Found that these pages could select an arbitrary linked quotation. Updated them to order by `created_at` and `revision_number`; browser checks then showed `2026-00012` on the tracker and the expected transaction financial summary. This fix is local and not deployed.
- **QA fixture integrity:** Tracker stage `Completed`; quoted amount `250.25`; paid amount `250.25`; six ledger entries net to `250.25`; two quotations; item totals match stored totals.
- **Code checks:** Inline JavaScript parsing passed for the updated tracker and transaction pages. `git diff --check` passed for those files.

### Reported by the prior test handoff; not re-run in this update

These are evidence of individual checks, not certification of every assertion in each case:

- **Quotation inputs and rendering:** QUO-001/002/003/004/007/008/009 (including arithmetic, input boundaries, literal text, quote numbering, and suggestions).
- **Tracker/search/error/delete UI:** TRK-010, partial UI checks for TRK-013 and INT-012, plus REL-010 and UX-001.
- **Responsive layout:** UX-007 at 320/375/768/1280 px; a 320 px overflow was fixed in [quotation-maker.html](../tools/quotation-maker.html).
- **Payments:** Prior checks exercised payments, refund, adjustment, and rejected overpayment/over-refund attempts. Exact case-by-case outcomes were not preserved in the handoff, so these are not counted as full case passes.
- **Stage regression:** STG-016 was checked in the UI; the local UI guard prevents returning a later-stage tracker to Inquiry. Database enforcement remains unverified.
- **Inquiry deletion (INQ-010):** Implemented locally after this report's initial test run with an admin-only delete RPC and retryable private-file cleanup; not yet exercised because its migration is unapplied.

The prior handoff says 18 case IDs were exercised, but does not name all 18. Unnamed IDs are not inferred as passed here.

## Still to test or blocked

- **Access and roles (AUTH-001–008, PAY-011–013):** Need signed-out, viewer, operator, inactive-member, and nonmember test accounts. Direct unauthorized mutation and session-expiry checks remain untested.
- **Inquiry workflows (INQ-001–010):** Transfer retries, ambiguity, invalid input, file limits/access, and delete interactions need isolated synthetic fixtures and safe storage tests.
- **Tracker CRUD and lifecycle (TRK-001–014, STG-001–020):** Only selected UI checks were performed. Create/edit boundaries, rename collisions/atomicity, stale edits, full stage paths, and database-level regression checks remain incomplete.
- **Quotation validation and export (QUO-001–016):** Full quantity/price boundaries, tampered-total rejection, workflow rollback, PDF/image behavior, and keyboard-only operation remain incomplete. Tampered totals were not submitted to production because a missing server check could persist inconsistent data.
- **Customer change/cancellation (CHG-001–014):** Acceptance, decline, pause, cancellation, scope changes, and reopen paths need product behavior confirmation and safe staging fixtures.
- **Payments and ledger (PAY-001–022):** Role restrictions, idempotency/retry, direct table mutation, mismatch reconciliation, concurrency, and quote/payment races remain untested. Existing QA ledger entries are permanent.
- **Identity/history (INT-001–013):** Rename, normalization, duplicate-project, shared-project, audit completeness, and full deletion/orphan checks remain incomplete.
- **Reliability (REL-001–014):** Concurrent sessions, network loss around commit, storage failures, signed-link expiry, and partial-failure recovery require staging and fault-injection controls.
- **Accessibility/regression (UX-002–010):** Keyboard/screen-reader behavior, destructive dialogs, history clarity, PDF matching, and artifact leakage checks remain incomplete.

INQ-010 is a new case and is **not yet verified**. It covers admin-only deletion, confirmation cancellation, private attachment cleanup/retry, preservation of linked tracker data, and explicit handling of partial failures.

## Local changes requiring separate release approval

- [customer-tracker.html](../tools/customer-tracker.html) blocks the UI transition back to Inquiry; [transaction-records.html](../tools/transaction-records.html) and the tracker now choose the latest linked quotation deterministically.
- [20261203000000_validate_quotation_items.sql](../supabase/migrations/20261203000000_validate_quotation_items.sql), [20261203010000_prevent_tracker_return_to_inquiry.sql](../supabase/migrations/20261203010000_prevent_tracker_return_to_inquiry.sql), and [20261203020000_admin_delete_customer_inquiry.sql](../supabase/migrations/20261203020000_admin_delete_customer_inquiry.sql) are local and unapplied. Production enforcement of those rules is **not yet verified**.
- No production migration or deployment is included in this test run.

## Recommended next run

Use an isolated non-production staging backend with separate role accounts, disposable fixtures, and network/storage fault-injection controls. Then record one explicit status and evidence entry for every case ID in the source suite; do not promote partial checks to PASS.
