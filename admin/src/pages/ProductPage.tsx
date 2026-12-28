import {
  Button, Center, FileButton, Group, Loader, Modal, Paper, Select, Stack, Switch, Text, Textarea,
  TextInput, UnstyledButton,
} from '@mantine/core'
import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react'
import {
  Link, useBlocker, useLocation, useNavigate, useParams, useSearchParams,
} from 'react-router'
import { ApiError } from '../api/client'
import {
  stepNames, type Ingredient, type Product, type ProductContent, type SafetyImpact,
  type StepCategory, type Suggestion,
} from '../api/types'
import { useChange } from '../api/useChange'
import { useIngredients } from '../api/useIngredients'
import { useProducts, useSuggestions } from '../api/useProducts'
import { useAdmin } from '../auth/useSession'
import { Notice } from '../components/Notice'
import { PageHead } from '../components/PageHead'
import { ErrorNotice, Problem } from '../components/Problem'
import { ProductPicture } from '../components/ProductPicture'
import { SafetyQuestion } from '../components/SafetyQuestion'
import { Tag } from '../components/Tag'
import { count, today } from '../format'
import { colors } from '../theme/theme'

const steps = Object.entries(stepNames).map(([value, label]) => ({ value, label }))
const LISTS = ['products', 'ingredients', 'suggestions'] // an ingredient counts its products
const MAX_PICTURE = 10 * 1024 * 1024
const FORM = 'product-form'

/** Design page 9: /products/new (also from the review list: ?suggestion=4) and /products/7. */
export function ProductPage() {
  const { id } = useParams()
  const [search] = useSearchParams()
  const wanted = search.get('suggestion')
  const products = useProducts()
  const ingredients = useIngredients()
  const suggestions = useSuggestions()

  const needed = [products, ingredients, ...(wanted ? [suggestions] : [])]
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
  if (!products.data || !ingredients.data || (wanted && !suggestions.data)) {
    return <Center p="xl"><Loader aria-label="Loading the product" /></Center>
  }

  const product = products.data.find((item) => String(item.id) === id) ?? null
  const suggestion = suggestions.data?.find((item) => String(item.id) === wanted) ?? null
  if (id && !product) return <NotFound backTo="/products" />
  if (wanted) {
    return suggestion
      ? <FromSuggestion key={wanted} suggestion={suggestion} ingredients={ingredients.data} />
      : <NotFound backTo="/review-list" />
  }
  return (
    <ProductForm
      key={id ?? 'new'} product={product} suggestion={null} ingredients={ingredients.data}
    />
  )
}

/** Looks at the suggestion once, when the page opens: saving the product marks it as added, and the
 * form must still be there to open the new product. */
function FromSuggestion({ suggestion, ingredients }: {
  suggestion: Suggestion; ingredients: Ingredient[]
}) {
  const [opened] = useState(suggestion)
  return opened.status === 'added'
    ? <NotFound backTo="/review-list" />
    : <ProductForm product={null} suggestion={opened} ingredients={ingredients} />
}

function NotFound({ backTo }: { backTo: '/products' | '/review-list' }) {
  return (
    <>
      <PageHead title="Product not found" subtitle="It may already be added, or the link is wrong." />
      <Link className="link" to={backTo}>
        {backTo === '/products' ? 'Back to the products' : 'Back to the review list'}
      </Link>
    </>
  )
}

/** What the page of a product that was just added says about its picture. */
interface Added { picture: 'saved' | 'none' | 'failed'; reason?: string }

interface Row { id: number; concentration: string }

const rowsOf = (contents: ProductContent[]): Row[] =>
  contents.map(({ id, concentration }) => ({ id, concentration: concentration ?? '' }))

const sent = (rows: Row[]) => rows
  .map(({ id, concentration }) => ({ id, concentration: concentration.trim() || null }))
  .sort((a, b) => a.id - b.id)

