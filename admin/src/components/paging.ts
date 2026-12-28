const PAGE_SIZE = 10

/** The rows of one page; a page that no longer exists (a filter, a deletion) becomes the last one. */
export function pageOf<T>(rows: T[], page: number) {
  const current = Math.min(page, Math.max(0, Math.ceil(rows.length / PAGE_SIZE) - 1))
  const start = current * PAGE_SIZE
  return { current, start, rows: rows.slice(start, start + PAGE_SIZE), total: rows.length }
}
