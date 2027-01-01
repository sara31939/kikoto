import { useState } from "react";
import { useTranslation } from "react-i18next";

import { Button } from "@/components/ui/button";
import { Dialog, DialogBody, DialogFooter, DialogHeader } from "@/components/ui/dialog";
import { useToast } from "@/components/ui/toast";
import { api, type ScanExclusion } from "@/lib/api";

export function ScanExclusions() {
  const { t } = useTranslation();
  const toast = useToast();
  const [items, setItems] = useState<ScanExclusion[] | null>(null);
  const [busy, setBusy] = useState(false);
  const close = () => {
    if (!busy) setItems(null);
  };
  const show = async () => {
    setBusy(true);
    try {
      setItems(await api.scanExclusions());
    } catch {
      toast.error(t("fileWorkspace.exclusionsFailed"));
    } finally {
      setBusy(false);
    }
  };
  const restore = async (item: ScanExclusion) => {
    setBusy(true);
    try {
      await api.restoreScanFolder(item);
      setItems((previous) => previous?.filter((other) => other !== item) ?? null);
      toast.success(t("fileWorkspace.scanRestored"));
    } catch {
      toast.error(t("fileWorkspace.exclusionsFailed"));
    } finally {
      setBusy(false);
    }
  };
  return (
    <>
      <Button size="sm" variant="outline" disabled={busy} onClick={() => void show()}>
        {t("fileWorkspace.scanExclusions")}
      </Button>
      {items && (
        <Dialog onClose={close} dismissible={!busy}>
          <DialogHeader title={t("fileWorkspace.scanExclusions")} onClose={close} closeLabel={t("content.close")} />
          <DialogBody className="space-y-3 text-sm">
            {items.length === 0 ? (
              <p>{t("fileWorkspace.noExclusions")}</p>
            ) : (
              items.map((item) => (
                <div key={JSON.stringify(item)} className="flex items-center justify-between gap-3 border-b pb-3">
                  <div className="min-w-0 break-all">
                    <p>{item.code}</p>
                    <p className="text-muted-foreground">{item.root}</p>
                  </div>
                  <Button size="sm" variant="outline" onClick={() => void restore(item)} disabled={busy}>
                    {t("fileWorkspace.restoreScan")}
                  </Button>
                </div>
              ))
            )}
          </DialogBody>
          <DialogFooter>
            <Button variant="outline" disabled={busy} onClick={close}>
              {t("content.close")}
            </Button>
          </DialogFooter>
        </Dialog>
      )}
    </>
  );
}