function ProductForm({ product, suggestion, ingredients }: {
  product: Product | null; suggestion: Suggestion | null; ingredients: Ingredient[]
}) {
  const superAdmin = useAdmin().role === 'super_admin'
  const navigate = useNavigate()
  const justAdded = (useLocation().state as { added?: Added } | null)?.added
  const change = useChange(LISTS)
  const picture = useChange(['products'])
  const [file, setFile] = useState<File | null>(null) // a new product's picture, sent after it exists
  const [brand, setBrand] = useState(product?.brand ?? '')
  const [name, setName] = useState(product?.name ?? suggestion?.name ?? '')
  const [step, setStep] = useState<StepCategory>(
    product?.step_category ?? suggestion?.step_category ?? 'cleanse',
  )
  const [directions, setDirections] = useState(product?.directions ?? '')
  const [inci, setInci] = useState(product?.inci_list ?? '')
  const [page, setPage] = useState(product?.source_url ?? '')
  const [checkedOn, setCheckedOn] = useState(product?.checked_on ?? today())
  const [rows, setRows] = useState<Row[]>(rowsOf(product?.ingredients ?? []))
  const [sensitive, setSensitive] = useState(product?.suitable_for_sensitive ?? false)
  const [tried, setTried] = useState(false)
  const [impact, setImpact] = useState<SafetyImpact | null>(null)
  const form = useRef<HTMLFormElement>(null)
  const leaving = useRef(false)

  const nameOf = (id: number) => ingredients.find((item) => item.id === id)?.name ?? `#${id}`
  const before = {
    brand: product?.brand, name: product?.name, step_category: product?.step_category,
    directions: product?.directions, inci_list: product?.inci_list,
    source_url: product?.source_url, checked_on: product?.checked_on,
    suitable_for_sensitive: product?.suitable_for_sensitive,
    ingredients: product ? sent(rowsOf(product.ingredients)) : undefined,
  }
  const now = {
    brand: brand.trim(), name: name.trim(), step_category: step, directions: directions.trim(),
    inci_list: inci.trim(), source_url: page.trim(), checked_on: checkedOn,
    suitable_for_sensitive: sensitive, ingredients: sent(rows),
  }
  // a new product sends everything; an existing one only what changed
  const changes = Object.fromEntries(Object.entries(now).filter(([field, value]) =>
    JSON.stringify(value) !== JSON.stringify(before[field as keyof typeof before])))
  const touched = product
    ? Object.keys(changes).length > 0
    : Boolean(brand || directions || inci || page || rows.length || file || name !== (suggestion?.name ?? ''))

  const removed = (product?.ingredients ?? []).filter((old) => !rows.some((row) => row.id === old.id))
  const opened = product !== null && sensitive && !product.suitable_for_sensitive
  const errors = {
    brand: !now.brand && 'Write the brand',
    name: !now.name && 'Write the name',
    directions: !now.directions && 'Write how to use it',
    inci: !now.inci_list && 'Paste the list from the official page',
    page: !/^https:\/\/\S+$/.test(now.source_url) && 'Write a link that starts with https://',
    checkedOn: (!checkedOn && 'Choose the day')
      || (checkedOn > today() && 'This day is in the future'),
  }
  const shown = tried ? errors : ({} as Partial<typeof errors>)

  const blocker = useBlocker(({ currentLocation, nextLocation }) =>
    touched && !leaving.current && currentLocation.pathname !== nextLocation.pathname)
  useEffect(() => {
    if (!touched) return
    const ask = (event: BeforeUnloadEvent) => event.preventDefault()
    window.addEventListener('beforeunload', ask)
    return () => window.removeEventListener('beforeunload', ask)
  }, [touched])

  const send = (confirm: boolean) => change.mutate({
    method: product ? 'PATCH' : 'POST',
    path: `/admin/products${product ? `/${product.id}` : ''}`,
    body: {
      ...changes, ...(confirm && { confirm }), ...(suggestion && { suggestion_id: suggestion.id }),
    },
  }, {
    // after the lists were read again, so the new product is known on its page
    onSuccess: (answer) => {
      leaving.current = true
      if (product) {
        void navigate('/products')
        return
      }
      const { id } = answer as Product
      const open = (added: Added) =>
        void navigate(`/products/${id}`, { replace: true, state: { added } })
      if (!file) {
        open({ picture: 'none' })
        return
      }
      // the product is saved whatever happens to its picture: never send the product again
      picture.mutate({ method: 'PUT', path: `/admin/products/${id}/picture`, body: file }, {
        onSuccess: () => open({ picture: 'saved' }),
        onError: (error) => open({
          picture: 'failed',
          reason: error instanceof ApiError ? error.message : 'The server did not answer',
        }),
      })
    },
    // nothing is saved yet: the server asks first. Any other refusal is shown on the page.
    onError: (error) => setImpact(
      error instanceof ApiError && error.code === 'confirmation_needed'
        ? error.details as SafetyImpact : null,
    ),
  })
  const saving = change.isPending || picture.isPending
  const submit = (event: FormEvent) => {
    event.preventDefault()
    setTried(true)
    if (saving) return
    if (Object.values(errors).some(Boolean)) {
      setTimeout(() => form.current?.querySelector<HTMLElement>('[aria-invalid=true]')?.focus())
    } else if (Object.keys(changes).length === 0) void navigate('/products')
    else send(false)
  }

  return (
    <>
      <Link className="link" to={suggestion ? '/review-list' : '/products'}>
        {suggestion ? 'Back to the review list' : 'Back to the products'}
      </Link>
      <PageHead
        title={product ? 'Edit product' : 'Add a product'}
        subtitle={product
          ? `${product.brand} ${product.name}` : 'Copy everything from the brand’s official page.'}
        action={(
          <Button type="submit" form={FORM} loading={saving && !impact}>
            {product ? 'Save' : 'Add product'}
          </Button>
        )}
      />
      {justAdded?.picture === 'failed' && (
        <Notice title="Product added, but its picture was not saved">
          {justAdded.reason}. Choose the picture again below.
        </Notice>
      )}
      {justAdded && justAdded.picture !== 'failed' && (
        <Notice tone="info" title="Product added">
          {justAdded.picture === 'none' && 'It has no picture yet: you can add one below. '}
          Users are not offered it until a rule uses it.
        </Notice>
      )}
      {suggestion && (
        <Notice tone="info">
          {count(suggestion.users, 'user')} typed “{suggestion.name}”. Split it into brand and name, and
          check it is a cosmetic: the app never recommends medicines.
        </Notice>
      )}
      {!impact && <ErrorNotice error={change.error} />}
      <form id={FORM} ref={form} onSubmit={submit} noValidate className="product-form">
        <Paper withBorder radius="lg" p="lg">
          <Stack>
            <Group grow align="flex-start">
              <TextInput
                label="Brand" maxLength={100} autoComplete="off" value={brand} error={shown.brand}
                onChange={(event) => setBrand(event.currentTarget.value)}
              />
              <Select
                label="Step" data={steps} value={step} allowDeselect={false}
                onChange={(value) => setStep(value as StepCategory)}
              />
            </Group>
            <TextInput
              label="Name" maxLength={200} autoComplete="off" value={name} error={shown.name}
              onChange={(event) => setName(event.currentTarget.value)}
            />
            <Textarea
              label="How to use it" description="In our own words. Users read it." autosize minRows={2}
              maxLength={1000} value={directions} error={shown.directions}
              onChange={(event) => setDirections(event.currentTarget.value)}
            />
            <Textarea
              label="Full ingredient list (INCI)" autosize minRows={3} maxRows={10} maxLength={10_000}
              description="Reference only. The safety filters use the list under “Contains”."
              value={inci} error={shown.inci}
              onChange={(event) => setInci(event.currentTarget.value)}
            />
            <Group grow align="flex-start">
              <TextInput
                label="Official page" description="Never shown in the app." maxLength={500}
                autoComplete="off" placeholder="https://" value={page} error={shown.page}
                onChange={(event) => setPage(event.currentTarget.value)}
              />
              <TextInput
                label="Checked on" description="The day you last read that page." type="date"
                max={today()} value={checkedOn} error={shown.checkedOn}
                onChange={(event) => setCheckedOn(event.currentTarget.value)}
              />
            </Group>
          </Stack>
        </Paper>
        <Stack>
          {product
            ? <PictureCard product={product} />
            : <NewPictureCard file={file} onFile={setFile} saving={saving} />}
          <Paper withBorder radius="lg" p="lg">
            <Contents
              rows={rows} onRows={setRows} ingredients={ingredients} nameOf={nameOf}
              locked={superAdmin ? [] : (product?.ingredients ?? []).map((item) => item.id)}
            />
            <Switch
              mt="md" label="Offer to sensitive skin" checked={sensitive}
              disabled={!superAdmin && product !== null && !product.suitable_for_sensitive}
              styles={{ label: { color: colors.ink } }}
              description={!superAdmin && product !== null && !product.suitable_for_sensitive
                ? 'Only a super admin can turn this on.'
                : 'Off for strong products, fragrance or drying alcohol.'}
              onChange={(event) => setSensitive(event.currentTarget.checked)}
            />
            {(removed.length > 0 || opened) && (
              <div style={{ marginTop: 16 }}>
                <Notice tone="alert" title="You are removing a safety warning">
                  {removed.length > 0 && (
                    <>
                      The app may then offer this product to users who must avoid{' '}
                      {removed.map((item) => item.name).join(', ')}.{' '}
                    </>
                  )}
                  {opened && 'The app may then offer this product to users with sensitive skin.'}
                </Notice>
              </div>
            )}
          </Paper>
          {product && <StatusCard product={product} />}
        </Stack>
      </form>
      <Modal
        opened={impact !== null} onClose={() => { change.reset(); setImpact(null) }} centered
        withCloseButton={false} closeOnClickOutside={!change.isPending}
        closeOnEscape={!change.isPending} aria-label="Saved routines are affected"
      >
        {impact && (
          <SafetyQuestion
            impact={impact} saving={change.isPending} onConfirm={() => send(true)}
            onBack={() => { change.reset(); setImpact(null) }}
          >
            <Text>You are changing what <b>{now.brand} {now.name}</b> contains.</Text>
            <Notice tone="alert"><ImpactText impact={impact} /></Notice>
            <Text fz={14} c={colors.muted}>You see the number of users, never who they are.</Text>
          </SafetyQuestion>
        )}
      </Modal>
      <Modal
        opened={blocker.state === 'blocked'} onClose={() => blocker.reset?.()} centered
        title="Leave without saving?" closeButtonProps={{ 'aria-label': 'Close' }}
      >
        <Text>Your changes to this product are not saved.</Text>
        <Group justify="flex-end" mt="md">
          <Button variant="default" onClick={() => blocker.proceed?.()}>Leave</Button>
          <Button onClick={() => blocker.reset?.()} autoFocus>Stay</Button>
        </Group>
      </Modal>
    </>
  )
}

