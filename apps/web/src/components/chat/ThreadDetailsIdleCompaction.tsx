import type { ScopedThreadRef } from "@t3tools/contracts/environment";
import { AuthOrchestrationOperateScope } from "@t3tools/contracts/auth";
import { resolveThreadIdleCompaction } from "@t3tools/contracts/settings";
import type { ThreadStructure } from "@t3tools/client-runtime/state/models";
import { FoldVerticalIcon } from "lucide-react";
import { useState } from "react";

import { useEnvironmentSettings } from "../../hooks/useSettings";
import { cn } from "../../lib/utils";
import { useThreadStructureValue } from "../../state/entities";
import { useEnvironmentProvidersIgnoringCheckedAt } from "../../state/environments";
import { useEnvironmentScope } from "../../state/session";
import { threadEnvironment } from "../../state/threads";
import { useAtomCommand } from "../../state/use-atom-command";
import { Switch } from "../ui/switch";
import { nextIdleCompactionOverride } from "./ThreadDetailsIdleCompaction.logic";
import { ThreadDetailsSection } from "./ThreadDetailsSection";
import {
  THREAD_DETAILS_PANEL_ICON_CLASS,
  THREAD_DETAILS_PANEL_LABEL_CLASS,
  THREAD_DETAILS_PANEL_LOCKED_ROW_CLASS,
} from "./threadDetailsPanelStyles";

const selectProviderInstanceId = (structure: ThreadStructure | null) =>
  structure?.thread.providerInstanceId ?? null;
const selectOverride = (structure: ThreadStructure | null) =>
  structure?.thread.idleCompaction ?? null;

/** Compacts this thread after about an idle hour, whatever the server's setting is. */
export function ThreadDetailsIdleCompaction({
  threadRef,
}: {
  readonly threadRef: ScopedThreadRef;
}) {
  const instanceId = useThreadStructureValue(threadRef, selectProviderInstanceId);
  const override = useThreadStructureValue(threadRef, selectOverride);
  const settings = useEnvironmentSettings(threadRef.environmentId);
  const provider = useEnvironmentProvidersIgnoringCheckedAt()
    .get(threadRef.environmentId)
    ?.find((candidate) => candidate.instanceId === instanceId);
  const canOperate = useEnvironmentScope(threadRef.environmentId, AuthOrchestrationOperateScope);
  const updateMetadata = useAtomCommand(threadEnvironment.updateMetadata);
  const [saving, setSaving] = useState(false);
  if (instanceId === null || !provider?.slashCommands.some((command) => command.name === "compact"))
    return null;
  const inherited = resolveThreadIdleCompaction(settings, { providerInstanceId: instanceId });
  const enabled = (override ?? inherited) === "beforeCacheExpires";
  return (
    <ThreadDetailsSection
      headingId="thread-details-idle-compaction-heading"
      // oxlint-disable-next-line t3code/no-untranslated-copy -- personal fork, English only
      title="Idle compaction"
      showHeading={false}
    >
      <label
        className={cn(THREAD_DETAILS_PANEL_LOCKED_ROW_CLASS, "flex cursor-pointer items-center")}
      >
        <FoldVerticalIcon className={THREAD_DETAILS_PANEL_ICON_CLASS} aria-hidden />
        {/* oxlint-disable-next-line t3code/no-untranslated-copy -- personal fork, English only */}
        <span className={cn("flex-1", THREAD_DETAILS_PANEL_LABEL_CLASS)}>Idle compaction</span>
        {override !== null ? (
          // oxlint-disable-next-line t3code/no-untranslated-copy -- personal fork, English only
          <span className="text-2xs font-normal text-muted-foreground">This thread</span>
        ) : null}
        <Switch
          size="sm"
          // oxlint-disable-next-line t3code/no-untranslated-copy -- personal fork, English only
          aria-label="Idle compaction"
          checked={enabled}
          disabled={!canOperate || saving}
          onCheckedChange={(checked) => {
            setSaving(true);
            void updateMetadata({
              environmentId: threadRef.environmentId,
              input: {
                threadId: threadRef.threadId,
                idleCompaction: nextIdleCompactionOverride(checked, inherited),
              },
            }).finally(() => setSaving(false));
          }}
        />
      </label>
    </ThreadDetailsSection>
  );
}
