---
description: Verify work before committing (Lint & Test)
---

// turbo
1. Run RuboCop to fix style issues:
   ```bash
   bundle exec rubocop -A
   ```
// turbo
2. Run standard tests (Models, Controllers, Helpers):
   ```bash
   bin/rails test
   ```
// turbo
3. Run system tests (Full stack verification):
   ```bash
   bin/rails test:system
   ```

// turbo
4. Verify all icons used in UI exist:
   ```bash
   ruby scripts/verify_icons.rb
   ```

// turbo
5. Run Brakeman security scan:
   ```bash
   bin/brakeman --no-pager
   ```

// turbo
6. If ALL the above checks pass (RuboCop, test, test:system, icons, and brakeman output exit code 0):
   1. Generate a descriptive commit message based on the changes.
   2. Stage, commit, and push the work:
      ```bash
      git add .
      git commit -m "[Descriptive commit message]"
      git push
      ```
