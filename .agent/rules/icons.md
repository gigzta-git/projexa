# Icon Usage Rules

> [!CAUTION]
> CRITICAL RULE: YOU MUST VERIFY ICONS EXIST BEFORE COMPLETING THE WORK!
> Run `ruby scripts/verify_icons.rb` to scan all views for missing icons.

## Source for Icons
- FIRST check the project's `app/assets/svg` directory for existing icons. Often a similar icon exists (e.g., use `x` instead of `x-mark`).
- If the icon is truly missing, check the local icon backup directory for valid icon names and variants.
- Icon source path: `/Users/larry/Projects/Docs/Gigzta/back-up-icons` (variants under `phosphor/` and `heroicons/`)
- The icons are organized by variants: `bold`, `duotone`, `fill`, `light`, `regular`, `thin`.

## Verification
- Before adding an icon to a view using the `icon` helper, verify that the icon exists in the `/Users/larry/Projects/Docs/Gigzta/back-up-icons/phosphor` directory under the appropriate variant (defaulting to `regular` if not specified).
- Example: If you want to use `icon "check-circle"`, verify that `check-circle.svg` exists in `/Users/larry/Projects/Docs/Gigzta/back-up-icons/phosphor/regular/`.

## Missing Icons
- If an icon is missing (raising a `RailsIcons::IconNotFound` error), you **MUST** copy it from the backup directory to the project.
- **Source**: `/Users/larry/Projects/Docs/Gigzta/back-up-icons/phosphor/{variant}/{name}.svg`
- **Destination**: `app/assets/svg/icons/phosphor/{variant}/{name}.svg`
- **Action**: Use the `cp` command to transfer the file immediately. Do not use an icon name that you haven't verified or copied to the project.
