import {
  Button, Center, Group, Loader, Modal, NumberInput, Paper, Select, Stack, Text, Textarea,
  TextInput, UnstyledButton,
} from '@mantine/core'
import { useRef, useState, type FormEvent } from 'react'
import { Link, useLocation, useNavigate, useParams } from 'react-router'
import { ApiError } from '../api/client'
import { goalNames, type Badge, type GoalKind } from '../api/types'
import { useChange } from '../api/useChange'
import { useBadges } from '../api/useDaily'
import { BadgePreview } from '../components/BadgePreview'
import { problemWith, useChosenPicture, type ChosenPicture } from '../components/chosenPicture'
import { LeaveQuestion } from '../components/LeaveQuestion'
import { Notice } from '../components/Notice'
import { PageHead } from '../components/PageHead'
import { PictureButton } from '../components/PictureButton'
import { ErrorNotice, Problem } from '../components/Problem'
import { Tag } from '../components/Tag'
import { colors } from '../theme/theme'

const kinds = Object.entries(goalNames).map(([value, label]) => ({ value, label }))
const FORM = 'badge-form'
const units: Record<GoalKind, string> = {
  streak_days: 'Days in a row with the whole routine done.',
  scans_completed: 'Skin scans taken in total.',
  routine_adherence: 'Routine steps ticked in total.',
}

/** What the page of a badge that was just added says about its picture. */
interface Added { picture: 'fine' | 'failed'; reason?: string }

/** /badges/new and /badges/7: the form, the picture, and the badge as the app draws it. */
export function BadgePage() {
  const { id } = useParams()
  const badges = useBadges()
  if (badges.isError && !badges.data) {
    return (
      <Problem
        error={badges.error} onRetry={() => void badges.refetch()} retrying={badges.isFetching}
      />
    )
  }
  if (!badges.data) return <Center p="xl"><Loader aria-label="Loading the badge" /></Center>
  const badge = badges.data.find((item) => String(item.id) === id) ?? null
  if (id && !badge) {
    return (
      <>
        <PageHead title="Badge not found" subtitle="The link is wrong." />
        <Link className="link" to="/badges">Back to the badges</Link>
      </>
    )
  }
  return <BadgeForm key={id ?? 'new'} badge={badge} />
}

