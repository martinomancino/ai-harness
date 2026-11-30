---
paths:
  - "**/*.tsx"
  - "**/*.jsx"
---

# React
<!-- React pack. Loads only when Claude reads or edits a component file. -->
- Before saying a UI change works, run it in a browser (the `webapp-testing` skill) and check the rendered result and the console.
- Derive values during render instead of syncing them into state with effects.
- Reuse the project's existing components and design tokens before writing new ones. No one-off styling for things the design system covers.
