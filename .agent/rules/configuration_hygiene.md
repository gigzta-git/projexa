# Configuration Hygiene Rule

Keep YAML configuration files (like `storage.yml`, `database.yml`) clean and declarative.

## Guidelines
- **No Complex Logic in YAML**: Move complex logic, environment resolution, and multi-line ERB into dedicated Ruby Utility or Service objects (e.g., `Util::CredentialResolver`).
- **Declarative YAML**: YAML should only contain simple values or single-line calls to these Ruby objects.
- **Valid Output**: Ensure ERB calls within YAML output valid formats (e.g., call `.to_json` on Hash/Array results to remain YAML-compliant).
- **Testable Config**: By moving logic to services, ensure configuration logic is unit-testable.
