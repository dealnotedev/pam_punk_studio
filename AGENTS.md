# Pam Punk Studio

Use English for all project content, including user-facing text, documentation, code comments, test descriptions, and commit messages.

## UI

Use Pam Punk Studio's branded components throughout the app. Reuse or extend the widgets in the [UI component guide](docs/ui-components.md) when they fit. Use the shared theme and icon set for new components.

Use `Gap` from `package:gap/gap.dart` for empty space along the main axis of a `Row`, `Column`, `Flex` or scrolling list. Prefer `const Gap(8)` over `SizedBox(width: 8)` or `SizedBox(height: 8)`. Keep `SizedBox` for sizing content and placeholders.

Draw all icons ourselves in `packages/pam_punk_icons`. Reuse existing `PunkGlyph` icons or add original drawings there and render them with `PunkIcon`. Do not use stock icon sets, external icon packs, or emoji as icons.

For checkboxes and switches, keep clicks and hover feedback on the control itself. Hovering or clicking the label or the surrounding row must have no effect. Keep the label available to screen readers.
