import {
  Button, Center, Checkbox, Group, Loader, Modal, Select, Stack, Table, Text, Textarea, TextInput,
  UnstyledButton,
} from '@mantine/core'
import { useState, type FormEvent } from 'react'
import { ApiError } from '../api/client'
import { kindNames, type Ingredient, type IngredientKind, type SafetyImpact } from '../api/types'
import { useChange } from '../api/useChange'
import { useIngredients } from '../api/useIngredients'
import { useAdmin } from '../auth/useSession'
import { Notice } from '../components/Notice'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { pageOf } from '../components/paging'
import { ErrorNotice, Problem } from '../components/Problem'
import { Tag } from '../components/Tag'
import { colors } from '../theme/theme'

const kinds = Object.entries(kindNames).map(([value, label]) => ({ value, label }))

/** Design page 5. */
export function IngredientsPage() {
  const ingredients = useIngredients()
  const [open, setOpen] = useState<'add' | Ingredient | null>(null)
  const [text, setText] = useState('')
  const [kind, setKind] = useState('')
  const [flag, setFlag] = useState('')
  const [page, setPage] = useState(0)

  const all = ingredients.data ?? []
  const shown = pageOf(all.filter((item) =>
    item.name.toLowerCase().includes(text.trim().toLowerCase())
    && (!kind || item.kind === kind)
    && (!flag || item.avoid_during_pregnancy === (flag === 'avoid'))), page)
  const filter = (set: (value: string) => void) => (value: string | null) => {
    set(value ?? '')
    setPage(0)
  }
  const close = () => setOpen(null)

  return (
    <>
      <PageHead
        title="Ingredients"
        subtitle={`${ingredients.data ? `${all.length} ingredients. ` : ''}They decide which products are safe for each user.`}
        action={<Button onClick={() => setOpen('add')}>Add ingredient</Button>}
      />
      {ingredients.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the ingredients" /></Center>
      ) : ingredients.isError ? (
        <Problem
          error={ingredients.error} onRetry={() => void ingredients.refetch()}
          retrying={ingredients.isFetching}
        />
      ) : (
        <>
          <Group mb="md">
            <TextInput
              aria-label="Search an ingredient" placeholder="Search an ingredient" w={300}
              value={text} onChange={(event) => filter(setText)(event.currentTarget.value)}
            />
            <Select
              aria-label="Kind" w={150} value={kind} allowDeselect={false} onChange={filter(setKind)}
              data={[{ value: '', label: 'All kinds' }, ...kinds]}
            />
            <Select
              aria-label="In pregnancy" w={190} value={flag} allowDeselect={false}
              onChange={filter(setFlag)}
              data={[
                { value: '', label: 'Pregnancy: any' }, { value: 'avoid', label: 'Avoid' },
                { value: 'none', label: 'Not flagged' },
              ]}
            />
          </Group>
          <Table.ScrollContainer type="native" minWidth={640} className="table">
            <Table verticalSpacing="sm" horizontalSpacing="md">
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>Name</Table.Th><Table.Th>Kind</Table.Th>
                  <Table.Th>In pregnancy</Table.Th><Table.Th>Products</Table.Th>
                  <Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {shown.rows.map((item) => (
                  <Table.Tr key={item.id}>
                    <Table.Td>{item.name}</Table.Td>
                    <Table.Td>{kindNames[item.kind]}</Table.Td>
                    <Table.Td>
                      {item.avoid_during_pregnancy
                        ? <Tag tone="alert">Avoid</Tag> : <Tag tone="plain">Not flagged</Tag>}
                    </Table.Td>
                    <Table.Td>{item.products}</Table.Td>
                    <Table.Td ta="right">
                      <UnstyledButton
                        className="link" aria-label={`Edit ${item.name}`}
                        onClick={() => setOpen(item)}
                      >
                        Edit
                      </UnstyledButton>
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </Table>
          </Table.ScrollContainer>
          <Pager page={shown} onPage={setPage} />
          <Text fz={14} c={colors.muted} mt="sm">
            “Not flagged” means we have no warning. It does not say an ingredient is safe in pregnancy.
          </Text>
        </>
      )}
      <Modal
        opened={open !== null} onClose={close} centered
        title={open === 'add' ? 'Add an ingredient' : open ? `Edit ${open.name}` : ''}
        closeButtonProps={{ 'aria-label': 'Close' }}
      >
        {open && (
          <IngredientForm
            key={open === 'add' ? 'add' : open.id} item={open === 'add' ? null : open} onDone={close}
          />
        )}
      </Modal>
    </>
  )
}

/** Design page 6: the form, then (when saved routines are affected) the number before saving. */
function IngredientForm({ item, onDone }: { item: Ingredient | null; onDone: () => void }) {
  const me = useAdmin()
  const change = useChange(['ingredients', 'conflicts'], onDone)
  const [name, setName] = useState(item?.name ?? '')
  const [kind, setKind] = useState<IngredientKind>(item?.kind ?? 'active')
  const [description, setDescription] = useState(item?.description ?? '')
  const [avoid, setAvoid] = useState(item?.avoid_during_pregnancy ?? false)
  const [deleting, setDeleting] = useState(false)
  const [checked, setChecked] = useState(false)
  const [impact, setImpact] = useState<SafetyImpact | null>(null)

  const wasFlagged = item?.avoid_during_pregnancy ?? false
  const flagLocked = wasFlagged && me.role !== 'super_admin'
  const path = `/admin/ingredients${item ? `/${item.id}` : ''}`
  const changes = {
    ...(name.trim() !== item?.name && { name: name.trim() }),
    ...(kind !== item?.kind && { kind }),
    ...(description.trim() !== (item?.description ?? '') && { description: description.trim() || null }),
    ...(avoid !== wasFlagged && { avoid_during_pregnancy: avoid }),
  }
  const send = (confirm: boolean) => change.mutate({
    method: item ? 'PATCH' : 'POST', path, body: { ...changes, ...(confirm && { confirm }) },
  }, {
    // nothing is saved yet: the server asks first. Any other refusal is shown in the form.
    onError: (error) => setImpact(
      error instanceof ApiError && error.code === 'confirmation_needed'
        ? error.details as SafetyImpact : null,
    ),
  })

  if (impact) {
    return (
      <Impact
        name={name.trim()} impact={impact} saving={change.isPending}
        onBack={() => { change.reset(); setImpact(null) }} onConfirm={() => send(true)}
      />
    )
  }

  if (item && deleting) {
    return (
      <Stack>
        <ErrorNotice error={change.error} />
        <Text>
          Delete <b>{item.name}</b>? It can only be deleted while nothing uses it: no product, rule,
          conflict or user.
        </Text>
        <Group justify="flex-end">
          <Button variant="default" onClick={() => { change.reset(); setDeleting(false) }}>Back</Button>
          <Button loading={change.isPending} onClick={() => change.mutate({ method: 'DELETE', path })}>
            Delete ingredient
          </Button>
        </Group>
      </Stack>
    )
  }

  const submit = (event: FormEvent) => {
    event.preventDefault()
    setChecked(true)
    if (change.isPending || !name.trim()) return
    if (Object.keys(changes).length === 0) onDone()
    else send(false)
  }
  return (
    <form onSubmit={submit} noValidate>
      <Stack>
        <ErrorNotice error={change.error} />
        <TextInput
          label="Name" required withAsterisk={false} maxLength={100} data-autofocus={!item || undefined}
          autoComplete="off" value={name} readOnly={item?.protected}
          variant={item?.protected ? 'filled' : undefined}
          description={item?.protected
            && 'The fragrance allergy filter needs this name, so it cannot be renamed or deleted.'}
          onChange={(event) => setName(event.currentTarget.value)}
          error={checked && !name.trim() && 'Write a name'}
        />
        <Select
          label="Kind" data={kinds} value={kind} allowDeselect={false}
          description="Active: does something for the skin. Allergen: often causes allergies."
          onChange={(value) => setKind(value as IngredientKind)}
        />
        <Textarea
          label="Description" autosize minRows={2} maxLength={500} value={description}
          onChange={(event) => setDescription(event.currentTarget.value)}
        />
        <Checkbox
          label="Avoid during pregnancy and breastfeeding" checked={avoid} disabled={flagLocked}
          color={colors.alert} styles={{ label: { color: colors.ink } }}
          onChange={(event) => setAvoid(event.currentTarget.checked)}
          description={flagLocked
            ? 'Only a super admin can remove this warning.'
            : 'Not ticked means we have no warning. It does not say it is safe.'}
        />
        {wasFlagged && !avoid && (
          <Notice tone="alert" title="You are removing a safety warning">
            The app may then offer products with it to users who are pregnant or breastfeeding.
          </Notice>
        )}
        <Group justify="flex-end">
          <Button variant="default" onClick={onDone}>Cancel</Button>
          <Button type="submit" loading={change.isPending}>{item ? 'Save' : 'Add ingredient'}</Button>
        </Group>
        {item && !item.protected && !flagLocked && (
          <Group pt="sm" style={{ borderTop: `1px solid ${colors.line}` }}>
            <UnstyledButton className="link" onClick={() => { change.reset(); setDeleting(true) }}>
              Delete ingredient
            </UnstyledButton>
          </Group>
        )}
      </Stack>
    </form>
  )
}

function Impact({ name, impact, saving, onBack, onConfirm }: {
  name: string; impact: SafetyImpact; saving: boolean; onBack: () => void; onConfirm: () => void
}) {
  const pause = impact.effect === 'pause'
  // under 5 users the server gives no number, so it cannot point at a person
  const users = impact.users ?? 'Fewer than 5'
  const routines = impact.users ?? 'fewer than 5'
  const steps = impact.steps === null ? 'the steps' : impact.steps === 1 ? '1 step' : `${impact.steps} steps`
  return (
    <Stack>
      <Text ff="heading" fz={20}>This change affects {routines} routines</Text>
      <Text>
        {pause
          ? <>You are marking <b>{name}</b> as “avoid during pregnancy”.</>
          : <>You are removing the pregnancy warning from <b>{name}</b>.</>}
      </Text>
      <Notice tone="alert">
        <b>{users} users who said they are pregnant or breastfeeding</b> have a product with it in
        their saved routine. {pause
          ? 'Those steps will be paused now, and the app will ask them to choose another product.'
          : 'Those steps are paused, and will come back into their routine now.'}
      </Notice>
      <Text fz={14} c={colors.muted}>
        {impact.products === 1 ? '1 product contains it. ' : `${impact.products} products contain it. `}
        You see the number of users, never who they are.
      </Text>
      <Group justify="flex-end">
        <Button variant="default" onClick={onBack} disabled={saving} autoFocus>Go back</Button>
        <Button color={colors.alert} onClick={onConfirm} loading={saving}>
          {pause ? `Save and pause ${steps}` : `Save and bring back ${steps}`}
        </Button>
      </Group>
    </Stack>
  )
}
