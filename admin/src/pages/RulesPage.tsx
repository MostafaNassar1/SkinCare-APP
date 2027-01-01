import { Button, Center, Group, Loader, Select, Table, Text, TextInput } from '@mantine/core'
import { useState } from 'react'
import { Link } from 'react-router'
import { levelNames, skinTypeNames, stepNames, timeNames, type Rule } from '../api/types'
import { useRules } from '../api/useRules'
import { useAdmin } from '../auth/useSession'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { pageOf } from '../components/paging'
import { Problem } from '../components/Problem'
import { Tag } from '../components/Tag'
import { count, daysText } from '../format'
import { colors } from '../theme/theme'

const steps = Object.entries(stepNames).map(([value, label]) => ({ value, label }))
const EVERYONE = 'everyone'
const concernOf = (rule: Rule) => (rule.concern ? String(rule.concern.id) : EVERYONE)

/** Design page 11. */
export function RulesPage() {
  const superAdmin = useAdmin().role === 'super_admin'
  const rules = useRules()
  const [text, setText] = useState('')
  const [concern, setConcern] = useState('')
  const [step, setStep] = useState('')
  const [page, setPage] = useState(0)

  const all = rules.data ?? []
  const concerns = new Map(all.map((rule) => [concernOf(rule), rule.concern?.name ?? 'Everyone']))
  const shown = pageOf(all.filter((rule) =>
    `${rule.step_title} ${rule.product_type}`.toLowerCase().includes(text.trim().toLowerCase())
    && (!concern || concernOf(rule) === concern)
    && (!step || rule.step_category === step)), page)
  const filter = (set: (value: string) => void) => (value: string | null) => {
    set(value ?? '')
    setPage(0)
  }
  const open = superAdmin ? 'Edit' : 'View'

  return (
    <>
      <PageHead
        title="Rules"
        subtitle={`${rules.data
          ? `${count(all.length, 'rule')}, ${all.filter((rule) => rule.is_active).length} active. ` : ''}`
          + 'Each one turns a skin concern into a routine step.'}
        action={superAdmin && <Button component={Link} to="/rules/new">Add rule</Button>}
      />
      {rules.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the rules" /></Center>
      ) : rules.isError ? (
        <Problem
          error={rules.error} onRetry={() => void rules.refetch()} retrying={rules.isFetching}
        />
      ) : (
        <>
          <Group mb="md" gap="sm" className="filters">
            <TextInput
              aria-label="Search a step" placeholder="Search a step" w={300} value={text}
              onChange={(event) => filter(setText)(event.currentTarget.value)}
            />
            <Select
              aria-label="Concern" w={170} value={concern} allowDeselect={false}
              onChange={filter(setConcern)}
              data={[{ value: '', label: 'All concerns' },
                ...[...concerns].map(([value, label]) => ({ value, label }))]}
            />
            <Select
              aria-label="Step" w={150} value={step} allowDeselect={false} onChange={filter(setStep)}
              data={[{ value: '', label: 'All steps' }, ...steps]}
            />
          </Group>
          <ListTable minWidth={900}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>For</Table.Th><Table.Th>Step</Table.Th><Table.Th>When</Table.Th>
                  <Table.Th>From level</Table.Th><Table.Th>Days</Table.Th>
                  <Table.Th>Products</Table.Th><Table.Th>Status</Table.Th>
                  <Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {shown.rows.map((rule) => (
                  <Table.Tr key={rule.id}>
                    <Table.Td>
                      <Text fz={14} fw={rule.concern ? 400 : 700}>
                        {rule.concern?.name ?? 'Everyone'}
                      </Text>
                      {rule.skin_type && (
                        <Text fz={13} c={colors.muted}>{skinTypeNames[rule.skin_type]} skin</Text>
                      )}
                    </Table.Td>
                    <Table.Td data-label="Step" className="long">{rule.step_title}</Table.Td>
                    <Table.Td data-label="When">{timeNames[rule.time_of_day]}</Table.Td>
                    <Table.Td data-label="From level">{levelNames[rule.min_severity]}</Table.Td>
                    <Table.Td data-label="Days">{daysText(rule.days)}</Table.Td>
                    <Table.Td data-label="Products">{rule.products.length}</Table.Td>
                    <Table.Td data-label="Status">
                      {!rule.is_active ? <Tag tone="plain">Off</Tag>
                        : rule.problems.length > 0 ? <Tag tone="warn">Needs attention</Tag>
                          : <Tag tone="good">Active</Tag>}
                    </Table.Td>
                    <Table.Td className="actions">
                      <Link
                        className="link" to={`/rules/${rule.id}`}
                        aria-label={`${open} ${rule.concern?.name ?? 'Everyone'}: ${rule.step_title}`}
                      >
                        {open}
                      </Link>
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          <Pager page={shown} onPage={setPage} />
          <Text fz={14} c={colors.muted} mt="sm">
            Saved routines do not change by themselves: users see a changed rule the next time they
            open their recommendations.
          </Text>
        </>
      )}
    </>
  )
}
