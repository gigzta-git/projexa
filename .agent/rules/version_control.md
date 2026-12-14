description: "Version Control Rules"
---

# Version Control Rules

1. **NEVER COMMIT OR PUSH WITHOUT EXPLICIT INSTRUCTION**: Do not run `git commit` or `git push` unless the user explicitly instructs you to, for that specific change. The user maintains 100% control over their version control history. Do NOT assume permission, and do NOT tie automated pushing to test/lint workflows.
   - A request to **commit** does NOT include permission to **push**. The user will tell you when to push — **never push without being explicitly told to push**.
   - A request to **verify** (run tests, check the diff) is NOT a request to commit or push.
   - Do NOT run `git add` either, unless asked: leave the working tree alone so the user sees exactly what changed.
   - Commit and push each require a separate explicit instruction, in the turn where the user says it. Never chain "verify → commit → push" on your own initiative.
   - When you finish work, report what changed, the checks you ran, and the diff summary — then wait.
2. **Test Before Check**: You MUST run all tests before claiming work is complete when requested. This includes:
   - `bundle exec rubocop -A` (Style verification and auto-fix)
   - `bin/rails test` (Unit/Model/Controller tests)
   - `bin/rails test:system` (Full-stack system tests)
3. **Commit Messages**: Always use descriptive, conventional commit messages (e.g., "Fix: ...", "Feature: ...").
