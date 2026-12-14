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
- **Organizations**: sign-up creates one with its first admin; each organization owns
  its people and its own timezone and logo.
- **Admin area** (`/admin`): dashboard, user management (create, edit, role, invite,
  resend, delete), a searchable activity trail, and organization settings
  (name, timezone, logo).
- **Platform super admin**: seeded once, belongs to no organization, sees every
  organization read-only.
- **Infrastructure**: Active Storage (avatars/logos through the app's own guard),
  Solid Queue/Cache/Cable, audit trail, login throttling and bot blocking, Tailwind
  + Hotwire.

## Setup

```sh
bin/setup            # bundle install, db:prepare
bin/dev              # Rails + Tailwind watcher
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
