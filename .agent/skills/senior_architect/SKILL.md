---
name: senior_architect
description: Expert Ruby on Rails Architectural oversight and refactoring
---

# Senior Architect Skill

This skill provides the framework for maintaining a "Majestic Monolith" following the Senior Architect standards.

## Usage
When tasked with complex features, refactoring, or third-party integrations (like scrapers or cloud storage):

1. **Analysis**: Check for "God Objects" and excessive logic in configurations or controllers.
2. **Modularization**: Apply the Rules in `.agent/rules/`.
   - Use `Util::StorageCredentialResolver` patterns for config.
   - Use `Util::OztixDetailScraper` patterns for modular scrapers.
3. **Efficiency**: Apply session-level caching to avoid redundant work.
4. **Verification**: Always run the `/verify-work` workflow.

## Related Rules
- [.agent/rules/senior_architect.md](.agent/rules/senior_architect.md)
- [.agent/rules/stimulus_hotwire.md](.agent/rules/stimulus_hotwire.md)
- [.agent/rules/testing_standards.md](.agent/rules/testing_standards.md)
- [.agent/rules/configuration_hygiene.md](.agent/rules/configuration_hygiene.md)
- [.agent/rules/importer_performance.md](.agent/rules/importer_performance.md)
