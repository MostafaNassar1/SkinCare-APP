# SkinCare admin website

React + TypeScript + Vite, Mantine components, React Router and TanStack Query. The design of every page is approved
(Phase 7 Step 1). Vercel hosts these pages; the data comes from the backend on the laptop, through ngrok.

```
cd admin
npm install
npm run dev        # http://localhost:5173, talks to the development backend on http://127.0.0.1:8000
npm run lint
npm run typecheck
npm test
npm run build
```

The backend refuses browsers by default. For `npm run dev`, add this line to `backend/.env` and restart the backend:

```
CORS_ORIGINS=["http://localhost:5173"]
```

The website is https://skincare-admin-nine.vercel.app (Vercel project root: `admin/`). The production backend must list
exactly that address in its own `CORS_ORIGINS`; the other addresses Vercel makes for each build are refused on purpose.

- `VITE_API_BASE_URL` changes the backend address (default: the laptop in development, the ngrok address in a build).
  Everything named `VITE_...` ends up in the public JavaScript: never put a secret there.
- Every request sends `ngrok-skip-browser-warning`, or ngrok answers with its own warning page.
- `vercel.json` holds the security headers. Its `connect-src` must name the backend's address.
- `react-router` 7 and `jsdom` 29 on purpose: the next versions need Node 22.22, the laptop has 22.19.
- Fonts: Figtree and Lora (SIL Open Font Licence, texts in `public/fonts/`). Photo: see `mobile/assets/photos/CREDITS.md`.
