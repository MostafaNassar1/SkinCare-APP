import userEvent from '@testing-library/user-event'

/** Types and clicks without the pauses of a real person. */
export const user = userEvent.setup({ delay: null })
