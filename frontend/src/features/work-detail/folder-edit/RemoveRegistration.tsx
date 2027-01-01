import { ListMinus } from "lucide-react";
import { useState } from "react";
import { useTranslation } from "react-i18next";

import { Button } from "@/components/ui/button";
import { Dialog, DialogBody, DialogFooter, DialogHeader } from "@/components/ui/dialog";
import { useToast } from "@/components/ui/toast";
import { api, type RegistrationTarget, type RegistrationReview } from "@/lib/api";

export function RemoveRegistration({
  target,
  disabled,
  onRemoved,
}: {
  target: RegistrationTarget;
  disabled: boolean;
  onRemoved: (ids: number[]) => void;
}) {
  const { t } = useTranslation();
  const toast = useToast();
  const [review, setReview] = useState<RegistrationReview | null>(null);
  const [busy, setBusy] = useState(false);
  const close = () => {
    if (!busy) setReview(null);
  };
  const preview = async () => {
    setBusy(true);
    try {
      setReview(await api.previewRegistrationRemoval(target));
    } catch {
      toast.error(t("fileWorkspace.registrationBlocked"));
    } finally {
      setBusy(false);
    }
  };
  const remove = async () => {
    if (!review || busy || disabled) return;
    setBusy(true);
    try {
      const result = await api.removeRegistration(review);
      toast.success(t("fileWorkspace.registrationRemoved"));
      onRemoved(result.deletedWorkIds);
    } catch {
      toast.error(t("fileWorkspace.registrationBlocked"));
    } finally {
      setBusy(false);
      setReview(null);
    }
  };
  return (
    <>
      <Button size="sm" variant="outline" disabled={disabled || busy} onClick={() => void preview()}>
        <ListMinus className="h-4 w-4" />
        {t("fileWorkspace.removeRegistration")}
      </Button>
      {review && (
        <Dialog onClose={close} dismissible={!busy}>
          <DialogHeader title={t("fileWorkspace.removeRegistration")} onClose={close} closeLabel={t("content.close")} />
          <DialogBody className="space-y-3 text-sm">
            <p className="font-medium">{t("fileWorkspace.keepMedia")}</p>
            <div className="break-all rounded-md border bg-muted px-3 py-2">
              <p>{review.root}</p>
              <p>{review.codes.join(", ")}</p>
            </div>
            <p>{t("fileWorkspace.registrationWarning")}</p>
          </DialogBody>
          <DialogFooter>
            <Button variant="outline" disabled={busy} onClick={close}>
              {t("content.cancel")}
            </Button>
            <Button variant="destructive" disabled={busy || disabled} onClick={() => void remove()}>
              {t("fileWorkspace.removeRegistration")}
            </Button>
          </DialogFooter>
        </Dialog>
      )}
    </>
  );
}
