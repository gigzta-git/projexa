---
name: ui_design
description: Projexa's UI craft — colour tokens, panel layout, mobile behaviour, mockup-first workflow, and the markup traps that have broken this app before. Use for any change to views, layouts, components, spacing or UI copy.
---

# UI Design

Projexa is a Rails 8 + Hotwire app for account and people administration. Aim for calm,
dense, legible screens; nothing decorative survives a quick tap on a phone in poor light.

## When to use

Any change to a view, layout, partial, component, spacing, colour or on-screen copy.
Not for questions, and not for server-side work with no rendered output.

## Non-negotiables

1. **Tokens only — never a raw hex in a view.** The palette lives in `@theme` in
   `app/assets/tailwind/application.css`. Need a new shade? Add a token, then use it:
   `bg-brand-strong`, `text-app-muted`, `border-app-border`, `bg-app-surface`.
2. **Existing utilities before new CSS.** Tailwind classes in the markup; a custom class
   only when a token or component genuinely needs it (`builder-panel`, `top-nav-item`).
3. **Copy is part of the design, and it is tested.** Phrases are pinned in
   `test/integration/` and `test/system/`; when you change wording, change its test in the
   same commit and say so in the commit message.
4. **Never commit or push unless asked in that turn.** Verify ≠ commit.

## The craft bar

Projexa should look like something an operations lead trusts with their team's accounts.

- **Hierarchy before decoration.** One primary action per screen; if two things compete,
  the screen has not decided what it is for.
- **Density is a feature.** This is a tool, not a brochure: show the values, the site, the
  verdict. White space belongs inside groups, not between every row.
- **Consistency beats novelty.** Reuse the panel, the band, the pill, the helper-text
  size. A new pattern needs a reason you can say out loud.
- **Real content.** Never lorem ipsum — use real names, real organization names, real
  timestamps. A layout that only works with "Lorem" breaks on "Acme Produce Co — Southbank".
- **Every state designed.** Empty ("No forms yet — build the first one"), loading
  (skeleton or spinner), error (what happened, what to do next), and success.
- **Say what a thing does.** "Access & Visibility — Choose which roles can access and start
  this form", not "Permissions". Labels carry the promise; helper text carries the rule.
- **Finish the edges.** Long names truncate with a tooltip; counters say "1 person";
  times say "2 hours ago"; numbers use the right symbol and cents.

## Workflow

1. **Look first.** Read the view and the neighbouring views — this app repeats patterns
   (`rounded-2xl`, `bg-app-surface`, `border-app-border`, `p-5`, `space-y-*`). Match them
   rather than inventing a second vocabulary.
2. **Mockup when the design is a decision.** A self-contained HTML file in
   `.thinkrail/context/mockups/` (inline CSS, no external assets), shown with
   `visualize`; add a `before` when you are changing existing UI. Ask once, with options,
   then build.
3. **Build the real thing, then look at it.** A screenshot through a temporary system
   test is the only proof a layout is right:
   ```ruby
   page.save_screenshot(".thinkrail/context/_work/shot.png")   # then read the image
   ```
   Delete the probe test after. Three bugs today looked correct in source and wrong on
   screen — an unclosed `</div>`, a panel nested inside another, and a placeholder printed
   literally.
4. **Verify before handing back:** `bin/rails test`, `bin/rails test:system`,
   `bundle exec rubocop`, `bin/rails tailwindcss:build` when you added classes.

## Layout vocabulary

| Purpose | Pattern |
|---|---|
| Panel / card | `rounded-2xl bg-app-surface border border-app-border` (+ `shadow-builder-panel` in the builder) |
| Panel with a banded header | render `admin/form_templates/_panel_header` — brand band, bold title, one-line subtitle, optional `do` block for actions |
| Section heading inside a panel | `text-sm font-semibold uppercase tracking-wider text-app-muted` |
| Helper text | `text-xs text-app-muted mt-0.5` — inside the component, not beside the page |
| Primary action | `bg-brand text-brand-ink hover:bg-brand-dark` |
| Secondary action | `border border-app-border text-app-text hover:border-brand/40` |
| Destructive | `text-error-ink`, `bg-error/15`, `border-error/40` |
| Status pill | `rounded-full px-2 py-0.5 text-[10px] font-bold uppercase tracking-wider` |

A banded header is a *decision*, not a default: five dark bands down one page turns the
brand colour into wallpaper. When a page grows a sixth panel, reconsider.

## Mobile

Design at 390px first; desktop is the wider version of the same thing.

- Stack before you shrink: `flex flex-col sm:flex-row`, `gap-3`.
- Buttons: `w-full sm:w-auto`, `whitespace-nowrap`, `min-h-[44px]` for anything a thumb
  must hit.
- Long values: `truncate min-w-0` on the wrapper, never `break-all`.
- Put the raw machine string (user agent, ID) in a `title` and show a human label.
- Anything fixed to the viewport must reserve its height:
  ```css
  html { scroll-padding-bottom: 4.5rem; }  /* already in @layer base */
  ```
- Pages with their own bottom bar (the form filler) set `content_for :suppress_footer`;
  the admin layout renders the footer in flow (`sticky: false`), marketing pages keep it
  sticky.

## Accessibility

- Interactive icon buttons get `aria-label`; help text gets `aria-describedby`.
- Don't rely on colour alone: pair `bg-error/15` with a word ("Failed", "needs attention").
- Focus states are visible: `peer-focus-visible:ring-2 peer-focus-visible:ring-brand/40`.
- Radio/checkbox rows: `peer sr-only` input + styled sibling, label wraps both.

## Traps that have bitten this app

- **Unclosed divs.** An extra `<div>` wrapping a panel silently nests every following
  panel; system tests then fail with `ElementClickIntercepted` because a sticky bar moved.
  Count open/close tags when a page looks structurally wrong.
- **Escaped placeholders.** Pass `{CHECKOUT_SESSION_ID}` through a URL helper and Rails
  percent-encodes it; the other end receives `%7B…%7D`. Append literals to the string.
- **Sticky things fighting.** Two bottom bars means one covers the other; decide which
  owns the bottom of the screen.
- **Icon names.** `icon "…"` renders from a fixed set — `list-checks` and `pulse` do not
  exist, `info`, `question`, `clock`, `clipboard-text` and `caret-right` do. A missing
  icon raises in test, which is how to find out.
- **Silent copy drift.** Two screens showing the same prices or the same sentence must
  share a partial (`shared/_plan_pricing`) rather than be kept in step by hand.

## Where things live

- Tokens and component classes: `app/assets/tailwind/application.css`
- Layouts: `app/views/layouts/{application,admin,landing}.html.erb`
- Shared chrome: `app/views/shared/` (footer, plan pricing, audit trail)
- Builder panels: `app/views/admin/form_templates/_form.html.erb` +
  `_panel_header.html.erb`
- Helpers for display strings: `app/helpers/application_helper.rb` (`term`, `device_label`,
  `activity_phrase`, `price_symbol`)
- Mockups and screenshots: `.thinkrail/context/mockups/`, `.thinkrail/context/_work/`
