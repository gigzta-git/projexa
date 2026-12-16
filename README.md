# Projexa

Projexa is a starting point: a multi-tenant Rails 8.1 application with accounts,
organizations and an admin area, and nothing else on top. People create their own
organization at `/sign_up`, become its admin, and invite their team; admins manage
those people; a platform super admin can see every organization.

Everything else — inspections, forms, lists, sites, plans, billing — has been
removed. This is the base to build the next product on.

## What is in the box

- **Accounts**: sign up, sign in (email or username), sign out, password reset,
  email verification, invitations, account settings, avatars.
- **Organizations**: sign-up creates one with its first admin, and the platform super
  admin can create one the same way (organization + invited first admin). Each
  organization owns its people, its timezone and its logo.
- **Admin area** (`/admin`): dashboard, user management (create, edit, role, invite,
  resend, delete), a searchable activity trail, organization settings
  (name, timezone, logo), and — for the platform super admin — the list of
  organizations plus "New organization".
- **Platform super admin**: seeded once, belongs to no organization. Creates an
  organization and its first admin in one step (the admin is invited by email and
  sets their own password), and sees every organization.
- **Infrastructure**: Active Storage (avatars/logos through the app's own guard),
  Solid Queue/Cache/Cable, audit trail, login throttling and bot blocking, Tailwind
  + Hotwire.

## Setup

```sh
bin/setup            # bundle install, db:prepare
bin/dev              # Rails + Tailwind watcher
```

System dependency: **poppler** (`pdftotext`) is recommended for PDF imports — it gives
the programme and payment certificate PDFs layout-preserving text. When it is not
installed (e.g. some managed hosts) both fall back to the pure-Ruby `pdf-reader`,
so uploads still work; install it where you want the preferred path:

```sh
brew install poppler                 # macOS
sudo apt-get install poppler-utils   # Debian / Ubuntu
```

The database is created fresh from a single migration,
`db/migrate/20260101000000_create_projexa_schema.rb`. Change the schema with a new
migration and let `db/schema.rb` follow — the two must stay in step, because
`db:migrate` on an empty database loads `db/schema.rb`.

The development and test databases are `projexa_development` and `projexa_test`
(override with `DATABASE_NAME` / `TEST_DATABASE_NAME`).

## Seeded account

`bin/rails db:seed` creates the platform super admin, and nothing else:

| Username | Role | Password |
| --- | --- | --- |
| `projexaadmin` | super admin (no organization) | `password` |

Change it with `SUPER_ADMIN_USERNAME`, `SUPER_ADMIN_EMAIL` and
`SUPER_ADMIN_PASSWORD`. Set `SEED_DEMO=1` to also create an "Example Co"
organization with an `admin` and a `member` account (password `password`).

Everyone else arrives through `/sign_up` or an invitation.

## Projects: trade structure and cash flow

A project holds the client's trade structure and the money it carries, and forecasts
the cash when real delays are recorded.

- **Trade Disciplines → trades.** A new project starts with the standard disciplines
  (Excavation and Shoring, Structure, Facade, Fit Out, Services, Provisional Sum,
  Other, Preliminaries, Commercial); trades are added by hand or imported.
- **Money** is stored as `trade_costs`: either a monthly amount against a
  `project_period`, or one whole-of-project amount on a date. A trade's total is the
  sum of its costs — never stored twice.
- **Delays** are recorded events on the project (`project_delays`): a kind (`weather`
  today — add keys to `ProjectDelay::KINDS` for the next kind), a window, the working
  days lost in it (whole or half days), and the disciplines it touches. A delay
  **stretches** the affected trades — the same money over a longer duration, keeping
  the imported shape — or **shifts** them when the effect is "shift". It never adds
  cost: the projected total stays put, only *when* the money lands moves.
- **Forecast** = baseline (as imported) with the recorded delays applied, calculated
  by `CashFlowForecast` and never stored, so it cannot drift from its inputs. Money is
  integer cents throughout and every re-spread uses largest-remainder allocation.
- **Stance** is one project-level switch — `aggressive`, `balanced`, `conservative`
  (or `custom`) — that sets the contingency allowance and whether provisional sums
  count, giving a projected total at completion: committed trades + allowance.
- **Working days** come from the project's own calendar (`working_days` plus
  `project_holidays`), so "+5 days" means five worked days.

### Programme: where the dates come from

Trade dates start as the months their money falls in (the cash flow has no dates).
Importing a programme replaces them from the schedule:

- **MSPDI XML** (Microsoft Project's own export) is read exactly with Nokogiri.
- **The printed PDF** is read as text — `pdftotext -layout` when poppler is installed,
  `pdf-reader` otherwise — and parsed by column position. Payment certificate PDFs
  prefer `pdftotext` too and fall back to `pdf-reader` when it is unavailable.

Activities are matched to trades **by name** (exact, then a multi-word containment),
or by a **keyword pattern** on the trade where the names differ. Patterns match whole
phrases, so `in situ` does not link half the programme. A trade with several
activities takes their span; links made by hand (`origin: manual`) are never
overwritten, and a trade whose links were curated by hand is left alone by a
re-import.

Import a contractor's workbook (roo reads the .xlsx directly; subtotal rows are
skipped, totals are computed):

```sh
bin/rails 'projects:import[path/to/cashflow.xlsx,Project name]'   # ORG_NAME=…
```

## Colours

The palette lives in one place: the `@theme` block in
`app/assets/tailwind/application.css`. A corporate navy-and-teal scheme; views use
its tokens through Tailwind utilities (`bg-surface`, `text-foreground`,
`border-border`, …) and carry no raw hex, so retuning the product is an edit there
and nowhere else.

- **Brand**: `--color-primary` (midnight navy — navigation, headings),
  `--color-primary-soft` (secondary navy), `--color-accent` (teal — primary actions,
  active navigation, focus), `--color-accent-dark` (teal hover),
  `--color-accent-strong` (teal ink that is readable as text), `--color-gold`
  (muted gold, used sparingly).
- **Surfaces**: `--color-background`, `--color-surface`, `--color-surface-2`.
- **Ink**: `--color-foreground`, `--color-muted`, `--color-faint`, `--color-on-dark`.
- **Borders**: `--color-border`, `--color-border-strong`.
- **Fields**: `--color-input-bg|border|text|placeholder|focus` plus the disabled trio.
- **Functional**: `--color-success`, `--color-danger`, `--color-warning`,
  `--color-info`, each with an `-ink` variant for readable text on a light tint.

Navigation is navy with light text; the active item is marked with the teal accent.
Primary buttons are teal with white text, secondary buttons are white with a navy
label and a light border, destructive actions use the danger colour.

Mailer templates and `public/400|404|406|422|500.html` cannot read CSS variables, so
they repeat the hexes literally. The comment at the top of the CSS file is the
mapping between the two — change a token, change its twin there.

## Email

Invitations, verification links and password resets need SMTP:

```sh
SMTP_USER=...        # required
SMTP_PASSWORD=...    # required
MAIL_FROM=admin@example.com
MAIL_FROM_NAME=Projexa
MAIL_DOMAIN=example.com
```

Without them, development writes messages to `tmp/mails` and every screen shows a
banner saying email isn't set up. Check a real send with:

```sh
bin/rails 'projexa:mail:test[you@example.com]'
```

## Tests

```sh
bundle exec rubocop
bin/rails test
bin/rails test:system
```

`bin/verify` runs all three and a Brakeman scan.
