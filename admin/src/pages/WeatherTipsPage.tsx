import {
  Button, Center, Group, Loader, Modal, NumberInput, Select, Stack, Switch, Table, Text, Textarea,
  TextInput, UnstyledButton,
} from '@mantine/core'
import { useState, type FormEvent } from 'react'
import {
  skinTypeNames, weatherNames, type SkinType, type Weather, type WeatherTip,
} from '../api/types'
import { useChange } from '../api/useChange'
import { useTips } from '../api/useDaily'
import { useConcerns } from '../api/useRules'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { pageOf } from '../components/paging'
import { ErrorNotice, Problem } from '../components/Problem'
import { Tag } from '../components/Tag'
import { count } from '../format'
import { colors } from '../theme/theme'

const options = (names: Record<string, string>) =>
  Object.entries(names).map(([value, label]) => ({ value, label }))
const ANY = 'any'
const NONE = 'none'
const skinName = (tip: WeatherTip) => (tip.skin_type ? skinTypeNames[tip.skin_type] : 'Any')

/** Design page 13. */
export function WeatherTipsPage() {
  const tips = useTips()
  const [open, setOpen] = useState<WeatherTip | 'new' | null>(null)
  const [text, setText] = useState('')
  const [weather, setWeather] = useState('')
  const [skin, setSkin] = useState('')
  const [page, setPage] = useState(0)

  const all = tips.data ?? []
  const shown = pageOf(all.filter((tip) =>
    tip.tip_text.toLowerCase().includes(text.trim().toLowerCase())
    && (!weather || tip.weather_condition === weather)
    && (!skin || (tip.skin_type ?? ANY) === skin)), page)
  const filter = (set: (value: string) => void) => (value: string | null) => {
    set(value ?? '')
    setPage(0)
  }
  const close = () => setOpen(null)

  return (
    <>
      <PageHead
        title="Weather tips"
        subtitle={`${tips.data ? count(all.length, 'tip') : 'Tips'} for the daily skin forecast.`}
        action={<Button onClick={() => setOpen('new')}>Add tip</Button>}
      />
      {tips.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the tips" /></Center>
      ) : tips.isError ? (
        <Problem error={tips.error} onRetry={() => void tips.refetch()} retrying={tips.isFetching} />
      ) : (
        <>
          <Group mb="md" gap="sm" className="filters">
            <TextInput
              aria-label="Search the text" placeholder="Search the text" w={300} value={text}
              onChange={(event) => filter(setText)(event.currentTarget.value)}
            />
            <Select
              aria-label="Weather" w={150} value={weather} allowDeselect={false}
              onChange={filter(setWeather)}
              data={[{ value: '', label: 'All weather' }, ...options(weatherNames)]}
            />
            <Select
              aria-label="Skin type" w={160} value={skin} allowDeselect={false}
              onChange={filter(setSkin)}
              data={[{ value: '', label: 'All skin types' }, { value: ANY, label: 'Any' },
                ...options(skinTypeNames)]}
            />
          </Group>
          <ListTable minWidth={860}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>Weather</Table.Th><Table.Th>Skin type</Table.Th><Table.Th>Tip</Table.Th>
                  <Table.Th>Priority</Table.Th><Table.Th>Status</Table.Th>
                  <Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {shown.rows.map((tip) => (
                  <Table.Tr key={tip.id}>
                    <Table.Td style={{ whiteSpace: 'nowrap' }}>
                      {weatherNames[tip.weather_condition]}
                    </Table.Td>
                    <Table.Td data-label="Skin type">
                      {skinName(tip)}
                      {tip.concern && (
                        <Text fz={13} c={colors.muted} style={{ whiteSpace: 'nowrap' }}>
                          First for {tip.concern.name.toLowerCase()}
                        </Text>
                      )}
                    </Table.Td>
                    <Table.Td data-label="Tip" className="long">{tip.tip_text}</Table.Td>
                    <Table.Td data-label="Priority">{tip.priority}</Table.Td>
                    <Table.Td data-label="Status">
                      {tip.is_active ? <Tag tone="good">Active</Tag> : <Tag tone="plain">Off</Tag>}
                    </Table.Td>
                    <Table.Td className="actions">
                      <UnstyledButton
                        className="link" onClick={() => setOpen(tip)}
                        aria-label={`Edit ${weatherNames[tip.weather_condition]}, ${skinName(tip)}: ${tip.tip_text}`}
                      >
                        Edit
                      </UnstyledButton>
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          <Pager page={shown} onPage={setPage} />
          <Text fz={14} c={colors.muted} mt="sm">
            Each user gets one tip a day, at 11:00: first one for their own skin type, then one for a
            concern they have, then the highest priority.
          </Text>
        </>
      )}
      <Modal
        opened={open !== null} onClose={close} centered size="lg"
        title={open === 'new' ? 'Add a tip' : 'Edit a tip'}
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        {open && <TipForm tip={open === 'new' ? null : open} onDone={close} />}
      </Modal>
    </>
  )
}

function TipForm({ tip, onDone }: { tip: WeatherTip | null; onDone: () => void }) {
  const concerns = useConcerns()
  const change = useChange(['tips'], onDone)
  const [weather, setWeather] = useState<Weather | null>(tip?.weather_condition ?? null)
  const [skin, setSkin] = useState<string>(tip?.skin_type ?? ANY)
  const [concern, setConcern] = useState(tip?.concern ? String(tip.concern.id) : NONE)
  const [text, setText] = useState(tip?.tip_text ?? '')
  const [priority, setPriority] = useState<string | number>(tip?.priority ?? 1)
  const [active, setActive] = useState(tip?.is_active ?? true)
  const [checked, setChecked] = useState(false)

  const errors = {
    weather: !weather && 'Choose the weather',
    text: !text.trim() && 'Write the tip',
    priority: !(Number(priority) >= 1 && Number(priority) <= 10) && 'Write a number from 1 to 10',
  }
  const shown = checked ? errors : ({} as Partial<typeof errors>)
  const submit = (event: FormEvent) => {
    event.preventDefault()
    setChecked(true)
    if (change.isPending || Object.values(errors).some(Boolean)) return
    const now = {
      weather_condition: weather, skin_type: skin === ANY ? null : skin as SkinType,
      concern_id: concern === NONE ? null : Number(concern), tip_text: text.trim(),
      priority: Number(priority), is_active: active,
    }
    const before = tip && { ...tip, concern_id: tip.concern?.id ?? null }
    // a new tip sends everything; an existing one only what changed
    const body = Object.fromEntries(Object.entries(now).filter(([field, value]) =>
      !before || value !== before[field as keyof typeof now]))
    if (Object.keys(body).length === 0) onDone()
    else change.mutate({
      method: tip ? 'PATCH' : 'POST', path: `/admin/weather-tips${tip ? `/${tip.id}` : ''}`, body,
    })
  }
  return (
    <form onSubmit={submit} noValidate>
      <Stack>
        <ErrorNotice error={change.error ?? concerns.error} />
        <div className="pair">
          <Select
            label="Weather" placeholder="Choose" data={options(weatherNames)} value={weather}
            allowDeselect={false} error={shown.weather}
            onChange={(value) => setWeather(value as Weather)}
          />
          <Select
            label="Skin type" value={skin} allowDeselect={false}
            data={[{ value: ANY, label: 'Any' }, ...options(skinTypeNames)]}
            onChange={(value) => setSkin(value ?? ANY)}
          />
        </div>
        <Textarea
          label="Tip" description="One or two short sentences. Users read it in the forecast." autosize
          minRows={3} maxLength={300} value={text} error={shown.text}
          onChange={(event) => setText(event.currentTarget.value)}
        />
        <div className="pair">
          <Select
            label="First for users with" value={concern} allowDeselect={false}
            description="A skin concern, if the tip is about one."
            data={[{ value: NONE, label: 'No concern' },
              // the saved one stays readable while the list loads
              ...(concerns.data ?? (tip?.concern ? [{ ...tip.concern, display_name: tip.concern.name }] : []))
                .map((item) => ({ value: String(item.id), label: item.display_name }))]}
            onChange={(value) => setConcern(value ?? NONE)}
          />
          <NumberInput
            label="Priority" description="From 1 to 10. The higher number wins." value={priority}
            allowDecimal={false} allowNegative={false} clampBehavior="none" error={shown.priority}
            onChange={setPriority}
          />
        </div>
        <Switch
          label="Active" checked={active} styles={{ label: { color: colors.ink } }}
          description="Off: nobody gets it any more. Every weather keeps one active tip for any skin type."
          onChange={(event) => setActive(event.currentTarget.checked)}
        />
        <Group justify="flex-end">
          <Button variant="default" onClick={onDone}>Cancel</Button>
          <Button type="submit" loading={change.isPending}>{tip ? 'Save' : 'Add tip'}</Button>
        </Group>
      </Stack>
    </form>
  )
}
