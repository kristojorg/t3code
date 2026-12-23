import { expect, it } from "vite-plus/test";

import { nextIdleCompactionOverride } from "./ThreadDetailsIdleCompaction.logic";

it.each([
  { enabled: false, inherited: "beforeCacheExpires", expected: "off" },
  { enabled: true, inherited: "beforeCacheExpires", expected: null },
  { enabled: true, inherited: "onReturn", expected: "beforeCacheExpires" },
  { enabled: false, inherited: "onReturn", expected: null },
  { enabled: true, inherited: "off", expected: "beforeCacheExpires" },
  { enabled: false, inherited: "off", expected: null },
] as const)("toggling to $enabled over $inherited stores $expected", (row) => {
  expect(nextIdleCompactionOverride(row.enabled, row.inherited)).toBe(row.expected);
});
