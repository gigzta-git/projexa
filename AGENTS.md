# Projexa — instructions for agents

Projexa is a starter Rails 8.1 application (PostgreSQL, Hotwire/Stimulus, Tailwind):
accounts, organizations, invitations and a small admin area. Multi-tenant: a signed-up
organization owns its people; one seeded platform super admin can create an
organization (with its first invited admin) and see every organization. There is no other product on top yet — when a feature is
built, add it deliberately rather than importing it from a previous project.

## Hard rules

1. **Never commit or push unless the user asks for that step, in that turn.**
   - A request to *commit* is not permission to *push*.
   - A request to *verify* is not permission to commit.
   - Do not stage files either, unless asked.
   - Do not run a "verify + commit + push" routine on your own initiative, and do
     not chain them to a green test run.
   - When the work is done, report: what changed, the checks you ran and their
     results, and the diff summary — then wait.
2. **Never change or delete data** unless asked. The databases hold real accounts.
   Development uses `projexa_development` / `projexa_test`; a database you did not
   create is somebody else's.
3. **Run the full checks before claiming work is done**: `bundle exec rubocop`,
   `bin/rails test`, `bin/rails test:system`. Never weaken a test to make it pass
   — if a test changed, say so explicitly.
   - **Unless the user has said not to run tests in this chat.** When told to hold
     off, treat rule 3 as suspended: do not run `bin/rails test`, `bin/rails
     test:system`, or a single test file, and do not paper over it by calling it
     "verification". Instead finish the change, say precisely what you would run,
     and wait. The hold-off stands for the rest of the conversation until the user
     lifts it, and does not expire on its own.
4. **No AI-generated content in your own feature**: the customer builds their own
   data, forms and copy in the app.
5. `.env` stays gitignored; secrets are never committed, printed, or pasted into
   a commit message.

## Shortcut prompts

- **Never run `bin/verify` unless the user explicitly prompts Verify (or asks to verify/ship in that turn).** Do not run it proactively, as part of finishing a task, or while making code changes.
- When the user prompts **Verify**, run `./bin/verify` from the repository root immediately. It runs all checks, then commits any changes, pushes, opens/updates the PR to `projexa-prod`, waits for GitHub CI, and merges when all checks are green. If CI fails, report the failing check/job and leave the PR open; fix and rerun after the user approves.
- Use `./bin/verify --no-ship` only when the user explicitly asks for local checks without committing, pushing, opening a PR, or merging.

## Where things live

- `app/models/user.rb` — accounts, roles (`admin` / `member` / `super_admin`),
  invitations, email verification, password rules.
- `app/models/organization.rb` — the tenant: name, timezone, logo, people.
- `app/models/session.rb` — the signed cookie session, with an inactivity window.
- `app/controllers/admin/` — the people-management screens behind `require_staff`,
  plus organizations for the super admin (`Admin::OrganizationsController`).
- `app/models/project.rb`, `trade_discipline.rb`, `trade.rb`, `trade_cost.rb`,
  `project_delay.rb` — the trade structure, its money and the recorded delays.
- `app/services/programme_import.rb` — reads a programme (MSPDI XML or the PDF
  printout) into `activities`, matches them to trades and sets trade dates;
  `cash_flow_report.rb` builds the PDF.
- `app/services/cash_flow_forecast.rb` — the forecast (baseline + recorded delays),
  `project_forecast.rb` for the stance allowance, `project_calendar.rb` for working days,
  `money_splitter.rb` for cent-exact allocation, `trade_structure_importer.rb` for
  reading a contractor's workbook.
- `app/services/projexa/` — mail settings, login throttling, client IP, and
  `lib/projexa/error_notifications.rb` for production error mail.
- `db/migrate/20260101000000_create_projexa_schema.rb` — the whole schema in one
  migration; add normal migrations on top of it.

See `.agent/rules/` for the fuller conventions (version control, testing,
Stimulus/Hotwire, configuration) — `version_control.md` carries the same
commit/push rule, and this file takes precedence if the two ever disagree.
