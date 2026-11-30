import type { ReactNode } from 'react'
import { Button } from './Button'
import { Dialog } from './Dialog'
import formStyles from './Form.module.css'

/**
 * The confirmation step of a deletion. The dialog stays open when the server refuses, with the reason in
 * an alert, so the user can read it and either try again or cancel.
 */
export function ConfirmDialog({
  title,
  children,
  cancelLabel,
  confirmLabel,
  busyLabel,
  busy,
  error,
  onConfirm,
  onClose,
}: {
  title: string
  children: ReactNode
  cancelLabel: string
  confirmLabel: string
  busyLabel: string
  busy: boolean
  error?: string | null
  onConfirm: () => void
  onClose: () => void
}) {
  return (
    <Dialog
      title={title}
      onClose={() => {
        if (!busy) onClose()
      }}
      actions={
        <>
          <Button variant="secondary" onClick={onClose} disabled={busy}>
            {cancelLabel}
          </Button>
          <Button onClick={onConfirm} disabled={busy}>
            {busy ? busyLabel : confirmLabel}
          </Button>
        </>
      }
    >
      {children}
      {error && (
        <p className={formStyles.alert} role="alert">
          {error}
        </p>
      )}
    </Dialog>
  )
}
