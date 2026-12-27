import { Paper } from '@mantine/core'
import { ApiError } from '../api/client'
import { Notice } from './Notice'
import { ServerOff } from './ServerOff'

/** A list or page that could not be loaded. */
export function Problem({
  error, onRetry, retrying,
}: { error: unknown; onRetry: () => void; retrying: boolean }) {
  if (error instanceof ApiError) return <ErrorNotice error={error} />
  return (
    <Paper withBorder p="xl" maw={480} mx="auto">
      <ServerOff onRetry={onRetry} retrying={retrying} />
    </Paper>
  )
}

/** Why an action was refused, in words; the code leads to the exact line of the server's log. */
export function ErrorNotice({ error }: { error: unknown }) {
  if (!error) return null
  if (!(error instanceof ApiError)) {
    return (
      <Notice title="The server is off">
        Your change may not be saved. Start the server, then check and try again.
      </Notice>
    )
  }
  const unexpected = error.status >= 500 && error.requestId
  return (
    <Notice title={error.message}>
      {unexpected ? `Error code: ${error.requestId?.slice(0, 8)}` : undefined}
    </Notice>
  )
}
