# PinoyProto 3D system overview

**Purpose:** a reference map for the owner and future coding agents. Read this before changing connected services or server behavior.

**Last reviewed:** 2026-11-30 (Asia/Manila)
**Scope:** repository inventory and architecture. Current account-specific security findings belong in the local-only, git-ignored `docs/private/SYSTEM_AUDIT.md` when present. Do not copy that file into public pages, commits, or messages to third parties.

## At a glance

```mermaid
flowchart LR
  Browser[Owner or staff browser]
  Customer[Customer browser]
  Pages[GitHub Pages<br/>static HTML, CSS, JS]
  Auth[Supabase Auth]
  DB[(Supabase Postgres<br/>business data, RLS)]
  Inquiry[customer-inquiry<br/>Supabase Edge Function]
  Turnstile[Cloudflare Turnstile]
  CF[Cloudflare DNS, Access, Tunnel]
  Studio[Selkies Bambu Studio<br/>Docker container]
  Control[Bambu control API<br/>127.0.0.1:8788]
  Watchdog[15-minute idle watchdog]
  Orca[OrcaSlicer API<br/>port 8787, development setup]

  Browser --> Pages
  Pages --> Auth
  Pages --> DB
  Customer --> Pages
  Customer -->|inquiry + token| Inquiry
  Inquiry -->|server-side verification| Turnstile
  Inquiry -->|server-side insert| DB
  Browser -->|member read / admin status update| DB
  Browser -->|Studio hostname; Access gate| CF
  CF -->|tunnel route| Studio
  CF -->|/api/bambu/* route| Control
  Control -->|verify bearer with| Auth
  Control -->|narrow start / stop / status / sessions| Studio
  Watchdog -->|stop after 900 idle seconds| Studio
  Pages -. estimator currently calls localhost .-> Orca
```

## Component inventory

| Component | Responsibility | Where to inspect |
|---|---|---|
| Root `index.html` | Local source-tree redirect to `customer/index.html`; the Pages workflow uses the customer page directly | `index.html`; `.github/workflows/deploy-pages.yml` |
| `customer/index.html` | Customer-facing homepage with interactive sample-model preview; staged as the published root `index.html` | `customer/index.html` |
| `customer/inquiry.html` | Public quote inquiry form; staged as the published root `inquiry.html` | `customer/inquiry.html` |
| `tools/index.html` | Internal production workspace shell, navigation, shared admin sign-in | `tools/index.html` |
| `tools/*.html` | Dashboard, customer tracker, feedback renderer, quotation tools, Bambu Studio status/power screen | `tools/` |
| `assets/` | Shared site CSS, JS, fonts, images, templates, and 3D model assets | `assets/` |
| GitHub Pages workflow | Publishes the static website on pushes to `main` or manual dispatch | `.github/workflows/deploy-pages.yml`; stages `customer/index.html` as root `index.html`, `customer/inquiry.html` as root `inquiry.html`, plus `assets/` and `tools/` |
| Supabase Auth | Website sign-in and session handling | Browser-side integration in the website; server validation in `server/bambu-control/main.py` |
| Supabase Postgres | Business quotations, trackers, projects, payments, inquiries, memberships, and audit events | Database schema and policy changes are under `supabase/migrations/` |
| `customer-inquiry` Edge Function | Public inquiry validation, Turnstile verification, rate limiting, and server-side queue insertion | `supabase/functions/customer-inquiry/`; secrets stay in Supabase Function secrets |
| `customer-inquiry-upload` Edge Function | Validates print-file metadata and Turnstile, then issues short-lived upload links for a private inquiry-file bucket | `supabase/functions/customer-inquiry-upload/`; files stay private in Supabase Storage |
| Filament inventory | Admin-managed whole-spool stock; customers can read only available color names and swatches through a public Edge Function | `tools/filament-inventory.html`; `supabase/migrations/20261129170532_filament_inventory_with_initial_matte_black.sql`; `supabase/functions/available-filament-colors/` |
| Cloudflare DNS / Access / Tunnel | Public Studio hostname, Access sign-in, tunnel to local services | Live account state can change; inspect Cloudflare before relying on a past scan |
| Bambu Studio desktop | Browser-streamed Linux desktop in Docker | `server/bambu-studio/`; deployed topology must be checked on Proxmox |
| Bambu control API | Admin-only status, session list, start, and stop actions | `server/bambu-control/` |
| Idle watchdog | Detects active desktop connections and stops only Docker after 15 idle minutes | `server/bambu-control/pinoyproto-bambu-idle-watchdog*` |
| OrcaSlicer API | Headless model slicing for estimator time/material metadata | `server/main.py` and `server/README.md` |

