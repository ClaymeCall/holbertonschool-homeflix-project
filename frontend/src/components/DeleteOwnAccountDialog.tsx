import { useState } from 'react'
import { ApiError } from '../api/client'
import { describeError } from '../api/errors'
import { useAuth } from '../auth/AuthContext'
import { ConfirmDialog } from './ConfirmDialog'

/**
 * Confirms, then deletes the signed-in account with its profiles, favourites and progress (SEC-07). On
 * success the session ends and the sign-in screen takes over, so there is nothing to close. A refusal stays
 * in the dialog: the last administrator is told what to do first, and a failure that deleted nothing can be
 * tried again.
 */
export function DeleteOwnAccountDialog({ onClose }: { onClose: () => void }) {
  const { deleteOwnAccount } = useAuth()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  async function confirm() {
    setBusy(true)
    setError(null)
    try {
      await deleteOwnAccount()
    } catch (failure) {
      setError(
        failure instanceof ApiError && failure.code === 'last_administrator'
          ? `${describeError(failure)} Make another account an administrator first.`
          : describeError(failure),
      )
      setBusy(false)
    }
  }

  return (
    <ConfirmDialog
      title="Delete your account?"
      cancelLabel="Keep my account"
      confirmLabel="Delete my account"
      busyLabel="Deleting…"
      busy={busy}
      error={error}
      onConfirm={confirm}
      onClose={onClose}
    >
      <p>Your account is deleted for good, with its profiles and their favourites and viewing progress.</p>
      <p>The videos of the library are not touched. You will be signed out.</p>
    </ConfirmDialog>
  )
}
