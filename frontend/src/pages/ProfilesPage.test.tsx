import { screen, waitFor, within } from '@testing-library/react'
import userEvent from '@testing-library/user-event'
import { describe, expect, it } from 'vitest'
import type { Account, Profile } from '../api/identity'
import { callsTo, emptyResponse, jsonResponse, mockApi, signedInRoutes, testAccount, testProfile, type Route } from '../test/http'
import { renderApp } from '../test/render'

const sam: Profile = { id: 'p2', name: 'Sam', createdAt: '2026-11-02T09:00:00Z' }

/** A session just after sign-in: no profile is active yet. */
const noProfile: Account = { ...testAccount, profileId: null }

function household(routes: Record<string, Route> = {}, account: Account = noProfile, profiles: Profile[] = [testProfile, sam]) {
  return mockApi({
    ...signedInRoutes(account),
    'GET /api/identity/profiles': () => jsonResponse(profiles),
    'GET /api/library/media': () => jsonResponse([]),
    ...routes,
  })
}

/** The server re-issues the session with the chosen profile. */
function selecting(): Record<string, Route> {
  return {
    'POST /api/identity/profiles/p1/select': () => jsonResponse({ ...testAccount, profileId: 'p1' }),
    'POST /api/identity/profiles/p2/select': () => jsonResponse({ ...testAccount, profileId: 'p2' }),
  }
}

