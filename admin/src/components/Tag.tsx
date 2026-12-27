import { colors } from '../theme/theme'

const tones = {
  good: [colors.successSoft, colors.success],
  warn: [colors.warnSoft, colors.warn],
}

export function Tag({ tone, children }: { tone: keyof typeof tones; children: string }) {
  const [background, color] = tones[tone]
  return <span className="tag" style={{ background, color }}>{children}</span>
}
