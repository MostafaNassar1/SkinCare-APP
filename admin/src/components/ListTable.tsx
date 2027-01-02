import { Table } from '@mantine/core'
import { useElementSize } from '@mantine/hooks'
import type { ReactNode } from 'react'

/** A list as a table while there is room for every column; narrower than that, each row becomes a
 * card, so no column and no button is ever out of reach (theme/global.css, `.list`). In a row: the
 * first cell is the card's title, the last one is `className="actions"`, and every other cell has
 * a `data-label`, its column's name on the card. */
export function ListTable({ minWidth, children, ...table }: {
  minWidth: number; children: ReactNode; 'aria-label'?: string
}) {
  const { ref, width } = useElementSize()
  return (
    <div ref={ref} className="list" data-cards={(width > 0 && width < minWidth) || undefined}>
      <Table verticalSpacing="sm" horizontalSpacing="md" {...table}>{children}</Table>
    </div>
  )
}
