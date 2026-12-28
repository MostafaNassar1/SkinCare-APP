import { colors } from '../theme/theme'

export function Logo() {
  return (
    <span
      style={{
        background: colors.teal, borderRadius: 10, width: 38, height: 38, flex: 'none',
        display: 'grid', placeItems: 'center',
      }}
    >
      <img src="/leaves.png" alt="" width={26} />
    </span>
  )
}
