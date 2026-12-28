import { PasswordInput, type PasswordInputProps } from '@mantine/core'

/**
 * Mantine marks only the box around a wrong password as invalid: here the field itself too, so a
 * screen reader says it. The eye button can be reached with the keyboard.
 */
export function PasswordField(props: PasswordInputProps) {
  return (
    <PasswordInput
      required withAsterisk={false} aria-invalid={props.error ? true : undefined}
      visibilityToggleFocusable
      visibilityToggleButtonProps={{ 'aria-label': 'Show or hide the password' }}
      {...props}
    />
  )
}