function ImpactText({ impact }: { impact: SafetyImpact }) {
  const users = <b>{impact.users ?? 'Fewer than 5'} users</b>
  switch (impact.effect) {
    case 'pause':
      return (
        <>
          {users} have this product in their saved routine and must avoid something it now contains.
          Those steps will be paused now, and the app will ask them to choose another product.
        </>
      )
    case 'resume':
      return (
        <>
          For <b>{impact.users ?? 'fewer than 5'} users</b> this step is paused. It will come back into
          their routine now.
        </>
      )
    case 'both':
      return (
        <>
          {users} have this product in their saved routine. For some the step will be paused now, for
          others it will come back.
        </>
      )
  }
}

/** Our own ingredients in the product: the pregnancy, allergy and conflict filters use them. */
function Contents({ rows, onRows, ingredients, nameOf, locked }: {
  rows: Row[]; onRows: (rows: Row[]) => void; ingredients: Ingredient[]
  nameOf: (id: number) => string; locked: number[]
}) {
  const names = ingredients
    .filter((item) => !rows.some((row) => row.id === item.id))
    .map((item) => ({ value: String(item.id), label: item.name }))
  return (
    <Stack gap="xs">
      <Text fz={14} fw={500}>Contains</Text>
      {rows.length === 0 && (
        <Text fz={14} c={colors.muted}>
          None of our ingredients: no pregnancy, allergy or conflict check applies.
        </Text>
      )}
      {rows.map((row) => (
        <Group key={row.id} gap="xs" wrap="nowrap">
          <Text fz={14} style={{ flex: 1, overflowWrap: 'anywhere' }}>{nameOf(row.id)}</Text>
          <TextInput
            w={84} size="xs" placeholder="e.g. 2%" maxLength={50} autoComplete="off"
            aria-label={`Concentration of ${nameOf(row.id)}`} value={row.concentration}
            onChange={(event) => {
              const concentration = event.currentTarget.value
              onRows(rows.map((other) => (other.id === row.id ? { ...row, concentration } : other)))
            }}
          />
          {!locked.includes(row.id) && (
            <UnstyledButton
              className="link" aria-label={`Remove ${nameOf(row.id)}`}
              onClick={() => onRows(rows.filter((other) => other.id !== row.id))}
            >
              Remove
            </UnstyledButton>
          )}
        </Group>
      ))}
      <Select
        aria-label="Add an ingredient" placeholder="Add an ingredient" searchable data={names}
        value={null} nothingFoundMessage="Not in our list: add it under Ingredients first"
        onChange={(value) => value && onRows([...rows, { id: Number(value), concentration: '' }])}
      />
      <Text fz={13} c={colors.muted}>
        {locked.length > 0 && 'Only a super admin can remove a saved ingredient. '}
        Concentration: only when the brand states it.
      </Text>
    </Stack>
  )
}

