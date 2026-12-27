import { Button, Stack, Text, Title } from '@mantine/core'

/** Design page 3: the website opens, but the laptop server does not answer. */
export function ServerOff({ onRetry, retrying }: { onRetry: () => void; retrying: boolean }) {
  return (
    <Stack align="center" ta="center" gap="md" role="alert">
      <Title order={1} fz={24}>The server is off</Title>
      <Text c="#5E6E6B">
        The website works, but the SkinCare server did not answer. Check your internet, start the
        server on the laptop, then try again.
      </Text>
      <Button onClick={onRetry} loading={retrying}>Try again</Button>
    </Stack>
  )
}
