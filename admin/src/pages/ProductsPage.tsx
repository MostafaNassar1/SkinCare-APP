import { Button, Center, Group, Loader, Select, Table, Text, TextInput } from '@mantine/core'
import { useState } from 'react'
import { Link } from 'react-router'
import { stepNames } from '../api/types'
import { useProducts } from '../api/useProducts'
import { ListTable } from '../components/ListTable'
import { PageHead } from '../components/PageHead'
import { Pager } from '../components/Pager'
import { pageOf } from '../components/paging'
import { Problem } from '../components/Problem'
import { ProductPicture } from '../components/ProductPicture'
import { Tag } from '../components/Tag'
import { count, dayText } from '../format'
import { colors } from '../theme/theme'

const steps = Object.entries(stepNames).map(([value, label]) => ({ value, label }))

/** Design page 8. */
export function ProductsPage() {
  const products = useProducts()
  const [text, setText] = useState('')
  const [step, setStep] = useState('')
  const [status, setStatus] = useState('active')
  const [page, setPage] = useState(0)

  const all = products.data ?? []
  const shown = pageOf(all.filter((item) =>
    `${item.brand} ${item.name}`.toLowerCase().includes(text.trim().toLowerCase())
    && (!step || item.step_category === step)
    && (!status || item.is_active === (status === 'active'))), page)
  const filter = (set: (value: string) => void) => (value: string | null) => {
    set(value ?? '')
    setPage(0)
  }

  return (
    <>
      <PageHead
        title="Products"
        subtitle={`${products.data ? `${count(all.length, 'product')}, each` : 'Each'} checked on the brand’s official page.`}
        action={<Button component={Link} to="/products/new">Add product</Button>}
      />
      {products.isPending ? (
        <Center p="xl"><Loader aria-label="Loading the products" /></Center>
      ) : products.isError ? (
        <Problem
          error={products.error} onRetry={() => void products.refetch()}
          retrying={products.isFetching}
        />
      ) : (
        <>
          <Group mb="md" gap="sm" className="filters">
            <TextInput
              aria-label="Search a brand or product" placeholder="Search a brand or product" w={300}
              value={text} onChange={(event) => filter(setText)(event.currentTarget.value)}
            />
            <Select
              aria-label="Step" w={150} value={step} allowDeselect={false} onChange={filter(setStep)}
              data={[{ value: '', label: 'All steps' }, ...steps]}
            />
            <Select
              aria-label="Status" w={150} value={status} allowDeselect={false}
              onChange={filter(setStatus)}
              data={[
                { value: 'active', label: 'Active' }, { value: 'retired', label: 'Retired' },
                { value: '', label: 'Any status' },
              ]}
            />
          </Group>
          <ListTable minWidth={860}>
              <Table.Thead>
                <Table.Tr>
                  <Table.Th>Product</Table.Th><Table.Th>Step</Table.Th>
                  <Table.Th>Sensitive skin</Table.Th><Table.Th>Used by</Table.Th>
                  <Table.Th>Checked</Table.Th><Table.Th>Status</Table.Th>
                  <Table.Th aria-label="Actions" />
                </Table.Tr>
              </Table.Thead>
              <Table.Tbody>
                {shown.rows.map((item) => (
                  <Table.Tr key={item.id}>
                    <Table.Td>
                      <Group gap="sm" wrap="nowrap">
                        <ProductPicture url={item.image_url} size={48} />
                        <div>
                          <Text fz={14} fw={600}>{item.name}</Text>
                          <Text fz={13} c={colors.muted}>{item.brand}</Text>
                        </div>
                      </Group>
                    </Table.Td>
                    <Table.Td data-label="Step">{stepNames[item.step_category]}</Table.Td>
                    <Table.Td data-label="Sensitive skin">
                      {item.suitable_for_sensitive
                        ? <Tag tone="good">Suitable</Tag> : <Tag tone="warn">Not offered</Tag>}
                    </Table.Td>
                    <Table.Td data-label="Used by">
                      {item.rules > 0
                        ? count(item.rules, 'rule')
                        : <Tag tone={item.is_active ? 'warn' : 'plain'}>No rule yet</Tag>}
                    </Table.Td>
                    <Table.Td data-label="Checked" style={{ whiteSpace: 'nowrap' }}>{dayText(item.checked_on)}</Table.Td>
                    <Table.Td data-label="Status">
                      {item.is_active
                        ? <Tag tone="good">Active</Tag> : <Tag tone="plain">Retired</Tag>}
                    </Table.Td>
                    <Table.Td className="actions">
                      <Link
                        className="link" to={`/products/${item.id}`}
                        aria-label={`Edit ${item.brand} ${item.name}`}
                      >
                        Edit
                      </Link>
                    </Table.Td>
                  </Table.Tr>
                ))}
              </Table.Tbody>
            </ListTable>
          <Pager page={shown} onPage={setPage} />
          <Text fz={14} c={colors.muted} mt="sm">
            “Not offered” means hidden from users with sensitive skin. “No rule yet” means the app
            does not offer the product to anybody until a rule uses it.
          </Text>
        </>
      )}
    </>
  )
}
