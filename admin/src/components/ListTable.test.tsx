import { MantineProvider, Table } from '@mantine/core'
import { act, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { ListTable } from './ListTable'

let resize: (width: number) => void
afterEach(() => { vi.unstubAllGlobals() })

const show = () => {
  // jsdom has no layout: the test says how wide the list is
  vi.stubGlobal('ResizeObserver', class {
    constructor(callback: (entries: { contentRect: object }[]) => void) {
      resize = (width) => callback([{ contentRect: { x: 0, y: 0, width, height: 100 } }])
    }
    observe() {}
    disconnect() {}
  })
  vi.stubGlobal('requestAnimationFrame', (run: () => void) => { run(); return 1 })
  render(
    <MantineProvider>
      <ListTable minWidth={600}>
        <Table.Tbody><Table.Tr><Table.Td>Retinol</Table.Td></Table.Tr></Table.Tbody>
      </ListTable>
    </MantineProvider>,
  )
  return screen.getByRole('table').parentElement!
}

test('a list is a table while its columns fit, and cards below that', () => {
  const list = show()
  expect(list).not.toHaveAttribute('data-cards') // not measured yet
  act(() => resize(600))
  expect(list).not.toHaveAttribute('data-cards')
  act(() => resize(599))
  expect(list).toHaveAttribute('data-cards', 'true')
  act(() => resize(900))
  expect(list).not.toHaveAttribute('data-cards')
})