## Local website preview

Serve the repository root with a local static-file server and open `/` or `/index.html`; opening pages with `file://` does not provide a usable website origin. The root `index.html` redirects to `customer/index.html`, allowing the customer page, shared assets, inquiry page, and tools navigation to resolve from the source tree. This redirect is local-preview support only: the Pages workflow stages `customer/index.html` as the published root `index.html`. The `available-filament-colors`, `customer-inquiry`, and `customer-inquiry-upload` function sources permit HTTP(S) loopback origins (`localhost` and `127.0.0.1`) for local previews, in addition to the production website origins. Local inquiry submissions still require the matching Turnstile hostname configuration and deployed backend resources.

## Public hostname and tunnel map

Cloudflare live state and Supabase live state are intentionally kept out of this generally shareable overview. Check the local-only audit file for the latest scan and its verification date. Never record account tokens, passwords, private keys, user email lists, or database rows in either file.

## Request and data flows

### Website login and business tools

1. Browser loads the static GitHub Pages site.
2. Frontend uses Supabase Auth for the signed-in session.
3. Business tools read/write Postgres tables through the Supabase client; RLS is the database authorization layer.
4. Roles in the local migrations are `owner`, `admin`, `operator`, and `viewer`. Intended policy: members read, operators create, owners/admins update/delete sensitive business records.
5. Tracker deletion uses the admin-only `delete_customer_tracker` RPC so quotation unlinking and tracker deletion are one transaction. It refuses to delete a tracker with payment-ledger history. Tracker identity renames use an admin-only RPC that renames the canonical project row in place, preserving quotation and immutable payment references; ambiguous or shared project identities are rejected, and direct project-link changes are blocked while related records exist. Quotation identity edits use an admin-only transaction to keep quotation labels, `project_id`, and `tracker_id` aligned with the current tracker, and rename that tracker/project in place. Revised quotations remain pending without changing the agreed tracker amount until an admin accepts them; acceptance checks paid-to-date from the ledger and preserves all payment rows. The Dashboard joins through those IDs, uses the current accepted quotation total, and derives tracker-paid and monthly totals from the payment ledger. Apply the required migrations before publishing the updated tools.
6. Customer Tracker offers Board, Table, Inquiries, and Archived views with shared search and filters. Archiving is a soft hide, not deletion: `archived_at` and a required reason are stored on the tracker, while quotations, payment-ledger rows, inquiry links, and audit history remain intact. The workflow migration also adds an admin-managed production checklist (up to 100 tasks) and delivery method/reference fields. `production_status` separately tracks Pending, In production, and Completed after a payment is recorded; the lifecycle stage remains independent. Tracker updates continue through the existing RLS and audit triggers. Apply `20261204000000_customer_tracker_workflow_archive.sql` before using archive, checklist, or delivery fields, and apply `20261204010000_customer_tracker_production_status.sql` before using production statuses.

### Customer inquiry intake

