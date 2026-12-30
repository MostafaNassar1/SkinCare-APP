import {
  Button, Center, Group, Loader, NumberInput, Paper, Select, Stack, Switch, Text, Textarea,
  TextInput, UnstyledButton,
} from '@mantine/core'
import { useEffect, useRef, useState, type FormEvent } from 'react'
import { Link, useNavigate, useParams } from 'react-router'
import { ApiError } from '../api/client'
import {
  levelNames, skinTypeNames, stepNames, timeNames, weekdays, type Product, type Rule,
  type RuleProduct, type RuleTime, type SkinConcern, type SkinType, type StepCategory,
  type Weekday,
} from '../api/types'
import { useChange } from '../api/useChange'
import { useProducts } from '../api/useProducts'
import { useConcerns, useRules } from '../api/useRules'
import { useAdmin } from '../auth/useSession'
import { LeaveQuestion } from '../components/LeaveQuestion'
import { Notice } from '../components/Notice'
import { PageHead } from '../components/PageHead'
import { ErrorNotice, Problem } from '../components/Problem'
import { ProductPicture } from '../components/ProductPicture'
import { Tag } from '../components/Tag'
import { dayNames } from '../format'
import { colors } from '../theme/theme'

const options = (names: Record<string, string>) =>
  Object.entries(names).map(([value, label]) => ({ value, label }))
const FORM = 'rule-form'
const LISTS = ['rules', 'products'] // a product counts the rules that use it
const everyDay = [...weekdays]

/** Design page 12: /rules/new (super admins) and /rules/7 (moderators only read it). */
export function RulePage() {
  const { id } = useParams()
  const rules = useRules()
  const products = useProducts()
  const concerns = useConcerns()

  const needed = [rules, products, concerns]
  // lists already read stay good enough: a server that stops now must not wipe a filled-in form
  const failed = needed.find((query) => query.isError && !query.data)
  if (failed) {
    return (
      <Problem
        error={failed.error} onRetry={() => needed.forEach((query) => void query.refetch())}
        retrying={failed.isFetching}
      />
    )
  }
  if (!rules.data || !products.data || !concerns.data) {
    return <Center p="xl"><Loader aria-label="Loading the rule" /></Center>
  }
  const rule = rules.data.find((item) => String(item.id) === id) ?? null
  if (id && !rule) {
    return (
      <>
        <PageHead title="Rule not found" subtitle="The link is wrong." />
        <Link className="link" to="/rules">Back to the rules</Link>
      </>
    )
  }
  return (
    <RuleForm key={id ?? 'new'} rule={rule} catalogue={products.data} concerns={concerns.data} />
  )
}