function BadgeForm({ badge }: { badge: Badge | null }) {
  const navigate = useNavigate()
  const justAdded = (useLocation().state as { added?: Added } | null)?.added
  const change = useChange(['badges'])
  const sendPicture = useChange(['badges'])
  const chosen = useChosenPicture()
  const [title, setTitle] = useState(badge?.title ?? '')
  const [kind, setKind] = useState<GoalKind>(badge?.criteria_type ?? 'streak_days')
  const [goal, setGoal] = useState<string | number>(badge?.criteria_value ?? '')
  const [words, setWords] = useState(badge?.description ?? '')
  const [tried, setTried] = useState(false)
  const form = useRef<HTMLFormElement>(null)
  const leaving = useRef(false)
  const locked = badge?.goal_locked ?? false

  const goalIsFine = Number(goal) >= 1 && Number(goal) <= 1000
  const now = {
    title: title.trim(), criteria_type: kind, criteria_value: Number(goal),
    description: words.trim(),
  }
  // a new badge sends everything; an existing one only what changed
  const changes = Object.fromEntries(Object.entries(now).filter(([field, value]) =>
    !badge || value !== badge[field as keyof typeof now]))
  const touched = badge
    ? Object.keys(changes).length > 0
    : Boolean(title || goal || words || chosen.file || kind !== 'streak_days')
  const errors = {
    title: !now.title && 'Write the title',
    goal: !goalIsFine && 'Write a number from 1 to 1000',
    words: !now.description && 'Write the goal in words',
  }
  const shown = tried ? errors : ({} as Partial<typeof errors>)
  const saving = change.isPending || sendPicture.isPending

  const submit = (event: FormEvent) => {
    event.preventDefault()
    setTried(true)
    if (saving) return
    if (Object.values(errors).some(Boolean)) {
      setTimeout(() => form.current?.querySelector<HTMLElement>('[aria-invalid=true]')?.focus())
      return
    }
    if (Object.keys(changes).length === 0) {
      void navigate('/badges')
      return
    }
    change.mutate({
      method: badge ? 'PATCH' : 'POST', path: `/admin/badges${badge ? `/${badge.id}` : ''}`,
      body: changes,
    }, {
      onSuccess: (answer) => {
        leaving.current = true
        if (badge) {
          void navigate('/badges')
          return
        }
        const { id } = answer as Badge
        const open = (added: Added) =>
          void navigate(`/badges/${id}`, { replace: true, state: { added } })
        if (!chosen.file) {
          open({ picture: 'fine' })
          return
        }
        // the badge is saved whatever happens to its picture: never send the badge again
        sendPicture.mutate({
          method: 'PUT', path: `/admin/badges/${id}/picture`, body: chosen.file,
        }, {
          onSuccess: () => open({ picture: 'fine' }),
          onError: (error) => open({
            picture: 'failed',
            reason: error instanceof ApiError ? error.message : 'The server did not answer',
          }),
        })
      },
    })
  }

  return (
    <>
      <Link className="link" to="/badges">Back to the badges</Link>
      <PageHead
        title={badge ? 'Edit badge' : 'Add a badge'}
        subtitle={badge ? badge.title : 'The preview shows it as the app draws it.'}
        action={<Button type="submit" form={FORM} loading={saving}>{badge ? 'Save' : 'Add badge'}</Button>}
      />
      {justAdded?.picture === 'failed' && (
        <Notice title="Badge added, but its picture was not saved">
          {justAdded.reason}. Choose the picture again below.
        </Notice>
      )}
      {justAdded?.picture === 'fine' && (
        <Notice tone="info" title="Badge added">
          Users who already reached the goal get it the next time they tick a step or take a scan.
        </Notice>
      )}
      <ErrorNotice error={change.error} />
      <form id={FORM} ref={form} onSubmit={submit} noValidate className="product-form">
        <Stack>
          <Paper withBorder radius="lg" p="lg">
            <Stack>
              <TextInput
                label="Title" description="Short: users read it under the picture." maxLength={40}
                autoComplete="off" value={title} error={shown.title}
                onChange={(event) => setTitle(event.currentTarget.value)}
              />
              <Group grow align="flex-start">
                <Select
                  label="Earned by" data={kinds} value={kind} allowDeselect={false} disabled={locked}
                  onChange={(value) => setKind(value as GoalKind)}
                />
                <NumberInput
                  label="Goal" value={goal} error={shown.goal} disabled={locked} allowDecimal={false}
                  allowNegative={false} clampBehavior="none" description={units[kind]}
                  inputWrapperOrder={['label', 'input', 'error', 'description']} onChange={setGoal}
                />
              </Group>
              {locked && (
                <Notice tone="info" title="The goal no longer changes">
                  Somebody has already earned this badge. For another goal, switch it off and add a new
                  badge.
                </Notice>
              )}
              <Textarea
                label="Goal in words" autosize minRows={2} maxLength={150} value={words}
                description="One sentence, e.g. “Complete your routine 14 days in a row.” The app does not show it yet."
                error={shown.words} onChange={(event) => setWords(event.currentTarget.value)}
              />
            </Stack>
          </Paper>
          {badge ? <PictureCard badge={badge} /> : <NewPictureCard chosen={chosen} saving={saving} />}
          {badge && <StatusCard badge={badge} />}
        </Stack>
        <Paper withBorder radius="lg" p="lg" component="section" aria-label="In the app">
          <Text fw={600} mb="sm">In the app</Text>
          <BadgePreview
            title={now.title} kind={kind} goal={goalIsFine ? Number(goal) : 1}
            picture={badge ? badge.icon_url : chosen.url}
          />
        </Paper>
      </form>
      <LeaveQuestion touched={touched} leaving={leaving} what="badge" />
    </>
  )
}

// the mobile app draws badge pictures from Phase 8 on: until then this says so
const ADVICE = 'JPEG or PNG. A square picture is best: it is cut into a circle. '
  + 'The app shows its own icon until its next update.'

