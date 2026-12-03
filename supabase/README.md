# Supabase migrations

Apply migrations in filename order with the Supabase CLI or the SQL editor.

## Production migration history

On 2026-11-30, the production migration history was reconciled in Supabase. The live migration list now includes the eight `20261118` baseline migrations, the three `20261129` business-hardening migrations, the four inquiry migrations (`20261129130000` through `20261129160000`), the filament inventory migration, and `20261130180000_customer_inquiry_upload_rate_limit.sql`.

`20261130100000_atomic_customer_tracker_delete.sql` remains pending. The local `20261130200000_atomic_customer_inquiry_transfer.sql` migration depends on it, and the `20261130210000_atomic_customer_tracker_project_rename.sql`, `20261130220000_atomic_quotation_identity_edit.sql`, and `20261130230000_dashboard_authoritative_payment_summary.sql` migrations are also repository-only. Reconcile the remote migration history before applying pending migrations in order; never replay migrations or infer production state from filenames alone.

## Full business model

Apply `migrations/20261118000000_full_business_model.sql` once. It:

- Creates stable `projects` records and backfills them from existing quotations and trackers.
- Adds project links, quotation status, revision numbers, totals, and superseded-quotation links.
- Creates a `payments` ledger without removing the existing tracker payment summary.
- Creates `audit_events` and database triggers for projects, quotations, trackers, and payments.
- Enables authenticated-only access to the new tables.

## Enterprise hardening

Apply `migrations/20261118010000_enterprise_hardening.sql` after the business-model migration. It:

- Adds `team_members` roles (`owner`, `admin`, `operator`, `viewer`) and restricts business data to active members.
- Records actor and update timestamps at the database layer instead of trusting browser input.
- Adds quotation revision integrity and idempotent payment-source keys.
- Redacts model-file URLs and large quotation payloads from audit snapshots.
- Converts customer model files to private storage with expiring signed links.

Existing authenticated users are seeded as owners during this transition. Review `team_members` afterward and reduce each user's role to the minimum required access.

## Admin-only updates

Apply `migrations/20261118020000_admin_only_updates.sql` after the enterprise-hardening migration. Operators can still create quotations, trackers, projects, and payment entries, but only owners and admins can update existing quotations, trackers, or projects. The customer tracker also hides edit/update/delete controls for non-admin users.

Apply `migrations/20261118030000_quotation_sync_rpc.sql` afterward. The quotation maker uses this controlled function to create or link the project and tracker and save quotation revisions. This automatic workflow synchronization is permitted for operators; manual record updates remain admin-only.

Apply `migrations/20261118040000_tracker_keys.sql` and `migrations/20261118050000_payment_idempotency.sql` after the workflow RPC. They add the tracker business-key columns required by synchronization and a PostgREST-compatible unique payment key required for idempotent payment upserts.

Apply `migrations/20261118060000_remove_legacy_public_policies.sql` after the payment migration. It removes legacy anonymous quotation and tracker policies that would otherwise combine with the enterprise policies through PostgreSQL's permissive OR behavior. After this migration, unauthenticated users cannot read or create business records.

Apply `migrations/20261118070000_atomic_quotation_workflow.sql` after the legacy-policy cleanup. The quotation maker sends the quotation payload to one transactional security-definer function that creates the quotation, project, tracker, and revision linkage together. Any failure rolls back the complete workflow instead of leaving an orphan quotation. The previous two-step synchronization RPC is no longer executable by authenticated clients.

Apply `migrations/20261129082131_payment_ledger_integrity.sql` after the atomic quotation workflow. It imports any tracker-paid amounts missing from the ledger as opening balances with no invented payment date, makes payment rows append-only, prevents direct edits to tracker paid totals, and adds an idempotent transaction for recording payments, refunds, and admin adjustments. The migration stops with an explicit error if historical linked ledger totals exceed a tracker total or a legacy payment cannot be linked to exactly one tracker; reconcile that data before retrying.

After this migration, authenticated clients can read payment history but cannot insert, update, delete, or truncate ledger rows directly; payment changes must use the guarded RPC.

