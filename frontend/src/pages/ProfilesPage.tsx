import { useEffect, useRef, useState, type FormEvent } from 'react'
import { useLocation, useNavigate } from 'react-router-dom'
import { ApiError } from '../api/client'
import { describeError, isNotFound } from '../api/errors'
import { createProfile, deleteProfile, listProfiles, renameProfile, type Profile } from '../api/identity'
import { useAuth } from '../auth/AuthContext'
import { redirectTarget } from '../auth/redirect'
import { AuthLayout } from '../components/AuthLayout'
import { Button } from '../components/Button'
import { ConfirmDialog } from '../components/ConfirmDialog'
import { DeleteOwnAccountDialog } from '../components/DeleteOwnAccountDialog'
import formStyles from '../components/Form.module.css'
import { ErrorState, LoadingState } from '../components/StatusMessage'
import { TextField } from '../components/TextField'
import { useAsync } from '../hooks/useAsync'
import styles from './ProfilesPage.module.css'

/** The limits of docs/api/identity.yaml (PRF-01). */
const MAX_PROFILES = 5
const MAX_NAME_LENGTH = 30

type Notice = { kind: 'success' | 'error'; text: string }

/**
 * Profile selection (G10; PRF-02, PRF-03, UX-04, UX-05): shown after sign-in and whenever the session has
 * no active profile, and reachable from the header to switch. Choosing a profile makes the server re-issue
 * the session with it, so the list and the progress shown afterwards are that profile's.
 */
