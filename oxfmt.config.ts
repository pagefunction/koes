import { defineConfig } from "oxfmt";
import ultracite from "ultracite/oxfmt";

export default defineConfig({
  ...ultracite,

  // Why :: varlock regenerates env.d.ts; formatting it would fight the generator.
  ignorePatterns: [...(ultracite.ignorePatterns ?? []), "**/env.d.ts"],

  sortPackageJson: {
    sortScripts: false,
  },
});
