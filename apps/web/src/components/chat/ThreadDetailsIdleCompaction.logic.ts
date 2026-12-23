import type { ThreadIdleCompactionOverride } from "@t3tools/contracts/orchestrationV2";
import type { IdleCompactionMode } from "@t3tools/contracts/settings";

/** Stores an override only when the choice differs from the server, so the thread otherwise follows it. */
export function nextIdleCompactionOverride(
  enabled: boolean,
  inherited: IdleCompactionMode,
): ThreadIdleCompactionOverride | null {
  if (enabled === (inherited === "beforeCacheExpires")) return null;
  return enabled ? "beforeCacheExpires" : "off";
}
