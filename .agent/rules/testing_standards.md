# Testing Standards

## Principles
- **System Specs First**: Use System Specs with Cuprite or Selenium for full-stack Hotwire testing.
- **Request Specs**: Use for API endpoints and integration testing.
- **Model Specs**: Focus on validations and complex business logic.
- **FactoryBot**: Use factories instead of fixtures for test data management.

## Guidelines
- **N+1 Prevention**: Strictly solve N+1 queries using `includes`, `strict_loading: true`, or `Goldiloader`.
- **Logic Coverage**: Every new Service Object must have a corresponding unit test if possible.
- **Verification**: Always run `bin/rails test` and `bin/rails test:system` as part of the `/verify-work` workflow.
- **Hold-off**: When the user has said not to run tests in this chat, run none of them — not
  even a single file — until they lift it. Report the change, name the checks you would run, and
  wait. See rule 3 in `AGENTS.md`.