const problemWith = (file: File) => {
  if (!['image/jpeg', 'image/png'].includes(file.type)) return 'Choose a JPEG or PNG picture.'
  return file.size > MAX_PICTURE ? 'The picture is larger than 10 MB.' : ''
}

function PictureBox({ url, loading, onChoose, note, children }: {
  url: string | null; loading: boolean; onChoose: (file: File) => void; note: string
  children: ReactNode
}) {
  const reset = useRef<() => void>(null)
  const choose = (file: File | null) => {
    reset.current?.() // or choosing the same file again (to retry) would do nothing
    if (file) onChoose(file)
  }
  return (
    <Paper withBorder radius="lg" p="lg">
      <Group wrap="nowrap">
        <ProductPicture url={url} size={112} />
        <div>
          <FileButton accept="image/jpeg,image/png" onChange={choose} resetRef={reset}>
            {(props) => (
              <Button {...props} variant="outline" loading={loading}>
                {url ? 'Change picture' : 'Add picture'}
              </Button>
            )}
          </FileButton>
          <Text fz={13} c={colors.muted} mt={6}>JPEG or PNG from the official page. {note}</Text>
        </div>
      </Group>
      <div style={{ marginTop: 12 }}>{children}</div>
    </Paper>
  )
}

/** The product does not exist yet: the picture waits here and is sent with "Add product". */
function NewPictureCard({ file, onFile, saving }: {
  file: File | null; onFile: (file: File | null) => void; saving: boolean
}) {
  const [refused, setRefused] = useState('')
  const [preview, setPreview] = useState<{ file: File; url: string } | null>(null)
  const choose = (next: File) => {
    const problem = problemWith(next)
    setRefused(problem)
    if (problem) return // the one chosen before stays
    onFile(next)
    // a data: address, because the site's security rules (vercel.json) refuse blob: pictures
    const reader = new FileReader()
    reader.onload = () => setPreview({ file: next, url: reader.result as string })
    reader.readAsDataURL(next)
  }
  return (
    <PictureBox
      url={preview && preview.file === file ? preview.url : null} loading={saving}
      onChoose={choose} note="Saved together with the product."
    >
      {refused && <Notice title={refused} />}
      {file && (
        <Group gap="xs">
          <Text fz={14} style={{ overflowWrap: 'anywhere' }}>{file.name}</Text>
          <UnstyledButton
            className="link" aria-label="Remove the picture" disabled={saving}
            onClick={() => { onFile(null); setRefused('') }}
          >
            Remove
          </UnstyledButton>
        </Group>
      )}
    </PictureBox>
  )
}

