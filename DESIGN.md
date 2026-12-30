# Design

- **Neutrals have zero saturation.** Backgrounds are pure white or near-black. No tinted surfaces, gradients or shadows. Tokens are in `Nosh/Design/Theme.swift`.
- **Color means data or state.** Blue is protein, amber is carbs, rose is fat, everywhere. Green is added, red is over goal or destructive.
- **Primary actions are ink on canvas**, one per screen.
- **Monospaced type is for numbers only.** Words use San Francisco in system text styles.
- **One large number per screen** (`.hero()`), and it scales with Dynamic Type.
- **Lists, not cards.** Rows sit on the canvas with hairlines. A card holds only an input group.
- **Logging stays within thumb reach.** The "What did you eat?" bar is above the tabs on every tab.
- **Undo instead of asking** when something can be put back. Ask first when it cannot.
- Tap targets are at least 44 pt. Use native segmented controls, sheets, menus and swipe actions.
- **Meals are numbered**, never named by time of day, and there are no snacks.
