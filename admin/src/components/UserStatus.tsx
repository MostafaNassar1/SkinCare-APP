import type { UserAccount } from '../api/types'
import { Tag } from './Tag'

export function UserStatus({ user }: { user: UserAccount }) {
  if (!user.is_active) return <Tag tone="warn">Disabled</Tag>
  if (!user.email_verified) return <Tag tone="plain">Not confirmed</Tag>
  return <Tag tone="good">Active</Tag>
}