1. The public inquiry form requests short-lived signed upload URLs from `customer-inquiry-upload` for optional STL, OBJ, STEP, 3MF, and ZIP files (up to five attachments, 100 MB each) and one optional PNG, JPG, or WebP reference image (10 MB). Selecting a modelling service automatically activates its single reference-image paste target. The server validates file metadata, website origin, publishable key, Turnstile, and a hashed-IP upload rate limit before creating upload URLs.
2. Customers upload directly to the private `customer-inquiry-files` Storage bucket. The inquiry function verifies the stored objects and records their private paths and file names with the inquiry; it does not make files public.
3. The `customer-inquiry` function checks the allowed website origin and publishable key, validates the fields and uploaded objects, and verifies the single-use Turnstile token with Cloudflare using the server-only secret.
4. Selected filament colors are checked against the current positive-stock inventory before a separate private hashed-IP submission rate limit is checked and the function inserts into `customer_inquiries` with its server-side Supabase key.
5. The Customer Tracker queue reads inquiries and creates temporary signed download links for uploaded files for active business members. Inquiry cards are collapsed until clicked, and the queue is internally scrollable when it grows. Admins transfer inquiries through the `transfer_customer_inquiry_to_tracker` database function. It locks the inquiry and canonical project identity, reuses one matching tracker or creates one at the `Inquiry` stage, records the inquiry details, links `customer_inquiries.tracker_id`, and closes the inquiry in one transaction. Concurrent transfers of the same inquiry are idempotent; ambiguous duplicate trackers are rejected. The foreign key prevents deleting a tracker that still has linked inquiries. Admins can permanently delete an inquiry through an admin-only function; it removes the inquiry row and queues its uploaded private files for cleanup without deleting a linked tracker or copied notes. Customer Tracker retries pending file cleanup through the storage API; RLS limits that delete policy to active admins and the inquiry-file bucket. Direct browser DELETE on inquiry rows remains unavailable, and anonymous users cannot read inquiry rows or private files.

The inquiry schema, upload bucket, functions, and queue are repository implementations. Before accepting live inquiries, verify the production table, private bucket, function deployments, and Turnstile configuration. Reconcile migration history before applying migrations; configure the public Turnstile site key and private secret, then deploy `customer-inquiry`, `customer-inquiry-upload`, and `available-filament-colors`. A deployment or preflight alone does not prove that submissions work: verify one fresh-token submission and rejection of a replay. The 100 MB bucket limit also depends on the project's global Storage limit and plan.

### Filament inventory and customer color choices

The Filament Inventory tool is available to business admins through the seller workspace. It stores color names, hex swatches, and whole-spool quantities in `public.filament_inventory`; RLS restricts browser-role access to business admins. The public `available-filament-colors` Edge Function uses a server-side key and returns names and swatches for colors with positive stock, never quantities. It allows only the production website origins and HTTP(S) loopback development origins; `file://` pages are rejected. The customer inquiry page uses that list for its color picker, and `customer-inquiry` checks selected colors against current stock before saving, rejecting stale or fabricated choices.

The customer color picker depends on both the inventory table and the public color function. Inquiry acceptance additionally depends on the server-only Turnstile secret and a successful live submission/replay test; consult the local-only system audit for current deployment status.

### Bambu Studio remote desktop and controls

1. Browser opens `studio.pinoyproto3d.stream` in a separate tab.
2. Cloudflare Access authenticates that route.
3. Cloudflare Tunnel sends desktop traffic to the local Studio origin on port 3001.
4. Website status/power calls go to `/api/bambu/*`; the tunnel forwards those to the local control API on port 8788.
5. The API verifies the Supabase bearer session with Supabase Auth, then enforces a server-side admin email allowlist.
6. API invokes a fixed root-owned wrapper using `sudo -n`; allowed wrapper actions are `status`, `watch`, `sessions`, `start`, and `stop` for the `bambu-studio` container only.
7. The sessions helper queries Selkies `/api/sessions`. The website can display connection count, connected-since, transport/role/display, RTT, and watchdog countdown. It does not obtain a client MAC address from this route.
8. The idle watchdog samples established TCP connections to port 3001 every 30 seconds. With no active connection for 900 seconds, it gracefully stops Docker container `bambu-studio`; it does not stop LXC 101 or Proxmox.

### Price Estimator / OrcaSlicer

The local backend accepts `POST /api/slice` and `GET /health` on port 8787. It shells out to the OrcaSlicer CLI and extracts generated G-code metadata. The repository README says the estimator calls `http://localhost:8787/api/slice`; that means remote users need their own local service or a deliberate authenticated remote deployment. Do not silently expose this API publicly: model uploads and resource usage need authentication, limits, and a deployment design first.