function NewPictureCard({ chosen, saving }: { chosen: ChosenPicture; saving: boolean }) {
  return (
    <Paper withBorder radius="lg" p="lg">
      <Stack gap="xs" align="flex-start">
        <Text fz={14} fw={500}>Picture (optional)</Text>
        {chosen.refused && <Notice title={chosen.refused} />}
        <PictureButton has={chosen.file !== null} loading={saving} onChoose={chosen.choose} />
        {chosen.file && (
          <Group gap="xs">
            <Text fz={14} style={{ overflowWrap: 'anywhere' }}>{chosen.file.name}</Text>
            <UnstyledButton
              className="link" aria-label="Remove the picture" disabled={saving}
              onClick={chosen.clear}
            >
              Remove
            </UnstyledButton>
          </Group>
        )}
        <Text fz={13} c={colors.muted}>
          {ADVICE} Saved together with the badge.
        </Text>
      </Stack>
    </Paper>
  )
}

/** Saved as soon as a file is chosen: it does not wait for the Save button. */
function PictureCard({ badge }: { badge: Badge }) {
  const change = useChange(['badges'])
  const [refused, setRefused] = useState('')
  const path = `/admin/badges/${badge.id}/picture`
  const choose = (file: File) => {
    change.reset()
    const problem = problemWith(file)
    setRefused(problem)
    if (!problem) change.mutate({ method: 'PUT', path, body: file })
  }
  return (
    <Paper withBorder radius="lg" p="lg">
      <Stack gap="xs" align="flex-start">
        <Text fz={14} fw={500}>Picture</Text>
        {refused && <Notice title={refused} />}
        <ErrorNotice error={change.error} />
        {change.isSuccess && !refused && (
          <Notice tone="info" title={badge.icon_url ? 'Picture saved' : 'Picture removed'} />
        )}
        <Group>
          <PictureButton
            has={badge.icon_url !== null} loading={change.isPending} onChoose={choose}
          />
          {badge.icon_url && (
            <UnstyledButton
              className="link" disabled={change.isPending}
              onClick={() => { setRefused(''); change.mutate({ method: 'DELETE', path }) }}
            >
              Use the app’s icon
            </UnstyledButton>
          )}
        </Group>
        <Text fz={13} c={colors.muted}>{ADVICE} Saved as soon as you choose it.</Text>
      </Stack>
    </Paper>
  )
}

function StatusCard({ badge }: { badge: Badge }) {
  const [asking, setAsking] = useState(false)
  const change = useChange(['badges'], () => setAsking(false))
  const save = (is_active: boolean) => change.mutate({
    method: 'PATCH', path: `/admin/badges/${badge.id}`, body: { is_active },
  })
  return (
    <Paper withBorder radius="lg" p="lg">
      <Stack gap="xs" align="flex-start">
        <Group gap="xs">
          {badge.is_active ? <Tag tone="good">Active</Tag> : <Tag tone="plain">Off</Tag>}
          <Text fz={14}>
            {badge.users === null ? 'Fewer than 5 users have it'
              : badge.users === 0 ? 'Nobody has it yet' : `${badge.users} users have it`}
          </Text>
        </Group>
        {badge.is_active ? (
          <Button variant="outline" onClick={() => { change.reset(); setAsking(true) }}>
            Switch off
          </Button>
        ) : (
          <Button variant="outline" loading={change.isPending} onClick={() => save(true)}>
            Switch on
          </Button>
        )}
        <Text fz={13} c={colors.muted}>
          {badge.is_active
            ? 'Badges are never deleted: users who have one keep it.'
            : 'Nobody can earn it now. Users who have it still see it.'}
        </Text>
        {!asking && <ErrorNotice error={change.error} />}
      </Stack>
      <Modal
        opened={asking} onClose={() => setAsking(false)} centered title="Switch off this badge?"
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        <Stack>
          <ErrorNotice error={change.error} />
          <Text>
            Nobody can earn <b>{badge.title}</b> any more, and users who do not have it no longer see
            it. Users who have it keep it. You can switch it on again.
          </Text>
          <Group justify="flex-end">
            <Button variant="default" onClick={() => setAsking(false)}>Cancel</Button>
            <Button loading={change.isPending} onClick={() => save(false)}>Switch it off</Button>
          </Group>
        </Stack>
      </Modal>
    </Paper>
  )
}