function RuleForm({ rule, catalogue, concerns }: {
  rule: Rule | null; catalogue: Product[]; concerns: SkinConcern[]
}) {
  const superAdmin = useAdmin().role === 'super_admin'
  const navigate = useNavigate()
  const change = useChange(LISTS)
  const [concern, setConcern] = useState<string | null>(null) // only of a new rule
  const [step, setStep] = useState<StepCategory>(rule?.step_category ?? 'treat')
  const [title, setTitle] = useState(rule?.step_title ?? '')
  const [kind, setKind] = useState(rule?.product_type ?? '')
  const [description, setDescription] = useState(rule?.description ?? '')
  const [time, setTime] = useState<RuleTime>(rule?.time_of_day ?? 'evening')
  const [level, setLevel] = useState<Rule['min_severity']>(rule?.min_severity ?? 'mild')
  const [skinType, setSkinType] = useState<SkinType | null>(rule?.skin_type ?? null)
  const [days, setDays] = useState<Weekday[]>(rule?.days ?? everyDay)
  const [priority, setPriority] = useState<number | string>(rule?.priority ?? 10)
  const [products, setProducts] = useState<RuleProduct[]>(rule?.products ?? [])
  const [active, setActive] = useState(rule?.is_active ?? true)
  const [tried, setTried] = useState(false)
  const form = useRef<HTMLFormElement>(null)
  const leaving = useRef(false)

  const base = rule !== null && rule.concern === null
  const fixed = (locked: boolean) =>
    (locked || !superAdmin ? { readOnly: true, variant: 'filled' as const } : {})

  const before = {
    step_title: rule?.step_title, product_type: rule?.product_type,
    description: rule?.description, time_of_day: rule?.time_of_day,
    min_severity: rule?.min_severity, skin_type: rule?.skin_type, days: rule?.days,
    priority: rule?.priority, products: rule?.products.map((item) => item.id),
    is_active: rule?.is_active,
  }
  const now = {
    step_title: title.trim(), product_type: kind.trim(), description: description.trim() || null,
    time_of_day: time, min_severity: level, skin_type: skinType, days, priority,
    products: products.map((item) => item.id), is_active: active,
  }
  // a new rule sends everything; an existing one only what changed
  const changes = Object.fromEntries(Object.entries(now).filter(([field, value]) =>
    JSON.stringify(value) !== JSON.stringify(before[field as keyof typeof before])))
  const touched = superAdmin && (rule
    ? Object.keys(changes).length > 0
    : Boolean(concern || title || kind || description || products.length))

  const errors = {
    concern: !rule && !concern && 'Choose a concern',
    title: !now.step_title && 'Write a title',
    kind: !now.product_type && 'Write the kind of product',
    priority: !base && !(Number.isInteger(priority) && Number(priority) >= 1 && Number(priority) <= 100)
      && 'Write a number from 1 to 100',
    days: days.length === 0 && 'Choose at least one day',
  }
  const shown = tried ? errors : ({} as Partial<typeof errors>)

  const submit = (event: FormEvent) => {
    event.preventDefault()
    if (!superAdmin || change.isPending) return
    setTried(true)
    if (Object.values(errors).some(Boolean)) {
      setTimeout(() => form.current?.querySelector<HTMLElement>('[aria-invalid=true]')?.focus())
      return
    }
    if (Object.keys(changes).length === 0) {
      void navigate('/rules')
      return
    }
    change.mutate({
      method: rule ? 'PATCH' : 'POST',
      path: `/admin/rules${rule ? `/${rule.id}` : ''}`,
      body: rule ? changes : { ...now, concern_id: Number(concern), step_category: step },
    }, {
      onSuccess: () => {
        leaving.current = true
        void navigate('/rules')
      },
    })
  }

  return (
    <>
      <Link className="link" to="/rules">Back to the rules</Link>
      <PageHead
        title={rule ? (superAdmin ? 'Edit rule' : 'Rule') : 'Add a rule'}
        subtitle={rule
          ? `${rule.concern?.name ?? 'Everyone'} · ${rule.step_title} · ${timeNames[rule.time_of_day].toLowerCase()}`
          : 'Which step, and which products, a skin concern gives.'}
        action={superAdmin && (
          <Button type="submit" form={FORM} loading={change.isPending}>
            {rule ? 'Save' : 'Add rule'}
          </Button>
        )}
      />
      {rule && rule.problems.length > 0 && (
        <Notice title="This rule needs attention">
          The app does not offer a product that breaks a safety limit.
          <Reasons items={rule.problems} />
        </Notice>
      )}
      {!superAdmin && <Notice tone="info">Only a super admin can change rules.</Notice>}
      {superAdmin && base && (
        <Notice tone="info">
          This is a base step that every routine needs: only its products and texts change.
        </Notice>
      )}
      <Refusal error={change.error} />
      <form id={FORM} ref={form} onSubmit={submit} noValidate className="rule-form">
        <Paper withBorder radius="lg" p="lg">
          <Stack>
            <Group grow align="flex-start">
              {rule ? (
                <TextInput label="For" value={rule.concern?.name ?? 'Everyone'} {...fixed(true)} />
              ) : (
                <Select
                  label="For" placeholder="Choose a concern" value={concern} allowDeselect={false}
                  data={concerns.map((item) => ({ value: String(item.id), label: item.display_name }))}
                  onChange={setConcern} error={shown.concern}
                />
              )}
              <Select
                label="Skin type" value={skinType ?? ''} allowDeselect={false} {...fixed(base)}
                data={[{ value: '', label: 'Any' }, ...options(skinTypeNames)]}
                onChange={(value) => setSkinType((value || null) as SkinType | null)}
              />
            </Group>
            <Group grow align="flex-start">
              <Select
                label="Step" data={options(stepNames)} value={step} allowDeselect={false}
                {...fixed(rule !== null)}
                onChange={(value) => {
                  const next = value as StepCategory
                  setStep(next)
                  setProducts([]) // they belong to the other step
                  if (next !== 'treat') setDays(everyDay)
                  if (next === 'protect') setTime('morning')
                }}
              />
              <Select
                label="When" data={options(timeNames)} value={time} allowDeselect={false}
                {...fixed(base)} onChange={(value) => setTime(value as RuleTime)}
              />
            </Group>
            <TextInput
              label="Title" description="Users read it as the name of the step." maxLength={100}
              autoComplete="off" value={title} error={shown.title} {...fixed(false)}
              onChange={(event) => setTitle(event.currentTarget.value)}
            />
            <TextInput
              label="Kind of product" description="Users read it, e.g. “Gentle foaming cleanser”."
              maxLength={100} autoComplete="off" value={kind} error={shown.kind} {...fixed(false)}
              onChange={(event) => setKind(event.currentTarget.value)}
            />
            <Textarea
              label="Short explanation" description="Users read it. It may stay empty." autosize
              minRows={2} maxLength={500} value={description} {...fixed(false)}
              onChange={(event) => setDescription(event.currentTarget.value)}
            />
            <Group grow align="flex-start">
              <Select
                label="From level" value={level} allowDeselect={false} {...fixed(base)}
                data={options(levelNames).filter((item) => item.value !== 'severe')}
                description="Severe concerns get no treatment step: the app refers the user to a dermatologist."
                inputWrapperOrder={['label', 'input', 'error', 'description']}
                onChange={(value) => setLevel(value as Rule['min_severity'])}
              />
              <NumberInput
                label="Priority" value={priority} error={shown.priority} {...fixed(base)}
                allowDecimal={false} allowNegative={false} clampBehavior="none"
                description={base
                  ? 'The products of a skin concern always come first.'
                  : 'From 1 to 100. The higher number wins.'}
                inputWrapperOrder={['label', 'input', 'error', 'description']}
                onChange={setPriority}
              />
            </Group>
            <Days
              days={days} onDays={setDays} error={shown.days}
              locked={!superAdmin || (step !== 'treat' && days.length === 7)}
            />
            <Switch
              label="Active" checked={active} disabled={!superAdmin || base}
              styles={{ label: { color: colors.ink } }}
              description={active
                ? 'Users see it the next time they open their recommendations.'
                : 'Off: the app does not use it. Saved routines keep their steps.'}
              onChange={(event) => setActive(event.currentTarget.checked)}
            />
          </Stack>
        </Paper>
        <Products
          products={products} onProducts={setProducts} locked={!superAdmin}
          catalogue={catalogue.filter((item) => item.is_active && item.step_category === step)}
        />
      </form>
      <LeaveQuestion touched={touched} leaving={leaving} what="rule" />
    </>
  )
}

