import { colors } from '../theme/theme'

/** Decoration only: the product's name is always beside it. */
export function ProductPicture({ url, size }: { url: string | null; size: number }) {
  const box = {
    width: size, height: size, flex: 'none', borderRadius: 10, background: '#fff',
    border: `1px solid ${colors.line}`,
  }
  return url
    ? <img src={url} alt="" loading="lazy" style={{ ...box, objectFit: 'contain', padding: 4 }} />
    : <div style={{ ...box, background: colors.background }} />
}
