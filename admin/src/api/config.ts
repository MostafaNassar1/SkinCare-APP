// The backend's public address (the laptop, through ngrok) is not a secret: the Android app has it too.
const PRODUCTION_API = 'https://fame-battalion-corridor.ngrok-free.dev'
const LOCAL_API = 'http://127.0.0.1:8000'

export const API_BASE_URL: string =
  import.meta.env.VITE_API_BASE_URL ?? (import.meta.env.PROD ? PRODUCTION_API : LOCAL_API)