function Reasons({ items }: { items: string[] }) {
  return (
    <ul style={{ margin: '4px 0 0', paddingLeft: 18 }}>
      {items.map((item) => <li key={item}>{item}.</li>)}
    </ul>
  )
}

/** A rule can break several limits at once: the server says all of them. */
function Refusal({ error }: { error: unknown }) {
  const problems = error instanceof ApiError
    ? (error.details as { problems?: string[] } | null)?.problems : undefined
  if (!problems) return <ErrorNotice error={error} />
  return <Notice title="Not saved"><Reasons items={problems} /></Notice>
}

function Days({ days, onDays, locked, error }: {
  days: Weekday[]; onDays: (days: Weekday[]) => void; locked: boolean; error?: string | false
}) {
  return (
    <div role="group" aria-label="Days">
      <Text fz={14} fw={500} mb={4}>Days</Text>
      <Group gap={6}>
        {weekdays.map((day) => {
          const on = days.includes(day)
          return (
            <UnstyledButton
              key={day} type="button" className="day" aria-pressed={on} disabled={locked}
              onClick={() => onDays(weekdays.filter((d) => (d === day ? !on : days.includes(d))))}
            >
              {dayNames[day]}
            </UnstyledButton>
          )
        })}
      </Group>
      {error && <Text role="alert" fz={13} c={colors.warn} mt={4}>{error}</Text>}
      <Text fz={13} c={colors.muted} mt={4}>
        Only a treatment can have days off. A retinoid: the evening, at most 3 days a week.
      </Text>
    </div>
  )
}

