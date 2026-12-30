import { Button, Group, Modal, Text } from '@mantine/core'
import { useEffect, type RefObject } from 'react'
import { useBlocker } from 'react-router'

/** Asks before a page with unsaved changes is left. `leaving` is set to true just before the page
 * itself moves on after saving. */
export function LeaveQuestion({ touched, leaving, what }: {
  touched: boolean; leaving: RefObject<boolean>; what: 'product' | 'rule' | 'badge'
}) {
  const blocker = useBlocker(({ currentLocation, nextLocation }) =>
    touched && !leaving.current && currentLocation.pathname !== nextLocation.pathname)
  useEffect(() => {
    if (!touched) return
    const ask = (event: BeforeUnloadEvent) => event.preventDefault()
    window.addEventListener('beforeunload', ask)
    return () => window.removeEventListener('beforeunload', ask)
  }, [touched])
  return (
    <Modal
      opened={blocker.state === 'blocked'} onClose={() => blocker.reset?.()} centered
      title="Leave without saving?" closeButtonProps={{ 'aria-label': 'Close' }}
    >
      <Text>Your changes to this {what} are not saved.</Text>
      <Group justify="flex-end" mt="md">
        <Button variant="default" onClick={() => blocker.proceed?.()}>Leave</Button>
        <Button onClick={() => blocker.reset?.()} autoFocus>Stay</Button>
      </Group>
    </Modal>
  )
}
