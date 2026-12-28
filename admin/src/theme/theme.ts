import { createTheme, type MantineColorsTuple } from '@mantine/core'

// The app's colours (mobile/lib/core/theme/app_colors.dart). Red is for safety only.
export const colors = {
  teal: '#2F6F6A',
  tealDark: '#1F4F4B',
  mist: '#E1EFEC',
  ink: '#1C2B29',
  muted: '#5E6E6B',
  line: '#DDE5E3',
  background: '#F6F8F7',
  warn: '#8A570F',
  warnSoft: '#FBF0DC',
  alert: '#B3412F',
  alertSoft: '#FBE9E5',
  success: '#276B4E',
  successSoft: '#E3F2EA',
}

// light to dark; buttons and links use step 6, the app's teal
const brand: MantineColorsTuple = [
  '#F1F7F6', colors.mist, '#C5DDD9', '#9CC4BF', '#72A9A3',
  '#4C8C86', colors.teal, '#27605B', colors.tealDark, '#153936',
]

export const theme = createTheme({
  colors: { brand },
  primaryColor: 'brand',
  primaryShade: 6,
  black: colors.ink,
  fontFamily: 'Figtree, system-ui, sans-serif',
  headings: { fontFamily: 'Lora, Georgia, serif', fontWeight: '400' },
  defaultRadius: 'md',
  components: {
    InputWrapper: {
      styles: { description: { fontSize: 13, marginBottom: 4 }, error: { fontSize: 13 } },
    },
  },
})