function Products({ products, onProducts, catalogue, locked }: {
  products: RuleProduct[]; onProducts: (products: RuleProduct[]) => void
  catalogue: Product[]; locked: boolean
}) {
  const list = useRef<HTMLOListElement>(null)
  const [search, setSearch] = useState('')
  const [moved, setMoved] = useState<{ id: number; by: 1 | -1 } | null>(null)
  // the row moved away from the keyboard's focus: bring the focus back to its button
  useEffect(() => {
    if (!moved) return
    const [up, down] = list.current!.querySelectorAll<HTMLButtonElement>(`[data-move="${moved.id}"]`)
    const [same, other] = moved.by === -1 ? [up, down] : [down, up]
    ;(same.disabled ? other : same).focus()
  }, [moved])
  const move = (index: number, by: 1 | -1) => {
    const next = [...products]
    ;[next[index], next[index + by]] = [next[index + by], next[index]]
    onProducts(next)
    setMoved({ id: products[index].id, by })
  }
  const place = moved ? products.findIndex((item) => item.id === moved.id) : -1

  return (
    <Paper withBorder radius="lg" p="lg">
      <Text fz={14} fw={600}>Products, best first</Text>
      <Text fz={13} c={colors.muted} mb="sm">
        {!locked && 'Move them up or down. '}The first safe one is the user’s Top pick.
      </Text>
      {products.length === 0 && (
        <Text fz={14} c={colors.muted} mb="sm">No product yet: an active rule needs at least one.</Text>
      )}
      <ol ref={list} className="ranked">
        {products.map((item, index) => {
          const name = `${item.brand} ${item.name}`
          return (
            <li key={item.id}>
              <Text fz={14} fw={600} w={18}>{index + 1}</Text>
              <ProductPicture url={item.image_url} size={48} />
              <div style={{ flex: 1, minWidth: 0 }}>
                <Text fz={14} fw={600}>{item.name}</Text>
                <Text fz={13} c={colors.muted}>{item.brand}</Text>
                {!item.is_active && <Tag tone="plain">Retired: not offered</Tag>}
              </div>
              {!locked && (
                <Group gap={2} wrap="nowrap">
                  <UnstyledButton
                    type="button" className="move" data-move={item.id} disabled={index === 0}
                    aria-label={`Move ${name} up`} onClick={() => move(index, -1)}
                  >
                    ↑
                  </UnstyledButton>
                  <UnstyledButton
                    type="button" className="move" data-move={item.id}
                    disabled={index === products.length - 1}
                    aria-label={`Move ${name} down`} onClick={() => move(index, 1)}
                  >
                    ↓
                  </UnstyledButton>
                  <UnstyledButton
                    type="button" className="link" ml={6} aria-label={`Remove ${name}`}
                    onClick={() => onProducts(products.filter((other) => other.id !== item.id))}
                  >
                    Remove
                  </UnstyledButton>
                </Group>
              )}
            </li>
          )
        })}
      </ol>
      <span className="visually-hidden" aria-live="polite">
        {place >= 0 && `${products[place].name} is now number ${place + 1}`}
      </span>
      {!locked && (
        <Select
          mt="sm" aria-label="Add a product" placeholder="Add a product" searchable value={null}
          searchValue={search} onSearchChange={setSearch}
          nothingFoundMessage="No other active product for this step"
          data={catalogue
            .filter((item) => !products.some((other) => other.id === item.id))
            .map((item) => ({ value: String(item.id), label: `${item.brand} ${item.name}` }))}
          onChange={(value) => {
            const added = catalogue.find((item) => String(item.id) === value)
            if (added) onProducts([...products, added])
            setSearch('') // or the typed text would hide the other products
          }}
        />
      )}
    </Paper>
  )
}
