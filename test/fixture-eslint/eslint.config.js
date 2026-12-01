// A legacy-style project: ESLint with typescript-eslint's recommended rules, and code that
// already breaks them. The gate must hold the line here, not demand a cleanup.
import tseslint from "typescript-eslint";

export default tseslint.config(...tseslint.configs.recommended);
