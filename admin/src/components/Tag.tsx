import { colors } from '../theme/theme'

const tones = {
  good: [colors.successSoft, colors.success],
  warn: [colors.warnSoft, colors.warn],
  alert: [colors.alertSoft, colors.alert], // safety only
  plain: [colors.background, colors.muted],
}

export function Tag({ tone, children }: { tone: keyof typeof tones; children: string }) {
  const [background, color] = tones[tone]
  return <span className="tag" style={{ background, color }}>{children}</span>
}