export function ProfilesPage() {
  const { session, selectProfile, signOut, refreshSession } = useAuth()
  const navigate = useNavigate()
  const location = useLocation()
  const profiles = useAsync(listProfiles)
  const [choosing, setChoosing] = useState<string | null>(null)
  const [notice, setNotice] = useState<Notice | null>(null)
  const [deleting, setDeleting] = useState<Profile | null>(null)
  const [deleteBusy, setDeleteBusy] = useState(false)
  const [deleteError, setDeleteError] = useState<string | null>(null)
  const [deletingAccount, setDeletingAccount] = useState(false)
  const noticeRef = useRef<HTMLParagraphElement>(null)

  const activeId = session.status === 'signedIn' ? session.account.profileId : null

  // Creating or choosing disables its button and may reload the list: focus goes to the outcome.
  useEffect(() => {
    if (notice) noticeRef.current?.focus()
  }, [notice])

  async function confirmDelete() {
    if (!deleting) return
    const profile = deleting
    setDeleteBusy(true)
    setDeleteError(null)
    try {
      await deleteProfile(profile.id)
      setNotice({
        kind: 'success',
        text:
          profile.id === activeId
            ? `The profile ${profile.name} was deleted. Choose another profile to keep watching.`
            : `The profile ${profile.name} was deleted.`,
      })
      setDeleting(null)
      profiles.reload()
      // The session still carries the deleted profile: renew it now rather than at the next timer, so that
      // nothing is played or favourited for a profile that no longer exists.
      if (profile.id === activeId) await refreshSession().catch(() => undefined)
    } catch (error) {
      if (isNotFound(error)) {
        // Deleted meanwhile, for example from another tab.
        setNotice({ kind: 'success', text: `The profile ${profile.name} was already deleted.` })
        setDeleting(null)
        profiles.reload()
      } else {
        setDeleteError(describeError(error))
      }
    } finally {
      setDeleteBusy(false)
    }
  }

  async function choose(profile: Profile) {
    setChoosing(profile.id)
    setNotice(null)
    try {
      await selectProfile(profile.id)
      navigate(redirectTarget(location.state), { replace: true })
    } catch (error) {
      setNotice({ kind: 'error', text: describeError(error) })
      setChoosing(null)
      // Deleted meanwhile, for example from another tab: the list is read again without it.
      if (isNotFound(error)) profiles.reload()
    }
  }

  return (
    <AuthLayout
      title="Who is watching?"
      intro="Each profile has its own list and remembers where you stopped in each title."
    >
      {notice && (
        <p
          ref={noticeRef}
          tabIndex={-1}
          className={notice.kind === 'error' ? formStyles.alert : formStyles.notice}
          role={notice.kind === 'error' ? 'alert' : 'status'}
        >
          {notice.text}
        </p>
      )}

      {profiles.state.status === 'loading' && <LoadingState label="Loading the profiles…" />}
      {profiles.state.status === 'error' && (
        <ErrorState
          title="The profiles cannot be shown"
          message={describeError(profiles.state.error)}
          onRetry={profiles.reload}
        />
      )}
      {profiles.state.status === 'success' && (
        <>
          {profiles.state.data.length === 0 ? (
            <p className={styles.empty}>This account has no profile yet. Create one to start watching.</p>
          ) : (
            <ul className={styles.list} aria-label="Profiles">
              {profiles.state.data.map((profile) => (
                <li key={profile.id} className={styles.item}>
                  <button
                    type="button"
                    className={styles.profile}
                    onClick={() => choose(profile)}
                    disabled={choosing !== null}
                    aria-current={profile.id === activeId ? 'true' : undefined}
                  >
                    <span className={styles.initial} aria-hidden="true">
                      {profile.name.charAt(0).toUpperCase()}
                    </span>
                    <span className={styles.name}>{profile.name}</span>
                    {profile.id === activeId && <span className={styles.current}>Current</span>}
                  </button>
                  <ManageProfile
                    profile={profile}
                    disabled={choosing !== null}
                    onRenamed={(renamed) => {
                      setNotice({ kind: 'success', text: `The profile ${profile.name} is now named ${renamed.name}.` })
                      profiles.reload()
                    }}
                    onDelete={() => {
                      setDeleteError(null)
                      setDeleting(profile)
                    }}
                    onGone={() => {
                      setNotice({ kind: 'error', text: `The profile ${profile.name} no longer exists.` })
                      profiles.reload()
                    }}
                  />
                </li>
              ))}
            </ul>
          )}
          {profiles.state.data.length < MAX_PROFILES ? (
            <NewProfileForm
              first={profiles.state.data.length === 0}
              onCreated={(profile) => {
                setNotice({ kind: 'success', text: `The profile ${profile.name} was created. Choose it to start watching.` })
                profiles.reload()
              }}
            />
          ) : (
            <p className={styles.hint}>This account has the maximum of {MAX_PROFILES} profiles.</p>
          )}
        </>
      )}

      <Button variant="secondary" className={styles.signOut} onClick={() => signOut().catch(() => undefined)}>
        Sign out
      </Button>

      <section className={styles.danger} aria-labelledby="delete-account-heading">
        <h2 id="delete-account-heading" className={styles.dangerHeading}>
          Delete your account
        </h2>
        <p className={styles.hint}>Removes your account with its profiles, favourites and progress.</p>
        <Button variant="secondary" className={styles.signOut} onClick={() => setDeletingAccount(true)}>
          Delete my account
        </Button>
      </section>

      {deleting && (
        <ConfirmDialog
          title="Delete this profile?"
          cancelLabel="Keep the profile"
          confirmLabel="Delete the profile"
          busyLabel="Deleting…"
          busy={deleteBusy}
          error={deleteError}
          onConfirm={confirmDelete}
          onClose={() => setDeleting(null)}
        >
          <p>The profile {deleting.name} is deleted, with its favourites and viewing progress.</p>
          <p>The videos of the library are not touched.</p>
        </ConfirmDialog>
      )}
      {deletingAccount && <DeleteOwnAccountDialog onClose={() => setDeletingAccount(false)} />}
    </AuthLayout>
  )
}

