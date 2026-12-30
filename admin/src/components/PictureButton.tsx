import { Button, FileButton } from '@mantine/core'
import { useRef } from 'react'

export function PictureButton({ has, loading, onChoose }: {
  has: boolean; loading: boolean; onChoose: (file: File) => void
}) {
  const reset = useRef<() => void>(null)
  const choose = (file: File | null) => {
    reset.current?.() // or choosing the same file again (to retry) would do nothing
    if (file) onChoose(file)
  }
  return (
    <FileButton accept="image/jpeg,image/png" onChange={choose} resetRef={reset}>
      {(props) => (
        <Button {...props} variant="outline" loading={loading}>
          {has ? 'Change picture' : 'Add picture'}
        </Button>
      )}
    </FileButton>
  )
}