Deploy the updated Customer Tracker page before applying the payment-ledger migration. The old page writes cumulative totals directly; the migration intentionally rejects those writes. The updated page records each payment separately and uses the database transaction for both ledger entries and tracker totals.

## Business workflow access hardening

Apply `migrations/20261129082917_business_workflow_access_hardening.sql` after the payment-ledger migration. It removes legacy quotation mutation policies and narrows execution privileges for business workflow and membership functions.

Apply `migrations/20261129083048_business_table_privilege_cleanup.sql` after the access-hardening migration. It removes table privileges that browser roles do not need, including `TRUNCATE`.

These migrations change database access. Inspect the live policies, grants, function dependencies, and migration history before applying them, then verify the intended anonymous, member, operator, admin, and owner behavior.

The migration is designed to preserve existing records. Review the generated project list before deleting or merging any duplicates.

```powershell
npx supabase db push
```

Before applying, verify the target project's migration history matches its actual schema. If objects were created manually or the history is missing/out of sync, stop and reconcile the migration baseline before running `db push`; do not replay old migrations or copy fragments into production. Apply each migration exactly once through the reviewed migration history.

## Quotation item validation

Apply `migrations/20261203000000_validate_quotation_items.sql` after the pending business-workflow migrations in filename order. It validates quotation item quantities, unit prices, and totals in a database trigger so invalid values cannot bypass browser validation through direct table writes or the quotation workflow RPC.

Apply `migrations/20261203030000_quotation_revision_acceptance.sql` after the earlier pending migrations and before publishing the updated Quotation Maker, Saved Quotations, Customer Tracker, or Dashboard pages. The revision RPC preserves the currently agreed tracker amount while a new version awaits acceptance, and the admin-only acceptance RPC checks the immutable payment ledger, rejects a revised total below paid-to-date, then updates the agreed amount and marks the prior accepted version superseded. It never rewrites payment entries. A `Paid Fullpayment` tracker is returned to `Paid Downpayment` if the accepted total now exceeds paid-to-date. Reconcile remote migration history and verify policies and grants before applying; do not infer production state from this file.

## Customer Tracker production status

Apply `migrations/20261204010000_customer_tracker_production_status.sql` after `migrations/20261204000000_customer_tracker_workflow_archive.sql` and before publishing the updated Customer Tracker. It adds a constrained `production_status` field (`Pending`, `In production`, or `Completed`) independent of the tracker lifecycle stage. Existing `In production`, `For delivery`, and `Completed` stages are backfilled to their corresponding production status; the page presents the old production stage as a payment stage plus its separate status. The migration does not change RLS policies or grants. Reconcile remote migration history and verify the live schema before applying; this repository migration is not evidence that production has it.

## Customer inquiry intake

The customer form writes to `public.customer_inquiries` through the `customer-inquiry` Edge Function. Anonymous users have no table read or write grants. The function validates the form, verifies Cloudflare Turnstile server-side, applies the private rate limit, and inserts through the server-side Supabase key. Active business members can read the queue in Customer Tracker; only admins can update inquiry status or invoke the inquiry-delete workflow. Browser roles do not receive direct inquiry-row DELETE permission.

Apply `migrations/20261130200000_atomic_customer_inquiry_transfer.sql` after the pending atomic tracker-delete migration and the inquiry upload rate-limit migration. It backfills unambiguous legacy note markers into `customer_inquiries.tracker_id`, adds a restrictive foreign key, and replaces the browser's multi-write transfer with an idempotent admin-only transaction. Deploy the migration before publishing the updated Customer Tracker page. The RPC serializes transfers by inquiry and project identity and rejects ambiguous duplicate trackers rather than choosing one.

Apply `migrations/20261203020000_admin_delete_customer_inquiry.sql` after the inquiry table, private upload bucket, and inquiry-transfer migrations. It adds admin-checked deletion and cleanup RPCs backed by a private retry queue, while keeping direct inquiry-row DELETE unavailable to browser roles. Its storage DELETE policy is scoped to the private inquiry-file bucket and active admins. The Customer Tracker confirmation warns that uploaded files are removed while any linked tracker and copied notes remain. Do not publish the updated page before applying the migration; inspect and verify the live grants and policies first.

