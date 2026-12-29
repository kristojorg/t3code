import { expect, it } from "vite-plus/test";

import { forkBuildLabel } from "./forkBuildLabel.ts";

it("marks a fork build with its nightly, once", () => {
  const version = "0.1.19-nightly.20261229.699201";
  const label = forkBuildLabel("mini", version);
  expect(label).toBe("mini · t4 6992");
  expect(forkBuildLabel(label, version)).toBe(label);
  expect(forkBuildLabel(label, "0.1.20-nightly.20270102.701003")).toBe("mini · t4 7010");
  for (const upstream of ["0.1.18", "0.1.19-nightly.20261229.6992"]) {
    expect(forkBuildLabel(label, upstream)).toBe("mini");
  }
});