/** Rename and delete buttons of a profile; renaming opens an inline form in their place. */
function ManageProfile({
  profile,
  disabled,
  onRenamed,
  onDelete,
  onGone,
}: {
  profile: Profile
  disabled: boolean
  onRenamed: (profile: Profile) => void
  onDelete: () => void
  onGone: () => void
}) {
  const [editing, setEditing] = useState(false)
  const [name, setName] = useState(profile.name)
  const [error, setError] = useState<string | undefined>()
  const [submitting, setSubmitting] = useState(false)
  const inputRef = useRef<HTMLInputElement>(null)
  const renameRef = useRef<HTMLButtonElement>(null)
  const restoreFocus = useRef(false)

  useEffect(() => {
    if (editing) inputRef.current?.focus()
    else if (restoreFocus.current) {
      restoreFocus.current = false
      renameRef.current?.focus()
    }
  }, [editing])

  function open() {
    setName(profile.name)
    setError(undefined)
    setEditing(true)
  }

  function cancel() {
    restoreFocus.current = true
    setEditing(false)
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const trimmed = name.trim()
    if (!trimmed) {
      setError('Enter a name for the profile.')
      return inputRef.current?.focus()
    }
    setError(undefined)
    setSubmitting(true)
    try {
      const renamed = await renameProfile(profile.id, trimmed)
      setEditing(false)
      onRenamed(renamed)
    } catch (failure) {
      if (isNotFound(failure)) {
        setEditing(false)
        onGone()
      } else {
        // A refused name: the server's message, on the field (ADR-0021).
        setError((failure instanceof ApiError && failure.fields.name) || describeError(failure))
        inputRef.current?.focus()
      }
    } finally {
      setSubmitting(false)
    }
  }

  if (editing) {
    return (
      <form className={styles.rename} onSubmit={handleSubmit} noValidate aria-busy={submitting}>
        <TextField
          ref={inputRef}
          label={`New name of ${profile.name}`}
          hint={`Up to ${MAX_NAME_LENGTH} characters, different from the other profiles of this account.`}
          name="profileName"
          autoComplete="off"
          maxLength={MAX_NAME_LENGTH}
          value={name}
          onChange={(event) => setName(event.target.value)}
          error={error}
          required
        />
        <div className={styles.manage}>
          <Button type="submit" disabled={submitting}>
            {submitting ? 'Saving…' : 'Save the name'}
          </Button>
          <Button variant="secondary" onClick={cancel} disabled={submitting}>
            Cancel
          </Button>
        </div>
      </form>
    )
  }

  return (
    <div className={styles.manage}>
      <Button ref={renameRef} variant="secondary" onClick={open} disabled={disabled} aria-label={`Rename ${profile.name}`}>
        Rename
      </Button>
      <Button variant="secondary" onClick={onDelete} disabled={disabled} aria-label={`Delete ${profile.name}`}>
        Delete
      </Button>
    </div>
  )
}

function NewProfileForm({ first, onCreated }: { first: boolean; onCreated: (profile: Profile) => void }) {
  const [name, setName] = useState('')
  const [error, setError] = useState<string | undefined>()
  const [submitting, setSubmitting] = useState(false)
  const ref = useRef<HTMLInputElement>(null)

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const trimmed = name.trim()
    if (!trimmed) {
      setError('Enter a name for the profile.')
      return ref.current?.focus()
    }
    setError(undefined)
    setSubmitting(true)
    try {
      const profile = await createProfile(trimmed)
      setName('')
      onCreated(profile)
    } catch (failure) {
      // A refused name or the limit: the server's message, on the field (ADR-0021).
      setError((failure instanceof ApiError && failure.fields.name) || describeError(failure))
      ref.current?.focus()
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <form className={formStyles.form} onSubmit={handleSubmit} noValidate aria-busy={submitting}>
      <TextField
        ref={ref}
        label={first ? 'Name of your first profile' : 'New profile'}
        hint={`Up to ${MAX_NAME_LENGTH} characters, different from the other profiles of this account.`}
        name="profileName"
        autoComplete="off"
        maxLength={MAX_NAME_LENGTH}
        value={name}
        onChange={(event) => setName(event.target.value)}
        error={error}
        required
      />
      <Button type="submit" variant={first ? 'primary' : 'secondary'} className={formStyles.submit} disabled={submitting}>
        {submitting ? 'Creating…' : 'Create the profile'}
      </Button>
    </form>
  )
}