/** Saved as soon as a file is chosen: it does not wait for the Save button. */
function PictureCard({ product }: { product: Product }) {
  const change = useChange(['products'])
  const [refused, setRefused] = useState('')
  const choose = (file: File) => {
    change.reset()
    const problem = problemWith(file)
    setRefused(problem)
    if (!problem) {
      change.mutate({ method: 'PUT', path: `/admin/products/${product.id}/picture`, body: file })
    }
  }
  return (
    <PictureBox
      url={product.image_url} loading={change.isPending} onChoose={choose}
      note="Saved as soon as you choose it."
    >
      {refused && <Notice title={refused} />}
      <ErrorNotice error={change.error} />
      {change.isSuccess && !refused && <Notice tone="info" title="Picture saved" />}
    </PictureBox>
  )
}

function StatusCard({ product }: { product: Product }) {
  const [asking, setAsking] = useState(false)
  const change = useChange(LISTS, () => setAsking(false))
  const save = (is_active: boolean) => change.mutate({
    method: 'PATCH', path: `/admin/products/${product.id}`, body: { is_active },
  })
  return (
    <Paper withBorder radius="lg" p="lg">
      <Stack gap="xs" align="flex-start">
        <Group gap="xs">
          {product.is_active ? <Tag tone="good">Active</Tag> : <Tag tone="plain">Retired</Tag>}
          <Text fz={14}>
            {product.rules > 0
              ? `Used by ${count(product.rules, 'rule')}` : 'No rule uses it yet: nobody is offered it'}
          </Text>
        </Group>
        {product.is_active ? (
          <Button variant="outline" onClick={() => { change.reset(); setAsking(true) }}>
            Retire product
          </Button>
        ) : (
          <Button variant="outline" loading={change.isPending} onClick={() => save(true)}>
            Bring back
          </Button>
        )}
        <Text fz={13} c={colors.muted}>
          {product.is_active
            ? 'No longer recommended. Routines that already use it keep it.'
            : 'It can be recommended again by the rules that use it.'}
        </Text>
        {!asking && <ErrorNotice error={change.error} />}
      </Stack>
      <Modal
        opened={asking} onClose={() => setAsking(false)} centered title="Retire this product?"
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        <Stack>
          <ErrorNotice error={change.error} />
          <Text>
            The app stops recommending <b>{product.brand} {product.name}</b>. Routines that already use
            it keep it, until the user changes that step. You can bring it back.
          </Text>
          <Group justify="flex-end">
            <Button variant="default" onClick={() => setAsking(false)}>Cancel</Button>
            <Button loading={change.isPending} onClick={() => save(false)}>Retire</Button>
          </Group>
        </Stack>
      </Modal>
    </Paper>
  )
}