## Security principles

- Supabase RLS and role checks must protect business tables. Permissive PostgreSQL policies combine with OR semantics; always inspect all existing policies, expressions, and grants before altering access.
- The customer inquiry table must remain inaccessible to anonymous database clients. Validate Turnstile on the server and keep its secret and Supabase secret/service-role keys out of browser code.
- The Bambu control API must verify a valid Supabase bearer session and a server-side admin allowlist.
- Keep the root-owned Bambu command wrapper limited to the named Docker container; do not give the website API general shell or Proxmox credentials.
- Keep Cloudflare Access in front of the remote desktop. Do not publish the direct desktop port through router port forwarding.
- Keep credentials in environment/configuration stores on the host, not in browser code, source control, or deployment artifacts.
- The GitHub Pages artifact must include only `index.html`, `inquiry.html`, `assets/`, and `tools/`.

## Proxmox / LXC state

Proxmox cannot be verified from this repository. Use the read-only collector at `server/diagnostics/proxmox-readonly-audit.sh` on the host and record any fresh status only in the local-only audit file. Do not mistake a running LXC for a running Docker application.

The collector avoids printing environment variables, credentials, tunnel tokens, and container configuration secrets:

```bash
bash /root/proxmox-readonly-audit.sh
```

Copy `server/diagnostics/proxmox-readonly-audit.sh` from this repository to `/root/proxmox-readonly-audit.sh` on Proxmox first. Review its output for local addresses before sharing it outside your private chat.

## Repository map

```text
index.html                         Local-preview redirect to the customer homepage
customer/index.html                Customer homepage source; staged as published root index.html
tools/index.html                   Production workspace shell and central admin sign-in
tools/                             Independent static tool pages
assets/css, assets/js, assets/...  Shared design system and website assets
server/main.py                     OrcaSlicer FastAPI backend
server/bambu-control/              Bambu status/session/start/stop API and watchdog
server/bambu-studio/               Example Compose config and setup notes
supabase/migrations/               Business schema, role/RLS model, hardening migrations
.github/workflows/deploy-pages.yml GitHub Pages publication boundary
.cursor/rules/                     Repo-persistent Cursor guidance
.cursor/skills/                    Site-specific implementation skills
AGENTS.md                           Repo instructions for AI coding agents
docs/SYSTEM_OVERVIEW.md             This architecture and audit reference
```

## Operational checklist

### Normal Bambu Studio usage

1. Sign into the website admin account.
2. Check the Bambu Studio status and current desktop connections in the Bambu Studio page.
3. Start the Studio Docker app if stopped; open its Cloudflare-protected hostname in a separate tab.
4. When finished, stop it manually or let the 15-minute disconnected-desktop watchdog stop only that Docker app.

### If the public Studio hostname fails

1. Check the Cloudflare tunnel status and active connector.
2. On LXC 101, check `docker ps` for `cloudflared` and `bambu-studio`.
3. Confirm the intended origin ports are listening: 3001 for the desktop and 8788 for the control API.
4. Check Cloudflare Access login/policy if the tunnel is healthy but auth denies access.
5. Do not expose port 3001 or 8788 on the public router as a workaround.

### Before database policy changes

1. Review existing live policies and table grants, not just migration file names.
2. Remove old permissive policies explicitly in a new reviewed migration.
3. Verify anon cannot read or write customer data and verify each authenticated role's intended actions.
4. Run Supabase security/performance/health advisors.
5. Record whether the migration was applied to production. Reconcile the live history with the local migration sources before using `db push`; never replay migrations based only on filenames or assumptions about the history table. See `supabase/README.md` and the local-only system audit for migration status.

## Keep this map current

When infrastructure changes, update this document with stable architectural facts and update the local-only audit with live state/findings. Add a verification date and say how the fact was checked. Do not add credentials, personal identifiers, database rows, or unneeded private network details.
