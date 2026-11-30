// Architecture rules for a Fastify + Supabase backend (src/routes → services → db, lib is a leaf).
// For a frontend repo, change the paths, keep the shape: few layers, one direction, no cycles.
/** @type {import('dependency-cruiser').IConfiguration} */
module.exports = {
  forbidden: [
    {
      name: "no-circular",
      severity: "error",
      comment: "Cycles mean the layering is wrong. Move the shared piece down a layer.",
      from: {},
      to: { circular: true },
    },
    {
      name: "nothing-imports-routes",
      severity: "error",
      comment: "Routes are the top layer. Only the server entry registers them.",
      from: { pathNot: "^src/(server|app)\\.ts$|^src/routes/" },
      to: { path: "^src/routes/" },
    },
    {
      name: "services-below-routes",
      severity: "error",
      from: { path: "^src/services/" },
      to: { path: "^src/routes/" },
    },
    {
      name: "db-only-uses-lib",
      severity: "error",
      comment: "Queries don't call business logic.",
      from: { path: "^src/db/" },
      to: { path: "^src/(routes|services)/" },
    },
    {
      name: "lib-is-a-leaf",
      severity: "error",
      comment: "src/lib is pure helpers and the LLM gateway; it imports nothing else from src.",
      from: { path: "^src/lib/" },
      to: { path: "^src/(routes|services|db)/" },
    },
    {
      name: "only-db-touches-the-database",
      severity: "error",
      from: { pathNot: "^src/db/" },
      to: { dependencyTypes: ["npm"], path: "node_modules/(@supabase/supabase-js|pg|postgres)/" },
    },
    {
      name: "only-the-gateway-calls-llms",
      severity: "error",
      comment: "One place for validation, retries, logging of model/prompt/tokens.",
      from: { pathNot: "^src/lib/llm\\.ts$" },
      to: { dependencyTypes: ["npm"], path: "node_modules/(@anthropic-ai/sdk|openai|ai|@ai-sdk/[^/]+)/" },
    },
    {
      name: "no-test-code-in-src",
      severity: "error",
      from: { pathNot: "\\.test\\.tsx?$" },
      to: { path: "\\.test\\.tsx?$|node_modules/vitest/" },
    },
  ],
  options: {
    doNotFollow: { path: "node_modules" },
    tsPreCompilationDeps: true,
    tsConfig: { fileName: "tsconfig.json" },
    enhancedResolveOptions: { exportsFields: ["exports"], conditionNames: ["import", "require", "node", "default"] },
  },
};
