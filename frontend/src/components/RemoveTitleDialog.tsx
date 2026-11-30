import { useState } from 'react'
import { describeError, isNotFound } from '../api/errors'
import { removeMedia } from '../api/library'
import { ConfirmDialog } from './ConfirmDialog'

/**
 * Confirms, then removes a title from the catalogue (LIB-12). It says plainly that the video file stays on
 * disk, and that a scan does not bring the title back. `onRemoved` is also called when the title was already
 * gone (404), since the outcome is the one asked for.
 */
export function RemoveTitleDialog({
  media,
  onRemoved,
  onClose,
}: {
  media: { id: string; title: string }
  onRemoved: () => void
  onClose: () => void
}) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  async function confirm() {
    setBusy(true)
    setError(null)
    try {
      await removeMedia(media.id)
      onRemoved()
    } catch (failure) {
      if (isNotFound(failure)) onRemoved()
      else {
        setError(describeError(failure))
        setBusy(false)
      }
    }
  }

  return (
    <ConfirmDialog
      title="Remove this title?"
      cancelLabel="Keep the title"
      confirmLabel="Remove the title"
      busyLabel="Removing…"
      busy={busy}
      error={error}
      onConfirm={confirm}
      onClose={onClose}
    >
      <p>{media.title} is removed from the catalogue, with its favourites and viewing progress.</p>
      <p>The video file is not deleted from the disk, and scanning the folders does not add the title back.</p>
    </ConfirmDialog>
  )
}
