import { useTranslation } from "react-i18next";
import { useToast } from "@/components/ui/toast";
import { invalidateCachedWorkMedia } from "@/features/work-detail/media/workMediaCache";
import type { usePersistedFileManagement } from "@/features/work-detail/usePersistedFileManagement";
import type { ClientPrincipalID } from "@/lib/clientStorageScope";
import type { WorkDetail } from "@/lib/api";
import {
  useMediaCleanupWorkflow,
  type MediaCleanupCompletion,
} from "@/features/work-detail/workflows/useMediaCleanupWorkflow";

export function useManagedCleanup({
  files,
  canForgetWork,
  canEditFolders,
  localDirectoryWork,
  principalID,
  onBack,
  onWorksChanged,
  reloadShownEdition,
}: {
  files: ReturnType<typeof usePersistedFileManagement>;
  canForgetWork: boolean;
  canEditFolders: boolean;
  localDirectoryWork: WorkDetail | null;
  principalID: ClientPrincipalID;
  onBack: () => void;
  onWorksChanged: () => Promise<void>;
  reloadShownEdition: () => Promise<void>;
}) {
  const { t } = useTranslation();
  const toast = useToast();
  const mediaCleanup = useMediaCleanupWorkflow({
    onAccepted: files.closeManager,
    onCompleted: async ({ workForgotten, partial }: MediaCleanupCompletion) => {
      // Leave first: refreshing the library drops the forgotten work, and the
      // detail would otherwise reload into its not-found state.
      if (workForgotten && !partial) {
        onBack();
        await onWorksChanged();
        return;
      }
      // Reload the detail and its media cache before the library refresh can
      // reopen the work from media cached before the deletion.
      await reloadShownEdition();
    },
  });
  return {
    mediaCleanup,
    registration:
      canForgetWork &&
      canEditFolders &&
      files.workspaceFolders.length <= 1 &&
      localDirectoryWork &&
      files.workspaceFolder
        ? {
            target: {
              workId: localDirectoryWork.id,
              code: localDirectoryWork.primaryCode,
              folderId: files.workspaceFolder.id,
              root: files.workspaceFolder.rootPath,
            },
            disabled: mediaCleanup.isBusy,
            onRemoved: (ids: number[]) => {
              for (const id of ids) invalidateCachedWorkMedia(id, principalID);
              files.closeManager();
              onBack();
              void onWorksChanged().catch(() => toast.error(t("fileWorkspace.refreshAfterRemoval")));
            },
          }
        : undefined,
  };
}