describe('ProfilesPage', () => {
  it('is shown instead of a viewing screen while no profile is chosen', async () => {
    const fetch = household()
    renderApp('/search')

    expect(await screen.findByRole('heading', { level: 1, name: 'Who is watching?' })).toBeInTheDocument()
    const list = await screen.findByRole('list', { name: 'Profiles' })
    expect(within(list).getByRole('button', { name: /^Camille/ })).toBeInTheDocument()
    expect(within(list).getByRole('button', { name: /^Sam/ })).toBeInTheDocument()
    // The viewing screen did not load anything for a session without a profile.
    expect(fetch.mock.calls.some(([url]) => String(url).startsWith('/api/library'))).toBe(false)
  })

  it('comes right after signing in, since a new session has no profile', async () => {
    household({
      'GET /api/identity/auth/me': () => jsonResponse({ error: 'unauthenticated', message: 'Sign in to continue.' }, 401),
      'POST /api/identity/auth/sign-in': () => jsonResponse(noProfile),
    })
    renderApp('/sign-in')

    await userEvent.type(await screen.findByLabelText('Email address'), 'camille@home.example')
    await userEvent.type(screen.getByLabelText('Password'), 'a long passphrase{Enter}')

    expect(await screen.findByRole('heading', { level: 1, name: 'Who is watching?' })).toBeInTheDocument()
  })

  it('also stands in front of the player', async () => {
    household()
    renderApp('/watch/m1')
    expect(await screen.findByRole('heading', { level: 1, name: 'Who is watching?' })).toBeInTheDocument()
  })

  it('makes the chosen profile active, then opens the screen that was asked for', async () => {
    const fetch = household(selecting())
    renderApp('/search')

    await userEvent.click(await screen.findByRole('button', { name: /^Sam/ }))

    expect(callsTo(fetch, 'POST /api/identity/profiles/p2/select')).toHaveLength(1)
    expect(await screen.findByRole('heading', { level: 1, name: 'Search' })).toBeInTheDocument()
    // The header shows who is watching.
    const header = screen.getByRole('banner')
    expect(await within(header).findByText('Sam')).toBeInTheDocument()
    expect(within(header).getByRole('link', { name: 'Switch profile' })).toHaveAttribute('href', '/profiles')
  })

  it('can be used with the keyboard only', async () => {
    const fetch = household(selecting())
    renderApp('/')
    const user = userEvent.setup()

    await screen.findByRole('list', { name: 'Profiles' })
    await user.tab()
    expect(screen.getByRole('button', { name: /^Camille/ })).toHaveFocus()
    // Each profile is followed by its own Rename and Delete buttons.
    await user.tab()
    expect(screen.getByRole('button', { name: 'Rename Camille' })).toHaveFocus()
    await user.tab()
    expect(screen.getByRole('button', { name: 'Delete Camille' })).toHaveFocus()
    await user.tab()
    expect(screen.getByRole('button', { name: /^Sam/ })).toHaveFocus()
    await user.keyboard('{Enter}')

    await waitFor(() => expect(callsTo(fetch, 'POST /api/identity/profiles/p2/select')).toHaveLength(1))
  })

  it('switches profile from the header, marking the current one', async () => {
    const fetch = household(selecting(), testAccount)
    renderApp('/')

    const header = await screen.findByRole('banner')
    expect(await within(header).findByText('Camille')).toBeInTheDocument()
    await userEvent.click(within(header).getByRole('link', { name: 'Switch profile' }))

    expect(await screen.findByRole('button', { name: /^Camille/ })).toHaveAttribute('aria-current', 'true')
    expect(screen.getByRole('button', { name: /^Sam/ })).not.toHaveAttribute('aria-current')
    await userEvent.click(screen.getByRole('button', { name: /^Sam/ }))

    expect(callsTo(fetch, 'POST /api/identity/profiles/p2/select')).toHaveLength(1)
    // The new profile's name is read again: the screens now show Sam's list and progress.
    expect(await within(await screen.findByRole('banner')).findByText('Sam')).toBeInTheDocument()
  })

  it('shows the profile screen again when a renewal after a refused call has lost the profile', async () => {
    // A call answers 401, the session is renewed, and the new token has no profile any more.
    household(
      {
        'GET /api/library/media': () => jsonResponse({ error: 'unauthenticated', message: 'Sign in to continue.' }, 401),
        'POST /api/identity/auth/refresh': () => jsonResponse(noProfile),
      },
      testAccount,
    )
    renderApp('/')

    expect(await screen.findByRole('heading', { level: 1, name: 'Who is watching?' })).toBeInTheDocument()
  })

  it('reads the list again when the chosen profile was deleted meanwhile', async () => {
    let profiles = [testProfile, sam]
    household({
      'GET /api/identity/profiles': () => jsonResponse(profiles),
      'POST /api/identity/profiles/p2/select': () => {
        profiles = [testProfile]
        return jsonResponse({ error: 'not_found', message: 'This address does not exist.' }, 404)
      },
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: /^Sam/ }))

    expect(await screen.findByRole('alert')).toHaveTextContent('This address does not exist.')
    await waitFor(() => expect(screen.queryByRole('button', { name: /^Sam/ })).not.toBeInTheDocument())
    expect(screen.getByRole('button', { name: /^Camille/ })).toBeInTheDocument()
  })

  it('shows the server message when a profile cannot be chosen', async () => {
    household({
      'POST /api/identity/profiles/p2/select': () =>
        jsonResponse({ error: 'service_unavailable', message: 'This part of HomeFlix is temporarily unavailable.' }, 503),
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: /^Sam/ }))

    const alert = await screen.findByRole('alert')
    expect(alert).toHaveTextContent('This part of HomeFlix is temporarily unavailable.')
    expect(alert).toHaveFocus()
    expect(screen.getByRole('button', { name: /^Sam/ })).toBeEnabled()
  })

  it('asks for a first profile when the account has none', async () => {
    household({}, noProfile, [])
    renderApp('/')

    expect(await screen.findByText('This account has no profile yet. Create one to start watching.')).toBeInTheDocument()
    expect(screen.getByLabelText('Name of your first profile')).toBeInTheDocument()
    expect(screen.queryByRole('list', { name: 'Profiles' })).not.toBeInTheDocument()
  })

  it('creates a profile and lists it', async () => {
    let profiles = [testProfile]
    const fetch = household({
      'GET /api/identity/profiles': () => jsonResponse(profiles),
      'POST /api/identity/profiles': () => {
        profiles = [testProfile, sam]
        return jsonResponse(sam, 201)
      },
    })
    renderApp('/')

    await userEvent.type(await screen.findByLabelText('New profile'), '  Sam ')
    await userEvent.click(screen.getByRole('button', { name: 'Create the profile' }))

    const notice = await screen.findByRole('status')
    expect(notice).toHaveTextContent('The profile Sam was created. Choose it to start watching.')
    expect(notice).toHaveFocus()
    expect(JSON.parse(String(callsTo(fetch, 'POST /api/identity/profiles')[0][1]?.body))).toEqual({ name: 'Sam' })
    expect(await screen.findByRole('button', { name: /^Sam/ })).toBeInTheDocument()
    expect(screen.getByLabelText('New profile')).toHaveValue('')
  })

  it('checks the name before sending it', async () => {
    const fetch = household()
    renderApp('/')

    await userEvent.type(await screen.findByLabelText('New profile'), '   ')
    await userEvent.click(screen.getByRole('button', { name: 'Create the profile' }))

    expect(screen.getByText('Enter a name for the profile.')).toBeInTheDocument()
    expect(screen.getByLabelText('New profile')).toHaveFocus()
    expect(callsTo(fetch, 'POST /api/identity/profiles')).toHaveLength(0)
  })

  it('shows on the field why the server refused the name', async () => {
    household({
      'POST /api/identity/profiles': () =>
        jsonResponse({ error: 'profile_name_taken', message: 'A profile with this name already exists.' }, 409),
    })
    renderApp('/')

    const field = await screen.findByLabelText('New profile')
    await userEvent.type(field, 'Sam')
    await userEvent.click(screen.getByRole('button', { name: 'Create the profile' }))

    expect(await screen.findByText('A profile with this name already exists.')).toBeInTheDocument()
    expect(field).toHaveAttribute('aria-invalid', 'true')
    expect(field).toHaveFocus()
  })

  it('offers no new profile once the account has five', async () => {
    const five = ['A', 'B', 'C', 'D', 'E'].map((name, index) => ({ ...testProfile, id: `p${index + 1}`, name }))
    household({}, noProfile, five)
    renderApp('/')

    expect(await screen.findByText('This account has the maximum of 5 profiles.')).toBeInTheDocument()
    expect(screen.queryByRole('button', { name: 'Create the profile' })).not.toBeInTheDocument()
  })

  it('offers to try again when the profiles cannot be loaded', async () => {
    let up = false
    household({
      'GET /api/identity/profiles': () =>
        up
          ? jsonResponse([testProfile])
          : jsonResponse({ error: 'service_unavailable', message: 'This part of HomeFlix is temporarily unavailable. Please try again in a moment.' }, 503),
    })
    renderApp('/')

    expect(await screen.findByRole('heading', { name: 'The profiles cannot be shown' })).toBeInTheDocument()
    up = true
    await userEvent.click(screen.getByRole('button', { name: 'Try again' }))
    expect(await screen.findByRole('button', { name: /^Camille/ })).toBeInTheDocument()
  })

  it('lets the user sign out without choosing a profile', async () => {
    const fetch = household()
    renderApp('/')
    await screen.findByRole('list', { name: 'Profiles' })

    await userEvent.click(screen.getByRole('button', { name: 'Sign out' }))

    expect(await screen.findByRole('heading', { name: 'Sign in' })).toBeInTheDocument()
    expect(callsTo(fetch, 'POST /api/identity/auth/sign-out')).toHaveLength(1)
  })

  it('renames a profile and lists it under its new name', async () => {
    let profiles = [testProfile, sam]
    const fetch = household({
      'GET /api/identity/profiles': () => jsonResponse(profiles),
      'PUT /api/identity/profiles/p2': ({ init }) => {
        profiles = [testProfile, { ...sam, name: JSON.parse(String(init?.body)).name }]
        return jsonResponse(profiles[1])
      },
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Rename Sam' }))
    const field = screen.getByLabelText('New name of Sam')
    expect(field).toHaveFocus()
    expect(field).toHaveValue('Sam')
    await userEvent.clear(field)
    await userEvent.type(field, '  Samuel ')
    await userEvent.click(screen.getByRole('button', { name: 'Save the name' }))

    const notice = await screen.findByRole('status')
    expect(notice).toHaveTextContent('The profile Sam is now named Samuel.')
    expect(notice).toHaveFocus()
    expect(JSON.parse(String(callsTo(fetch, 'PUT /api/identity/profiles/p2')[0][1]?.body))).toEqual({ name: 'Samuel' })
    expect(await screen.findByRole('button', { name: /^Samuel/ })).toBeInTheDocument()
    expect(screen.queryByLabelText('New name of Sam')).not.toBeInTheDocument()
  })

  it('checks the new name before sending it, and shows why the server refused it', async () => {
    const fetch = household({
      'PUT /api/identity/profiles/p2': () =>
        jsonResponse({ error: 'profile_name_taken', message: 'A profile with this name already exists.' }, 409),
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Rename Sam' }))
    const field = screen.getByLabelText('New name of Sam')
    await userEvent.clear(field)
    await userEvent.click(screen.getByRole('button', { name: 'Save the name' }))
    expect(screen.getByText('Enter a name for the profile.')).toBeInTheDocument()
    expect(field).toHaveFocus()
    expect(callsTo(fetch, 'PUT /api/identity/profiles/p2')).toHaveLength(0)

    await userEvent.type(field, 'Camille')
    await userEvent.click(screen.getByRole('button', { name: 'Save the name' }))
    expect(await screen.findByText('A profile with this name already exists.')).toBeInTheDocument()
    expect(field).toHaveAttribute('aria-invalid', 'true')
    expect(field).toHaveFocus()
  })

  it('cancels a rename and gives the focus back to its button', async () => {
    const fetch = household()
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Rename Sam' }))
    await userEvent.click(screen.getByRole('button', { name: 'Cancel' }))

    expect(screen.getByRole('button', { name: 'Rename Sam' })).toHaveFocus()
    expect(callsTo(fetch, 'PUT /api/identity/profiles/p2')).toHaveLength(0)
  })

  it('deletes a profile only after confirmation', async () => {
    let profiles = [testProfile, sam]
    const fetch = household({
      'GET /api/identity/profiles': () => jsonResponse(profiles),
      'DELETE /api/identity/profiles/p2': () => {
        profiles = [testProfile]
        return emptyResponse()
      },
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete Sam' }))
    const dialog = screen.getByRole('dialog', { name: 'Delete this profile?' })
    expect(dialog).toHaveTextContent('with its favourites and viewing progress')
    await userEvent.click(within(dialog).getByRole('button', { name: 'Keep the profile' }))
    expect(callsTo(fetch, 'DELETE /api/identity/profiles/p2')).toHaveLength(0)

    await userEvent.click(screen.getByRole('button', { name: 'Delete Sam' }))
    await userEvent.click(screen.getByRole('button', { name: 'Delete the profile' }))

    const notice = await screen.findByRole('status')
    expect(notice).toHaveTextContent('The profile Sam was deleted.')
    expect(notice).toHaveFocus()
    expect(callsTo(fetch, 'DELETE /api/identity/profiles/p2')).toHaveLength(1)
    await waitFor(() => expect(screen.queryByRole('button', { name: /^Sam/ })).not.toBeInTheDocument())
  })

  it('keeps the dialog open with the server message when the profile cannot be deleted', async () => {
    household({
      'DELETE /api/identity/profiles/p2': () =>
        jsonResponse({ error: 'service_unavailable', message: 'This part of HomeFlix is temporarily unavailable.' }, 503),
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete Sam' }))
    await userEvent.click(screen.getByRole('button', { name: 'Delete the profile' }))

    const dialog = screen.getByRole('dialog', { name: 'Delete this profile?' })
    expect(await within(dialog).findByRole('alert')).toHaveTextContent('This part of HomeFlix is temporarily unavailable.')
    expect(within(dialog).getByRole('button', { name: 'Delete the profile' })).toBeEnabled()
  })

  it('tells the user to choose another profile after deleting the current one', async () => {
    household({ 'DELETE /api/identity/profiles/p1': () => emptyResponse() }, testAccount)
    renderApp('/profiles')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete Camille' }))
    await userEvent.click(screen.getByRole('button', { name: 'Delete the profile' }))

    expect(await screen.findByRole('status')).toHaveTextContent('Choose another profile to keep watching.')
  })

  it('renews the session right after deleting the active profile, which leaves no profile active', async () => {
    let renewed = false
    let profiles = [testProfile, sam]
    const fetch = household(
      {
        'DELETE /api/identity/profiles/p1': () => {
          profiles = [sam]
          return emptyResponse()
        },
        // The server drops the deleted profile from the renewed token.
        'POST /api/identity/auth/refresh': () => {
          renewed = true
          return jsonResponse(noProfile)
        },
        'GET /api/identity/profiles': () => jsonResponse(profiles),
      },
      testAccount,
    )
    renderApp('/profiles')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete Camille' }))
    await userEvent.click(screen.getByRole('button', { name: 'Delete the profile' }))

    await waitFor(() => expect(renewed).toBe(true))
    expect(callsTo(fetch, 'POST /api/identity/auth/refresh')).toHaveLength(1)
    expect(await screen.findByRole('status')).toHaveTextContent('Choose another profile')
    // No viewing screen is reachable with the deleted profile: the picker stands in front of them.
    expect(screen.getByRole('heading', { level: 1, name: 'Who is watching?' })).toBeInTheDocument()
    expect(screen.queryByText('Current')).not.toBeInTheDocument()
    expect(screen.queryByRole('link', { name: 'Switch profile' })).not.toBeInTheDocument()
  })

  it('does not renew the session when another profile is deleted', async () => {
    const fetch = household({ 'DELETE /api/identity/profiles/p2': () => emptyResponse() }, testAccount)
    renderApp('/profiles')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete Sam' }))
    await userEvent.click(screen.getByRole('button', { name: 'Delete the profile' }))

    expect(await screen.findByRole('status')).toHaveTextContent('The profile Sam was deleted.')
    expect(callsTo(fetch, 'POST /api/identity/auth/refresh')).toHaveLength(0)
  })

  it('keeps the focus on the confirm button while deleting and after a refusal', async () => {
    let release: (() => void) | undefined
    const fetch = household({
      'DELETE /api/identity/profiles/p2': () =>
        new Promise<Response>((resolve) => {
          release = () =>
            resolve(jsonResponse({ error: 'service_unavailable', message: 'This part of HomeFlix is temporarily unavailable.' }, 503))
        }),
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete Sam' }))
    const confirm = screen.getByRole('button', { name: 'Delete the profile' })
    confirm.focus()
    await userEvent.keyboard('{Enter}')

    const busy = await screen.findByRole('button', { name: 'Deleting…' })
    expect(busy).toHaveFocus()
    expect(busy).toHaveAttribute('aria-disabled', 'true')
    // A click while busy does not send the request again.
    await userEvent.click(busy)
    expect(callsTo(fetch, 'DELETE /api/identity/profiles/p2')).toHaveLength(1)

    release?.()
    const dialog = screen.getByRole('dialog', { name: 'Delete this profile?' })
    expect(await within(dialog).findByRole('alert')).toBeInTheDocument()
    expect(within(dialog).getByRole('button', { name: 'Delete the profile' })).toHaveFocus()
  })

  it('deletes the account from the profile screen, then shows the sign-in screen', async () => {
    let signedIn = true
    const fetch = household({
      'GET /api/identity/auth/me': () =>
        signedIn ? jsonResponse(noProfile) : jsonResponse({ error: 'unauthenticated', message: 'Sign in to continue.' }, 401),
      'DELETE /api/identity/auth/me': () => {
        signedIn = false
        return emptyResponse()
      },
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete my account' }))
    const dialog = screen.getByRole('dialog', { name: 'Delete your account?' })
    expect(callsTo(fetch, 'DELETE /api/identity/auth/me')).toHaveLength(0)
    await userEvent.click(within(dialog).getByRole('button', { name: 'Delete my account' }))

    expect(await screen.findByRole('heading', { name: 'Sign in' })).toBeInTheDocument()
    expect(screen.getByRole('status')).toHaveTextContent('Your account was deleted')
    expect(callsTo(fetch, 'DELETE /api/identity/auth/me')).toHaveLength(1)
  })

  it('keeps the account and tries again when its deletion failed', async () => {
    let up = false
    const fetch = household({
      'DELETE /api/identity/auth/me': () =>
        up
          ? emptyResponse()
          : jsonResponse({ error: 'service_unavailable', message: 'This part of HomeFlix is temporarily unavailable.' }, 503),
    })
    renderApp('/')

    await userEvent.click(await screen.findByRole('button', { name: 'Delete my account' }))
    await userEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Delete my account' }))
    expect(await screen.findByRole('alert')).toHaveTextContent('temporarily unavailable')

    up = true
    await userEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Delete my account' }))
    await waitFor(() => expect(callsTo(fetch, 'DELETE /api/identity/auth/me')).toHaveLength(2))
    expect(await screen.findByRole('heading', { name: 'Sign in' })).toBeInTheDocument()
  })
})