Apply `migrations/20261130210000_atomic_customer_tracker_project_rename.sql` after the inquiry-transfer migration. It adds an admin-only identity-rename transaction that preserves the canonical project ID, so linked quotation revisions and immutable payment entries remain attached. It also blocks direct project-ID reassignment when a tracker has linked quotations or payment history, and rejects renames that would merge a shared or existing project identity. Publish the updated Customer Tracker page only after applying the migration.

Apply `migrations/20261130220000_atomic_quotation_identity_edit.sql` after the tracker project-rename migration. It atomically updates quotation labels/date and their project/tracker links, renaming the currently linked tracker and canonical project in place. If a quotation has no tracker link, an exact unique tracker must match the new labels; it will not silently create or detach a tracker. Project changes that conflict with payment history or quotation revision chains are rejected. Publish the updated Quotation Records page only after applying this migration.

Apply `migrations/20261130230000_dashboard_authoritative_payment_summary.sql` before publishing the updated Dashboard. It exposes business-member-only, ledger-derived totals per tracker and monthly cash flow; the Dashboard uses canonical project relations and quotation `total_amount` values instead of name matching, item recalculation, or tracker payment totals.

After reconciling the project's migration history and applying the business workflow hardening and privilege-cleanup migrations above, apply `migrations/20261129130000_customer_inquiries.sql`, `migrations/20261129140000_customer_inquiry_submission.sql`, `migrations/20261129150000_customer_inquiry_service_offers.sql`, and `migrations/20261129160000_customer_inquiry_file_uploads.sql` in filename order. The service-offers migration updates allowed labels to match the form. The file-uploads migration adds the uploaded-file metadata and private storage bucket; apply it before accepting inquiries that include uploaded files. The form supports up to five total private attachments: STL, OBJ, STEP, 3MF, and ZIP files up to 100 MB each, plus at most one optional PNG, JPG, or WebP reference image up to 10 MB. Selecting a modelling service automatically activates the single reference-image paste target. Configure the Turnstile site key for `pinoyproto3d.stream` and `www.pinoyproto3d.stream`, set `TURNSTILE_SECRET_KEY` in Supabase Edge Function secrets, and deploy both `customer-inquiry` and `customer-inquiry-upload`. The form's public Turnstile site key belongs in the `turnstile-site-key` meta tag in `customer/inquiry.html`; it is not a secret. The secret key must never be added to that page or committed to the repository.

`supabase/config.toml` disables JWT verification for this public function. This is intentional: the function separately checks the website origin and publishable API key, validates a single-use Turnstile token, and enforces the rate limit before saving. Do not grant anonymous access to the inquiry table as a workaround for a function failure.

After those inquiry migrations, apply `migrations/20261129170532_filament_inventory_with_initial_matte_black.sql`. It creates whole-spool inventory with browser-role access restricted to admins. Then apply `migrations/20261130180000_customer_inquiry_upload_rate_limit.sql` before deploying the updated `customer-inquiry-upload` function; it gives upload preparation its own private hashed-IP rate limit so attachment batches do not consume the separate inquiry-submission quota. Deploy `available-filament-colors`, `customer-inquiry`, and `customer-inquiry-upload` with the updated customer page: the public availability function returns only color names and swatches for positive-stock rows, and inquiry submission rechecks each selected color against current stock. Customers never receive the spool quantities. These public functions independently check the allowed production origins, HTTP(S) loopback development origins (`localhost` and `127.0.0.1`), and publishable API key as applicable. `file://` pages remain disallowed. For local submission tests, configure the Turnstile site key and server secret for the loopback hostnames too.

Deployments must keep `verify_jwt = false` for the two public inquiry functions; each function performs its own origin, publishable-key, Turnstile, and rate-limit checks. A successful deployment or preflight is not an end-to-end submission test: configure `TURNSTILE_SECRET_KEY` in Supabase Function secrets, then verify a fresh-token submission and rejection when that token is replayed. Keep the secret out of browser code and the repository.
